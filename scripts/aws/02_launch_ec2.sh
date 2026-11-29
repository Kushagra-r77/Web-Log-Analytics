#!/usr/bin/env bash
# Create (personal account) the IAM role, a locked-down security group, and launch ONE Ubuntu 24.04 EC2 instance.
# Run in AWS CloudShell after 01_create_buckets.sh:   bash scripts/aws/02_launch_ec2.sh
#
# Safety choices made by this script:
#   * Security group allows SSH (22) ONLY from MY_IP_CIDR. Nothing else is opened.
#   * The instance uses an IAM role (no access keys anywhere) limited to the two project buckets.
#   * IMDSv2 is required on the instance.
#   * The disk is deleted when the instance is terminated.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

[[ -n "${MY_IP_CIDR:-}" ]] || die "Set MY_IP_CIDR in aws.env (your public IP + /32, e.g. 203.0.113.25/32)."
[[ "$MY_IP_CIDR" == */32 ]] || die "MY_IP_CIDR must end in /32 (a single address). Got: $MY_IP_CIDR"
[[ "$MY_IP_CIDR" != "0.0.0.0/0" ]] || die "Refusing to open SSH to the whole internet."
if [[ -n "$(state_get INSTANCE_ID)" ]]; then
  die "An instance is already recorded in .state ($(state_get INSTANCE_ID)). Run 99_cleanup.sh first, or delete the INSTANCE_ID line if it is gone."
fi

aws ec2 describe-key-pairs --key-names "$KEY_NAME" >/dev/null 2>&1 \
  || die "Key pair '$KEY_NAME' does not exist in $REGION. Create it in the EC2 console (Key pairs -> Create, type RSA, format .pem) and download the .pem file."

# ---- 1. Instance type: free-plan-eligible, x86, >= 3.8 GB RAM ---------------
if [[ -z "${INSTANCE_TYPE:-}" ]]; then
  INSTANCE_TYPE="$(aws ec2 describe-instance-types \
      --filters Name=free-tier-eligible,Values=true \
      --query 'InstanceTypes[].[InstanceType,MemoryInfo.SizeInMiB,ProcessorInfo.SupportedArchitectures[0]]' \
      --output text 2>/dev/null \
    | awk '$3=="x86_64" && $2>=3800 {print $2, $1}' | sort -n | head -1 | awk '{print $2}')" || true
  if [[ -z "$INSTANCE_TYPE" ]]; then
    INSTANCE_TYPE="t3.medium"
    log "No free-tier-eligible type with >= 3.8 GB RAM reported here; falling back to $INSTANCE_TYPE (the largest the AWS Academy sandbox allows)."
  fi
fi
log "Instance type: $INSTANCE_TYPE"

# ---- 2. Ubuntu 24.04 AMI (Canonical's official public parameter, then fallback) ----
AMI_ID="$(aws ssm get-parameter \
    --name /aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id \
    --query Parameter.Value --output text 2>/dev/null)" || AMI_ID=""
if [[ -z "$AMI_ID" || "$AMI_ID" == "None" ]]; then
  AMI_ID="$(aws ec2 describe-images --owners 099720109477 \
      --filters 'Name=name,Values=ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-*' 'Name=state,Values=available' \
      --query 'sort_by(Images,&CreationDate)[-1].ImageId' --output text)"
fi
[[ -n "$AMI_ID" && "$AMI_ID" != "None" ]] || die "Could not find an Ubuntu 24.04 AMI in $REGION."
log "AMI: $AMI_ID"

# ---- 3. IAM role + instance profile (personal accounts only) -----------------
PROFILE="${IAM_INSTANCE_PROFILE:-}"
if [[ -z "$PROFILE" ]]; then
  PROFILE="$IAM_ROLE_NAME"
  if aws iam get-role --role-name "$IAM_ROLE_NAME" >/dev/null 2>&1; then
    log "IAM role already exists: $IAM_ROLE_NAME"
  else
    log "Creating IAM role $IAM_ROLE_NAME (S3 access to the two project buckets only)"
    aws iam create-role --role-name "$IAM_ROLE_NAME" \
      --assume-role-policy-document "file://$AWS_DIR/policies/ec2-trust-policy.json" >/dev/null
    state_set ROLE_CREATED 1
  fi
  sed -e "s/__RAW_BUCKET__/$RAW_BUCKET/g" -e "s/__PROCESSED_BUCKET__/$PROCESSED_BUCKET/g" \
      "$AWS_DIR/policies/ec2-s3-policy.json.template" > "$AWS_DIR/.policy.json"
  aws iam put-role-policy --role-name "$IAM_ROLE_NAME" --policy-name WebLogS3Access \
    --policy-document "file://$AWS_DIR/.policy.json"
  rm -f "$AWS_DIR/.policy.json"
  if ! aws iam get-instance-profile --instance-profile-name "$PROFILE" >/dev/null 2>&1; then
    aws iam create-instance-profile --instance-profile-name "$PROFILE" >/dev/null
    aws iam add-role-to-instance-profile --instance-profile-name "$PROFILE" --role-name "$IAM_ROLE_NAME"
    state_set PROFILE_CREATED 1
    log "Waiting 15 s for IAM to propagate..."
    sleep 15
  fi
fi
state_set INSTANCE_PROFILE "$PROFILE"

# ---- 4. Security group: SSH from my IP only ----------------------------------
VPC_ID="$(aws ec2 describe-vpcs --filters Name=isDefault,Values=true --query 'Vpcs[0].VpcId' --output text)"
[[ -n "$VPC_ID" && "$VPC_ID" != "None" ]] || die "No default VPC in $REGION."
SG_ID="$(aws ec2 describe-security-groups \
    --filters Name=group-name,Values=weblog-hadoop-sg Name=vpc-id,Values="$VPC_ID" \
    --query 'SecurityGroups[0].GroupId' --output text 2>/dev/null)" || SG_ID=""
if [[ -z "$SG_ID" || "$SG_ID" == "None" ]]; then
  SG_ID="$(aws ec2 create-security-group --group-name weblog-hadoop-sg \
      --description "WebLog Hadoop - SSH from one IP only" --vpc-id "$VPC_ID" \
      --query GroupId --output text)"
  state_set SG_CREATED 1
fi
state_set SG_ID "$SG_ID"
aws ec2 authorize-security-group-ingress --group-id "$SG_ID" \
  --protocol tcp --port 22 --cidr "$MY_IP_CIDR" >/dev/null 2>&1 \
  || log "(SSH rule for $MY_IP_CIDR already present)"
log "Security group: $SG_ID  (SSH from $MY_IP_CIDR only)"

# ---- 5. Launch -------------------------------------------------------------
log "Launching instance..."
INSTANCE_ID="$(aws ec2 run-instances \
    --image-id "$AMI_ID" --instance-type "$INSTANCE_TYPE" --count 1 \
    --key-name "$KEY_NAME" --security-group-ids "$SG_ID" \
    --iam-instance-profile "Name=$PROFILE" \
    --metadata-options HttpTokens=required,HttpEndpoint=enabled \
    --block-device-mappings "[{\"DeviceName\":\"/dev/sda1\",\"Ebs\":{\"VolumeSize\":${DISK_GB:-30},\"VolumeType\":\"gp3\",\"DeleteOnTermination\":true}}]" \
    --tag-specifications 'ResourceType=instance,Tags=[{Key=Name,Value=weblog-hadoop}]' 'ResourceType=volume,Tags=[{Key=Name,Value=weblog-hadoop}]' \
    --query 'Instances[0].InstanceId' --output text)"
state_set INSTANCE_ID "$INSTANCE_ID"
log "Instance $INSTANCE_ID launched. Waiting until it is running..."
aws ec2 wait instance-running --instance-ids "$INSTANCE_ID"
DNS="$(aws ec2 describe-instances --instance-ids "$INSTANCE_ID" \
    --query 'Reservations[0].Instances[0].PublicDnsName' --output text)"

cat <<MSG

Instance is running.
  Instance ID : $INSTANCE_ID
  Type        : $INSTANCE_TYPE
  Public DNS  : $DNS

Wait ~1 minute, then connect from your laptop (WSL/Ubuntu terminal):
  mkdir -p ~/.ssh && cp /path/to/${KEY_NAME}.pem ~/.ssh/ && chmod 400 ~/.ssh/${KEY_NAME}.pem
  ssh -i ~/.ssh/${KEY_NAME}.pem ubuntu@$DNS

On the instance:
  git clone <your repository URL> WebLogAnalytics && cd WebLogAnalytics
  bash scripts/aws/ec2_setup.sh
Bucket names for later:
  export RAW_BUCKET=$RAW_BUCKET
  export PROCESSED_BUCKET=$PROCESSED_BUCKET
MSG
