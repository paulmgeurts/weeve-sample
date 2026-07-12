package app.weeve.shared

import app.weeve.shared.domain.summary.MillisecondsClock
import app.weeve.shared.domain.summary.SummaryMutationPolicy
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith

class SummaryMutationTest {
    @Test
    fun currentTimeBecomesGeneratedAndModifiedTimestamp() {
        val policy = SummaryMutationPolicy(MillisecondsClock { 2_000L })

        val mutation = policy.create(
            overview = "Overview",
            actionItems = listOf("Call Sam"),
            previousModifiedAtEpochMilliseconds = 1_000L,
        )

        assertEquals(2_000L, mutation.summary.generatedAtEpochMilliseconds)
        assertEquals(2_000L, mutation.modifiedAtEpochMilliseconds)
    }

    @Test
    fun modifiedTimestampAlwaysAdvancesPastFuturePreviousValue() {
        val policy = SummaryMutationPolicy(MillisecondsClock { 2_000L })

        val mutation = policy.create(
            overview = "Overview",
            actionItems = emptyList(),
            previousModifiedAtEpochMilliseconds = 5_000L,
        )

        assertEquals(2_000L, mutation.summary.generatedAtEpochMilliseconds)
        assertEquals(5_001L, mutation.modifiedAtEpochMilliseconds)
    }

    @Test
    fun repeatedMutationsAdvanceWhenClockDoesNotMove() {
        val policy = SummaryMutationPolicy(MillisecondsClock { 2_000L })
        val first = policy.create("First", emptyList(), 2_000L)

        val second = policy.create("Second", emptyList(), first.modifiedAtEpochMilliseconds)

        assertEquals(2_001L, first.modifiedAtEpochMilliseconds)
        assertEquals(2_002L, second.modifiedAtEpochMilliseconds)
    }

    @Test
    fun actionItemsAreCopiedIntoImmutableBoundaryValue() {
        val source = mutableListOf("One")
        val mutation = SummaryMutationPolicy(MillisecondsClock { 2_000L }).create(
            overview = "Overview",
            actionItems = source,
            previousModifiedAtEpochMilliseconds = 1_000L,
        )

        source += "Two"

        assertEquals(listOf("One"), mutation.summary.actionItems)
    }

    @Test
    fun impossibleTimestampIncrementIsRejected() {
        val policy = SummaryMutationPolicy(MillisecondsClock { 2_000L })

        assertFailsWith<IllegalArgumentException> {
            policy.create(
                overview = "Overview",
                actionItems = emptyList(),
                previousModifiedAtEpochMilliseconds = Long.MAX_VALUE,
            )
        }
    }
}
