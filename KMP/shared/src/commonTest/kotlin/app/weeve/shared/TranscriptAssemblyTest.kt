package app.weeve.shared

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull
import kotlin.test.assertTrue

class TranscriptAssemblyTest {
    @Test
    fun partialUpdatesOnlyReplaceVolatileText() {
        val assembler = SharedTranscriptAssembler()

        assembler.apply(update(text = "Hello", isFinal = false, start = 0.0, duration = 1.0))
        assembler.apply(update(text = "Hello world", isFinal = false, start = 0.0, duration = 2.0))

        assertTrue(assembler.segments.isEmpty())
        assertEquals("Hello world", assembler.volatileText)
        assertEquals(0.0, assembler.durationSeconds)
    }

    @Test
    fun finalUpdateAppendsSegmentAndClearsPartial() {
        val assembler = SharedTranscriptAssembler()
        assembler.apply(update(text = "Hello wor", isFinal = false, start = 0.0, duration = 2.0))

        assembler.apply(update(text = "Hello world.", isFinal = true, start = 1.25, duration = 2.5))

        assertEquals(1, assembler.segments.size)
        assertEquals(1.25, assembler.segments.single().startSeconds)
        assertEquals(3.75, assembler.segments.single().endSeconds)
        assertEquals("Hello world.", assembler.segments.single().text)
        assertNull(assembler.segments.single().speaker)
        assertEquals("", assembler.volatileText)
        assertEquals(3.75, assembler.durationSeconds)
    }

    @Test
    fun emptyFinalIsDroppedButStillClearsPartial() {
        val assembler = SharedTranscriptAssembler()
        assembler.apply(update(text = "draft", isFinal = false, start = 0.0, duration = 1.0))

        assembler.apply(update(text = "", isFinal = true, start = 0.0, duration = 1.0))

        assertTrue(assembler.segments.isEmpty())
        assertEquals("", assembler.volatileText)
    }

    @Test
    fun finalizePromotesDanglingPartialAfterLastSegment() {
        val assembler = SharedTranscriptAssembler()
        assembler.apply(update(text = "First part.", isFinal = true, start = 0.0, duration = 3.0))
        assembler.apply(update(text = "Unfinished thought", isFinal = false, start = 3.0, duration = 1.0))

        assembler.finalizeCapture(elapsedSeconds = 5.0)

        assertEquals(2, assembler.segments.size)
        assertEquals(3.0, assembler.segments.last().startSeconds)
        assertEquals(5.0, assembler.segments.last().endSeconds)
        assertEquals("Unfinished thought", assembler.segments.last().text)
        assertEquals("", assembler.volatileText)
    }

    @Test
    fun finalizeNeverEndsBeforePreviousSegment() {
        val assembler = SharedTranscriptAssembler()
        assembler.apply(update(text = "First", isFinal = true, start = 2.0, duration = 4.0))
        assembler.apply(update(text = "Second", isFinal = false, start = 6.0, duration = 1.0))

        assembler.finalizeCapture(elapsedSeconds = 5.0)

        assertEquals(6.0, assembler.segments.last().startSeconds)
        assertEquals(6.0, assembler.segments.last().endSeconds)
    }

    @Test
    fun finalizeWithoutPartialPreservesExistingSegments() {
        val assembler = SharedTranscriptAssembler()
        assembler.apply(update(text = "Existing", isFinal = true, start = 0.0, duration = 2.0))

        assembler.finalizeCapture(elapsedSeconds = 5.0)

        assertEquals(1, assembler.segments.size)
        assertEquals(2.0, assembler.durationSeconds)
    }

    @Test
    fun multipleFinalsPreserveOrderAndLastDuration() {
        val assembler = SharedTranscriptAssembler()
        assembler.apply(update(text = "One", isFinal = true, start = 0.0, duration = 1.0))
        assembler.apply(update(text = "Two", isFinal = true, start = 2.0, duration = 3.0))

        assertEquals(listOf("One", "Two"), assembler.segments.map { it.text })
        assertEquals(5.0, assembler.durationSeconds)
    }

    @Test
    fun invalidFinalTimingIsNormalizedWithoutLosingText() {
        val assembler = SharedTranscriptAssembler()
        assembler.apply(update(text = "First", isFinal = true, start = 0.0, duration = 2.0))

        assembler.apply(
            update(
                text = "Still captured",
                isFinal = true,
                start = Double.NaN,
                duration = Double.POSITIVE_INFINITY,
            ),
        )

        assertEquals("Still captured", assembler.segments.last().text)
        assertEquals(2.0, assembler.segments.last().startSeconds)
        assertEquals(2.0, assembler.segments.last().endSeconds)
        assertTrue(assembler.durationSeconds.isFinite())
    }

    @Test
    fun invalidFinalizeElapsedUsesPreviousEnd() {
        val assembler = SharedTranscriptAssembler()
        assembler.apply(update(text = "First", isFinal = true, start = 0.0, duration = 2.0))
        assembler.apply(update(text = "Partial", isFinal = false, start = 2.0, duration = 1.0))

        assembler.finalizeCapture(elapsedSeconds = Double.NaN)

        assertEquals(2.0, assembler.segments.last().startSeconds)
        assertEquals(2.0, assembler.segments.last().endSeconds)
    }

    @Test
    fun returnedSegmentListIsASnapshot() {
        val assembler = SharedTranscriptAssembler()
        assembler.apply(update(text = "One", isFinal = true, start = 0.0, duration = 1.0))
        val snapshot = assembler.segments

        assembler.apply(update(text = "Two", isFinal = true, start = 1.0, duration = 1.0))

        assertEquals(1, snapshot.size)
        assertEquals(2, assembler.segments.size)
    }

    private fun update(
        text: String,
        isFinal: Boolean,
        start: Double,
        duration: Double,
    ): TranscriptionUpdateDTO = TranscriptionUpdateDTO(
        text = text,
        isFinal = isFinal,
        startSeconds = start,
        durationSeconds = duration,
    )
}
