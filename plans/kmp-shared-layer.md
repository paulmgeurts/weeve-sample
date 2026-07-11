# KMP shared layer with native Swift concurrency

Introduce a Kotlin Multiplatform layer for portable transcript assembly and
AI summarization while keeping SwiftUI, Speech/AVFoundation, FileStore,
CloudKit, Keychain, lifecycle, and OSLog native.

The work ships as dependent branches. Each branch targets its immediate
predecessor, stays independently buildable, and is reviewed bottom-up. One
writer owns all repository changes; reader agents inspect immutable commits
and return findings without editing the working tree.

## Decisions

- Kotlin 2.4.0, Gradle 9.3.1, AGP 9.1.1, Ktor 3.5.1,
  kotlinx-coroutines 1.11.0, kotlinx-serialization 1.11.0, and SKIE 0.10.13
  are pinned in a version catalog.
- One `KMP/shared` module initially, with `commonMain`, `appleMain`, and
  `androidMain` source sets.
- Targets: Android library (`compileSdk 36`, `minSdk 26`, JDK 17),
  `iosArm64`, `iosSimulatorArm64`, and `macosArm64`.
- Apple output is a static, distributable `WeeveShared.xcframework` consumed
  by a local Swift package. Its generated artifacts are not committed.
- SKIE provides real Swift `async` and typed `AsyncSequence` APIs with
  bidirectional cancellation. KMP-NativeCoroutines, Combine adapters, Koin,
  KMP-ObservableViewModel, and KMMBridge are not used.
- Exported Kotlin APIs are final, immutable, non-generic, explicitly named,
  and limited to the facade DTOs. Implementation details are internal or
  hidden from Objective-C.
- Wall-clock timestamps cross the boundary as epoch milliseconds. Relative
  transcription timing remains `Double` seconds to preserve Speech precision.
- The shared assembler returns segment drafts; Swift continues assigning
  persistent transcript-segment UUIDs until persistence models migrate.
- `KMPAnthropicSummarizer` is a Swift actor and the sole caller of the
  summary lifecycle API. Kotlin objects are converted to native `Sendable`
  Swift values inside the actor before results return.
- Export suspend entry points as top-level Kotlin functions. SKIE generates
  instance async wrappers as concurrent Swift calls, and Swift 6 correctly
  rejects sending an actor-owned, non-`Sendable` Kotlin receiver into them.
  A handle-keyed, mutex-protected Kotlin registry holds Ktor clients;
  top-level summarize and close functions provide the Swift boundary without
  unsafe Sendable declarations. Swift actors retain only native string
  handles and native configuration values.
- No `@unchecked Sendable`, `@preconcurrency import WeeveShared`,
  `nonisolated(unsafe)`, `Task.detached`, semaphores, or Combine.

## Interop and failure contract

Expected failures cross the Objective-C boundary as a final
`SummaryOutcomeDTO` containing either a `SummaryDTO` or a `SharedErrorDTO`
with stable `code`, `message`, and `retryable` fields. Objective-C export only
guarantees that `@Throws` becomes `NSError`; it does not guarantee stable
access to custom Kotlin exception properties.

The exported suspend entry point uses
`@Throws(CancellationException::class)`, rethrows cancellation, catches every
other throwable, and returns a normalized error outcome. Undeclared Kotlin
exceptions must never reach Swift. SKIE maps the exceptional cancellation to
Swift `CancellationError`; the Swift actor maps error outcomes to native
`SummarizationError` values.

Future flows exposed through SKIE are non-throwing. Recoverable failures are
event values, because custom exceptions escaping a Flow can terminate the
Swift process. SwiftUI `.task` remains the owner of observation lifetimes.

The Ktor client is long-lived inside a Kotlin-owned facade, has 15-second
connect and 60-second request/socket timeouts, and performs no automatic POST
retries. Closing the registry entry is an idempotent suspend operation so its
mutex acquisition and non-cancellable cleanup never block a Swift executor;
the underlying Ktor `close()` remains synchronous. The Swift actor marks its
native handle closed before awaiting cleanup so reentrancy cannot recreate it.
It never logs API keys, prompts, transcript text, response bodies, or raw
provider errors.

The Swift package graph is `WeeveKMPBridge -> WeeveShared binary + WeeveAI +
WeeveCore`; `CaptureFeature` and the app composition root depend on the bridge.
This lets the bridge's actor conform to the existing `Summarizer` protocol
without creating a WeeveAI dependency cycle.

## Stack

1. `codex/kmp-00-plan` — this plan and baseline verification.
2. `codex/kmp-01-interop-scaffold` — Gradle/KMP/SKIE, XCFramework assembly,
   local SwiftPM wrapper, and an end-to-end Swift 6 cancellation probe. This
   is the hard Xcode 26.6 compatibility gate.
3. `codex/kmp-02-business-core` — transcript assembler, clock, summary update
   rules, and Kotlin tests.
4. `codex/kmp-03-summary-network` — prompt generation, Ktor Anthropic client,
   response parsing, privacy-safe errors, and MockEngine tests.
5. `codex/kmp-04-swift-bridge` — production Swift value mappers, actor-owned
   facade access, main-actor assembler adapter, and strict-concurrency tests.
6. `codex/kmp-05-app-cutover` — wire both features and keep the Swift summary
   client behind `WEEVE_USE_LEGACY_SUMMARIZER=1` for rollback.
7. `codex/kmp-06-cleanup` — remove duplicate Swift implementations and the
   fallback, update documentation, run release verification, then delete this
   plan after the stack ships.

## Verification

- Diff 01 must prove the complete chain before business work begins: Android
  compile, all Apple slices, SKIE-generated native async/Flow APIs, local
  SwiftPM resolution, Swift 6 complete concurrency, and deterministic
  bidirectional cancellation.
- Kotlin tests cover partial/final transcription, dangling partials, timing,
  prompt substitution, request shape, parsing, HTTP/transport failures,
  cancellation, and exception normalization.
- Swift Testing covers DTO mapping, actor confinement, summary mutation
  timestamps, cancellation, and feature behavior. Tests use awaitable signals,
  never sleeps or polling.
- `Scripts/test-all.sh` assembles KMP before resolving dependent Swift
  packages. A package-specific wrapper provides the same bootstrap behavior.
- Final gates: all Kotlin and Swift tests, debug macOS build, debug iOS
  simulator build, release macOS build, release generic-iOS build/archive,
  generated-interface audit, and verification that the static framework is
  not embedded as a nested dynamic framework.

## Stop conditions

Kotlin 2.4 officially documents compatibility through Xcode 26.4 while this
machine has Xcode 26.6. If the interop scaffold cannot compile and link
without unsupported compiler workarounds, stop and revise the plan. Do not
silently replace SKIE with another bridge.

CloudKit, shared persistence, Android UI, cross-platform sync, a production
AI backend proxy, and Intel Mac support remain outside this stack.
