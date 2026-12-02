#!/bin/bash
set -euo pipefail

echo "Installing Apache HTTP Server..."
if command -v dnf >/dev/null 2>&1; then
  sudo dnf install -y httpd
  sudo systemctl enable httpd
elif command -v yum >/dev/null 2>&1; then
  sudo yum install -y httpd
  sudo systemctl enable httpd
elif command -v apt-get >/dev/null 2>&1; then
  sudo apt-get install -y apache2
  sudo systemctl enable apache2
else
  echo "Error: Unsupported package manager." >&2
  exit 1
fi
