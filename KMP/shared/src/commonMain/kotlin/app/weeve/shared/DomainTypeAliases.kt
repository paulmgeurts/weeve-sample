package app.weeve.shared

import app.weeve.shared.domain.summary.toDTO as domainToDTO

// Temporary typealiases to keep the root package compilable while test files still reference
// these names before their package declarations are updated in Task 5.
// These will be removed once all test files have been updated to import from domain.summary directly.

internal typealias SummaryFailure = app.weeve.shared.domain.summary.SummaryFailure
internal typealias SummaryClient = app.weeve.shared.domain.summary.SummaryClient
internal typealias SummaryClientFactory = app.weeve.shared.domain.summary.SummaryClientFactory
internal typealias SummaryClientRegistry = app.weeve.shared.domain.summary.SummaryClientRegistry
internal typealias MillisecondsClock = app.weeve.shared.domain.summary.MillisecondsClock
internal typealias SystemMillisecondsClock = app.weeve.shared.domain.summary.SystemMillisecondsClock
internal typealias SummaryMutationPolicy = app.weeve.shared.domain.summary.SummaryMutationPolicy

// Re-export the toDTO extension so tests in app.weeve.shared can still call failure.toDTO()
internal fun SummaryFailure.toDTO(): SharedErrorDTO = domainToDTO()
