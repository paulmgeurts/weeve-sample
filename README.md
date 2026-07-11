# Weeve Companion

iOS and macOS apps: record voice notes with live on-device transcription,
sync them between devices via CloudKit, and summarize them with AI. Both
apps share the same composition root (`Apps/Shared`) and feature packages.

Agent-first codebase: conventions live in [AGENTS.md](AGENTS.md), design docs
in [docs/](docs). Almost all code is in local Swift packages that test in
seconds on the Mac host.

## Getting started

```bash
brew install xcodegen        # once
./Scripts/bootstrap.sh       # builds KMP, generates Xcode, resolves packages
open Weeve.xcodeproj         # schemes: Weeve (iOS), WeeveMac (macOS)
```

The bootstrap order matters: `WeeveShared.xcframework` is generated locally
and ignored by Git, but SwiftPM must be able to find it when Xcode first
resolves `WeeveKMPBridge`. Re-run the bootstrap after a fresh checkout or a
Kotlin toolchain change.

The KMP build requires JDK 17. `JAVA_HOME` is used when valid; otherwise the
scripts ask macOS for an installed JDK 17. Android compilation in the full
test gate also requires an Android SDK configured through `ANDROID_HOME` or
the standard Android Studio location.

Signing uses `DEVELOPMENT_TEAM` from `project.yml`. The shared CloudKit
container `iCloud.app.weeve.companion` is registered to that team; first
build on a new machine may need `-allowProvisioningUpdates`.

To see sync in action: run WeeveMac on the Mac and Weeve on an iPhone
signed into the same iCloud account, record on one, watch the Library on
the other (remote pushes don't reach simulators — use a device, or
relaunch the sim app to fetch).

Works out of the box without any setup:

- **Simulator** uses `MockLiveTranscriber` (scripted transcription — no mic).
- **No `ANTHROPIC_API_KEY`** in the scheme → `MockSummarizer`.
- **No iCloud account** → local-only storage, sync silently disabled.

## Tests

```bash
./Scripts/test-all.sh                    # all packages
cd Packages/WeeveSync && swift test      # one package (seconds)
```

## Layout

```
Apps/Shared             composition root, compiled into both apps (3 files)
Apps/iOS, Apps/macOS    generated Info.plist + entitlements per app
Packages/
  WeeveCore             domain models + store protocol      (shared w/ macOS)
  WeeveSync             file store + CKSyncEngine sync      (shared w/ macOS)
  WeeveAI               transcription + summarization       (shared w/ macOS)
  WeeveDesignSystem     tokens + components
  WeeveFeatures         CaptureFeature, TranscriptsFeature
  WeeveKMP              local binary-package wrapper
  WeeveKMPBridge        Swift concurrency and DTO adapters
KMP/shared              Kotlin Multiplatform business/networking layer
project.yml             XcodeGen manifest (xcodeproj is generated)
```
