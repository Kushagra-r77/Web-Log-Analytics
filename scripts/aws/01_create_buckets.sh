#!/usr/bin/env bash
# Create the two PRIVATE S3 buckets (raw logs, processed results).
# Run in AWS CloudShell:   bash scripts/aws/01_create_buckets.sh
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

create_bucket() {
  local b="$1"
  if aws s3api head-bucket --bucket "$b" 2>/dev/null; then
    log "Bucket already exists (yours): $b"
  else
    log "Creating bucket $b in $REGION"
    if [[ "$REGION" == "us-east-1" ]]; then
      aws s3api create-bucket --bucket "$b" >/dev/null
    else
      aws s3api create-bucket --bucket "$b" \
        --create-bucket-configuration "LocationConstraint=$REGION" >/dev/null
    fi
  fi
  aws s3api put-public-access-block --bucket "$b" --public-access-block-configuration \
    BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true
  aws s3api put-bucket-encryption --bucket "$b" --server-side-encryption-configuration \
    '{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"AES256"}}]}'
}

create_bucket "$RAW_BUCKET"
create_bucket "$PROCESSED_BUCKET"
state_set RAW_BUCKET "$RAW_BUCKET"
state_set PROCESSED_BUCKET "$PROCESSED_BUCKET"

cat <<MSG

Both buckets are private, encrypted, and block all public access.

  RAW_BUCKET=$RAW_BUCKET
  PROCESSED_BUCKET=$PROCESSED_BUCKET

NEXT: put the two NASA .gz files into the raw bucket under the folder  nasa/
  - Easiest: S3 console -> $RAW_BUCKET -> Create folder 'nasa' -> Upload the two files
  - Or in CloudShell (after Actions -> Upload file):
        aws s3 cp NASA_access_log_Jul95.gz s3://$RAW_BUCKET/nasa/
        aws s3 cp NASA_access_log_Aug95.gz s3://$RAW_BUCKET/nasa/
MSG
