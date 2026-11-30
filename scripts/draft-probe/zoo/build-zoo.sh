#!/bin/bash
# Builds the field zoo (FieldZoo.swift) for the arm64 Simulator into
# build/FieldZoo.app, ad-hoc signed. Install: xcrun simctl install <udid> <app>.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
out=${1:-$here/build}
app=$out/FieldZoo.app
sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)
rm -rf "$app"
mkdir -p "$app"
xcrun --sdk iphonesimulator swiftc -O \
  -target arm64-apple-ios17.0-simulator -sdk "$sdk" \
  -Xfrontend -disable-availability-checking \
  -o "$app/FieldZoo" "$here/FieldZoo.swift" 2>&1 | grep -v "^$" || true
test -x "$app/FieldZoo"
cat > "$app/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>io.blue.voiceiq.fieldzoo</string>
  <key>CFBundleExecutable</key><string>FieldZoo</string>
  <key>CFBundleName</key><string>FieldZoo</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleSupportedPlatforms</key><array><string>iPhoneSimulator</string></array>
  <key>MinimumOSVersion</key><string>17.0</string>
  <key>UIDeviceFamily</key><array><integer>1</integer></array>
  <key>UILaunchScreen</key><dict/>
  <key>UIApplicationSceneManifest</key><dict><key>UIApplicationSupportsMultipleScenes</key><false/><key>UISceneConfigurations</key><dict><key>UIWindowSceneSessionRoleApplication</key><array><dict><key>UISceneConfigurationName</key><string>Default</string><key>UISceneDelegateClassName</key><string>SceneDelegate</string></dict></array></dict></dict>
  <key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/><key>NSAllowsArbitraryLoads</key><true/></dict>
</dict></plist>
PLIST
codesign --force --sign - "$app" >/dev/null
echo "$app"
