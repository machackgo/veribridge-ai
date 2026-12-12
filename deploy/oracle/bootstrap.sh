#!/usr/bin/env bash
# One-time setup of a fresh Oracle Cloud Ubuntu 24.04 (aarch64) Always Free VM.
# Run as the default `ubuntu` user:  sudo bash bootstrap.sh
set -euo pipefail

APP_DIR=/opt/veribridge

# 0. Let cloud-init (package updates, SSH hardening) finish so apt is not locked.
cloud-init status --wait >/dev/null 2>&1 || true

# 2. Oracle's Ubuntu images ship iptables rules that REJECT everything except
#    SSH. Open 80/443 above the REJECT rule and persist it. (The VCN security
#    list must also allow TCP 80/443 ingress: done in the OCI console.)
for port in 80 443; do
  iptables -C INPUT -p tcp --dport "$port" -j ACCEPT 2>/dev/null \
    || iptables -I INPUT 5 -m state --state NEW -p tcp --dport "$port" -j ACCEPT
done
iptables -C INPUT -p udp --dport 443 -j ACCEPT 2>/dev/null \
  || iptables -I INPUT 5 -p udp --dport 443 -j ACCEPT
if ! command -v docker >/dev/null; then   # persist only while Docker's runtime rules do not exist yet
  DEBIAN_FRONTEND=noninteractive apt-get install -y iptables-persistent
  netfilter-persistent save
fi

# 2b. Docker Engine + compose plugin (official convenience script, arm64 aware).
if ! command -v docker >/dev/null; then
  curl -fsSL https://get.docker.com | sh
fi
usermod -aG docker ubuntu

# 3. 4 GB swap as a safety net for large video / model jobs.
if ! swapon --show | grep -q /swapfile; then
  fallocate -l 4G /swapfile && chmod 600 /swapfile && mkswap /swapfile && swapon /swapfile
  echo '/swapfile none swap sw 0 0' >> /etc/fstab
fi

# 4. Unattended security updates.
DEBIAN_FRONTEND=noninteractive apt-get install -y unattended-upgrades
dpkg-reconfigure -f noninteractive unattended-upgrades

# 5. App directory; the secrets file is created by the owner, never committed.
mkdir -p "$APP_DIR"
chown ubuntu:ubuntu "$APP_DIR"
touch "$APP_DIR/api.env" && chmod 600 "$APP_DIR/api.env" && chown ubuntu:ubuntu "$APP_DIR/api.env"

# 6. Health watchdog: Docker restarts crashed containers (restart: unless-stopped)
#    but not *unhealthy* ones; this timer does.
install -m 755 "$(dirname "$0")/watchdog.sh" /usr/local/bin/veribridge-watchdog
cat > /etc/systemd/system/veribridge-watchdog.service <<'UNIT'
[Unit]
Description=Restart the VeriBridge API container when unhealthy
[Service]
Type=oneshot
ExecStart=/usr/local/bin/veribridge-watchdog
UNIT
cat > /etc/systemd/system/veribridge-watchdog.timer <<'UNIT'
[Unit]
Description=VeriBridge API health watchdog
[Timer]
OnBootSec=2min
OnUnitActiveSec=1min
[Install]
WantedBy=timers.target
UNIT
systemctl daemon-reload
systemctl enable --now veribridge-watchdog.timer

echo "Bootstrap done. Next: fill $APP_DIR/api.env, copy docker-compose.yml + Caddyfile to $APP_DIR, then: cd $APP_DIR && docker compose up -d"
