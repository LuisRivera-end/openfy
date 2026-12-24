package app.openfy.android.playback

import android.content.Context
import androidx.datastore.preferences.core.booleanPreferencesKey
import androidx.datastore.preferences.core.edit
import app.openfy.android.preferences
import app.openfy.android.OpenfyApplication
import app.openfy.android.data.Song
import app.openfy.android.lyrics.hasInternetConnection
import app.openfy.android.provider.MusicVideoMatch
import app.openfy.android.provider.ProviderException
import app.openfy.android.provider.ProviderTimeoutException
import app.openfy.android.provider.YouTubeArtistRef
import app.openfy.android.provider.YouTubeSongRef
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import java.io.IOException
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicBoolean

internal interface VideoPlaybackDelegate {
    fun onVideoModeChanged(enabled: Boolean)
    fun onVideoResolvedForActiveSong(videoId: String)
    fun onVideoFailureSwitchBack(song: Song)
    fun currentAudibleVideoId(): String?
}

/**
 * Process-scoped session state for Music Video mode.
 * Lives outside ViewModels so rotation and activity recreation never reset caches,
 * failed video IDs, or the active mode toggle.
 */
internal class VideoModeState(
    private val scopeProvider: () -> CoroutineScope,
    private val resolverProvider: () -> (suspend (YouTubeSongRef) -> MusicVideoMatch),
    private val internetProvider: () -> Boolean,
    private val clock: () -> Long = System::currentTimeMillis,
    private val resolverDispatcher: kotlinx.coroutines.CoroutineDispatcher = Dispatchers.IO,
) {
    private val json = Json { ignoreUnknownKeys = true }

    private val _videoMode = MutableStateFlow(false)
    val videoMode: StateFlow<Boolean> = _videoMode.asStateFlow()

    private val _access = MutableStateFlow(VideoAccess.Stream)
    val access: StateFlow<VideoAccess> = _access.asStateFlow()

    /** The network or the consent changed: the clip starts or gives way to the song. */
    fun setAccess(value: VideoAccess) {
        if (_access.value == value) return
        _access.value = value
        if (!_videoMode.value) return
        delegate?.onVideoModeChanged(true) ?: refreshLoadedVideo(audibleVideoIdOnDeck = null)
    }

    private val _videoCaptions = MutableStateFlow(false)
    val videoCaptions: StateFlow<Boolean> = _videoCaptions.asStateFlow()

    private val _loadedVideo = MutableStateFlow<MusicVideoMatch?>(null)
    val loadedVideo: StateFlow<MusicVideoMatch?> = _loadedVideo.asStateFlow()

    private val _videoFailed = MutableStateFlow(false)
    val videoFailed: StateFlow<Boolean> = _videoFailed.asStateFlow()

    private val _resolving = MutableStateFlow<Set<String>>(emptySet())
    val resolving: StateFlow<Set<String>> = _resolving.asStateFlow()

    private val _resolvedVideoIds = MutableStateFlow<Set<String>>(emptySet())
    val resolvedVideoIds: StateFlow<Set<String>> = _resolvedVideoIds.asStateFlow()

    private val _failedVideoIds = MutableStateFlow<Set<String>>(emptySet())
    val failedVideoIds: StateFlow<Set<String>> = _failedVideoIds.asStateFlow()

    val videoMatches = ConcurrentHashMap<String, MusicVideoMatch>()
    val videoMisses = ConcurrentHashMap<String, Long>()
    private val videoTypeCache = ConcurrentHashMap<String, Pair<String, String?>>()

    private val inFlightLock = Any()
    private val inFlight = HashMap<String, Deferred<MusicVideoMatch?>>()
    private val failedLock = Any()
    private val resolvedLock = Any()
    private val queueLock = Any()
    private val queuePending = ArrayDeque<Song>()
    private val queueActive = HashSet<String>()

    @Volatile private var delegate: VideoPlaybackDelegate? = null
    @Volatile private var currentSong: Song? = null
    @Volatile private var currentEntryKey: String? = null

    fun attachDelegate(playbackDelegate: VideoPlaybackDelegate) {
        delegate = playbackDelegate
    }

    fun detachDelegate(playbackDelegate: VideoPlaybackDelegate) {
        if (delegate === playbackDelegate) {
            delegate = null
        }
    }

    fun setVideoCaptions(enabled: Boolean) {
        _videoCaptions.value = enabled
    }

    fun toggleVideoCaptions() {
        _videoCaptions.value = !_videoCaptions.value
    }

    fun setVideoMode(enabled: Boolean) {
        if (_videoMode.value == enabled) return
        _videoMode.value = enabled
        if (!enabled) {
            synchronized(queueLock) {
                queuePending.clear()
            }
        }
        val activeDelegate = delegate
        if (activeDelegate != null) {
            activeDelegate.onVideoModeChanged(enabled)
        } else {
            refreshLoadedVideo(audibleVideoIdOnDeck = null)
        }
    }

    fun songToYouTubeRef(song: Song): YouTubeSongRef? {
        if (song.source != "youtube") return null
        val videoId = song.id.removePrefix("youtube:")
        if (videoId.isBlank()) return null

        val obj = runCatching { json.parseToJsonElement(song.metadata).jsonObject }.getOrNull()
        val title = runCatching { obj?.get("title")?.jsonPrimitive?.contentOrNull }.getOrNull()
            ?.takeIf { it.isNotBlank() } ?: song.title
        val artists = runCatching {
            obj?.get("artists")?.jsonArray
                ?.mapNotNull { it.jsonPrimitive.contentOrNull?.takeIf(String::isNotBlank) }
                ?.takeIf { it.isNotEmpty() }
        }.getOrNull() ?: song.artist.split(",").map { it.trim() }.filter { it.isNotEmpty() }
        val album = runCatching { obj?.get("album")?.jsonPrimitive?.contentOrNull }.getOrNull()
            ?: song.album.takeIf { it.isNotBlank() }
        val artwork = runCatching { obj?.get("artwork")?.jsonPrimitive?.contentOrNull }.getOrNull()
            ?: song.artwork
        val duration = runCatching { obj?.get("duration")?.jsonPrimitive?.doubleOrNull }.getOrNull()
            ?.takeIf { it.isFinite() && it > 0.0 }
            ?: song.duration.takeIf { it > 0L }?.let { it / 1000.0 }
        val artistRefs = obj?.get("artistRefs")?.let { elem ->
            runCatching { json.decodeFromJsonElement<List<YouTubeArtistRef>>(elem) }.getOrNull()
        }
        val albumId = runCatching { obj?.get("albumId")?.jsonPrimitive?.contentOrNull }.getOrNull()
            ?: song.albumId
        val videoType = runCatching { obj?.get("videoType")?.jsonPrimitive?.contentOrNull }.getOrNull()

        return YouTubeSongRef(
            videoId = videoId,
            title = title,
            artists = artists,
            album = album,
            artwork = artwork,
            duration = duration,
            artistRefs = artistRefs,
            albumId = albumId,
            videoType = videoType,
        )
    }

    fun videoTypeOf(song: Song?): String? {
        if (song == null || song.source != "youtube") return null
        val metadata = song.metadata
        if (metadata.isBlank()) return null
        val cached = videoTypeCache[song.id]
        if (cached != null && (cached.first === metadata || cached.first == metadata)) {
            return cached.second
        }
        val parsed = runCatching {
            json.parseToJsonElement(metadata).jsonObject["videoType"]?.jsonPrimitive?.contentOrNull
        }.getOrNull()
        videoTypeCache[song.id] = metadata to parsed
        return parsed
    }

    fun videoMatch(song: Song?): MusicVideoMatch? {
        if (song == null || song.source != "youtube") return null
        val songVideoId = song.id.removePrefix("youtube:").takeIf { it.isNotBlank() } ?: return null
        val cached = videoMatches[songVideoId] ?: if (MusicVideoSync.isSelfVideo(videoTypeOf(song))) {
            MusicVideoMatch(
                videoId = songVideoId,
                duration = song.duration.takeIf { it > 0L }?.let { it / 1000.0 },
                kind = "self",
            )
        } else {
            null
        }
        val usable = MusicVideoSync.usableMatch(cached, _failedVideoIds.value)
        return usable?.takeIf { !it.videoId.isNullOrBlank() }
    }

    /** Returns the counterpart match when Video mode is active, online, and the clip has not failed. */
    fun videoCounterpart(song: Song?): MusicVideoMatch? {
        if (!_videoMode.value || !internetProvider() || _access.value != VideoAccess.Stream) return null
        val match = videoMatch(song) ?: return null
        return match.takeIf { it.kind == "counterpart" }
    }

    /** Returns the YouTube video ID whose audio should play for [song] (counterpart or song itself). */
    fun audibleVideoId(song: Song?): String? {
        if (song == null || song.source != "youtube") return null
        return videoCounterpart(song)?.videoId ?: song.id.removePrefix("youtube:").takeIf { it.isNotBlank() }
    }

    /** Returns the clip shown in Video mode when online and not failed, or `null` to show cover art. */
    fun videoShownFor(song: Song?): MusicVideoMatch? {
        if (!_videoMode.value || !internetProvider() || _access.value != VideoAccess.Stream) return null
        return videoMatch(song)
    }

    /** Whether the «Canción | Vídeo» switch should be offered for [song]. */
    fun isVideoOptionAvailable(song: Song?): Boolean {
        if (song == null || song.source != "youtube") return false
        return _videoMode.value || (internetProvider() && _access.value != VideoAccess.Blocked && videoMatch(song) != null)
    }

    fun isResolving(song: Song?): Boolean {
        if (song == null || song.source != "youtube") return false
        val videoId = song.id.removePrefix("youtube:")
        return videoId in _resolving.value
    }

    /**
     * Returns `true` when [songVideoId] has a cached match (including no-clip) or any recorded
     * miss (even if expired, so presentation never flickers back to pending).
     */
    fun isResolvedVideoId(songVideoId: String?): Boolean {
        if (songVideoId.isNullOrBlank()) return false
        return videoMatches.containsKey(songVideoId) || videoMisses.containsKey(songVideoId)
    }

    /** Returns `true` when [song] already has a resolution result or a recorded miss. */
    fun isResolved(song: Song?): Boolean {
        if (song == null || song.source != "youtube") return false
        val songVideoId = song.id.removePrefix("youtube:").takeIf { it.isNotBlank() } ?: return false
        return isResolvedVideoId(songVideoId)
    }

    /**
     * Returns `true` when [songVideoId] has no cached match and either has never missed or its
     * cached miss has expired past [MISS_TTL_MS] and is eligible to be re-requested.
     */
    fun needsResolution(songVideoId: String?): Boolean {
        if (songVideoId.isNullOrBlank()) return false
        if (videoMatches.containsKey(songVideoId)) return false
        val lastMiss = videoMisses[songVideoId] ?: return true
        return clock() - lastMiss >= MISS_TTL_MS
    }

    /** Returns the raw resolved clip video ID for [songVideoId], ignoring session failure filters. */
    fun rawMatchVideoId(songVideoId: String?): String? {
        if (songVideoId.isNullOrBlank()) return null
        return videoMatches[songVideoId]?.videoId?.takeIf { it.isNotBlank() }
    }

    private fun markResolvedId(videoId: String) {
        synchronized(resolvedLock) {
            val current = _resolvedVideoIds.value
            if (videoId !in current) {
                _resolvedVideoIds.value = current + videoId
            }
        }
    }

    private fun completedNull(): Deferred<MusicVideoMatch?> =
        CompletableDeferred<MusicVideoMatch?>().apply { complete(null) }

    fun resolve(song: Song): Deferred<MusicVideoMatch?> {
        val ref = songToYouTubeRef(song) ?: return completedNull()
        videoMatches[ref.videoId]?.let { return CompletableDeferred(it) }

        // Only OMV is treated as self-video; UGC is never self-video.
        if (MusicVideoSync.isSelfVideo(ref.videoType)) {
            val self = MusicVideoMatch(videoId = ref.videoId, duration = ref.duration, kind = "self")
            videoMatches[ref.videoId] = self
            markResolvedId(ref.videoId)
            notifyResolved(ref.videoId)
            return CompletableDeferred(self)
        }
        if (ref.videoType == "UGC") {
            val none = MusicVideoMatch(videoId = null, duration = null, kind = null)
            videoMatches[ref.videoId] = none
            markResolvedId(ref.videoId)
            notifyResolved(ref.videoId)
            return CompletableDeferred(none)
        }

        val now = clock()
        val lastMiss = videoMisses[ref.videoId]
        if (!internetProvider() || (lastMiss != null && now - lastMiss < MISS_TTL_MS)) {
            return completedNull()
        }

        synchronized(inFlightLock) {
            inFlight[ref.videoId]?.let { existing ->
                if (existing.isActive) return existing
            }
            val currentResolving = _resolving.value
            if (ref.videoId !in currentResolving) {
                _resolving.value = currentResolving + ref.videoId
            }
            lateinit var deferred: Deferred<MusicVideoMatch?>
            deferred = scopeProvider().async(resolverDispatcher, start = kotlinx.coroutines.CoroutineStart.LAZY) {
                try {
                    val result = resolveWithRetries(ref)
                    if (result != null) {
                        videoMatches[ref.videoId] = result
                        videoMisses.remove(ref.videoId)
                        markResolvedId(ref.videoId)
                        notifyResolved(ref.videoId)
                    } else {
                        videoMisses[ref.videoId] = clock()
                        markResolvedId(ref.videoId)
                    }
                    result
                } finally {
                    synchronized(inFlightLock) {
                        if (inFlight[ref.videoId] === deferred) {
                            inFlight.remove(ref.videoId)
                        }
                        if (!inFlight.containsKey(ref.videoId)) {
                            val active = _resolving.value
                            if (ref.videoId in active) {
                                _resolving.value = active - ref.videoId
                            }
                        }
                    }
                }
            }
            inFlight[ref.videoId] = deferred
            deferred.start()
            return deferred
        }
    }

    fun resolveAhead(current: Song?, next: Song?, inForeground: Boolean) {
        if (!_videoMode.value || !inForeground) return
        if (current != null && current.source == "youtube") {
            resolve(current)
        }
        if (next != null && next.source == "youtube") {
            resolve(next)
        }
    }

    /**
     * Schedules lazy video resolution for currently visible queue items with at most
     * [MAX_QUEUE_CONCURRENT] concurrent resolutions in FIFO order.
     * Deduplicates against in-flight, cached matches, and recent misses, and drops queued
     * (not-yet-started) items that are no longer in [songs].
     */
    fun resolveQueueVideos(songs: List<Song>) {
        synchronized(queueLock) {
            if (!_videoMode.value || !internetProvider()) {
                queuePending.clear()
                return
            }
            val desired = LinkedHashMap<String, Song>()
            for (song in songs) {
                if (song.source != "youtube") continue
                val id = song.id.removePrefix("youtube:")
                if (id.isBlank() || id in desired) continue
                if (id in queueActive || shouldSkipQueueResolve(id)) continue
                desired[id] = song
            }
            val retained = ArrayDeque<Song>()
            val seen = HashSet<String>()
            for (queued in queuePending) {
                val id = queued.id.removePrefix("youtube:")
                if (id in desired && seen.add(id)) {
                    retained.addLast(desired.getValue(id))
                }
            }
            for ((id, song) in desired) {
                if (seen.add(id)) {
                    retained.addLast(song)
                }
            }
            queuePending.clear()
            queuePending.addAll(retained)
        }
        drainQueue()
    }

    private fun shouldSkipQueueResolve(videoId: String): Boolean {
        if (!needsResolution(videoId)) return true
        return synchronized(inFlightLock) { inFlight[videoId]?.isActive == true }
    }

    private fun drainQueue() {
        while (true) {
            val nextPair: Pair<String, Song> = synchronized(queueLock) {
                if (!_videoMode.value || !internetProvider()) {
                    queuePending.clear()
                    return
                }
                if (queueActive.size >= MAX_QUEUE_CONCURRENT) return
                var picked: Pair<String, Song>? = null
                while (queuePending.isNotEmpty()) {
                    val candidate = queuePending.removeFirst()
                    val id = candidate.id.removePrefix("youtube:")
                    if (id.isBlank() || id in queueActive || shouldSkipQueueResolve(id)) continue
                    queueActive.add(id)
                    picked = id to candidate
                    break
                }
                picked ?: return
            }
            val (videoId, song) = nextPair
            val deferred = try {
                resolve(song)
            } catch (ce: CancellationException) {
                synchronized(queueLock) { queueActive.remove(videoId) }
                throw ce
            } catch (_: Throwable) {
                synchronized(queueLock) { queueActive.remove(videoId) }
                continue
            }
            if (deferred.isCompleted) {
                synchronized(queueLock) { queueActive.remove(videoId) }
            } else {
                var registered = false
                try {
                    deferred.invokeOnCompletion {
                        synchronized(queueLock) { queueActive.remove(videoId) }
                        runCatching { drainQueue() }
                    }
                    registered = true
                } finally {
                    if (!registered) {
                        synchronized(queueLock) { queueActive.remove(videoId) }
                    }
                }
            }
        }
    }

    fun onCurrentSongChanged(song: Song?, queueId: String?, audibleVideoIdOnDeck: String? = null) {
        val nextKey = song?.let { "${it.id}:${queueId.orEmpty()}" }
        if (nextKey != currentEntryKey) {
            currentEntryKey = nextKey
            _videoFailed.value = false
        }
        currentSong = song
        refreshLoadedVideo(audibleVideoIdOnDeck)
    }

    fun refreshLoadedVideo(audibleVideoIdOnDeck: String? = delegate?.currentAudibleVideoId()) {
        val song = currentSong
        val shown = videoShownFor(song)
        _loadedVideo.value = when {
            shown == null -> null
            shown.kind == "self" -> shown
            audibleVideoIdOnDeck != null && audibleVideoIdOnDeck != shown.videoId -> null
            else -> shown
        }
    }

    /**
     * Records a definitive video failure for this session.
     * - If [videoId] belongs to the current song and is playing as its counterpart, asks the service
     *   to switch audio back to the song recording.
     * - If it was a self-video, audio is left untouched.
     * - If the user has already moved to another track, only remembers the ID.
     */
    fun markVideoFailed(videoId: String) {
        if (videoId.isBlank()) return
        val song = currentSong
        val songVideoId = song?.takeIf { it.source == "youtube" }?.id?.removePrefix("youtube:")
        val rawMatch = songVideoId?.let { videoMatches[it] }
        val belongs = song != null && songVideoId != null && (
            rawMatch?.videoId == videoId ||
                (MusicVideoSync.isSelfVideo(videoTypeOf(song)) && songVideoId == videoId)
            )
        val activeAudibleId = delegate?.currentAudibleVideoId()
        val wasAudibleCounterpart = belongs && _videoMode.value &&
            rawMatch?.kind == "counterpart" &&
            (activeAudibleId == videoId || videoCounterpart(song)?.videoId == videoId)

        synchronized(failedLock) {
            if (videoId !in _failedVideoIds.value) {
                _failedVideoIds.value = _failedVideoIds.value + videoId
            }
        }

        if (!belongs) return
        _videoFailed.value = true
        if (wasAudibleCounterpart) {
            delegate?.onVideoFailureSwitchBack(song)
        }
        refreshLoadedVideo(delegate?.currentAudibleVideoId())
    }

    private fun notifyResolved(videoId: String) {
        val activeDelegate = delegate
        if (activeDelegate != null) {
            activeDelegate.onVideoResolvedForActiveSong(videoId)
        } else {
            val activeSongId = currentSong?.takeIf { it.source == "youtube" }?.id?.removePrefix("youtube:")
            if (activeSongId == videoId) {
                refreshLoadedVideo(audibleVideoIdOnDeck = null)
            }
        }
    }

    private suspend fun resolveWithRetries(ref: YouTubeSongRef): MusicVideoMatch? {
        val resolver = resolverProvider()
        var attempt = 0
        while (true) {
            try {
                return resolver(ref)
            } catch (ce: CancellationException) {
                throw ce
            } catch (timeout: ProviderTimeoutException) {
                return null
            } catch (error: ProviderException) {
                val retryable = error.statusCode in RETRYABLE_STATUS_CODES
                if (!retryable || attempt >= MusicVideoSync.RETRIES) return null
                attempt++
                delay(RESOLVE_RETRY_DELAY_MS)
            } catch (_: IOException) {
                if (attempt >= MusicVideoSync.RETRIES) return null
                attempt++
                delay(RESOLVE_RETRY_DELAY_MS)
            } catch (_: Throwable) {
                return null
            }
        }
    }

    companion object {
        internal const val MISS_TTL_MS = 5 * 60_000L
        internal const val MAX_QUEUE_CONCURRENT = 2
        private const val RESOLVE_RETRY_DELAY_MS = 1500L
        private val RETRYABLE_STATUS_CODES = setOf(408, 425, 502, 503, 504)
    }
}

/**
 * Process-wide singleton holding session state for Music Video mode.
 * Never store this in a ViewModel; UI components observe its [StateFlow] properties directly.
 */
object VideoModeStore {
    private val fallbackScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    @Volatile private var appContext: OpenfyApplication? = null

    private val state = VideoModeState(
        scopeProvider = { appContext?.scope ?: fallbackScope },
        resolverProvider = {
            val app = appContext
            if (app != null) {
                // Use catalog `provider` rather than `audioProvider` so multi-call video discovery
                // never contends with active audio or video stream QuickJS resolution.
                { ref -> app.provider.resolveMusicVideo(ref) }
            } else {
                { MusicVideoMatch() }
            }
        },
        internetProvider = { appContext?.let { hasInternetConnection(it) } ?: false },
    )

    val videoMode: StateFlow<Boolean> get() = state.videoMode
    val videoCaptions: StateFlow<Boolean> get() = state.videoCaptions
    val loadedVideo: StateFlow<MusicVideoMatch?> get() = state.loadedVideo
    val videoFailed: StateFlow<Boolean> get() = state.videoFailed
    val resolving: StateFlow<Set<String>> get() = state.resolving
    val resolvedVideoIds: StateFlow<Set<String>> get() = state.resolvedVideoIds
    val failedVideoIds: StateFlow<Set<String>> get() = state.failedVideoIds

    val access: StateFlow<VideoAccess> get() = state.access
    @Volatile internal var network = VideoNetwork.Unmetered
        private set
    private val consentKey = booleanPreferencesKey("videoMeteredConsent")
    private val watching = AtomicBoolean()

    fun ensureInitialized(context: Context) {
        if (appContext == null) {
            appContext = context.applicationContext as? OpenfyApplication
        }
        appContext?.let(::watchAccess)
    }

    private fun watchAccess(app: OpenfyApplication) {
        if (!watching.compareAndSet(false, true)) return
        network = videoNetwork(app)
        state.setAccess(MusicVideoSync.access(network, consent = false))
        app.scope.launch(Dispatchers.Main) {
            combine(videoNetworkChanges(app), app.preferences.data.map { it[consentKey] == true }) { current, consent -> current to consent }
                .collect { (current, consent) ->
                    network = current
                    state.setAccess(MusicVideoSync.access(current, consent))
                }
        }
    }

    fun authorizeMetered(app: OpenfyApplication) {
        app.scope.launch { app.preferences.edit { it[consentKey] = true } }
    }

    internal fun bind(app: OpenfyApplication, delegate: VideoPlaybackDelegate) {
        appContext = app
        watchAccess(app)
        state.attachDelegate(delegate)
    }

    internal fun unbind(delegate: VideoPlaybackDelegate) {
        state.detachDelegate(delegate)
    }

    fun setVideoMode(enabled: Boolean) = state.setVideoMode(enabled)

    fun setVideoCaptions(enabled: Boolean) = state.setVideoCaptions(enabled)

    fun toggleVideoCaptions() = state.toggleVideoCaptions()

    fun songToYouTubeRef(song: Song): YouTubeSongRef? = state.songToYouTubeRef(song)

    fun videoTypeOf(song: Song?): String? = state.videoTypeOf(song)

    fun videoMatch(song: Song?): MusicVideoMatch? = state.videoMatch(song)

    fun videoCounterpart(song: Song?): MusicVideoMatch? = state.videoCounterpart(song)

    fun audibleVideoId(song: Song?): String? = state.audibleVideoId(song)

    fun videoShownFor(song: Song?): MusicVideoMatch? = state.videoShownFor(song)

    fun isVideoOptionAvailable(song: Song?): Boolean = state.isVideoOptionAvailable(song)

    fun isResolving(song: Song?): Boolean = state.isResolving(song)

    fun isResolved(song: Song?): Boolean = state.isResolved(song)

    fun isResolvedVideoId(songVideoId: String?): Boolean = state.isResolvedVideoId(songVideoId)

    fun needsResolution(songVideoId: String?): Boolean = state.needsResolution(songVideoId)

    fun rawMatchVideoId(songVideoId: String?): String? = state.rawMatchVideoId(songVideoId)

    fun resolve(song: Song): Deferred<MusicVideoMatch?> = state.resolve(song)

    fun resolveQueueVideos(songs: List<Song>) = state.resolveQueueVideos(songs)

    internal fun resolveAhead(current: Song?, next: Song?, inForeground: Boolean) =
        state.resolveAhead(current, next, inForeground)

    internal fun onCurrentSongChanged(song: Song?, queueId: String?, audibleVideoIdOnDeck: String? = null) =
        state.onCurrentSongChanged(song, queueId, audibleVideoIdOnDeck)

    internal fun refreshLoadedVideo(audibleVideoIdOnDeck: String? = null) =
        state.refreshLoadedVideo(audibleVideoIdOnDeck)

    fun markVideoFailed(videoId: String) = state.markVideoFailed(videoId)

    internal fun isKnownFailed(videoId: String): Boolean = videoId in state.failedVideoIds.value
}
