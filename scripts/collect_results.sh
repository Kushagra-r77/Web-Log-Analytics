#!/usr/bin/env bash
# Copy every job's output from HDFS to results/hdfs_output/ and build readable reports.
#
#   ./scripts/collect_results.sh
#
# Produces:
#   results/hdfs_output/<job>/part-r-00000   raw Hadoop output (used by verify_with_python.py)
#   results/reports/*.csv, summary.md        human-readable reports
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

require_hadoop
OUT_DIR="$RESULTS_DIR/hdfs_output"
rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR"

for entry in "${ALL_JOBS[@]}"; do
  out_name="${entry%%|*}"
  src="$HDFS_OUT/$out_name/part-r-00000"
  if hdfs dfs -test -e "$src"; then
    mkdir -p "$OUT_DIR/$out_name"
    hdfs dfs -get -f "$src" "$OUT_DIR/$out_name/part-r-00000"
    log "Exported $out_name ($(wc -l < "$OUT_DIR/$out_name/part-r-00000") rows)"
  else
    log "WARNING: no output found for $out_name (run ./scripts/run_all_jobs.sh first)"
  fi
done

require_cmd python3 "Install it: sudo apt install python3"
python3 "$PROJECT_ROOT/scripts/make_reports.py" --in "$OUT_DIR" --out "$RESULTS_DIR/reports"
