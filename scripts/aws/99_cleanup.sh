#!/usr/bin/env bash
# Delete everything the AWS scripts created, so nothing keeps costing credits.
# Run in AWS CloudShell:   bash scripts/aws/99_cleanup.sh
# It lists what it will delete and asks you to type DELETE first.
# DOWNLOAD YOUR RESULTS FIRST (S3 console, or: aws s3 sync s3://<processed-bucket> ./results-from-aws).
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

INSTANCE_ID="$(state_get INSTANCE_ID)"
SG_ID="$(state_get SG_ID)"
PROFILE="$(state_get INSTANCE_PROFILE)"

echo "This will PERMANENTLY delete (if present):"
echo "  - EC2 instance : ${INSTANCE_ID:-none recorded}  (and its disk)"
echo "  - Security group: ${SG_ID:-none recorded}  (only if this script created it)"
echo "  - IAM role/profile: ${IAM_ROLE_NAME} (only if this script created it)"
echo "  - S3 bucket and ALL its contents: $RAW_BUCKET"
echo "  - S3 bucket and ALL its contents: $PROCESSED_BUCKET"
read -r -p "Type DELETE to continue: " answer
[[ "$answer" == "DELETE" ]] || { echo "Cancelled. Nothing was deleted."; exit 1; }

if [[ -n "$INSTANCE_ID" ]]; then
  log "Terminating instance $INSTANCE_ID"
  aws ec2 terminate-instances --instance-ids "$INSTANCE_ID" >/dev/null || true
  aws ec2 wait instance-terminated --instance-ids "$INSTANCE_ID" || true
  state_set INSTANCE_ID ""
fi

if [[ "$(state_get SG_CREATED)" == "1" && -n "$SG_ID" ]]; then
  log "Deleting security group $SG_ID"
  for _ in 1 2 3 4 5 6; do
    aws ec2 delete-security-group --group-id "$SG_ID" 2>/dev/null && break
    sleep 10
  done
fi

if [[ "$(state_get PROFILE_CREATED)" == "1" ]]; then
  log "Deleting instance profile $PROFILE"
  aws iam remove-role-from-instance-profile --instance-profile-name "$PROFILE" --role-name "$IAM_ROLE_NAME" 2>/dev/null || true
  aws iam delete-instance-profile --instance-profile-name "$PROFILE" 2>/dev/null || true
fi
if [[ "$(state_get ROLE_CREATED)" == "1" ]]; then
  log "Deleting IAM role $IAM_ROLE_NAME"
  aws iam delete-role-policy --role-name "$IAM_ROLE_NAME" --policy-name WebLogS3Access 2>/dev/null || true
  aws iam delete-role --role-name "$IAM_ROLE_NAME" 2>/dev/null || true
fi

for b in "$RAW_BUCKET" "$PROCESSED_BUCKET"; do
  if aws s3api head-bucket --bucket "$b" 2>/dev/null; then
    log "Deleting bucket $b"
    aws s3 rb "s3://$b" --force
  fi
done

rm -f "$STATE_FILE"
echo
log "Cleanup finished. Double-check nothing is left:"
echo "  aws ec2 describe-instances --query 'Reservations[].Instances[?State.Name!=\`terminated\`].[InstanceId,State.Name]' --output text"
echo "  aws ec2 describe-volumes --query 'Volumes[].[VolumeId,State,Size]' --output text"
echo "  aws ec2 describe-addresses --query 'Addresses[].[PublicIp,AllocationId]' --output text"
echo "  aws s3 ls"
echo "Also check the Billing console -> Credits to see the remaining balance."
