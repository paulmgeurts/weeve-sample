package app.weeve.shared

import app.weeve.shared.domain.summary.SummaryFailure

internal class PromptTemplate(private val raw: String) {
    fun render(values: Map<String, String>): String {
        var rendered = raw
        values.forEach { (key, value) ->
            rendered = rendered.replace("{{$key}}", value)
        }

        if (UNRESOLVED_PLACEHOLDER.containsMatchIn(rendered)) {
            throw SummaryFailure.InvalidRequest()
        }
        return rendered
    }

    private companion object {
        val UNRESOLVED_PLACEHOLDER = Regex("\\{\\{[a-zA-Z0-9_]+}}")
    }
}

internal fun formatDuration(seconds: Double): String {
    if (!seconds.isFinite() || seconds < 0.0) throw SummaryFailure.InvalidRequest()

    val wholeSeconds = seconds.toLong()
    val isWhole = seconds == wholeSeconds.toDouble()
    if (!isWhole || wholeSeconds < 60) {
        val value = if (isWhole) wholeSeconds.toString() else seconds.toString()
        return "$value ${if (seconds == 1.0) "second" else "seconds"}"
    }

    val hours = wholeSeconds / 3_600
    val minutes = (wholeSeconds % 3_600) / 60
    val remainingSeconds = wholeSeconds % 60
    return buildList {
        if (hours > 0) add("$hours ${if (hours == 1L) "hour" else "hours"}")
        if (minutes > 0) add("$minutes ${if (minutes == 1L) "minute" else "minutes"}")
        if (remainingSeconds > 0) {
            add("$remainingSeconds ${if (remainingSeconds == 1L) "second" else "seconds"}")
        }
    }.joinToString(" ")
}
