# Info.plist drift: calendar usage string (2026-12-11)

## What we found

project.yml declares `NSCalendarsFullAccessUsageDescription` for the Mac app and the iOS app, but the committed `App/Info.plist` and `iOS/App/Info.plist` lacked it.

## Did it ship broken?

No. Every build path runs `xcodegen generate` first (ci.yml, release.yml through `scripts/release.sh` and `scripts/release-ios.sh` → `scripts/archive-ios.sh`), and xcodegen writes the plists from project.yml, so the built app gets the key.

- Mac: the published `VoiceiQ-0.13.0.zip` (0.13.0, build 100) has the key in `Contents/Info.plist` with the project.yml text. Checked on the downloaded release asset.
- iOS: the TestFlight build can't be downloaded here. release.yml's ios job runs `scripts/release-ios.sh`, which archives through `scripts/archive-ios.sh`, which runs `xcodegen generate` first, so the archive is built from project.yml the same way.

## Fix

- Added the key to both committed plists, with the exact project.yml strings.
- CI's App build job now runs `git diff --exit-code -- '*Info.plist'` right after `xcodegen generate`, so any committed plist that differs from what project.yml generates fails CI.

## Why a CI check and not a script

xcodegen only runs on macOS runners, and those jobs already generate the project. Diffing there costs nothing and catches drift in all five plists.
