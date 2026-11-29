#!/usr/bin/env bash
set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
JAR="$PROJECT_ROOT/target/weblog-analytics-1.0.0.jar"
HDFS_INPUT="/webloganalytics/input/nasa"
HDFS_OUTPUT="/webloganalytics/output/hourly-traffic"

if ! hdfs dfs -test -e "$HDFS_INPUT"; then
  echo "ERROR: HDFS input directory does not exist: $HDFS_INPUT" >&2
  echo "Upload the NASA .log files using the earlier status-code job first." >&2
  exit 1
fi

cd "$PROJECT_ROOT"
echo "Building project and running tests..."
mvn clean package

if hdfs dfs -test -e "$HDFS_OUTPUT"; then
  echo "Removing previous output directory: $HDFS_OUTPUT"
  hdfs dfs -rm -r "$HDFS_OUTPUT"
fi

echo "Running hourly traffic analytics..."
hadoop jar "$JAR" \
  com.webloganalytics.jobs.HourlyTrafficAnalytics \
  "$HDFS_INPUT" \
  "$HDFS_OUTPUT"

TEMP_RESULTS="$(mktemp)"
trap 'rm -f "$TEMP_RESULTS"' EXIT
hdfs dfs -cat "$HDFS_OUTPUT/part-r-00000" > "$TEMP_RESULTS"

HOUR_BUCKETS="$(wc -l < "$TEMP_RESULTS" | tr -d ' ')"
TOTAL_REQUESTS="$(awk 'NF >= 2 { total += $2 } END { printf "%.0f", total }' "$TEMP_RESULTS")"

echo
echo "Hourly buckets generated: $HOUR_BUCKETS"
echo "Valid request records represented in hourly output: $TOTAL_REQUESTS"
echo
echo "Top 20 busiest hours (requests descending):"
sort -k2,2nr "$TEMP_RESULTS" | sed -n '1,20p'
echo
echo "Full chronological hourly results: $HDFS_OUTPUT/part-r-00000"
