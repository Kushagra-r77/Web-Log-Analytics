#!/usr/bin/env bash
set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
JAR="$PROJECT_ROOT/target/weblog-analytics-1.0.0.jar"
HDFS_INPUT="/webloganalytics/input/nasa"
HDFS_OUTPUT="/webloganalytics/output/http-methods"

if ! hdfs dfs -test -e "$HDFS_INPUT"; then
  echo "ERROR: HDFS input directory does not exist: $HDFS_INPUT" >&2
  echo "Run the earlier NASA input upload step first." >&2
  exit 1
fi

cd "$PROJECT_ROOT"
echo "Building project and running tests..."
mvn clean package

if hdfs dfs -test -e "$HDFS_OUTPUT"; then
  echo "Removing previous output directory: $HDFS_OUTPUT"
  hdfs dfs -rm -r "$HDFS_OUTPUT"
fi

echo "Running HTTP method analytics..."
hadoop jar "$JAR" \
  com.webloganalytics.jobs.HttpMethodAnalytics \
  "$HDFS_INPUT" \
  "$HDFS_OUTPUT"

TEMP_RESULTS="$(mktemp)"
trap 'rm -f "$TEMP_RESULTS"' EXIT
hdfs dfs -cat "$HDFS_OUTPUT/part-r-00000" > "$TEMP_RESULTS"

read -r METHOD_COUNT REQUEST_COUNT < <(
  awk -F '\t' 'NF >= 2 {
    methods++;
    requests += $2;
  }
  END { printf "%d %.0f\n", methods, requests; }' "$TEMP_RESULTS"
)

UNKNOWN_REQUESTS="$(awk -F '\t' '$1 == "UNKNOWN" { print $2; found = 1 } END { if (!found) print 0 }' "$TEMP_RESULTS")"

printf '\nUnique HTTP methods: %s\n' "$METHOD_COUNT"
printf 'Valid requests represented in method output: %s\n' "$REQUEST_COUNT"
printf 'Requests with unknown method: %s\n' "$UNKNOWN_REQUESTS"
printf '\nHTTP method distribution (requests descending):\n'
sort -t $'\t' -k2,2nr "$TEMP_RESULTS"
printf '\nFull HTTP method results: %s/part-r-00000\n' "$HDFS_OUTPUT"
