# Architecture

## Layering

```
┌─────────────────────────────────────────────────┐
│  Apps/iOS/Weeve            (composition root)   │
│  Apps/macOS/…              (future: Weeve Mac)  │
└──────────────┬──────────────────────────────────┘
               │ wires concrete types into…
┌──────────────▼──────────────────────────────────┐
│  WeeveFeatures: CaptureFeature, TranscriptsFeature │
│  (views, @Observable view models, routers)      │
└───────┬─────────────────┬───────────────┬───────┘
        │                 │               │
┌───────▼──────┐  ┌───────▼──────┐ ┌──────▼─────────────┐
│ WeeveKMPBridge│ │  WeeveCore   │ │ WeeveDesignSystem  │
│ actors + DTO │  │ models/store │ │ tokens, components │
│ mapping      │  └───────▲──────┘ └────────────────────┘
└───────┬──────┘          │ implemented by
        │          ┌───────┴──────┐
┌───────▼──────┐   │  WeeveSync   │  ◄─ wired only in the app target
│ WeeveShared  │   │ FileStore,   │
│ static KMP   │   │ CloudKit sync│
│ business/HTTP│   └──────────────┘
└──────────────┘
```

Dependencies point downward only. Features never import `WeeveSync` — they
see persistence through the `TranscriptStore` protocol, so sync is an
app-level concern that can be swapped or disabled without touching features.

## Why this shape

- **Fast agentic verification.** Swift layers are local SPM packages and the
  shared layer has host Kotlin/Native tests. `Scripts/test-all.sh` builds the
  XCFramework first, then runs Kotlin, Android compile, and Swift suites.
- **macOS reuse.** `WeeveCore`, `WeeveSync`, and `WeeveAI` are multiplatform
  (iOS 18 / macOS 15) and UIKit-free. The macOS app adopts them by adding
  package dependencies; only the feature UI differs. When the macOS
  codebase is available, either move it into `Apps/macOS/` (monorepo) or
  extract `Packages/` into a shared repo — the package boundaries stay.
- **Thin, generated project.** The `.xcodeproj` is generated from
  `project.yml` (XcodeGen) and gitignored. No pbxproj merge conflicts, and
  agents edit declarative YAML instead of opaque project files.

## Feature pattern

Each feature target contains:

- `<Feature>Route` enum + `@Observable` router owning `[Route]` — views emit
  intents (`router.showDetail(id)`) and never build destination views.
  Deep links and AI-driven navigation ("open the note about X") are just
  route values.
- `@MainActor @Observable` view models taking protocol dependencies in
  `init`. No singletons, no service locators.
- Shared pure logic lives in Kotlin (`SharedTranscriptAssembler` and summary
  mutation policy); `KMPTranscriptAssembler` gives Swift a main-actor-owned
  native-value adapter.

## Recording → transcript flow

1. `CaptureViewModel.startRecording()` asks the injected `LiveTranscriber`
   for an `AsyncThrowingStream<TranscriptionUpdate, Error>`.
   - Device on iOS/macOS 26+: `SpeechAnalyzerLiveTranscriber`
     (AVAudioEngine + SpeechAnalyzer/SpeechTranscriber) — works without
     Siri/Dictation enabled and yields sentence-level segments.
   - Device on older OS versions: `SpeechLiveTranscriber`
     (AVAudioEngine + SFSpeechRecognizer); requires Siri or Dictation to be
     enabled for its on-device engine.
   - Simulator/tests/previews: `MockLiveTranscriber` (scripted).
2. `KMPTranscriptAssembler` sends portable updates to the synchronous shared
   assembler, maps drafts to native segments, and preserves Swift UUIDs.
3. `stopRecording()` builds a `Transcript` (`source: .current`) and saves it
   to the `TranscriptStore`.
4. The store broadcasts a change; `CloudKitTranscriptSync` diffs and queues
   an upload; `TranscriptListViewModel` reloads. Mac recordings arrive
   through the same change stream — the list cannot tell the difference.

## AI providers

- `Summarizer` is the native seam. `KMPAnthropicSummarizer` is a Swift actor
  that owns only native Sendable values and an opaque string handle. Kotlin
  owns the handle-keyed Ktor client registry and exposes top-level SKIE
  `async throws` functions with bidirectional cancellation.
- The Anthropic prompt is the versioned KMP `.md` resource. Gradle generates
  its escaped Kotlin constant, and tests fail on unresolved placeholders.
- Expected failures return stable `SharedErrorDTO` values. Only cancellation
  crosses exceptionally and is mapped by SKIE to `CancellationError`.
- `ANTHROPIC_API_KEY` selects the KMP client; `MockSummarizer` remains the
  no-key development and preview implementation.
- Summaries are persisted on the `Transcript` and sync like any other field:
  generated once, visible on all devices.
- Production key storage belongs in the Keychain; the environment variable
  is a development convenience only.

## Apple interop boundary

- Build with `./Scripts/build-kmp.sh release` before resolving
  `Packages/WeeveKMP` on a fresh checkout. The generated XCFramework is local
  and ignored by Git.
- Async Kotlin entry points stay top-level. Swift 6 correctly rejects async
  instance calls on persistent non-Sendable Kotlin receivers.
- Every Swift source importing `WeeveShared` also imports Foundation. No
  `@unchecked Sendable`, `@preconcurrency import WeeveShared`, detached task,
  semaphore, Combine adapter, or extra Apple package is used.
- The framework payload is static. Xcode may copy a codeless framework stub
  into the app bundle for binary-target packaging; the app has no dynamic
  `WeeveShared` load command and the stub exports no symbols.

## Known simplifications (prototype)

- The legacy `SpeechLiveTranscriber` fallback (pre-26 OSes) reports the
  session as one utterance → one segment. The primary
  `SpeechAnalyzerLiveTranscriber` path already produces sentence-level
  segments with real timestamps.
- Audio is not persisted — only the transcription. If audio files become a
  feature, store them as `CKAsset`s next to the record.
- `FileTranscriptStore` loads everything into memory per fetch; fine for
  hundreds of transcripts, revisit (GRDB/SwiftData) beyond that.
