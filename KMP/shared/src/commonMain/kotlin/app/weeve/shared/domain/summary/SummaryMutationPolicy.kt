package app.weeve.shared.domain.summary

import app.weeve.shared.SummaryDTO
import app.weeve.shared.SummaryMutationDTO
import kotlin.time.Clock
import kotlin.time.ExperimentalTime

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
