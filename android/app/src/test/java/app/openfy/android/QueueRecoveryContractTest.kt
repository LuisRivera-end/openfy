package app.openfy.android

import app.openfy.android.playback.*
import app.openfy.android.provider.ProviderException
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Test

class QueueRecoveryContractTest {
    private val fixture = Json.parseToJsonElement(
        javaClass.classLoader!!.getResourceAsStream("queue-recovery-contract.json")!!.bufferedReader().use { it.readText() }
    ).jsonObject
    private fun JsonObject.text(name: String) = getValue(name).jsonPrimitive.contentOrNull

    @Test fun timingMatchesContract() {
        val timing = fixture.getValue("timing").jsonObject
        assertEquals(timing.getValue("skipDelayMs").jsonPrimitive.long, QueueRecovery.SKIP_DELAY_MS)
        assertEquals(timing.getValue("retryDelaysMs").jsonArray.map { it.jsonPrimitive.long }, QueueRecovery.RETRY_DELAYS_MS)
        assertEquals(timing.getValue("confirmMs").jsonPrimitive.long, QueueRecovery.CONFIRM_MS)
        assertEquals(timing.getValue("maxConsecutiveRestrictions").jsonPrimitive.int, QueueRecovery.MAX_RESTRICTIONS)
    }

    @Test fun classificationMatchesContract() {
        for (case in fixture.getValue("classification").jsonArray.map { it.jsonObject }) {
            val status = case.getValue("status").jsonPrimitive.intOrNull
            // Without an HTTP answer the player reports a socket failure instead of a provider error.
            val error = if (status == null) java.net.SocketException("fixture")
                else ProviderException(case.text("code"), "fixture", status, case.text("availability"), case.text("accessReason"))
            val terminal = terminalAudioFailure(error)
            val kind = when {
                terminal?.isTrackRestriction() == true -> "restriction"
                terminal != null -> "access"
                // Media3 reports a plain HTTP 408 through its own exception, covered by isAudioTransportError.
                isAudioTransportError(error) || status == 408 -> "transport"
                else -> "other"
            }
            assertEquals(case.toString(), case.text("kind"), kind)
        }
    }

    @Test fun sequencesMatchContract() {
        for (sequence in fixture.getValue("sequences").jsonArray.map { it.jsonObject }) {
            val policy = QueueRecovery()
            for (step in sequence.getValue("steps").jsonArray.map { it.jsonObject }) {
                var notice: RecoveryNotice? = null
                when (step.text("op")) {
                    "restricted" -> notice = policy.restricted(step.text("id")!!, step.getValue("hasNext").jsonPrimitive.boolean)
                    "transport" -> notice = policy.transport(step.text("id")!!, step.getValue("online").jsonPrimitive.boolean)
                    "changedItem" -> policy.changedItem()
                    "confirmed" -> policy.confirmed()
                    "newQueue" -> policy.newQueue()
                    else -> fail("Unknown operation")
                }
                if ("action" in step) {
                    assertEquals(step.text("action"), notice!!.action.name.replaceFirstChar(Char::lowercase))
                    assertEquals(step.getValue("number").jsonPrimitive.int, notice.number)
                }
                step["needsConfirmation"]?.let { assertEquals(sequence.text("name"), it.jsonPrimitive.boolean, policy.needsConfirmation) }
            }
        }
    }

    @Test fun nextIndexMatchesContract() {
        for (case in fixture.getValue("nextIndex").jsonArray.map { it.jsonObject }) {
            val policy = QueueRecovery()
            case.getValue("failed").jsonArray.forEach { policy.restricted(it.jsonPrimitive.content, true) }
            val ids = case.getValue("ids").jsonArray.map { it.jsonPrimitive.content }
            assertEquals(case.text("name"), case.getValue("next").jsonPrimitive.intOrNull,
                policy.nextIndex(case.getValue("index").jsonPrimitive.int, ids.size, case.getValue("repeatOne").jsonPrimitive.boolean, ids::get))
        }
    }
}
