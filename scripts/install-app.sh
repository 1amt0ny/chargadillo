#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
# Builds the app, moves it to Applications and reopens it. Does not touch the helper: when the
# helper changed (and its version went up), the app itself offers "Update Helper…".
set -euo pipefail
cd "$(dirname "$0")/.."
./build.sh
APP="Chargadillo.app"
pkill -f "^/Applications/$APP/Contents/MacOS/Chargadillo$" || true
sleep 1
rm -rf "/Applications/$APP"
mv "build.noindex/$APP" /Applications/
open "/Applications/$APP"
