#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
# Installs the root helper. Run as root by the app's Set Up button: install-helper.sh <resources folder> <user id>
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "needs an administrator password"; exit 1; }
RES="$1"; OWNER="$2"
[[ "$OWNER" =~ ^[0-9]+$ ]] || { echo "bad user id"; exit 1; }
LABEL=local.chargecontrol.helper
BIN=/Library/PrivilegedHelperTools/$LABEL
PLIST=/Library/LaunchDaemons/$LABEL.plist
DIR="/Library/Application Support/ChargeControl"
/bin/launchctl bootout system/$LABEL 2>/dev/null || true
/usr/bin/install -d -o root -g wheel -m 1755 /Library/PrivilegedHelperTools
/usr/bin/install -d -o root -g wheel -m 755 "$DIR"
/usr/bin/install -o root -g wheel -m 755 "$RES/charge-control-helper" "$BIN"
/usr/bin/install -o root -g wheel -m 644 "$RES/$LABEL.plist" "$PLIST"
# Only the settings file is the user's; the folder around it stays root's.
if [ ! -f "$DIR/config.json" ]; then
  echo '{"limit":80,"range":0,"heat":1,"heatStop":35,"heatResume":32,"fullRequested":0,"apple":0}' > "$DIR/config.json"
fi
/usr/sbin/chown "$OWNER":staff "$DIR/config.json"; /bin/chmod 644 "$DIR/config.json"
for i in 1 2 3 4 5; do /bin/launchctl bootstrap system "$PLIST" 2>/dev/null && break; /bin/sleep 1; done
/bin/launchctl print system/$LABEL >/dev/null
echo installed
