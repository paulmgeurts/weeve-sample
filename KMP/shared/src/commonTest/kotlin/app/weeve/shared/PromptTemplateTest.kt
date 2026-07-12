package app.weeve.shared

import app.weeve.shared.domain.summary.SummaryFailure
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class PromptTemplateTest {
    @Test
    fun rendersAllPlaceholdersFromCanonicalResource() {
        val rendered = PromptTemplate(GENERATED_SUMMARY_PROMPT).render(
            mapOf(
                "source" to "iPhone",
                "duration" to "2 minutes",
                "transcript" to "Test transcript.",
            ),
        )

        assertTrue(rendered.contains("iPhone"))
        assertTrue(rendered.contains("2 minutes"))
        assertTrue(rendered.contains("Test transcript."))
        assertFalse(rendered.contains("{{"))
    }

    @Test
    fun unresolvedPlaceholderFailsBeforeNetworkRequest() {
        assertFailsWith<SummaryFailure.InvalidRequest> {
            PromptTemplate("Hello {{name}} from {{source}}").render(mapOf("name" to "Paul"))
        }
    }

    @Test
    fun durationFormattingIsDeterministicAndLocaleIndependent() {
        assertEquals("1 second", formatDuration(1.0))
        assertEquals("4.2 seconds", formatDuration(4.2))
        assertEquals("2 minutes 5 seconds", formatDuration(125.0))
        assertEquals("1 hour 1 minute 1 second", formatDuration(3_661.0))
    }
}
