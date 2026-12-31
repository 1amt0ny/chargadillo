#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
# Builds "build.noindex/Chargadillo.app" (that folder name keeps the copy out of Spotlight) with Apple's Command Line Tools and runs the logic tests.
set -euo pipefail
cd "$(dirname "$0")"
OUT=build.noindex; APP="$OUT/Chargadillo.app"; OBJ="$OUT/obj"; MIN=-mmacosx-version-min=27.0
rm -rf "$APP" "$OBJ"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$OBJ"
clang -Wall -Wextra helper/policy.c tests/policy_test.c -o "$OBJ/policy_test" && "$OBJ/policy_test"
swiftc -swift-version 5 -parse-as-library app/Activity.swift tests/activity_test.swift -o "$OBJ/activity_test" && "$OBJ/activity_test"
clang -c -Wall -O2 $MIN -fno-objc-arc third_party/batt/powerui.m -o "$OBJ/powerui.o"
clang -c -Wall -Wextra -O2 $MIN -fobjc-arc helper/main.m -o "$OBJ/main.o"
clang -c -Wall -Wextra -O2 $MIN -fobjc-arc helper/sensors.m -o "$OBJ/sensors.o"
clang -c -Wall -Wextra -O2 $MIN helper/policy.c -o "$OBJ/policy.o"
clang $MIN "$OBJ"/{powerui,main,sensors,policy}.o -framework Foundation -framework IOKit -o "$APP/Contents/Resources/charge-control-helper"
swiftc -swift-version 5 -parse-as-library -O -target arm64-apple-macosx27.0 app/*.swift -o "$APP/Contents/MacOS/Chargadillo"
cp scripts/*.sh scripts/local.chargecontrol.helper.plist LICENSE NOTICE.md "$APP/Contents/Resources/"
SET="$OBJ/AppIcon.iconset"; mkdir -p "$SET"
for n in 16 32 128 256 512; do
  sips -z $n $n icon/icon.png --out "$SET/icon_${n}x${n}.png" >/dev/null
  sips -z $((n*2)) $((n*2)) icon/icon.png --out "$SET/icon_${n}x${n}@2x.png" >/dev/null
done
iconutil -c icns "$SET" -o "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>local.chargadillo</string>
  <key>CFBundleName</key><string>Chargadillo</string>
  <key>CFBundleExecutable</key><string>Chargadillo</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>CFBundleVersion</key><string>2</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>LSMinimumSystemVersion</key><string>27.0</string>
  <key>LSUIElement</key><true/>
</dict></plist>
P
codesign --force -s - "$APP/Contents/Resources/charge-control-helper"
# Without this rule every build counts as a different app, and macOS then refuses to change "Open at login" after an update.
codesign --force -s - -r='designated => identifier "local.chargadillo"' "$APP"
rm -rf "$OBJ"
# Keep this copy out of app lists too; the one to use is in Applications.
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$PWD/$APP" 2>/dev/null || true
echo "built $APP"
