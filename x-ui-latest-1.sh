#!/usr/bin/env bash
# x-ui-latest.sh — independent, non-destructive installer for 3x-ui
# No dependency on mozaroc/x-ui-pro installer.
# Usage:
#   sudo bash x-ui-latest.sh
#   sudo XUI_NONINTERACTIVE=1 bash x-ui-latest.sh
set -Eeuo pipefail
IFS=$'\n\t'

REPO="MHSanaei/3x-ui"
INSTALL_DIR="/usr/local/x-ui"
CONFIG_DIR="/etc/x-ui"
RESULT_FILE="$CONFIG_DIR/install-result.env"
BACKUP_DIR="/root/x-ui-backups"
LOG="/var/log/x-ui-installer.log"

log(){ printf '[%s] %s\n' "$(date '+%F %T')" "$*" | tee -a "$LOG"; }
die(){ log "ERROR: $*"; exit 1; }
trap 'die "Installation failed at line $LINENO."' ERR

[[ $EUID -eq 0 ]] || die "Run as root: sudo bash $0"

mkdir -p "$CONFIG_DIR" "$BACKUP_DIR"
touch "$LOG"
chmod 600 "$LOG"
exec > >(tee -a "$LOG") 2>&1

export DEBIAN_FRONTEND=noninteractive

command -v apt-get >/dev/null 2>&1 || die "This installer targets Ubuntu/Debian."
command -v curl >/dev/null 2>&1 || {
  apt-get update
  apt-get install -y curl ca-certificates tar gzip
}

. /etc/os-release
log "Detected OS: ${PRETTY_NAME:-unknown}"

ARCH="$(uname -m)"
case "$ARCH" in
  x86_64|amd64) XUI_ARCH="amd64" ;;
  aarch64|arm64) XUI_ARCH="arm64" ;;
  armv7l) XUI_ARCH="armv7" ;;
  armv6l) XUI_ARCH="armv6" ;;
  armv5l) XUI_ARCH="armv5" ;;
  i386|i686) XUI_ARCH="386" ;;
  s390x) XUI_ARCH="s390x" ;;
  *) die "Unsupported architecture: $ARCH" ;;
esac

# Get the latest stable release tag from GitHub's public API.
API="https://api.github.com/repos/$REPO/releases/latest"
TAG="$(curl -fsSL --retry 3 --connect-timeout 10 "$API" \
  | sed -n 's/.*"tag_name":[[:space:]]*"\([^"]*\)".*/\1/p' | head -n1)"
[[ "$TAG" =~ ^v[0-9] ]] || die "Could not determine latest stable release."

log "Latest stable release: $TAG"

# Official project naming convention.
ASSET="x-ui-linux-${XUI_ARCH}.tar.gz"
URL="https://github.com/$REPO/releases/download/$TAG/$ASSET"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

log "Downloading: $URL"
curl -fL --retry 3 --connect-timeout 10 "$URL" -o "$TMP/x-ui.tar.gz"
tar -tzf "$TMP/x-ui.tar.gz" >/dev/null || die "Downloaded archive is invalid."

# Never blindly delete an existing installation. Back it up first.
if [[ -d "$INSTALL_DIR" || -f "/usr/bin/x-ui" || -f "/etc/systemd/system/x-ui.service" ]]; then
  BACKUP="$BACKUP_DIR/$TAG-$(date +%Y%m%d-%H%M%S)"
  mkdir -p "$BACKUP"
  systemctl stop x-ui 2>/dev/null || true
  [[ -d "$INSTALL_DIR" ]] && cp -a "$INSTALL_DIR" "$BACKUP/" || true
  [[ -f "/usr/bin/x-ui" ]] && cp -a "/usr/bin/x-ui" "$BACKUP/" || true
  [[ -f "/etc/systemd/system/x-ui.service" ]] && cp -a "/etc/systemd/system/x-ui.service" "$BACKUP/" || true
  log "Existing installation backed up to $BACKUP"
fi

rm -rf "$TMP/extracted"
mkdir -p "$TMP/extracted"
tar -xzf "$TMP/x-ui.tar.gz" -C "$TMP/extracted"

# Locate the extracted x-ui directory without assuming a fixed top-level path.
ROOT="$(find "$TMP/extracted" -mindepth 1 -maxdepth 2 -type f -name x-ui -perm -u+x -printf '%h\n' | head -n1)"
[[ -n "$ROOT" ]] || die "Could not find x-ui binary in release archive."

mkdir -p "$INSTALL_DIR"
cp -a "$ROOT/." "$INSTALL_DIR/"

[[ -x "$INSTALL_DIR/x-ui" ]] || chmod +x "$INSTALL_DIR/x-ui"
find "$INSTALL_DIR/bin" -maxdepth 1 -type f -name 'xray-linux-*' -exec chmod +x {} \; 2>/dev/null || true
[[ -f "$INSTALL_DIR/x-ui.sh" ]] && install -m 0755 "$INSTALL_DIR/x-ui.sh" /usr/bin/x-ui

if [[ -f "$INSTALL_DIR/x-ui.service" ]]; then
  install -m 0644 "$INSTALL_DIR/x-ui.service" /etc/systemd/system/x-ui.service
else
  cat >/etc/systemd/system/x-ui.service <<EOF
[Unit]
Description=3x-ui Service
After=network.target

[Service]
Type=simple
WorkingDirectory=$INSTALL_DIR
ExecStart=$INSTALL_DIR/x-ui
Restart=on-failure
RestartSec=5
LimitNOFILE=1048576

[Install]
WantedBy=multi-user.target
EOF
fi

# Preserve existing config; only create the directory if missing.
mkdir -p "$CONFIG_DIR"

systemctl daemon-reload
systemctl enable x-ui
systemctl restart x-ui

sleep 2
systemctl --no-pager --full status x-ui || true

# Do not open/close firewall ports automatically.
# Do not touch Nginx, UFW, iptables, 80/443, or existing certificates.

cat >"$RESULT_FILE" <<EOF
XUI_VERSION=$TAG
XUI_INSTALL_DIR=$INSTALL_DIR
XUI_CONFIG_DIR=$CONFIG_DIR
XUI_INSTALLED_AT=$(date -Is)
EOF
chmod 600 "$RESULT_FILE"

log "Installation completed."
log "Version: $TAG"
log "Config: $CONFIG_DIR"
log "Result: $RESULT_FILE"
log "Management command: x-ui"
log "Firewall and Nginx were NOT modified."
