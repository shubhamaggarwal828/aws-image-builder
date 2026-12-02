#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DS_FILE="/usr/share/xml/scap/ssg/content/ssg-al2023-ds.xml"
PROFILE_ID="xccdf_org.ssgproject.content_profile_cis_server_l1"
REPORT_DIR="/tmp/compliance-reports"

echo "### Running General baseline before CIS Level 1..."
bash "${SCRIPT_DIR}/general.sh"

echo "### Installing OpenSCAP scanner and SCAP Security Guide..."
sudo dnf install -y openscap-scanner scap-security-guide

if [[ ! -f "${DS_FILE}" ]]; then
  echo "Error: Expected AL2023 SCAP datastream not found at ${DS_FILE}" >&2
  exit 1
fi

mkdir -p "${REPORT_DIR}"

echo "### Applying CIS Level 1 Server remediation (${PROFILE_ID})..."
set +e
sudo oscap xccdf eval \
  --profile "${PROFILE_ID}" \
  --remediate \
  --results "${REPORT_DIR}/cis-l1-remediate-results.xml" \
  --report "${REPORT_DIR}/cis-l1-remediate-report.html" \
  "${DS_FILE}"
rc=$?
set -e

# Exit code 0 = fully compliant; 2 = scan ran cleanly with non-applicable/remaining findings; 1 = fatal error
if [[ ${rc} -ne 0 && ${rc} -ne 2 ]]; then
  echo "Error: OpenSCAP remediation failed with exit code ${rc}" >&2
  exit "${rc}"
fi

# Re-assert SSM Agent and SSH key-based access stay enabled after remediation
sudo systemctl enable amazon-ssm-agent || true
sudo systemctl enable sshd || true

echo "### CIS Level 1 remediation complete. Reports written to ${REPORT_DIR}."
