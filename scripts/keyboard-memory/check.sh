#!/bin/bash
# Pre-release check: the iPhone keyboard extension's memory in the iOS
# Simulator stays within budget (budget.py; docs/IOS.md "Memory").
#
#   scripts/keyboard-memory/check.sh [VoiceiQ.app]
#
# Without an app it builds a Release simulator app from this checkout. It
# makes its own iPhone 18 Pro simulator (Keyboard Clicks off before anything
# types), turns on VoiceiQ with Full Access, and types with axe in the repo's
# field zoo (scripts/draft-probe/zoo, a UITextView; no Safari, cyron's rule of
# 2026-12-07): 65 characters and a suggestion, 5 slides, 12 dismissals and
# reopens (Home, then the zoo again), the emoji panel, a memory warning, more
# typing. sample.py reads
# the keyboard's phys_footprint every ~70 ms. A run over budget is run once
# more, and the check fails only if both are over. Exit 0 within budget, 1
# over it, 2 when no usable run was made. The simulator, build products and
# logs are deleted at the end; KBM_KEEP=<dir> keeps the logs there.
#
# KBM_TYPING_LM=1 measures with Smart context autocorrect's typing model: the
# app is launched first and downloads it itself (70 MB from GitHub, its own
# automatic download), then the run goes as above and the keyboard's notes on
# loading it are printed. The simulator has no Neural Engine, so the model
# runs on the CPU and its weights count in the footprint, which an iPhone
# keeps on the Neural Engine: this run is a measurement, not the budget gate.
#
# On the shared Mac mini it is a heavy job: take a queue slot first
# (scripts/mac-queue.sh wait <thread> release "keyboard memory").
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../.." && pwd)
work=$(mktemp -d /tmp/kbm.XXXXXX)
export D=""
sampler=""
zoo=io.blue.voiceiq.fieldzoo

cleanup() {
  [[ -n "$sampler" ]] && kill "$sampler" 2>/dev/null || true
  if [[ -n "$D" ]]; then
    xcrun simctl shutdown "$D" >/dev/null 2>&1 || true
    xcrun simctl delete "$D" >/dev/null 2>&1 || true
  fi
  if [[ -n "${KBM_KEEP:-}" ]]; then mkdir -p "$KBM_KEEP"; cp "$work"/*.log "$KBM_KEEP"/ 2>/dev/null || true; fi
  rm -rf "$work"
}
trap cleanup EXIT

command -v axe >/dev/null || { echo "axe is missing: brew install cameroncooke/axe/axe" >&2; exit 2; }
# A failure before measuring made no run: exit 2, not 1 (over budget).
# Not inherited by functions (no errtrace): a failing query there may be
# captured by $(...), and its message would read as an answer.
trap 'echo "UNUSABLE: setup failed at line $LINENO" >&2; exit 2' ERR

app=${1:-}
if [[ -z "$app" ]]; then
  echo "▸ Building a Release simulator app"
  (cd "$repo" && xcodegen generate >/dev/null)
  env GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=safe.bareRepository GIT_CONFIG_VALUE_0=all \
    xcodebuild build -project "$repo/VoiceIQ.xcodeproj" -scheme VoiceIQiOS -configuration Release \
    -destination 'generic/platform=iOS Simulator' -derivedDataPath "$work/dd" \
    CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO DEVELOPMENT_TEAM= -quiet
  app="$work/dd/Build/Products/Release-iphonesimulator/VoiceiQ.app"
fi
version=$(plutil -extract CFBundleShortVersionString raw "$app/Info.plist")
swiftc "$here/memwarn.swift" -o "$work/memwarn" 2>/dev/null
zoo_app=$(bash "$repo/scripts/draft-probe/zoo/build-zoo.sh" "$work/zoo" | tail -1)

t() { axe touch -x "$1" -y "$2" --down --up --delay "${3:-0.08}" --udid "$D" >/dev/null; }
ui() { python3 "$here/ui.py" "$@"; }
mark() { python3 -c 'import sys, time; print(f"{time.time():.3f} MARK {sys.argv[1]}")' "$1" >> "$log"; }
# Key centres in points: VoiceiQ's keyboard on iPhone 18 Pro, iOS 27, portrait.
key() {
  local c=$1 r1=qwertyuiop r2=asdfghjkl r3=zxcvbnm i
  [[ "$c" == " " ]] && { t 201 778; return; }
  i=${r1%%"$c"*}; (( ${#i} < ${#r1} )) && { t "$(python3 -c "print(round(23+39.5*${#i},1))")" 618; return; }
  i=${r2%%"$c"*}; (( ${#i} < ${#r2} )) && { t "$(python3 -c "print(round(43+39.5*${#i},1))")" 672; return; }
  i=${r3%%"$c"*}; (( ${#i} < ${#r3} )) && { t "$(python3 -c "print(round(82+39.5*${#i},1))")" 725; return; }
}
typestr() { local s=$1 n; for ((n = 0; n < ${#s}; n++)); do key "${s:$n:1}"; sleep 0.05; done; }
kx() { local r1=qwertyuiop i; i=${r1%%"$1"*}; python3 -c "print(round(23+39.5*${#i},1))"; }
slide() { axe swipe --start-x "$(kx "$1")" --start-y 618 --end-x "$(kx "$2")" --end-y 618 --duration 0.45 --delta 6 --udid "$D" >/dev/null; }
# The zoo has no Done, and its text view never resigns, so a dismissal is
# Home and a reopen brings the zoo back, its field still first responder:
# the keyboard's view goes and comes back in the same process.
dismiss() { axe button home --udid "$D" >/dev/null; }
reopen() { xcrun simctl launch "$D" "$zoo" >/dev/null; }
# A fresh zoo with an empty text view, which takes focus on launch. Its log
# (Documents/zoo.jsonl) records the field's text after every change.
zoo_log() { echo "$(xcrun simctl get_app_container "$D" "$zoo" data)/Documents/zoo.jsonl"; }
open_zoo() {
  xcrun simctl terminate "$D" "$zoo" >/dev/null 2>&1 || true
  rm -f "$(zoo_log)"
  xcrun simctl launch "$D" "$zoo" -field textView -text "" -cursor 0 >/dev/null
}
keyboard_pid() {
  pgrep -f "VoiceIQKeyboard.appex/VoiceIQKeyboard" | while read -r p; do
    ps -o args= -p "$p" | grep -q "$D" && echo "$p"
  done | head -1
}
# The system globe key names the keyboard it switches to: "English (US)" while VoiceiQ shows.
voiceiq_showing() { [[ "$(ui value "Next keyboard" 2>/dev/null)" == "English (US)" ]]; }

echo "▸ Simulator"
D=$(xcrun simctl create "kbm-check" com.apple.CoreSimulator.SimDeviceType.iPhone-18-Pro com.apple.CoreSimulator.SimRuntime.iOS-27-0)
xcrun simctl boot "$D"
xcrun simctl bootstatus "$D" -b >/dev/null
# Keyboard Clicks off before anything types: they play through the Mac's
# speaker (iOS 27's key; "keyboard" alone does nothing).
for k in keyboard-audio keyboard; do
  xcrun simctl spawn "$D" defaults write com.apple.preferences.sounds "$k" -bool NO
  [[ "$(xcrun simctl spawn "$D" defaults read com.apple.preferences.sounds "$k")" == 0 ]] \
    || { echo "UNUSABLE: Keyboard Clicks are still on ($k)"; exit 2; }
done
xcrun simctl spawn "$D" defaults write .GlobalPreferences AppleKeyboards -array \
  "en_US@sw=QWERTY;hw=Automatic" "emoji@sw=Emoji" "io.blue.voiceiq.ios.keyboard"
xcrun simctl spawn "$D" defaults write .GlobalPreferences AppleKeyboardsExpanded -bool true
xcrun simctl install "$D" "$app"
xcrun simctl install "$D" "$zoo_app"

if [[ "${KBM_TYPING_LM:-}" == 1 ]]; then
  echo "▸ Typing model: the app downloads it"
  xcrun simctl launch "$D" io.blue.voiceiq.ios >/dev/null
  group=$(xcrun simctl get_app_container "$D" io.blue.voiceiq.ios group.io.blue.voiceiq)
  marker="$group/Library/Application Support/models/typing-lm-v1/.complete"
  for _ in $(seq 1 120); do [[ -f "$marker" ]] && break; sleep 5; done
  [[ -f "$marker" ]] || { echo "UNUSABLE: the app did not install the typing model in 10 minutes"; exit 2; }
  du -sk "$(dirname "$marker")" | awk '{printf "typing model on disk: %.1f MB\n", $1 / 1024}'
  xcrun simctl terminate "$D" io.blue.voiceiq.ios
fi

echo "▸ Full Access"
xcrun simctl launch "$D" com.apple.Preferences >/dev/null
sleep 4
# iOS 27: the Keyboards row's button reads "Keyboards, 3", and the Keyboard
# page's own title is a "Keyboards" heading, so tap the row's text. A tap
# while a page still slides in is lost, so tap until the next row shows.
# A step is LABEL or LABEL/TYPE.
step() { local action=$1 s=$2; if [[ $s == */* ]]; then ui "$action" "${s%/*}" "${s#*/}"; else ui "$action" "$s"; fi; }
steps=(General Keyboard Keyboards/StaticText VoiceiQ "Allow Full Access")
for ((i = 0; i < ${#steps[@]} - 1; i++)); do
  for try in 1 2 3 4; do
    step value "${steps[i + 1]}" >/dev/null && continue 2
    (( try < 4 )) && { step tap "${steps[i]}" || true; }
    sleep 3
  done
  echo "UNUSABLE: Settings did not open '${steps[i]}'"; exit 2
done
if [[ "$(ui value "Allow Full Access")" != 1 ]]; then
  # A late alert under load makes ui exit 1, which set -e would turn into a
  # silent exit 1, read as over budget: the value check below decides.
  ui tap "Allow Full Access" || true; sleep 2
  ui tap Allow Button || true; sleep 2
fi
[[ "$(ui value "Allow Full Access")" == 1 ]] || { echo "UNUSABLE: Full Access did not turn on"; exit 2; }
xcrun simctl terminate "$D" com.apple.Preferences

echo "▸ VoiceiQ as the keyboard"
# iOS's own keyboard comes up first, under its slide-to-type intro.
for _ in 1 2 3; do
  open_zoo; sleep 8
  ui tap Continue >/dev/null 2>&1 && sleep 2
  [[ -n "$(ui value "Next keyboard" 2>/dev/null)" ]] && break
done
# Switch with the globe only while Apple's keyboard shows ("VoiceiQ" is next):
# a keyboard still loading shows no globe yet, and needs time, not a tap.
for _ in 1 2 3 4 5 6; do
  case "$(ui value "Next keyboard" 2>/dev/null)" in
    "English (US)") break ;;
    VoiceiQ) t 42 834 0.05 ;;
  esac
  sleep 6
done
voiceiq_showing || { echo "UNUSABLE: VoiceiQ's keyboard did not come up"; exit 2; }

# One measured session, in a keyboard process no accessibility query has
# touched: those load about 8 MB of bundles a phone doesn't have. Called
# as `measure N || status=$?`, which turns errexit off inside it, so each
# step that makes a run unusable is checked by hand.
measure() {
  log="$work/mem-$1.log"
  dismiss; sleep 2
  local p; p=$(keyboard_pid); [[ -n "$p" ]] && kill -9 "$p"
  python3 "$here/sample.py" "$log" & sampler=$!
  # Open again if no keyboard process starts; pgrep, not an accessibility query.
  mark appear
  for _ in 1 2 3; do
    open_zoo
    for _ in $(seq 1 15); do [[ -n "$(keyboard_pid)" ]] && break 2; sleep 1; done
  done
  sleep 8
  mark typing
  typestr "the quick brown fox jumps over the lazy "; t 226 571; sleep 0.5
  typestr "dog and it is a good day "; sleep 3
  mark slides
  for pair in "t o" "w e" "u p" "i t" "y o"; do slide $pair; sleep 1.5; done; sleep 3
  # Each reopenN ends with the keyboard up, each dismissN with it down.
  for i in $(seq 1 12); do mark "dismiss$i"; dismiss; sleep 2; mark "reopen$i"; reopen; sleep 4; done
  mark emoji
  t 78 777; sleep 3; t 103 780; sleep 2; t 332 780; sleep 3; t 28 781; sleep 3
  mark memwarn
  "$work/memwarn" "$D" "$(xcode-select -p)" >/dev/null || { echo "UNUSABLE: the memory warning was not sent"; return 2; }
  sleep 6
  mark after_warn
  slide t o; sleep 1.5; typestr "the"; sleep 3
  mark end; sleep 2
  kill "$sampler"; sampler=""
  # After the run: the keyboard typed it, and it was VoiceiQ's.
  cp "$(zoo_log)" "$work/zoo-$1.log" 2>/dev/null || true
  grep -q "quick brown fox" "$work/zoo-$1.log" || { echo "UNUSABLE: the field never got the typing"; return 2; }
  voiceiq_showing || { echo "UNUSABLE: iOS showed its own keyboard by the end of the run"; return 2; }
  python3 "$here/budget.py" "$log"
}

trap - ERR
echo "▸ Measuring VoiceiQ $version"
status=0
measure 1 || status=$?
if [[ "${KBM_TYPING_LM:-}" == 1 ]]; then
  echo "▸ The keyboard's typing model notes"
  xcrun simctl spawn "$D" log show --last 15m --style compact \
    --predicate 'subsystem == "io.blue.voiceiq.ios.keyboard" AND category == "typing-model"' | grep "typing model" || true
  echo "MEASURED with the typing model on the simulator's CPU (not the budget gate)"
  exit "$status"
fi
if (( status == 1 )); then
  echo "▸ Over budget: once more"
  status=0
  measure 2 || status=$?
fi
case $status in
  0) echo "PASS: the keyboard's memory is within budget" ;;
  1) echo "FAIL: the keyboard's memory is over budget in two runs" ;;
  *) echo "UNUSABLE: no usable run; nothing was measured" ;;
esac
exit "$status"
