package app.weeve.shared.domain.summary

import app.weeve.shared.SharedErrorDTO

internal sealed class SummaryFailure : Exception() {
    class InvalidRequest : SummaryFailure()
    class ConfigurationConflict : SummaryFailure()
    class Http(val statusCode: Int) : SummaryFailure()
    class MalformedResponse : SummaryFailure()
    class Transport : SummaryFailure()
}

internal fun SummaryFailure.toDTO(): SharedErrorDTO = when (this) {
    is SummaryFailure.InvalidRequest -> SharedErrorDTO(
        code = "invalid_request",
        message = "The summary request is invalid.",
        retryable = false,
    )
    is SummaryFailure.ConfigurationConflict -> SharedErrorDTO(
        code = "configuration_conflict",
        message = "This summary client is already configured differently.",
        retryable = false,
    )
    is SummaryFailure.Http -> SharedErrorDTO(
        code = "http_error",
        message = "The summary service returned HTTP $statusCode.",
        retryable = statusCode == 408 || statusCode == 429 || statusCode >= 500,
    )
    is SummaryFailure.MalformedResponse -> SharedErrorDTO(
        code = "malformed_response",
        message = "The summary service returned an unreadable response.",
        retryable = false,
    )
    is SummaryFailure.Transport -> SharedErrorDTO(
        code = "transport_error",
        message = "The summary service could not be reached.",
        retryable = true,
    )
}

internal fun unexpectedErrorDTO(): SharedErrorDTO = SharedErrorDTO(
    code = "internal_error",
    message = "The summary could not be generated.",
    retryable = false,
)
