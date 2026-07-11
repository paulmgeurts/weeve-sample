package app.weeve.shared

/** Secret-bearing configuration. Intentionally not a data class to avoid value dumps. */
public class SummaryConfigurationDTO(
    public val apiKey: String,
    public val model: String,
    public val endpoint: String,
    public val apiVersion: String = "2023-06-01",
    public val maxTokens: Int = 1_024,
)

/** Transcript input. Intentionally not a data class to avoid value dumps. */
public class SummaryRequestDTO(
    public val source: String,
    public val durationSeconds: Double,
    public val transcript: String,
    public val previousModifiedAtEpochMilliseconds: Long,
)

public class SharedErrorDTO(
    public val code: String,
    public val message: String,
    public val retryable: Boolean,
)

public class SummaryOutcomeDTO private constructor(
    public val mutation: SummaryMutationDTO?,
    public val error: SharedErrorDTO?,
) {
    internal companion object {
        fun success(mutation: SummaryMutationDTO): SummaryOutcomeDTO =
            SummaryOutcomeDTO(mutation = mutation, error = null)

        fun failure(error: SharedErrorDTO): SummaryOutcomeDTO =
            SummaryOutcomeDTO(mutation = null, error = error)
    }
}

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
