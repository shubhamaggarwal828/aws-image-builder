#!/bin/bash
set -euo pipefail

echo "### Applying General Hardening baseline (AL2023)..."

# 1. Harden SSH daemon configuration
if [[ -f /etc/ssh/sshd_config ]]; then
  sudo tee /etc/ssh/sshd_config.d/99-golden-ami.conf >/dev/null <<'EOF'
PermitRootLogin no
PasswordAuthentication no
PermitEmptyPasswords no
KbdInteractiveAuthentication no
X11Forwarding no
MaxAuthTries 4
ClientAliveInterval 300
ClientAliveCountMax 2
AllowTcpForwarding no
EOF
fi

# 2. Harden kernel / network sysctl defaults
sudo tee /etc/sysctl.d/99-golden-ami-hardening.conf >/dev/null <<'EOF'
# Network hardening
net.ipv4.conf.all.accept_redirects = 0
net.ipv4.conf.default.accept_redirects = 0
net.ipv4.conf.all.send_redirects = 0
net.ipv4.conf.default.send_redirects = 0
net.ipv4.conf.all.accept_source_route = 0
net.ipv4.conf.default.accept_source_route = 0
net.ipv4.conf.all.log_martians = 1
net.ipv4.conf.default.log_martians = 1
net.ipv4.icmp_echo_ignore_broadcasts = 1
net.ipv4.icmp_ignore_bogus_error_responses = 1
net.ipv4.tcp_syncookies = 1
net.ipv6.conf.all.accept_redirects = 0
net.ipv6.conf.default.accept_redirects = 0

# Kernel hardening
kernel.randomize_va_space = 2
fs.suid_dumpable = 0
EOF
sudo sysctl --system >/dev/null

# 3. Ensure auditing & time synchronization are installed and enabled
if command -v dnf >/dev/null 2>&1; then
  sudo dnf install -y audit chrony
elif command -v yum >/dev/null 2>&1; then
  sudo yum install -y audit chrony
fi

sudo systemctl enable auditd || true
sudo systemctl enable chronyd || true

# 4. Ensure SSM Agent remains enabled (critical for EC2 Image Builder & fleet management)
sudo systemctl enable amazon-ssm-agent || true
