#!/usr/bin/env bash
set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
JAR="$PROJECT_ROOT/target/weblog-analytics-1.0.0.jar"
HDFS_INPUT="/webloganalytics/input/nasa"
HDFS_OUTPUT="/webloganalytics/output/bandwidth-by-resource"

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

echo "Running bandwidth analytics by resource..."
hadoop jar "$JAR" \
  com.webloganalytics.jobs.BandwidthAnalytics \
  "$HDFS_INPUT" \
  "$HDFS_OUTPUT"

TEMP_RESULTS="$(mktemp)"
trap 'rm -f "$TEMP_RESULTS"' EXIT
hdfs dfs -cat "$HDFS_OUTPUT/part-r-00000" > "$TEMP_RESULTS"

read -r RESOURCE_COUNT REQUEST_COUNT TOTAL_KNOWN_BYTES UNKNOWN_BYTE_COUNT < <(
  awk -F '\t' 'NF >= 4 {
    resources++;
    requests += $2;
    bytes += $3;
    unknown += $4;
  }
  END { printf "%d %.0f %.0f %.0f\n", resources, requests, bytes, unknown; }' "$TEMP_RESULTS"
)

printf '\nUnique resource groups: %s\n' "$RESOURCE_COUNT"
printf 'Requests represented in resource output: %s\n' "$REQUEST_COUNT"
printf 'Total known transferred bytes: %s\n' "$TOTAL_KNOWN_BYTES"
printf "Requests with unknown byte counts ('-'): %s\n" "$UNKNOWN_BYTE_COUNT"

printf '\nTop 20 resources by known transferred bytes:\n'
sort -t $'\t' -k3,3nr "$TEMP_RESULTS" | sed -n '1,20p'
printf '\nTop 20 most requested resources:\n'
sort -t $'\t' -k2,2nr "$TEMP_RESULTS" | sed -n '1,20p'
printf '\nFull resource bandwidth results: %s/part-r-00000\n' "$HDFS_OUTPUT"
