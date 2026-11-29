#!/usr/bin/env bash
# Shared helpers for the scripts in scripts/aws/ that run in AWS CloudShell
# (or any shell with the AWS CLI signed in). Source it; do not run it.

AWS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
STATE_FILE="$AWS_DIR/.state"

log() { printf '[%s] %s\n' "$(date +%H:%M:%S)" "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

if [[ -f "$AWS_DIR/aws.env" ]]; then
  # shellcheck disable=SC1091
  source "$AWS_DIR/aws.env"
else
  die "scripts/aws/aws.env not found. Run:  cp scripts/aws/aws.env.example scripts/aws/aws.env  and edit it."
fi

command -v aws >/dev/null 2>&1 || die "AWS CLI not found. Use AWS CloudShell (the >_ icon in the AWS console)."
export AWS_DEFAULT_REGION="${REGION:?REGION is not set in aws.env}"
export AWS_PAGER=""

ACCOUNT_ID="$(aws sts get-caller-identity --query Account --output text 2>/dev/null)" \
  || die "The AWS CLI is not signed in. In CloudShell this works automatically; elsewhere run 'aws configure'."

RAW_BUCKET="${RAW_BUCKET:-weblog-raw-${ACCOUNT_ID}-${REGION}}"
PROCESSED_BUCKET="${PROCESSED_BUCKET:-weblog-processed-${ACCOUNT_ID}-${REGION}}"

state_set() {   # state_set KEY VALUE
  touch "$STATE_FILE"
  grep -v "^$1=" "$STATE_FILE" > "$STATE_FILE.tmp" || true
  echo "$1=$2" >> "$STATE_FILE.tmp"
  mv "$STATE_FILE.tmp" "$STATE_FILE"
}
state_get() {   # state_get KEY
  [[ -f "$STATE_FILE" ]] && grep "^$1=" "$STATE_FILE" | tail -1 | cut -d= -f2- || true
}
