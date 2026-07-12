# Design Document: KMP Shared Layer — Clean Architecture

## Overview

The KMP shared module (`KMP/shared`, package `app.weeve.shared`) currently groups all types for two distinct capabilities — transcript assembly and AI summarization — in a single flat package. This design introduces explicit layer boundaries within that package without changing the public API surface or breaking existing Swift interop patterns.

The goals are to make each file's architectural role immediately legible from its location and name, to enforce the existing `internal`/`public` visibility discipline through package structure, and to give future capabilities a clear template to follow. The Swift bridge (`WeeveKMPBridge`) and the native Swift packages are unaffected by this change.

The change is a pure reorganisation: every existing type, function, and test continues to exist, but files move to sub-packages that declare their layer, and a small number of dependency-direction violations are corrected.

---

## Architecture

### Layer Model

Clean Architecture maps onto this KMP module as three concentric layers:

```
┌─────────────────────────────────────────────┐
│              PUBLIC API SURFACE             │  app.weeve.shared
│  Top-level suspend funs, public DTOs        │  (package root)
├─────────────────────────────────────────────┤
│              DOMAIN LAYER                   │  app.weeve.shared.domain
│  Interfaces, value objects, state machines  │
│  Pure Kotlin, no framework imports          │
├─────────────────────────────────────────────┤
│               DATA LAYER                    │  app.weeve.shared.data
│  Ktor clients, serialization models         │
│  Implements domain interfaces               │
└─────────────────────────────────────────────┘
```

Dependency rule: outer layers may depend on inner layers. Inner layers must not import from outer layers. The public API surface imports from domain and data; domain imports nothing from this module; data imports from domain only.

### Capability Grouping Inside Each Layer

Within data and domain, files are further grouped by capability using sub-packages:

```
app.weeve.shared
├── (root)                          ← public API surface
│   ├── summarizeTranscript(...)    ← top-level suspend fun
│   ├── closeSummaryClient(...)     ← top-level suspend fun
│   ├── SummaryConfigurationDTO
│   ├── SummaryRequestDTO
│   ├── SummaryOutcomeDTO
│   ├── SummaryMutationDTO
│   ├── SummaryDTO
│   ├── TranscriptionUpdateDTO
│   ├── TranscriptSegmentDraftDTO
│   └── SharedTranscriptAssembler  ← public state machine
│
├── domain
│   ├── summary
│   │   ├── SummaryClient           ← internal interface
│   │   ├── SummaryClientFactory    ← internal fun interface
│   │   ├── SummaryClientRegistry   ← internal orchestrator
│   │   ├── SummaryFailure          ← internal sealed class
│   │   ├── SummaryMutationPolicy   ← internal value object
│   │   └── MillisecondsClock       ← internal fun interface + impls
│   └── (future capabilities here)
│
└── data
    ├── summary
    │   ├── AnthropicSummaryClient  ← internal Ktor implementation
    │   ├── PromptTemplate          ← internal utility
    │   └── (wire models: Message, MessagesRequest, etc.)
    └── (future capabilities here)
```

### What Stays in the Root Package

The root package (`app.weeve.shared`) is the Swift-visible API surface. Anything here has `public` visibility and is part of the framework's binary interface. Rules:

- Top-level `suspend fun` entry points that SKIE wraps for Swift async/await
- Input/output DTOs used in those entry points
- `SharedTranscriptAssembler` (public state machine, used synchronously by Swift)
- `InteropProbe` functions (test/diagnostic, kept at root for the same SKIE reasons)

Everything else is `internal` and lives in `domain` or `data`.

---

## Components and Interfaces

### Public API Surface

**Purpose**: The only symbols visible from the generated `WeeveShared.xcframework`. Acts as an anti-corruption layer that translates between Kotlin-idiomatic internals and the DTO vocabulary Swift can safely import.

**Entry points**:
```kotlin
// SummaryFacade.kt (stays at root)
public suspend fun summarizeTranscript(
    handle: String,
    configuration: SummaryConfigurationDTO,
    request: SummaryRequestDTO,
): SummaryOutcomeDTO

public suspend fun closeSummaryClient(handle: String)
```

**Responsibilities**:
- Catch all exceptions except `CancellationException` before they cross the Objective-C boundary
- Map `SummaryFailure` → `SharedErrorDTO` → `SummaryOutcomeDTO`
- Delegate to `SummaryClientRegistry` in the domain layer

**Rules**:
- No framework imports (`ktor`, `kotlinx`) at this layer
- DTOs are intentionally not `data class` (no accidental secret dumps)
- `SharedTranscriptAssembler` has no async entry points; it stays public at root and is called synchronously on the main actor in Swift

---

### Domain Layer — `app.weeve.shared.domain`

**Purpose**: Defines what the module does, expressed as interfaces and value objects. No HTTP, no serialisation, no platform specifics.

#### `SummaryClient` (interface)

```kotlin
internal interface SummaryClient {
    suspend fun summarize(request: SummaryRequestDTO): SummaryMutationDTO
    suspend fun close()
}
```

#### `SummaryClientFactory` (fun interface)

```kotlin
internal fun interface SummaryClientFactory {
    fun create(configuration: SummaryConfigurationDTO): SummaryClient
}
```

#### `SummaryClientRegistry`

```kotlin
internal class SummaryClientRegistry(factory: SummaryClientFactory) {
    suspend fun summarize(
        handle: String,
        configuration: SummaryConfigurationDTO,
        request: SummaryRequestDTO,
    ): SummaryMutationDTO

    suspend fun close(handle: String)
}
```

**Responsibilities**:
- Creates a `SummaryClient` on first use for a given `handle`
- Rejects `handle` reuse with a different configuration (`ConfigurationConflict`)
- Closes and removes the client on `close(handle)` using `NonCancellable`
- Guards shared state with a `Mutex`

#### `SummaryFailure` (sealed class)

```kotlin
internal sealed class SummaryFailure : Exception() {
    class InvalidRequest : SummaryFailure()
    class ConfigurationConflict : SummaryFailure()
    class Http(val statusCode: Int) : SummaryFailure()
    class MalformedResponse : SummaryFailure()
    class Transport : SummaryFailure()
}
```

#### `SummaryMutationPolicy`

Pure value computation — creates a `SummaryMutationDTO` with a monotonically-advancing `modifiedAt` timestamp. Enforces `max(now, previousModifiedAt + 1)`. Depends on `MillisecondsClock`.

#### `MillisecondsClock` (fun interface)

```kotlin
internal fun interface MillisecondsClock {
    fun nowEpochMilliseconds(): Long
}
```

---

### Data Layer — `app.weeve.shared.data`

**Purpose**: Implements domain interfaces using external libraries (Ktor, kotlinx.serialization). Nothing in this package is visible outside the module.

#### `AnthropicSummaryClient`

```kotlin
internal class AnthropicSummaryClient(
    configuration: SummaryConfigurationDTO,
    engine: HttpClientEngine? = null,
    clock: MillisecondsClock = SystemMillisecondsClock,
    promptTemplate: String = GENERATED_SUMMARY_PROMPT,
) : SummaryClient
```

**Responsibilities**: validates config/request, constructs and sends Ktor HTTP request, parses `MessagesResponse`, delegates timestamp to `SummaryMutationPolicy`, translates errors into `SummaryFailure` subtypes, manages `HttpClient` lifecycle.

**Wire models** (all `internal`): `Message`, `MessagesRequest`, `ContentBlock`, `MessagesResponse`, `SummaryPayload`

#### `PromptTemplate`

Lightweight `{{key}}` string interpolation. Throws `SummaryFailure.InvalidRequest` if any placeholder remains unresolved after rendering.

---

## Data Models

### Public DTOs (root package)

| Type | Direction | Notes |
|---|---|---|
| `SummaryConfigurationDTO` | Swift → KMP | Holds `apiKey`; not a `data class` |
| `SummaryRequestDTO` | Swift → KMP | Transcript payload; not a `data class` |
| `SummaryOutcomeDTO` | KMP → Swift | Union: `mutation` xor `error`; private constructor |
| `SummaryMutationDTO` | KMP → Swift | `SummaryDTO` + `modifiedAt`; `internal` constructor |
| `SummaryDTO` | KMP → Swift | Nested in `SummaryMutationDTO`; `internal` constructor |
| `SharedErrorDTO` | KMP → Swift | Code + message + retryable flag |
| `TranscriptionUpdateDTO` | Swift → KMP | Platform speech event |
| `TranscriptSegmentDraftDTO` | KMP → Swift | Assembled segment |

### Internal Types

| Type | Package | Notes |
|---|---|---|
| `SummaryFailure` | `domain.summary` | Sealed, never crosses boundary |
| `SummaryMutationPolicy` | `domain.summary` | Pure factory |
| `MillisecondsClock` | `domain.summary` | Testable clock |
| `MessagesRequest` | `data.summary` | Ktor serializable |
| `MessagesResponse` | `data.summary` | Ktor serializable |
| `SummaryPayload` | `data.summary` | Parsed from LLM text response |

---

## Sequence Diagrams

### Summarization — Happy Path

```mermaid
sequenceDiagram
    participant Swift as Swift (KMPAnthropicSummarizer)
    participant Root as Root (summarizeTranscript)
    participant Registry as SummaryClientRegistry
    participant Client as AnthropicSummaryClient
    participant Policy as SummaryMutationPolicy
    participant Ktor as Anthropic API

    Swift->>Root: summarizeTranscript(handle, config, request)
    Root->>Registry: summarize(handle, config, request)
    Registry->>Registry: mutex.withLock — getOrCreate(handle)
    Registry->>Client: summarize(request)
    Client->>Client: validateRequest(request)
    Client->>Client: PromptTemplate.render(values)
    Client->>Ktor: POST /v1/messages
    Ktor-->>Client: MessagesResponse (200)
    Client->>Client: parseSummaryPayload(text)
    Client->>Policy: create(overview, actionItems, previousModifiedAt)
    Policy-->>Client: SummaryMutationDTO
    Client-->>Registry: SummaryMutationDTO
    Registry-->>Root: SummaryMutationDTO
    Root-->>Swift: SummaryOutcomeDTO(mutation=...)
```

### Summarization — Failure Path

```mermaid
sequenceDiagram
    participant Swift as Swift (KMPAnthropicSummarizer)
    participant Root as Root (summarizeTranscript)
    participant Client as AnthropicSummaryClient
    participant Ktor as Anthropic API

    Swift->>Root: summarizeTranscript(handle, config, request)
    Root->>Client: summarize(request)
    Client->>Ktor: POST /v1/messages
    Ktor-->>Client: HTTP 429
    Client-->>Root: throw SummaryFailure.Http(429)
    Root->>Root: SummaryFailure.toDTO()
    Root-->>Swift: SummaryOutcomeDTO(error=SharedErrorDTO(retryable=true))
```

---

## Error Handling

| Scenario | Condition | Response | Retryable |
|---|---|---|---|
| Request/config validation | Blank apiKey, empty transcript, non-HTTPS endpoint, etc. | `invalid_request` | false |
| Configuration conflict | Handle reused with different config | `configuration_conflict` | false |
| HTTP error | Non-2xx from Anthropic | `http_error` | true if 408, 429, or ≥500 |
| Malformed response | Body not valid JSON or wrong shape | `malformed_response` | false |
| Transport failure | Non-cancellation Ktor exception | `transport_error` | true |
| Cancellation | Swift Task cancelled | `CancellationException` rethrown | n/a |

---

## Deferred Extension Points

### Use Case Layer

Clean Architecture canonically includes a use case (interactor) layer between the public API surface and the domain layer. This layer was deliberately omitted from the current design because the module has exactly two operations (`summarizeTranscript`, `closeSummaryClient`) and one capability (AI summarization), making the added indirection pure overhead with no payoff at this scope.

**What a use case layer would look like:**

```
Root (public API)  →  Use Cases  →  Domain (interfaces, value objects)
                                         ↑ implemented by
                                    Data (Ktor client, wire models)
```

Concretely, this would introduce:
- `SummarizeTranscriptUseCase` — orchestrates registry lookup and summarization call
- `CloseSessionUseCase` — orchestrates client lifecycle close

The `SummaryFacade` would become a pure boundary translator (exception mapping + DTO construction only), delegating all orchestration to a use case.

**When to introduce this:**
- A second entry point (e.g., background sync) needs to trigger the same summarization logic
- Business rules grow complex enough to need their own unit separate from the registry
- A second capability is added and cross-capability orchestration is needed

**How to introduce it (non-breaking):**
1. Create `domain.summary.SummarizeTranscriptUseCase` and extract the registry delegation from `SummaryFacade` into it
2. Update `SummaryFacade` to instantiate and call the use case
3. No changes to DTOs, the Swift bridge, or the data layer

The current `SummaryFacade` already acts as an implicit use case layer — the extraction is a one-step refactor, not a redesign.

---

## Testing Strategy

- `SummaryMutationPolicy`: monotonic timestamp with deterministic clock stubs
- `SummaryClientRegistry`: configuration-conflict detection, idempotent close, concurrent access
- `AnthropicSummaryClient`: validation edge cases, HTTP error mapping, response parsing via `MockEngine`
- `PromptTemplate`: successful render, unresolved placeholder detection
- `SharedTranscriptAssembler`: segment folding, `finalizeCapture` promotion, malformed timing values

---

## Performance Considerations

- `SummaryClientRegistry` holds one live `HttpClient` per handle. Clients are long-lived for the duration of a recording session. The `Mutex` guard adds negligible overhead.
- `SharedTranscriptAssembler` performs only list appends and string comparisons synchronously on the main actor.
- The Ktor `HttpClient` is configured with `connectTimeoutMillis = 15s` and `requestTimeoutMillis = 60s`.

---

## Security Considerations

- `SummaryConfigurationDTO` is not a `data class` to prevent `toString()` dumps of the API key.
- `SummaryClientRegistry.Entry` stores configuration fields individually so key material is never in a `data class`.
- All HTTP calls use `https://` (enforced by `validateConfiguration`).
- `SummaryRequestDTO` is not a `data class` to prevent transcript content appearing in logs.

---

## Dependencies

| Dependency | Layer | Purpose |
|---|---|---|
| `kotlinx-coroutines-core` | Root, Domain | `Mutex`, `NonCancellable`, `CancellationException` |
| `kotlinx-serialization-json` | Data | Wire model serialization |
| `ktor-client-core` | Data | `HttpClient`, request DSL |
| `ktor-client-content-negotiation` | Data | JSON plugin |
| `ktor-serialization-json` | Data | Ktor ↔ kotlinx.serialization bridge |
| `ktor-client-darwin` | Data (appleMain) | Darwin engine |
| `ktor-client-okhttp` | Data (androidMain) | OkHttp engine |
| `ktor-client-mock` | Data (commonTest) | `MockEngine` for tests |
| `kotlinx-coroutines-test` | Test | `runTest` |
| SKIE | Build | Kotlin ↔ Swift async/await |

---

## Correctness Properties

*A property is a characteristic or behavior that should hold true across all valid executions of a system — essentially, a formal statement about what the system should do. Properties serve as the bridge between human-readable specifications and machine-verifiable correctness guarantees.*

### Property 1: Monotonic timestamp advancement

For any two successive calls to `SummaryMutationPolicy.create` with a deterministic clock, the resulting `modifiedAt` value must be strictly greater than the previous `modifiedAt`.

**Validates: Requirements 6.1, 6.2**

### Property 2: Configuration conflict detection

For any handle that has been used with a given configuration, providing a different configuration for the same handle must always produce `SummaryFailure.ConfigurationConflict`.

**Validates: Requirements 3.2**

### Property 3: Idempotent client close

For any handle, calling `close(handle)` one or more times after a successful `summarize` must leave the registry in a consistent state with no live client for that handle.

**Validates: Requirements 4.1, 4.2**

### Property 4: Error mapping completeness

For any `SummaryFailure` subtype thrown by the domain or data layer, the root facade must produce a `SummaryOutcomeDTO` with a non-null `error` field and a null `mutation` field — never propagating a raw exception to Swift.

**Validates: Requirements 7.1, 7.2, 7.3, 7.4, 7.5**

### Property 5: Prompt template round-trip

For any template string with `{{key}}` placeholders and a values map that contains every key, rendering the template and then checking that no `{{` substrings remain must always hold.

**Validates: Requirements 5.1**

### Property 6: PromptTemplate rejects unresolved placeholders

For any template string with at least one `{{key}}` placeholder where the values map does not contain that key, `PromptTemplate.render` must throw `SummaryFailure.InvalidRequest`.

**Validates: Requirements 5.2**

### Property 7: SharedTranscriptAssembler segment invariant

For any sequence of `TranscriptionUpdateDTO` values fed into `SharedTranscriptAssembler`, the number of segments in the output is always ≤ the number of distinct `segmentId` values in the input.

**Validates: Requirements 8.1, 8.2**

### Property 8: Dependency direction

For any file in `domain.*`, its import set must contain no references to `data.*` or to the root package. This is a structural invariant enforced at build time via package declarations.

**Validates: Requirements 2.1, 2.2**
