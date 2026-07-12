package app.weeve.shared

/** Portable summary value returned to native platform code. */
public class SummaryDTO internal constructor(
    public val overview: String,
    public val actionItems: List<String>,
    public val generatedAtEpochMilliseconds: Long,
)

/** Summary plus the timestamp required for last-writer-wins persistence. */
public class SummaryMutationDTO internal constructor(
    public val summary: SummaryDTO,
    public val modifiedAtEpochMilliseconds: Long,
)
