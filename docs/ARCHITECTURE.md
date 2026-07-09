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
│  WeeveAI     │  │  WeeveCore   │ │ WeeveDesignSystem  │
│ Summarizer,  │  │ models,      │ │ tokens, components │
│ LiveTranscriber│ │ TranscriptStore│ │ (no domain deps) │
└───────┬──────┘  └───────▲──────┘ └────────────────────┘
        │                 │ implemented by
        │         ┌───────┴──────┐
        └────────►│  WeeveSync   │  ◄─ wired only in the app target
                  │ FileStore,   │
                  │ CloudKit sync│
                  └──────────────┘
```

Dependencies point downward only. Features never import `WeeveSync` — they
see persistence through the `TranscriptStore` protocol, so sync is an
app-level concern that can be swapped or disabled without touching features.

## Why this shape

- **Fast agentic verification.** Every layer is an SPM package that builds
  and tests on the Mac host (`swift test`, seconds) — no simulator, no
  xcodebuild. This is the core enabler for agent-driven development.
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
- Pure logic extracted into plain structs (`TranscriptAssembler`) so the
  interesting behavior is testable without async machinery.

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
2. `TranscriptAssembler` folds partial updates into `volatileText` and final
   updates into `TranscriptSegment`s.
3. `stopRecording()` builds a `Transcript` (`source: .current`) and saves it
   to the `TranscriptStore`.
4. The store broadcasts a change; `CloudKitTranscriptSync` diffs and queues
   an upload; `TranscriptListViewModel` reloads. Mac recordings arrive
   through the same change stream — the list cannot tell the difference.

## AI providers

- `Summarizer` is the seam. `AnthropicSummarizer` (Messages API,
  `claude-sonnet-5` by default) is used when `ANTHROPIC_API_KEY` is present
  in the environment; `MockSummarizer` otherwise, so the app always runs.
- Prompts are versioned `.md` resources rendered by `PromptTemplate`, which
  throws on unresolved placeholders — a renamed variable fails in tests, not
  in production.
- Summaries are persisted on the `Transcript` and sync like any other field:
  generated once, visible on all devices.
- Production key storage belongs in the Keychain; the environment variable
  is a development convenience only.

## Known simplifications (prototype)

- The legacy `SpeechLiveTranscriber` fallback (pre-26 OSes) reports the
  session as one utterance → one segment. The primary
  `SpeechAnalyzerLiveTranscriber` path already produces sentence-level
  segments with real timestamps.
- Audio is not persisted — only the transcription. If audio files become a
  feature, store them as `CKAsset`s next to the record.
- `FileTranscriptStore` loads everything into memory per fetch; fine for
  hundreds of transcripts, revisit (GRDB/SwiftData) beyond that.
