# AGENTS.md — Weeve Companion

iOS + macOS apps for recording voice notes with live on-device
transcription, CloudKit sync between devices, and AI summaries. Both apps
compile the same `Apps/Shared` composition root and the same feature
packages; only the shell differs (TabView on iOS, sidebar on macOS).

## Fast verification loop (use this, not full app builds)

Almost all code lives in local SPM packages that build and test on the Mac
host in seconds. Build KMP once before resolving packages that depend on it:

```bash
./Scripts/build-kmp.sh release
```

Then run the tests for the package you touched:

```bash
cd Packages/<PackageName> && swift test
```

Run everything (pre-commit gate):

```bash
./Scripts/test-all.sh
```

Only build the app targets when you changed `Apps/` or `project.yml`:

```bash
xcodegen generate   # required after editing project.yml; .xcodeproj is gitignored
xcodebuild -project Weeve.xcodeproj -scheme WeeveMac -destination 'platform=macOS' build
xcodebuild -project Weeve.xcodeproj -scheme Weeve \
  -destination 'platform=iOS Simulator,name=iPhone 16' \
  CODE_SIGNING_ALLOWED=NO build
```

Changing `Apps/Shared` requires both app targets to build — it compiles
into each. If provisioning errors appear on a fresh machine, add
`-allowProvisioningUpdates`.

On a fresh checkout, prepare Xcode with `./Scripts/bootstrap.sh`. The script
builds the gitignored KMP XCFramework before Xcode resolves the local
`WeeveKMPBridge` package, then generates the project and resolves packages.

## Package map (dependencies point downward only)

| Package | What lives there | Depends on |
|---|---|---|
| `Packages/WeeveCore` | Domain models (`Transcript`, `TranscriptSegment`), `TranscriptStore` protocol, `InMemoryTranscriptStore`, `Log` categories, fixtures | nothing |
| `Packages/WeeveSync` | `FileTranscriptStore`, `RecordMapping` (CKRecord ↔ Transcript), `CloudKitTranscriptSync` (CKSyncEngine) | WeeveCore |
| `KMP/shared` | Transcript assembly, summary mutation rules, Anthropic prompt/Ktor networking, exported DTO/facade | coroutines, serialization, Ktor, SKIE |
| `Packages/WeeveKMP` | Local binary target for generated `WeeveShared.xcframework` | KMP artifact |
| `Packages/WeeveKMPBridge` | Swift actors, main-actor assembler, native DTO/error mapping | WeeveKMP, WeeveAI, WeeveCore |
| `Packages/WeeveAI` | Native `Summarizer` seam and Speech/Mock transcription implementations | WeeveCore |
| `Packages/WeeveDesignSystem` | Color/typography/spacing tokens, `Badge`, `RecordButton` — **no domain types, no Weeve dependencies** | nothing |
| `Packages/WeeveFeatures` | `CaptureFeature` and `TranscriptsFeature` targets (views + view models + routers) | Core, AI, KMPBridge, DesignSystem |
| `Apps/Shared` | Composition root compiled into both apps: `AppDependencies`, `RootView`, `@main` | all packages |
| `Apps/iOS`, `Apps/macOS` | Only generated Info.plist/entitlements (declared in `project.yml`) | — |

Hard rules:
- Feature targets never depend on each other or on `WeeveSync`; features see
  persistence only through the `TranscriptStore` protocol. Cross-feature
  flows compose in the app target.
- `WeeveCore` and `WeeveSync` and `WeeveAI` must stay platform-agnostic
  (iOS + macOS, no UIKit outside `#if canImport(UIKit)`) — they are destined
  to be shared with the macOS app.
- New code in packages, not in `Apps/`. The app targets only wire things.
- Async Apple-facing KMP APIs are top-level suspend functions. Swift actors
  store only native Sendable values and opaque string handles; never store an
  async Kotlin client object in Swift.
- Code in `Apps/Shared` must compile on both platforms — platform
  differences live behind `#if os(...)` in the shell, never in features.

## Architecture conventions

- MVVM with `@Observable` view models, `@MainActor` isolated. Views hold
  them in `@State` via `State(initialValue:)` in the view's `init`.
- Navigation is route-based: a feature has a `Route` enum + an `@Observable`
  router owning the path. Views emit intents; they never construct
  destination views. No UIKit coordinators.
- Every mutation of a `Transcript` must bump `modifiedAt` — sync conflict
  resolution is last-writer-wins on that field (see docs/SYNC-DESIGN.md).
- Store observation: view models expose `func startObserving() async` that
  runs a `for await` loop; views call it from `.task` so cancellation is
  structured. Do not store unstructured observation `Task`s in view models.
- AI prompts live as `.md` resources under `KMP/shared/src/commonMain/resources/`.
  Never inline prompt strings in Swift or Kotlin source.
- API keys come from the environment (dev) or Keychain (prod); never
  hardcode or write them to UserDefaults.
- Logging goes through the shared `Log` categories in WeeveCore. Do not
  create ad-hoc `Logger(subsystem:category:)` instances.

## Swift conventions

- Swift 6 with strict concurrency; everything must compile without
  `@unchecked Sendable` (`@preconcurrency import` for AVFoundation/Speech is
  the accepted exception).
- Swift Concurrency only: no Combine, no `DispatchQueue` where `Task`,
  actors, or `AsyncStream` express the same thing. Low-level locking uses
  `Synchronization.Mutex` (see `ChangeBroadcaster`).
- All tests use Swift Testing (`import Testing`, `#expect`) — never XCTest.
- No polling loops or sleep-based waits in tests. Structure code so tests
  can await something deterministic (see `MockLiveTranscriber`'s
  `finishesAfterScript` and `CaptureViewModel.transcriptionTask`).
- Add or update tests for the code you change, even if nobody asked.
  Never weaken an assertion just to make a test pass.
- Extract logic that needs testing into pure types (see `SharedTranscriptAssembler`)
  instead of testing through async view-model machinery.

## Project file

`Weeve.xcodeproj` is **generated** from `project.yml` by XcodeGen and is
gitignored. Never edit a `.pbxproj`. Change `project.yml`, run
`xcodegen generate`, and commit only the yml.

## Docs

- `docs/ARCHITECTURE.md` — layering, data flow, AI provider setup
- `docs/SYNC-DESIGN.md` — CloudKit design: zone, conflict policy, system-field cache
- `plans/` — implementation plans for larger work; write one before
  multi-package changes
