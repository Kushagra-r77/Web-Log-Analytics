#!/usr/bin/env python3
"""
Independent verification of the Hadoop MapReduce results.

This script recomputes every analytic directly from the raw NASA log files in
plain Python, using a *different parsing technique* from the Java code
(positional tokenising instead of one big regex), then:

  1. compares the result with the numbers the Hadoop jobs printed on the first
     local run (reference/expected_hadoop_summary.json), and
  2. optionally compares it, key by key, with the real Hadoop output files
     exported from HDFS (--hadoop-dir).

It also writes the Python results as TSV files so they can be diffed or shown
to the examiner as the "independent calculation".

Usage (from the project root):
    python3 scripts/verify_with_python.py
    python3 scripts/verify_with_python.py --hadoop-dir results/hdfs_output

Exit status is 0 only if every check passes.
No third-party packages are needed (Python 3.8+).
"""
import argparse
import json
import os
import re
import sys
import time
from collections import Counter, defaultdict
from datetime import datetime
from pathlib import Path

ASCII_WS = re.compile(r"[ \t\n\x0b\x0c\r]+")
# java.net.URI only treats "scheme://host/path" as an absolute URL with a host
# when the host is a valid host name / IPv4 / [IPv6] literal.
SCHEME_URL = re.compile(r"^[A-Za-z][A-Za-z0-9+.\-]*://([^/?#]*)(.*)$", re.S)
HOST_PART = re.compile(
    r"^(?:[^@]*@)?"
    r"(?:\[[0-9A-Fa-f:.]+\]"
    r"|(?:[0-9]{1,3}\.){3}[0-9]{1,3}"
    r"|(?:[A-Za-z0-9](?:[A-Za-z0-9\-]*[A-Za-z0-9])?\.)*[A-Za-z](?:[A-Za-z0-9\-]*[A-Za-z0-9])?\.?)"
    r"(?::[0-9]*)?$")
# Characters that make java.net.URI reject a string (so the Java code keeps the
# original text instead of stripping the host). Mirrored here so both agree.
URI_ILLEGAL = re.compile(r'[\s"<>\\^`{|}\[\]\x00-\x1f\x7f-\x9f]|%(?![0-9A-Fa-f]{2})')
METHOD_TOKEN = re.compile(r"^[!#$%&'*+.^_`|~0-9A-Za-z\-]+$")
LONG_MAX = 2 ** 63 - 1
JAVA_TRIM_CHARS = "".join(chr(i) for i in range(0x21))   # String.trim(): <= U+0020


def java_trim(s):
    return s.strip(JAVA_TRIM_CHARS)


def java_is_blank(s):
    """String.isBlank(): every char is Character.isWhitespace()."""
    def ws(ch):
        if ch in "\u00a0\u2007\u202f\x85":
            return False
        return ch.isspace()
    return all(ws(ch) for ch in s)


def parse_line(line):
    """Return (ts_string, method, resource, status, bytes_or_None) or None."""
    if not line or line[0] in " \t\n\x0b\x0c\r":
        return None
    parts = ASCII_WS.split(line, 3)           # host, ident, auth, rest
    if len(parts) < 4:
        return None
    rest = parts[3]
    if not rest.startswith("["):
        return None
    close = rest.find("]")
    if close <= 1:                            # empty timestamp not allowed
        return None
    ts = rest[1:close]
    after = rest[close + 1:]
    if not after or after[0] not in " \t\n\x0b\x0c\r":
        return None
    after = after.lstrip(" \t\n\x0b\x0c\r")
    if not after.startswith('"'):
        return None
    end_quote = after.find('"', 1)
    if end_quote < 0:
        return None
    request = after[1:end_quote]
    tail = after[end_quote + 1:]
    if not tail or tail[0] not in " \t\n\x0b\x0c\r":
        return None
    tail_tokens = [t for t in ASCII_WS.split(tail) if t]
    if len(tail_tokens) != 2:
        return None
    status_s, bytes_s = tail_tokens
    if not re.fullmatch(r"[0-9]{3}", status_s):
        return None
    status = int(status_s)
    if status < 100 or status > 599:
        return None
    try:
        ts_dt = datetime.strptime(ts, "%d/%b/%Y:%H:%M:%S %z")
    except ValueError:
        return None

    if bytes_s == "-":
        nbytes = None
    else:
        if not re.fullmatch(r"[+-]?[0-9]+", bytes_s):
            return None
        value = int(bytes_s)
        if value > LONG_MAX or value < 0:
            return None
        nbytes = value

    method, resource = "UNKNOWN", "-"
    req = java_trim(request)
    if req and req != "-":
        pieces = ASCII_WS.split(req, 2)
        if len(pieces) >= 2:
            method, resource = pieces[0].upper(), pieces[1]
    return ts_dt, method, resource, status, nbytes


def normalize_resource(resource):
    """Drop query/fragment; keep only the path of absolute URLs.

    Mirrors normalizeResource() in NotFoundResourceAnalytics.java and
    BandwidthAnalytics.java. Both use the same rule: a URL is reduced to its
    path only when it has a scheme AND a valid host
    (java.net.URI: isAbsolute() && getHost() != null).
    """
    if resource is None or java_is_blank(resource):
        return None
    s = java_trim(resource)
    if s in ("-", "*"):
        return None
    m = SCHEME_URL.match(s)
    if m and not URI_ILLEGAL.search(s) and m.group(1) and HOST_PART.match(m.group(1)):
        s = m.group(2)
        cut = len(s)
        for ch in "?#":
            i = s.find(ch)
            if i >= 0:
                cut = min(cut, i)
        s = s[:cut] or "/"
    cut = len(s)
    for ch in "?#":
        i = s.find(ch)
        if i >= 0:
            cut = min(cut, i)
    s = java_trim(s[:cut])
    if not s or s in ("-", "*"):
        return None
    return s


def hour_bucket(dt):
    off = dt.strftime("%z")
    off = "Z" if off in ("+0000", "-0000") else f"{off[:3]}:{off[3:]}"
    return f"{dt:%Y-%m-%dT%H}:00{off}"


def compute(data_dir):
    files = sorted(Path(data_dir).glob("*.log"))
    if not files:
        sys.exit(f"ERROR: no .log files found in {data_dir}")
    stats = {
        "input": 0, "valid": 0, "malformed": 0,
        "status": Counter(), "methods": Counter(), "hourly": Counter(),
        "nf_total": 0, "nf": Counter(),
        "bw": defaultdict(lambda: [0, 0, 0]),   # requests, known bytes, unknown
        "malformed_samples": [],
    }
    for path in files:
        with open(path, "rb") as fh:
            for raw in fh:
                stats["input"] += 1
                line = raw.rstrip(b"\r\n").decode("utf-8", errors="replace")
                rec = parse_line(line)
                if rec is None:
                    stats["malformed"] += 1
                    if len(stats["malformed_samples"]) < 5:
                        stats["malformed_samples"].append(
                            re.sub(r"^\S+", "[HOST]", line)[:160])
                    continue
                ts, method, resource, status, nbytes = rec
                stats["valid"] += 1
                stats["status"][str(status)] += 1
                m = method if METHOD_TOKEN.match(method) else "UNKNOWN"
                stats["methods"][m] += 1
                stats["hourly"][hour_bucket(ts)] += 1
                path_key = normalize_resource(resource)
                if status == 404:
                    stats["nf_total"] += 1
                    if path_key is not None:
                        stats["nf"][path_key] += 1
                row = stats["bw"][path_key or "[unknown-resource]"]
                row[0] += 1
                if nbytes is None:
                    row[2] += 1
                else:
                    row[1] += nbytes
    return stats


def write_tsv(path, rows):
    path.parent.mkdir(parents=True, exist_ok=True)
    with open(path, "w", encoding="utf-8", newline="") as fh:
        for key, *vals in sorted(rows, key=lambda r: r[0].encode("utf-8")):
            fh.write("\t".join([key] + [str(v) for v in vals]) + "\n")


def read_hadoop_part(base, job):
    path = Path(base) / job / "part-r-00000"
    if not path.is_file():
        return None
    rows = {}
    with open(path, "rb") as fh:
        for raw in fh:
            cols = raw.rstrip(b"\r\n").decode("utf-8", errors="replace").split("\t")
            rows[cols[0]] = tuple(int(c) for c in cols[1:])
    return rows


class Checker:
    def __init__(self):
        self.passed = 0
        self.failed = 0

    def check(self, name, ok, detail=""):
        if ok:
            self.passed += 1
            print(f"  [PASS] {name}")
        else:
            self.failed += 1
            print(f"  [FAIL] {name}  {detail}")


def diff_dicts(a, b, limit=5):
    keys = set(a) | set(b)
    bad = [(k, a.get(k), b.get(k)) for k in keys if a.get(k) != b.get(k)]
    return len(bad), sorted(bad, key=lambda x: str(x[0]))[:limit]


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    root = Path(__file__).resolve().parent.parent
    ap.add_argument("--data", default=str(root / "data/raw/extracted"))
    ap.add_argument("--expected", default=str(root / "reference/expected_hadoop_summary.json"))
    ap.add_argument("--hadoop-dir", default=None,
                    help="folder with exported HDFS outputs, e.g. results/hdfs_output")
    ap.add_argument("--out", default=str(root / "results/python_reference"))
    args = ap.parse_args()

    t0 = time.time()
    print(f"Reading logs from {args.data} ...")
    s = compute(args.data)
    print(f"Done in {time.time() - t0:.0f}s: {s['input']:,} lines, "
          f"{s['valid']:,} valid, {s['malformed']:,} malformed\n")

    out = Path(args.out)
    write_tsv(out / "status-codes.tsv", [(k, v) for k, v in s["status"].items()])
    write_tsv(out / "http-methods.tsv", [(k, v) for k, v in s["methods"].items()])
    write_tsv(out / "not-found-resources.tsv", [(k, v) for k, v in s["nf"].items()])
    write_tsv(out / "hourly-traffic.tsv", [(k, v) for k, v in s["hourly"].items()])
    write_tsv(out / "bandwidth-by-resource.tsv",
              [(k, *v) for k, v in s["bw"].items()])
    print(f"Python reference results written to {out}\n")

    c = Checker()

    # ---- internal consistency ------------------------------------------
    print("Internal consistency")
    c.check("valid + malformed = input lines",
            s["valid"] + s["malformed"] == s["input"])
    c.check("status counts sum to valid records",
            sum(s["status"].values()) == s["valid"])
    c.check("method counts sum to valid records",
            sum(s["methods"].values()) == s["valid"])
    c.check("hourly counts sum to valid records",
            sum(s["hourly"].values()) == s["valid"])
    c.check("bandwidth request counts sum to valid records",
            sum(v[0] for v in s["bw"].values()) == s["valid"])
    c.check("404 per-path counts do not exceed 404 records",
            sum(s["nf"].values()) <= s["nf_total"])

    # ---- baseline from the first Hadoop run -----------------------------
    exp_path = Path(args.expected)
    if exp_path.is_file():
        exp = json.loads(exp_path.read_text())
        print("\nPython vs numbers printed by the Hadoop jobs (reference/expected_hadoop_summary.json)")
        c.check("input records", s["input"] == exp["input_records"],
                f"python={s['input']} hadoop={exp['input_records']}")
        c.check("valid records", s["valid"] == exp["valid_records"],
                f"python={s['valid']} hadoop={exp['valid_records']}")
        c.check("malformed records", s["malformed"] == exp["malformed_records"],
                f"python={s['malformed']} hadoop={exp['malformed_records']}")
        n, bad = diff_dicts(dict(s["status"]), exp["status_codes"])
        c.check("status-code counts (all codes)", n == 0, str(bad))
        n, bad = diff_dicts(dict(s["methods"]), exp["http_methods"])
        c.check("HTTP method counts", n == 0, str(bad))
        c.check("total 404 records", s["nf_total"] == exp["not_found"]["total_404_records"])
        c.check("unique 404 paths", len(s["nf"]) == exp["not_found"]["unique_paths"],
                f"python={len(s['nf'])} hadoop={exp['not_found']['unique_paths']}")
        got = {k: s["nf"].get(k) for k in exp["not_found"]["top"]}
        n, bad = diff_dicts(got, exp["not_found"]["top"])
        c.check("top-20 missing resources (path + count)", n == 0, str(bad))
        c.check("unique hourly buckets",
                len(s["hourly"]) == exp["hourly"]["unique_hour_buckets"],
                f"python={len(s['hourly'])}")
        got = {k: s["hourly"].get(k) for k in exp["hourly"]["top"]}
        n, bad = diff_dicts(got, exp["hourly"]["top"])
        c.check("top-20 busiest hours (hour + count)", n == 0, str(bad))
        top20_py = [k for k, _ in s["hourly"].most_common(20)]
        c.check("busiest-hours ranking set matches",
                set(top20_py) == set(exp["hourly"]["top"]))

    # ---- full comparison with exported HDFS output ----------------------
    if args.hadoop_dir:
        print(f"\nPython vs real Hadoop output files in {args.hadoop_dir}")
        jobs = {
            "status-codes": {k: (v,) for k, v in s["status"].items()},
            "http-methods": {k: (v,) for k, v in s["methods"].items()},
            "not-found-resources": {k: (v,) for k, v in s["nf"].items()},
            "hourly-traffic": {k: (v,) for k, v in s["hourly"].items()},
            "bandwidth-by-resource": {k: tuple(v) for k, v in s["bw"].items()},
        }
        for job, mine in jobs.items():
            theirs = read_hadoop_part(args.hadoop_dir, job)
            if theirs is None:
                print(f"  [SKIP] {job}: no part-r-00000 found")
                continue
            n, bad = diff_dicts(mine, theirs)
            c.check(f"{job} ({len(theirs):,} Hadoop keys vs {len(mine):,} Python keys): identical",
                    n == 0, f"-> {n} differing keys, e.g. {bad}")

    print(f"\nResult: {c.passed} passed, {c.failed} failed")
    if s["malformed_samples"]:
        print("\nExamples of lines both implementations reject (host hidden):")
        for line in s["malformed_samples"]:
            print("   ", line)
    sys.exit(0 if c.failed == 0 else 1)


if __name__ == "__main__":
    main()
