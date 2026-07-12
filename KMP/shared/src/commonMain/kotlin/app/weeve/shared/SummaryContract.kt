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
