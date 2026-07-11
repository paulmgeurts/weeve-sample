package app.weeve.shared

/** A platform transcription update expressed only in portable boundary types. */
public data class TranscriptionUpdateDTO(
    public val text: String,
    public val isFinal: Boolean,
    public val startSeconds: Double,
    public val durationSeconds: Double,
)

/** A shared segment without a persistence identifier; Swift owns UUID creation. */
public data class TranscriptSegmentDraftDTO(
    public val startSeconds: Double,
    public val endSeconds: Double,
    public val text: String,
    public val speaker: String?,
)

/**
 * Pure state machine that folds transcription updates into segment drafts.
 *
 * The Apple adapter owns this object on the main actor. All operations are
 * synchronous, so the non-Sendable Kotlin receiver never crosses an async
 * Swift isolation boundary.
 */
public class SharedTranscriptAssembler {
    private val mutableSegments: MutableList<TranscriptSegmentDraftDTO> = mutableListOf()

    public val segments: List<TranscriptSegmentDraftDTO>
        get() = mutableSegments.toList()

    public var volatileText: String = ""
        private set

    public val durationSeconds: Double
        get() = mutableSegments.lastOrNull()?.endSeconds ?: 0.0

    public fun apply(update: TranscriptionUpdateDTO) {
        if (update.isFinal) {
            appendFinal(update)
            volatileText = ""
        } else {
            volatileText = update.text
        }
    }

    /** Promotes an in-flight partial when capture stops without a final event. */
    public fun finalizeCapture(elapsedSeconds: Double) {
        if (volatileText.isEmpty()) return

        val startSeconds = mutableSegments.lastOrNull()?.endSeconds ?: 0.0
        val normalizedElapsed = elapsedSeconds.takeIf { it.isFinite() && it >= 0.0 }
            ?: startSeconds
        mutableSegments += TranscriptSegmentDraftDTO(
            startSeconds = startSeconds,
            endSeconds = maxOf(normalizedElapsed, startSeconds),
            text = volatileText,
            speaker = null,
        )
        volatileText = ""
    }

    private fun appendFinal(update: TranscriptionUpdateDTO) {
        if (update.text.isEmpty()) return

        // Timing comes from platform speech APIs. Preserve text while keeping
        // malformed floating-point input from poisoning all later duration.
        val fallbackStart = mutableSegments.lastOrNull()?.endSeconds ?: 0.0
        val startSeconds = update.startSeconds.takeIf { it.isFinite() && it >= 0.0 }
            ?: fallbackStart
        val durationSeconds = update.durationSeconds.takeIf { it.isFinite() && it >= 0.0 }
            ?: 0.0
        mutableSegments += TranscriptSegmentDraftDTO(
            startSeconds = startSeconds,
            endSeconds = startSeconds + durationSeconds,
            text = update.text,
            speaker = null,
        )
    }
}
