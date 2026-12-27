package app.openfy.android.ui

import android.database.sqlite.SQLiteFullException
import android.system.ErrnoException
import android.system.OsConstants
import androidx.media3.common.PlaybackException
import androidx.media3.datasource.HttpDataSource
import app.openfy.android.data.InvalidAudioFileException
import app.openfy.android.provider.ProviderException
import app.openfy.android.provider.ProviderTimeoutException
import app.openfy.android.sync.SyncErrorKind
import app.openfy.android.sync.SyncException
import java.io.FileNotFoundException
import java.io.InterruptedIOException
import java.net.SocketException
import java.net.UnknownHostException

/**
 * Explains a failure without technical detail. Twin of alerts.ts, Alerts.cs and Alerts.swift, pinned by
 * tests/fixtures/alerts-contract.json. Texts live in `alerts.*` of the shared locales.
 */
internal enum class AlertSeverity { Error, Warning, Success, Info }
internal enum class AlertAction { Retry, Refresh, None }

internal enum class AlertReason(val key: String, val severity: AlertSeverity, val action: AlertAction) {
    Offline("offline", AlertSeverity.Warning, AlertAction.None),
    Timeout("timeout", AlertSeverity.Warning, AlertAction.Retry),
    PcUnavailable("pcUnavailable", AlertSeverity.Warning, AlertAction.Retry),
    Unavailable("unavailable", AlertSeverity.Error, AlertAction.None),
    Restricted("restricted", AlertSeverity.Error, AlertAction.None),
    SignIn("signIn", AlertSeverity.Warning, AlertAction.None),
    HumanCheck("humanCheck", AlertSeverity.Warning, AlertAction.None),
    RateLimited("rateLimited", AlertSeverity.Warning, AlertAction.None),
    Server("server", AlertSeverity.Error, AlertAction.Retry),
    NoSpace("noSpace", AlertSeverity.Error, AlertAction.None),
    Permission("permission", AlertSeverity.Error, AlertAction.None),
    InvalidFile("invalidFile", AlertSeverity.Error, AlertAction.None),
    DamagedCopy("damagedCopy", AlertSeverity.Error, AlertAction.None),
    Conflict("conflict", AlertSeverity.Warning, AlertAction.None),
    Expired("expired", AlertSeverity.Warning, AlertAction.Refresh),
    InUse("inUse", AlertSeverity.Warning, AlertAction.Retry),
    Unknown("unknown", AlertSeverity.Error, AlertAction.Retry),
}

/** Technical detail of a failure. It is only classified, never shown. */
internal data class AlertFailure(
    val cause: String? = null,
    val code: String? = null,
    val status: Int? = null,
    val availability: String? = null,
    val accessReason: String? = null,
)

internal object Alerts {
    val operations = listOf("action", "play", "load", "search", "suggestions", "lyrics", "download", "storage", "import", "favorite",
        "saveAlbum", "addToPlaylist", "createPlaylist", "updatePlaylist", "deletePlaylist", "deleteSong", "sync", "update")

    fun classify(failure: AlertFailure): AlertReason {
        val (cause, code, status, availability, accessReason) = failure
        when (cause) {
            "offline" -> return AlertReason.Offline
            "timeout" -> return AlertReason.Timeout
            "pcUnavailable" -> return AlertReason.PcUnavailable
            "noSpace" -> return AlertReason.NoSpace
            "permission" -> return AlertReason.Permission
            "invalidFile" -> return AlertReason.InvalidFile
            "damagedCopy" -> return AlertReason.DamagedCopy
            "unavailable" -> return AlertReason.Unavailable
        }
        when (code) {
            "NO_SPACE" -> return AlertReason.NoSpace
            "INVALID_ID", "UNSUPPORTED_FORMAT", "NOT_FOUND" -> return AlertReason.Unavailable
            "SEARCH_EXPIRED", "INVALID_CURSOR" -> return AlertReason.Expired
            "ASSET_IN_USE" -> return AlertReason.InUse
            "AUDIO_UNAVAILABLE", "STREAM_REJECTED", "PROVIDER_UNAVAILABLE" -> return AlertReason.Server
            "UNAVAILABLE", "LOGIN_REQUIRED", "HUMAN_CHECK" -> return when {
                accessReason == "HUMAN_CHECK" || code == "HUMAN_CHECK" -> AlertReason.HumanCheck
                accessReason == "SIGN_IN" -> AlertReason.SignIn
                accessReason in setOf("AGE_CHECK", "PRIVATE", "MEMBERS_ONLY") || availability == "AGE_CHECK_REQUIRED" -> AlertReason.Restricted
                availability == "LOGIN_REQUIRED" || code == "LOGIN_REQUIRED" -> AlertReason.SignIn
                else -> AlertReason.Unavailable
            }
        }
        return when (status) {
            401, 403 -> AlertReason.Permission
            404 -> AlertReason.Unavailable
            408, 504 -> AlertReason.Timeout
            409 -> AlertReason.Conflict
            410 -> AlertReason.Expired
            413, 415 -> AlertReason.InvalidFile
            429 -> AlertReason.RateLimited
            507 -> AlertReason.NoSpace
            in 500..599 -> AlertReason.Server
            else -> AlertReason.Unknown
        }
    }

    /** Milliseconds on screen; null stays until it is used, dismissed or replaced. */
    fun duration(severity: AlertSeverity, hasAction: Boolean): Long? = when {
        hasAction -> null
        severity == AlertSeverity.Success || severity == AlertSeverity.Info -> 4_000L
        else -> 8_000L
    }

    /** Whether a song that stopped with an error offers Retry. [recovery] is the step of QueueRecovery, if any. */
    fun playbackRetry(recovery: app.openfy.android.playback.RecoveryAction?, online: Boolean): Boolean =
        recovery != app.openfy.android.playback.RecoveryAction.Skip && recovery != app.openfy.android.playback.RecoveryAction.Retry &&
            (recovery != app.openfy.android.playback.RecoveryAction.Offline || online)

    /** Reads what an exception knows; the first recognizable cause wins. */
    @androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
    fun failure(error: Throwable, online: Boolean): AlertFailure {
        val causes = generateSequence(error) { it.cause }.take(8).toList()
        for (cause in causes) when (cause) {
            is InvalidAudioFileException -> return AlertFailure("invalidFile")
            is SQLiteFullException -> return AlertFailure("noSpace")
            is ErrnoException -> if (cause.errno == OsConstants.ENOSPC) return AlertFailure("noSpace")
            is ProviderTimeoutException -> return AlertFailure(if (online) "timeout" else "offline")
            is ProviderException -> return AlertFailure(null, cause.code, cause.statusCode, cause.availability, cause.accessReason)
            // GoogleVideo rejecting or expiring an audio address says nothing about the user's permissions.
            is HttpDataSource.InvalidResponseCodeException -> return if (cause.responseCode in setOf(401, 403, 410))
                AlertFailure(code = "STREAM_REJECTED") else AlertFailure(status = cause.responseCode)
            is SyncException -> return when (cause.kind) {
                SyncErrorKind.Conflict -> AlertFailure(status = 409)
                SyncErrorKind.Unauthorized, SyncErrorKind.PinMismatch -> AlertFailure("permission")
                else -> AlertFailure("pcUnavailable")
            }
            is SecurityException -> return AlertFailure("permission")
            is FileNotFoundException -> return AlertFailure("unavailable")
            is UnknownHostException, is SocketException -> return if (online) AlertFailure(code = "PROVIDER_UNAVAILABLE") else AlertFailure("offline")
            is InterruptedIOException -> return AlertFailure(if (online) "timeout" else "offline")
        }
        // The controller only receives the code of the player's error.
        return when ((error as? PlaybackException)?.errorCode) {
            PlaybackException.ERROR_CODE_IO_FILE_NOT_FOUND -> AlertFailure("unavailable")
            PlaybackException.ERROR_CODE_IO_NO_PERMISSION -> AlertFailure("permission")
            PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_FAILED ->
                if (online) AlertFailure(code = "PROVIDER_UNAVAILABLE") else AlertFailure("offline")
            PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_TIMEOUT -> AlertFailure(if (online) "timeout" else "offline")
            PlaybackException.ERROR_CODE_IO_BAD_HTTP_STATUS -> AlertFailure(code = "STREAM_REJECTED")
            PlaybackException.ERROR_CODE_PARSING_CONTAINER_MALFORMED, PlaybackException.ERROR_CODE_PARSING_CONTAINER_UNSUPPORTED,
            PlaybackException.ERROR_CODE_DECODING_FORMAT_UNSUPPORTED, PlaybackException.ERROR_CODE_DECODING_FAILED -> AlertFailure("invalidFile")
            else -> AlertFailure()
        }
    }
}

/** The one failure on screen. [mediaId] ties it to the song that stopped, so it goes away with it. */
internal data class AppAlert(
    val title: String,
    val body: String,
    val severity: AlertSeverity = AlertSeverity.Error,
    val mediaId: String? = null,
    val action: String? = null,
    val retry: (() -> Unit)? = null,
)
