#!/bin/bash
set -euo pipefail

SCRIPT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

PROFILE=""
STACK_NAME=""
IAM_STACK="imagebuilder-iam"
SG_STACK="imagebuilder-sg"
SCRIPTS_BUCKET="${SCRIPTS_BUCKET:-}"
LOGS_BUCKET="${LOGS_BUCKET:-}"
VPC_ID="${VPC_ID:-}"
SUBNET_ID="${SUBNET_ID:-}"
AWS_REGION="${AWS_REGION:-}"
ARCH="x86"
INSTANCE_TYPE=""
WEB_SERVER="none"
FAIL_ON_CVE="CRITICAL"
ENABLE_INSPECTOR="false"
TARGET_ACCOUNT_ID=""
VERSION="1.0.0"
TERMINATE_ON_FAIL="true"
SSM_PARAM=""
RUN_PIPELINE="false"
WAIT_FOR_AMI="false"

usage() {
  cat <<'EOF'
Usage: ./golden-ami.sh [--general | --cis1 | --cis2] --bucket <scripts-bucket> [options]

Hardening Profiles (choose one):
  --general                 General AL2023 hardened baseline (SSH, sysctl, auditd, chronyd)
  --cis1                    CIS AL2023 Level 1 Server (OpenSCAP remediation + audit)
  --cis2                    CIS AL2023 Level 2 Server (OpenSCAP remediation + kernel/module hardening)

Required:
  --bucket <name>           S3 bucket name for build scripts (or set SCRIPTS_BUCKET)

Networking & Region (auto-detected from default VPC if omitted):
  --vpc <vpc-id>            VPC ID for the Image Builder security group stack
  --subnet <subnet-id>      Subnet ID with outbound connectivity (IGW/NAT or SSM+S3 endpoints)
  --region <region>         AWS region (defaults to AWS CLI config or us-east-1)

Optional Pipeline & Scanning Settings:
  --logs-bucket <name>      S3 bucket for Image Builder logs, OpenSCAP & Trivy reports
  --web <none|apache|nginx> Optional web server to bake into the AMI (default: none)
  --arch <x86|arm64>        CPU architecture (default: x86)
  --instance-type <type>    Builder EC2 instance type (default: t3.micro for x86, t4g.micro for arm64)
  --fail-on-cve <level>     Trivy CVE gate before publish: NONE | CRITICAL | HIGH,CRITICAL (default: CRITICAL)
  --inspector               Enable AWS native Amazon Inspector scanning on the pipeline
  --target-account <id>     Optional secondary AWS account ID to share the Golden AMI with
  --version <semver>        Component/Recipe semantic version (default: 1.0.0)
  --stack-name <name>       Override CloudFormation pipeline stack name
  --debug-on-fail           Keep failed builder EC2 alive (TerminateInstanceOnFailure=false)

Execution & Publishing:
  --run                     Trigger Image Builder pipeline execution after CloudFormation deploy
  --wait                    Trigger and wait for build + test + CVE scan + publish, printing final AMI ID
  --ssm-param <name>        Publish resulting AMI ID to SSM Parameter Store (used with --wait)
  -h, --help                Show this help

Examples:
  ./golden-ami.sh --general --bucket my-scripts-bucket --run
  ./golden-ami.sh --cis1 --bucket my-scripts-bucket --logs-bucket my-logs --wait
  ./golden-ami.sh --cis2 --bucket my-scripts-bucket --inspector --fail-on-cve HIGH,CRITICAL --wait --ssm-param /golden-ami/al2023/cis2/latest
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --general)
      PROFILE="general"
      shift
      ;;
    --cis1)
      PROFILE="cis-level1"
      shift
      ;;
    --cis2)
      PROFILE="cis-level2"
      shift
      ;;
    --bucket)
      SCRIPTS_BUCKET="$2"
      shift 2
      ;;
    --logs-bucket)
      LOGS_BUCKET="$2"
      shift 2
      ;;
    --vpc)
      VPC_ID="$2"
      shift 2
      ;;
    --subnet)
      SUBNET_ID="$2"
      shift 2
      ;;
    --region)
      AWS_REGION="$2"
      shift 2
      ;;
    --arch)
      ARCH="$2"
      shift 2
      ;;
    --instance-type)
      INSTANCE_TYPE="$2"
      shift 2
      ;;
    --web)
      WEB_SERVER="$2"
      shift 2
      ;;
    --fail-on-cve)
      FAIL_ON_CVE="$2"
      shift 2
      ;;
    --inspector)
      ENABLE_INSPECTOR="true"
      shift
      ;;
    --target-account)
      TARGET_ACCOUNT_ID="$2"
      shift 2
      ;;
    --version)
      VERSION="$2"
      shift 2
      ;;
    --stack-name)
      STACK_NAME="$2"
      shift 2
      ;;
    --debug-on-fail)
      TERMINATE_ON_FAIL="false"
      shift
      ;;
    --ssm-param)
      SSM_PARAM="$2"
      shift 2
      ;;
    --run)
      RUN_PIPELINE="true"
      shift
      ;;
    --wait)
      RUN_PIPELINE="true"
      WAIT_FOR_AMI="true"
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Error: Unknown flag '$1'" >&2
      usage
      exit 1
      ;;
  esac
done

if [[ -z "${PROFILE}" ]]; then
  echo "Error: Choose one profile flag: --general, --cis1, or --cis2." >&2
  usage
  exit 1
fi

if [[ -z "${SCRIPTS_BUCKET}" ]]; then
  echo "Error: --bucket <scripts-bucket> (or SCRIPTS_BUCKET env var) is required." >&2
  usage
  exit 1
fi

if [[ -z "${AWS_REGION}" ]]; then
  AWS_REGION="$(aws configure get region 2>/dev/null || echo "us-east-1")"
fi

if [[ -z "${STACK_NAME}" ]]; then
  case "${PROFILE}" in
    general)    STACK_NAME="al2023-general" ;;
    cis-level1) STACK_NAME="al2023-cis1" ;;
    cis-level2) STACK_NAME="al2023-cis2" ;;
  esac
fi

if [[ -z "${INSTANCE_TYPE}" ]]; then
  if [[ "${ARCH}" == "arm64" ]]; then
    INSTANCE_TYPE="t4g.micro"
  else
    INSTANCE_TYPE="t3.micro"
  fi
fi

# Auto-detect default VPC & subnet if not explicitly passed
if [[ -z "${VPC_ID}" ]]; then
  VPC_ID="$(aws ec2 describe-vpcs \
    --region "${AWS_REGION}" \
    --filters Name=isDefault,Values=true \
    --query 'Vpcs[0].VpcId' \
    --output text)"
  if [[ -z "${VPC_ID}" || "${VPC_ID}" == "None" ]]; then
    echo "Error: No default VPC found in ${AWS_REGION}. Pass --vpc and --subnet explicitly." >&2
    exit 1
  fi
  echo "Using default VPC: ${VPC_ID}"
fi

if [[ -z "${SUBNET_ID}" ]]; then
  SUBNET_ID="$(aws ec2 describe-subnets \
    --region "${AWS_REGION}" \
    --filters "Name=vpc-id,Values=${VPC_ID}" \
    --query 'Subnets[0].SubnetId' \
    --output text)"
  if [[ -z "${SUBNET_ID}" || "${SUBNET_ID}" == "None" ]]; then
    echo "Error: No subnet found in VPC ${VPC_ID}. Pass --subnet explicitly." >&2
    exit 1
  fi
  echo "Using subnet: ${SUBNET_ID}"
fi

echo "=== 1/4 Uploading scripts to s3://${SCRIPTS_BUCKET}/imagebuilder/scripts (${AWS_REGION}) ==="
"${SCRIPT_ROOT}/upload-to-s3.sh" "${SCRIPTS_BUCKET}" "${AWS_REGION}"

echo "=== 2/4 Deploying IAM stack (${IAM_STACK}) ==="
aws cloudformation deploy \
  --region "${AWS_REGION}" \
  --template-file "${SCRIPT_ROOT}/cloudformation/iam.yml" \
  --stack-name "${IAM_STACK}" \
  --capabilities CAPABILITY_IAM \
  --parameter-overrides \
    "ScriptsBucket=${SCRIPTS_BUCKET}" \
    "LogsBucket=${LOGS_BUCKET}"

echo "=== 3/4 Deploying Security Group stack (${SG_STACK}) ==="
aws cloudformation deploy \
  --region "${AWS_REGION}" \
  --template-file "${SCRIPT_ROOT}/cloudformation/security-group.yml" \
  --stack-name "${SG_STACK}" \
  --parameter-overrides \
    "vpcId=${VPC_ID}"

echo "=== 4/4 Deploying Image Builder pipeline (${STACK_NAME}, profile=${PROFILE}) ==="
aws cloudformation deploy \
  --region "${AWS_REGION}" \
  --template-file "${SCRIPT_ROOT}/cloudformation/builder.yml" \
  --stack-name "${STACK_NAME}" \
  --parameter-overrides \
    "iamStack=${IAM_STACK}" \
    "sgStack=${SG_STACK}" \
    "SubnetId=${SUBNET_ID}" \
    "Architecture=${ARCH}" \
    "HardeningProfile=${PROFILE}" \
    "WebServer=${WEB_SERVER}" \
    "FailOnCveSeverity=${FAIL_ON_CVE}" \
    "EnableInspectorScan=${ENABLE_INSPECTOR}" \
    "ScriptsBucket=${SCRIPTS_BUCKET}" \
    "LogsBucket=${LOGS_BUCKET}" \
    "TargetAccountId=${TARGET_ACCOUNT_ID}" \
    "InstanceType=${INSTANCE_TYPE}" \
    "TerminateInstanceOnFailure=${TERMINATE_ON_FAIL}" \
    "Version=${VERSION}"

PIPELINE_ARN="$(aws cloudformation describe-stacks \
  --region "${AWS_REGION}" \
  --stack-name "${STACK_NAME}" \
  --query "Stacks[0].Outputs[?OutputKey=='PipelineArn'].OutputValue" \
  --output text)"

echo "Pipeline ready: ${PIPELINE_ARN}"

if [[ "${RUN_PIPELINE}" != "true" ]]; then
  echo "Tip: Run with --run or --wait to build, test, scan, and publish the Golden AMI."
  exit 0
fi

echo "=== Triggering Image Builder pipeline execution ==="
IMAGE_BUILD_ARN="$(aws imagebuilder start-image-pipeline-execution \
  --region "${AWS_REGION}" \
  --image-pipeline-arn "${PIPELINE_ARN}" \
  --query 'imageBuildVersionArn' \
  --output text)"

echo "Build started: ${IMAGE_BUILD_ARN}"
echo "CloudWatch Logs: /aws/imagebuilder/${STACK_NAME}-recipe"

if [[ "${WAIT_FOR_AMI}" != "true" ]]; then
  exit 0
fi

echo "=== Waiting for build -> validate -> test/CVE scan -> publish ==="
LAST_STATUS=""
while true; do
  STATUS="$(aws imagebuilder get-image \
    --region "${AWS_REGION}" \
    --image-build-version-arn "${IMAGE_BUILD_ARN}" \
    --query 'image.state.status' \
    --output text)"

  if [[ "${STATUS}" != "${LAST_STATUS}" ]]; then
    echo "[$(date -u +%H:%M:%SZ)] Image status: ${STATUS}"
    LAST_STATUS="${STATUS}"
  fi

  case "${STATUS}" in
    AVAILABLE)
      break
      ;;
    FAILED|CANCELLED|DELETED)
      REASON="$(aws imagebuilder get-image \
        --region "${AWS_REGION}" \
        --image-build-version-arn "${IMAGE_BUILD_ARN}" \
        --query 'image.state.reason' \
        --output text)"
      echo "Build ended with status ${STATUS}: ${REASON}" >&2
      exit 1
      ;;
  esac

  sleep 20
done

AMI_ID="$(aws imagebuilder get-image \
  --region "${AWS_REGION}" \
  --image-build-version-arn "${IMAGE_BUILD_ARN}" \
  --query "image.outputResources.amis[?region=='${AWS_REGION}'].image | [0]" \
  --output text)"

echo "Golden AMI published: ${AMI_ID} (region: ${AWS_REGION})"

if [[ -n "${SSM_PARAM}" ]]; then
  aws ssm put-parameter \
    --region "${AWS_REGION}" \
    --name "${SSM_PARAM}" \
    --value "${AMI_ID}" \
    --type String \
    --overwrite >/dev/null
  echo "Updated SSM Parameter ${SSM_PARAM} -> ${AMI_ID}"
fi
