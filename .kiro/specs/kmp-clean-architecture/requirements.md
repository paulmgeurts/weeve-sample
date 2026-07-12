# Requirements Document

## Introduction

The KMP shared module (`KMP/shared`, package `app.weeve.shared`) currently contains all types for two distinct capabilities — transcript assembly and AI summarization — in a single flat package. This feature introduces explicit Clean Architecture layer boundaries (public API surface, domain, data) and capability sub-packages within the shared module.

The change is a pure reorganisation: every existing type, function, and test continues to exist; files move to sub-packages that declare their layer. The Swift bridge (`WeeveKMPBridge`) and the native Swift packages are unaffected.

---

## Glossary

- **SharedModule**: The KMP module at `KMP/shared` with root package `app.weeve.shared`
- **PublicAPISurface**: The root package (`app.weeve.shared`) — the only symbols visible from `WeeveShared.xcframework`
- **DomainLayer**: The sub-package `app.weeve.shared.domain` — pure Kotlin interfaces and value objects
- **DataLayer**: The sub-package `app.weeve.shared.data` — Ktor clients and serialization models
- **SummaryFacade**: The file `SummaryFacade.kt` at root containing `summarizeTranscript` and `closeSummaryClient`
- **SummaryClientRegistry**: The orchestrator in `domain.summary` that manages per-handle `SummaryClient` instances
- **SummaryClient**: The internal interface in `domain.summary` implemented by `AnthropicSummaryClient`
- **SummaryFailure**: The sealed class in `domain.summary` representing all domain error conditions
- **SummaryMutationPolicy**: The pure value factory in `domain.summary` that produces monotonic `modifiedAt` timestamps
- **MillisecondsClock**: The injectable clock abstraction in `domain.summary`
- **AnthropicSummaryClient**: The Ktor-based implementation of `SummaryClient` in `data.summary`
- **PromptTemplate**: The `{{key}}` string interpolation utility in `data.summary`
- **SharedTranscriptAssembler**: The public synchronous state machine at root that folds speech events into segments
- **Handle**: A caller-supplied `String` identifier that scopes a `SummaryClient` instance within the registry
- **DTO**: Data Transfer Object — a public class used to pass data across the Kotlin/Swift boundary
- **SKIE**: The Gradle plugin that wraps Kotlin suspend functions as Swift async/await

---

## Requirements

### Requirement 1: Module compiles and all existing tests pass after reorganisation

**User Story:** As a developer, I want the reorganised module to compile cleanly and pass all existing tests, so that the refactor introduces no regressions.

#### Acceptance Criteria

1. THE SharedModule SHALL compile without errors after all files are moved to their target sub-packages.
2. THE SharedModule SHALL pass all existing unit tests after the reorganisation without modification to test logic.
3. WHEN the `WeeveShared.xcframework` is rebuilt, THE PublicAPISurface SHALL expose the same public symbols as before the reorganisation.

---

### Requirement 2: Layer dependency rule is enforced

**User Story:** As a developer, I want the dependency direction to flow strictly from outer to inner layers, so that domain logic never depends on framework-specific code.

#### Acceptance Criteria

1. THE DomainLayer SHALL contain no import statements that reference `app.weeve.shared.data` or any package within it.
2. THE DomainLayer SHALL contain no import statements that reference `ktor`, `kotlinx.serialization`, or any other external framework library.
3. THE DataLayer SHALL import from `app.weeve.shared.domain` only; it SHALL NOT import from the root package except for public DTOs used as parameters or return types.
4. THE PublicAPISurface SHALL contain no import statements that reference `ktor` or `kotlinx.serialization` directly.

---

### Requirement 3: SummaryClientRegistry manages per-handle client lifecycle

**User Story:** As the summarization system, I want the registry to create, reuse, and release clients keyed by handle, so that each recording session has exactly one long-lived HTTP client.

#### Acceptance Criteria

1. WHEN `summarize` is called with a handle that has no existing client, THE SummaryClientRegistry SHALL create a new `SummaryClient` using the provided configuration.
2. WHEN `summarize` is called with a handle that already has a client registered under a different configuration, THE SummaryClientRegistry SHALL throw `SummaryFailure.ConfigurationConflict`.
3. WHEN `summarize` is called with a handle that already has a client registered under the same configuration, THE SummaryClientRegistry SHALL reuse the existing client without creating a new one.
4. WHILE the registry is processing concurrent `summarize` calls for the same handle, THE SummaryClientRegistry SHALL serialise access to shared state using a `Mutex`.

---

### Requirement 4: SummaryClientRegistry closes clients safely

**User Story:** As the summarization system, I want client close to be reliable even under cancellation, so that HTTP connections are never leaked.

#### Acceptance Criteria

1. WHEN `close(handle)` is called, THE SummaryClientRegistry SHALL call `SummaryClient.close()` under `NonCancellable` and remove the entry from its internal map.
2. WHEN `close(handle)` is called for a handle that has no registered client, THE SummaryClientRegistry SHALL complete without error.

---

### Requirement 5: PromptTemplate renders and validates placeholders

**User Story:** As the data layer, I want a safe string interpolation utility, so that malformed prompts are detected before an HTTP request is made.

#### Acceptance Criteria

1. WHEN `PromptTemplate.render` is called with a template string and a values map that contains every `{{key}}` placeholder present in the template, THE PromptTemplate SHALL return a string with all placeholders replaced by their corresponding values.
2. WHEN `PromptTemplate.render` is called with a template string containing a `{{key}}` placeholder that has no corresponding entry in the values map, THE PromptTemplate SHALL throw `SummaryFailure.InvalidRequest`.

---

### Requirement 6: SummaryMutationPolicy produces monotonically advancing timestamps

**User Story:** As the summarization system, I want each mutation to have a unique, ever-increasing `modifiedAt` value, so that downstream consumers can detect stale updates.

#### Acceptance Criteria

1. WHEN `SummaryMutationPolicy.create` is called, THE SummaryMutationPolicy SHALL set `modifiedAt` to `max(clock.nowEpochMilliseconds(), previousModifiedAt + 1)`.
2. FOR ALL successive calls to `SummaryMutationPolicy.create`, the resulting `modifiedAt` value SHALL be strictly greater than the previous call's `modifiedAt` value.

---

### Requirement 7: SummaryFacade maps all domain failures to DTOs before the Swift boundary

**User Story:** As the Swift caller, I want all Kotlin exceptions to be caught and converted to typed error DTOs, so that no raw Kotlin exception ever propagates across the Objective-C boundary.

#### Acceptance Criteria

1. WHEN `summarizeTranscript` receives `SummaryFailure.InvalidRequest` from the domain layer, THE SummaryFacade SHALL return `SummaryOutcomeDTO` with `error.code = "invalid_request"` and `error.retryable = false`.
2. WHEN `summarizeTranscript` receives `SummaryFailure.ConfigurationConflict` from the domain layer, THE SummaryFacade SHALL return `SummaryOutcomeDTO` with `error.code = "configuration_conflict"` and `error.retryable = false`.
3. WHEN `summarizeTranscript` receives `SummaryFailure.Http` from the domain layer, THE SummaryFacade SHALL return `SummaryOutcomeDTO` with `error.code = "http_error"` and `error.retryable = true` if and only if the status code is 408, 429, or ≥ 500.
4. WHEN `summarizeTranscript` receives `SummaryFailure.MalformedResponse` from the domain layer, THE SummaryFacade SHALL return `SummaryOutcomeDTO` with `error.code = "malformed_response"` and `error.retryable = false`.
5. WHEN `summarizeTranscript` receives `SummaryFailure.Transport` from the domain layer, THE SummaryFacade SHALL return `SummaryOutcomeDTO` with `error.code = "transport_error"` and `error.retryable = true`.
6. WHEN `summarizeTranscript` receives `CancellationException`, THE SummaryFacade SHALL rethrow it without converting it to a DTO.
7. WHEN `summarizeTranscript` completes successfully, THE SummaryFacade SHALL return `SummaryOutcomeDTO` with a non-null `mutation` field and a null `error` field.

---

### Requirement 8: SharedTranscriptAssembler folds speech events into segments

**User Story:** As the Swift layer, I want a synchronous state machine that assembles partial speech recognition results into stable transcript segments, so that the UI can display a running transcript without managing assembly logic natively.

#### Acceptance Criteria

1. WHEN `SharedTranscriptAssembler.update` is called with a `TranscriptionUpdateDTO`, THE SharedTranscriptAssembler SHALL fold the update into its internal segment map and return an updated list of `TranscriptSegmentDraftDTO` values.
2. WHEN `SharedTranscriptAssembler.finalizeCapture` is called, THE SharedTranscriptAssembler SHALL promote all pending draft segments to finalised state and return them.
3. THE SharedTranscriptAssembler SHALL remain at the root package with `public` visibility so that SKIE can expose it to Swift without modification.

---

### Requirement 9: AnthropicSummaryClient validates before making HTTP requests

**User Story:** As the data layer, I want all configuration and request validation to happen before an HTTP call is made, so that invalid inputs are rejected cheaply and with clear error messages.

#### Acceptance Criteria

1. WHEN `AnthropicSummaryClient` is called with a `SummaryConfigurationDTO` whose `apiKey` is blank, THE AnthropicSummaryClient SHALL throw `SummaryFailure.InvalidRequest` before making any HTTP request.
2. WHEN `AnthropicSummaryClient` is called with a `SummaryConfigurationDTO` whose endpoint does not begin with `https://`, THE AnthropicSummaryClient SHALL throw `SummaryFailure.InvalidRequest` before making any HTTP request.
3. WHEN `AnthropicSummaryClient` is called with a `SummaryRequestDTO` whose transcript is empty, THE AnthropicSummaryClient SHALL throw `SummaryFailure.InvalidRequest` before making any HTTP request.

---

### Requirement 10: AnthropicSummaryClient maps HTTP and transport errors to SummaryFailure

**User Story:** As the domain layer, I want all Ktor errors to be translated into typed `SummaryFailure` subtypes, so that the facade can produce precise error DTOs without knowing about Ktor.

#### Acceptance Criteria

1. WHEN the Anthropic API returns a non-2xx HTTP status, THE AnthropicSummaryClient SHALL throw `SummaryFailure.Http` with the response status code.
2. WHEN the Ktor client throws a non-cancellation exception during the HTTP call, THE AnthropicSummaryClient SHALL throw `SummaryFailure.Transport`.
3. WHEN the Anthropic API returns a 2xx response with a body that cannot be parsed as a valid `MessagesResponse`, THE AnthropicSummaryClient SHALL throw `SummaryFailure.MalformedResponse`.

---

### Requirement 11: Public DTOs do not expose sensitive data via toString

**User Story:** As a security-conscious engineer, I want API keys and transcript content to be invisible in logs and debug output, so that sensitive data is never accidentally leaked.

#### Acceptance Criteria

1. THE `SummaryConfigurationDTO` SHALL NOT be a `data class`, so that its default `toString()` does not include the `apiKey` value.
2. THE `SummaryRequestDTO` SHALL NOT be a `data class`, so that its default `toString()` does not include transcript content.
3. THE `SummaryMutationDTO` and `SummaryDTO` SHALL have `internal` constructors so that only the module can construct them.
4. THE `SummaryOutcomeDTO` SHALL have a private constructor so that only factory methods within the class can produce instances.

---

### Requirement 12: Sub-package structure matches the target layout

**User Story:** As a developer, I want every file to live in the package that matches its architectural role, so that the module's structure is self-documenting.

#### Acceptance Criteria

1. THE `SummaryClient`, `SummaryClientFactory`, `SummaryClientRegistry`, `SummaryFailure`, `SummaryMutationPolicy`, and `MillisecondsClock` types SHALL have package declaration `app.weeve.shared.domain.summary`.
2. THE `AnthropicSummaryClient`, `PromptTemplate`, and all wire model types (`Message`, `MessagesRequest`, `ContentBlock`, `MessagesResponse`, `SummaryPayload`) SHALL have package declaration `app.weeve.shared.data.summary`.
3. THE `SummaryFacade`, all public DTOs, and `SharedTranscriptAssembler` SHALL have package declaration `app.weeve.shared`.
4. WHEN a new capability is added to the SharedModule, THE new capability's domain types SHALL be placed under `app.weeve.shared.domain.<capability>` and its data types under `app.weeve.shared.data.<capability>`.

---

### Requirement 13: Test files mirror the production package structure

**User Story:** As a developer, I want test files to be organised by the layer and capability they test, so that finding the test for a given class is predictable.

#### Acceptance Criteria

1. THE test file for `SummaryMutationPolicy` SHALL have package declaration `app.weeve.shared.domain.summary`.
2. THE test file for `SummaryClientRegistry` SHALL have package declaration `app.weeve.shared.domain.summary`.
3. THE test file for `AnthropicSummaryClient` SHALL have package declaration `app.weeve.shared.data.summary`.
4. THE test file for `PromptTemplate` SHALL have package declaration `app.weeve.shared.data.summary`.
5. THE test file for `SharedTranscriptAssembler` SHALL have package declaration `app.weeve.shared`.
