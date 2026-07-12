# Implementation Plan: KMP Shared Layer — Clean Architecture

## Overview

Reorganise the `KMP/shared` module by moving existing files into `domain.summary` and `data.summary` sub-packages, correcting dependency direction violations, and verifying that all existing tests pass without modification to test logic. No new behaviour is introduced; every task is a file move, package declaration update, or import correction.

---

## Tasks

- [-] 1. Create sub-package directory structure and move domain files
  - Create `Sources/shared/domain/summary/` directory tree
  - Move `SummaryClient.kt`, `SummaryClientFactory.kt`, `SummaryClientRegistry.kt`, `SummaryFailure.kt`, `SummaryMutationPolicy.kt`, and `MillisecondsClock.kt` (and `SystemMillisecondsClock`) to the new directory
  - Update the `package` declaration in each moved file to `app.weeve.shared.domain.summary`
  - _Requirements: 12.1_

- [~] 2. Move data files and update package declarations
  - Create `Sources/shared/data/summary/` directory tree
  - Move `AnthropicSummaryClient.kt`, `PromptTemplate.kt`, and all wire model files (`Message.kt`, `MessagesRequest.kt`, `ContentBlock.kt`, `MessagesResponse.kt`, `SummaryPayload.kt`) to the new directory
  - Update the `package` declaration in each moved file to `app.weeve.shared.data.summary`
  - _Requirements: 12.2_

- [~] 3. Update imports across the module after the moves
  - In `SummaryFacade.kt` (root), add import `app.weeve.shared.domain.summary.*`
  - In `AnthropicSummaryClient.kt`, add import `app.weeve.shared.domain.summary.*` and remove any stale root-package imports of domain types
  - Verify that no file in `domain.summary` imports anything from `data.summary` or the root package beyond public DTOs
  - _Requirements: 2.1, 2.2, 2.3, 2.4_

- [~] 4. Confirm `SummaryFacade` and public DTOs stay at root
  - Verify `SummaryFacade.kt`, all DTO files, and `SharedTranscriptAssembler.kt` retain `package app.weeve.shared`
  - Verify `SummaryFacade.kt` has no direct `ktor` or `kotlinx.serialization` imports
  - _Requirements: 12.3, 2.4_

- [~] 5. Update test file package declarations to mirror production layout
  - Update `SummaryMutationPolicyTest.kt` package to `app.weeve.shared.domain.summary`
  - Update `SummaryClientRegistryTest.kt` package to `app.weeve.shared.domain.summary`
  - Update `AnthropicSummaryClientTest.kt` package to `app.weeve.shared.data.summary`
  - Update `PromptTemplateTest.kt` package to `app.weeve.shared.data.summary`
  - Update `SharedTranscriptAssemblerTest.kt` package to `app.weeve.shared`
  - _Requirements: 13.1, 13.2, 13.3, 13.4, 13.5_

- [~] 6. Verify module compilation
  - Run `./gradlew :shared:compileKotlinIosArm64 :shared:compileKotlinAndroid` (or equivalent) and confirm zero errors
  - Fix any remaining unresolved reference errors caused by missing imports
  - _Requirements: 1.1_

- [ ] 7. Verify all existing tests pass
  - [~] 7.1 Run `SummaryMutationPolicyTest` and confirm all test cases pass without modification
    - _Requirements: 1.2, 6.1, 6.2_
  - [ ]* 7.2 Write property test for monotonic timestamp advancement
    - **Property 1: Monotonic timestamp advancement**
    - **Validates: Requirements 6.1, 6.2**
    - Use a deterministic `MillisecondsClock` stub; generate arbitrary `previousModifiedAt` values and verify each successive result is strictly greater
  - [~] 7.3 Run `SummaryClientRegistryTest` and confirm all test cases pass without modification
    - _Requirements: 1.2, 3.1, 3.2, 3.3, 3.4, 4.1, 4.2_
  - [ ]* 7.4 Write property test for configuration conflict detection
    - **Property 2: Configuration conflict detection**
    - **Validates: Requirements 3.2**
    - Generate arbitrary handle strings and two distinct configurations; verify the second `summarize` call always throws `ConfigurationConflict`
  - [ ]* 7.5 Write property test for idempotent client close
    - **Property 3: Idempotent client close**
    - **Validates: Requirements 4.1, 4.2**
    - Generate arbitrary handle strings; call `close` one to three times; verify registry state is consistent and no exception is thrown
  - [~] 7.6 Run `AnthropicSummaryClientTest` and confirm all test cases pass without modification
    - _Requirements: 1.2, 9.1, 9.2, 9.3, 10.1, 10.2, 10.3_
  - [~] 7.7 Run `PromptTemplateTest` and confirm all test cases pass without modification
    - _Requirements: 1.2, 5.1, 5.2_
  - [ ]* 7.8 Write property test for PromptTemplate placeholder validation
    - **Property 5: Prompt template round-trip** and **Property 6: PromptTemplate rejects unresolved placeholders**
    - **Validates: Requirements 5.1, 5.2**
    - Generate arbitrary key/value maps; verify fully-resolved templates contain no `{{` substrings; verify templates with missing keys throw `InvalidRequest`
  - [~] 7.9 Run `SharedTranscriptAssemblerTest` and confirm all test cases pass without modification
    - _Requirements: 1.2, 8.1, 8.2, 8.3_
  - [ ]* 7.10 Write property test for SharedTranscriptAssembler segment invariant
    - **Property 7: SharedTranscriptAssembler segment invariant**
    - **Validates: Requirements 8.1, 8.2**
    - Generate arbitrary sequences of `TranscriptionUpdateDTO`; verify output segment count ≤ distinct `segmentId` count in input

- [~] 8. Checkpoint — all tests green, no compilation errors
  - Ensure all tests pass and the module compiles for all targets. Ask the user if any questions arise.

- [ ] 9. Verify error mapping completeness in SummaryFacade
  - [~] 9.1 Add or update unit tests covering each `SummaryFailure` subtype mapping in `SummaryFacade`
    - Verify `InvalidRequest` → `error.code = "invalid_request"`, `retryable = false`
    - Verify `ConfigurationConflict` → `error.code = "configuration_conflict"`, `retryable = false`
    - Verify `Http(429)` → `error.code = "http_error"`, `retryable = true`
    - Verify `Http(200)` treated as success, not an error
    - Verify `MalformedResponse` → `error.code = "malformed_response"`, `retryable = false`
    - Verify `Transport` → `error.code = "transport_error"`, `retryable = true`
    - Verify `CancellationException` is rethrown, not mapped
    - _Requirements: 7.1, 7.2, 7.3, 7.4, 7.5, 7.6, 7.7_
  - [ ]* 9.2 Write property test for error mapping completeness
    - **Property 4: Error mapping completeness**
    - **Validates: Requirements 7.1, 7.2, 7.3, 7.4, 7.5**
    - For each `SummaryFailure` subtype, verify `SummaryOutcomeDTO.error` is non-null and `SummaryOutcomeDTO.mutation` is null
    - _Requirements: 7.1–7.5_

- [~] 10. Verify DTO safety constraints
  - Confirm `SummaryConfigurationDTO` is not a `data class`
  - Confirm `SummaryRequestDTO` is not a `data class`
  - Confirm `SummaryMutationDTO` and `SummaryDTO` have `internal` constructors
  - Confirm `SummaryOutcomeDTO` has a private constructor and only factory methods construct it
  - _Requirements: 11.1, 11.2, 11.3, 11.4_

- [~] 11. Rebuild xcframework and verify Swift interop is unchanged
  - Run the xcframework build task (e.g., `./gradlew assembleWeeveSharedXCFramework` or equivalent)
  - Confirm the build succeeds with zero errors or warnings related to missing symbols
  - Confirm `summarizeTranscript`, `closeSummaryClient`, and `SharedTranscriptAssembler` are still present in the generated header
  - _Requirements: 1.3, 8.3_

- [~] 12. Final checkpoint — module, tests, and xcframework all pass
  - Ensure the full test suite passes, the module compiles for all targets, and the xcframework builds successfully. Ask the user if any questions arise.

---

## Notes

- Tasks marked with `*` are optional and can be skipped for a faster pass through the reorganisation
- All tasks involve moving or updating existing code — no new behaviour is introduced
- Checkpoints (tasks 8 and 12) validate the cumulative state of the reorganisation
- Property tests use the KMP multiplatform test framework (`kotlin.test`) with a custom generator or `kotest-property` if already on the classpath
- Each property test references its corresponding design document property number for traceability
