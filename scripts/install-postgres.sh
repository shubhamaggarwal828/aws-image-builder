#!/bin/bash
set -euo pipefail

echo "Installing PostgreSQL..."
if command -v dnf >/dev/null 2>&1; then
  sudo dnf install -y postgresql15 postgresql15-server
  sudo postgresql-setup --initdb
  sudo systemctl enable postgresql
elif command -v yum >/dev/null 2>&1; then
  sudo yum install -y postgresql-server postgresql
  sudo postgresql-setup initdb
  sudo systemctl enable postgresql
elif command -v apt-get >/dev/null 2>&1; then
  sudo apt-get install -y postgresql postgresql-contrib
  sudo systemctl enable postgresql
else
  echo "Error: Unsupported package manager." >&2
  exit 1
fi
