#!/usr/bin/env bash
# The whole cloud pipeline on the EC2 instance, from the repository root:
#
#   export RAW_BUCKET=<raw bucket>  PROCESSED_BUCKET=<processed bucket>
#   bash scripts/aws/ec2_run_pipeline.sh
#
#   S3 raw bucket -> EC2 local disk -> HDFS -> 5 MapReduce jobs -> reports -> S3 processed bucket
#
# Optional switches (environment variables):
#   VERIFY=0       skip the independent Python verification (default 1 = run it)
#   BENCH=1        also run the scaling benchmark (scales 1 2 4 by default; ~10 min)
#   SKIP_TESTS=1   build without the unit tests
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
log() { printf '[%s] %s\n' "$(date +%H:%M:%S)" "$*"; }
: "${RAW_BUCKET:?Set RAW_BUCKET (export RAW_BUCKET=...)}"
: "${PROCESSED_BUCKET:?Set PROCESSED_BUCKET (export PROCESSED_BUCKET=...)}"
# shellcheck disable=SC1091
source "$HOME/.hadoop_env"
cd "$ROOT"

log "1/7 Downloading raw logs from s3://$RAW_BUCKET/nasa/ (the instance IAM role provides access - no keys)"
mkdir -p data/raw/archives data/raw/extracted
aws s3 sync "s3://$RAW_BUCKET/nasa/" data/raw/archives/ --exclude "*" --include "*.gz"
shopt -s nullglob
archives=(data/raw/archives/*.gz)
(( ${#archives[@]} > 0 )) || { echo "No .gz files found in s3://$RAW_BUCKET/nasa/ - upload the two NASA files first." >&2; exit 1; }
for gz in "${archives[@]}"; do
  gzip -t "$gz"
  out="data/raw/extracted/$(basename "${gz%.gz}" | sed 's/^NASA_//').log"
  [[ -s "$out" ]] || gzip -dc "$gz" > "$out"
done
wc -l data/raw/extracted/*.log

log "2/7 Starting Hadoop"
bash "$HERE/ec2_start_hadoop.sh"

log "3/7 Building the project and loading the logs into HDFS, then running the 5 jobs"
bash "$ROOT/scripts/run_all_jobs.sh"

log "4/7 Exporting results and building reports"
bash "$ROOT/scripts/collect_results.sh"

if [[ "${VERIFY:-1}" == "1" ]]; then
  log "5/7 Independent Python verification of every Hadoop output"
  python3 "$ROOT/scripts/verify_with_python.py" --hadoop-dir "$ROOT/results/hdfs_output" \
    | tee results/verification_report.txt
else
  log "5/7 Verification skipped (VERIFY=0)"
fi

if [[ "${BENCH:-0}" == "1" ]]; then
  log "6/7 Scaling benchmark"
  SKIP_BUILD=1 bash "$ROOT/scripts/run_scaling_benchmark.sh"
else
  log "6/7 Scaling benchmark skipped (set BENCH=1 to run it)"
fi

RUN_ID="run-$(date +%Y%m%d-%H%M%S)"
log "7/7 Uploading results to s3://$PROCESSED_BUCKET/$RUN_ID/"
aws s3 sync results/ "s3://$PROCESSED_BUCKET/$RUN_ID/" --exclude "python_reference/*"
echo
aws s3 ls "s3://$PROCESSED_BUCKET/$RUN_ID/" --recursive --human-readable | head -40
echo
log "DONE. Results are in s3://$PROCESSED_BUCKET/$RUN_ID/  - copy them to your laptop before cleaning up."
