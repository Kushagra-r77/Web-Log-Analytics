#!/usr/bin/env bash
# Shared settings and helper functions for the project scripts.
# Not meant to be run directly:  source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
JAR="$PROJECT_ROOT/target/weblog-analytics-1.0.0.jar"
LOCAL_INPUT="${LOCAL_INPUT:-$PROJECT_ROOT/data/raw/extracted}"
RESULTS_DIR="$PROJECT_ROOT/results"

HDFS_BASE="/webloganalytics"
HDFS_INPUT="$HDFS_BASE/input/nasa"
HDFS_OUT="$HDFS_BASE/output"

# "<hdfs output folder>|<Java class in com.webloganalytics.jobs>"
# The folder names are the same ones the individual run_*_job.sh scripts use.
ALL_JOBS=(
  "status-codes|StatusCodeAnalytics"
  "not-found-resources|NotFoundResourceAnalytics"
  "hourly-traffic|HourlyTrafficAnalytics"
  "http-methods|HttpMethodAnalytics"
  "bandwidth-by-resource|BandwidthAnalytics"
)

log()  { printf '[%s] %s\n' "$(date +%H:%M:%S)" "$*"; }
die()  { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

require_cmd() {
  command -v "$1" >/dev/null 2>&1 || die "'$1' not found. $2"
}

require_hadoop() {
  require_cmd hadoop "Is Hadoop on your PATH? Run: source ~/.bashrc"
  require_cmd hdfs   "Is Hadoop on your PATH? Run: source ~/.bashrc"
  hdfs dfs -ls / >/dev/null 2>&1 \
    || die "HDFS is not reachable. Start it first (start-dfs.sh && start-yarn.sh locally, or scripts/aws/ec2_start_hadoop.sh on EC2)."
}

# Build the jar once. SKIP_BUILD=1 reuses an existing jar; SKIP_TESTS=1 skips unit tests.
build_jar() {
  if [[ "${SKIP_BUILD:-0}" == "1" && -f "$JAR" ]]; then
    log "Reusing existing jar (SKIP_BUILD=1): $JAR"
    return
  fi
  require_cmd mvn "Install Maven: sudo apt install maven"
  log "Building project (mvn clean package)..."
  local flags=(-q -B)
  [[ "${SKIP_TESTS:-0}" == "1" ]] && flags+=(-DskipTests)
  (cd "$PROJECT_ROOT" && mvn "${flags[@]}" clean package)
  [[ -f "$JAR" ]] || die "Build finished but $JAR was not created."
}

# Upload every local .log file to HDFS unless an identical-size copy is already there.
ensure_input_in_hdfs() {
  compgen -G "$LOCAL_INPUT/*.log" >/dev/null \
    || die "No .log files in $LOCAL_INPUT (see data/README.md to download and extract the NASA logs)."
  hdfs dfs -mkdir -p "$HDFS_INPUT"
  local f name local_size remote_size
  for f in "$LOCAL_INPUT"/*.log; do
    name="$(basename "$f")"
    local_size="$(stat -c %s "$f")"
    remote_size="$(hdfs dfs -stat %b "$HDFS_INPUT/$name" 2>/dev/null || echo -1)"
    if [[ "$local_size" == "$remote_size" ]]; then
      log "Already in HDFS: $name"
    else
      log "Uploading $name to HDFS ($((local_size / 1024 / 1024)) MB)..."
      hdfs dfs -put -f "$f" "$HDFS_INPUT/"
    fi
  done
}

# Pull one counter value (e.g. "Launched map tasks") out of a saved Hadoop job log.
job_counter() {
  local log_file="$1" label="$2" value
  value="$(grep -m1 -oE "${label}=[0-9]+" "$log_file" 2>/dev/null | head -1 | cut -d= -f2 || true)"
  echo "${value:-0}"
}

now() { date +%s.%N; }
elapsed() { awk -v a="$1" -v b="$2" 'BEGIN { printf "%.1f", b - a }'; }
