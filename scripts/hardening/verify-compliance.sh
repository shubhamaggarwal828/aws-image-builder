#!/bin/bash
set -euo pipefail

HARDENING_PROFILE="${HARDENING_PROFILE:-general}"
WEB_SERVER="${WEB_SERVER:-none}"
LOGS_BUCKET="${LOGS_BUCKET:-}"
STACK_NAME="${STACK_NAME:-imagebuilder}"
AWS_REGION="${AWS_REGION:-us-east-1}"
DS_FILE="/usr/share/xml/scap/ssg/content/ssg-al2023-ds.xml"
REPORT_DIR="/tmp/compliance-reports"

echo "### Validating SSH daemon configuration..."
sudo sshd -t

echo "### Checking core services (SSM, auditd, chronyd)..."
sudo systemctl is-enabled amazon-ssm-agent
sudo systemctl is-active amazon-ssm-agent
sudo systemctl is-enabled auditd
sudo systemctl is-enabled chronyd

case "${WEB_SERVER}" in
  apache)
    sudo httpd -t
    sudo systemctl is-enabled httpd
    ;;
  nginx)
    sudo nginx -t
    sudo systemctl is-enabled nginx
    ;;
esac

if [[ "${HARDENING_PROFILE}" == "cis-level1" || "${HARDENING_PROFILE}" == "cis-level2" ]]; then
  if [[ "${HARDENING_PROFILE}" == "cis-level1" ]]; then
    PROFILE_ID="xccdf_org.ssgproject.content_profile_cis_server_l1"
  else
    PROFILE_ID="xccdf_org.ssgproject.content_profile_cis"
  fi

  mkdir -p "${REPORT_DIR}"
  echo "### Running post-reboot OpenSCAP audit scan (${PROFILE_ID})..."
  set +e
  sudo oscap xccdf eval \
    --profile "${PROFILE_ID}" \
    --results "${REPORT_DIR}/post-reboot-results.xml" \
    --report "${REPORT_DIR}/post-reboot-report.html" \
    "${DS_FILE}"
  rc=$?
  set -e

  if [[ ${rc} -ne 0 && ${rc} -ne 2 ]]; then
    echo "Error: Post-reboot OpenSCAP audit failed with exit code ${rc}" >&2
    exit "${rc}"
  fi

  if [[ -n "${LOGS_BUCKET}" ]]; then
    STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
    S3_DEST="s3://${LOGS_BUCKET}/compliance-reports/${STACK_NAME}/${HARDENING_PROFILE}/${STAMP}/"
    echo "### Uploading compliance reports to ${S3_DEST}..."
    aws s3 cp "${REPORT_DIR}/" "${S3_DEST}" --recursive --region "${AWS_REGION}"
  fi
fi

# Clean up temporary build/report files before AMI snapshot
sudo rm -rf "${REPORT_DIR}" /tmp/scripts
echo "### Validation and cleanup complete."
