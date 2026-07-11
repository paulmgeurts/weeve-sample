package app.weeve.shared

import kotlin.time.Clock
import kotlin.time.ExperimentalTime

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

internal fun interface MillisecondsClock {
    fun nowEpochMilliseconds(): Long
}

@OptIn(ExperimentalTime::class)
internal object SystemMillisecondsClock : MillisecondsClock {
    override fun nowEpochMilliseconds(): Long = Clock.System.now().toEpochMilliseconds()
}

internal class SummaryMutationPolicy(
    private val clock: MillisecondsClock = SystemMillisecondsClock,
) {
    fun create(
        overview: String,
        actionItems: List<String>,
        previousModifiedAtEpochMilliseconds: Long,
    ): SummaryMutationDTO {
        require(previousModifiedAtEpochMilliseconds < Long.MAX_VALUE) {
            "Previous modification timestamp cannot be incremented."
        }

        val now = clock.nowEpochMilliseconds()
        return SummaryMutationDTO(
            summary = SummaryDTO(
                overview = overview,
                actionItems = actionItems.toList(),
                generatedAtEpochMilliseconds = now,
            ),
            modifiedAtEpochMilliseconds = maxOf(
                now,
                previousModifiedAtEpochMilliseconds + 1,
            ),
        )
    }
}
