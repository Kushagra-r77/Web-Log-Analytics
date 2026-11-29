#!/usr/bin/env bash
# Performance evaluation: run jobs on 1x, 2x, 4x ... copies of the NASA data.
#
# IMPORTANT: scale 1 is the real NASA data. Scales above 1 are SYNTHETIC: the
# two NASA files are copied N times inside HDFS (a bigger input of identical
# records). Report them as "replicated NASA data", never as new real data.
#
#   ./scripts/run_scaling_benchmark.sh                       # scales 1 2 4, two jobs
#   SCALES="1 2 4 8" ./scripts/run_scaling_benchmark.sh      # bigger (needs ~3 GB free HDFS space at 8x)
#   BENCH_JOBS="StatusCodeAnalytics HourlyTrafficAnalytics BandwidthAnalytics" ./scripts/run_scaling_benchmark.sh
#   REPEATS=3 ./scripts/run_scaling_benchmark.sh             # repeat each run, average later
#   KEEP_BENCH=1 ...                                         # keep the synthetic data in HDFS
#
# Produces:
#   results/performance_scaling.csv
#   results/performance_environment.txt
#   results/performance_scaling.svg      (chart, via scripts/plot_performance.py)
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

SCALES="${SCALES:-1 2 4}"
BENCH_JOBS="${BENCH_JOBS:-StatusCodeAnalytics BandwidthAnalytics}"
REPEATS="${REPEATS:-1}"
BENCH_BASE="$HDFS_BASE/bench"
CSV="$RESULTS_DIR/performance_scaling.csv"

require_hadoop
build_jar
ensure_input_in_hdfs
mkdir -p "$RESULTS_DIR/logs"

# ---- record the environment so results can be interpreted later ----------
{
  echo "date:            $(date -Is)"
  echo "host:            $(hostname)"
  echo "cpu cores:       $(nproc)"
  echo "memory (MB):     $(free -m | awk '/^Mem:/ {print $2}')"
  echo "java:            $("${JAVA_HOME:+$JAVA_HOME/bin/}java" -version 2>&1 | head -1)"
  echo "hadoop:          $(hadoop version | head -1)"
  echo "scales:          $SCALES"
  echo "jobs:            $BENCH_JOBS"
  echo "repeats:         $REPEATS"
  echo "hdfs replication: $(hdfs getconf -confKey dfs.replication 2>/dev/null || echo '?')"
  echo "hdfs block size:  $(hdfs getconf -confKey dfs.blocksize 2>/dev/null || echo '?')"
} > "$RESULTS_DIR/performance_environment.txt"
cat "$RESULTS_DIR/performance_environment.txt"
echo

[[ -f "$CSV" ]] || echo "timestamp,job,scale,dataset,input_mb,input_records,map_tasks,reduce_tasks,wall_seconds,throughput_mb_per_s" > "$CSV"

base_bytes="$(hdfs dfs -du -s "$HDFS_INPUT" | awk '{print $1}')"
hdfs dfs -rm -r -skipTrash "$BENCH_BASE" >/dev/null 2>&1 || true
hdfs dfs -mkdir -p "$BENCH_BASE"

for scale in $SCALES; do
  need=$((base_bytes * scale))
  free="$(hdfs dfs -df "$HDFS_BASE" | awk 'NR==2 {print $4}')"
  if (( scale > 1 && need * 2 > free )); then
    log "Skipping scale ${scale}x: needs ~$((need / 1024 / 1024)) MB but only $((free / 1024 / 1024)) MB free in HDFS."
    continue
  fi

  if (( scale == 1 )); then
    input="$HDFS_INPUT"
    dataset="NASA_original"
  else
    input="$BENCH_BASE/in_x$scale"
    dataset="synthetic_replica_x$scale"
    hdfs dfs -mkdir -p "$input"
    log "Building synthetic ${scale}x input (copying the NASA files $scale times inside HDFS)..."
    for ((i = 1; i <= scale; i++)); do
      while read -r f; do
        hdfs dfs -cp -f "$f" "$input/copy${i}_$(basename "$f")"
      done < <(hdfs dfs -ls "$HDFS_INPUT" | awk '$NF ~ /\.log$/ {print $NF}')
    done
  fi
  input_bytes="$(hdfs dfs -du -s "$input" | awk '{print $1}')"
  input_mb="$(awk -v b="$input_bytes" 'BEGIN {printf "%.1f", b / 1048576}')"

  for class_name in $BENCH_JOBS; do
    for ((rep = 1; rep <= REPEATS; rep++)); do
      out="$BENCH_BASE/out_${class_name}_x${scale}_r${rep}"
      log_file="$RESULTS_DIR/logs/bench_${class_name}_x${scale}_r${rep}.log"
      hdfs dfs -rm -r -skipTrash "$out" >/dev/null 2>&1 || true

      log "$class_name  scale=${scale}x  input=${input_mb} MB  (run $rep/$REPEATS)"
      start="$(now)"
      if ! hadoop jar "$JAR" "com.webloganalytics.jobs.$class_name" "$input" "$out" > "$log_file" 2>&1; then
        die "$class_name failed at scale ${scale}x. See $log_file"
      fi
      end="$(now)"

      secs="$(elapsed "$start" "$end")"
      maps="$(job_counter "$log_file" "Launched map tasks")"
      reds="$(job_counter "$log_file" "Launched reduce tasks")"
      recs="$(job_counter "$log_file" "Map input records")"
      thr="$(awk -v mb="$input_mb" -v s="$secs" 'BEGIN { printf "%.1f", (s > 0 ? mb / s : 0) }')"
      echo "$(date -Is),$class_name,$scale,$dataset,$input_mb,$recs,$maps,$reds,$secs,$thr" >> "$CSV"
      log "   -> ${secs}s, $maps map tasks, $recs records, ${thr} MB/s"
      hdfs dfs -rm -r -skipTrash "$out" >/dev/null 2>&1 || true
    done
  done

  if (( scale > 1 )) && [[ "${KEEP_BENCH:-0}" != "1" ]]; then
    hdfs dfs -rm -r -skipTrash "$input" >/dev/null 2>&1 || true
  fi
done

[[ "${KEEP_BENCH:-0}" == "1" ]] || hdfs dfs -rm -r -skipTrash "$BENCH_BASE" >/dev/null 2>&1 || true

echo
log "Results: $CSV"
column -s, -t "$CSV" 2>/dev/null || cat "$CSV"
python3 "$PROJECT_ROOT/scripts/plot_performance.py" --csv "$CSV" --out "$RESULTS_DIR/performance_scaling.svg" || true
