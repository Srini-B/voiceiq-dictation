#!/bin/bash
# Test, archive, sign, upload, and distribute the iPhone app to TestFlight.
#
#   scripts/release-ios.sh                 # upload with asc (scripts/setup-asc.sh once)
#   UPLOAD=xcode scripts/release-ios.sh    # upload with the Xcode account instead
#   UPLOAD=none scripts/release-ios.sh     # everything except the upload
#   TEST_NOTES_FILE=notes.txt scripts/release-ios.sh   # TestFlight "What to Test"
#   SKIP_TESTS=1 scripts/release-ios.sh
#   TESTFLIGHT_PUBLIC=0 scripts/release-ios.sh   # skip the public group (on by default on main)
#
# The build number is CURRENT_PROJECT_VERSION, shared with the Mac app; the
# script stops if TestFlight already has it. asc signs in with the ASC_KEY_ID,
# ASC_ISSUER_ID and ASC_PRIVATE_KEY_* variables when set (CI), otherwise with
# the stored profile "voiceiq".
#
# Steps: preflight → scripts/test.sh → build number → scripts/archive-ios.sh →
# verify signatures → upload → wait for processing → What to Test → public
# group and Beta App Review. The "VoiceiQ Internal" TestFlight group has
# automatic distribution and picks the build up; for a release from main, the
# external "VoiceiQ Public" group (public link) gets it after Beta App Review
# approves it. See
# docs/RELEASING.md "iPhone (TestFlight)".

set -euo pipefail
cd "$(dirname "$0")/.."

APP_ID=6816685189
TEAM_ID=G8K3545FJ2
GROUP="VoiceiQ Internal"
PUBLIC_GROUP="VoiceiQ Public"
# Every release from main goes to PUBLIC_GROUP and Beta App Review, like GROUP.
# This was turned on once main had the free on-device default and onboarding
# without a required key, so the first build Beta App Review saw had both.
# Other branches stay internal unless TESTFLIGHT_PUBLIC=1 is set.
if [[ -z "${TESTFLIGHT_PUBLIC:-}" ]]; then
  [[ "$(git branch --show-current)" == main ]] && TESTFLIGHT_PUBLIC=1 || TESTFLIGHT_PUBLIC=0
fi
if [[ -n "${ASC_KEY_ID:-}" ]]; then
  asc_auth=()
else
  asc_auth=(--profile "${ASC_PROFILE:-voiceiq}")
fi
UPLOAD="${UPLOAD:-asc}"
ARCHIVE=build/ios/VoiceiQ.xcarchive
IPA=build/ios/export/VoiceiQ.ipa

fail() { echo "error: $*" >&2; exit 1; }

echo "▸ Preflight"
echo "  Public group: TESTFLIGHT_PUBLIC=$TESTFLIGHT_PUBLIC (default is 1 only on branch main)"
# The release Mac keeps the distribution key in its own keychain, unlocked with
# a password file only the release user can read (docs/RELEASING.md).
signing_keychain="$HOME/Library/Keychains/voiceiq-signing.keychain-db"
if [[ -f "$signing_keychain" && -f "$HOME/.voiceiq-signing/keychain.pass" ]]; then
  security unlock-keychain -p "$(cat "$HOME/.voiceiq-signing/keychain.pass")" "$signing_keychain"
fi
command -v xcodegen >/dev/null || fail "xcodegen is missing: brew install xcodegen"
# App Store Connect requires uploads built with the iOS 27 SDK (ITMS-90725).
ios_sdk=$(xcrun --sdk iphoneos --show-sdk-version)
(( ${ios_sdk%%.*} >= 27 )) \
  || fail "the selected Xcode has the iOS $ios_sdk SDK; App Store uploads need iOS 27 or later (Xcode 27)"
echo "  $(xcodebuild -version | head -1), iOS $ios_sdk SDK"
# Captured before matching: with pipefail, `grep -q` exiting early can fail the
# pipeline even when it matched.
[[ "$(security find-identity -v -p codesigning)" == *"Apple Distribution: "*"($TEAM_ID)"* ]] \
  || fail "no 'Apple Distribution' identity for $TEAM_ID in the keychain (docs/RELEASING.md)"
profiles_dir="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
for name in "VoiceiQ iOS App Store" "VoiceiQ Keyboard App Store" "VoiceiQ Live Activity App Store"; do
  found=0
  for file in "$profiles_dir"/*.mobileprovision; do
    [[ -e "$file" ]] || continue
    if [[ "$(security cms -D -i "$file" 2>/dev/null | plutil -extract Name raw -o - - 2>/dev/null)" == "$name" ]]; then
      found=1; break
    fi
  done
  [[ $found == 1 ]] || fail "provisioning profile '$name' is not installed (docs/RELEASING.md)"
done
case "$UPLOAD" in
  asc)
    command -v asc >/dev/null || fail "asc is missing: run scripts/setup-asc.sh"
    asc_pinned=$(sed -n 's/^ASC_VERSION=//p' scripts/install-asc.sh)
    [[ "$(asc --version)" == "$asc_pinned "* ]] \
      || fail "$(command -v asc) is asc $(asc --version | cut -d' ' -f1); this script needs $asc_pinned (scripts/install-asc.sh)"
    asc ${asc_auth[@]+"${asc_auth[@]}"} apps view --id "$APP_ID" --output json >/dev/null 2>&1 \
      || fail "asc cannot reach app $APP_ID; run scripts/setup-asc.sh or use UPLOAD=xcode"
    ;;
  xcode|none) ;;
  *) fail "UPLOAD must be asc, xcode or none" ;;
esac

if [[ -z "${SKIP_TESTS:-}" ]]; then
  echo "▸ Testing VoiceIQCore"
  scripts/test.sh
fi

VERSION=$(awk '/MARKETING_VERSION:/ {gsub(/"/, "", $2); print $2; exit}' project.yml)
BUILD=$(awk '/CURRENT_PROJECT_VERSION:/ {gsub(/"/, "", $2); print $2; exit}' project.yml)
if [[ "$UPLOAD" == asc ]]; then
  next=$(asc ${asc_auth[@]+"${asc_auth[@]}"} builds next-build-number --app "$APP_ID" --platform IOS --output json \
    | python3 -c 'import json,sys; print(json.load(sys.stdin)["nextBuildNumber"])')
  (( BUILD >= next )) || fail "TestFlight already has build $((next - 1)); raise CURRENT_PROJECT_VERSION in project.yml above it"
fi
echo "▸ Version $VERSION ($BUILD)"

echo "▸ Archiving"
BUILD="$BUILD" scripts/archive-ios.sh
python3 scripts/check-app-bundle.py "$ARCHIVE/Products/Applications/VoiceiQ.app"

echo "▸ Verifying signatures"
payload=$(mktemp -d)
trap 'rm -rf "$payload"' EXIT
ditto -x -k "$IPA" "$payload"
app="$payload/Payload/VoiceiQ.app"
codesign --verify --deep --strict "$app"
for bundle in "$app" "$app"/PlugIns/*.appex; do
  entitlements="$payload/entitlements.plist"
  codesign -d --entitlements - --xml "$bundle" > "$entitlements" 2>/dev/null
  entitlement() { /usr/libexec/PlistBuddy -c "Print :$1" "$entitlements" 2>/dev/null || true; }
  [[ "$(entitlement com.apple.security.application-groups:0)" == group.io.blue.voiceiq ]] \
    || fail "$(basename "$bundle") lacks the App Group"
  [[ "$(entitlement get-task-allow)" != true ]] || fail "$(basename "$bundle") has get-task-allow"
done
# Without it the AssemblyAI key silently stops syncing with the Mac (KeychainStore).
[[ "$(codesign -d --entitlements - --xml "$app" 2>/dev/null)" == *G8K3545FJ2.io.blue.voiceiq.keys* ]] \
  || fail "VoiceiQ.app lacks the keychain group G8K3545FJ2.io.blue.voiceiq.keys"

# Exporting an App Store IPA registers a build upload for this number that
# stays "awaiting upload". Clear it so asc can upload the same number, and so
# a dry run leaves nothing behind.
clear_reservations() {
  command -v asc >/dev/null || return 0
  asc ${asc_auth[@]+"${asc_auth[@]}"} builds uploads list --app "$APP_ID" --output json 2>/dev/null \
    | python3 -c 'import json,sys
for u in json.load(sys.stdin).get("data", []):
    a = u["attributes"]
    if a.get("cfBundleVersion") == sys.argv[1] and a.get("state", {}).get("state") == "AWAITING_UPLOAD":
        print(u["id"])' "$BUILD" \
    | while read -r id; do asc ${asc_auth[@]+"${asc_auth[@]}"} builds uploads delete --id "$id" --confirm >/dev/null; done
}

if [[ "$UPLOAD" == none ]]; then
  clear_reservations
  echo "✓ $IPA is signed and ready; not uploaded (UPLOAD=none)"
  exit 0
fi

echo "▸ Uploading ($UPLOAD)"
if [[ "$UPLOAD" == asc ]]; then
  clear_reservations
  # "VoiceiQ Internal" has automatic distribution, so a processed build joins
  # it without an explicit add.
  asc ${asc_auth[@]+"${asc_auth[@]}"} publish testflight --app "$APP_ID" --ipa "$IPA" \
    --upload-only --wait --timeout 60m --output table
  if [[ -n "${TEST_NOTES_FILE:-}" ]]; then
    asc ${asc_auth[@]+"${asc_auth[@]}"} builds test-notes create --app "$APP_ID" --build-number "$BUILD" \
      --platform IOS --version "$VERSION" --locale en-US --whats-new "$(cat "$TEST_NOTES_FILE")" --output table
  fi
  # asc first checks what Beta App Review needs (Test Information, export
  # compliance), then adds the build to the external group and submits it, or
  # reuses the build's earlier submission when run again by hand. Testers on
  # the public link get it once Apple approves. A failure here leaves the build
  # on "$GROUP" and the release goes on; a job rerun stops at the build-number
  # check, so run the command by hand (docs/RELEASING.md).
  if [[ "$TESTFLIGHT_PUBLIC" != 1 ]]; then
    echo "  Not sending build $BUILD to \"$PUBLIC_GROUP\" (TESTFLIGHT_PUBLIC is not 1)"
  elif ! asc ${asc_auth[@]+"${asc_auth[@]}"} publish testflight --app "$APP_ID" \
      --build-number "$BUILD" --platform IOS --group "$PUBLIC_GROUP" \
      --submit --confirm --timeout 15m --output table; then
    echo "::error title=TestFlight public group::Build $BUILD is on \"$GROUP\" but was not added to \"$PUBLIC_GROUP\" or submitted for Beta App Review; see the asc error above (docs/RELEASING.md)"
  fi
  asc ${asc_auth[@]+"${asc_auth[@]}"} testflight groups list --app "$APP_ID" --output table || true
else
  # Xcode's signed-in account uploads the archive. Run this from the logged-in
  # desktop session: signing needs the unlocked login keychain.
  options=$(mktemp)
  cat > "$options" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>upload</string>
  <key>teamID</key><string>$TEAM_ID</string>
  <key>signingStyle</key><string>automatic</string>
  <key>manageAppVersionAndBuildNumber</key><false/>
</dict></plist>
PLIST
  xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist "$options" \
    -exportPath build/ios/upload -allowProvisioningUpdates
  echo "Uploaded. \"$GROUP\" has automatic distribution, so the build reaches it after processing."
  echo "\"$PUBLIC_GROUP\" is not updated with UPLOAD=xcode (docs/RELEASING.md)."
fi

echo "✓ VoiceiQ iOS $VERSION ($BUILD) is on TestFlight"
