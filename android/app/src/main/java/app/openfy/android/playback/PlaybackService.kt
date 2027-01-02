package app.openfy.android.playback

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import android.view.TextureView
import androidx.core.content.ContextCompat
import androidx.datastore.core.handlers.ReplaceFileCorruptionHandler
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.emptyPreferences
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.datastore.preferences.preferencesDataStore
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.FlagSet
import androidx.media3.common.ForwardingPlayer
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.PlaybackException
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.Player
import androidx.media3.common.Timeline
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.cache.ContentMetadata
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.source.MediaSource
import androidx.media3.exoplayer.source.ProgressiveMediaSource
import androidx.media3.exoplayer.source.ShuffleOrder
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaLibraryService
import androidx.media3.session.MediaLibraryService.MediaLibrarySession
import androidx.media3.session.SessionCommand
import androidx.media3.session.SessionError
import androidx.media3.session.SessionResult
import androidx.room.withTransaction
import app.openfy.android.MainActivity
import app.openfy.android.NextRoundSong
import app.openfy.android.OpenfyApplication
import app.openfy.android.data.DiagnosticsLog
import app.openfy.android.data.LibraryDao
import app.openfy.android.data.ListeningRow
import app.openfy.android.data.ListeningSessionRow
import app.openfy.android.data.RecentContext
import app.openfy.android.data.Song
import app.openfy.android.data.SyncMeta
import app.openfy.android.data.toMixAnalysis
import app.openfy.android.preferences
import app.openfy.android.sync.TelemetryCodec
import app.openfy.android.sync.TelemetrySync
import com.google.common.util.concurrent.ListenableFuture
import com.google.common.util.concurrent.SettableFuture
import app.openfy.android.lyrics.hasInternetConnection
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put
import java.io.File
import java.io.IOException
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArraySet
import kotlin.math.abs

@androidx.annotation.OptIn(UnstableApi::class)
internal fun deckMediaSources(data: DataSource.Factory): MediaSource.Factory {
    val policy = AudioLoadPolicy()
    val defaults = DefaultMediaSourceFactory(data).setLoadErrorHandlingPolicy(policy)
    // Media3's default 1 MiB check comes just after our first HTTP range. Check the
    // buffered duration sooner so a short listen doesn't already need the next range.
    val audio = ProgressiveMediaSource.Factory(data)
        .setLoadErrorHandlingPolicy(policy)
        .setContinueLoadingCheckIntervalBytes(64 * 1024)
    return object : MediaSource.Factory by defaults {
        override fun createMediaSource(mediaItem: MediaItem): MediaSource {
            val uri = mediaItem.localConfiguration?.uri
            val factory = if (uri?.scheme == "openfy" && uri.host == "youtube") audio else defaults
            return factory.createMediaSource(mediaItem)
        }
    }
}

internal fun Player.togglePlayPause() {
    if (isPlaying || (playWhenReady && playbackState == Player.STATE_BUFFERING)) {
        pause()
    } else {
        if (playbackState == Player.STATE_ENDED) seekToDefaultPosition()
        prepare()
        play()
    }
}

/**
 * In-process bridge implemented by [PlaybackService] and exposed on [OpenfyApplication.playbackCommands]
 * so the UI/ViewModel can drive 3-state Shuffle (`Off -> Shuffle -> Smart`) and queue replacement directly.
 */
interface PlaybackCommandBridge {
    /** Keep in-app transport and queue replacement ordered on the service's main looper. */
    @androidx.annotation.MainThread fun pausePlayback()
    @androidx.annotation.MainThread fun togglePlayback()
    @androidx.annotation.MainThread fun playFromSearch(query: String)
    @androidx.annotation.MainThread fun retryBlockedAudio(mediaId: String, url: String)

    /** Cycles shuffle mode: `Off -> Shuffle -> Smart -> Off`, reordering pending items on the active deck. */
    fun cycleShuffle()

    /** Applies an explicit [ShuffleMode], physically updating pending items after the current index. */
    fun setShuffleMode(mode: ShuffleMode)

    /**
     * Replaces the active queue with [items] and starts playback.
     * Passing `startIndex < 0` with `shuffled = true` shuffles the entire list (matching collection "Aleatorio");
     * otherwise starts at [startIndex] and orders pending items when [shuffled] is true.
     */
    fun playQueue(items: List<MediaItem>, startIndex: Int, shuffled: Boolean = false)

    /** Replaces the active queue with [items] starting at [startIndex] under an explicit [mode]. */
    fun playQueue(items: List<MediaItem>, startIndex: Int, mode: ShuffleMode)

    /** Repeat-all: plays the song [queueId] of the next round, adopting that round as the queue first. */
    fun playFromNextRound(queueId: String) {}

    /** Toggles Music Video mode for the current session without altering saved transition preferences. */
    fun setVideoMode(enabled: Boolean) {}

    /** Toggles Music Video synchronized-lyric captions for the current session. */
    fun setVideoCaptions(enabled: Boolean) {}

    /** Enables Music Video mode and starts playing [items] at [startIndex]. */
    fun playVideoQueue(items: List<MediaItem>, startIndex: Int, shuffled: Boolean = false) {
        setVideoMode(true)
        playQueue(items, startIndex, shuffled)
    }

    /** Binds the UI [TextureView] to the service-owned [MusicVideoController]. */
    fun attachVideoTexture(textureView: TextureView) {}

    /** Unbinds a previously attached [TextureView] (safe across Activity rotation; call on `onDispose`/`onDestroy`). */
    fun detachVideoTexture(textureView: TextureView) {}

    /** Informs whether the expanded video surface is currently visible (e.g. collapsed mini-player = false). */
    fun setVideoSurfaceVisible(visible: Boolean) {}

    /** Marks the UI as returning to foreground (`onStart`) so video playback can resume synced. */
    fun onVideoUiStart() {}

    /**
     * Marks the UI as leaving to background/Home (`onStop`), releasing the video source and [TextureView] reference immediately.
     * The UI must re-bind via [attachVideoTexture] when returning to foreground.
     */
    fun onVideoUiStop() {}

    /** Requests music-video match resolution for [song] (e.g. when opening the expanded player). */
    fun resolveCurrentVideo(song: Song) {}

    /** Service-owned video controller exposing `videoReady`, `videoSize`, and `activeVideoId` state flows. */
    val videoController: MusicVideoController?
        get() = null
}

internal data class PendingListening(
    val songId: String,
    val day: String,
    var listenedMs: Long,
    var plays: Int,
    var lastPlayedAt: Long,
)

internal data class PendingSessionSnapshot(
    val id: String,
    val songId: String,
    val sequence: Int,
    val startedAt: Long,
    val updatedAt: Long,
    val durationMs: Long?,
    val listenedMs: Long,
    val days: Map<String, Long>,
    val qualifiedAt: Long?,
    val contextJson: String?,
    val fallbackTitle: String?,
    val fallbackArtist: String?,
    val fallbackAlbum: String?,
    val fallbackArtwork: String?,
)

internal class ActiveSessionTracker(
    val id: String = UUID.randomUUID().toString(),
    val songId: String,
    private val contextJson: String?,
    private val fallbackTitle: String?,
    private val fallbackArtist: String?,
    private val fallbackAlbum: String?,
    private val fallbackArtwork: String?,
) {
    private var startedAt: Long = 0L
    private var updatedAt: Long = 0L
    private var durationMs: Long? = null
    private val days = LinkedHashMap<String, Long>()
    private var listenedMs: Long = 0L
    private var qualifiedAt: Long? = null
    private var sequence: Int = 0
    var dirty: Boolean = false
        private set

    fun record(
        sampledDays: Map<String, Long>,
        counted: Boolean,
        at: Long,
        rawDurationMs: Long,
    ) {
        val sampleMs = sampledDays.values.sum()
        if (sampleMs <= 0L && !counted) return
        if (sampleMs > 0L) {
            if (startedAt == 0L) {
                startedAt = (at - sampleMs).coerceAtMost(at)
            }
            updatedAt = maxOf(updatedAt, startedAt, at)
            sampledDays.forEach { (day, amount) ->
                if (amount > 0L) {
                    days[day] = (days[day] ?: 0L) + amount
                }
            }
            listenedMs = days.values.sum()
            // Keep the wire invariant listenedMs <= updatedAt - startedAt + 1000 even if the wall clock stepped back.
            updatedAt = maxOf(updatedAt, startedAt + listenedMs - 1_000L)
        }
        val candidateDuration = rawDurationMs.takeIf { it in 1L..86_400_000L }
        if (candidateDuration != null && (qualifiedAt == null || listenedMs.toDouble() >= candidateDuration * 0.9)) {
            durationMs = candidateDuration
        }
        if (counted && qualifiedAt == null && listenedMs > 0L) {
            val effectiveDuration = durationMs ?: candidateDuration
            if (effectiveDuration != null && listenedMs.toDouble() >= effectiveDuration * 0.9) {
                durationMs = effectiveDuration
                if (startedAt == 0L) startedAt = at
                updatedAt = maxOf(updatedAt, startedAt, at)
                qualifiedAt = at.coerceIn(startedAt, updatedAt)
            }
        }
        if (listenedMs > 0L) {
            dirty = true
        }
    }

    fun drainSnapshot(): PendingSessionSnapshot? {
        if (!dirty || listenedMs <= 0L || startedAt <= 0L) return null
        dirty = false
        sequence += 1
        return PendingSessionSnapshot(
            id = id,
            songId = songId,
            sequence = sequence,
            startedAt = startedAt,
            updatedAt = maxOf(startedAt, updatedAt),
            durationMs = durationMs,
            listenedMs = listenedMs,
            days = LinkedHashMap(days),
            qualifiedAt = qualifiedAt,
            contextJson = contextJson,
            fallbackTitle = fallbackTitle,
            fallbackArtist = fallbackArtist,
            fallbackAlbum = fallbackAlbum,
            fallbackArtwork = fallbackArtwork,
        )
    }
}

internal class ListeningBatcher {
    val pending = mutableMapOf<String, PendingListening>()
    val pendingSessions = linkedMapOf<String, PendingSessionSnapshot>()
    var recent: RecentContext? = null
        private set
    var lastFlushAt = 0L

    val isEmpty: Boolean get() = pending.isEmpty() && pendingSessions.isEmpty() && recent == null

    fun accumulate(days: Map<String, Long>, songId: String, counted: Boolean, at: Long, recentContext: RecentContext?) {
        days.forEach { (day, amount) ->
            val key = "$day:$songId"
            val cur = pending.getOrPut(key) { PendingListening(songId, day, 0L, 0, at) }
            cur.listenedMs += amount
            if (counted && day == days.keys.last()) cur.plays += 1
            cur.lastPlayedAt = at
        }
        if (recentContext != null) recent = recentContext
    }

    fun stageSession(snapshot: PendingSessionSnapshot) {
        val existing = pendingSessions[snapshot.id]
        if (existing == null || snapshot.sequence >= existing.sequence) {
            pendingSessions[snapshot.id] = snapshot
        }
    }

    fun shouldFlush(counted: Boolean, nowMonotonic: Long, force: Boolean = false): Boolean {
        if (isEmpty) return false
        return force || counted || ((pending.isNotEmpty() || pendingSessions.isNotEmpty()) && nowMonotonic - lastFlushAt >= 15_000L)
    }

    fun drain(nowMonotonic: Long): Triple<Map<String, PendingListening>, RecentContext?, List<PendingSessionSnapshot>> {
        val drained = HashMap(pending)
        val drainedRecent = recent
        val drainedSessions = pendingSessions.values.toList()
        pending.clear()
        pendingSessions.clear()
        recent = null
        lastFlushAt = nowMonotonic
        return Triple(drained, drainedRecent, drainedSessions)
    }

    fun restore(
        flushed: Map<String, PendingListening>,
        flushedRecent: RecentContext?,
        flushedSessions: List<PendingSessionSnapshot> = emptyList(),
    ) {
        flushed.forEach { (key, p) ->
            val cur = pending[key]
            if (cur == null) {
                pending[key] = p
            } else {
                cur.listenedMs += p.listenedMs
                cur.plays += p.plays
                cur.lastPlayedAt = maxOf(cur.lastPlayedAt, p.lastPlayedAt)
            }
        }
        flushedSessions.forEach { snap ->
            val cur = pendingSessions[snap.id]
            if (cur == null || snap.sequence >= cur.sequence) {
                pendingSessions[snap.id] = snap
            }
        }
        if (flushedRecent != null && recent == null) {
            recent = flushedRecent
        }
    }
}

// Never rewrite the queue or invalidate UI preference collectors just to advance the clock.
private val Context.playbackProgress by preferencesDataStore(
    "openfy-progress", corruptionHandler = ReplaceFileCorruptionHandler { emptyPreferences() }
)
private val progressKey = stringPreferencesKey("progress")

internal fun restoredPosition(snapshotId: String?, saved: Long, progress: String?): Long {
    if (snapshotId.isNullOrBlank() || progress == null || !progress.startsWith("$snapshotId:")) return saved
    return progress.substring(snapshotId.length + 1).toLongOrNull()?.takeIf { it >= 0L } ?: saved
}

internal data class QueueSnapshotState(
    val count: Int,
    val index: Int,
    val position: Long,
    val repeat: Int,
    val shuffle: Boolean,
    val queueIds: List<String>,
    val contexts: List<String?>,
    val shuffleMode: String = "off",
    val originalQueue: List<String> = emptyList(),
    val queueInstanceIds: List<String> = emptyList(),
    val originalOrder: List<String> = emptyList(),
) {
    fun isIdentical(other: QueueSnapshotState): Boolean =
        count == other.count && index == other.index && position == other.position &&
            repeat == other.repeat && shuffle == other.shuffle &&
            shuffleMode == other.shuffleMode &&
            queueIds == other.queueIds && contexts == other.contexts &&
            originalQueue == other.originalQueue &&
            queueInstanceIds == other.queueInstanceIds &&
            originalOrder == other.originalOrder

    fun hasSameQueueAndContexts(other: QueueSnapshotState): Boolean =
        count == other.count && queueIds == other.queueIds && contexts == other.contexts

    fun encode(id: String): String = buildJsonObject {
        put("version", 3)
        put("snapshotId", id)
        put("queue", JsonArray(queueIds.map { JsonPrimitive(it) }))
        put("queueIds", JsonArray(queueInstanceIds.map { JsonPrimitive(it) }))
        put("originalQueue", JsonArray(originalQueue.map { JsonPrimitive(it) }))
        put("originalOrder", JsonArray(originalOrder.map { JsonPrimitive(it) }))
        put("index", index)
        put("position", position)
        put("repeat", repeat)
        put("shuffle", shuffle)
        put("shuffleMode", shuffleMode)
        put("contexts", JsonArray(contexts.map { raw ->
            runCatching { Json.parseToJsonElement(raw ?: "{}") }.getOrDefault(JsonObject(emptyMap()))
        }))
    }.toString()
}

@androidx.annotation.OptIn(UnstableApi::class)
class PlaybackService : MediaLibraryService() {
    private val app get() = application as OpenfyApplication
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    // The checkpoint and transition loops sleep until a player event or a settings change when there is nothing to do.
    private val checkpointWake = Channel<Unit>(Channel.CONFLATED)
    private val monitorWake = Channel<Unit>(Channel.CONFLATED)
    private val wakeModeJobs = HashMap<ExoPlayer, Job>()
    private val recovery = QueueRecovery()
    private var pendingRecovery: Job? = null
    private var confirmPlayback: Job? = null

    private fun cancelRecovery() {
        pendingRecovery?.cancel()
        pendingRecovery = null
        confirmPlayback?.cancel()
        confirmPlayback = null
        app.recoveryNotice.value = null
        app.audioLoginRequirement = null
    }

    private fun confirmRecovery(deck: ExoPlayer) {
        confirmPlayback?.cancel()
        if (!deck.isPlaying || !recovery.needsConfirmation) return
        confirmPlayback = scope.launch {
            delay(QueueRecovery.CONFIRM_MS)
            if (activeDeck === deck && deck.isPlaying) recovery.confirmed()
        }
    }

    private fun recoveryTarget(deck: ExoPlayer) = recovery.nextIndex(
        deck.currentMediaItemIndex, deck.mediaItemCount, deck.repeatMode == Player.REPEAT_MODE_ONE,
    ) { deck.getMediaItemAt(it).mediaId }

    private fun recoverAudio(deck: ExoPlayer, error: PlaybackException) {
        cancelRecovery()
        val item = deck.currentMediaItem ?: return
        val id = item.mediaId
        app.playbackFailure = id to error
        if (!id.startsWith("youtube:")) return
        val failure = terminalAudioFailure(error)
        val decision = when {
            failure?.isTrackRestriction() == true -> recovery.restricted(id,
                deck.playWhenReady && recoveryTarget(deck) != null && !SleepTimer.shouldPauseInsteadOfAdvance(SleepTimerStore.state.value))
            failure != null -> {
                if (failure.availability == "LOGIN_REQUIRED" || failure.accessReason == "HUMAN_CHECK") {
                    app.audioLoginRequirement = AudioLoginRequirement(id, failure.accessReason,
                        item.localConfiguration?.uri?.lastPathSegment)
                }
                null
            }
            isAudioTransportError(error) -> recovery.transport(id,
                hasInternetConnection(this))
            else -> return
        }
        app.recoveryNotice.value = decision
        val delayMs = when (decision?.action) {
            RecoveryAction.Skip -> QueueRecovery.SKIP_DELAY_MS
            RecoveryAction.Retry -> QueueRecovery.RETRY_DELAYS_MS[decision.number - 1]
            else -> 0L
        }
        pendingRecovery = scope.launch {
            // Wait for the player to finish dispatching its fatal error before mutating the queue.
            kotlinx.coroutines.yield()
            delay(delayMs)
            if (activeDeck !== deck || deck.playerError !== error ||
                deck.currentMediaItem?.let(::queueIdOf) != queueIdOf(item)) return@launch
            if (delayMs == 0L || !deck.playWhenReady) {
                if (delayMs > 0L) app.recoveryNotice.value = null
                onPlayerSetPlayWhenReady(deck, false)
                return@launch
            }
            if (decision?.action == RecoveryAction.Skip) {
                val next = recoveryTarget(deck)
                if (next == null || SleepTimer.shouldPauseInsteadOfAdvance(SleepTimerStore.state.value)) {
                    app.recoveryNotice.value = decision.copy(action = RecoveryAction.End)
                    onPlayerSetPlayWhenReady(deck, false)
                    return@launch
                }
                cancelTransitionAndPreload()
                deck.seekToDefaultPosition(next)
            }
            deck.prepare()
        }
    }

    private lateinit var deckA: ExoPlayer
    private lateinit var deckB: ExoPlayer
    private lateinit var deckAEffects: EffectsController
    private lateinit var deckBEffects: EffectsController
    private lateinit var sessionPlayerA: DeckSessionPlayer
    private lateinit var sessionPlayerB: DeckSessionPlayer

    private lateinit var activeDeck: ExoPlayer
    private lateinit var standbyDeck: ExoPlayer
    private lateinit var activeEffects: EffectsController
    private lateinit var standbyEffects: EffectsController
    private lateinit var activeSessionPlayer: DeckSessionPlayer
    private lateinit var standbySessionPlayer: DeckSessionPlayer

    private var fadingOutDeck: ExoPlayer? = null
    private var fadingOutEffects: EffectsController? = null
    private var isTransitionActive = false
        set(value) { field = value; updatePace() }
    private var transitionEndElapsedMs = 0L
    private var suppressActiveCallbacks = false

    private var session: MediaLibrarySession? = null
    private val notificationRepeat = MutableStateFlow(Player.REPEAT_MODE_OFF)
    private var restore: Job? = null
    private var shuffleJob: Job? = null
    private var speedRampJob: Job? = null
    private var transitionCompletionJob: Job? = null
    private var videoTrackJob: Job? = null
    private var videoModeJob: Job? = null
    private var suppressVideoModeHandler = false
    private var musicVideoController: MusicVideoController? = null
    private val videoStart = VideoStartGate(scope)

    private fun startSelectedRecording(item: MediaItem) {
        val deck = activeDeck
        val videoId = audibleVideoIdOfItem(item)
        val song = songCache[item.mediaId]
        if (!uiInForeground || !VideoModeStore.videoMode.value || VideoModeStore.access.value != VideoAccess.Stream || videoId == null ||
            VideoModeStore.isKnownFailed(videoId) ||
            (videoId == item.mediaId.removePrefix("youtube:") && !MusicVideoSync.isSelfVideo(VideoModeStore.videoTypeOf(song)))) {
            deck.play()
            return
        }
        if (deck.playWhenReady) deck.pause()
        val key = queueIdOf(item)
        videoStart.arm(videoId) {
            val current = deck.currentMediaItem
            if (activeDeck === deck && current != null && queueIdOf(current) == key &&
                audibleVideoIdOfItem(current) == videoId && deck.playerError == null) {
                deck.play()
                musicVideoController?.syncNow()
            }
        }
        updateVideoStart()
    }

    private fun updateVideoStart() {
        if (videoStart.pending) {
            videoStart.update(activeDeck.playbackState == Player.STATE_READY, musicVideoController?.preparedVideoId)
        }
    }
    @Volatile private var uiInForeground = false
    @Volatile private var currentAudibleVideoIdSnapshot: String? = null

    private var listening = ListeningClock()
    private val batcher = ListeningBatcher()
    private val flushMutex = Mutex()
    private var activeSession: ActiveSessionTracker? = null
    private var songId: String? = null
    private var lastDuration = 0L
    private var recordedRecent = false
    private var playbackContext = ""
    private var lastSnapshot: QueueSnapshotState? = null
    private var queueRevision = 0L
    private var persistedRevision = -1L
    private var snapshotId: String? = null
    private val persistMutex = Mutex()

    // 3-state shuffle & original queue tracking
    private var originalQueueIds: MutableList<String> = mutableListOf()
    private val originalSongByQueueId = HashMap<String, String>()
    private var cachedNextRound: List<MediaItem>? = null
    private var trackedIndex = C.INDEX_UNSET
    private var trackedQueueSnapshot: List<MediaItem> = emptyList()

    // In-memory Song + MixAnalysis cache (populated asynchronously off Main)
    private val songCache = ConcurrentHashMap<String, Song>()
    private val analysisCache = ConcurrentHashMap<String, TrackMixAnalysis>()
    private val fetchedSongIds = ConcurrentHashMap.newKeySet<String>()
    // Current streaming song first, then the next one, one at a time; results live in analysisCache for this session.
    private var streamMixJob: Job? = null
    private var streamMixId: String? = null
    private val failedStreamMix = HashSet<String>()
    private val endingListener = EndingListener()
    /** How late a deck starts after play(): learned from every beatmatch on this device. */
    private var startLeadSec = 0.025
    @Volatile private var mixAnalyzeOnCellular = false
    private val warmingSongIds = ConcurrentHashMap.newKeySet<String>()

    // Preload state on standbyDeck
    private data class PreloadTarget(
        val mediaId: String,
        val queueId: String,
        val targetIndex: Int,
        val startsNewRound: Boolean,
        val key: String,
        val roundSnapshot: List<MediaItem>? = null,
    )
    private var preloadedTarget: PreloadTarget? = null
        set(value) { field = value; updatePace() }
    private var preloadedPlan: TransitionPlan? = null
    private var failedPreloadKey: String? = null

    // Process-wide AudioFocus & BecomingNoisy handling (decks never handle AudioFocus individually)
    private val audioManager by lazy { getSystemService(AudioManager::class.java) }
    private var focusRequest: AudioFocusRequest? = null
    private var hasAudioFocus = false
    private var resumeOnFocusGain = false
    private var ducked = false
    private var sleepGain = 1f
    private var noisyReceiverRegistered = false

    private val becomingNoisyReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (intent?.action == AudioManager.ACTION_AUDIO_BECOMING_NOISY) {
                resumeOnFocusGain = false
                cancelTransitionAndPreload()
                videoStart.cancel()
                activeDeck.playWhenReady = false
                standbyDeck.playWhenReady = false
                abandonAudioFocus()
            }
        }
    }

    private val audioFocusListener = AudioManager.OnAudioFocusChangeListener { change ->
        when (change) {
            AudioManager.AUDIOFOCUS_GAIN -> {
                hasAudioFocus = true
                if (ducked) {
                    ducked = false
                    activeDeck.volume = sleepGain
                    fadingOutDeck?.volume = 1f
                }
                if (resumeOnFocusGain) {
                    resumeOnFocusGain = false
                    activeDeck.playWhenReady = true
                    activeDeck.play()
                }
            }
            AudioManager.AUDIOFOCUS_LOSS -> {
                hasAudioFocus = false
                resumeOnFocusGain = false
                ducked = false
                cancelTransitionAndPreload()
                videoStart.cancel()
                activeDeck.playWhenReady = false
                standbyDeck.playWhenReady = false
                activeDeck.volume = 1f
                abandonAudioFocus()
            }
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT -> {
                hasAudioFocus = false
                resumeOnFocusGain = videoStart.pending || activeDeck.playWhenReady || activeDeck.isPlaying
                cancelTransitionAndPreload()
                videoStart.cancel()
                activeDeck.playWhenReady = false
                standbyDeck.playWhenReady = false
            }
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK -> {
                ducked = true
                activeDeck.volume = SleepTimer.focusGain(ducked, sleepGain)
                fadingOutDeck?.volume = 0.2f
            }
        }
    }

    internal val currentShuffleEnabled: Boolean
        get() = app.shuffleMode.value != ShuffleMode.Off

    private val playbackBridge = object : PlaybackCommandBridge {
        override fun pausePlayback() = activeSessionPlayer.pause()

        override fun togglePlayback() {
            activeSessionPlayer.togglePlayPause()
        }

        override fun retryBlockedAudio(mediaId: String, url: String) {
            // Validate and consume the failed request on the same looper as queue replacement.
            // A delayed tab result or a double tap must not restart a different song.
            if (activeDeck.playerError == null || activeDeck.currentMediaItem?.mediaId != mediaId ||
                app.audioLoginRequirement?.verificationUrlFor(mediaId) != url) return
            cancelRecovery()
            activeSessionPlayer.prepare()
            activeSessionPlayer.play()
        }

        override fun cycleShuffle() {
            scope.launch {
                restore?.join()
                applyShuffleMode(nextShuffleMode(app.shuffleMode.value))
            }
        }

        override fun setShuffleMode(mode: ShuffleMode) {
            scope.launch {
                restore?.join()
                applyShuffleMode(mode)
            }
        }

        override fun playFromNextRound(queueId: String) {
            scope.launch {
                restore?.join()
                playFromNextRoundInternal(queueId)
            }
        }

        private fun launchQueue(
            items: List<MediaItem>,
            startIndex: Int,
            shuffled: Boolean,
            videoMode: Boolean,
        ) {
            scope.launch {
                restore?.cancel()
                setVideoModeForNewQueue(enabled = videoMode, items = items)
                val mode = if (shuffled) {
                    if (app.shuffleMode.value == ShuffleMode.Smart) ShuffleMode.Smart else ShuffleMode.Shuffle
                } else {
                    ShuffleMode.Off
                }
                val fullShuffle = shuffled && startIndex < 0
                playQueueInternal(items, startIndex, mode, fullShuffle)
            }
        }

        override fun playFromSearch(query: String) {
            val token = session?.platformToken ?: return
            android.media.session.MediaController(this@PlaybackService, token)
                .transportControls.playFromSearch(query, null)
        }

        override fun playQueue(items: List<MediaItem>, startIndex: Int, shuffled: Boolean) {
            launchQueue(items, startIndex, shuffled, videoMode = false)
        }

        override fun playQueue(items: List<MediaItem>, startIndex: Int, mode: ShuffleMode) {
            scope.launch {
                restore?.cancel()
                setVideoModeForNewQueue(enabled = false, items = items)
                val fullShuffle = mode != ShuffleMode.Off && startIndex < 0
                playQueueInternal(items, startIndex, mode, fullShuffle)
            }
        }

        override fun setVideoMode(enabled: Boolean) {
            if (enabled) uiInForeground = true
            VideoModeStore.setVideoMode(enabled)
        }

        override fun setVideoCaptions(enabled: Boolean) {
            VideoModeStore.setVideoCaptions(enabled)
        }

        override fun playVideoQueue(items: List<MediaItem>, startIndex: Int, shuffled: Boolean) {
            uiInForeground = true
            launchQueue(items, startIndex, shuffled, videoMode = true)
        }

        override fun attachVideoTexture(textureView: TextureView) {
            scope.launch {
                restore?.join()
                musicVideoController?.attach(textureView)
            }
        }

        override fun detachVideoTexture(textureView: TextureView) {
            scope.launch {
                musicVideoController?.detach(textureView)
            }
        }

        override fun setVideoSurfaceVisible(visible: Boolean) {
            scope.launch {
                if (!visible) videoStart.release()
                musicVideoController?.setSurfaceVisible(visible)
            }
        }

        override fun onVideoUiStart() {
            scope.launch {
                uiInForeground = true
                musicVideoController?.onUiStart()
            }
        }

        override fun onVideoUiStop() {
            scope.launch {
                uiInForeground = false
                videoStart.release()
                musicVideoController?.onUiStop()
            }
        }

        override fun resolveCurrentVideo(song: Song) {
            VideoModeStore.resolve(song)
        }

        override val videoController: MusicVideoController?
            get() = musicVideoController
    }

    private val videoDelegate = object : VideoPlaybackDelegate {
        override fun onVideoModeChanged(enabled: Boolean) {
            if (suppressVideoModeHandler) return
            videoModeJob?.cancel()
            videoModeJob = scope.launch {
                restore?.join()
                handleVideoModeChanged(enabled)
            }
        }

        override fun onVideoResolvedForActiveSong(videoId: String) {
            scope.launch {
                restore?.join()
                handleVideoResolved(videoId)
            }
        }

        override fun onVideoFailureSwitchBack(song: Song) {
            scope.launch {
                restore?.join()
                handleVideoFailureSwitchBack(song)
            }
        }

        override fun currentAudibleVideoId(): String? = currentAudibleVideoIdSnapshot
    }

    private class RestoredPlayback(
        val queue: List<MediaItem>,
        val originalQueueIds: List<String>,
        val index: Int,
        val position: Long,
        val repeat: Int,
        val shuffleMode: ShuffleMode,
    )

    override fun onCreate() {
        super.onCreate()

        deckAEffects = app.effects
        deckBEffects = EffectsController(app.effects.loudnessCache)
        app.effects.addLoudnessPeer(deckBEffects)

        val mediaAttrs = AudioAttributes.Builder()
            .setUsage(C.USAGE_MEDIA)
            .setContentType(C.AUDIO_CONTENT_TYPE_MUSIC)
            .build()

        deckA = buildDeckPlayer(deckAEffects, mediaAttrs)
        deckB = buildDeckPlayer(deckBEffects, mediaAttrs)
        sessionPlayerA = DeckSessionPlayer(this, deckA)
        sessionPlayerB = DeckSessionPlayer(this, deckB)

        activeDeck = deckA
        applySleepBoundary()
        activeEffects = deckAEffects
        SceneSpectrum.active = activeEffects.processor.spectrum
        activeSessionPlayer = sessionPlayerA
        standbyDeck = deckB
        standbyEffects = deckBEffects
        standbySessionPlayer = sessionPlayerB

        val platformAttrs = android.media.AudioAttributes.Builder()
            .setUsage(android.media.AudioAttributes.USAGE_MEDIA)
            .setContentType(android.media.AudioAttributes.CONTENT_TYPE_MUSIC)
            .build()
        focusRequest = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
            .setAudioAttributes(platformAttrs)
            .setAcceptsDelayedFocusGain(true)
            .setOnAudioFocusChangeListener(audioFocusListener, Handler(Looper.getMainLooper()))
            .build()

        ContextCompat.registerReceiver(
            this,
            becomingNoisyReceiver,
            IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY),
            ContextCompat.RECEIVER_NOT_EXPORTED,
        )
        noisyReceiverRegistered = true

        val activityIntent = android.app.PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java),
            android.app.PendingIntent.FLAG_IMMUTABLE or android.app.PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val callback =
            object : CarMediaLibrary(
                this@PlaybackService, app.database, scope, awaitRestore = { restore?.join() },
                onCarQueue = { items ->
                    setVideoModeForNewQueue(enabled = false, items = items)
                    app.shuffleMode.value = ShuffleMode.Off
                    activeSessionPlayer.notifyShuffleModeChanged(false)
                },
            ) {
                override fun onConnect(
                    session: MediaSession,
                    controller: MediaSession.ControllerInfo,
                ): MediaSession.ConnectionResult {
                    // Transport permission alone must not grant access to the entire library.
                    val browse = controller.uid == android.os.Process.myUid() ||
                        (controller.isPackageNameVerified && session.isAutoCompanionController(controller))
                    if (!browse && !controller.isTrusted) {
                        return MediaSession.ConnectionResult.reject()
                    }
                    val defaults = if (browse) MediaSession.ConnectionResult.DEFAULT_SESSION_AND_LIBRARY_COMMANDS
                        else MediaSession.ConnectionResult.DEFAULT_SESSION_COMMANDS
                    val commands = defaults.buildUpon()
                        .add(MediaControls.cycle)
                        .add(MediaControls.favorite)
                        .build()
                    return MediaSession.ConnectionResult.AcceptedResultBuilder(session)
                        .setAvailableSessionCommands(commands)
                        .build()
                }

                override fun onCustomCommand(
                    session: MediaSession,
                    controller: MediaSession.ControllerInfo,
                    customCommand: SessionCommand,
                    args: Bundle,
                ): ListenableFuture<SessionResult> {
                    val id = activeDeck.currentMediaItem?.mediaId
                    val result = SettableFuture.create<SessionResult>()
                    scope.launch {
                        val code = try {
                            when {
                                id == null -> SessionError.ERROR_INVALID_STATE
                                customCommand == MediaControls.cycle -> {
                                    val mode = NotificationMode.current(app.shuffleMode.value, activeDeck.repeatMode).next
                                    if (mode.shuffle != app.shuffleMode.value) applyShuffleMode(mode.shuffle)
                                    if (mode.repeat != activeDeck.repeatMode) onPlayerSetRepeatMode(activeDeck, mode.repeat)
                                    SessionResult.RESULT_SUCCESS
                                }
                                customCommand == MediaControls.favorite -> {
                                    val song = app.database.library().song(id)
                                    if (song == null) SessionError.ERROR_INVALID_STATE else {
                                        app.repository.favorite(song)
                                        SessionResult.RESULT_SUCCESS
                                    }
                                }
                                else -> SessionError.ERROR_NOT_SUPPORTED
                            }
                        } catch (error: CancellationException) {
                            throw error
                        } catch (error: Exception) {
                            Log.w(TAG, "Media command failed", error)
                            SessionError.ERROR_UNKNOWN
                        }
                        result.set(SessionResult(code))
                    }.invokeOnCompletion { if (it != null) result.cancel(false) }
                    return result
                }

                override fun onAddMediaItems(
                    session: MediaSession,
                    controller: MediaSession.ControllerInfo,
                    items: List<MediaItem>,
                ): ListenableFuture<List<MediaItem>> {
                    val future = SettableFuture.create<List<MediaItem>>()
                    scope.launch {
                        try {
                            restore?.join()
                            val resolved = withContext(Dispatchers.Default) {
                                val byId = items.map { it.mediaId }.distinct().chunked(500)
                                    .flatMap { app.database.library().songsByIds(it) }.associateBy { it.id }
                                // The query may return songs out of order. Preserve repeats and per-entry extras.
                                items.mapNotNull { requested ->
                                    byId[requested.mediaId]?.let { song ->
                                        val item = mediaItem(song)
                                        item.buildUpon().setMediaMetadata(
                                            item.mediaMetadata.buildUpon()
                                                .setExtras(requested.mediaMetadata.extras ?: item.mediaMetadata.extras)
                                                .build()
                                        ).build()
                                    }
                                }
                            }
                            future.set(resolved)
                        } catch (error: Throwable) {
                            future.setException(error)
                        }
                    }
                    return future
                }
            }
        session = MediaLibrarySession.Builder(this, activeSessionPlayer, callback)
            .setSessionActivity(activityIntent)
            .build()

        scope.launch {
            app.nowPlaying.map { it.songId }.distinctUntilChanged().collectLatest { id ->
                session?.setMediaButtonPreferences(emptyList())
                if (id == null) return@collectLatest
                combine(app.shuffleMode, notificationRepeat, app.database.library().observeFavorite(id)) {
                    shuffle, repeat, liked -> NotificationMode.current(shuffle, repeat) to liked
                }.distinctUntilChanged().collect { (mode, liked) ->
                    session?.setMediaButtonPreferences(MediaControls.buttons(this@PlaybackService, mode, liked))
                }
            }
        }

        deckA.addListener(DeckListener(deckA, deckAEffects))
        deckB.addListener(DeckListener(deckB, deckBEffects))

        VideoModeStore.bind(app, videoDelegate)
        musicVideoController = MusicVideoController(
            app = app,
            scope = scope,
            onVideoPrepared = ::updateVideoStart,
            clock = object : AudioDeckClock {
                override fun positionMs(): Long = activeDeck.currentPosition
                override fun durationMs(): Long = activeDeck.duration
                override fun isPlaying(): Boolean = activeDeck.isPlaying
                override fun playWhenReady(): Boolean = activeDeck.playWhenReady
                override fun isBuffering(): Boolean = activeDeck.playbackState == Player.STATE_BUFFERING
                override fun isReady(): Boolean = activeDeck.playbackState == Player.STATE_READY
                override fun speed(): Float = activeDeck.playbackParameters.speed
                override fun audibleVideoId(): String? = audibleVideoIdOfItem(activeDeck.currentMediaItem)
            },
            onForegroundChanged = { foreground ->
                uiInForeground = foreground
                if (foreground) {
                    scope.launch {
                        restore?.join()
                        syncVideoStoreForCurrentItem(resolveInForeground = true)
                    }
                }
            },
        ).also { it.start() }

        app.playbackCommands = playbackBridge
        updateMixesTransitions()

        scope.launch {
            app.effectsSettings.state.collect { settings ->
                deckAEffects.applySettings(settings)
                deckBEffects.applySettings(settings)
                if (settings.transitionMode == TransitionMode.Off) {
                    cancelTransitionAndPreload()
                    cancelStreamMix()
                }
                updateMixesTransitions()
            }
        }
        scope.launch { app.preferences.data.collect { mixAnalyzeOnCellular = it[MixAnalyzeOnCellularKey] == true } }

        scope.launch {
            app.mixAnalyzed.collect { (id, analysis) ->
                analysisCache[id] = analysis
                songCache[id]?.let { existing ->
                    songCache[id] = existing.copy(
                        bpm = analysis.bpm,
                        beatOffsetMs = analysis.beatOffsetMs,
                        camelot = analysis.camelot,
                        bpmConfidence = analysis.bpmConfidence,
                        keyConfidence = analysis.keyConfidence,
                        introEndMs = analysis.introEndMs,
                        outroStartMs = analysis.outroStartMs,
                        introPeakMs = analysis.introPeakMs,
                        outroFadeStartMs = analysis.outroFadeStartMs,
                        mixAnalyzedAt = analysis.analyzedAt,
                        introBpm = analysis.introBpm,
                        introDownbeatMs = analysis.introDownbeatMs,
                        introGridConfidence = analysis.introGridConfidence,
                        outroBpm = analysis.outroBpm,
                        outroDownbeatMs = analysis.outroDownbeatMs,
                        outroGridConfidence = analysis.outroGridConfidence,
                        audibleEndMs = analysis.audibleEndMs,
                        mixScanned = 1,
                    )
                }
                cachedNextRound = null
                publishNextRound()
            }
        }

        restore = scope.launch {
            val restored = withContext(Dispatchers.IO) {
                val saved = preferences.data.first()[SNAPSHOT] ?: return@withContext null
                runCatching {
                    val data = Json.parseToJsonElement(saved).jsonObject
                    val contextsArray = data["contexts"]?.jsonArray
                    val queueIdsArray = data["queueIds"]?.jsonArray
                    val rawQueue = data.getValue("queue").jsonArray
                    val songIds = rawQueue.map { it.jsonPrimitive.content }
                    val loadedSongs = songIds.distinct().chunked(500)
                        .flatMap { app.database.library().songsByIds(it) }.associateBy { it.id }
                    loadedSongs.values.forEach { song ->
                        songCache[song.id] = song
                        fetchedSongIds.add(song.id)
                        song.toMixAnalysis()?.let { analysisCache[song.id] = it }
                    }
                    val restoredItems = ArrayList<MediaItem>(rawQueue.size)
                    val seenQueueIds = HashSet<String>()
                    rawQueue.forEachIndexed { index, key ->
                        val song = loadedSongs[key.jsonPrimitive.content] ?: return@forEachIndexed
                        val contextObj = contextsArray?.getOrNull(index)?.takeIf { it is JsonObject }?.jsonObject
                        val savedQid = queueIdsArray?.getOrNull(index)?.jsonPrimitive?.contentOrNull
                        val qid = if (!savedQid.isNullOrBlank() && seenQueueIds.add(savedQid)) {
                            savedQid
                        } else {
                            UUID.randomUUID().toString().also { seenQueueIds.add(it) }
                        }
                        restoredItems.add(
                            mediaItem(
                                song,
                                contextOverrideJson = contextObj?.toString(),
                                queueId = qid,
                                allowCounterpart = false,
                            )
                        )
                    }
                    if (restoredItems.isEmpty()) return@withContext null

                    val validQids = restoredItems.mapTo(HashSet()) { queueIdOf(it) }
                    val savedOrder = data["originalOrder"]?.jsonArray
                        ?.mapNotNull { it.jsonPrimitive.contentOrNull }
                        ?.filter { it in validQids }
                        ?.distinct()
                        .orEmpty()
                    val origQueueIds = if (savedOrder.isNotEmpty()) {
                        (savedOrder + restoredItems.map { queueIdOf(it) }).distinct()
                    } else {
                        val savedOrigSongs = data["originalQueue"]?.jsonArray
                            ?.mapNotNull { it.jsonPrimitive.contentOrNull }
                            .orEmpty()
                        if (savedOrigSongs.size == restoredItems.size) {
                            mapOriginalSongIdsToQueueIds(savedOrigSongs, restoredItems)
                        } else {
                            restoredItems.map { queueIdOf(it) }
                        }
                    }

                    val mode = normalizeShuffleMode(
                        data["shuffleMode"]?.jsonPrimitive?.contentOrNull,
                        data["shuffle"]?.jsonPrimitive?.booleanOrNull == true,
                    )

                    val savedId = data["snapshotId"]?.jsonPrimitive?.contentOrNull
                    val progress = if (savedId == null) null else try {
                        playbackProgress.data.first()[progressKey]
                    } catch (_: IOException) { null }
                    RestoredPlayback(
                        queue = restoredItems,
                        originalQueueIds = origQueueIds,
                        index = (data["index"]?.jsonPrimitive?.intOrNull ?: 0).coerceIn(restoredItems.indices),
                        position = restoredPosition(savedId, data["position"]?.jsonPrimitive?.longOrNull ?: 0L, progress),
                        repeat = data["repeat"]?.jsonPrimitive?.intOrNull ?: Player.REPEAT_MODE_OFF,
                        shuffleMode = mode,
                    )
                }.getOrNull()
            }
            if (restored != null) {
                try {
                    originalQueueIds = restored.originalQueueIds.toMutableList()
                    syncOriginalSongMap(restored.queue)
                    app.shuffleMode.value = restored.shuffleMode
                    activeDeck.setMediaItems(restored.queue, restored.index, restored.position)
                    activeDeck.resetUnshuffledOrder()
                    activeDeck.repeatMode = restored.repeat
                    activeDeck.shuffleModeEnabled = false
                    activeDeck.playWhenReady = false
                    snapshotActiveQueue()
                    activeSessionPlayer.notifyShuffleModeChanged(restored.shuffleMode != ShuffleMode.Off)
                    warmSongsAsync(restored.queue.map { it.mediaId })
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Exception) {
                    activeDeck.clearMediaItems()
                    originalQueueIds.clear()
                    originalSongByQueueId.clear()
                    app.shuffleMode.value = ShuffleMode.Off
                    activeDeck.resetUnshuffledOrder()
                    activeSessionPlayer.notifyShuffleModeChanged(false)
                    withContext(Dispatchers.IO) {
                        try {
                            preferences.edit { it.remove(SNAPSHOT) }
                        } catch (ce: CancellationException) {
                            throw ce
                        } catch (_: Exception) {
                            // Ignore snapshot cleanup failure so startup can continue cleanly.
                        }
                    }
                    Log.w(TAG, "Failed to restore playback snapshot; cleared saved queue", e)
                }
            }
            publish()
            syncVideoStoreForCurrentItem(resolveInForeground = uiInForeground)
        }

        // Listening telemetry & snapshot persist loop
        scope.launch {
            restore?.join()
            var persistedAt = SystemClock.elapsedRealtime()
            while (isActive) {
                // Nothing advances while paused; a player event brings the next checkpoint.
                if (!activeDeck.isPlaying) withTimeoutOrNull(CHECKPOINT_IDLE_MS) { checkpointWake.receive() }
                delay(1000)
                recordListening()
                val now = SystemClock.elapsedRealtime()
                if (!activeDeck.isPlaying || now - persistedAt >= 5_000L) {
                    persist()
                    persistedAt = now
                }
            }
        }

        observeSleepTimer()

        // Dual-deck preload & AutoMix/Crossfade transition coordinator loop
        scope.launch {
            restore?.join()
            while (isActive) {
                val nextDelayMs = monitorTransition()
                if (nextDelayMs < MONITOR_IDLE_MS) delay(nextDelayMs)
                else withTimeoutOrNull(nextDelayMs) { monitorWake.receive() }
            }
        }
    }

    private var fadingTimer: SleepTimerState.At? = null

    private val sleepBlocksMixing: Boolean
        get() = fadingTimer != null || SleepTimer.shouldPauseInsteadOfAdvance(SleepTimerStore.state.value)

    private fun applySleepBoundary() {
        val atBoundary = SleepTimer.shouldPauseInsteadOfAdvance(SleepTimerStore.state.value)
        deckA.pauseAtEndOfMediaItems = atBoundary && activeDeck === deckA
        deckB.pauseAtEndOfMediaItems = atBoundary && activeDeck === deckB
    }

    private fun observeSleepTimer() {
        scope.launch {
            var countdown: Job? = null
            SleepTimerStore.state.collect { timer ->
                countdown?.cancel()
                val atBoundary = SleepTimer.shouldPauseInsteadOfAdvance(timer)
                if (atBoundary) cancelTransitionAndPreload()
                // Media3 stops before rendering the first sample of the following item.
                applySleepBoundary()
                updateMixesTransitions()
                countdown = if (timer is SleepTimerState.At) scope.launch {
                    while (true) {
                        val left = timer.remaining(System.currentTimeMillis())
                        if (left == 0L) break
                        delay(minOf(left, 1000L))
                    }
                    fadeToSleep(timer)
                } else null
            }
        }
    }

    private fun interruptSleepFade() {
        fadingTimer?.let { SleepTimerStore.finish(it) }
    }

    private suspend fun fadeToSleep(timer: SleepTimerState.At) {
        if (SleepTimerStore.state.value != timer) return
        cancelTransitionAndPreload()
        val deck = activeDeck
        if (!deck.playWhenReady) {
            onPlayerSetPlayWhenReady(deck, false)
            SleepTimerStore.finish(timer)
            return
        }
        fadingTimer = timer
        updateMixesTransitions()
        val startGain = if (ducked) 1f else deck.volume
        val streamVolume = audioManager?.getStreamVolume(AudioManager.STREAM_MUSIC)
        val start = SystemClock.elapsedRealtime()
        try {
            while (SleepTimerStore.state.value == timer) {
                // Hardware volume keys change STREAM_MUSIC independently of ExoPlayer.volume.
                if (audioManager?.getStreamVolume(AudioManager.STREAM_MUSIC) != streamVolume) {
                    interruptSleepFade()
                    break
                }
                val elapsed = SystemClock.elapsedRealtime() - start
                sleepGain = SleepTimer.fadeGain(elapsed, SleepTimer.FadeDurationMs, startGain)
                deck.volume = SleepTimer.focusGain(ducked, sleepGain)
                if (elapsed >= SleepTimer.FadeDurationMs) break
                delay(minOf(50L, SleepTimer.FadeDurationMs - elapsed))
            }
        } finally {
            fadingTimer = null
            // User actions and replacement timers already revoked this expiry.
            if (SleepTimerStore.finish(timer)) onPlayerSetPlayWhenReady(activeDeck, false)
            sleepGain = 1f
            deck.volume = SleepTimer.focusGain(ducked, startGain)
            updateMixesTransitions()
        }
    }

    private fun buildDeckPlayer(effects: EffectsController, attrs: AudioAttributes): ExoPlayer =
        ExoPlayer.Builder(this, EffectsRenderersFactory(this, effects))
            .setMediaSourceFactory(deckMediaSources(app.audioFactory))
            .setAudioAttributes(attrs, /* handleAudioFocus = */ false)
            .setHandleAudioBecomingNoisy(false)
            .setWakeMode(C.WAKE_MODE_NETWORK)
            // The playback loop runs when the AudioTrack needs data instead of every 10 ms: most of the cost of
            // listening with the screen off. Decks use the stock sink, which reports its buffer as this requires.
            // Mixes go back to the regular loop, see updatePace.
            .experimentalSetDynamicSchedulingEnabled(true)
            .build()
            .also { player ->
                player.resetUnshuffledOrder()
            }

    /**
     * A mix lines both songs up by their reported positions, which a player only refreshes when its loop runs. Keep the
     * regular 10 ms loop from the preload to the end of the mix.
     */
    private fun updatePace() { EffectsAudioRenderer.steady = isTransitionActive || preloadedTarget != null }

    private fun wakeLoops() {
        checkpointWake.trySend(Unit)
        monitorWake.trySend(Unit)
    }

    /** Holds the Wi-Fi lock only while the current or the next song of [deck] has to come from the network. */
    private fun updateWakeMode(deck: ExoPlayer) {
        wakeModeJobs.remove(deck)?.cancel()
        val next = deck.nextMediaItemIndex.takeIf { it in 0 until deck.mediaItemCount }?.let(deck::getMediaItemAt)
        val remote = listOfNotNull(deck.currentMediaItem, next)
            .filter { it.localConfiguration?.uri?.scheme != "file" }
        if (remote.isEmpty()) {
            deck.setWakeMode(C.WAKE_MODE_LOCAL)
            return
        }
        deck.setWakeMode(C.WAKE_MODE_NETWORK)
        wakeModeJobs[deck] = scope.launch {
            val downloaded = withContext(Dispatchers.IO) { remote.all(::isDownloaded) }
            if (downloaded) deck.setWakeMode(C.WAKE_MODE_LOCAL)
        }
    }

    private fun isDownloaded(item: MediaItem): Boolean = runCatching {
        val key = item.localConfiguration?.customCacheKey ?: return false
        val length = ContentMetadata.getContentLength(app.cache.getContentMetadata(key))
        length > 0 && app.cache.isCached(key, 0, length)
    }.getOrDefault(false)

    private fun ExoPlayer.resetUnshuffledOrder() {
        setShuffleOrder(ShuffleOrder.UnshuffledShuffleOrder(mediaItemCount))
    }

    private inner class DeckListener(
        private val deck: ExoPlayer,
        private val effects: EffectsController,
    ) : Player.Listener {
        private fun finishAtTrackBoundary() {
            if (!SleepTimerStore.finish(SleepTimerState.EndOfTrack)) return
            onPlayerSetPlayWhenReady(deck, false)
            // Use the same next-round and shuffle rules as the transport controls.
            onPlayerSeekToNext(deck)
        }

        override fun onEvents(player: Player, events: Player.Events) {
            wakeLoops()
            if (events.containsAny(Player.EVENT_MEDIA_ITEM_TRANSITION, Player.EVENT_TIMELINE_CHANGED, Player.EVENT_REPEAT_MODE_CHANGED,
                    Player.EVENT_SHUFFLE_MODE_ENABLED_CHANGED)) {
                updateWakeMode(deck)
            }
        }

        override fun onPlayWhenReadyChanged(playWhenReady: Boolean, reason: Int) {
            if (deck !== activeDeck || playWhenReady) return
            // Manual transient focus loss also reports USER_REQUEST on ExoPlayer.
            if (SleepTimer.cancelsFadeOnPause(reason, resumeOnFocusGain)) interruptSleepFade()
            if (reason == Player.PLAY_WHEN_READY_CHANGE_REASON_END_OF_MEDIA_ITEM) finishAtTrackBoundary()
        }

        override fun onTimelineChanged(timeline: Timeline, reason: Int) {
            publishEffectsTimeline(effects, timeline)
            if (deck === activeDeck && !suppressActiveCallbacks) {
                // Source updates (a duration becoming known) keep the queue; snapshotActiveQueue drops the round only on a real change.
                snapshotActiveQueue()
            }
        }

        override fun onMediaItemTransition(item: MediaItem?, reason: Int) {
            if (deck !== activeDeck || suppressActiveCallbacks) return
            if (reason == Player.MEDIA_ITEM_TRANSITION_REASON_AUTO || reason == Player.MEDIA_ITEM_TRANSITION_REASON_SEEK) {
                val shouldStart = deck.playWhenReady || videoStart.pending
                videoStart.cancel()
                if (shouldStart && item != null && VideoModeStore.videoMode.value &&
                    musicVideoController?.hasVisibleSurface == true) {
                    startSelectedRecording(item)
                }
            }
            cancelRecovery()
            recovery.changedItem()
            confirmRecovery(deck)

            if (reason == Player.MEDIA_ITEM_TRANSITION_REASON_SEEK ||
                reason == Player.MEDIA_ITEM_TRANSITION_REASON_PLAYLIST_CHANGED
            ) interruptSleepFade()
            val prevSnapshot = trackedQueueSnapshot
            val prevIdx = trackedIndex
            val newIdx = deck.currentMediaItemIndex
            if (reason == Player.MEDIA_ITEM_TRANSITION_REASON_AUTO &&
                prevSnapshot.size > 1 &&
                prevIdx == prevSnapshot.lastIndex &&
                newIdx == 0 &&
                deck.repeatMode == Player.REPEAT_MODE_ALL &&
                app.shuffleMode.value != ShuffleMode.Off
            ) {
                val round = cachedNextRound?.takeIf { it.size == prevSnapshot.size }
                    ?: computeNextRound(prevSnapshot)
                cachedNextRound = null
                if (round.isNotEmpty()) {
                    suppressActiveCallbacks = true
                    try {
                        deck.setMediaItems(round, 0, 0L)
                        deck.resetUnshuffledOrder()
                        deck.prepare()
                        snapshotActiveQueue()
                    } finally {
                        suppressActiveCallbacks = false
                    }
                    val rolledItem = deck.currentMediaItem
                    effects.onItemTransition(audibleEffectsKey(rolledItem))
                    recordListening(forceFlush = true)
                    beginListeningTrack(rolledItem)
                    resetClock()
                    publish()
                    syncVideoStoreForCurrentItem(resolveInForeground = uiInForeground)
                    scope.launch { persist() }
                    return
                }
            }

            if (reason != Player.MEDIA_ITEM_TRANSITION_REASON_AUTO) {
                cancelTransitionAndPreload()
            }
            failedPreloadKey = null
            // The round stays as previewed while the queue is the same; snapshotActiveQueue drops it otherwise.
            snapshotActiveQueue()

            effects.onItemTransition(audibleEffectsKey(item))
            recordListening(forceFlush = true)
            beginListeningTrack(item)
            resetClock()
            publish()
            syncVideoStoreForCurrentItem(resolveInForeground = uiInForeground)
            scope.launch { persist() }
        }

        override fun onPositionDiscontinuity(
            oldPosition: Player.PositionInfo,
            newPosition: Player.PositionInfo,
            reason: Int,
        ) {
            if (deck !== activeDeck || suppressActiveCallbacks) return
            if (reason == Player.DISCONTINUITY_REASON_SEEK) {
                cancelTransitionAndPreload()
            }
            recordListening(oldPosition.positionMs, lastDuration, forceFlush = true)
            resetClock()
            musicVideoController?.syncNow()
        }

        override fun onIsPlayingChanged(isPlaying: Boolean) {
            if (deck !== activeDeck || suppressActiveCallbacks) return
            confirmRecovery(deck)
            if (isPlaying) {
                app.recoveryNotice.value = null
                app.audioLoginRequirement = null
            }
            if (isPlaying) recordedRecent = false
            if (!isPlaying && !deck.playWhenReady) {
                cancelTransitionAndPreload()
            }
            recordListening(forceFlush = !isPlaying)
            publish()
            musicVideoController?.syncNow()
            scope.launch { persist() }
        }

        override fun onRepeatModeChanged(repeatMode: Int) {
            if (deck !== activeDeck || suppressActiveCallbacks) return
            notificationRepeat.value = repeatMode
            cachedNextRound = null
            publishNextRound()
            if (repeatMode == Player.REPEAT_MODE_ONE) {
                cancelTransitionAndPreload()
            }
            updateMixesTransitions()
            scope.launch { persist() }
        }

        override fun onPlaybackStateChanged(playbackState: Int) {
            if (deck === activeDeck && playbackState == Player.STATE_ENDED && deck.playWhenReady) {
                finishAtTrackBoundary()
            }
            if (deck === fadingOutDeck && isTransitionActive && playbackState == Player.STATE_ENDED) {
                onOutgoingEndedEarly()
            }
            if (deck === activeDeck && !suppressActiveCallbacks) {
                musicVideoController?.syncNow()
                updateVideoStart()
            }
        }

        override fun onPlaybackParametersChanged(playbackParameters: PlaybackParameters) {
            if (deck === activeDeck && !suppressActiveCallbacks) {
                musicVideoController?.syncNow()
            }
        }

        override fun onPlayerError(error: PlaybackException) {
            if (deck === activeDeck) videoStart.cancel()
            val role = when {
                deck === fadingOutDeck && isTransitionActive -> "fadingOut"
                deck === activeDeck -> "active"
                else -> "standby"
            }
            val itemId = deck.currentMediaItem?.mediaId ?: "none"
            if (deck === activeDeck) recoverAudio(deck, error)
            DiagnosticsLog.error(
                TAG,
                "Player error deck=$role mediaId=$itemId code=${error.errorCodeName}(${error.errorCode})",
                error,
            )
            if (deck === fadingOutDeck && isTransitionActive) {
                onOutgoingEndedEarly()
            } else if (deck === activeDeck && isTransitionActive) {
                cancelTransitionAndPreload()
            } else if (deck === standbyDeck && preloadedTarget != null && !isTransitionActive) {
                failedPreloadKey = preloadedTarget?.key
                cancelPreloadOnly()
            }
        }
    }

    // ---- AudioFocus helpers ----

    private fun requestAudioFocus(): Boolean {
        if (hasAudioFocus) return true
        val manager = audioManager ?: return true
        val req = focusRequest ?: return true
        return when (manager.requestAudioFocus(req)) {
            AudioManager.AUDIOFOCUS_REQUEST_GRANTED -> {
                hasAudioFocus = true
                resumeOnFocusGain = false
                true
            }
            AudioManager.AUDIOFOCUS_REQUEST_DELAYED -> {
                resumeOnFocusGain = true
                false
            }
            else -> {
                resumeOnFocusGain = false
                false
            }
        }
    }

    private fun abandonAudioFocus() {
        val manager = audioManager
        val req = focusRequest
        if (manager != null && req != null && hasAudioFocus) {
            runCatching { manager.abandonAudioFocusRequest(req) }
        }
        hasAudioFocus = false
    }

    // ---- Queue & 3-State Shuffle Management ----

    private fun queueIdOf(item: MediaItem): String =
        item.mediaMetadata.extras?.getString("openfy.queueId")?.takeIf { it.isNotBlank() } ?: item.mediaId

    private fun ensureQueueIds(items: List<MediaItem>): List<MediaItem> {
        val seen = HashSet<String>(items.size)
        return items.map { item ->
            val existing = item.mediaMetadata.extras?.getString("openfy.queueId")?.takeIf { it.isNotBlank() }
            val qid = if (existing != null && seen.add(existing)) {
                existing
            } else {
                UUID.randomUUID().toString().also { seen.add(it) }
            }
            if (existing == qid) item else withQueueId(item, qid)
        }
    }

    private fun withQueueId(item: MediaItem, queueId: String): MediaItem {
        val extras = Bundle(item.mediaMetadata.extras ?: Bundle()).apply {
            putString("openfy.queueId", queueId)
        }
        return item.buildUpon()
            .setMediaMetadata(item.mediaMetadata.buildUpon().setExtras(extras).build())
            .build()
    }

    private fun syncOriginalSongMap(items: List<MediaItem>) {
        for (item in items) {
            originalSongByQueueId[queueIdOf(item)] = item.mediaId
        }
    }

    private fun mapOriginalSongIdsToQueueIds(origSongIds: List<String>, restoredItems: List<MediaItem>): List<String> {
        val bySong = HashMap<String, ArrayDeque<String>>()
        for (item in restoredItems) {
            bySong.getOrPut(item.mediaId) { ArrayDeque() }.addLast(queueIdOf(item))
        }
        val mapped = ArrayList<String>(restoredItems.size)
        for (songId in origSongIds) {
            bySong[songId]?.removeFirstOrNull()?.let { mapped.add(it) }
        }
        val seen = mapped.toHashSet()
        for (item in restoredItems) {
            val qid = queueIdOf(item)
            if (seen.add(qid)) mapped.add(qid)
        }
        return mapped
    }

    private fun snapshotActiveQueue() {
        val count = activeDeck.mediaItemCount
        trackedIndex = activeDeck.currentMediaItemIndex
        val items = List(count) { activeDeck.getMediaItemAt(it) }
        // A different queue (or order) gets a new round; the same queue keeps the round already previewed,
        // with its items refreshed (video-mode rebuilds replace items under the same queue ids).
        cachedNextRound = cachedNextRound?.let { round ->
            if (items.size != trackedQueueSnapshot.size ||
                items.indices.any { queueIdOf(items[it]) != queueIdOf(trackedQueueSnapshot[it]) }) null
            else {
                val byQid = items.associateBy(::queueIdOf)
                round.map { byQid[queueIdOf(it)] ?: it }
            }
        }
        trackedQueueSnapshot = items
        queueRevision++
        publishNextRound()
    }

    /**
     * Fixes the repeat-all next round (the same list the wrap, Next and AutoMix will adopt) and publishes it
     * on [OpenfyApplication.nextRound] so the queue can list it after the pending songs.
     */
    private fun publishNextRound() {
        if (!::activeDeck.isInitialized) return
        val deck = activeDeck
        val count = deck.mediaItemCount
        val round = when {
            deck.repeatMode != Player.REPEAT_MODE_ALL || count == 0 -> emptyList()
            app.shuffleMode.value != ShuffleMode.Off && count > 1 -> cachedNextRound?.takeIf { it.size == count }
                ?: computeNextRound(List(count) { deck.getMediaItemAt(it) }).also { cachedNextRound = it }
            else -> List(count) { deck.getMediaItemAt(it) }
        }
        val published = round.map { NextRoundSong(it.mediaId, queueIdOf(it)) }
        if (app.nextRound.value != published) app.nextRound.value = published
    }

    private fun playFromNextRoundInternal(queueId: String) {
        val deck = activeDeck
        val count = deck.mediaItemCount
        if (deck.repeatMode != Player.REPEAT_MODE_ALL || count == 0) return
        cancelTransitionAndPreload()
        failedPreloadKey = null
        if (app.shuffleMode.value != ShuffleMode.Off && count > 1) {
            val round = cachedNextRound?.takeIf { it.size == count }
                ?: computeNextRound(List(count) { deck.getMediaItemAt(it) })
            val target = round.indexOfFirst { queueIdOf(it) == queueId }.takeIf { it >= 0 } ?: return
            cachedNextRound = null
            deck.setMediaItems(round, target, 0L)
            deck.resetUnshuffledOrder()
            deck.prepare()
            snapshotActiveQueue()
        } else {
            val target = (0 until count).firstOrNull { queueIdOf(deck.getMediaItemAt(it)) == queueId } ?: return
            deck.seekTo(target, 0L)
        }
    }

    internal fun onExternalSetShuffleEnabled(enabled: Boolean) {
        val targetMode = if (enabled) {
            if (app.shuffleMode.value == ShuffleMode.Smart) ShuffleMode.Smart else ShuffleMode.Shuffle
        } else {
            ShuffleMode.Off
        }
        if (targetMode == app.shuffleMode.value) {
            activeSessionPlayer.notifyShuffleModeChanged(enabled)
            return
        }
        applyShuffleMode(targetMode)
    }

    private fun applyShuffleMode(mode: ShuffleMode) {
        shuffleJob?.cancel()
        cancelTransitionAndPreload()
        cachedNextRound = null
        app.shuffleMode.value = mode
        publishNextRound()
        activeDeck.shuffleModeEnabled = false
        activeSessionPlayer.notifyShuffleModeChanged(mode != ShuffleMode.Off)

        val count = activeDeck.mediaItemCount
        val currentIdx = activeDeck.currentMediaItemIndex
        if (count <= 1 || currentIdx !in 0 until count - 1) {
            scope.launch { persist() }
            return
        }

        val snapshotItems = List(count) { activeDeck.getMediaItemAt(it) }
        val snapshotQids = snapshotItems.map { queueIdOf(it) }

        if (mode != ShuffleMode.Smart) {
            val reordered = SmartQueue.orderPending(
                entries = snapshotItems,
                index = currentIdx,
                originalOrder = originalQueueIds,
                mode = mode,
                entryKeyOf = ::queueIdOf,
            )
            applyReorderedPending(currentIdx, reordered.drop(currentIdx + 1))
            scope.launch { persist() }
            return
        }

        shuffleJob = scope.launch {
            val missingIds = snapshotItems.map { it.mediaId }.distinct().filter { it !in fetchedSongIds }
            if (missingIds.isNotEmpty()) {
                withContext(Dispatchers.IO) {
                    missingIds.chunked(500).forEach { chunk ->
                        app.database.library().songsByIds(chunk).forEach { song ->
                            songCache[song.id] = song
                            fetchedSongIds.add(song.id)
                            song.toMixAnalysis()?.let { analysisCache[song.id] = it }
                        }
                        chunk.forEach { fetchedSongIds.add(it) }
                    }
                }
            }
            if (app.shuffleMode.value != ShuffleMode.Smart) return@launch
            val nowCount = activeDeck.mediaItemCount
            val nowIdx = activeDeck.currentMediaItemIndex
            if (nowIdx != currentIdx || nowCount != snapshotItems.size) return@launch
            val currentQids = List(nowCount) { queueIdOf(activeDeck.getMediaItemAt(it)) }
            if (currentQids != snapshotQids) return@launch

            val reordered = SmartQueue.orderPending(
                entries = snapshotItems,
                index = nowIdx,
                originalOrder = originalQueueIds,
                mode = ShuffleMode.Smart,
                entryKeyOf = ::queueIdOf,
                analysisFor = { analysisCache[it.mediaId] },
            )
            applyReorderedPending(nowIdx, reordered.drop(nowIdx + 1))
            persist()
        }
    }

    private fun applyReorderedPending(currentIdx: Int, pendingItems: List<MediaItem>) {
        if (pendingItems.isEmpty()) return
        val count = activeDeck.mediaItemCount
        if (currentIdx + 1 >= count) return
        suppressActiveCallbacks = true
        try {
            activeDeck.replaceMediaItems(currentIdx + 1, count, pendingItems)
            activeDeck.resetUnshuffledOrder()
            snapshotActiveQueue()
        } finally {
            suppressActiveCallbacks = false
        }
    }

    private fun setVideoModeForNewQueue(enabled: Boolean, items: List<MediaItem>) {
        if (items.isEmpty()) {
            VideoModeStore.setVideoMode(enabled)
            updateMixesTransitions()
            return
        }
        // Replacing the queue immediately handles recording selection and video sync in playQueueInternal,
        // so suppress the stale-queue delegate handler to avoid switching recordings on the outgoing queue.
        videoModeJob?.cancel()
        suppressVideoModeHandler = true
        try {
            VideoModeStore.setVideoMode(enabled)
        } finally {
            suppressVideoModeHandler = false
        }
        updateMixesTransitions()
        if (!enabled) {
            VideoModeStore.refreshLoadedVideo(null)
            musicVideoController?.syncNow()
        }
    }

    private suspend fun playQueueInternal(
        items: List<MediaItem>,
        startIndex: Int,
        mode: ShuffleMode,
        fullShuffle: Boolean,
    ) {
        if (items.isEmpty()) return
        cancelRecovery()
        recovery.newQueue()
        cancelTransitionAndPreload()
        shuffleJob?.cancel()
        videoModeJob?.cancel()
        failedPreloadKey = null
        cachedNextRound = null

        val identified = ensureQueueIds(items)
        originalQueueIds = identified.mapTo(mutableListOf()) { queueIdOf(it) }
        originalSongByQueueId.clear()
        syncOriginalSongMap(identified)

        val ids = identified.map { it.mediaId }.distinct()
        warmSongsSyncIfSmart(mode, ids)

        val (ordered, resolvedStartIndex) = if (mode == ShuffleMode.Off) {
            identified to startIndex.coerceIn(identified.indices)
        } else if (fullShuffle) {
            val mixed = SmartQueue.orderPending(
                entries = identified,
                index = -1,
                originalOrder = originalQueueIds,
                mode = mode,
                entryKeyOf = ::queueIdOf,
                analysisFor = { analysisCache[it.mediaId] },
                hasAnchor = false,
            )
            mixed to 0
        } else {
            val idx = startIndex.coerceIn(identified.indices)
            val mixed = SmartQueue.orderPending(
                entries = identified,
                index = idx,
                originalOrder = originalQueueIds,
                mode = mode,
                entryKeyOf = ::queueIdOf,
                analysisFor = { analysisCache[it.mediaId] },
                hasAnchor = true,
            )
            mixed to idx
        }

        val needsVideoRefresh = VideoModeStore.videoMode.value || ordered.any { item ->
            item.mediaId.startsWith("youtube:") &&
                audibleVideoIdOfItem(item) != item.mediaId.removePrefix("youtube:")
        }
        val finalOrdered = if (needsVideoRefresh) {
            refreshItemsForVideoMode(ordered)
        } else {
            ordered
        }
        app.shuffleMode.value = mode
        activeDeck.shuffleModeEnabled = false
        videoStart.cancel()
        if (VideoModeStore.videoMode.value) activeDeck.pause()
        activeDeck.setMediaItems(finalOrdered, resolvedStartIndex, 0L)
        activeDeck.resetUnshuffledOrder()
        activeSessionPlayer.notifyShuffleModeChanged(mode != ShuffleMode.Off)
        snapshotActiveQueue()
        warmSongsAsync(ids)
        activeDeck.prepare()
        if (requestAudioFocus()) {
            startSelectedRecording(finalOrdered[resolvedStartIndex])
        }
        syncVideoStoreForCurrentItem(resolveInForeground = uiInForeground)
    }

    private suspend fun warmSongsSyncIfSmart(mode: ShuffleMode, distinctIds: List<String>) {
        if (mode != ShuffleMode.Smart) return
        val missing = distinctIds.filter { it !in fetchedSongIds }
        if (missing.isEmpty()) return
        withContext(Dispatchers.IO) {
            missing.chunked(500).forEach { chunk ->
                app.database.library().songsByIds(chunk).forEach { song ->
                    songCache[song.id] = song
                    fetchedSongIds.add(song.id)
                    song.toMixAnalysis()?.let { analysisCache[song.id] = it }
                }
                chunk.forEach { fetchedSongIds.add(it) }
            }
        }
    }

    private fun warmSongsAsync(ids: Collection<String>) {
        // setMediaItems and onTimelineChanged often request the same queue before Room returns.
        val missing = ids.filter { it !in fetchedSongIds && warmingSongIds.add(it) }
        if (missing.isEmpty()) return
        scope.launch(Dispatchers.IO) {
            try {
                missing.chunked(500).forEach { chunk ->
                    app.database.library().songsByIds(chunk).forEach { song ->
                        songCache[song.id] = song
                        fetchedSongIds.add(song.id)
                        song.toMixAnalysis()?.let { analysisCache[song.id] = it }
                        if (song.loudnessScanned == 1) {
                            app.effects.setLoudnessIfAbsent(song.id, LoudnessInfo(song.loudnessLufs, song.truePeakDb))
                        }
                    }
                    chunk.forEach { fetchedSongIds.add(it) }
                }
            } catch (error: CancellationException) {
                throw error
            } catch (error: Exception) {
                Log.w(TAG, "Could not preload queue metadata", error)
            } finally {
                missing.forEach { warmingSongIds.remove(it) }
            }
        }
    }

    private fun computeNextRound(currentQueue: List<MediaItem>): List<MediaItem> =
        SmartQueue.mixNextRound(
            entries = currentQueue,
            mode = app.shuffleMode.value,
            entryKeyOf = ::queueIdOf,
            analysisFor = { analysisCache[it.mediaId] },
        )

    // ---- ForwardingPlayer command handlers ----

    internal fun onPlayerSetMediaItems(
        exo: ExoPlayer,
        items: List<MediaItem>,
        startIndex: Int,
        startPositionMs: Long,
    ) {
        if (exo !== activeDeck) return
        cancelRecovery()
        recovery.newQueue()
        cancelTransitionAndPreload()
        shuffleJob?.cancel()
        failedPreloadKey = null
        cachedNextRound = null
        val identified = ensureQueueIds(items)
        originalQueueIds = identified.mapTo(mutableListOf()) { queueIdOf(it) }
        originalSongByQueueId.clear()
        syncOriginalSongMap(identified)
        val clampedStart = if (identified.isEmpty()) 0 else startIndex.coerceIn(identified.indices)
        exo.shuffleModeEnabled = false
        exo.setMediaItems(identified, clampedStart, startPositionMs)
        exo.resetUnshuffledOrder()
        snapshotActiveQueue()
        warmSongsAsync(identified.map { it.mediaId })
        syncVideoStoreForCurrentItem(resolveInForeground = uiInForeground)
    }

    internal fun onPlayerAddMediaItems(exo: ExoPlayer, index: Int, items: List<MediaItem>) {
        if (exo !== activeDeck || items.isEmpty()) return
        val curIdx = exo.currentMediaItemIndex
        val safeIndex = index.coerceIn(0, exo.mediaItemCount)
        if (safeIndex <= curIdx + 1) cancelPreloadOnly()
        cachedNextRound = null

        val existingIds = HashSet<String>(exo.mediaItemCount + items.size)
        for (i in 0 until exo.mediaItemCount) existingIds.add(queueIdOf(exo.getMediaItemAt(i)))
        val identified = items.map { item ->
            val rawQid = item.mediaMetadata.extras?.getString("openfy.queueId")?.takeIf { it.isNotBlank() }
            val qid = if (rawQid != null && existingIds.add(rawQid)) rawQid else {
                UUID.randomUUID().toString().also { existingIds.add(it) }
            }
            if (rawQid == qid) item else withQueueId(item, qid)
        }
        syncOriginalSongMap(identified)
        val newQids = identified.map { queueIdOf(it) }
        if (app.shuffleMode.value == ShuffleMode.Off) {
            originalQueueIds.addAll(safeIndex.coerceIn(0, originalQueueIds.size), newQids)
        } else {
            originalQueueIds.addAll(newQids)
        }
        exo.addMediaItems(safeIndex, identified)
        exo.resetUnshuffledOrder()
        snapshotActiveQueue()
        warmSongsAsync(identified.map { it.mediaId })
        syncNextQueueItemForVideoMode()
    }

    internal fun onPlayerRemoveMediaItems(exo: ExoPlayer, fromIndex: Int, toIndex: Int) {
        if (exo !== activeDeck) return
        val from = fromIndex.coerceIn(0, exo.mediaItemCount)
        val to = toIndex.coerceIn(from, exo.mediaItemCount)
        if (from >= to) return
        val curIdx = exo.currentMediaItemIndex
        if (from <= curIdx + 1 && to > curIdx) cancelTransitionAndPreload()
        cachedNextRound = null

        val removedQids = HashSet<String>(to - from)
        for (i in from until to) {
            val qid = queueIdOf(exo.getMediaItemAt(i))
            removedQids.add(qid)
            originalSongByQueueId.remove(qid)
        }
        originalQueueIds.removeAll(removedQids)
        exo.removeMediaItems(from, to)
        exo.resetUnshuffledOrder()
        snapshotActiveQueue()
        syncNextQueueItemForVideoMode()
    }

    internal fun onPlayerMoveMediaItems(exo: ExoPlayer, fromIndex: Int, toIndex: Int, newIndex: Int) {
        if (exo !== activeDeck) return
        cancelPreloadOnly()
        cachedNextRound = null
        exo.moveMediaItems(fromIndex, toIndex, newIndex)
        if (app.shuffleMode.value == ShuffleMode.Off) {
            originalQueueIds = MutableList(exo.mediaItemCount) { queueIdOf(exo.getMediaItemAt(it)) }
        }
        snapshotActiveQueue()
        syncNextQueueItemForVideoMode()
    }

    internal fun onPlayerReplaceMediaItems(exo: ExoPlayer, fromIndex: Int, toIndex: Int, items: List<MediaItem>) {
        if (exo !== activeDeck) return
        cancelTransitionAndPreload()
        cachedNextRound = null
        val from = fromIndex.coerceIn(0, exo.mediaItemCount)
        val to = toIndex.coerceIn(from, exo.mediaItemCount)
        val existingIds = HashSet<String>(exo.mediaItemCount + items.size)
        for (i in 0 until exo.mediaItemCount) {
            if (i !in from until to) existingIds.add(queueIdOf(exo.getMediaItemAt(i)))
        }
        val identified = items.map { item ->
            val rawQid = item.mediaMetadata.extras?.getString("openfy.queueId")?.takeIf { it.isNotBlank() }
            val qid = if (rawQid != null && existingIds.add(rawQid)) rawQid else {
                UUID.randomUUID().toString().also { existingIds.add(it) }
            }
            if (rawQid == qid) item else withQueueId(item, qid)
        }
        val removed = HashSet<String>(to - from)
        for (i in from until to) removed.add(queueIdOf(exo.getMediaItemAt(i)))
        originalQueueIds.removeAll(removed)
        syncOriginalSongMap(identified)
        originalQueueIds.addAll(identified.map { queueIdOf(it) })
        exo.replaceMediaItems(from, to, identified)
        exo.resetUnshuffledOrder()
        snapshotActiveQueue()
        warmSongsAsync(identified.map { it.mediaId })
        syncNextQueueItemForVideoMode()
    }

    internal fun onPlayerClearMediaItems(exo: ExoPlayer) {
        if (exo !== activeDeck) return
        cancelTransitionAndPreload()
        shuffleJob?.cancel()
        cachedNextRound = null
        originalQueueIds.clear()
        originalSongByQueueId.clear()
        exo.clearMediaItems()
        snapshotActiveQueue()
    }

    internal fun onPlayerSeekTo(exo: ExoPlayer, mediaItemIndex: Int, positionMs: Long) {
        if (exo !== activeDeck) return
        videoStart.release()
        interruptSleepFade()
        cancelTransitionAndPreload()
        failedPreloadKey = null
        if (positionMs == C.TIME_UNSET) {
            exo.seekToDefaultPosition(mediaItemIndex)
        } else {
            exo.seekTo(mediaItemIndex, positionMs)
        }
    }

    internal fun onPlayerSeekBy(exo: ExoPlayer, deltaMs: Long) {
        if (exo !== activeDeck) return
        videoStart.release()
        cancelTransitionAndPreload()
        val duration = exo.duration
        val target = (exo.currentPosition + deltaMs).coerceAtLeast(0L).let {
            if (duration != C.TIME_UNSET && duration > 0L) minOf(it, duration) else it
        }
        exo.seekTo(target)
    }

    internal fun onPlayerSeekToNext(exo: ExoPlayer) {
        if (exo !== activeDeck) return
        videoStart.release()
        val failedIndex = if (exo.playerError != null) exo.currentMediaItemIndex else null
        interruptSleepFade()
        cancelTransitionAndPreload()
        failedPreloadKey = null
        val count = exo.mediaItemCount
        val idx = exo.currentMediaItemIndex
        if (count > 1 &&
            idx == count - 1 &&
            exo.repeatMode == Player.REPEAT_MODE_ALL &&
            app.shuffleMode.value != ShuffleMode.Off
        ) {
            val currentItems = List(count) { exo.getMediaItemAt(it) }
            val round = cachedNextRound?.takeIf { it.size == count } ?: computeNextRound(currentItems)
            cachedNextRound = null
            exo.setMediaItems(round, 0, 0L)
            exo.resetUnshuffledOrder()
            exo.prepare()
            snapshotActiveQueue()
            return
        }
        exo.seekToNextMediaItem()
        if (failedIndex != null && failedIndex != exo.currentMediaItemIndex) {
            exo.prepare()
            onPlayerSetPlayWhenReady(exo, true)
        }
    }

    internal fun onPlayerSeekToPrevious(exo: ExoPlayer, mediaItemOnly: Boolean = false) {
        if (exo !== activeDeck) return
        videoStart.release()
        interruptSleepFade()
        cancelTransitionAndPreload()
        failedPreloadKey = null
        if (mediaItemOnly) {
            exo.seekToPreviousMediaItem()
        } else {
            exo.seekToPrevious()
        }
    }

    internal fun onPlayerSetPlayWhenReady(exo: ExoPlayer, playWhenReady: Boolean) {
        if (exo !== activeDeck) return
        videoStart.cancel()
        if (!playWhenReady && app.recoveryNotice.value?.action in listOf(RecoveryAction.Skip, RecoveryAction.Retry)) {
            cancelRecovery()
        }
        if (playWhenReady) {
            if (requestAudioFocus()) {
                exo.playWhenReady = true
            } else {
                exo.playWhenReady = false
            }
        } else {
            interruptSleepFade()
            resumeOnFocusGain = false
            cancelTransitionAndPreload()
            exo.playWhenReady = false
            abandonAudioFocus()
        }
    }

    internal fun onPlayerSetRepeatMode(exo: ExoPlayer, repeatMode: Int) {
        if (exo !== activeDeck) return
        cachedNextRound = null
        if (repeatMode == Player.REPEAT_MODE_ONE) {
            cancelTransitionAndPreload()
        }
        exo.repeatMode = repeatMode
        updateMixesTransitions()
        syncNextQueueItemForVideoMode()
    }

    internal fun onPlayerStop(exo: ExoPlayer) {
        if (exo !== activeDeck) return
        videoStart.cancel()
        resumeOnFocusGain = false
        cancelTransitionAndPreload()
        exo.stop()
        abandonAudioFocus()
    }

    // ---- Double-Deck AutoMix / Crossfade Coordinator ----

    private fun isVideoTransitionsOff(): Boolean =
        VideoModeStore.videoMode.value &&
            ::activeDeck.isInitialized &&
            activeDeck.mediaItemCount > 0 &&
            activeDeck.currentMediaItem?.mediaId?.startsWith("youtube:") == true

    private fun canMixTransitions(): Boolean {
        if (sleepBlocksMixing) return false
        val settings = app.effectsSettings.state.value
        if (settings.transitionMode == TransitionMode.Off) return false
        if (isVideoTransitionsOff()) return false
        if (::activeDeck.isInitialized && activeDeck.repeatMode == Player.REPEAT_MODE_ONE) return false
        return true
    }

    private fun updateMixesTransitions() {
        monitorWake.trySend(Unit)
        MixSceneStore.setMixesTransitions(canMixTransitions())
    }

    private fun mixSceneTrackFor(item: MediaItem): MixSceneTrack {
        val song = songCache[item.mediaId]
        val analysis = analysisCache[item.mediaId]
        val meta = item.mediaMetadata
        val title = song?.title?.takeIf { it.isNotBlank() }
            ?: meta.title?.toString()?.takeIf { it.isNotBlank() }
            ?: ""
        val artist = song?.artist?.takeIf { it.isNotBlank() }
            ?: meta.artist?.toString()?.takeIf { it.isNotBlank() }
            ?: ""
        val artwork = song?.artwork?.takeIf { it.isNotBlank() }
            ?: meta.artworkUri?.let { uri ->
                if (uri.scheme == "file") uri.path else uri.toString()
            }
        val bpm = analysis?.bpm?.takeIf { it.isFinite() && it > 0.0 }
            ?: song?.bpm?.takeIf { it.isFinite() && it > 0.0 }
        val camelot = analysis?.camelot?.takeIf { it.isNotBlank() }
            ?: song?.camelot?.takeIf { it.isNotBlank() }
        return MixSceneTrack(
            mediaId = item.mediaId,
            title = title,
            artist = artist,
            artwork = artwork,
            bpm = bpm,
            camelot = camelot,
        )
    }

    private fun mayAnalyzeStream(offline: Boolean): Boolean {
        val settings = app.effectsSettings.state.value
        return shouldAnalyzeStream(
            settings.transitionMode,
            settings.smartDuration,
            online = offline || hasInternetConnection(app),
            network = if (offline) VideoNetwork.Unmetered else videoNetwork(app),
            allowMetered = mixAnalyzeOnCellular,
        )
    }

    /** One analysis at a time: the current song first, because its ending is needed sooner, then the next one. */
    private fun analyzeStreams(currentId: String, current: Song?, nextId: String, next: Song?) {
        if (streamMixId != null && streamMixId != currentId && streamMixId != nextId) cancelStreamMix()
        analyzeStream(currentId, current)
        analyzeStream(nextId, next)
    }

    /** Looks for the Mixup cues of a YouTube song in memory; the explicit download is used when it exists. */
    private fun analyzeStream(mediaId: String, song: Song?) {
        if (song?.source != "youtube" || streamMixId != null || analysisCache.containsKey(mediaId) || mediaId in failedStreamMix) return
        val offline = song.offlineReady
        if (!mayAnalyzeStream(offline)) return
        streamMixId = mediaId
        streamMixJob = scope.launch {
            val job = currentCoroutineContext()
            val allowed = { job.isActive && mayAnalyzeStream(offline) }
            val result = withContext(Dispatchers.IO) {
                StreamMixSource(app.audioFactory, mediaId.removePrefix("youtube:"), allowed).use { source ->
                    MixScanner.analyzeStream(source) { !allowed() }
                }
            }
            when (result) {
                is MixScanResult.Measured -> analysisCache[mediaId] = result.analysis
                MixScanResult.Aborted -> Unit
                else -> failedStreamMix += mediaId
            }
            if (streamMixId == mediaId) streamMixId = null
        }
    }

    private fun cancelStreamMix() {
        streamMixJob?.cancel()
        streamMixJob = null
        streamMixId = null
    }

    private fun monitorTransition(): Long {
        if (sleepBlocksMixing) return MONITOR_IDLE_MS
        if (restore?.isActive == true || suppressActiveCallbacks) return 200L
        val settings = app.effectsSettings.state.value
        val videoTransitionsOff = isVideoTransitionsOff()
        if (settings.transitionMode == TransitionMode.Off || videoTransitionsOff || isTransitionActive) {
            if ((settings.transitionMode == TransitionMode.Off || videoTransitionsOff) && preloadedTarget != null) {
                cancelPreloadOnly()
            }
            return if (settings.transitionMode == TransitionMode.Off && !isTransitionActive) MONITOR_IDLE_MS else 200L
        }
        // Every way out of these states raises a player event or a settings change, which wakes the loop.
        if (!activeDeck.isPlaying || activeDeck.playbackState != Player.STATE_READY) return MONITOR_IDLE_MS
        if (activeDeck.repeatMode == Player.REPEAT_MODE_ONE) {
            if (preloadedTarget != null) cancelPreloadOnly()
            return MONITOR_IDLE_MS
        }

        val count = activeDeck.mediaItemCount
        val curIndex = activeDeck.currentMediaItemIndex
        if (count <= 0 || curIndex !in 0 until count) {
            if (preloadedTarget != null) cancelPreloadOnly()
            return 200L
        }

        val startsNewRound: Boolean
        val nextIndex: Int
        when {
            curIndex + 1 < count -> {
                nextIndex = curIndex + 1
                startsNewRound = false
            }
            activeDeck.repeatMode == Player.REPEAT_MODE_ALL && count > 1 -> {
                nextIndex = 0
                startsNewRound = app.shuffleMode.value != ShuffleMode.Off
            }
            activeDeck.repeatMode == Player.REPEAT_MODE_ALL && count == 1 -> {
                nextIndex = 0
                startsNewRound = false
            }
            else -> {
                if (preloadedTarget != null) cancelPreloadOnly()
                return 200L
            }
        }

        val curItem = activeDeck.getMediaItemAt(curIndex)
        var roundSnapshot: List<MediaItem>? = null
        val nextItem = if (startsNewRound) {
            val currentItems = List(count) { activeDeck.getMediaItemAt(it) }
            val round = cachedNextRound?.takeIf { it.size == count }
                ?: preloadedTarget?.takeIf { it.startsNewRound }?.roundSnapshot?.takeIf { it.size == count }?.also {
                    cachedNextRound = it
                }
                ?: computeNextRound(currentItems).also { cachedNextRound = it }
            roundSnapshot = round
            round[0]
        } else {
            activeDeck.getMediaItemAt(nextIndex)
        }

        val curSong = songCache[curItem.mediaId]
        val nextSong = songCache[nextItem.mediaId]

        val curDurMs = activeDeck.duration.takeIf { it != C.TIME_UNSET && it > 0L }
            ?: curSong?.duration
            ?: 0L
        if (curDurMs <= 1000L) return 200L
        val curDurSec = curDurMs / 1000.0

        val curTargetKey = "${queueIdOf(curItem)}->${queueIdOf(nextItem)}@$nextIndex:$startsNewRound"
        if (failedPreloadKey == curTargetKey) return 200L

        val readyStandbyDurMs = if (
            preloadedTarget?.key == curTargetKey &&
            standbyDeck.playbackState == Player.STATE_READY &&
            standbyDeck.duration != C.TIME_UNSET &&
            standbyDeck.duration > 0L
        ) {
            standbyDeck.duration
        } else null

        val cachedNextDurMs = nextSong?.duration ?: 0L
        val nextDurMs = readyStandbyDurMs ?: cachedNextDurMs
        if (curItem.mediaId !in fetchedSongIds || nextItem.mediaId !in fetchedSongIds) {
            warmSongsAsync(listOf(curItem.mediaId, nextItem.mediaId))
        }
        val nextDurSec = when {
            nextDurMs > 0L -> nextDurMs / 1000.0
            nextItem.mediaId in fetchedSongIds -> curDurSec // fallback until standbyDeck resolves real duration
            else -> return 200L
        }

        analyzeStreams(curItem.mediaId, curSong, nextItem.mediaId, nextSong)
        val curAnalysis = analysisCache[curItem.mediaId]
        val nextAnalysis = analysisCache[nextItem.mediaId]

        val plan = computeTransitionPlan(
            outgoing = TransitionTrackInput(
                durationSec = curDurSec,
                analysis = curAnalysis,
                albumId = curSong?.albumId,
                disc = curSong?.disc,
                trackNumber = curSong?.trackNumber,
            ),
            incoming = TransitionTrackInput(
                durationSec = nextDurSec,
                analysis = nextAnalysis,
                albumId = nextSong?.albumId,
                disc = nextSong?.disc,
                trackNumber = nextSong?.trackNumber,
            ),
            mode = settings.transitionMode,
            crossfadeSeconds = settings.crossfadeSeconds,
            smartDuration = settings.smartDuration,
            inOrder = app.shuffleMode.value == ShuffleMode.Off,
        )

        // M3: 'none' plan (e.g. continuous album) lets ExoPlayer advance its single timeline gaplessly.
        if (plan.kind == TransitionKind.None) {
            if (preloadedTarget != null) cancelPreloadOnly()
            return 200L
        }

        val curPosSec = activeDeck.currentPosition.coerceAtLeast(0L) / 1000.0
        val endingHeard = endingListener.poll(queueIdOf(curItem), curDurSec, curPosSec, activeEffects::nextLevel)
        val leadRemaining = plan.outgoingStartSec - curPosSec
        if (leadRemaining > plan.preloadLeadSec + 2.0) return 200L

        val target = PreloadTarget(
            mediaId = nextItem.mediaId,
            queueId = queueIdOf(nextItem),
            targetIndex = nextIndex,
            startsNewRound = startsNewRound,
            key = curTargetKey,
            roundSnapshot = roundSnapshot,
        )

        val currentPreload = preloadedTarget
        val priorPlan = preloadedPlan
        val needsPrepare = currentPreload?.key != target.key ||
            standbyDeck.playbackState == Player.STATE_IDLE
        val needsReconfigure = !needsPrepare && priorPlan != null && (
            abs(plan.incomingStartSec - priorPlan.incomingStartSec) > 0.05 ||
                abs(plan.durationSec - priorPlan.durationSec) > 0.25 ||
                plan.bassSwap != priorPlan.bassSwap ||
                plan.outCurvePower != priorPlan.outCurvePower ||
                plan.inCurvePower != priorPlan.inCurvePower ||
                abs(plan.outHold - priorPlan.outHold) > 0.01 ||
                abs(plan.incomingInitialRate - priorPlan.incomingInitialRate) > 0.002 ||
                abs(plan.rateHoldSec - priorPlan.rateHoldSec) > 0.25 ||
                abs(plan.rateRecoverSec - priorPlan.rateRecoverSec) > 0.25
            )

        if (needsPrepare) {
            prepareStandbyDeck(nextItem, target, plan)
            return 200L
        } else if (needsReconfigure) {
            reconfigureStandbyDeck(plan)
            return 200L
        }

        val activePlan = preloadedPlan ?: plan
        if (standbyDeck.playbackState == Player.STATE_READY) {
            val triggerPosSec = activeDeck.currentPosition.coerceAtLeast(0L) / 1000.0
            // A song without cues that is already fading out: bring the prepared one in now.
            if (endingHeard && plan.watchEnding) {
                val early = watchedEndingPlan(activePlan, triggerPosSec, curDurSec)
                if (early.durationSec >= 0.25) {
                    beginTransition(curIndex, currentPreload, early, early.durationSec, 0.0)
                    return 200L
                }
            }
            val toTriggerSec = activePlan.outgoingStartSec - triggerPosSec
            if (toTriggerSec <= 0.0) {
                val lagSec = maxOf(0.0, triggerPosSec - activePlan.outgoingStartSec)
                val actualRemainingSec = (curDurSec - triggerPosSec).coerceAtLeast(0.0)
                val effectiveDurSec = minOf((activePlan.durationSec - lagSec).coerceAtLeast(0.0), actualRemainingSec)
                if (effectiveDurSec < 0.25) {
                    cancelPreloadOnly()
                    return 200L
                }
                beginTransition(curIndex, currentPreload, activePlan, effectiveDurSec, lagSec)
                return 200L
            }
            if (toTriggerSec <= 0.3) return 16L
            if (toTriggerSec <= 1.5) return 50L
        }
        return 200L
    }

    /** Where the incoming song starts, further in by the time this device needs to start a deck. */
    private fun incomingStartMs(plan: TransitionPlan, lagSec: Double = 0.0): Long {
        val lead = if (plan.kind == TransitionKind.Beatmatch) startLeadSec else 0.0
        return ((plan.incomingStartSec + (lagSec + lead) * plan.incomingInitialRate) * 1000.0).toLong().coerceAtLeast(0L)
    }

    private fun prepareStandbyDeck(nextItem: MediaItem, target: PreloadTarget, plan: TransitionPlan) {
        cancelPreloadOnly()
        preloadedTarget = target
        preloadedPlan = plan

        val seekMs = incomingStartMs(plan)
        val initialRate = if (plan.kind == TransitionKind.Beatmatch && abs(plan.incomingInitialRate - 1.0) > 0.002) {
            plan.incomingInitialRate.toFloat()
        } else 1.0f

        standbyEffects.setMixTransition(
            MixTransitionSpec(
                role = MixTransitionRole.Incoming,
                durationSec = plan.durationSec,
                outCurvePower = plan.outCurvePower,
                inCurvePower = plan.inCurvePower,
                bassSwap = plan.bassSwap,
                outHold = plan.outHold,
            )
        )
        standbyEffects.setForceLimiter(true)
        standbyEffects.onItemTransition(audibleEffectsKey(nextItem))

        standbyDeck.shuffleModeEnabled = false
        standbyDeck.repeatMode = Player.REPEAT_MODE_OFF
        standbyDeck.volume = if (ducked) 0.2f else 1f
        standbyDeck.playbackParameters = PlaybackParameters(initialRate, 1.0f)
        standbyDeck.playWhenReady = false
        standbyDeck.setMediaItem(nextItem, seekMs)
        standbyDeck.resetUnshuffledOrder()
        standbyDeck.prepare()
    }

    private fun reconfigureStandbyDeck(plan: TransitionPlan) {
        preloadedPlan = plan
        val initialRate = if (plan.kind == TransitionKind.Beatmatch && abs(plan.incomingInitialRate - 1.0) > 0.002) {
            plan.incomingInitialRate.toFloat()
        } else 1.0f

        standbyEffects.setMixTransition(
            MixTransitionSpec(
                role = MixTransitionRole.Incoming,
                durationSec = plan.durationSec,
                outCurvePower = plan.outCurvePower,
                inCurvePower = plan.inCurvePower,
                bassSwap = plan.bassSwap,
                outHold = plan.outHold,
            )
        )
        standbyEffects.setForceLimiter(true)
        standbyDeck.playbackParameters = PlaybackParameters(initialRate, 1.0f)
        // Always seek so EffectsAudioProcessor.onFlush discards stale pre-buffered AudioTrack PCM and restarts at progress = 0.0.
        val seekMs = incomingStartMs(plan)
        standbyDeck.seekTo(seekMs)
    }

    private fun beginTransition(
        outgoingIndex: Int,
        target: PreloadTarget,
        plan: TransitionPlan,
        effectiveDurationSec: Double,
        lagSec: Double,
    ) {
        val outgoingDeck = activeDeck
        val outgoingEffects = activeEffects
        val incomingDeck = standbyDeck
        val incomingEffects = standbyEffects
        val incomingSessionPlayer = standbySessionPlayer

        val outgoingCount = outgoingDeck.mediaItemCount
        val targetItem = incomingDeck.currentMediaItem
        if (outgoingCount <= 0 || targetItem == null) {
            cancelPreloadOnly()
            return
        }
        val outgoingQueue = List(outgoingCount) { outgoingDeck.getMediaItemAt(it) }
        val outgoingItem = outgoingQueue.getOrElse(outgoingIndex) { outgoingQueue.first() }

        // Sample outgoing listening before swapping activeDeck.
        val outgoingSamplePosMs = maxOf(outgoingDeck.currentPosition, (plan.outgoingStartSec * 1000.0).toLong())
        recordListening(outgoingSamplePosMs, lastDuration, forceFlush = true)

        // Arm outgoing deck DSP + safety limiter on both decks; shorten incoming ramp by lag L (M2).
        outgoingEffects.setMixTransition(
            MixTransitionSpec(
                role = MixTransitionRole.Outgoing,
                durationSec = effectiveDurationSec,
                outCurvePower = plan.outCurvePower,
                inCurvePower = plan.inCurvePower,
                bassSwap = plan.bassSwap,
                outHold = plan.outHold,
            )
        )
        outgoingEffects.setForceLimiter(true)
        if (plan !== preloadedPlan || abs(effectiveDurationSec - plan.durationSec) > 0.02) {
            incomingEffects.setMixTransition(
                MixTransitionSpec(
                    role = MixTransitionRole.Incoming,
                    durationSec = effectiveDurationSec,
                    outCurvePower = plan.outCurvePower,
                    inCurvePower = plan.inCurvePower,
                    bassSwap = plan.bassSwap,
                    outHold = plan.outHold,
                )
            )
        }
        incomingEffects.setForceLimiter(true)

        val incomingStartMs = incomingStartMs(plan, lagSec)

        suppressActiveCallbacks = true
        try {
            if (target.startsNewRound) {
                val rawRound = target.roundSnapshot?.takeIf { it.size == outgoingQueue.size }
                    ?: cachedNextRound?.takeIf { it.size == outgoingQueue.size }
                    ?: computeNextRound(outgoingQueue)
                cachedNextRound = null
                val targetQid = queueIdOf(targetItem)
                var removed = false
                val remainder = rawRound.filter { item ->
                    if (!removed && queueIdOf(item) == targetQid) {
                        removed = true
                        false
                    } else true
                }.let { filtered ->
                    if (removed) filtered else {
                        val byMedia = rawRound.indexOfFirst { it.mediaId == targetItem.mediaId }
                        if (byMedia >= 0) rawRound.filterIndexed { i, _ -> i != byMedia } else rawRound.drop(1)
                    }
                }
                if (remainder.isNotEmpty()) {
                    incomingDeck.addMediaItems(remainder)
                }
            } else {
                val idx = target.targetIndex.coerceIn(outgoingQueue.indices)
                val before = outgoingQueue.subList(0, idx)
                val after = outgoingQueue.subList(idx + 1, outgoingQueue.size)
                if (before.isNotEmpty()) incomingDeck.addMediaItems(0, before)
                if (after.isNotEmpty()) incomingDeck.addMediaItems(after)
            }
            incomingDeck.resetUnshuffledOrder()
            incomingDeck.repeatMode = outgoingDeck.repeatMode
            incomingDeck.shuffleModeEnabled = false
            incomingDeck.volume = if (ducked) 0.2f else 1f
            // Measured: a deck starts about 25 ms late after a seek, and 80 ms or more from its paused buffer.
            if (lagSec > 0.005 || plan.kind == TransitionKind.Beatmatch) {
                incomingDeck.seekTo(incomingStartMs)
            }
            incomingDeck.playWhenReady = true
            incomingDeck.play()

            // Swap active <-> standby decks; outgoing stays fading out until completion/early EOF.
            activeDeck = incomingDeck
            applySleepBoundary()
            activeEffects = incomingEffects
            SceneSpectrum.active = activeEffects.processor.spectrum
            activeSessionPlayer = incomingSessionPlayer
            standbyDeck = outgoingDeck
            standbyEffects = outgoingEffects
            standbySessionPlayer = if (outgoingDeck === deckA) sessionPlayerA else sessionPlayerB

            fadingOutDeck = outgoingDeck
            fadingOutEffects = outgoingEffects
            isTransitionActive = true
            preloadedTarget = null
            preloadedPlan = null

            // Trim outgoing deck to its single playing item so early EOF never advances to track B.
            if (outgoingIndex + 1 < outgoingDeck.mediaItemCount) {
                outgoingDeck.removeMediaItems(outgoingIndex + 1, outgoingDeck.mediaItemCount)
            }
            if (outgoingIndex > 0) {
                outgoingDeck.removeMediaItems(0, outgoingIndex)
            }
            outgoingDeck.repeatMode = Player.REPEAT_MODE_OFF

            session?.setPlayer(activeSessionPlayer)
            activeSessionPlayer.notifyShuffleModeChanged(app.shuffleMode.value != ShuffleMode.Off)
            snapshotActiveQueue()
            publishEffectsTimeline(activeEffects, activeDeck.currentTimeline)
            activeEffects.onItemTransition(audibleEffectsKey(targetItem))

            beginListeningTrack(
                targetItem,
                initialDurationMs = incomingDeck.duration.takeIf { it != C.TIME_UNSET && it > 0L }
                    ?: songCache[targetItem.mediaId]?.duration
                    ?: 0L,
            )
            listening.reset(
                maxOf(incomingDeck.currentPosition, incomingStartMs),
                SystemClock.elapsedRealtime(),
                System.currentTimeMillis(),
                true,
            )
        } finally {
            suppressActiveCallbacks = false
        }

        val durationMs = (effectiveDurationSec * 1000.0).toLong().coerceAtLeast(250L)
        transitionEndElapsedMs = SystemClock.elapsedRealtime() + durationMs
        MixSceneStore.start(
            startElapsedMs = transitionEndElapsedMs - durationMs,
            durationMs = durationMs,
            mode = app.effectsSettings.state.value.transitionMode,
            planKind = plan.kind,
            outgoing = mixSceneTrackFor(outgoingItem),
            incoming = mixSceneTrackFor(targetItem),
        )

        DiagnosticsLog.info(
            TAG,
            mixLogLine(plan, analysisCache[outgoingItem.mediaId], analysisCache[targetItem.mediaId], lagSec, endingListener.level),
        )

        publish()
        scope.launch { persist() }

        // M1: hold initialPlaybackRate for rateHoldSec (adjusted for lag), then linearly ramp to targetPlaybackRate in rateRecoverSec.
        speedRampJob?.cancel()
        speedRampJob = null
        val startRate = plan.incomingInitialRate
        val targetRate = plan.targetPlaybackRate
        if (plan.kind == TransitionKind.Beatmatch && abs(startRate - targetRate) > 0.002) {
            val holdSec = minOf((plan.rateHoldSec - lagSec).coerceAtLeast(0.0), effectiveDurationSec)
            val holdMs = (holdSec * 1000.0).toLong()
            val recoverMs = (plan.rateRecoverSec.coerceAtLeast(0.0) * 1000.0).toLong()
            speedRampJob = scope.launch {
                if (activeDeck === incomingDeck) {
                    incomingDeck.playbackParameters = PlaybackParameters(startRate.toFloat(), 1.0f)
                }
                val holdStart = SystemClock.elapsedRealtime()
                val quick = alignBeatmatch(plan, outgoingDeck, incomingDeck, startRate, durationMs / 4)
                val held = SystemClock.elapsedRealtime() - holdStart
                if (!quick && holdMs > held) delay(holdMs - held)
                if (recoverMs > 0L) {
                    val rampStart = SystemClock.elapsedRealtime()
                    while (isActive) {
                        val elapsed = SystemClock.elapsedRealtime() - rampStart
                        val t = (elapsed.toDouble() / recoverMs.toDouble()).coerceIn(0.0, 1.0)
                        val rate = startRate + (targetRate - startRate) * t
                        if (activeDeck === incomingDeck) {
                            incomingDeck.playbackParameters = PlaybackParameters(rate.toFloat(), 1.0f)
                        }
                        if (t >= 1.0) break
                        delay(40)
                    }
                }
                if (activeDeck === incomingDeck) {
                    incomingDeck.playbackParameters = if (abs(targetRate - 1.0) <= 0.002) {
                        PlaybackParameters.DEFAULT
                    } else {
                        PlaybackParameters(targetRate.toFloat(), 1.0f)
                    }
                }
            }
        }

        transitionCompletionJob?.cancel()
        transitionCompletionJob = scope.launch {
            delay(durationMs)
            completeTransition()
        }
    }

    /** Seconds the incoming song runs ahead of its beat; NaN when either player stopped. Median, because positions jitter. */
    private suspend fun beatmatchOffset(plan: TransitionPlan, outgoing: Player, incoming: Player, rate: Double): Double {
        val offsets = DoubleArray(7)
        for (i in offsets.indices) {
            if (activeDeck !== incoming || fadingOutDeck !== outgoing || !outgoing.isPlaying || !incoming.isPlaying) return Double.NaN
            val expected = plan.incomingStartSec + (outgoing.currentPosition / 1000.0 - plan.outgoingStartSec) * rate
            offsets[i] = incoming.currentPosition / 1000.0 - expected
            delay(20)
        }
        offsets.sort()
        return offsets[offsets.size / 2]
    }

    /**
     * Two players never start exactly together: corrects the difference while the incoming song is still quiet. Speed changes
     * sound only after the AudioTrack buffer, so it applies one correction of known length and measures again. True when the
     * songs were still apart and the mix was shortened to a quick fade.
     */
    private suspend fun alignBeatmatch(plan: TransitionPlan, outgoing: Player, incoming: Player, rate: Double, quarterMs: Long): Boolean {
        val start = SystemClock.elapsedRealtime()
        delay(ALIGN_SETTLE_MS)
        val before = beatmatchOffset(plan, outgoing, incoming, rate)
        if (before.isNaN()) return false
        DiagnosticsLog.info(TAG, "mix.start offsetMs=${(before * 1000).toInt()}")
        startLeadSec = (startLeadSec - before / 2).coerceIn(0.0, 0.25)
        val factor = alignmentRate(before)
        if (factor == 1.0) return false
        incoming.playbackParameters = PlaybackParameters((rate * factor).toFloat(), 1.0f)
        val neededMs = (abs(before / (factor - 1)) * 1000).toLong()
        val leftMs = quarterMs - (SystemClock.elapsedRealtime() - start) - ALIGN_SETTLE_MS
        delay(minOf(neededMs, leftMs.coerceAtLeast(ALIGN_SETTLE_MS)))
        if (activeDeck !== incoming) return false
        incoming.playbackParameters = PlaybackParameters(rate.toFloat(), 1.0f)
        delay(ALIGN_SETTLE_MS)
        val after = beatmatchOffset(plan, outgoing, incoming, rate)
        DiagnosticsLog.info(TAG, "mix.align beforeMs=${(before * 1000).toInt()} afterMs=${if (after.isNaN()) "-" else (after * 1000).toInt()}")
        if (after.isNaN() || abs(after) <= ALIGN_GIVE_UP_SECONDS) return false
        shortenTransition(outgoing)
        return true
    }

    /** Ends the current overlap as a one-second fade. */
    private fun shortenTransition(outgoing: Player) {
        if (!isTransitionActive || fadingOutDeck !== outgoing) return
        activeEffects.clearMixTransition(QUICK_FADE_MS.toDouble())
        transitionEndElapsedMs = SystemClock.elapsedRealtime() + QUICK_FADE_MS
        transitionCompletionJob?.cancel()
        transitionCompletionJob = scope.launch {
            val from = outgoing.volume
            for (step in 1..QUICK_FADE_STEPS) {
                delay(QUICK_FADE_MS / QUICK_FADE_STEPS)
                outgoing.volume = from * (QUICK_FADE_STEPS - step) / QUICK_FADE_STEPS
            }
            completeTransition()
        }
    }

    private fun completeTransition() {
        if (!isTransitionActive) return
        transitionCompletionJob = null

        // M1: do not cancel speedRampJob or reset activeDeck.playbackParameters here;
        // the post-overlap recovery ramp continues after the outgoing deck is retired.
        activeEffects.clearMixTransition(10.0)
        activeEffects.setForceLimiter(false)

        fadingOutDeck?.let { deck ->
            deck.playWhenReady = false
            deck.stop()
            deck.clearMediaItems()
            deck.playbackParameters = PlaybackParameters.DEFAULT
            deck.volume = 1f
        }
        fadingOutEffects?.clearMixTransition(0.0)
        fadingOutEffects?.setForceLimiter(false)

        fadingOutDeck = null
        fadingOutEffects = null
        isTransitionActive = false
        MixSceneStore.clear()
    }

    private fun onOutgoingEndedEarly() {
        if (!isTransitionActive) return
        val remainingMs = (transitionEndElapsedMs - SystemClock.elapsedRealtime()).coerceAtLeast(10L)
        transitionCompletionJob?.cancel()
        transitionCompletionJob = null

        fadingOutDeck?.let { deck ->
            deck.playWhenReady = false
            deck.stop()
            deck.clearMediaItems()
            deck.playbackParameters = PlaybackParameters.DEFAULT
            deck.volume = 1f
        }
        fadingOutEffects?.clearMixTransition(0.0)
        fadingOutEffects?.setForceLimiter(false)
        fadingOutDeck = null
        fadingOutEffects = null
        isTransitionActive = false
        MixSceneStore.clear()

        activeEffects.clearMixTransition(minOf(180.0, maxOf(10.0, remainingMs.toDouble())))
        activeEffects.setForceLimiter(false)

        // M1: keep any active post-overlap recovery ramp running even after the outgoing deck ends early.
        if (speedRampJob?.isActive != true) {
            activeDeck.playbackParameters = PlaybackParameters.DEFAULT
        }
    }

    private fun cancelPreloadOnly() {
        if (preloadedTarget == null && preloadedPlan == null) return
        if (!isTransitionActive) {
            standbyDeck.playWhenReady = false
            standbyDeck.stop()
            standbyDeck.clearMediaItems()
            standbyDeck.playbackParameters = PlaybackParameters.DEFAULT
            standbyEffects.clearMixTransition(0.0)
            standbyEffects.setForceLimiter(false)
        }
        preloadedTarget = null
        preloadedPlan = null
    }

    private fun cancelTransitionAndPreload() {
        val wasTransitionActive = isTransitionActive
        speedRampJob?.cancel()
        speedRampJob = null
        transitionCompletionJob?.cancel()
        transitionCompletionJob = null

        if (::activeDeck.isInitialized) {
            activeDeck.playbackParameters = PlaybackParameters.DEFAULT
            activeEffects.clearMixTransition(10.0)
            activeEffects.setForceLimiter(false)
        }

        fadingOutDeck?.let { deck ->
            deck.volume = 0f
            deck.playWhenReady = false
            deck.stop()
            deck.clearMediaItems()
            deck.playbackParameters = PlaybackParameters.DEFAULT
            deck.volume = 1f
        }
        fadingOutEffects?.clearMixTransition(0.0)
        fadingOutEffects?.setForceLimiter(false)
        fadingOutDeck = null
        fadingOutEffects = null
        isTransitionActive = false
        if (wasTransitionActive) {
            MixSceneStore.clear()
        }

        cancelPreloadOnly()
    }

    // ---- Timeline, Telemetry & Snapshot Persistence ----

    private fun audibleVideoIdOfItem(item: MediaItem?): String? {
        if (item == null || !item.mediaId.startsWith("youtube:")) return null
        return item.mediaMetadata.extras?.getString(EXTRA_AUDIBLE_VIDEO_ID)
            ?.takeIf { it.isNotBlank() }
            ?: item.mediaId.removePrefix("youtube:")
    }

    private fun itemMatchesAudibleVideoId(item: MediaItem, targetId: String): Boolean {
        if (audibleVideoIdOfItem(item) != targetId) return false
        val local = item.localConfiguration ?: return false
        return local.uri.toString() == "openfy://youtube/$targetId" &&
            local.customCacheKey == "youtube:$targetId"
    }

    private fun rebuildItemForVideoModeIfNeeded(item: MediaItem, song: Song): MediaItem? {
        if (song.source != "youtube") return null
        val targetId = VideoModeStore.audibleVideoId(song) ?: return null
        if (itemMatchesAudibleVideoId(item, targetId)) return null
        return mediaItem(
            song = song,
            contextOverrideJson = item.mediaMetadata.extras?.getString("openfy.context"),
            queueId = queueIdOf(item),
        )
    }

    private fun audibleEffectsKey(item: MediaItem?): String? {
        if (item == null) return null
        if (!item.mediaId.startsWith("youtube:")) return item.mediaId
        val audibleId = audibleVideoIdOfItem(item) ?: return item.mediaId
        return "youtube:$audibleId"
    }

    private suspend fun resolveSongForItem(item: MediaItem): Song? {
        songCache[item.mediaId]?.let { return it }
        return withContext(Dispatchers.IO) {
            app.database.library().song(item.mediaId)
        }?.also { song ->
            songCache[song.id] = song
            fetchedSongIds.add(song.id)
        }
    }

    private suspend fun warmYouTubeSongs(mediaIds: Iterable<String>) {
        val missing = mediaIds.filter { it.startsWith("youtube:") && !songCache.containsKey(it) }.distinct()
        if (missing.isEmpty()) return
        withContext(Dispatchers.IO) {
            missing.chunked(500).forEach { chunk ->
                app.database.library().songsByIds(chunk).forEach { song ->
                    songCache[song.id] = song
                    fetchedSongIds.add(song.id)
                }
            }
        }
    }

    private fun nextQueueMediaItemIndex(): Int? {
        if (!::activeDeck.isInitialized) return null
        val count = activeDeck.mediaItemCount
        val curIndex = activeDeck.currentMediaItemIndex
        if (count <= 0 || curIndex !in 0 until count) return null
        return when {
            activeDeck.repeatMode == Player.REPEAT_MODE_ONE -> null
            curIndex + 1 < count -> curIndex + 1
            activeDeck.repeatMode == Player.REPEAT_MODE_ALL && count > 1 -> 0
            else -> null
        }
    }

    private fun nextQueueMediaItem(): MediaItem? =
        nextQueueMediaItemIndex()?.let { activeDeck.getMediaItemAt(it) }

    private suspend fun refreshItemsForVideoMode(items: List<MediaItem>): List<MediaItem> {
        warmYouTubeSongs(items.map { it.mediaId })
        return items.map { item ->
            val song = songCache[item.mediaId] ?: return@map item
            rebuildItemForVideoModeIfNeeded(item, song) ?: item
        }
    }

    private suspend fun reconcileNonCurrentQueueItems(filterMediaId: String? = null) {
        if (!::activeDeck.isInitialized || activeDeck.mediaItemCount == 0) return
        val countBefore = activeDeck.mediaItemCount
        val idsToWarm = buildList {
            for (i in 0 until countBefore) {
                val mediaId = activeDeck.getMediaItemAt(i).mediaId
                if (mediaId.startsWith("youtube:") && (filterMediaId == null || mediaId == filterMediaId)) {
                    add(mediaId)
                }
            }
        }
        if (idsToWarm.isEmpty()) return
        warmYouTubeSongs(idsToWarm)

        val count = activeDeck.mediaItemCount
        if (count == 0) return
        val curIdx = activeDeck.currentMediaItemIndex
        val items = List(count) { activeDeck.getMediaItemAt(it) }
        val updated = ArrayList<MediaItem>(count)
        var beforeChanged = false
        var afterChanged = false
        var invalidatedPreload = false

        for (i in 0 until count) {
            val item = items[i]
            val matchesFilter = filterMediaId == null || item.mediaId == filterMediaId
            val rebuilt = if (i != curIdx && matchesFilter) {
                songCache[item.mediaId]?.let { song -> rebuildItemForVideoModeIfNeeded(item, song) }
            } else {
                null
            }
            if (rebuilt != null) {
                updated.add(rebuilt)
                if (preloadedTarget?.queueId == queueIdOf(item)) {
                    invalidatedPreload = true
                }
                if (curIdx !in 0 until count || i < curIdx) beforeChanged = true else afterChanged = true
            } else {
                updated.add(item)
            }
        }

        if (!beforeChanged && !afterChanged) return
        if (invalidatedPreload) cancelPreloadOnly()

        suppressActiveCallbacks = true
        try {
            if (curIdx !in 0 until count) {
                activeDeck.replaceMediaItems(0, count, updated)
            } else {
                if (beforeChanged && curIdx > 0) {
                    activeDeck.replaceMediaItems(0, curIdx, updated.subList(0, curIdx).toList())
                }
                if (afterChanged && curIdx + 1 < count) {
                    activeDeck.replaceMediaItems(curIdx + 1, count, updated.subList(curIdx + 1, count).toList())
                }
            }
            activeDeck.resetUnshuffledOrder()
            snapshotActiveQueue()
        } finally {
            suppressActiveCallbacks = false
        }
    }

    private fun reconcileNextQueueItemIfNeeded(nextSong: Song) {
        if (!::activeDeck.isInitialized || activeDeck.mediaItemCount == 0) return
        val curIdx = activeDeck.currentMediaItemIndex
        val nextIdx = nextQueueMediaItemIndex() ?: return
        if (nextIdx == curIdx) return
        val nextItem = activeDeck.getMediaItemAt(nextIdx)
        if (nextItem.mediaId != nextSong.id) return
        val rebuilt = rebuildItemForVideoModeIfNeeded(nextItem, nextSong) ?: return
        if (preloadedTarget?.queueId == queueIdOf(nextItem)) {
            cancelPreloadOnly()
        }
        suppressActiveCallbacks = true
        try {
            activeDeck.replaceMediaItem(nextIdx, rebuilt)
            activeDeck.resetUnshuffledOrder()
            snapshotActiveQueue()
        } finally {
            suppressActiveCallbacks = false
        }
    }

    private fun syncNextQueueItemForVideoMode() {
        if (!::activeDeck.isInitialized || activeDeck.mediaItemCount == 0) return
        scope.launch {
            restore?.join()
            val nextItem = nextQueueMediaItem() ?: return@launch
            val nextSong = resolveSongForItem(nextItem) ?: return@launch
            if (nextSong.source == "youtube") {
                reconcileNextQueueItemIfNeeded(nextSong)
                if (VideoModeStore.videoMode.value && uiInForeground) {
                    VideoModeStore.resolveAhead(null, nextSong, inForeground = true)
                }
            }
        }
    }

    private fun syncVideoStoreForCurrentItem(resolveInForeground: Boolean) {
        videoTrackJob?.cancel()
        if (!::activeDeck.isInitialized || activeDeck.mediaItemCount == 0) {
            currentAudibleVideoIdSnapshot = null
            VideoModeStore.onCurrentSongChanged(null, null, null)
            musicVideoController?.syncNow()
            return
        }
        val item = activeDeck.currentMediaItem ?: run {
            currentAudibleVideoIdSnapshot = null
            VideoModeStore.onCurrentSongChanged(null, null, null)
            musicVideoController?.syncNow()
            return
        }
        val qid = queueIdOf(item)
        val mediaId = item.mediaId
        val audibleOnDeck = audibleVideoIdOfItem(item)
        currentAudibleVideoIdSnapshot = audibleOnDeck

        videoTrackJob = scope.launch {
            val song = resolveSongForItem(item)
            val nextSong = nextQueueMediaItem()?.let { resolveSongForItem(it) }
            val currentItem = if (activeDeck.mediaItemCount > 0) activeDeck.currentMediaItem else null
            if (currentItem == null || currentItem.mediaId != mediaId || queueIdOf(currentItem) != qid) {
                return@launch
            }
            VideoModeStore.onCurrentSongChanged(song, qid, audibleOnDeck)

            if (nextSong != null && nextSong.source == "youtube") {
                reconcileNextQueueItemIfNeeded(nextSong)
            }

            if (song != null && song.source == "youtube") {
                val songVideoId = song.id.removePrefix("youtube:")
                val targetAudible = VideoModeStore.audibleVideoId(song)
                if (targetAudible != null && !itemMatchesAudibleVideoId(currentItem, targetAudible)) {
                    val posMs = activeDeck.currentPosition.coerceAtLeast(0L)
                    val revertingToSong = targetAudible == songVideoId
                    if (revertingToSong || MusicVideoSync.shouldLateSwitch(posMs / 1000.0)) {
                        switchRecording(posMs)
                        if (VideoModeStore.videoMode.value && resolveInForeground && uiInForeground) {
                            VideoModeStore.resolveAhead(song, nextSong, inForeground = true)
                        }
                        return@launch
                    }
                }
                if (VideoModeStore.videoMode.value && resolveInForeground && uiInForeground) {
                    VideoModeStore.resolveAhead(song, nextSong, inForeground = true)
                }
            } else if (VideoModeStore.videoMode.value && resolveInForeground && uiInForeground) {
                VideoModeStore.resolveAhead(null, nextSong, inForeground = true)
            }
            musicVideoController?.syncNow()
        }
    }

    private suspend fun handleVideoModeChanged(enabled: Boolean) {
        if (!enabled) videoStart.release()
        if (enabled) {
            failedPreloadKey = null
            cachedNextRound = null
            cancelTransitionAndPreload()
        }
        updateMixesTransitions()
        if (!::activeDeck.isInitialized || activeDeck.mediaItemCount == 0) {
            currentAudibleVideoIdSnapshot = null
            VideoModeStore.refreshLoadedVideo(null)
            musicVideoController?.syncNow()
            return
        }
        reconcileNonCurrentQueueItems()

        val item = activeDeck.currentMediaItem ?: return
        val qid = queueIdOf(item)
        val song = resolveSongForItem(item) ?: return
        val nextSong = nextQueueMediaItem()?.let { resolveSongForItem(it) }
        val currentItem = if (activeDeck.mediaItemCount > 0) activeDeck.currentMediaItem else null
        if (currentItem == null || queueIdOf(currentItem) != qid || currentItem.mediaId != item.mediaId) return

        if (song.source != "youtube") {
            currentAudibleVideoIdSnapshot = null
            VideoModeStore.onCurrentSongChanged(song, qid, null)
            musicVideoController?.syncNow()
            if (!enabled) {
                monitorTransition()
            }
            return
        }
        val beforeAudible = audibleVideoIdOfItem(currentItem)
        val targetAudible = VideoModeStore.audibleVideoId(song)
        if (enabled && uiInForeground) {
            VideoModeStore.resolveAhead(song, nextSong, inForeground = true)
        }
        if (targetAudible != null && !itemMatchesAudibleVideoId(currentItem, targetAudible)) {
            switchRecording(activeDeck.currentPosition)
        } else {
            currentAudibleVideoIdSnapshot = beforeAudible
            VideoModeStore.onCurrentSongChanged(song, qid, beforeAudible)
            musicVideoController?.syncNow()
        }
        if (!enabled) {
            monitorTransition()
        }
    }

    private suspend fun handleVideoResolved(videoId: String) {
        if (!::activeDeck.isInitialized || activeDeck.mediaItemCount == 0) return
        if (!VideoModeStore.videoMode.value) return

        val initialItem = activeDeck.currentMediaItem ?: return
        val initialQid = queueIdOf(initialItem)
        val initialSongVideoId = initialItem.mediaId.takeIf { it.startsWith("youtube:") }?.removePrefix("youtube:")
        if (initialSongVideoId == videoId) {
            val song = resolveSongForItem(initialItem)
            val liveItem = if (activeDeck.mediaItemCount > 0) activeDeck.currentMediaItem else null
            if (song != null && liveItem != null && queueIdOf(liveItem) == initialQid && liveItem.mediaId == initialItem.mediaId) {
                val counterpart = VideoModeStore.videoCounterpart(song)
                val currentAudible = audibleVideoIdOfItem(liveItem)
                currentAudibleVideoIdSnapshot = currentAudible
                val posMs = activeDeck.currentPosition.coerceAtLeast(0L)
                val counterpartId = counterpart?.videoId
                if (counterpartId != null && !itemMatchesAudibleVideoId(liveItem, counterpartId)) {
                    if (MusicVideoSync.shouldLateSwitch(posMs / 1000.0)) {
                        switchRecording(posMs)
                    } else {
                        // >= 5 s: keep current song audio and do not show an out-of-sync counterpart video.
                        VideoModeStore.refreshLoadedVideo(currentAudible)
                        musicVideoController?.syncNow()
                    }
                } else {
                    VideoModeStore.refreshLoadedVideo(currentAudible)
                    musicVideoController?.syncNow()
                }
            }
        }

        reconcileNonCurrentQueueItems(filterMediaId = "youtube:$videoId")
    }

    private suspend fun handleVideoFailureSwitchBack(song: Song) {
        if (!::activeDeck.isInitialized || activeDeck.mediaItemCount == 0) return
        val item = activeDeck.currentMediaItem ?: return
        if (item.mediaId == song.id) {
            val currentAudible = audibleVideoIdOfItem(item)
            val songVideoId = song.id.removePrefix("youtube:")
            if (currentAudible != null && currentAudible != songVideoId) {
                switchRecording(activeDeck.currentPosition)
            } else {
                VideoModeStore.refreshLoadedVideo(currentAudible)
                musicVideoController?.syncNow()
            }
        }
        reconcileNonCurrentQueueItems(filterMediaId = song.id)
    }

    /**
     * Replaces the active queue item's recording (song <-> counterpart) at the mapped position
     * without recreating [MediaSession] or double-counting plays in listening telemetry.
     */
    private suspend fun switchRecording(fromPositionMs: Long) {
        if (activeDeck.mediaItemCount == 0) return
        val idx = activeDeck.currentMediaItemIndex
        if (idx !in 0 until activeDeck.mediaItemCount) return
        val initialItem = activeDeck.getMediaItemAt(idx)
        val qid = queueIdOf(initialItem)
        val song = resolveSongForItem(initialItem) ?: return
        if (song.source != "youtube") return

        // Re-read live index and queueId after suspension so a user skip is never undone.
        val liveIdx = activeDeck.currentMediaItemIndex
        if (liveIdx != idx || liveIdx !in 0 until activeDeck.mediaItemCount) return
        val currentItem = activeDeck.getMediaItemAt(liveIdx)
        if (queueIdOf(currentItem) != qid || currentItem.mediaId != initialItem.mediaId) return

        val contextJson = currentItem.mediaMetadata.extras?.getString("openfy.context")
        val newItem = mediaItem(song, contextOverrideJson = contextJson, queueId = qid)
        val toAudibleId = audibleVideoIdOfItem(newItem)
        if (toAudibleId != null && itemMatchesAudibleVideoId(currentItem, toAudibleId)) {
            currentAudibleVideoIdSnapshot = toAudibleId
            VideoModeStore.refreshLoadedVideo(toAudibleId)
            musicVideoController?.syncNow()
            return
        }

        val fromDurationSec = activeDeck.duration.takeIf { it != C.TIME_UNSET && it > 0L }?.let { it / 1000.0 }
            ?: currentItem.mediaMetadata.extras?.let { extras ->
                if (extras.containsKey(EXTRA_AUDIBLE_DURATION_SEC)) extras.getDouble(EXTRA_AUDIBLE_DURATION_SEC) else null
            }?.takeIf { it.isFinite() && it > 0.0 }
            ?: song.duration.takeIf { it > 0L }?.let { it / 1000.0 }
        val toDurationSec = newItem.mediaMetadata.extras?.let { extras ->
            if (extras.containsKey(EXTRA_AUDIBLE_DURATION_SEC)) extras.getDouble(EXTRA_AUDIBLE_DURATION_SEC) else null
        }?.takeIf { it.isFinite() && it > 0.0 }
            ?: song.duration.takeIf { it > 0L }?.let { it / 1000.0 }

        val safeFromMs = fromPositionMs.coerceAtLeast(0L)
        val mappedSec = MusicVideoSync.mapPosition(safeFromMs / 1000.0, fromDurationSec, toDurationSec)
        val targetPosMs = (mappedSec * 1000.0).toLong().coerceAtLeast(0L)

        // Checkpoint telemetry up to `safeFromMs` before switching; keep `qualified` so plays never double-count.
        recordListening(position = safeFromMs, duration = lastDuration, forceFlush = true)
        cancelTransitionAndPreload()

        val wasPlayWhenReady = videoStart.pending || activeDeck.playWhenReady || activeDeck.isPlaying
        videoStart.cancel()
        val wasPreparedOrPlaying = wasPlayWhenReady || activeDeck.playbackState != Player.STATE_IDLE
        val updatedQueue = List(activeDeck.mediaItemCount) { i ->
            if (i == idx) newItem else activeDeck.getMediaItemAt(i)
        }

        suppressActiveCallbacks = true
        try {
            if (VideoModeStore.videoMode.value && uiInForeground) {
                toAudibleId?.let(app::prepareMusicVideo)
                activeDeck.pause()
            }
            activeDeck.setMediaItems(updatedQueue, idx, targetPosMs)
            activeDeck.resetUnshuffledOrder()
            if (wasPreparedOrPlaying) {
                activeDeck.prepare()
            }
            if (wasPlayWhenReady && requestAudioFocus()) {
                startSelectedRecording(newItem)
            } else {
                activeDeck.playWhenReady = false
            }
            snapshotActiveQueue()
            publishEffectsTimeline(activeEffects, activeDeck.currentTimeline)
            activeEffects.onItemTransition(audibleEffectsKey(newItem))
            lastDuration = toDurationSec?.let { (it * 1000.0).toLong() } ?: 0L
            listening.reset(targetPosMs, SystemClock.elapsedRealtime(), System.currentTimeMillis(), wasPlayWhenReady)
        } finally {
            suppressActiveCallbacks = false
        }

        currentAudibleVideoIdSnapshot = toAudibleId
        VideoModeStore.onCurrentSongChanged(song, qid, toAudibleId)
        musicVideoController?.syncNow()
        publish()
        scope.launch { persist() }
    }

    private fun persistedSongPositionMs(item: MediaItem?, posMs: Long): Long {
        val safePosMs = posMs.coerceAtLeast(0L)
        if (item == null || !item.mediaId.startsWith("youtube:")) return safePosMs
        val songVideoId = item.mediaId.removePrefix("youtube:")
        val audibleId = audibleVideoIdOfItem(item) ?: return safePosMs
        if (audibleId == songVideoId) return safePosMs
        val clipDurationSec = activeDeck.duration.takeIf { it != C.TIME_UNSET && it > 0L }?.let { it / 1000.0 }
            ?: item.mediaMetadata.extras?.let { extras ->
                if (extras.containsKey(EXTRA_AUDIBLE_DURATION_SEC)) extras.getDouble(EXTRA_AUDIBLE_DURATION_SEC) else null
            }?.takeIf { it.isFinite() && it > 0.0 }
        val songDurationSec = songCache[item.mediaId]?.duration?.takeIf { it > 0L }?.let { it / 1000.0 }
        val mappedSec = MusicVideoSync.mapPosition(safePosMs / 1000.0, clipDurationSec, songDurationSec)
        return (mappedSec * 1000.0).toLong().coerceAtLeast(0L)
    }

    /** Maps every period of the queue to its audible recording so the renderer's stream boundaries pick the right gain. */
    private fun publishEffectsTimeline(effects: EffectsController, timeline: Timeline) {
        val map = HashMap<Any, String>()
        val window = Timeline.Window()
        val effectIds = ArrayList<String>()
        val songIds = ArrayList<String>()
        for (w in 0 until timeline.windowCount) {
            timeline.getWindow(w, window)
            val songKey = window.mediaItem.mediaId
            val effectKey = audibleEffectsKey(window.mediaItem) ?: songKey
            songIds += songKey
            effectIds += effectKey
            for (p in window.firstPeriodIndex..window.lastPeriodIndex) map[timeline.getUidOfPeriod(p)] = effectKey
        }
        effects.onTimeline(map)
        val unknown = effects.missing(effectIds.distinct())
        if (unknown.isNotEmpty()) app.scope.launch {
            runCatching {
                unknown.chunked(500).forEach { chunk ->
                    val found = app.database.library().loudnessOf(chunk).associateBy { it.id }
                    // Songs without a measurement are remembered as unknown so the queue is not queried again.
                    chunk.forEach { id ->
                        found[id]?.let { effects.setLoudness(id, LoudnessInfo(it.loudnessLufs, it.truePeakDb)) }
                            ?: effects.setLoudnessIfAbsent(id, LoudnessInfo(null, null))
                    }
                }
            }
        }
        warmSongsAsync(songIds)
    }

    private fun publish() {
        notificationRepeat.value = activeDeck.repeatMode
        app.nowPlaying.value = NowPlaying(activeDeck.currentMediaItem?.mediaId, activeDeck.isPlaying, active = true)
        updateMixesTransitions()
    }

    private fun beginListeningTrack(item: MediaItem?, initialDurationMs: Long = 0L) {
        songId = item?.mediaId
        listening = ListeningClock()
        lastDuration = initialDurationMs
        recordedRecent = false
        playbackContext = item?.mediaMetadata?.extras?.getString("openfy.context").orEmpty()
        activeSession = item?.let { media ->
            val meta = media.mediaMetadata
            ActiveSessionTracker(
                songId = media.mediaId,
                contextJson = TelemetryCodec.sanitizeWireContext(playbackContext),
                fallbackTitle = meta.title?.toString(),
                fallbackArtist = meta.artist?.toString(),
                fallbackAlbum = meta.albumTitle?.toString(),
                fallbackArtwork = meta.artworkUri?.toString(),
            )
        }
    }

    private fun resetClock() {
        if (::activeDeck.isInitialized) {
            listening.reset(
                activeDeck.currentPosition,
                SystemClock.elapsedRealtime(),
                System.currentTimeMillis(),
                activeDeck.isPlaying,
            )
        }
    }

    private fun recordListening(
        position: Long = activeDeck.currentPosition,
        duration: Long = activeDeck.duration.coerceAtLeast(0),
        forceFlush: Boolean = false,
    ) {
        val id = songId ?: return
        val at = System.currentTimeMillis()
        if (duration > 0) lastDuration = duration
        val (days, counted) = listening.sample(position, lastDuration, SystemClock.elapsedRealtime(), at, activeDeck.isPlaying)
        val recent = if (days.isNotEmpty() && !recordedRecent) {
            runCatching { Json.decodeFromString<RecentContext>(playbackContext).copy(lastPlayedAt = at) }.getOrNull()
        } else null
        if (recent != null) recordedRecent = true
        val shouldFlush: Boolean
        val now = SystemClock.elapsedRealtime()
        synchronized(batcher) {
            if (days.isNotEmpty()) {
                batcher.accumulate(days, id, counted, at, recent)
            }
            val session = activeSession?.takeIf { it.songId == id }
            if (session != null && (days.isNotEmpty() || counted)) {
                session.record(days, counted, at, lastDuration)
                if (forceFlush) {
                    session.drainSnapshot()?.let(batcher::stageSession)
                }
            }
            shouldFlush = batcher.shouldFlush(counted, now, forceFlush) ||
                (session != null && session.dirty && (counted || now - batcher.lastFlushAt >= 15_000L))
        }
        if (shouldFlush) flushListening()
    }

    private suspend fun buildSessionRow(
        dao: LibraryDao,
        deviceId: String,
        snap: PendingSessionSnapshot,
    ): ListeningSessionRow? {
        val song = songCache[snap.songId] ?: dao.song(snap.songId) ?: run {
            if (!snap.songId.startsWith("youtube:")) return null
            Song(
                id = snap.songId,
                title = snap.fallbackTitle?.takeIf { it.isNotBlank() } ?: snap.songId.removePrefix("youtube:"),
                artist = snap.fallbackArtist.orEmpty(),
                album = snap.fallbackAlbum.orEmpty(),
                duration = snap.durationMs ?: 0L,
                artwork = snap.fallbackArtwork?.takeIf { it.startsWith("https://") },
                source = "youtube",
            )
        }
        val (trackKey, entryObj) = TelemetryCodec.trackEntryForSong(song, snap.durationMs) ?: return null
        val existing = dao.session(snap.id)
        // An older snapshot must never overwrite a newer one (restored or reordered flushes).
        if (existing != null && snap.sequence <= existing.sequence) return null
        val priorSynced = existing?.syncedSequence ?: 0
        val cleanDuration = snap.durationMs?.takeIf { it in 1L..86_400_000L }
        val cleanQualified = snap.qualifiedAt?.takeIf { q ->
            cleanDuration != null && snap.listenedMs.toDouble() >= cleanDuration * 0.9 && q in snap.startedAt..snap.updatedAt
        }
        return ListeningSessionRow(
            id = snap.id,
            deviceId = deviceId,
            sequence = snap.sequence,
            trackKey = trackKey,
            entryJson = entryObj.toString(),
            startedAt = snap.startedAt,
            updatedAt = snap.updatedAt,
            durationMs = cleanDuration,
            listenedMs = snap.listenedMs,
            daysJson = TelemetryCodec.encodeDays(snap.days),
            qualifiedAt = cleanQualified,
            contextJson = snap.contextJson,
            synthetic = false,
            remote = false,
            syncedSequence = priorSynced,
        )
    }

    private fun flushListening(blocking: Boolean = false) {
        val now = SystemClock.elapsedRealtime()
        val (toFlush, recentToFlush, sessionsToFlush) = synchronized(batcher) {
            activeSession?.drainSnapshot()?.let(batcher::stageSession)
            if (batcher.isEmpty) return
            batcher.drain(now)
        }
        val action: suspend () -> Unit = {
            flushMutex.withLock {
                try {
                    var wroteSession = false
                    app.database.withTransaction {
                        val dao = app.database.library()
                        toFlush.values.forEach { pending ->
                            val key = "${pending.day}:${pending.songId}"
                            val prior = dao.listening(key) ?: ListeningRow(key, pending.songId, pending.day)
                            dao.putListening(
                                prior.copy(
                                    listenedMs = prior.listenedMs + pending.listenedMs,
                                    plays = prior.plays + pending.plays,
                                    lastPlayedAt = maxOf(prior.lastPlayedAt, pending.lastPlayedAt),
                                )
                            )
                        }
                        if (sessionsToFlush.isNotEmpty()) {
                            val deviceId = dao.meta(TelemetrySync.DEVICE_ID_KEY)
                                ?.takeIf { runCatching { UUID.fromString(it) }.isSuccess }
                                ?: UUID.randomUUID().toString().also { dao.putMeta(SyncMeta(TelemetrySync.DEVICE_ID_KEY, it)) }
                            for (snap in sessionsToFlush) {
                                val row = buildSessionRow(dao, deviceId, snap) ?: continue
                                dao.upsertSession(row)
                                wroteSession = true
                            }
                        }
                        if (recentToFlush != null) {
                            dao.putMeta(SyncMeta("recent:${recentToFlush.kind}:${recentToFlush.id}", Json.encodeToString(recentToFlush)))
                            dao.recents().mapNotNull { runCatching { Json.decodeFromString<RecentContext>(it) }.getOrNull() }
                                .sortedByDescending { it.lastPlayedAt }.drop(64)
                                .forEach { dao.deleteMeta("recent:${it.kind}:${it.id}") }
                        }
                    }
                    if (wroteSession) app.telemetry.notifyLocalChange()
                } catch (error: Throwable) {
                    if (error is CancellationException) throw error
                    synchronized(batcher) { batcher.restore(toFlush, recentToFlush, sessionsToFlush) }
                }
            }
        }
        if (blocking) {
            runCatching { runBlocking(Dispatchers.IO) { kotlinx.coroutines.withTimeout(2000) { action() } } }
        } else {
            app.scope.launch { action() }
        }
    }

    private suspend fun persist() = persistMutex.withLock {
        if (restore?.isActive == true || activeDeck.mediaItemCount == 0) return@withLock
        val revision = queueRevision
        val prior = lastSnapshot
        val count = activeDeck.mediaItemCount
        val index = activeDeck.currentMediaItemIndex
        val pos = persistedSongPositionMs(activeDeck.currentMediaItem, activeDeck.currentPosition)
        val repeat = activeDeck.repeatMode
        val mode = app.shuffleMode.value
        // Only the clock normally changes between checkpoints. No traversal of the Media3
        // timeline, JSON allocation or copying the original order on that path.
        val current = if (prior != null && revision == persistedRevision && count == prior.count) {
            prior.copy(index = index, position = pos, repeat = repeat,
                shuffle = mode != ShuffleMode.Off, shuffleMode = mode.wire)
        } else {
            val items = List(count) { activeDeck.getMediaItemAt(it) }
            val order = originalQueueIds.toList()
            QueueSnapshotState(
                count = count, index = index, position = pos, repeat = repeat,
                shuffle = mode != ShuffleMode.Off, shuffleMode = mode.wire,
                queueIds = items.map { it.mediaId },
                contexts = items.map { it.mediaMetadata.extras?.getString("openfy.context") },
                originalQueue = order.mapNotNull { qid ->
                    originalSongByQueueId[qid] ?: items.firstOrNull { queueIdOf(it) == qid }?.mediaId
                },
                queueInstanceIds = items.map(::queueIdOf),
                originalOrder = order,
            )
        }
        val id = snapshotId
        if (prior != null && id != null && current.isIdentical(prior.copy(position = pos))) {
            if (pos != prior.position) playbackProgress.edit { it[progressKey] = "$id:$pos" }
        } else {
            // Commit the new identity with the queue. A crash between files or a restored
            // backup must never apply an older track's position to this snapshot.
            val newId = UUID.randomUUID().toString()
            val snapshot = withContext(Dispatchers.Default) {
                current.encode(newId)
            }
            preferences.edit { it[SNAPSHOT] = snapshot }
            snapshotId = newId
        }
        persistedRevision = revision
        lastSnapshot = current
    }

    override fun onGetSession(controllerInfo: MediaSession.ControllerInfo): MediaLibrarySession? = session

    override fun onTaskRemoved(rootIntent: Intent?) {
        // Swiping the app away from Recents is how users close it, sounding or paused: always stop, so
        // onDestroy clears NowPlaying.active and the wallpaper falls back to its still image either way.
        stopSelf()
    }

    override fun onDestroy() {
        EffectsAudioRenderer.steady = false
        videoStart.cancel()
        cancelRecovery()
        SleepTimerStore.set(SleepTimerState.Off)
        if (app.playbackCommands === playbackBridge) {
            app.playbackCommands = null
        }
        app.nextRound.value = emptyList()
        if (noisyReceiverRegistered) {
            runCatching { unregisterReceiver(becomingNoisyReceiver) }
            noisyReceiverRegistered = false
        }
        cancelTransitionAndPreload()
        MixSceneStore.clear()
        MixSceneStore.setMixesTransitions(false)
        abandonAudioFocus()
        if (::deckBEffects.isInitialized) {
            app.effects.removeLoudnessPeer(deckBEffects)
        }
        SceneSpectrum.active = null
        app.effects.clearMixTransition(0.0)
        app.effects.setForceLimiter(false)

        if (::activeDeck.isInitialized) {
            recordListening(forceFlush = true)
            flushListening(blocking = true)
        }
        app.nowPlaying.value = app.nowPlaying.value.copy(playing = false, active = false)
        videoTrackJob?.cancel()
        musicVideoController?.destroy()
        musicVideoController = null
        VideoModeStore.unbind(videoDelegate)
        scope.cancel()
        session?.release()
        if (::deckA.isInitialized) deckA.release()
        if (::deckB.isInitialized) deckB.release()
        super.onDestroy()
    }

    companion object {
        private const val TAG = "PlaybackService"
        // Safety nets: both loops are normally woken by an event.
        private const val CHECKPOINT_IDLE_MS = 60_000L
        private const val MONITOR_IDLE_MS = 5_000L
        /** Time for a speed change to be heard, and for the positions of a new player to settle. */
        private const val ALIGN_SETTLE_MS = 500L
        private const val QUICK_FADE_MS = 1000L
        private const val QUICK_FADE_STEPS = 25
        private const val EXTRA_AUDIBLE_VIDEO_ID = "openfy.audibleVideoId"
        private const val EXTRA_AUDIBLE_DURATION_SEC = "openfy.audibleDurationSec"
        val SNAPSHOT = stringPreferencesKey("playback.v3")

        fun mediaItem(
            song: Song,
            contextOverrideJson: String? = null,
            queueId: String = UUID.randomUUID().toString(),
            allowCounterpart: Boolean = true,
        ): MediaItem {
            val counterpart = if (allowCounterpart && song.source == "youtube") {
                VideoModeStore.videoCounterpart(song)
            } else {
                null
            }
            val songVideoId = if (song.source == "youtube") song.id.removePrefix("youtube:") else null
            val audibleVideoId = counterpart?.videoId ?: songVideoId
            val audibleDurationSec = counterpart?.duration
                ?: song.duration.takeIf { it > 0L }?.let { it / 1000.0 }
            val uri = if (song.source == "local") {
                Uri.fromFile(File(requireNotNull(song.path)))
            } else {
                Uri.parse("openfy://youtube/${requireNotNull(audibleVideoId)}")
            }
            val cacheKey = if (counterpart?.videoId != null) {
                "youtube:${counterpart.videoId}"
            } else {
                song.id
            }
            return MediaItem.Builder()
                .setMediaId(song.id)
                .setUri(uri)
                .setCustomCacheKey(cacheKey)
                .setMediaMetadata(
                    MediaMetadata.Builder()
                        .setTitle(song.title)
                        .setArtist(song.artist)
                        .setAlbumTitle(song.album)
                        .setExtras(
                            Bundle().apply {
                                putString(
                                    "openfy.context",
                                    contextOverrideJson ?: Json.encodeToString(
                                        RecentContext("song", song.id, song.title, song.artist, song.artwork)
                                    ),
                                )
                                putString("openfy.queueId", queueId)
                                if (audibleVideoId != null) {
                                    putString(EXTRA_AUDIBLE_VIDEO_ID, audibleVideoId)
                                }
                                if (audibleDurationSec != null && audibleDurationSec.isFinite() && audibleDurationSec > 0.0) {
                                    putDouble(EXTRA_AUDIBLE_DURATION_SEC, audibleDurationSec)
                                }
                            }
                        )
                        .setArtworkUri(
                            song.artwork?.let {
                                if (it.startsWith("https:")) Uri.parse(app.openfy.android.ui.ArtworkUrls.large(it))
                                else Uri.fromFile(File(it))
                            }
                        )
                        .build()
                )
                .build()
        }

        fun withContext(item: MediaItem, context: JsonObject): MediaItem {
            val existingQid = item.mediaMetadata.extras?.getString("openfy.queueId")
            val extras = Bundle(item.mediaMetadata.extras ?: Bundle()).apply {
                putString("openfy.context", context.toString())
                if (!existingQid.isNullOrBlank()) putString("openfy.queueId", existingQid)
            }
            return item.buildUpon()
                .setMediaMetadata(item.mediaMetadata.buildUpon().setExtras(extras).build())
                .build()
        }
    }
}

@UnstableApi
private class DeckSessionPlayer(
    private val service: PlaybackService,
    private val exo: ExoPlayer,
) : ForwardingPlayer(exo) {
    private val listeners = CopyOnWriteArraySet<Player.Listener>()

    override fun addListener(listener: Player.Listener) {
        listeners.add(listener)
        super.addListener(listener)
    }

    override fun removeListener(listener: Player.Listener) {
        listeners.remove(listener)
        super.removeListener(listener)
    }

    fun notifyShuffleModeChanged(enabled: Boolean) {
        val events = Player.Events(FlagSet.Builder().add(Player.EVENT_SHUFFLE_MODE_ENABLED_CHANGED).build())
        for (listener in listeners) {
            listener.onShuffleModeEnabledChanged(enabled)
            listener.onEvents(this, events)
        }
    }

    override fun getShuffleModeEnabled(): Boolean = service.currentShuffleEnabled

    override fun setShuffleModeEnabled(shuffleModeEnabled: Boolean) {
        service.onExternalSetShuffleEnabled(shuffleModeEnabled)
    }

    override fun getNextMediaItemIndex(): Int = exo.nextMediaItemIndex

    override fun setMediaItems(mediaItems: List<MediaItem>) =
        service.onPlayerSetMediaItems(exo, mediaItems, 0, 0L)

    override fun setMediaItems(mediaItems: List<MediaItem>, resetPosition: Boolean) =
        service.onPlayerSetMediaItems(
            exo,
            mediaItems,
            if (resetPosition) 0 else exo.currentMediaItemIndex,
            if (resetPosition) 0L else exo.currentPosition,
        )

    override fun setMediaItems(mediaItems: List<MediaItem>, startIndex: Int, startPositionMs: Long) =
        service.onPlayerSetMediaItems(exo, mediaItems, startIndex, startPositionMs)

    override fun setMediaItem(mediaItem: MediaItem) =
        service.onPlayerSetMediaItems(exo, listOf(mediaItem), 0, 0L)

    override fun setMediaItem(mediaItem: MediaItem, startPositionMs: Long) =
        service.onPlayerSetMediaItems(exo, listOf(mediaItem), 0, startPositionMs)

    override fun setMediaItem(mediaItem: MediaItem, resetPosition: Boolean) =
        service.onPlayerSetMediaItems(
            exo,
            listOf(mediaItem),
            if (resetPosition) 0 else exo.currentMediaItemIndex,
            if (resetPosition) 0L else exo.currentPosition,
        )

    override fun addMediaItem(mediaItem: MediaItem) =
        service.onPlayerAddMediaItems(exo, exo.mediaItemCount, listOf(mediaItem))

    override fun addMediaItem(index: Int, mediaItem: MediaItem) =
        service.onPlayerAddMediaItems(exo, index, listOf(mediaItem))

    override fun addMediaItems(mediaItems: List<MediaItem>) =
        service.onPlayerAddMediaItems(exo, exo.mediaItemCount, mediaItems)

    override fun addMediaItems(index: Int, mediaItems: List<MediaItem>) =
        service.onPlayerAddMediaItems(exo, index, mediaItems)

    override fun removeMediaItem(index: Int) =
        service.onPlayerRemoveMediaItems(exo, index, index + 1)

    override fun removeMediaItems(fromIndex: Int, toIndex: Int) =
        service.onPlayerRemoveMediaItems(exo, fromIndex, toIndex)

    override fun moveMediaItem(currentIndex: Int, newIndex: Int) =
        service.onPlayerMoveMediaItems(exo, currentIndex, currentIndex + 1, newIndex)

    override fun moveMediaItems(fromIndex: Int, toIndex: Int, newIndex: Int) =
        service.onPlayerMoveMediaItems(exo, fromIndex, toIndex, newIndex)

    override fun replaceMediaItem(index: Int, mediaItem: MediaItem) =
        service.onPlayerReplaceMediaItems(exo, index, index + 1, listOf(mediaItem))

    override fun replaceMediaItems(fromIndex: Int, toIndex: Int, mediaItems: List<MediaItem>) =
        service.onPlayerReplaceMediaItems(exo, fromIndex, toIndex, mediaItems)

    override fun clearMediaItems() = service.onPlayerClearMediaItems(exo)

    override fun seekTo(positionMs: Long) =
        service.onPlayerSeekTo(exo, exo.currentMediaItemIndex, positionMs)

    override fun seekTo(mediaItemIndex: Int, positionMs: Long) =
        service.onPlayerSeekTo(exo, mediaItemIndex, positionMs)

    override fun seekToDefaultPosition() =
        service.onPlayerSeekTo(exo, exo.currentMediaItemIndex, C.TIME_UNSET)

    override fun seekToDefaultPosition(mediaItemIndex: Int) =
        service.onPlayerSeekTo(exo, mediaItemIndex, C.TIME_UNSET)

    override fun seekBack() = service.onPlayerSeekBy(exo, -exo.seekBackIncrement)

    override fun seekForward() = service.onPlayerSeekBy(exo, exo.seekForwardIncrement)

    override fun seekToNext() = service.onPlayerSeekToNext(exo)

    override fun seekToNextMediaItem() = service.onPlayerSeekToNext(exo)

    override fun seekToPrevious() = service.onPlayerSeekToPrevious(exo, mediaItemOnly = false)

    override fun seekToPreviousMediaItem() = service.onPlayerSeekToPrevious(exo, mediaItemOnly = true)

    override fun play() = service.onPlayerSetPlayWhenReady(exo, true)

    override fun pause() = service.onPlayerSetPlayWhenReady(exo, false)

    override fun setPlayWhenReady(playWhenReady: Boolean) =
        service.onPlayerSetPlayWhenReady(exo, playWhenReady)

    override fun setRepeatMode(repeatMode: Int) =
        service.onPlayerSetRepeatMode(exo, repeatMode)

    override fun stop() = service.onPlayerStop(exo)
}
