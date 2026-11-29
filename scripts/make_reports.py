#!/usr/bin/env python3
"""
Turn the raw MapReduce output files into readable CSV reports and a summary.

Input  (exported by scripts/collect_results.sh):
    <in>/status-codes/part-r-00000            status<TAB>count
    <in>/http-methods/part-r-00000            method<TAB>count
    <in>/hourly-traffic/part-r-00000          hour<TAB>count
    <in>/not-found-resources/part-r-00000     path<TAB>count
    <in>/bandwidth-by-resource/part-r-00000   path<TAB>requests<TAB>known_bytes<TAB>unknown_byte_requests

Output (<out>):
    status_codes.csv, http_methods.csv, hourly_traffic.csv, daily_traffic.csv,
    hour_of_day_profile.csv, top_404_paths.csv, top_resources_by_requests.csv,
    top_resources_by_bandwidth.csv, file_types.csv, summary.md

Only aggregate, per-resource figures are used. No visitor/host data exists in
the MapReduce output, so nothing here can identify an individual.
Standard library only.
"""
import argparse
import csv
import sys
from collections import defaultdict
from datetime import date as _date, timedelta
from pathlib import Path

STATUS_TEXT = {
    "200": "OK", "201": "Created", "204": "No Content", "206": "Partial Content",
    "301": "Moved Permanently", "302": "Found (temporary redirect)",
    "304": "Not Modified", "400": "Bad Request", "401": "Unauthorized",
    "403": "Forbidden", "404": "Not Found", "500": "Internal Server Error",
    "501": "Not Implemented", "502": "Bad Gateway", "503": "Service Unavailable",
}
TOP_N = 100


def read_part(base, job):
    path = Path(base) / job / "part-r-00000"
    if not path.is_file():
        return None
    rows = []
    with open(path, "rb") as fh:
        for raw in fh:
            cols = raw.rstrip(b"\r\n").decode("utf-8", errors="replace").split("\t")
            rows.append(cols)
    return rows


def write_csv(path, header, rows):
    path.parent.mkdir(parents=True, exist_ok=True)
    with open(path, "w", encoding="utf-8", newline="") as fh:
        w = csv.writer(fh)
        w.writerow(header)
        w.writerows(rows)


def fmt_int(n):
    return f"{n:,}"


def extension(resource):
    if resource.endswith("/"):
        return "(directory)"
    last = resource.rsplit("/", 1)[-1]
    if "." not in last:
        return "(none)"
    return last.rsplit(".", 1)[-1].lower() or "(none)"


def md_table(header, rows):
    out = ["| " + " | ".join(header) + " |", "|" + "|".join("---" for _ in header) + "|"]
    for r in rows:
        out.append("| " + " | ".join(str(c).replace("|", "\\|") for c in r) + " |")
    return "\n".join(out)


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    root = Path(__file__).resolve().parent.parent
    ap.add_argument("--in", dest="inp", default=str(root / "results/hdfs_output"))
    ap.add_argument("--out", default=str(root / "results/reports"))
    args = ap.parse_args()
    out = Path(args.out)
    md = ["# Analytics summary", "",
          "Generated from the Hadoop MapReduce output of the NASA HTTP logs "
          "(July + August 1995). Aggregate figures only.", ""]
    produced = []

    # ---- status codes ----------------------------------------------------
    rows = read_part(args.inp, "status-codes")
    total = 0
    if rows:
        counts = {r[0]: int(r[1]) for r in rows}
        total = sum(counts.values())
        table = [(c, STATUS_TEXT.get(c, ""), n, f"{100 * n / total:.3f}")
                 for c, n in sorted(counts.items())]
        write_csv(out / "status_codes.csv",
                  ["status_code", "meaning", "requests", "percent"], table)
        produced.append("status_codes.csv")
        classes = defaultdict(int)
        for c, n in counts.items():
            classes[c[0] + "xx"] += n
        md += ["## Overall traffic", "",
               f"- Total valid requests: **{fmt_int(total)}**"]
        for cls, label in (("2xx", "successful"), ("3xx", "redirect / not modified"),
                           ("4xx", "client errors"), ("5xx", "server errors")):
            if classes.get(cls):
                md.append(f"- {cls} ({label}): {fmt_int(classes[cls])} "
                          f"({100 * classes[cls] / total:.2f}%)")
        md += ["", "### HTTP status codes", "",
               md_table(["Code", "Meaning", "Requests", "%"],
                        [(c, m, fmt_int(n), p) for c, m, n, p in table]), ""]

    # ---- methods ---------------------------------------------------------
    rows = read_part(args.inp, "http-methods")
    if rows:
        counts = {r[0]: int(r[1]) for r in rows}
        t = sum(counts.values())
        table = [(m, n, f"{100 * n / t:.3f}")
                 for m, n in sorted(counts.items(), key=lambda x: -x[1])]
        write_csv(out / "http_methods.csv", ["method", "requests", "percent"], table)
        produced.append("http_methods.csv")
        md += ["### HTTP methods", "",
               md_table(["Method", "Requests", "%"],
                        [(m, fmt_int(n), p) for m, n, p in table]), ""]

    # ---- hourly / daily / hour-of-day -----------------------------------
    rows = read_part(args.inp, "hourly-traffic")
    if rows:
        hourly = {r[0]: int(r[1]) for r in rows}
        write_csv(out / "hourly_traffic.csv", ["hour_start", "requests"],
                  sorted(hourly.items()))
        daily, by_hod, days_seen = defaultdict(int), defaultdict(int), defaultdict(set)
        for key, n in hourly.items():
            date, hod = key[:10], key[11:13]
            daily[date] += n
            by_hod[hod] += n
            days_seen[hod].add(date)
        write_csv(out / "daily_traffic.csv", ["date", "requests"], sorted(daily.items()))
        ndays = len(daily)
        first, last = _date.fromisoformat(min(daily)), _date.fromisoformat(max(daily))
        missing_days = [(first + timedelta(days=i)).isoformat()
                        for i in range((last - first).days + 1)
                        if (first + timedelta(days=i)).isoformat() not in daily]
        write_csv(out / "hour_of_day_profile.csv",
                  ["hour_of_day", "total_requests", "avg_requests_per_day"],
                  [(h, by_hod[h], f"{by_hod[h] / ndays:.1f}") for h in sorted(by_hod)])
        produced += ["hourly_traffic.csv", "daily_traffic.csv", "hour_of_day_profile.csv"]
        busiest = sorted(hourly.items(), key=lambda x: -x[1])[:10]
        busiest_days = sorted(daily.items(), key=lambda x: -x[1])[:5]
        peak_hod = sorted(by_hod.items(), key=lambda x: -x[1])[:3]
        md += ["## Traffic over time", "",
               f"- Hourly buckets: {fmt_int(len(hourly))} across {ndays} days "
               f"({min(daily)} to {max(daily)})",
               "- Hours are in the server's local time (UTC-04:00, as recorded in the log).",
               "- Calendar days with no requests in the data: "
               + (", ".join(missing_days) if missing_days else "none"),
               "- Busiest hours of the day (all days combined): "
               + ", ".join(f"{h}:00 ({fmt_int(n)})" for h, n in peak_hod), "",
               "### Ten busiest hours", "",
               md_table(["Hour (UTC-04:00)", "Requests"],
                        [(k, fmt_int(n)) for k, n in busiest]), "",
               "### Five busiest days", "",
               md_table(["Date", "Requests"],
                        [(k, fmt_int(n)) for k, n in busiest_days]), ""]

    # ---- 404 -------------------------------------------------------------
    rows = read_part(args.inp, "not-found-resources")
    if rows:
        counts = [(r[0], int(r[1])) for r in rows]
        counts.sort(key=lambda x: (-x[1], x[0]))
        write_csv(out / "top_404_paths.csv", ["rank", "path", "count"],
                  [(i + 1, p, n) for i, (p, n) in enumerate(counts[:TOP_N])])
        produced.append("top_404_paths.csv")
        md += ["## Broken links (HTTP 404)", "",
               f"- Distinct missing paths: {fmt_int(len(counts))}",
               f"- 404 responses counted: {fmt_int(sum(n for _, n in counts))}", "",
               "### Top 10 missing paths", "",
               md_table(["Path", "Count"], [(p, fmt_int(n)) for p, n in counts[:10]]), ""]

    # ---- bandwidth -------------------------------------------------------
    rows = read_part(args.inp, "bandwidth-by-resource")
    if rows:
        res = [(r[0], int(r[1]), int(r[2]), int(r[3])) for r in rows]
        total_bytes = sum(r[2] for r in res)
        total_req = sum(r[1] for r in res)
        unknown = sum(r[3] for r in res)
        by_req = sorted(res, key=lambda r: (-r[1], r[0]))[:TOP_N]
        by_bw = sorted(res, key=lambda r: (-r[2], r[0]))[:TOP_N]
        header = ["rank", "path", "requests", "known_bytes", "known_MB",
                  "requests_with_unknown_bytes"]

        def tab(sel):
            return [(i + 1, p, n, b, f"{b / 1e6:.1f}", u)
                    for i, (p, n, b, u) in enumerate(sel)]

        write_csv(out / "top_resources_by_requests.csv", header, tab(by_req))
        write_csv(out / "top_resources_by_bandwidth.csv", header, tab(by_bw))
        produced += ["top_resources_by_requests.csv", "top_resources_by_bandwidth.csv"]

        ext = defaultdict(lambda: [0, 0])
        for p, n, b, _ in res:
            e = extension(p)
            ext[e][0] += n
            ext[e][1] += b
        ext_rows = sorted(ext.items(), key=lambda x: -x[1][1])
        write_csv(out / "file_types.csv",
                  ["file_type", "requests", "known_bytes", "known_GB", "share_of_bytes_percent"],
                  [(e, v[0], v[1], f"{v[1] / 1e9:.3f}",
                    f"{100 * v[1] / total_bytes:.2f}" if total_bytes else "0")
                   for e, v in ext_rows])
        produced.append("file_types.csv")

        md += ["## Bandwidth and popular resources", "",
               f"- Distinct resources: {fmt_int(len(res))}",
               f"- Requests represented: {fmt_int(total_req)}",
               f"- Total known bytes transferred: **{total_bytes / 1e9:.2f} GB** "
               f"({fmt_int(total_bytes)} bytes)",
               f"- Requests whose byte count was '-' (unknown, excluded from the total): "
               f"{fmt_int(unknown)}", "",
               "### Top 10 most requested resources", "",
               md_table(["Path", "Requests", "MB sent"],
                        [(p, fmt_int(n), f"{b / 1e6:,.1f}") for p, n, b, _ in by_req[:10]]),
               "", "### Top 10 resources by bandwidth", "",
               md_table(["Path", "Requests", "GB sent"],
                        [(p, fmt_int(n), f"{b / 1e9:.2f}") for p, n, b, _ in by_bw[:10]]),
               "", "### Bandwidth by file type (top 8)", "",
               md_table(["Type", "Requests", "GB sent", "% of bytes"],
                        [(e, fmt_int(v[0]), f"{v[1] / 1e9:.2f}",
                          f"{100 * v[1] / total_bytes:.1f}" if total_bytes else "0")
                         for e, v in ext_rows[:8]]), ""]

    if not produced:
        sys.exit(f"No MapReduce output found under {args.inp}. "
                 "Run scripts/run_all_jobs.sh and scripts/collect_results.sh first.")

    (out / "summary.md").write_text("\n".join(md) + "\n", encoding="utf-8")
    produced.append("summary.md")
    print(f"Wrote {len(produced)} files to {out}:")
    for name in produced:
        print("  ", name)


if __name__ == "__main__":
    main()
