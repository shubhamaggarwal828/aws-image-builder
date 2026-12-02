#!/bin/bash
set -euo pipefail

# Usage:
#   ./upload-to-s3.sh <s3-bucket> [aws-region] [s3-prefix]
# Or via environment variables:
#   S3_BUCKET=my-bucket AWS_REGION=us-east-1 ./upload-to-s3.sh

SCRIPT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
S3_BUCKET="${1:-${S3_BUCKET:-}}"
AWS_REGION="${2:-${AWS_REGION:-us-east-1}}"
S3_PREFIX="${3:-${S3_PREFIX:-imagebuilder/scripts}}"
LOCAL_SCRIPT_DIR="${SCRIPT_ROOT}/scripts"

if [[ -z "${S3_BUCKET}" ]]; then
  echo "Error: S3 bucket name is required." >&2
  echo "Usage: $0 <s3-bucket> [aws-region] [s3-prefix]" >&2
  exit 1
fi

S3_URI="s3://${S3_BUCKET}/${S3_PREFIX}"

echo "Uploading scripts directory to ${S3_URI} (region: ${AWS_REGION})..."
aws s3 cp "${LOCAL_SCRIPT_DIR}" "${S3_URI}" --recursive --region "${AWS_REGION}"

echo "Upload complete: ${S3_URI}"
echo "Deploy CloudFormation with: ScriptsBucket=${S3_BUCKET} ScriptsPrefix=${S3_PREFIX}"
