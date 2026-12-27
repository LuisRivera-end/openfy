package app.openfy.android.playback

import app.openfy.android.provider.MusicVideoMatch
import kotlin.math.abs

enum class VideoNetwork { Unmetered, Metered, Saver }
enum class VideoAccess { Stream, Consent, Blocked }

/** Result of evaluating drift between the audio and music video playback clocks. */
sealed interface VideoDrift {
    /** Playback is within tolerance; no rate or position adjustment is needed. */
    data object None : VideoDrift

    /** Playback rate is temporarily nudged to close a small drift. */
    data class Nudge(val rate: Double) : VideoDrift

    /** Drift exceeds the nudge threshold; seek directly to [to] seconds. */
    data class Seek(val to: Double) : VideoDrift
}

/** Fallback audio target after a definitive music video load failure. */
data class VideoFailureRecovery(val videoId: String, val position: Double)

/** Presentation kind for a Big Picture music-video queue card. */
enum class QueueCardKind {
    /** Full-bleed 16:9 YouTube video thumbnail. */
    Video,

    /** Unresolved YouTube track; same cover composition as audio without the audio-only badge. */
    Pending,

    /** Confirmed audio-only track (local, resolved without clip, or failed video). */
    Audio,
}

/** Resolved display state for a Big Picture music-video queue card. */
data class QueueCardState(
    val kind: QueueCardKind,
    val videoId: String? = null,
)

/**
 * Pure music-video playback, synchronization, and failure-recovery contract shared with the PWA.
 * The native twin of `shared/utils/music-video.ts` and `desktop/Openfy.Core/MusicVideo.cs`.
 * Values are pinned by `tests/fixtures/music-video-contract.json`.
 */
object MusicVideoSync {
    /** Maximum number of retry attempts after a transient video load failure. */
    const val RETRIES = 5

    /** Backoff delays in milliseconds between consecutive video retry attempts. */
    val RETRY_DELAYS_MS: List<Int> = listOf(1000, 2000, 4000, 6000, 8000)

    /** Idle delay in milliseconds before floating video overlay controls hide. */
    const val HIDE_CONTROLS_MS = 3000

    /** Lead offset in seconds applied when seeking the video to align with playing audio. */
    const val SEEK_LEAD_SECONDS = 0.15

    /** Timeout in milliseconds waiting for the initial video frame on first load. */
    const val FIRST_FRAME_TIMEOUT_MS = 8000

    /** Timeout in milliseconds waiting for the first video frame during a retry. */
    const val RETRY_FRAME_TIMEOUT_MS = 4000

    /** Maximum playback position in seconds at which a late-resolved clip may switch audio. */
    const val LATE_SWITCH_SECONDS = 5.0

    private const val DRIFT_NONE_THRESHOLD_SECONDS = 0.08
    private const val DRIFT_NUDGE_MAX_SECONDS = 0.4
    private const val DRIFT_FAST_RATE = 1.03
    private const val DRIFT_SLOW_RATE = 0.97

    private fun clamp(value: Double, min: Double, max: Double): Double =
        minOf(maxOf(value, min), max)

    /** Maps a playback position (in seconds) between audio and video durations, keeping it inside target bounds. */
    fun mapPosition(position: Double, fromDuration: Double?, toDuration: Double?): Double {
        val safePosition = if (position.isFinite()) position else 0.0
        if (fromDuration == null || fromDuration.isNaN() || fromDuration <= 0.0 ||
            toDuration == null || toDuration.isNaN() || toDuration <= 0.0
        ) {
            val upper = if (toDuration != null && toDuration != 0.0 && !toDuration.isNaN()) {
                toDuration - 1.0
            } else {
                safePosition
            }
            return clamp(safePosition, 0.0, maxOf(0.0, upper))
        }
        return clamp(
            safePosition / fromDuration * toDuration,
            0.0,
            maxOf(0.0, toDuration - 1.0),
        )
    }

    /** Decides how to keep the video aligned with the audio clock (times in seconds). */
    fun drift(audioTime: Double, videoTime: Double): VideoDrift {
        val delta = audioTime - videoTime
        val size = abs(delta)
        if (size < DRIFT_NONE_THRESHOLD_SECONDS) return VideoDrift.None
        if (size <= DRIFT_NUDGE_MAX_SECONDS) {
            return VideoDrift.Nudge(if (delta > 0.0) DRIFT_FAST_RATE else DRIFT_SLOW_RATE)
        }
        return VideoDrift.Seek(audioTime)
    }

    /** Returns `true` only for official music videos (`"OMV"`); UGC, ATV, and unknown types return `false`. */
    fun isSelfVideo(videoType: String?): Boolean = videoType == "OMV"

    /** Returns `true` when a late-resolved clip may still switch the audible stream near the start. */
    fun shouldLateSwitch(position: Double): Boolean = position < LATE_SWITCH_SECONDS

    /** Floating controls hide only while playing in overlay, idle, and with the queue closed. */
    fun controlsHidden(overlay: Boolean, idle: Boolean, playing: Boolean, queueOpen: Boolean): Boolean =
        overlay && idle && playing && !queueOpen

    /**
     * Computes the fallback audio target after a definitive video failure, or `null` when the audio
     * is already the song's own stream.
     */
    fun failureRecovery(
        songVideoId: String,
        songDuration: Double?,
        audibleVideoId: String,
        audibleDuration: Double?,
        position: Double,
    ): VideoFailureRecovery? {
        if (audibleVideoId == songVideoId) return null
        return VideoFailureRecovery(
            videoId = songVideoId,
            position = mapPosition(position, audibleDuration, songDuration),
        )
    }

    /** Returns [match] unless it is `null` or its video ID failed earlier this session. */
    fun <T : Any> usableMatch(
        match: T?,
        failedVideoIds: Set<String>,
        videoIdOf: (T) -> String?,
    ): T? {
        if (match == null) return null
        val id = videoIdOf(match) ?: return match
        return if (id in failedVideoIds) null else match
    }

    /** Convenience overload for [MusicVideoMatch]. */
    fun usableMatch(match: MusicVideoMatch?, failedVideoIds: Set<String>): MusicVideoMatch? =
        usableMatch(match, failedVideoIds) { it.videoId }

    /** Metered networks need the user's remembered consent; Data Saver always blocks the clip. */
    fun access(network: VideoNetwork, consent: Boolean): VideoAccess = when (network) {
        VideoNetwork.Saver -> VideoAccess.Blocked
        VideoNetwork.Metered -> if (consent) VideoAccess.Stream else VideoAccess.Consent
        VideoNetwork.Unmetered -> VideoAccess.Stream
    }

    fun quality(network: VideoNetwork): Int = if (network == VideoNetwork.Unmetered) 1080 else 360

    /**
     * Evaluates the display state of a Big Picture video-queue card according to the shared
     * `queueCard` contract in `tests/fixtures/music-video-contract.json`.
     * [artworkIsVideoThumbnail] is retained for contract compatibility and does not classify a
     * card as video on its own.
     */
    @Suppress("UNUSED_PARAMETER")
    fun queueCardState(
        source: String?,
        videoType: String?,
        songVideoId: String?,
        artworkIsVideoThumbnail: Boolean,
        resolved: Boolean,
        matchVideoId: String?,
        failedVideoIds: Set<String>,
    ): QueueCardState {
        if (source != "youtube") {
            return QueueCardState(QueueCardKind.Audio, null)
        }
        if (!matchVideoId.isNullOrBlank() && matchVideoId !in failedVideoIds) {
            return QueueCardState(QueueCardKind.Video, matchVideoId)
        }
        if (isSelfVideo(videoType) && !songVideoId.isNullOrBlank() && songVideoId !in failedVideoIds) {
            return QueueCardState(QueueCardKind.Video, songVideoId)
        }
        if (!resolved) {
            return QueueCardState(QueueCardKind.Pending, null)
        }
        return QueueCardState(QueueCardKind.Audio, null)
    }
}
