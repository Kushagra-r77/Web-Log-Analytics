#!/usr/bin/env bash
# Start HDFS (NameNode + DataNode) and YARN (ResourceManager + NodeManager) on the EC2 instance.
# No SSH-to-localhost is needed because each daemon is started directly.
set -euo pipefail
# shellcheck disable=SC1091
source "$HOME/.hadoop_env"

start_if_needed() {   # start_if_needed <jps name> <command...>
  local name="$1"; shift
  if jps | grep -qw "$name"; then
    echo "$name already running"
  else
    "$@"
    echo "$name started"
  fi
}

start_if_needed NameNode        hdfs --daemon start namenode
start_if_needed DataNode        hdfs --daemon start datanode
start_if_needed ResourceManager yarn --daemon start resourcemanager
start_if_needed NodeManager     yarn --daemon start nodemanager

echo "Waiting for HDFS to leave safe mode..."
hdfs dfsadmin -safemode wait
echo "Waiting for the NodeManager to register..."
for _ in $(seq 1 60); do
  yarn node -list 2>/dev/null | grep -q RUNNING && break
  sleep 2
done
echo
jps | grep -E 'NameNode|DataNode|ResourceManager|NodeManager'
yarn node -list 2>/dev/null | tail -n +2
