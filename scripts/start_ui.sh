#!/usr/bin/env bash
# Starts the control panel + dashboard on http://localhost:8080 (127.0.0.1 only).
# Usage: bash scripts/start_ui.sh [--port 8080] [--mode auto|local|ec2]
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
[ -f "$HOME/.hadoop_env" ] && source "$HOME/.hadoop_env" 2>/dev/null || true
if ! command -v hadoop >/dev/null 2>&1 && [ -d "$HOME/hadoop" ]; then
  export HADOOP_HOME="$HOME/hadoop"; export PATH="$HADOOP_HOME/bin:$HADOOP_HOME/sbin:$PATH"
fi
command -v python3 >/dev/null || { echo "python3 is required"; exit 1; }
echo "Web Log Analytics UI -> http://localhost:${UI_PORT:-8080}   (Ctrl+C to stop)"
exec python3 ui/server.py "$@"
