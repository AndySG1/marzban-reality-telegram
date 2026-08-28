#!/usr/bin/env bash
#
# install.sh — deploys Marzban (web panel + Telegram bot for Xray) on a
# fresh Ubuntu/Debian VPS, with a VLESS+Reality inbound ready to go
# (no domain needed — Reality impersonates a real third-party site).
#
# Usage (interactive — will prompt for your Telegram bot token/admin id):
#   sudo bash install.sh
#
# Usage (fully non-interactive, e.g. from CI):
#   sudo TELEGRAM_API_TOKEN=123:ABC TELEGRAM_ADMIN_ID=987654321 \
#        PANEL_PORT=8000 REALITY_SNI=www.microsoft.com bash install.sh
#
set -euo pipefail

if [[ $EUID -ne 0 ]]; then
  echo "Run this as root (sudo bash install.sh)" >&2
  exit 1
fi

if ! grep -qiE 'ubuntu|debian' /etc/os-release; then
  echo "This script targets Ubuntu/Debian. Aborting." >&2
  exit 1
fi

PANEL_PORT="${PANEL_PORT:-8000}"
SSH_PORT="${SSH_PORT:-22}"
REALITY_SNI="${REALITY_SNI:-www.microsoft.com}"
REALITY_DEST="${REALITY_SNI}:443"

# --- Telegram bot credentials -------------------------------------------
# The bot is Marzban's own official Telegram bot (full user management:
# create/delete users, adjust traffic & expiry, view stats, restart Xray —
# not just notifications). Get TELEGRAM_API_TOKEN from @BotFather, and
# TELEGRAM_ADMIN_ID from a bot like @userinfobot (your numeric Telegram id).
if [[ -z "${TELEGRAM_API_TOKEN:-}" ]] && [[ -t 0 ]]; then
  read -rp "Telegram bot token (from @BotFather): " TELEGRAM_API_TOKEN
fi
if [[ -z "${TELEGRAM_ADMIN_ID:-}" ]] && [[ -t 0 ]]; then
  read -rp "Your numeric Telegram admin ID (from @userinfobot, comma-separate for multiple admins): " TELEGRAM_ADMIN_ID
fi
if [[ -z "${TELEGRAM_API_TOKEN:-}" || -z "${TELEGRAM_ADMIN_ID:-}" ]]; then
  echo "TELEGRAM_API_TOKEN and TELEGRAM_ADMIN_ID are required (env vars or interactive prompt)." >&2
  exit 1
fi

echo "==> [1/8] Updating system packages"
apt update -y
apt -y -o Dpkg::Options::="--force-confold" upgrade

echo "==> [2/8] Installing prerequisites"
apt install -y curl wget sudo socat ufw jq openssl python3 python3-pip python3-venv

echo "==> [3/8] Enabling BBR congestion control"
if ! sysctl net.ipv4.tcp_congestion_control 2>/dev/null | grep -q bbr; then
  cat <<'EOF' >> /etc/sysctl.conf
net.core.default_qdisc=fq
net.ipv4.tcp_congestion_control=bbr
EOF
  sysctl -p
fi

echo "==> [4/8] Configuring firewall (ufw)"
ufw allow "${SSH_PORT}/tcp" comment 'ssh'
ufw allow "${PANEL_PORT}/tcp" comment 'marzban panel'
ufw allow 443/tcp comment 'vless-reality'
ufw --force enable

echo "==> [5/8] Installing Docker (if missing)"
if ! command -v docker >/dev/null 2>&1; then
  curl -fsSL https://get.docker.com | sh
fi

echo "==> [6/8] Installing Marzban"
sudo bash -c "$(curl -sL https://github.com/Gozargah/Marzban-scripts/raw/master/marzban.sh)" @ install

ENV_FILE=/opt/marzban/.env

# Panel port
if [[ "$PANEL_PORT" != "8000" ]]; then
  if grep -q '^UVICORN_PORT=' "$ENV_FILE" 2>/dev/null; then
    sed -i "s/^UVICORN_PORT=.*/UVICORN_PORT=${PANEL_PORT}/" "$ENV_FILE"
  else
    echo "UVICORN_PORT=${PANEL_PORT}" >> "$ENV_FILE"
  fi
fi

# Telegram bot config (Marzban's built-in bot, not a 3rd-party one)
set_env_var() {
  local key="$1" value="$2"
  if grep -q "^${key}=" "$ENV_FILE" 2>/dev/null; then
    sed -i "s|^${key}=.*|${key} = ${value}|" "$ENV_FILE"
  elif grep -q "^# ${key} " "$ENV_FILE" 2>/dev/null; then
    sed -i "s|^# ${key} .*|${key} = ${value}|" "$ENV_FILE"
  else
    echo "${key} = ${value}" >> "$ENV_FILE"
  fi
}
set_env_var "TELEGRAM_API_TOKEN" "${TELEGRAM_API_TOKEN}"
set_env_var "TELEGRAM_ADMIN_ID" "${TELEGRAM_ADMIN_ID}"
set_env_var "TELEGRAM_DEFAULT_VLESS_FLOW" '"xtls-rprx-vision"'

marzban restart || true

echo "==> [7/8] Generating Reality key pair (X25519, same algorithm as 'xray x25519')"
mkdir -p /root/vless-reality
pip3 install --quiet --break-system-packages cryptography 2>/dev/null \
  || pip3 install --quiet cryptography

python3 - "$REALITY_SNI" "$REALITY_DEST" <<'PYEOF' > /root/vless-reality/marzban-inbound-values.txt
import sys, base64, secrets
from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey
from cryptography.hazmat.primitives import serialization

sni, dest = sys.argv[1], sys.argv[2]

priv = X25519PrivateKey.generate()
priv_bytes = priv.private_bytes(
    encoding=serialization.Encoding.Raw,
    format=serialization.PrivateFormat.Raw,
    encryption_algorithm=serialization.NoEncryption(),
)
pub_bytes = priv.public_key().public_bytes(
    encoding=serialization.Encoding.Raw,
    format=serialization.PublicFormat.Raw,
)

def b64url(b):
    return base64.urlsafe_b64encode(b).rstrip(b"=").decode()

private_key = b64url(priv_bytes)
public_key = b64url(pub_bytes)
short_id = secrets.token_hex(8)

print("=== Reality values for Marzban's Xray Core Settings (server-side JSON) ===")
print(f"Server Name / dest domain: {sni}")
print(f"Dest (target):             {dest}")
print(f"Private Key (server):      {private_key}")
print(f"Short ID:                  {short_id}")
print()
print("=== Value to give to CLIENT apps only (never put this in the server config) ===")
print(f"Public Key (client):       {public_key}")
PYEOF

echo "==> [8/8] Preparing Xray core config template with Reality + access log"
SHORT_ID=$(awk -F': ' '/Short ID:/{print $2}' /root/vless-reality/marzban-inbound-values.txt | tr -d ' ')
PRIVATE_KEY=$(awk -F': ' '/Private Key \(server\):/{print $2}' /root/vless-reality/marzban-inbound-values.txt | tr -d ' ')

cat > /root/vless-reality/xray-core-config.json <<EOF
{
  "log": {
    "loglevel": "warning",
    "access": "/var/lib/marzban/access.log"
  },
  "inbounds": [
    {
      "tag": "VLESS TCP REALITY",
      "listen": "0.0.0.0",
      "port": 443,
      "protocol": "vless",
      "settings": {
        "clients": [],
        "decryption": "none"
      },
      "streamSettings": {
        "network": "tcp",
        "security": "reality",
        "realitySettings": {
          "show": false,
          "dest": "${REALITY_DEST}",
          "xver": 0,
          "serverNames": ["${REALITY_SNI}"],
          "privateKey": "${PRIVATE_KEY}",
          "shortIds": ["${SHORT_ID}"]
        }
      },
      "sniffing": {
        "enabled": true,
        "destOverride": ["http", "tls", "quic"]
      }
    }
  ],
  "outbounds": [
    { "protocol": "freedom", "tag": "DIRECT" },
    { "protocol": "blackhole", "tag": "BLOCK" }
  ]
}
EOF

mkdir -p /var/lib/marzban
touch /var/lib/marzban/access.log

cat <<EOF

============================================================
 DONE.
============================================================
1. Open the Marzban panel:  http://<VPS_IP>:${PANEL_PORT}/dashboard/
   Create the sudo admin (needed once, for the web UI):
     cd /opt/marzban && marzban cli admin create --sudo

2. In the panel: Core Settings -> paste the contents of
     /root/vless-reality/xray-core-config.json
   (or merge it into your existing config if it's not empty) -> Save ->
   Restart Core.

3. Telegram bot is already configured and running (Marzban restarted with
   your token/admin id). Open your bot in Telegram and send /start — you
   should see a full admin menu (create/remove users, traffic, expiry,
   stats, restart Xray).

4. Create a user (via panel OR via the Telegram bot) with proxy VLESS,
   flow "xtls-rprx-vision", inbound tag "VLESS TCP REALITY". Marzban
   assigns the client UUID automatically.

5. Give each client app: Public Key, Short ID, Server Name/dest from
     /root/vless-reality/marzban-inbound-values.txt
   plus the UUID Marzban shows for that user. Client apps: v2rayNG
   (Android), FoXray/Streisand (iOS/macOS), NekoRay/v2rayN (Windows).

6. Run ./xray-user-stats.sh any time to see which domains each user has
   been visiting (needs the access log from step 2 to be active).

Keep /root/vless-reality/marzban-inbound-values.txt private — it contains
the server's Reality private key. Delete it once copied into the panel:
  rm /root/vless-reality/marzban-inbound-values.txt
============================================================
EOF
