#!/usr/bin/env bash
# Run all five MapReduce analytics jobs on the NASA logs, one after another.
#
#   ./scripts/run_all_jobs.sh                 # build, upload input if needed, run jobs
#   SKIP_BUILD=1 ./scripts/run_all_jobs.sh    # reuse the existing jar
#   SKIP_TESTS=1 ./scripts/run_all_jobs.sh    # build without unit tests (faster)
#
# Produces:
#   HDFS  /webloganalytics/output/<job>/part-r-00000
#   results/logs/<job>.log                    full Hadoop console output per job
#   results/performance_nasa_run.csv          time / tasks / records per job
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

require_hadoop
build_jar
ensure_input_in_hdfs

mkdir -p "$RESULTS_DIR/logs"
CSV="$RESULTS_DIR/performance_nasa_run.csv"
echo "job,wall_seconds,map_tasks,reduce_tasks,input_records,input_bytes,hdfs_output" > "$CSV"

for entry in "${ALL_JOBS[@]}"; do
  out_name="${entry%%|*}"
  class_name="${entry##*|}"
  out_path="$HDFS_OUT/$out_name"
  log_file="$RESULTS_DIR/logs/$out_name.log"

  if hdfs dfs -test -e "$out_path"; then
    hdfs dfs -rm -r -skipTrash "$out_path" >/dev/null
  fi

  log "Running $class_name -> $out_path"
  start="$(now)"
  if ! hadoop jar "$JAR" "com.webloganalytics.jobs.$class_name" "$HDFS_INPUT" "$out_path" 2>&1 | tee "$log_file"; then
    die "$class_name failed. See $log_file"
  fi
  end="$(now)"

  secs="$(elapsed "$start" "$end")"
  maps="$(job_counter "$log_file" "Launched map tasks")"
  reds="$(job_counter "$log_file" "Launched reduce tasks")"
  recs="$(job_counter "$log_file" "Map input records")"
  bytes="$(job_counter "$log_file" "Bytes Read")"
  echo "$class_name,$secs,$maps,$reds,$recs,$bytes,$out_path" >> "$CSV"
  log "$class_name finished in ${secs}s (maps=$maps, reduces=$reds, records=$recs)"
done

echo
log "All jobs finished. Timing table:"
column -s, -t "$CSV" 2>/dev/null || cat "$CSV"
echo
log "Next: ./scripts/collect_results.sh   (exports outputs from HDFS and builds the CSV reports)"
