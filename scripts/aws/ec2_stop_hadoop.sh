#!/usr/bin/env bash
# Stop all four Hadoop daemons cleanly.
set -uo pipefail
# shellcheck disable=SC1091
source "$HOME/.hadoop_env"
yarn --daemon stop nodemanager      || true
yarn --daemon stop resourcemanager  || true
hdfs --daemon stop datanode         || true
hdfs --daemon stop namenode         || true
jps
