#!/usr/bin/env python3
"""
Draw results/performance_scaling.csv as a simple SVG line chart
(input size vs. run time, one line per job). Standard library only.
If matplotlib happens to be installed a PNG is written too.

    python3 scripts/plot_performance.py --csv results/performance_scaling.csv \
                                        --out results/performance_scaling.svg
"""
import argparse
import csv
from collections import defaultdict
from pathlib import Path
from xml.sax.saxutils import escape

COLORS = ["#2a6fdb", "#d9531e", "#2e9e5b", "#8a4fd3", "#b58900"]


def load(path):
    data = defaultdict(lambda: defaultdict(list))
    with open(path, newline="") as fh:
        for row in csv.DictReader(fh):
            data[row["job"]][float(row["input_mb"])].append(float(row["wall_seconds"]))
    # average repeated runs
    return {job: sorted((mb, sum(v) / len(v)) for mb, v in pts.items())
            for job, pts in data.items()}


def svg(series, title):
    w, h, ml, mr, mt, mb = 720, 420, 70, 30, 50, 60
    xs = [x for pts in series.values() for x, _ in pts]
    ys = [y for pts in series.values() for _, y in pts]
    xmax, ymax = max(xs) * 1.05, max(ys) * 1.15
    px = lambda x: ml + (w - ml - mr) * x / xmax
    py = lambda y: h - mb - (h - mt - mb) * y / ymax
    out = [f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {w} {h}" '
           f'font-family="Arial, sans-serif" font-size="12">',
           f'<rect width="{w}" height="{h}" fill="white"/>',
           f'<text x="{w / 2}" y="26" text-anchor="middle" font-size="16" '
           f'font-weight="bold">{escape(title)}</text>']
    for i in range(6):                                   # grid + y labels
        yv = ymax * i / 5
        out.append(f'<line x1="{ml}" y1="{py(yv):.1f}" x2="{w - mr}" y2="{py(yv):.1f}" '
                   f'stroke="#e3e3e3"/>')
        out.append(f'<text x="{ml - 8}" y="{py(yv) + 4:.1f}" text-anchor="end">{yv:.0f}</text>')
    for i in range(6):                                   # x labels
        xv = xmax * i / 5
        out.append(f'<text x="{px(xv):.1f}" y="{h - mb + 18}" text-anchor="middle">{xv:.0f}</text>')
    out.append(f'<line x1="{ml}" y1="{h - mb}" x2="{w - mr}" y2="{h - mb}" stroke="#444"/>')
    out.append(f'<line x1="{ml}" y1="{mt}" x2="{ml}" y2="{h - mb}" stroke="#444"/>')
    out.append(f'<text x="{(ml + w - mr) / 2}" y="{h - 14}" text-anchor="middle">'
               f'Input size (MB)  -  first point = real NASA data, others = replicated copies</text>')
    out.append(f'<text x="18" y="{(mt + h - mb) / 2}" text-anchor="middle" '
               f'transform="rotate(-90 18 {(mt + h - mb) / 2})">Job run time (seconds)</text>')
    for n, (job, pts) in enumerate(sorted(series.items())):
        color = COLORS[n % len(COLORS)]
        path = " ".join(f"{px(x):.1f},{py(y):.1f}" for x, y in pts)
        out.append(f'<polyline points="{path}" fill="none" stroke="{color}" stroke-width="2.5"/>')
        for x, y in pts:
            out.append(f'<circle cx="{px(x):.1f}" cy="{py(y):.1f}" r="4" fill="{color}"/>')
            out.append(f'<text x="{px(x):.1f}" y="{py(y) - 9:.1f}" text-anchor="middle" '
                       f'font-size="11" fill="{color}">{y:.0f}s</text>')
        ly = mt + 6 + 18 * n
        out.append(f'<rect x="{ml + 14}" y="{ly - 9}" width="12" height="12" fill="{color}"/>')
        out.append(f'<text x="{ml + 32}" y="{ly + 2}">{escape(job)}</text>')
    out.append("</svg>")
    return "\n".join(out)


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--csv", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--title", default="MapReduce run time vs input size (single-node Hadoop)")
    args = ap.parse_args()
    series = load(args.csv)
    if not series:
        raise SystemExit("No rows in the CSV yet.")
    Path(args.out).write_text(svg(series, args.title), encoding="utf-8")
    print(f"Chart written to {args.out}")
    try:
        import matplotlib
        matplotlib.use("Agg")
        import matplotlib.pyplot as plt
        fig, ax = plt.subplots(figsize=(8, 4.5))
        for job, pts in sorted(series.items()):
            ax.plot([p[0] for p in pts], [p[1] for p in pts], marker="o", label=job)
        ax.set_xlabel("Input size (MB)")
        ax.set_ylabel("Job run time (seconds)")
        ax.set_title(args.title)
        ax.grid(alpha=0.3)
        ax.legend()
        png = str(Path(args.out).with_suffix(".png"))
        fig.savefig(png, dpi=150, bbox_inches="tight")
        print(f"PNG written to {png}")
    except Exception:
        pass


if __name__ == "__main__":
    main()
