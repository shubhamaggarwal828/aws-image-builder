#!/bin/bash
set -euo pipefail

echo "Installing Nginx..."
if command -v dnf >/dev/null 2>&1; then
  sudo dnf install -y nginx
  sudo systemctl enable nginx
elif command -v yum >/dev/null 2>&1; then
  sudo amazon-linux-extras install -y nginx1 2>/dev/null || sudo yum install -y nginx
  sudo systemctl enable nginx
elif command -v apt-get >/dev/null 2>&1; then
  sudo apt-get install -y nginx
  sudo systemctl enable nginx
else
  echo "Error: Unsupported package manager." >&2
  exit 1
fi
