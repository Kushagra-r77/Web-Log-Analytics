#!/usr/bin/env bash
# Save a copy of the Hadoop configuration that actually ran your local jobs,
# so the repository documents exactly how the pseudo-distributed cluster was set up.
#
#   ./scripts/archive_local_config.sh
#
# Copies the four *-site.xml files and hadoop-env.sh into config/hadoop/local-as-run/.
# (These files contain no passwords or keys.)
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

CONF="${HADOOP_CONF_DIR:-$HOME/hadoop/etc/hadoop}"
DEST="$PROJECT_ROOT/config/hadoop/local-as-run"
[[ -d "$CONF" ]] || die "Hadoop config folder not found: $CONF (set HADOOP_CONF_DIR)."

mkdir -p "$DEST"
for f in core-site.xml hdfs-site.xml mapred-site.xml yarn-site.xml hadoop-env.sh; do
  if [[ -f "$CONF/$f" ]]; then
    cp "$CONF/$f" "$DEST/$f"
    log "Saved $f"
  else
    log "Not found (skipped): $f"
  fi
done

{
  echo "Hadoop:  $(hadoop version 2>/dev/null | head -1 || echo unknown)"
  echo "Java:    $(java -version 2>&1 | head -1)"
  echo "OS:      $(. /etc/os-release && echo "$PRETTY_NAME") on $(uname -r)"
  echo "Saved:   $(date -Is)"
} > "$DEST/ENVIRONMENT.txt"
log "Done. Files are in $DEST"
