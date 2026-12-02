#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HARDENING_PROFILE="${HARDENING_PROFILE:-general}"
WEB_SERVER="${WEB_SERVER:-none}"

echo "### Build configuration: HARDENING_PROFILE=${HARDENING_PROFILE}, WEB_SERVER=${WEB_SERVER}"

echo "### Updating OS packages..."
if command -v dnf >/dev/null 2>&1; then
  sudo dnf update -y
elif command -v yum >/dev/null 2>&1; then
  sudo yum update -y
elif command -v apt-get >/dev/null 2>&1; then
  sudo apt-get update -y && sudo DEBIAN_FRONTEND=noninteractive apt-get upgrade -y
fi

# Optional web server installation
case "${WEB_SERVER}" in
  apache)
    bash "${SCRIPT_DIR}/install-apache.sh"
    ;;
  nginx)
    bash "${SCRIPT_DIR}/install-nginx.sh"
    ;;
  none|"")
    echo "### Skipping web server installation (base Golden AMI)."
    ;;
  *)
    echo "Error: Unknown WEB_SERVER '${WEB_SERVER}'. Expected none, apache, or nginx." >&2
    exit 1
    ;;
esac

# Optional database module:
# bash "${SCRIPT_DIR}/install-postgres.sh"

# Apply selected hardening profile
case "${HARDENING_PROFILE}" in
  general)
    bash "${SCRIPT_DIR}/hardening/general.sh"
    ;;
  cis-level1)
    bash "${SCRIPT_DIR}/hardening/cis-level1.sh"
    ;;
  cis-level2)
    bash "${SCRIPT_DIR}/hardening/cis-level2.sh"
    ;;
  *)
    echo "Error: Unknown HARDENING_PROFILE '${HARDENING_PROFILE}'. Expected general, cis-level1, or cis-level2." >&2
    exit 1
    ;;
esac

echo "### Build phase scripts completed."
