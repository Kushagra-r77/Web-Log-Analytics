#!/usr/bin/env python3
"""
Web Log Analytics - control panel and results dashboard.

    bash scripts/start_ui.sh            # then open http://localhost:8080

What it does
  * Control panel: buttons that run the SAME scripts you would type by hand
    (start Hadoop, run the 5 MapReduce jobs, collect results, verify, ...),
    with a live log and a progress tracker for the 5 jobs.
  * Dashboard: reads results/reports/*.csv, results/performance_*.csv and
    results/verification_report.txt and shows them as charts and tables.

Safety
  * Listens on 127.0.0.1 only (never on the network). On the AWS server, reach it
    through an SSH tunnel (see docs/UI.md).
  * The browser can only pick one of a fixed list of actions. No text typed in the
    page is ever put into a shell command.
  * Aggregate results only: no visitor/host data exists in the Hadoop output.

Standard library only (Python 3.8+).
"""
import argparse
import csv
import json
import os
import re
import shutil
import signal
import socket
import subprocess
import sys
import threading
import time
import urllib.request
from datetime import date, datetime, timedelta
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlparse

ROOT = Path(__file__).resolve().parent.parent
STATIC = Path(__file__).resolve().parent / "static"
RESULTS = ROOT / "results"
REPORTS = RESULTS / "reports"

DAEMONS = ["NameNode", "DataNode", "ResourceManager", "NodeManager"]
JOB_NAMES = ["StatusCodeAnalytics", "NotFoundResourceAnalytics", "HourlyTrafficAnalytics",
             "HttpMethodAnalytics", "BandwidthAnalytics"]
BUCKET_RE = re.compile(r"^[a-z0-9][a-z0-9.\-]{1,61}[a-z0-9]$")
ANSI_RE = re.compile(r"\x1b\[[0-9;?]*[A-Za-z]")
MAX_LOG_LINES = 40000


# --------------------------------------------------------------------------- mode

def detect_mode(arg):
    if arg in ("local", "ec2"):
        return arg
    return "ec2" if (Path.home() / ".hadoop_env").is_file() else "local"


def shell_prefix(mode):
    """Commands run as `bash -c "<prefix><command>"` from the project root."""
    p = "set -o pipefail; "
    if mode == "ec2":
        p += 'source "$HOME/.hadoop_env" 2>/dev/null; '
    return p


def imds(path, token):
    req = urllib.request.Request("http://169.254.169.254/latest/meta-data/" + path,
                                 headers={"X-aws-ec2-metadata-token": token})
    return urllib.request.urlopen(req, timeout=2).read().decode().strip()


def derive_buckets():
    """RAW_BUCKET / PROCESSED_BUCKET from the environment, else the names the scripts create."""
    raw, proc = os.environ.get("RAW_BUCKET"), os.environ.get("PROCESSED_BUCKET")
    if raw and proc:
        return (raw, proc) if BUCKET_RE.match(raw) and BUCKET_RE.match(proc) else None
    try:
        acct = subprocess.run(["aws", "sts", "get-caller-identity", "--query", "Account", "--output", "text"],
                              capture_output=True, text=True, timeout=10).stdout.strip()
        region = os.environ.get("AWS_REGION") or os.environ.get("AWS_DEFAULT_REGION")
        if not region:
            tok_req = urllib.request.Request("http://169.254.169.254/latest/api/token", method="PUT",
                                             headers={"X-aws-ec2-metadata-token-ttl-seconds": "60"})
            token = urllib.request.urlopen(tok_req, timeout=2).read().decode()
            region = imds("placement/region", token)
        raw = raw or f"weblog-raw-{acct}-{region}"
        proc = proc or f"weblog-processed-{acct}-{region}"
        if re.fullmatch(r"\d{12}", acct) and BUCKET_RE.match(raw) and BUCKET_RE.match(proc):
            return raw, proc
    except Exception:
        pass
    return None


# ------------------------------------------------------------------------- actions

FETCH_SNIPPET = r'''
if ! compgen -G "data/raw/extracted/*.log" >/dev/null; then
  echo "[ui] Logs are not on this server yet - downloading them from S3 ..."
  mkdir -p data/raw/archives data/raw/extracted &&
  aws s3 sync "s3://$RAW_BUCKET/nasa/" data/raw/archives/ --exclude "*" --include "*.gz" &&
  for gz in data/raw/archives/*.gz; do
    out="data/raw/extracted/$(basename "${gz%.gz}" | sed 's/^NASA_//').log"
    [ -s "$out" ] || gzip -dc "$gz" > "$out"
  done
  wc -l data/raw/extracted/*.log
fi
'''

LOCAL_START = ('start-dfs.sh && start-yarn.sh && hdfs dfsadmin -safemode wait && '
               'for i in $(seq 1 30); do yarn node -list 2>/dev/null | grep -q RUNNING && break; sleep 2; done; '
               'jps | grep -E "NameNode|DataNode|ResourceManager|NodeManager"')


def build_actions(mode, rebuild):
    """action id -> (label, shell command). Needs RAW_BUCKET / PROCESSED_BUCKET in env for cloud-only ones."""
    skip_build = "" if rebuild else 'if [ -f target/weblog-analytics-1.0.0.jar ]; then export SKIP_BUILD=1; fi; '
    jobs = skip_build + "SKIP_TESTS=1 bash scripts/run_all_jobs.sh"
    collect = "bash scripts/collect_results.sh"
    verify = ("python3 scripts/verify_with_python.py --hadoop-dir results/hdfs_output "
              "| tee results/verification_report.txt")
    if mode == "ec2":
        start = "bash scripts/aws/ec2_start_hadoop.sh"
        stop = "bash scripts/aws/ec2_stop_hadoop.sh; jps"
        jobs = FETCH_SNIPPET + jobs
        full = skip_build + "SKIP_TESTS=1 bash scripts/aws/ec2_run_pipeline.sh"
        upload = ('RUN_ID="run-$(date +%Y%m%d-%H%M%S)"; '
                  'aws s3 sync results/ "s3://$PROCESSED_BUCKET/$RUN_ID/" --exclude "python_reference/*" '
                  '&& echo "[ui] Uploaded to s3://$PROCESSED_BUCKET/$RUN_ID/"')
    else:
        start = ('if hdfs dfs -ls / >/dev/null 2>&1; then echo "[ui] Hadoop is already running"; '
                 'else ' + LOCAL_START + '; fi')
        stop = "stop-yarn.sh; stop-dfs.sh; jps"
        full = f"({start}) && ({jobs}) && ({collect}) && ({verify})"
        upload = None
    acts = {
        "start_hadoop": ("Start Hadoop", start),
        "run_jobs": ("Run the 5 MapReduce jobs", jobs),
        "collect": ("Collect results and build reports", collect),
        "verify": ("Verify against independent Python", verify),
        "full": ("Run everything", full),
        "stop_hadoop": ("Stop Hadoop", stop),
    }
    if upload:
        acts["upload_s3"] = ("Upload results to S3", upload)
    return acts


# -------------------------------------------------------------------------- runner

class Runner:
    """Runs one task at a time and keeps its output for the page to poll."""

    def __init__(self):
        self.lock = threading.Lock()
        self.state = "idle"          # idle | running | success | failed | cancelled
        self.action = None
        self.label = None
        self.lines = []
        self.dropped = 0
        self.started = None
        self.ended = None
        self.code = None
        self.proc = None
        self.counter = 0             # increments per task, so the page knows a new task began

    def start(self, action, label, command, env):
        with self.lock:
            if self.state == "running":
                return False
            self.state, self.action, self.label = "running", action, label
            self.lines, self.dropped = [], 0
            self.started, self.ended, self.code = time.time(), None, None
            self.counter += 1
            self.proc = subprocess.Popen(
                ["bash", "-c", command], cwd=str(ROOT), env=env, stdin=subprocess.DEVNULL,
                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, start_new_session=True)
            threading.Thread(target=self._pump, args=(self.proc,), daemon=True).start()
        return True

    def _add(self, text):
        with self.lock:
            self.lines.append(text)
            if len(self.lines) > MAX_LOG_LINES:
                cut = len(self.lines) - MAX_LOG_LINES
                del self.lines[:cut]
                self.dropped += cut

    def _pump(self, proc):
        for raw in iter(proc.stdout.readline, b""):
            text = ANSI_RE.sub("", raw.decode("utf-8", errors="replace").rstrip("\r\n"))
            self._add(text.split("\r")[-1])
        code = proc.wait()
        with self.lock:
            self.code, self.ended = code, time.time()
            if self.state == "cancelled":
                pass
            else:
                self.state = "success" if code == 0 else "failed"

    def cancel(self):
        with self.lock:
            if self.state != "running" or not self.proc:
                return False
            self.state = "cancelled"
            pgid = self.proc.pid
        self._add("[ui] Stopped by user. (A MapReduce job that was already submitted to YARN may finish in the background.)")
        try:
            os.killpg(pgid, signal.SIGTERM)
        except ProcessLookupError:
            pass

        def _kill():
            time.sleep(4)
            try:
                os.killpg(pgid, signal.SIGKILL)
            except ProcessLookupError:
                pass
        threading.Thread(target=_kill, daemon=True).start()
        return True

    def snapshot(self, start_from):
        with self.lock:
            idx = max(start_from - self.dropped, 0)
            return {
                "state": self.state, "action": self.action, "label": self.label, "task": self.counter,
                "started": self.started, "ended": self.ended, "exit_code": self.code,
                "lines": self.lines[idx:], "next": self.dropped + len(self.lines),
            }


# ------------------------------------------------------------------- state / status

_status_cache = {"t": 0.0, "v": None}


def daemon_status(mode):
    now = time.time()
    if _status_cache["v"] is not None and now - _status_cache["t"] < 2.0:
        return _status_cache["v"]
    names = None
    try:
        out = subprocess.run(["bash", "-c", shell_prefix(mode) + "jps"], capture_output=True, text=True,
                             timeout=6, cwd=str(ROOT)).stdout
        names = {ln.split()[1] for ln in out.splitlines() if len(ln.split()) >= 2}
    except Exception:
        names = None
    val = {d: (None if names is None else d in names) for d in DAEMONS}
    _status_cache.update(t=now, v=val)
    return val


# ----------------------------------------------------------------------- results

def read_csv(name, base=None):
    p = (base or REPORTS) / name
    if not p.is_file():
        return None
    with open(p, encoding="utf-8", newline="") as fh:
        return list(csv.DictReader(fh))


def num(x, default=0.0):
    try:
        return float(x)
    except (TypeError, ValueError):
        return default


def log_counter(job_log, label):
    p = RESULTS / "logs" / job_log
    if not p.is_file():
        return None
    try:
        m = re.search(re.escape(label) + r"=(\d+)", p.read_text(encoding="utf-8", errors="replace"))
        return int(m.group(1)) if m else None
    except OSError:
        return None


def parse_verification():
    p = RESULTS / "verification_report.txt"
    if not p.is_file():
        return None
    sections, cur, passed, failed, malformed = [], None, None, None, None
    for ln in p.read_text(encoding="utf-8", errors="replace").splitlines():
        m = re.match(r"^\s+\[(PASS|FAIL)\]\s+(.*)$", ln)
        if m:
            if cur is None:
                cur = {"title": "Checks", "checks": []}
                sections.append(cur)
            cur["checks"].append({"ok": m.group(1) == "PASS", "text": m.group(2)})
            continue
        m = re.match(r"^Result:\s+(\d+) passed,\s+(\d+) failed", ln)
        if m:
            passed, failed = int(m.group(1)), int(m.group(2))
            continue
        m = re.search(r"Done in \d+s: [\d,]+ lines, [\d,]+ valid, ([\d,]+) malformed", ln)
        if m:
            malformed = int(m.group(1).replace(",", ""))
            continue
        if ln.strip() and not ln.startswith(" ") and not ln.startswith("Reading logs") \
                and not ln.startswith("Python reference results") and not ln.startswith("Examples of lines"):
            cur = {"title": re.sub(r"\s+in\s+/\S+$", "", ln.strip()), "checks": []}
            sections.append(cur)
    sections = [s for s in sections if s["checks"]]
    return {"sections": sections, "passed": passed, "failed": failed, "malformed": malformed,
            "mtime": p.stat().st_mtime}


def count_lines(path):
    try:
        with open(path, "rb") as fh:
            return sum(1 for _ in fh)
    except OSError:
        return None


def kv_file(path):
    out = {}
    if path.is_file():
        for ln in path.read_text(encoding="utf-8", errors="replace").splitlines():
            if ":" in ln:
                k, v = ln.split(":", 1)
                out[k.strip()] = v.strip()
    return out


def build_results():
    status = read_csv("status_codes.csv")
    if status is None:
        return {"available": False}
    methods = read_csv("http_methods.csv") or []
    daily = read_csv("daily_traffic.csv") or []
    hod = read_csv("hour_of_day_profile.csv") or []
    hourly = read_csv("hourly_traffic.csv") or []
    t404 = read_csv("top_404_paths.csv") or []
    by_req = read_csv("top_resources_by_requests.csv") or []
    by_bw = read_csv("top_resources_by_bandwidth.csv") or []
    ftypes = read_csv("file_types.csv") or []
    perf = read_csv("performance_nasa_run.csv", RESULTS) or []
    scaling = read_csv("performance_scaling.csv", RESULTS) or []
    ver = parse_verification()

    valid = int(sum(num(r["requests"]) for r in status))
    by_code = {r["status_code"]: int(num(r["requests"])) for r in status}
    c2xx = sum(v for k, v in by_code.items() if k.startswith("2"))
    c3xx = sum(v for k, v in by_code.items() if k.startswith("3"))
    c4xx = sum(v for k, v in by_code.items() if k.startswith("4"))
    c5xx = sum(v for k, v in by_code.items() if k.startswith("5"))
    total_bytes = int(sum(num(r["known_bytes"]) for r in ftypes)) if ftypes else None

    malformed = ver["malformed"] if ver and ver.get("malformed") is not None else log_counter("status-codes.log", "MALFORMED_RECORDS")
    unique404 = log_counter("not-found-resources.log", "UNIQUE_404_RESOURCES")
    if unique404 is None:
        unique404 = log_counter("not-found-resources.log", "Reduce output records")
    if unique404 is None:
        unique404 = count_lines(RESULTS / "hdfs_output" / "not-found-resources" / "part-r-00000")
    resources = log_counter("bandwidth-by-resource.log", "UNIQUE_RESOURCES")
    if resources is None:
        resources = count_lines(RESULTS / "hdfs_output" / "bandwidth-by-resource" / "part-r-00000")

    # daily series with explicit gaps for days that have no data
    series, missing = [], []
    if daily:
        d0 = date.fromisoformat(daily[0]["date"])
        d1 = date.fromisoformat(daily[-1]["date"])
        have = {r["date"]: int(num(r["requests"])) for r in daily}
        d = d0
        while d <= d1:
            iso = d.isoformat()
            series.append({"date": iso, "requests": have.get(iso)})
            if iso not in have:
                missing.append(iso)
            d += timedelta(days=1)
    busiest = sorted(hourly, key=lambda r: -num(r["requests"]))[:10]

    env = kv_file(RESULTS / "performance_environment.txt")
    mt = (REPORTS / "status_codes.csv").stat().st_mtime
    return {
        "available": True,
        "generated": mt,
        "host": socket.gethostname(),
        "kpi": {
            "valid": valid, "malformed": malformed,
            "c2xx": c2xx, "c3xx": c3xx, "c4xx": c4xx, "c5xx": c5xx,
            "n404": by_code.get("404"), "unique404": unique404, "resources": resources,
            "total_bytes": total_bytes, "hour_buckets": len(hourly) or None, "days": len(series) or None,
            "range": [daily[0]["date"], daily[-1]["date"]] if daily else None,
        },
        "status": [{"code": r["status_code"], "meaning": r["meaning"], "requests": int(num(r["requests"])),
                    "percent": num(r["percent"])} for r in status],
        "methods": [{"method": r["method"], "requests": int(num(r["requests"])), "percent": num(r["percent"])}
                    for r in methods],
        "daily": series, "missing_days": missing,
        "hour_of_day": [{"hour": r["hour_of_day"], "total": int(num(r["total_requests"])),
                         "avg": num(r["avg_requests_per_day"])} for r in hod],
        "busiest_hours": [{"hour": r["hour_start"], "requests": int(num(r["requests"]))} for r in busiest],
        "top404": [{"rank": int(num(r["rank"])), "path": r["path"], "count": int(num(r["count"]))} for r in t404[:15]],
        "top_requests": [{"rank": int(num(r["rank"])), "path": r["path"], "requests": int(num(r["requests"])),
                          "mb": num(r["known_MB"])} for r in by_req[:15]],
        "top_bandwidth": [{"rank": int(num(r["rank"])), "path": r["path"], "requests": int(num(r["requests"])),
                           "mb": num(r["known_MB"])} for r in by_bw[:15]],
        "file_types": [{"type": r["file_type"], "requests": int(num(r["requests"])), "gb": num(r["known_GB"]),
                        "share": num(r["share_of_bytes_percent"])} for r in ftypes],
        "perf": [{"job": r["job"], "seconds": num(r["wall_seconds"]), "maps": int(num(r["map_tasks"])),
                  "reduces": int(num(r["reduce_tasks"])), "records": int(num(r["input_records"]))} for r in perf],
        "scaling": [{"job": r["job"], "scale": int(num(r["scale"])), "dataset": r["dataset"],
                     "mb": num(r["input_mb"]), "records": int(num(r["input_records"])),
                     "maps": int(num(r["map_tasks"])), "seconds": num(r["wall_seconds"]),
                     "throughput": num(r["throughput_mb_per_s"])} for r in scaling],
        "environment": env,
        "verification": ver,
    }


# ------------------------------------------------------------------------- server

class App:
    def __init__(self, mode, port):
        self.mode = mode
        self.port = port
        self.runner = Runner()
        self._buckets = "unset"

    @property
    def buckets(self):
        if self._buckets == "unset":
            self._buckets = derive_buckets() if self.mode == "ec2" else None
        return self._buckets

    def env(self):
        e = dict(os.environ)
        e.update(PYTHONUNBUFFERED="1", PYTHONIOENCODING="utf-8", TERM="dumb")
        if self.buckets:
            e["RAW_BUCKET"], e["PROCESSED_BUCKET"] = self.buckets
        return e

    def state(self):
        run = self.runner.snapshot(10 ** 12)
        return {
            "mode": self.mode,
            "host": socket.gethostname(),
            "root": str(ROOT),
            "daemons": daemon_status(self.mode),
            "buckets": {"raw": self.buckets[0], "processed": self.buckets[1]} if self.buckets else None,
            "jar": (ROOT / "target" / "weblog-analytics-1.0.0.jar").is_file(),
            "logs_present": any((ROOT / "data" / "raw" / "extracted").glob("*.log")),
            "run": {k: run[k] for k in ("state", "action", "label", "task", "started", "ended", "exit_code")},
            "actions": {k: v[0] for k, v in build_actions(self.mode, False).items()},
        }


def make_handler(app):
    allowed_hosts = {f"localhost:{app.port}", f"127.0.0.1:{app.port}", f"[::1]:{app.port}"}

    class Handler(BaseHTTPRequestHandler):
        server_version = "WebLogUI/1.0"

        def log_message(self, fmt, *args):  # keep the terminal quiet
            pass

        # -- helpers
        def _host_ok(self):
            return (self.headers.get("Host") or "").lower() in allowed_hosts

        def _send(self, code, body, ctype="application/json; charset=utf-8"):
            data = body if isinstance(body, bytes) else body.encode("utf-8")
            self.send_response(code)
            self.send_header("Content-Type", ctype)
            self.send_header("Content-Length", str(len(data)))
            self.send_header("Cache-Control", "no-store")
            self.send_header("X-Content-Type-Options", "nosniff")
            self.send_header("Referrer-Policy", "no-referrer")
            self.end_headers()
            self.wfile.write(data)

        def _json(self, obj, code=200):
            self._send(code, json.dumps(obj))

        # -- routes
        def do_GET(self):
            if not self._host_ok():
                return self._send(403, "Forbidden host", "text/plain")
            u = urlparse(self.path)
            try:
                if u.path in ("/", "/index.html"):
                    return self._send(200, (STATIC / "index.html").read_bytes(), "text/html; charset=utf-8")
                if u.path == "/api/state":
                    return self._json(app.state())
                if u.path == "/api/results":
                    return self._json(build_results())
                if u.path == "/api/log":
                    q = parse_qs(u.query)
                    start = int((q.get("from") or ["0"])[0])
                    return self._json(app.runner.snapshot(start))
            except Exception as exc:  # never crash the server on a bad file
                return self._json({"error": f"{type(exc).__name__}: {exc}"}, 500)
            return self._send(404, "Not found", "text/plain")

        def do_POST(self):
            if not self._host_ok():
                return self._send(403, "Forbidden host", "text/plain")
            origin = self.headers.get("Origin")
            if self.headers.get("X-WebLog-UI") != "1" or (
                    origin and urlparse(origin).netloc.lower() not in allowed_hosts):
                return self._send(403, "Forbidden", "text/plain")
            u = urlparse(self.path)
            q = parse_qs(u.query)
            if u.path == "/api/run":
                action = (q.get("action") or [""])[0]
                rebuild = (q.get("rebuild") or ["0"])[0] == "1"
                acts = build_actions(app.mode, rebuild)
                if action not in acts:
                    return self._json({"ok": False, "error": "Unknown action"}, 400)
                if app.mode == "ec2" and action in ("upload_s3", "full") and not app.buckets:
                    return self._json({"ok": False, "error": "Bucket names unknown. Start the UI with "
                                       "RAW_BUCKET=... PROCESSED_BUCKET=... bash scripts/start_ui.sh"}, 400)
                label, cmd = acts[action]
                _status_cache["v"] = None
                ok = app.runner.start(action, label, shell_prefix(app.mode) + cmd, app.env())
                if not ok:
                    return self._json({"ok": False, "error": "Another task is still running"}, 409)
                return self._json({"ok": True})
            if u.path == "/api/cancel":
                return self._json({"ok": app.runner.cancel()})
            return self._send(404, "Not found", "text/plain")

    return Handler


def main():
    ap = argparse.ArgumentParser(description="Web Log Analytics control panel and dashboard")
    ap.add_argument("--port", type=int, default=int(os.environ.get("UI_PORT", "8080")))
    ap.add_argument("--mode", choices=["auto", "local", "ec2"], default="auto")
    args = ap.parse_args()

    app = App(detect_mode(args.mode), args.port)
    try:
        srv = ThreadingHTTPServer(("127.0.0.1", args.port), make_handler(app))
    except OSError as exc:
        sys.exit(f"Cannot listen on port {args.port}: {exc}\nTry another port:  bash scripts/start_ui.sh --port 8081")
    print(f"Web Log Analytics UI  [{app.mode} mode]")
    print(f"  project : {ROOT}")
    print(f"  open    : http://localhost:{args.port}")
    print("  stop    : Ctrl+C")
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        print("\nStopped.")
        app.runner.cancel()


if __name__ == "__main__":
    main()
