#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
# Removes the helper and puts Apple's 80% limit back. Run as root.
set -uo pipefail
[ "$(id -u)" = 0 ] || { echo "needs an administrator password: sudo $0"; exit 1; }
LABEL=local.chargecontrol.helper
BIN=/Library/PrivilegedHelperTools/$LABEL
/bin/launchctl bootout system/$LABEL 2>/dev/null
/bin/sleep 1
RESULT=0
if [ -x "$BIN" ]; then "$BIN" apple-default || RESULT=1; fi
/bin/rm -f "$BIN" "/Library/LaunchDaemons/$LABEL.plist" /Library/Logs/ChargeControl.log
/bin/rm -rf "/Library/Application Support/ChargeControl"
[ $RESULT = 0 ] && echo "removed" || echo "removed, but check System Settings > Battery > Charging: the 80% limit was not confirmed"
exit $RESULT
