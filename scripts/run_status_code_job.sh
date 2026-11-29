#!/usr/bin/env bash
set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
JAR="$PROJECT_ROOT/target/weblog-analytics-1.0.0.jar"
LOCAL_INPUT="$PROJECT_ROOT/data/raw/extracted"
HDFS_INPUT="/webloganalytics/input/nasa"
HDFS_OUTPUT="/webloganalytics/output/status-codes"

if ! compgen -G "$LOCAL_INPUT/*.log" > /dev/null; then
  echo "ERROR: No extracted .log files found in $LOCAL_INPUT" >&2
  exit 1
fi

cd "$PROJECT_ROOT"
mvn -q clean package

hdfs dfs -mkdir -p "$HDFS_INPUT"
for log_file in "$LOCAL_INPUT"/*.log; do
  [[ -f "$log_file" ]] || continue
  echo "Uploading $(basename "$log_file") to HDFS..."
  hdfs dfs -put -f "$log_file" "$HDFS_INPUT/"
done

if hdfs dfs -test -e "$HDFS_OUTPUT"; then
  echo "Removing previous output directory: $HDFS_OUTPUT"
  hdfs dfs -rm -r "$HDFS_OUTPUT"
fi

echo "Running HTTP status-code analytics..."
hadoop jar "$JAR" \
  com.webloganalytics.jobs.StatusCodeAnalytics \
  "$HDFS_INPUT" \
  "$HDFS_OUTPUT"

echo
echo "Aggregated HTTP status-code counts:"
hdfs dfs -cat "$HDFS_OUTPUT/part-r-00000"
