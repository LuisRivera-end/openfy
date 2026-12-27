package app.openfy.android

import app.openfy.android.data.InvalidAudioFileException
import app.openfy.android.playback.RecoveryAction
import app.openfy.android.provider.ProviderException
import app.openfy.android.provider.ProviderTimeoutException
import app.openfy.android.sync.SyncErrorKind
import app.openfy.android.sync.SyncException
import app.openfy.android.ui.*
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Test
import java.io.IOException
import java.net.UnknownHostException

class AlertsContractTest {
    private val fixture = Json.parseToJsonElement(
        javaClass.classLoader!!.getResourceAsStream("alerts-contract.json")!!.bufferedReader().use { it.readText() }
    ).jsonObject
    private fun JsonObject.text(name: String) = getValue(name).jsonPrimitive.contentOrNull

    @Test fun classificationMatchesContract() {
        for (row in fixture.getValue("classification").jsonArray.map { it.jsonObject }) {
            val failure = AlertFailure(row.text("cause"), row.text("code"), row.getValue("status").jsonPrimitive.intOrNull,
                row.text("availability"), row.text("accessReason"))
            assertEquals(row.toString(), row.text("reason"), Alerts.classify(failure).key)
        }
    }

    @Test fun reasonsOperationsAndDurationsMatchContract() {
        val expected = fixture.getValue("reasons").jsonObject.mapValues { it.value.jsonObject.text("severity") to it.value.jsonObject.text("action") }
        assertEquals(expected, AlertReason.entries.associate { it.key to (it.severity.name.lowercase() to it.action.name.lowercase()) })
        assertEquals(fixture.getValue("operations").jsonArray.map { it.jsonPrimitive.content }, Alerts.operations)
        val duration = fixture.getValue("duration").jsonObject
        assertEquals(duration.getValue("success").jsonPrimitive.longOrNull, Alerts.duration(AlertSeverity.Success, false))
        assertEquals(duration.getValue("info").jsonPrimitive.longOrNull, Alerts.duration(AlertSeverity.Info, false))
        assertEquals(duration.getValue("failure").jsonPrimitive.longOrNull, Alerts.duration(AlertSeverity.Warning, false))
        assertEquals(duration.getValue("withAction").jsonPrimitive.longOrNull, Alerts.duration(AlertSeverity.Error, true))
    }

    @Test fun playbackRetryMatchesContract() {
        for (row in fixture.getValue("playbackRetry").jsonArray.map { it.jsonObject }) {
            val recovery = row.text("recovery")?.let { step -> RecoveryAction.entries.single { it.name.equals(step, ignoreCase = true) } }
            assertEquals(row.toString(), row.getValue("retry").jsonPrimitive.boolean,
                Alerts.playbackRetry(recovery, row.getValue("online").jsonPrimitive.boolean))
        }
    }

    @Test fun exceptionsBecomeReasons() {
        fun reason(error: Throwable, online: Boolean = true) = Alerts.classify(Alerts.failure(error, online))
        assertEquals(AlertReason.Restricted, reason(IOException(ProviderException("UNAVAILABLE", "raw", 422, "LOGIN_REQUIRED", "PRIVATE"))))
        assertEquals(AlertReason.Timeout, reason(ProviderTimeoutException("search")))
        assertEquals(AlertReason.Offline, reason(UnknownHostException("host"), online = false))
        assertEquals(AlertReason.Server, reason(UnknownHostException("host")))
        assertEquals(AlertReason.InvalidFile, reason(InvalidAudioFileException()))
        assertEquals(AlertReason.PcUnavailable, reason(SyncException(SyncErrorKind.Unreachable, "raw")))
        assertEquals(AlertReason.Unknown, reason(IllegalStateException("HTTP 403")))
    }
}
