#!/bin/bash
set -euo pipefail

HARDENING_PROFILE="${HARDENING_PROFILE:-general}"
FAIL_ON_CVE="${FAIL_ON_CVE:-CRITICAL}"
LOGS_BUCKET="${LOGS_BUCKET:-}"
STACK_NAME="${STACK_NAME:-imagebuilder}"
AWS_REGION="${AWS_REGION:-us-east-1}"
REPORT_DIR="/tmp/vuln-reports"

mkdir -p "${REPORT_DIR}"

echo "### Installing Trivy vulnerability scanner on test instance..."
if ! command -v trivy >/dev/null 2>&1; then
  curl -sfL https://raw.githubusercontent.com/aquasecurity/trivy/main/contrib/install.sh | sudo sh -s -- -b /usr/local/bin
fi

echo "### Running Trivy filesystem vulnerability scan..."
# Always generate human-readable table + JSON report first
set +e
trivy rootfs \
  --scanners vuln \
  --ignore-unfixed \
  --format table \
  --output "${REPORT_DIR}/trivy-vuln-report.txt" \
  /
trivy rootfs \
  --scanners vuln \
  --ignore-unfixed \
  --format json \
  --output "${REPORT_DIR}/trivy-vuln-report.json" \
  /
set -e

echo "### Vulnerability summary (top 60 lines):"
head -n 60 "${REPORT_DIR}/trivy-vuln-report.txt" || true

if [[ -n "${LOGS_BUCKET}" ]]; then
  STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
  S3_DEST="s3://${LOGS_BUCKET}/vuln-reports/${STACK_NAME}/${HARDENING_PROFILE}/${STAMP}/"
  echo "### Uploading Trivy reports to ${S3_DEST}..."
  aws s3 cp "${REPORT_DIR}/" "${S3_DEST}" --recursive --region "${AWS_REGION}"
fi

if [[ "${FAIL_ON_CVE}" != "NONE" && -n "${FAIL_ON_CVE}" ]]; then
  echo "### Enforcing vulnerability gate (FAIL_ON_CVE=${FAIL_ON_CVE}, ignoring unfixed CVEs)..."
  trivy rootfs \
    --scanners vuln \
    --ignore-unfixed \
    --severity "${FAIL_ON_CVE}" \
    --exit-code 1 \
    /
  echo "### Vulnerability gate PASSED (no fixable ${FAIL_ON_CVE} CVEs found)."
else
  echo "### Vulnerability gate disabled (FAIL_ON_CVE=NONE); report-only mode."
fi

rm -rf "${REPORT_DIR}"
