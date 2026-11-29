#!/usr/bin/env bash
set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LOCAL_INPUT="$PROJECT_ROOT/data/raw/extracted"
JAR="$PROJECT_ROOT/target/weblog-analytics-1.0.0.jar"
HDFS_INPUT="/webloganalytics/input/nasa"
HDFS_OUTPUT="/webloganalytics/output/not-found-resources"

if ! compgen -G "$LOCAL_INPUT/*.log" > /dev/null; then
  echo "ERROR: No extracted .log files found in $LOCAL_INPUT" >&2
  exit 1
fi

cd "$PROJECT_ROOT"
echo "Building project and running tests..."
mvn clean package

hdfs dfs -mkdir -p "$HDFS_INPUT"
for log_file in "$LOCAL_INPUT"/*.log; do
  [[ -f "$log_file" ]] || continue
  hdfs_name="$HDFS_INPUT/$(basename "$log_file")"
  if hdfs dfs -test -e "$hdfs_name"; then
    echo "Reusing existing HDFS input: $(basename "$log_file")"
  else
    echo "Uploading $(basename "$log_file") to HDFS..."
    hdfs dfs -put "$log_file" "$HDFS_INPUT/"
  fi
done

if hdfs dfs -test -e "$HDFS_OUTPUT"; then
  echo "Removing previous output directory: $HDFS_OUTPUT"
  hdfs dfs -rm -r "$HDFS_OUTPUT"
fi

echo "Running HTTP 404 resource analytics..."
hadoop jar "$JAR" \
  com.webloganalytics.jobs.NotFoundResourceAnalytics \
  "$HDFS_INPUT" \
  "$HDFS_OUTPUT"

RESULT_FILE="$(mktemp)"
trap 'rm -f "$RESULT_FILE"' EXIT
hdfs dfs -cat "$HDFS_OUTPUT/part-r-00000" > "$RESULT_FILE"

UNIQUE_PATHS="$(wc -l < "$RESULT_FILE" | tr -d ' ')"
TOTAL_404="$(awk '{ total += $2 } END { printf "%.0f", total }' "$RESULT_FILE")"

echo
echo "Unique missing resource paths: $UNIQUE_PATHS"
echo "404 records represented in resource output: $TOTAL_404"
echo
echo "Top 20 missing resource paths (count descending):"
sort -k2,2nr -k1,1 "$RESULT_FILE" | awk 'NR <= 20 { print }'
echo
echo "Full aggregated results: $HDFS_OUTPUT/part-r-00000"
