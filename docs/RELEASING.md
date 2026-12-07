# Releasing VoiceiQ

VoiceiQ ships two apps from one project, built on the same `VoiceIQCore`
package, with one version number. Releases normally run in GitHub Actions:
pushing a new `MARKETING_VERSION` to `main` builds and ships both apps. That
flow, its secrets and the Mac auto-update are in [UPDATES.md](UPDATES.md). This
page covers the scripts it runs, which also work on a release Mac:

| | macOS | iPhone |
| --- | --- | --- |
| Script | `scripts/release.sh` | `scripts/release-ios.sh` |
| Channel | Notarized DMG and ZIP on GitHub Releases, with Sparkle auto-update | TestFlight |

Both scripts follow the same flow and stop at the first failure:

```text
preflight (tools, identity, credentials)
  → scripts/test.sh (VoiceIQCore)
  → xcodegen generate
  → Release build or archive, manual signing
  → verify signature and entitlements
  → publish (notarize + DMG, or upload to TestFlight)
```

`SKIP_TESTS=1` skips the test step when it has just been run.

## Before any release

1. Bump `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in `project.yml`.
   They are set once, under `settings`, for all four targets. The build
   number must be higher than every build already on TestFlight or GitHub.
2. Confirm `./scripts/build.sh` and `./scripts/build-ios.sh` pass.
3. Confirm the production models are available with a real dictation
   (STT-3.7 Realtime and `gpt-6-luna` on the LLM Gateway) and a short
   meeting (STT-3.7 with speaker labels).
4. Run the keyboard memory check on the release commit, on the Mac mini
   with a release queue slot:
   `scripts/mac-queue.sh wait <thread> release "keyboard memory"`, then
   `scripts/keyboard-memory/check.sh`, then `scripts/mac-queue.sh done <thread>`.
   It takes about 10 minutes (20 when over budget) and must print PASS (exit 0). Over budget in two
   runs (exit 1) stops the release until the growth is explained and fixed,
   or the budget in `scripts/keyboard-memory/budget.py` is raised on
   purpose. Exit 2 means the harness made no usable run (see its message),
   not a pass. Budget and method: [IOS.md](IOS.md), Memory.

No model weights ship in either app bundle; downloaded on-device models live
in Application Support. The Mac UI links `VoiceIQCore`; the keyboard
and Live Activity link only `VoiceIQBridge`. The Mac helper,
`VoiceiQLocalSpeech`, links `VoiceIQInference` so downloaded speech, speaker
separation, and writing models run outside the UI process.

Both release scripts run `scripts/check-app-bundle.py` to reject bundled model
weights and accidental runtime dependencies. It fails if the app bundles a
Core ML, ONNX, GGUF or safetensors model or FluidAudio TTS bundles, if the
Mac UI links FluidAudio, if any binary links the retired NeMo normalizer, or
if the helper links app or database code. To check
an existing build, pass the Mac app path or the app inside an iOS device
archive:

```bash
python3 scripts/check-app-bundle.py build/release/DerivedData/Build/Products/Release/VoiceiQ.app
python3 scripts/check-app-bundle.py build/ios/VoiceiQ.xcarchive/Products/Applications/VoiceiQ.app
```

Keep the iOS archive's dSYMs for this check because its app executable is stripped.
The macOS target embeds `Contents/Helpers/VoiceiQLocalSpeech.app`. Xcode signs
this background app with the same Developer ID and hardened runtime; the host's
notarization submission includes it. Verify the nested signature with
`codesign --verify --deep --strict VoiceiQ.app`. Do not distribute the helper
separately.

## macOS

`scripts/release.sh` produces a Developer ID signed, notarized, and stapled app
and DMG. It stops on any signing, entitlement, notarization, or Gatekeeper
failure.

### Prerequisites

A keychain must contain this identity:

```text
Developer ID Application: Blue Lobster Technology PTE. LTD (G8K3545FJ2)
```

The MacBook has it in the login keychain. Any other Mac (the Mac mini) gets a
copy of the same identity, not a new certificate: the API key cannot create
Developer ID certificates (Apple allows that only to the Account Holder), and
the Developer ID profile names this certificate. To set up another Mac:

1. On the MacBook, in Keychain Access › login › My Certificates, select
   "Developer ID Application: …", File › Export Items…, save as `.p12` with a
   password. macOS asks for the login password; it cannot be done over SSH.
2. Copy the `.p12` to the other Mac and run:

   ```bash
   P12=~/DeveloperID.p12 P12_PASSWORD='…' scripts/setup-mac-signing.sh
   ```

   It imports the identity into `~/Library/Keychains/voiceiq-signing.keychain-db`
   (the release keychain, unlocked by the release scripts with
   `~/.voiceiq-signing/keychain.pass`, so signing works from SSH), installs the
   Developer ID profile with asc, and checks the notarization variables. Delete
   the `.p12` afterwards. Run it without `P12` any time to see what is missing.

It also needs the Developer ID provisioning profile "VoiceiQ macOS Developer ID"
in `~/Library/Developer/Xcode/UserData/Provisioning Profiles`. Release builds
carry the iCloud key-value storage entitlement (dictionary sync) and the
CloudKit container `iCloud.io.blue.voiceiq` (history sync, both in
`App/VoiceIQ-Release.entitlements`), which macOS allows only with a profile;
without it the build fails at signing, and with a profile that lacks the
container the signed app does not launch. Debug builds are ad-hoc and have no
iCloud. The profile is for App ID `io.blue.voiceiq` with the iCloud capability
and the container `iCloud.io.blue.voiceiq` assigned:

```bash
asc --profile voiceiq profiles list --profile-type MAC_APP_DIRECT
asc --profile voiceiq profiles download --id PROFILE_ID --output VoiceiQ-macOS.provisionprofile
```

Name the installed file `<UUID>.provisionprofile` (the UUID inside the profile).

**Key sync (iCloud Keychain).** Both apps list the keychain group
`G8K3545FJ2.io.blue.voiceiq.keys`, after their own group, in
`keychain-access-groups`. The AssemblyAI key syncs between them through it
(`KeychainStore`). The profiles allow it through their `G8K3545FJ2.*`
keychain groups. Check this with `security cms -D -i <file> | grep -A3 keychain-access-groups`.
`scripts/release.sh` and `scripts/release-ios.sh` stop when the signed app
lacks the group. Without the group the key stays on each device, and nothing
else reports it. Rolling back to a build without the group loses the synced
key on that device: older builds read only the device item, which the
migration removed. The user enters the key again.

**History sync (CloudKit).** Set up on 2026-10-14; nothing more is needed
for a release. For reference, or to redo it:

1. The iCloud container `iCloud.io.blue.voiceiq` (description "VoiceiQ") is
   registered in the Developer portal (Identifiers › iCloud Containers) and
   assigned to the App IDs `io.blue.voiceiq` and `io.blue.voiceiq.ios`
   (iCloud capability, "Include CloudKit support", Configure). The API key
   cannot do this; `asc bundle-ids capabilities` has no container setting.
   Changing a capability makes the App ID's profiles INVALID.
2. "VoiceiQ macOS Developer ID" and "VoiceiQ iOS App Store" were deleted and
   recreated with the asc commands above and below, then installed. Check a
   profile with `security cms -D -i <file> | grep -A3
   icloud-container-identifiers`: it must list the container. The keyboard
   and Live Activity profiles have no iCloud and did not change.
3. The CloudKit Console (container `iCloud.io.blue.voiceiq`) has record type
   `Dictation` with fields `text` (String), `startedAt` (Date/Time),
   `durationSeconds` (Double), `appName` (String), `device` (String) and
   `status` (String), created in Development and deployed to Production
   (Deploy Schema Changes). The app creates its zone `History` itself. A new
   field must be added in Development and deployed the same way before a
   release that writes it, because Production rejects unknown fields. The
   Mac Release entitlements pin
   `com.apple.developer.icloud-container-environment` to Production so the
   Mac and the TestFlight iPhone app read the same records.
4. Meeting sync (`MeetingSync`) uses record type `Meeting` with one field,
   `payload` (Bytes). It was created in Development and deployed to
   Production on 2026-11-19 the same way; the deploy diff held only the new
   type and its default grants. The app creates its zone `Meetings` itself.

The shell must export these values before the script starts:

```bash
export APPLE_ID=...
export APPLE_APP_SPECIFIC_PASSWORD=...
export APPLE_TEAM_ID=...
```

The values are stored in `~/.zshrc` on the release machine. Source that file in the calling shell. The script checks that all three variables exist and never prints them.

### Build a release

```bash
source ~/.zshrc
./scripts/release.sh
```

The script performs this sequence:

1. Runs the `VoiceIQCore` tests.
2. Regenerates `VoiceIQ.xcodeproj` with XcodeGen.
3. Builds Release with manual Developer ID signing, hardened runtime, and a secure timestamp.
4. Verifies the app signature and rejects `get-task-allow`.
5. Creates a ZIP with `ditto` and submits it to Apple notarization.
6. Staples the app, checks it with Gatekeeper, and re-creates
   `build/release/VoiceiQ-<version>.zip` from the stapled app.
7. Builds `build/release/VoiceiQ-<version>.dmg` with `scripts/make-dmg.sh`.
8. Signs, notarizes, staples, and Gatekeeper-checks the DMG.

Step 4 also checks that Sparkle's `Autoupdate`, `Updater.app` and framework
carry the Developer ID team; the "Sign Sparkle helpers" build phase signs them.

Both `VoiceiQ-<version>.zip` and `VoiceiQ-<version>.dmg` are shareable as they
are: the app inside each carries a stapled notarization ticket, so testers can
open it after the usual first-launch confirmation without an internet check.

The bundle identifier is `io.blue.voiceiq`. Changing it resets the app's UserDefaults domain and requires users to grant microphone, Accessibility, and other TCC permissions again. `FileLayout` and `KeychainStore` migrate the previous VoiceiQ folder and API-key service, but macOS permissions cannot be migrated.

If the log shows "Finder scripting unavailable — DMG still works, layout will
be default", Finder did not answer the layout script in time (seen once on the
Mac mini, AppleEvent -1712). The DMG works but opens without the designed
window. Rebuild it from the stapled app, then sign, notarize and staple it as
`release.sh` does:

```bash
APP=build/release/DerivedData/Build/Products/Release/VoiceiQ.app
APP_NAME=VoiceiQ scripts/make-dmg.sh "$APP" build/release/VoiceiQ-<version>.dmg
```

### Verification

Inspect an existing release without submitting another notarization job:

```bash
codesign -dvv "build/release/DerivedData/Build/Products/Release/VoiceiQ.app"
codesign -d --entitlements :- "build/release/DerivedData/Build/Products/Release/VoiceiQ.app"
spctl -a -t exec -vv "build/release/DerivedData/Build/Products/Release/VoiceiQ.app"
xcrun stapler validate "build/release/VoiceiQ-<version>.dmg"
spctl -a -t open --context context:primary-signature -vv "build/release/VoiceiQ-<version>.dmg"
```

Do not distribute an artifact if any command fails. There is no unsigned or unnotarized fallback.

### Every macOS release

1. Complete the product reliability checklist in `docs/design/product-reliability.md`.
2. Smoke-test onboarding, API-key storage, permissions, dictation, history, and the DMG install flow on a clean macOS account.
3. Check that every CloudKit record type and field the release writes is
   deployed to Production (see History sync above): `Dictation` (history sync,
   deployed 2026-10-14) and `Meeting` (meeting sync, deployed 2026-11-19 for 0.7.10).
   Production rejects unknown types and fields, so the TestFlight and
   Developer ID builds would fail to sync.
4. Push the version change; the release workflow publishes the GitHub
   release with the ZIP, DMG and Sparkle appcast. By hand:
   `scripts/publish-github-release.sh` (dry run first with `DRY_RUN=1`). See
   [UPDATES.md](UPDATES.md).

Notarization uses the App Store Connect API key when `ASC_KEY_ID`,
`ASC_ISSUER_ID` and `ASC_PRIVATE_KEY_PATH` are set (CI), otherwise the
`APPLE_ID` variables.

## iPhone (TestFlight)

`scripts/release-ios.sh` archives the `VoiceIQiOS` scheme, signs the app and
both extensions for the App Store, uploads the build, and waits until App Store
Connect has processed it. The internal group "VoiceiQ Internal" has automatic
distribution, so a processed build reaches its testers without another step.
For releases from `main`, the script then adds the build to the external
group "VoiceiQ Public", whose public link anyone can join, and submits it for
Beta App Review; its testers get the build once Apple approves it
([Public TestFlight group](#public-testflight-group)).

```bash
./scripts/release-ios.sh                 # upload with asc (default)
UPLOAD=xcode ./scripts/release-ios.sh    # upload with Xcode's signed-in account
UPLOAD=none ./scripts/release-ios.sh     # everything except the upload
TEST_NOTES_FILE=notes.txt ./scripts/release-ios.sh   # set TestFlight What to Test
```

asc signs in with the `ASC_KEY_ID`, `ASC_ISSUER_ID` and `ASC_PRIVATE_KEY_*`
variables when they are set (CI), otherwise with the stored profile `voiceiq`.

The script performs this sequence:

1. Checks xcodegen, that the selected Xcode has the iOS 27 SDK or later
   (App Store Connect requires it from April 2027, ITMS-90725), the Apple
   Distribution identity, the three App Store profiles and, for
   `UPLOAD=asc`, that the asc profile can see the app. The release workflow
   runs on GitHub's `xcode-27` runner image for this reason.
2. Runs the `VoiceIQCore` tests.
3. Uses `CURRENT_PROJECT_VERSION` as the build number, the same as the Mac
   app's, and stops if TestFlight already has that build.
4. Runs `scripts/archive-ios.sh`, which regenerates the project, archives
   Release to `build/ios/VoiceiQ.xcarchive` and exports
   `build/ios/export/VoiceiQ.ipa`.
5. Verifies every bundle's signature, checks for the shared App Group, and
   rejects `get-task-allow`.
6. Uploads with `asc publish testflight --upload-only --wait` and sets What to
   Test from `TEST_NOTES_FILE`.
7. For a release from `main`, runs `asc publish testflight --build-number
   BUILD --group "VoiceiQ Public" --submit --confirm` (skipped with
   `TESTFLIGHT_PUBLIC=0`), which adds the build to the external group and
   submits it for Beta App Review. A failure here is reported (a GitHub
   error annotation in CI) but does not fail the release, because the build
   is already on "VoiceiQ Internal". With
   `UPLOAD=xcode` the script runs `xcodebuild -exportArchive` with the
   `upload` destination instead of steps 6 and 7, and the build goes to
   "VoiceiQ Internal" only.

### One-time setup on a release Mac

**Signing.** The team's Apple Distribution identity must be in a keychain,
and the three App Store profiles named in `project.yml`
(`PROVISIONING_PROFILE_SPECIFIER`) must be installed in
`~/Library/Developer/Xcode/UserData/Provisioning Profiles`.

On the Mac mini the key lives in `~/Library/Keychains/voiceiq-signing.keychain-db`,
which the script unlocks with `~/.voiceiq-signing/keychain.pass`. With an asc
key the profiles can be recreated from the terminal:

```bash
asc --profile voiceiq profiles list --profile-type IOS_APP_STORE
asc --profile voiceiq profiles download --id PROFILE_ID --output profile.mobileprovision
```

A profile lists the capabilities its App ID had when it was made. After a
capability is added (iCloud on `io.blue.voiceiq.ios` on 2026-09-28), delete the
profile and create it again with the same name, then install the new file and
remove the old one:

```bash
asc --profile voiceiq profiles delete --id OLD_PROFILE_ID --confirm
asc --profile voiceiq profiles create --name "VoiceiQ iOS App Store" --profile-type IOS_APP_STORE \
  --bundle BUNDLE_ID_RESOURCE_ID --certificate APPLE_DISTRIBUTION_CERT_ID
```

**asc (App Store Connect CLI, https://asccli.sh).** Uploads, build numbers
and TestFlight go through asc with the App Store Connect team API key
"VoiceiQ release" (App Manager role). On the Mac mini it is set up already:

| Item | Location |
| --- | --- |
| asc | `scripts/install-asc.sh` (`~/.local/bin/asc`, on PATH ahead of Homebrew), telemetry disabled |
| Private key | `~/.asc/keys/AuthKey_<KEY_ID>.p8` (0600) |
| asc profile `voiceiq` | `~/.asc/config.json` (0600). The login keychain cannot be written from SSH or agent sessions, so asc keeps it in its config file. |

asc is pinned to one release in `scripts/install-asc.sh` (`ASC_VERSION` and
the SHA-256 of each macOS binary), which CI and `setup-asc.sh` both use;
`release-ios.sh` refuses any other version. Homebrew is not used because the
GitHub runner image's formula lagged several releases behind. To upgrade,
read the release notes from the installed version up for changes to the
commands the scripts use, update the version and hashes from
`asc_<version>_checksums.txt`, and rerun `setup-asc.sh` on the Mac mini.

Check it with `asc --profile voiceiq apps view --id APP_ID`, where `APP_ID` is
the value in `scripts/release-ios.sh`. To set up
another Mac, download a Team Key (App Store Connect → Users and Access →
Integrations → App Store Connect API → Team Keys, App Manager role; the `.p8`
downloads only once) and run:

```bash
KEY_FILE=~/Downloads/AuthKey_XXXXXXXXXX.p8 ISSUER_ID=<issuer ID above the Team Keys table> ./scripts/setup-asc.sh
```

`setup-asc.sh` can also create the key itself through an Apple web session
(`APPLE_ID=… ./scripts/setup-asc.sh`, prompts for the password and a
two-factor code). If a key leaks, revoke it on the same page.

Exporting an App Store IPA reserves its build number in App Store Connect
("awaiting upload"). `release-ios.sh` deletes that reservation before it
uploads and after a dry run, so it does not block the number.

**Xcode fallback.** Without an asc key, `UPLOAD=xcode` uploads through the
Apple Account signed in to Xcode (Settings → Accounts). Run it from the
logged-in desktop session, not a plain SSH shell, because signing needs the
unlocked login keychain.

### What asc can and cannot do with the API key

With the key: builds and uploads, build numbers, TestFlight groups and
testers, bundle IDs and their capabilities, certificates, and provisioning
profiles (`asc --profile voiceiq profiles list --profile-type IOS_APP_STORE`).

The public API does not create App Groups, assign them to bundle IDs, or
create app records. For those, asc needs an Apple web session
(`asc web auth login`: password and two-factor code), which expires, so they
stay out of the release script:

```bash
asc web app-groups create --name "<name>" --identifier <app group> --confirm
asc web apps create --name "<app name>" --bundle-id <app bundle id> --sku <sku>
```

The first release was set up in the Developer portal by hand; what the team
needs is listed in [IOS.md](IOS.md#apple-developer-setup).

### Every iPhone release

1. Install the TestFlight build on a physical iPhone. Add the keyboard, allow
   Full Access, dictate in two apps (the second without a bounce), end the
   session from the Dynamic Island, and record a short meeting.
2. For a release from `main`, check that the build reached "VoiceiQ Public"
   and its Beta App Review state:
   `asc testflight review submissions list --build-id BUILD_ID`.

### Public TestFlight group

"VoiceiQ Public" is an external group with its public link and tester
feedback on. Anyone with the link can install builds Apple has approved for
it, up to 10,000 testers. Each release's build goes through Beta App Review
before the group gets it: usually within a day for the first build of a
version, and often at once for later builds of an approved version.

Every release from `main` goes to the group, the same as "VoiceiQ Internal"
(`TESTFLIGHT_PUBLIC` defaults to `1` on `main` and `0` on other branches or
a detached HEAD). It was turned on once `main` had the free on-device default (AssemblyAI key optional, with its consent screen)
and onboarding that no longer asks for a key, so the first build Beta App
Review saw had both. Only releases from `main` go public: in CI the step is
skipped for a release dispatched from any other branch, and for a dispatch
with the `testflight_public` input off. On a Mac, a run from another branch
or a detached HEAD stays internal unless `TESTFLIGHT_PUBLIC=1`, and `TESTFLIGHT_PUBLIC=0` skips
the group for one run from `main`. `UPLOAD=xcode` never sends to the group.

A failed public step does not fail the release, and rerunning the job does
not retry it (the job stops at the build-number check). Send the build by
hand once the cause is fixed; asc reuses an existing submission:

```bash
asc --profile voiceiq publish testflight --app APP_ID --build-number BUILD --platform IOS \
  --group "VoiceiQ Public" --submit --confirm
```

Beta App Review needs the following. Before it changes anything,
`asc publish testflight --submit` checks the rows it can and names each
missing field with the asc command that sets it:

| Requirement | Where it is set |
| --- | --- |
| Beta app description and feedback email | TestFlight → Test Information, or `asc testflight app-localizations update` |
| Review contact first and last name, phone and email | TestFlight → Test Information, or `asc testflight review edit` |
| Review notes | Test Information → Beta App Review Information. They say the app dictates on device with no key or sign-in, and describe the optional AssemblyAI account and its consent screen |
| Export compliance | `ITSAppUsesNonExemptEncryption` is `false` in the iOS Info.plist, so builds never wait on the compliance question |
| What to Test | Set per build from `TEST_NOTES_FILE` (step 6) |

asc checks every row except "Review notes" and "What to Test": a build without
them is still submitted, and App Review may reject it.

The group was created once with:

```bash
asc --profile voiceiq testflight groups create --app APP_ID --name "VoiceiQ Public" \
  --public-link-enabled --feedback-enabled
```

The public link is in the group's `publicLink` attribute
(`asc --profile voiceiq testflight groups list --app APP_ID --external --output json`)
and starts accepting testers once a build is approved.
