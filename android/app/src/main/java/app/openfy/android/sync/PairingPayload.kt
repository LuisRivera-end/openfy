package app.openfy.android.sync

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import java.security.MessageDigest
import java.security.cert.X509Certificate
import java.util.Base64
import java.util.Locale

const val PAIRING_CODE_ALPHABET = "23456789ABCDEFGHJKMNPQRSTUVWXYZ"
const val PAIRING_CODE_LENGTH = 8
const val PREFERRED_SYNC_PORT = 37421
const val SYNC_SERVICE_TYPE = "_openfy._tcp"
const val PATH_PAIR = "/api/sync/v1/pair"
const val PATH_EXCHANGE = "/api/sync/v1/exchange"
const val PATH_EVENTS = "/api/sync/v1/events"

private val PAIRING_CODE_PATTERN = Regex("^[23456789ABCDEFGHJKMNPQRSTUVWXYZ]{8}$")
private val UUID_PATTERN = Regex("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", RegexOption.IGNORE_CASE)
private val SPKI_PIN_PATTERN = Regex("^[A-Za-z0-9+/]{42}[AEIMQUYcgkosw048]=$")
private val IPV4_PATTERN = Regex("^(\\d{1,3})\\.(\\d{1,3})\\.(\\d{1,3})\\.(\\d{1,3})$")
private val MANUAL_ADDRESS_PATTERN = Regex("^(\\d{1,3}(?:\\.\\d{1,3}){3})(?::(\\d{1,5}))?$")
private val PAYLOAD_JSON = Json { ignoreUnknownKeys = true }

data class PairingPayload(
    val v: Int,
    val id: String,
    val name: String,
    val ips: List<String>,
    val port: Int,
    val pin: String,
    val code: String,
)

data class ManualSyncAddress(
    val host: String,
    val port: Int,
)

data class SyncPreferences(
    val syncLibrary: Boolean = true,
    val syncTelemetry: Boolean = false,
    val telemetryConfirmedAt: Long = 0L,
    val preferencesUpdatedAt: Long = 0L,
) {
    fun toJsonObject(): JsonObject = buildJsonObject {
        put("syncLibrary", syncLibrary)
        put("syncTelemetry", syncTelemetry)
        put("telemetryConfirmedAt", telemetryConfirmedAt)
        put("preferencesUpdatedAt", preferencesUpdatedAt)
    }

    companion object {
        fun fromJsonObject(obj: JsonObject, fallback: SyncPreferences = SyncPreferences()): SyncPreferences {
            val syncLibrary = (obj["syncLibrary"] as? JsonPrimitive)?.booleanOrNull ?: fallback.syncLibrary
            val syncTelemetry = (obj["syncTelemetry"] as? JsonPrimitive)?.booleanOrNull ?: fallback.syncTelemetry
            val telemetryConfirmedAt = (obj["telemetryConfirmedAt"] as? JsonPrimitive)?.longOrNull ?: fallback.telemetryConfirmedAt
            val preferencesUpdatedAt = (obj["preferencesUpdatedAt"] as? JsonPrimitive)?.longOrNull ?: fallback.preferencesUpdatedAt
            return SyncPreferences(
                syncLibrary = syncLibrary,
                syncTelemetry = syncTelemetry,
                telemetryConfirmedAt = telemetryConfirmedAt,
                preferencesUpdatedAt = preferencesUpdatedAt,
            )
        }
    }
}

fun normalizePairingCode(input: String): String =
    input.replace(Regex("[\\s-]+"), "").uppercase(Locale.ROOT)

fun isValidPairingCode(input: String): Boolean =
    PAIRING_CODE_PATTERN.matches(normalizePairingCode(input))

fun formatPairingCode(input: String): String {
    val normalized = normalizePairingCode(input)
    return if (normalized.length == PAIRING_CODE_LENGTH) {
        "${normalized.substring(0, 4)}-${normalized.substring(4)}"
    } else {
        normalized
    }
}

fun isValidIpv4(ip: String): Boolean {
    val match = IPV4_PATTERN.matchEntire(ip) ?: return false
    for (index in 1..4) {
        val raw = match.groupValues[index]
        val value = raw.toIntOrNull() ?: return false
        if (value !in 0..255 || value.toString() != raw) return false
    }
    return true
}

fun isValidPort(port: Int): Boolean = port in 1..65535

fun isValidUuid(id: String): Boolean = UUID_PATTERN.matches(id)

fun isValidSpkiPin(pin: String): Boolean = SPKI_PIN_PATTERN.matches(pin)

fun spkiPin(spkiDer: ByteArray): String {
    val digest = MessageDigest.getInstance("SHA-256").digest(spkiDer)
    return Base64.getEncoder().encodeToString(digest)
}

fun spkiPin(cert: X509Certificate): String = spkiPin(cert.publicKey.encoded)

fun parsePairingPayload(text: String): PairingPayload? {
    val root = runCatching { PAYLOAD_JSON.parseToJsonElement(text) }.getOrNull() as? JsonObject ?: return null
    val vPrim = root["v"] as? JsonPrimitive ?: return null
    if (vPrim.isString || vPrim.intOrNull != 1 || vPrim.content != "1") return null

    val idPrim = root["id"] as? JsonPrimitive ?: return null
    if (!idPrim.isString || !isValidUuid(idPrim.content)) return null

    val namePrim = root["name"] as? JsonPrimitive ?: return null
    if (!namePrim.isString) return null

    val ipsArray = root["ips"] as? JsonArray ?: return null
    if (ipsArray.isEmpty()) return null
    val ips = ArrayList<String>(ipsArray.size)
    for (element in ipsArray) {
        val prim = element as? JsonPrimitive ?: return null
        if (!prim.isString || !isValidIpv4(prim.content)) return null
        ips.add(prim.content)
    }

    val portPrim = root["port"] as? JsonPrimitive ?: return null
    val port = if (!portPrim.isString) portPrim.intOrNull else null
    if (port == null || !isValidPort(port) || portPrim.content != port.toString()) return null

    val pinPrim = root["pin"] as? JsonPrimitive ?: return null
    if (!pinPrim.isString || !isValidSpkiPin(pinPrim.content)) return null

    val codePrim = root["code"] as? JsonPrimitive ?: return null
    if (!codePrim.isString || !isValidPairingCode(codePrim.content)) return null

    return PairingPayload(
        v = 1,
        id = idPrim.content,
        name = namePrim.content,
        ips = ips,
        port = port,
        pin = pinPrim.content,
        code = normalizePairingCode(codePrim.content),
    )
}

fun parseManualAddress(input: String): ManualSyncAddress? {
    val trimmed = input.trim()
    if (trimmed.isEmpty()) return null
    val match = MANUAL_ADDRESS_PATTERN.matchEntire(trimmed) ?: return null
    val host = match.groupValues[1]
    if (!isValidIpv4(host)) return null
    val portGroup = match.groupValues[2]
    val port = if (portGroup.isEmpty()) {
        PREFERRED_SYNC_PORT
    } else {
        portGroup.toIntOrNull()?.takeIf(::isValidPort) ?: return null
    }
    return ManualSyncAddress(host = host, port = port)
}

fun mergeSyncPreferences(stored: SyncPreferences, incoming: SyncPreferences): SyncPreferences =
    if (incoming.preferencesUpdatedAt > stored.preferencesUpdatedAt) incoming else stored

/** Phone-side preference timestamp: wall clock, but strictly newer than the stored one even if the clock stepped back. */
fun nextPreferencesTimestamp(now: Long, storedPreferencesUpdatedAt: Long): Long =
    maxOf(now, storedPreferencesUpdatedAt + 1)
