package app.openfy.android.ui

import app.openfy.android.social.SocialState
import android.app.Application
import android.content.ComponentName
import android.content.Context
import android.net.ConnectivityManager
import android.os.Bundle
import android.net.Network
import android.net.NetworkCapabilities
import androidx.compose.runtime.mutableStateMapOf
import androidx.core.content.ContextCompat
import androidx.datastore.preferences.core.Preferences
import androidx.datastore.preferences.core.booleanPreferencesKey
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import androidx.media3.common.*
import androidx.media3.session.MediaController
import androidx.media3.session.SessionToken
import androidx.room.withTransaction
import app.openfy.android.themePreferences
import app.openfy.android.downloads.KeptAlbum
import app.openfy.android.downloads.KeptAlbums
import app.openfy.android.OpenfyApplication
import app.openfy.android.WallpaperFps
import app.openfy.android.data.*
import app.openfy.android.lyrics.LyricsRepository
import app.openfy.android.lyrics.hasInternetConnection
import app.openfy.android.playback.AudioEffectsSettings
import app.openfy.android.playback.CustomPreset
import app.openfy.android.playback.EqualizerEdits
import app.openfy.android.playback.PlaybackService
import app.openfy.android.playback.QueuePosition
import app.openfy.android.playback.queueInsertIndex
import app.openfy.android.playback.ShuffleMode
import app.openfy.android.playback.MixAnalyzeOnCellularKey
import app.openfy.android.playback.SleepTimer
import app.openfy.android.playback.SleepTimerState
import app.openfy.android.playback.SleepTimerStore
import app.openfy.android.playback.TransitionMode
import app.openfy.android.playback.togglePlayPause
import app.openfy.android.playback.VideoModeStore
import app.openfy.android.provider.YouTubeVideoItem
import app.openfy.android.recap.RecapPeriod
import app.openfy.android.recap.RecapSummary
import app.openfy.android.recap.availableAnnualPeriods
import app.openfy.android.recap.buildRecapFromLibrary
import app.openfy.android.recap.isHomePeriodEligible
import app.openfy.android.preferences
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.*
import java.io.IOException
import coil3.toBitmap
import coil3.request.allowHardware

data class LibraryState(val songs: List<Song> = emptyList(),val playlists: List<PlaylistRow> = emptyList(),
    val downloads: List<DownloadRow> = emptyList(),val listening: List<ListeningRow> = emptyList(),val recents: List<RecentContext> = emptyList(),
    internal val ready: Boolean = false,internal val recentSongs: List<Song> = emptyList(),
    internal val homePlaylists: List<RecentContext> = emptyList(),val savedAlbums: List<SavedAlbum> = emptyList())
data class PlayerState(val id: String? = null,val playing: Boolean = false,val position: Long = 0,val duration: Long = 0,
    val queue: List<String> = emptyList(),val index: Int = 0,val shuffle: Boolean = false,val repeat: Int = Player.REPEAT_MODE_OFF,
    val context: String? = null,val upcoming: List<Int>? = null,
    val nextIndex: Int? = null,val buffering: Boolean = false,val failed: Boolean = false,
    val shuffleMode: ShuffleMode = ShuffleMode.Off, val verificationUrl: String? = null)
data class SearchState(
    val query: String = "",
    val kind: String = "all",
    val songBucket: SearchBucket<Song> = SearchBucket(),
    val artistBucket: SearchBucket<JsonObject> = SearchBucket(),
    val albumBucket: SearchBucket<JsonObject> = SearchBucket(),
    val videoBucket: SearchBucket<YouTubeVideoItem> = SearchBucket(),
    val pending: Boolean = false,
) {
    val songs: List<Song> get() = songBucket.items
    val artists: List<JsonObject> get() = artistBucket.items
    val albums: List<JsonObject> get() = albumBucket.items
    val videos: List<YouTubeVideoItem> get() = videoBucket.items
    val cards: List<JsonObject> get() = when (kind) {
        "artists" -> artistBucket.items
        "albums" -> albumBucket.items
        else -> emptyList()
    }
    val cursor: String? get() = when (kind) {
        "songs" -> songBucket.cursor
        "artists" -> artistBucket.cursor
        "albums" -> albumBucket.cursor
        "videos" -> videoBucket.cursor
        else -> null
    }
    val loading: Boolean get() = when (kind) {
        "songs" -> songBucket.loading
        "artists" -> artistBucket.loading
        "albums" -> albumBucket.loading
        "videos" -> videoBucket.loading
        else -> songBucket.loading || artistBucket.loading || albumBucket.loading
    }
    val error: String? get() = when (kind) {
        "songs" -> songBucket.error
        "artists" -> artistBucket.error
        "albums" -> albumBucket.error
        "videos" -> videoBucket.error
        else -> null
    }
    val expired: Boolean get() = when (kind) {
        "songs" -> songBucket.expired
        "artists" -> artistBucket.expired
        "albums" -> albumBucket.expired
        "videos" -> videoBucket.expired
        else -> false
    }
    val settled: Boolean get() = songBucket.settled && artistBucket.settled && albumBucket.settled
    val featured: FeaturedSearchResult? get() = if (!settled) null else pickFeaturedSearchResult(query, songs, artists, albums)
}
data class ArtistLinkRef(val id: String?, val name: String)

data class DetailState(val kind: String,val id: String,val title: String,val subtitle: String = "",val artwork: String? = null,
    val songs: List<Song> = emptyList(),val albums: List<JsonObject> = emptyList(),val artists: List<JsonObject> = emptyList(),
    val loading: Boolean = false,val error: String? = null,val cursor: String? = null,val moreSongs: Boolean = false,
    val moreAlbums: Boolean = false,val moreSingles: Boolean = false,val releaseCursors: Map<String,String> = emptyMap(),
    val year: Int? = null,val artist: String? = null,val banner: String? = null,val singles: List<JsonObject> = emptyList(),
    val videos: List<YouTubeVideoItem> = emptyList(),val moreVideos: Boolean = false,val videoCursor: String? = null,
    val artistRefs: List<ArtistLinkRef> = emptyList())

private fun parseArtistRefsArray(array: JsonArray?): List<ArtistLinkRef> = array?.mapNotNull { entry ->
    when (entry) {
        is JsonObject -> {
            val name = entry["name"]?.jsonPrimitive?.contentOrNull?.trim().orEmpty()
            val id = entry["id"]?.jsonPrimitive?.contentOrNull?.takeIf(String::isNotBlank)
            if (name.isNotEmpty()) ArtistLinkRef(id, name) else null
        }
        is JsonPrimitive -> {
            val name = entry.contentOrNull?.trim().orEmpty()
            if (name.isNotEmpty()) ArtistLinkRef(null, name) else null
        }
        else -> null
    }
}.orEmpty()

internal fun Song.artistRefs(): List<ArtistLinkRef> {
    val fromMeta = runCatching {
        val obj = Json.parseToJsonElement(metadata) as? JsonObject
        parseArtistRefsArray(obj?.get("artistRefs") as? JsonArray)
    }.getOrDefault(emptyList())
    if (fromMeta.isNotEmpty()) return fromMeta
    val cleanArtist = artist.trim()
    if (cleanArtist.isBlank() || cleanArtist == "Artista desconocido") return emptyList()
    val cleanId = artistId?.takeIf(String::isNotBlank)
    return if (cleanId != null || source == "local") listOf(ArtistLinkRef(cleanId, cleanArtist)) else emptyList()
}

internal fun resolveAlbumArtistLinks(
    detail: DetailState,
    albumArtist: String?,
    fullTracks: List<Song>,
): List<ArtistLinkRef> {
    val trackRefs = fullTracks.flatMap { it.artistRefs() }
    val remoteIdByName = buildMap<String, String> {
        trackRefs.forEach { ref ->
            val id = ref.id?.takeIf(String::isNotBlank) ?: return@forEach
            putIfAbsent(ref.name.lowercase(), id)
        }
    }
    if (detail.artistRefs.isNotEmpty()) {
        return detail.artistRefs.map { ref ->
            if (ref.id != null) ref else ArtistLinkRef(remoteIdByName[ref.name.lowercase()], ref.name)
        }
    }
    val rawArtist = albumArtist?.trim().orEmpty()
    if (rawArtist.isEmpty() || rawArtist == "Artista desconocido") return emptyList()
    val exactId = remoteIdByName[rawArtist.lowercase()]
    if (exactId != null) return listOf(ArtistLinkRef(exactId, rawArtist))
    val parts = rawArtist.split(',').map { it.trim() }.filter { it.isNotEmpty() }
    if (parts.size > 1 && parts.any { remoteIdByName.containsKey(it.lowercase()) }) {
        return parts.map { name -> ArtistLinkRef(remoteIdByName[name.lowercase()], name) }
    }
    return listOf(ArtistLinkRef(null, rawArtist))
}

/** True once the first page arrived; later loading only means pagination. */
internal val DetailState.hasContent get() = songs.isNotEmpty() || albums.isNotEmpty() || singles.isNotEmpty() || artists.isNotEmpty() || videos.isNotEmpty()

/**
 * The state kept in history when another page opens over this one, which cancels its job.
 * Interrupted pagination is dropped so the restored page can paginate again; an interrupted
 * first load stays loading so back() fetches it again.
 */
internal fun DetailState.forHistory() = if (loading && hasContent) copy(loading = false) else this

/** Next repeat mode on each tap: off -> all (playlist) -> one (song) -> off, matching web and desktop. */
internal fun nextRepeatMode(current: Int): Int = when (current) {
    Player.REPEAT_MODE_OFF -> Player.REPEAT_MODE_ALL
    Player.REPEAT_MODE_ALL -> Player.REPEAT_MODE_ONE
    else -> Player.REPEAT_MODE_OFF
}

@Serializable
private data class DiscoveryCache(val songs: List<Song>, val albums: List<JsonObject>, val fetchedAt: Long)

private val discoveryCacheKey = stringPreferencesKey("home-discovery-v1")
private const val discoveryCacheTtl = 60 * 60 * 1000L
private val recentSearchesKey = stringPreferencesKey("recentSearches")
private val recapSeenKey = stringPreferencesKey("recap-seen")
private val recapMutedKey = booleanPreferencesKey("recap-muted")
/** Marks songs added with the "after the current song" queue setting so later additions are placed behind them. */
private const val ManualQueueExtra = "openfy.manualQueue"

private data class DiscoveryInputs(val songs: List<Song>, val playlists: List<PlaylistRow>, val listenedIds: Set<String>) {
    constructor(library: LibraryState) : this(library.songs, library.playlists, library.listening.mapTo(hashSetOf()) { it.songId })

    fun collectionIds(): Set<String> = buildSet {
        playlists.forEach { addAll(CollectionRules.entries(it.entries)) }
        songs.forEach { if (it.saved || it.favorite || it.source == "local" || it.offlineReady) add(it.id) }
    }
}

private class DiscoveryExclusions(inputs: DiscoveryInputs) {
    private val collectionIds = inputs.collectionIds()
    private val knownIds = collectionIds + inputs.listenedIds
    private val songsByKey = buildMap<String, MutableSet<String>> {
        inputs.songs.filter { it.id in knownIds }.forEach { song ->
            discoverySongKeys(song).forEach { key -> getOrPut(key) { mutableSetOf() }.add(song.id) }
        }
    }
    val albumIds = inputs.songs.filter { it.id in knownIds }.mapNotNull { it.albumId }.toHashSet()

    fun permits(song: Song, activeId: String? = null): Boolean {
        // Keep the current card in place while its first listen is recorded.
        val allowedId = activeId?.takeIf { it == song.id && it !in collectionIds }
        return (song.id == allowedId || song.id !in knownIds) &&
            discoverySongKeys(song).none { key -> songsByKey[key]?.any { it != allowedId } == true }
    }
}

class OpenfyViewModel(application: Application) : AndroidViewModel(application) {
    val app=application as OpenfyApplication
    private val dao = app.database.library()
    private val savedAlbumRows = dao.observeSavedAlbums().distinctUntilChanged().map { rows ->
        SavedAlbums.newestFirst(rows).map(::parseSavedAlbum)
    }
    private val collections = combine(dao.observeSongs().distinctUntilChanged(), dao.observePlaylists().distinctUntilChanged(), savedAlbumRows) { songs, playlists, savedAlbums ->
        val songMap = songs.associateBy { it.id }
        val homePlaylists = playlists.map { playlist ->
            val first = CollectionRules.entries(playlist.entries).firstOrNull()?.let(songMap::get)
            RecentContext("playlist", playlist.id, playlist.name, artwork = first?.artwork)
        }
        LibraryState(songs = songs, playlists = playlists, homePlaylists = homePlaylists, savedAlbums = savedAlbums)
    }
    val library=combine(collections, dao.observeDownloads(), dao.observeListening(), dao.observeRecents().distinctUntilChanged()) { contents,downloads,listening,recents ->
        val contexts = recents.mapNotNull { runCatching { Json.decodeFromString<RecentContext>(it) }.getOrNull() }
            .sortedByDescending { it.lastPlayedAt }.take(10)
        contents.copy(downloads = downloads, listening = listening, recents = contexts, ready = true,
            recentSongs = if (contexts.isEmpty()) recentHomeSongs(listening, contents.songs) else emptyList())
    }.flowOn(Dispatchers.Default).stateIn(viewModelScope,SharingStarted.WhileSubscribed(5_000),LibraryState())
    val player=MutableStateFlow(PlayerState())
    /** One Friends session for the process screen. Recreating the activity must not reconnect it. */
    internal val social by lazy { SocialState(this, viewModelScope) }
    internal val socialManual = MutableStateFlow(0L)
    internal val socialLink = MutableStateFlow<String?>(null)
    internal val socialPlaylistEdits = MutableSharedFlow<String>(extraBufferCapacity = 64)
    private val positionClock = MutableStateFlow(0L)
    val position: StateFlow<Long> = positionClock.asStateFlow()
    val search=MutableStateFlow(SearchState())
    val detail=MutableStateFlow<DetailState?>(null)
    /** Confirmations, as a snackbar that goes away by itself. */
    val notice=MutableStateFlow<String?>(null)
    /** The one failure on screen; a newer one replaces it. */
    internal val alert=MutableStateFlow<AppAlert?>(null)
    val lyrics=MutableStateFlow<LyricsRow?>(null)
    private val _expandPlayerRequest = MutableStateFlow(0L)
    /** Monotonic counter incremented when an action (e.g. tapping a music video) requests opening FullPlayer. */
    val expandPlayerRequest: StateFlow<Long> = _expandPlayerRequest.asStateFlow()
    private val providerJson = Json { ignoreUnknownKeys = true }
    private val discoveryCache = MutableStateFlow<DiscoveryCache?>(null)
    private val discoveryLoading = MutableStateFlow(false)
    val recommendationsLoading: StateFlow<Boolean> = discoveryLoading.asStateFlow()
    private val discoveryFailed = MutableStateFlow(false)
    val recommendationsFailed: StateFlow<Boolean> = discoveryFailed.asStateFlow()
    private val knownMusic = library.filter { it.ready }.map { DiscoveryInputs(it) }.distinctUntilChanged()
        .map { DiscoveryExclusions(it) }.flowOn(Dispatchers.Default)
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), null)
    val recommendations: StateFlow<List<Song>> = combine(
        discoveryCache, knownMusic, player.map { it.id }.distinctUntilChanged(),
    ) { cache, exclusions, activeId ->
        if (cache == null || exclusions == null) emptyList()
        else cache.songs.filter { exclusions.permits(it, activeId) }
    }.flowOn(Dispatchers.Default).stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), emptyList())
    val releases: StateFlow<List<JsonObject>> = combine(discoveryCache, knownMusic) { cache, exclusions ->
        if (cache == null || exclusions == null) emptyList()
        else cache.albums.filter { it.homeAlbumId !in exclusions.albumIds }
    }
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), emptyList())
    val tab=MutableStateFlow(0)
    val recapSeenIds: StateFlow<Set<String>> = app.preferences.data
        .map { prefs ->
            prefs[recapSeenKey]?.let { raw ->
                runCatching { Json.decodeFromString<List<String>>(raw).toSet() }.getOrNull()
            }.orEmpty()
        }
        .distinctUntilChanged()
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), emptySet())
    val recapMuted: StateFlow<Boolean> = app.preferences.data
        .map { it[recapMutedKey] ?: false }
        .distinctUntilChanged()
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), false)
    /** Live wallpaper draw rate (Ajustes → Fondo animado); the engine collects the same preference. */
    val wallpaperFps: StateFlow<WallpaperFps> = app.preferences.data
        .map { WallpaperFps.fromPref(it[WallpaperFpsPref]) }
        .distinctUntilChanged()
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), WallpaperFps.NORMAL)
    /** "Cruce" mix scene layout (Ajustes → Reproducción y apariencia); device-local. */
    val mixLayout: StateFlow<MixScene.Arrangement> = app.preferences.data
        .map { MixScene.parseArrangement(it[MixLayoutPref]) }
        .distinctUntilChanged()
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), MixScene.Arrangement.Pair)
    /** Whether the user picked their own still idle image for the lock screen fallback. */
    val wallpaperFallbackLockSet: StateFlow<Boolean> = app.preferences.data
        .map { it[WallpaperFallbackLockPref] ?: (it[WallpaperFallbackPref] ?: false) }
        .distinctUntilChanged()
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), false)
    /** Whether the user picked their own still idle image for the home screen fallback. */
    val wallpaperFallbackHomeSet: StateFlow<Boolean> = app.preferences.data
        .map { it[WallpaperFallbackHomePref] ?: (it[WallpaperFallbackPref] ?: false) }
        .distinctUntilChanged()
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), false)
    val recapPeriods: StateFlow<List<RecapPeriod>> = library
        .filter { it.ready }
        .map { availableAnnualPeriods(it.listening) }
        .flowOn(Dispatchers.Default)
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), emptyList())
    private val sessions = dao.observeSessions().distinctUntilChanged()
    val homeRecapPeriod: StateFlow<RecapPeriod?> = recapPeriods
        .map { periods -> periods.firstOrNull { isHomePeriodEligible(it) } }
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), null)
    val homeRecapSummary: StateFlow<RecapSummary?> = combine(homeRecapPeriod, library, sessions) { period, state, sessionRows ->
        if (period == null || !state.ready) null
        else buildRecapFromLibrary(state.listening, state.songs.associateBy { it.id }, period.id, sessions = sessionRows)
    }.flowOn(Dispatchers.Default).stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), null)
    private val activeRecapPeriodId = MutableStateFlow<String?>(null)
    val activeRecapSummary: StateFlow<RecapSummary?> = combine(activeRecapPeriodId, library, sessions) { periodId, state, sessionRows ->
        if (periodId == null || !state.ready) null
        else buildRecapFromLibrary(state.listening, state.songs.associateBy { it.id }, periodId, sessions = sessionRows)
    }.flowOn(Dispatchers.Default).stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), null)
    val artistThemes = mutableStateMapOf<String, ArtistThemeColors>()
    private val themeSources = mutableMapOf<String, String>()
    internal val albumPresentations = mutableStateMapOf<String, AlbumPresentation>()
    internal val albumTints = mutableStateMapOf<String, AlbumTintColors>()
    private val albumPresentationSources = mutableMapOf<String, String>()

    private suspend fun sampleTheme(context: android.content.Context, artworkUrl: String): ArtistThemeColors? = withContext(Dispatchers.IO) {
        val sized = ArtworkUrls.sized(artworkUrl, 128) ?: artworkUrl
        val data = java.io.File(sized).takeIf { it.isAbsolute } ?: sized
        val request = coil3.request.ImageRequest.Builder(context).data(data).size(64).allowHardware(false).build()
        val image = (coil3.SingletonImageLoader.get(context).execute(request) as? coil3.request.SuccessResult)?.image ?: return@withContext null
        val bitmap = image.toBitmap()
        val scaled = android.graphics.Bitmap.createScaledBitmap(bitmap, 16, 16, true)
        val pixels = IntArray(256)
        try {
            scaled.getPixels(pixels, 0, 16, 0, 0, 16, 16)
            artistTheme(pixels)
        } finally {
            if (scaled !== bitmap) scaled.recycle()
        }
    }

    suspend fun loadArtistTheme(context: android.content.Context, key: String, artworkUrl: String?): ArtistThemeColors {
        if (artworkUrl.isNullOrBlank()) return artistThemes[key] ?: NEUTRAL
        if (themeSources[key] == artworkUrl && artistThemes.containsKey(key)) {
            return artistThemes.getValue(key)
        }
        val theme = sampleTheme(context, artworkUrl) ?: return artistThemes[key] ?: NEUTRAL
        themeSources[key] = artworkUrl
        artistThemes[key] = theme
        return theme
    }

    suspend fun loadSearchTheme(context: android.content.Context, artistId: String?, artworkUrl: String?): ArtistThemeColors {
        if (artistId != null) {
            val artistKey = "youtube:$artistId"
            artistThemes[artistKey]?.let { return it }
        }
        if (artworkUrl.isNullOrBlank()) return NEUTRAL
        artistThemes[artworkUrl]?.let { return it }
        val theme = sampleTheme(context, artworkUrl) ?: return NEUTRAL
        artistThemes[artworkUrl] = theme
        return theme
    }

    internal suspend fun loadAlbumPresentation(
        context: android.content.Context,
        kind: String,
        id: String,
        title: String,
        artist: String?,
        artworkUrl: String?,
        youtubeDescription: String?,
        allowMotion: Boolean
    ): AlbumPresentation {
        val key = "$kind:$id"
        val sourceSignature = "$title|$artist|$artworkUrl|$youtubeDescription|$allowMotion"
        if (albumPresentationSources[key] == sourceSignature && albumPresentations.containsKey(key)) {
            return albumPresentations.getValue(key)
        }

        val dominantHex = CoverPalette.albumDominant(context, artworkUrl)

        var failed = false
        val apple = if (!artist.isNullOrBlank() && title.isNotBlank()) {
            try {
                app.motion.albumPresentation(artist, title, allowMotion)
            } catch (error: Exception) {
                if (error is CancellationException) throw error
                failed = true
                AlbumPresentation()
            }
        } else {
            AlbumPresentation()
        }

        val description: AlbumDescription? = apple.description ?: if (kind == "album" && !youtubeDescription.isNullOrBlank()) {
            AlbumDescription(youtubeDescription, "youtube")
        } else null

        val chosenColorHex = apple.colors?.background ?: dominantHex
        val tint = albumTint(chosenColorHex)

        val presentation = AlbumPresentation(
            motion = apple.motion,
            description = description,
            colors = apple.colors
        )

        if (!failed && apple.motion.retryAt == null) {
            albumPresentationSources[key] = sourceSignature
            albumPresentations[key] = presentation
        } else {
            albumPresentationSources.remove(key)
        }
        albumTints[key] = tint
        return presentation
    }
    private var searchDebounceJob: Job? = null
    private val searchBucketJobs = mutableMapOf<String, Job>()
    private var searchGeneration = 0L
    private var detailJob: Job?=null
    private var lyricsJob: Job?=null
    private var networkRefreshJob: Job? = null
    private var activeLyricsSongId: String? = null
    private var discoveryJob: Job? = null
    private val connectivity = application.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
    @Volatile private var networkAvailable = hasInternetConnection(application)
    private val _networkOnline = MutableStateFlow(networkAvailable)
    val networkOnline: StateFlow<Boolean> = _networkOnline.asStateFlow()
    private var networkCallbackRegistered = false
    private val networkCallback = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) {
            networkAvailable = true
            _networkOnline.value = true
            scheduleNetworkLyricsRefresh()
        }

        override fun onLost(network: Network) {
            networkAvailable = false
            _networkOnline.value = false
            networkRefreshJob?.cancel()
        }

        override fun onCapabilitiesChanged(network: Network, capabilities: NetworkCapabilities) {
            if (!networkAvailable && capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)) {
                networkAvailable = true
                _networkOnline.value = true
                scheduleNetworkLyricsRefresh()
            }
        }
    }
    private var generation=0L
    private val history=mutableListOf<DetailState>()
    private val tabPages=TabPages()
    private var controller: MediaController?=null
    private val controllerFuture=MediaController.Builder(application,SessionToken(application,ComponentName(application,PlaybackService::class.java))).buildAsync()
    private val loadDiscoveryCache = viewModelScope.launch(Dispatchers.Default) {
        try {
            val saved = app.preferences.data.first()[discoveryCacheKey]
            discoveryCache.value = saved?.let { Json.decodeFromString<DiscoveryCache>(it) }
        } catch (_: IOException) {
            // Discovery can still run when local storage is unavailable.
        } catch (_: SerializationException) {
            // A malformed cache is replaced after the next successful refresh.
        }
    }

    init {
        controllerFuture.addListener({
            runCatching {
                controller=controllerFuture.get()
                controller!!.addListener(object : Player.Listener {
                    override fun onEvents(player: Player, events: Player.Events) { updatePlayer(events) }
                    override fun onPlayerError(error: PlaybackException) {
                        DiagnosticsLog.error("OpenfyViewModel", "MediaController error code=${error.errorCodeName}(${error.errorCode}) id=${player.value.id}", error)
                        val id = controller?.currentMediaItem?.mediaId
                        val requirement = app.audioLoginRequirement?.takeIf { it.mediaId == id }
                        if (app.recoveryNotice.value?.mediaId != id && requirement?.verificationUrlFor(id) == null) {
                            val failure = app.playbackFailure?.takeIf { it.first == id }?.second ?: error
                            val detail = if (requirement != null) AlertFailure(code = "LOGIN_REQUIRED", accessReason = requirement.reason)
                                else Alerts.failure(failure, networkAvailable)
                            alert.value = AppAlert(uiText("alerts.operations.play"), uiText("alerts.reasons." + Alerts.classify(detail).key),
                                mediaId = id, action = uiText("common.retry"), retry = id?.let { { retryAudio(it) } })
                        }
                    }
                })
                updatePlayer()
            }.onFailure { alert.value=AppAlert(uiText("android.ui.errPlayer"),"") }
        },ContextCompat.getMainExecutor(application))
        viewModelScope.launch {
            positionClock.subscriptionCount.map { it > 0 }.distinctUntilChanged().collectLatest { subscribed ->
                if (subscribed) while (isActive) {
                    controller?.let { positionClock.value = it.currentPosition }
                    delay(250)
                }
            }
        }
        viewModelScope.launch {
            app.shuffleMode.collect { mode ->
                val active = mode != ShuffleMode.Off
                val current = player.value
                if (current.shuffleMode != mode || current.shuffle != active) {
                    player.value = current.copy(shuffleMode = mode, shuffle = active)
                }
                updatePlayer()
            }
        }
        viewModelScope.launch { player.map { it.id }.distinctUntilChanged().collect { loadLyrics() } }
        viewModelScope.launch {
            player.map { it.id to (it.duration <= 0) }.distinctUntilChanged().collectLatest { (id, needsDuration) ->
                if (needsDuration && id != null) {
                    val song = dao.song(id)
                    if (song != null && song.duration > 0 && player.value.id == id && player.value.duration <= 0) {
                        player.value = player.value.copy(duration = song.duration)
                    }
                }
            }
        }
        connectivity?.let { manager ->
            runCatching {
                manager.registerDefaultNetworkCallback(networkCallback)
                networkCallbackRegistered = true
            }
        }
    }
    // ---- Audio effects (equalizer and "Ajustar volumen"); per device, persisted in DataStore under `audioEffects` ----
    /** Current effect settings; every action below updates it at once and the playback service applies it live. */
    val audioEffects: StateFlow<AudioEffectsSettings> get() = app.effectsSettings.state
    private fun editEffects(edit: (AudioEffectsSettings) -> AudioEffectsSettings) =
        app.effectsSettings.mutate { current -> edit(current) to Unit }
    private fun <T> editEffectsResult(edit: (AudioEffectsSettings) -> Result<AudioEffectsSettings>, value: (AudioEffectsSettings) -> T): Result<T> =
        app.effectsSettings.mutate { current ->
            val result = edit(current)
            (result.getOrNull() ?: current) to result.map(value)
        }
    fun setEqualizerEnabled(enabled: Boolean) = editEffects { EqualizerEdits.setEnabled(it, enabled) }
    /** Built-in or custom preset id. Turns the equalizer on. */
    fun selectEqualizerPreset(id: String) = editEffects { EqualizerEdits.selectPreset(it, id) }
    /** Moves one band (index 0..9, dB clamped to +-12, 0.1 steps); the preset becomes `manual`. Turns the equalizer on. */
    fun setEqualizerBand(index: Int, db: Double) = editEffects { EqualizerEdits.setBand(it, index, db) }
    /** Preamp in dB (+-12); the preset becomes `manual`. Turns the equalizer on. */
    fun setEqualizerPreamp(db: Double) = editEffects { EqualizerEdits.setPreamp(it, db) }
    /** Back to Plano; leaves the on/off switch as it is. */
    fun resetEqualizer() = editEffects { EqualizerEdits.reset(it) }
    /** Saves the current curve as a custom preset and selects it (turns the equalizer on). Failure is an [EqualizerException] (code `error`, `max` for the full case); the UI localizes it with settings.equalizer.errors.*. Pass the localized built-in names as [builtInNames] so they cannot be shadowed. */
    fun saveEqualizerPreset(name: String, builtInNames: List<String> = emptyList()): Result<CustomPreset> =
        editEffectsResult({ EqualizerEdits.save(it, name, builtInNames + LocaleManager.equalizerReservedNames(app)) }) { s -> s.customPresets.first { p -> p.id == s.equalizer.presetId } }
    fun renameEqualizerPreset(id: String, name: String, builtInNames: List<String> = emptyList()): Result<Unit> =
        editEffectsResult({ EqualizerEdits.rename(it, id, name, builtInNames + LocaleManager.equalizerReservedNames(app)) }) { }
    fun deleteEqualizerPreset(id: String) = editEffects { EqualizerEdits.delete(it, id) }
    /** "Ajustar volumen": every track to -16 LUFS. */
    fun setNormalize(on: Boolean) = editEffects { EqualizerEdits.setNormalize(it, on) }
    fun setTransitionMode(mode: TransitionMode) = editEffects { EqualizerEdits.setTransitionMode(it, mode) }
    fun setCrossfadeSeconds(seconds: Double) = editEffects { EqualizerEdits.setCrossfadeSeconds(it, seconds) }
    val mixAnalyzeOnCellular: StateFlow<Boolean> = app.preferences.data
        .map { it[MixAnalyzeOnCellularKey] == true }
        .distinctUntilChanged()
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), false)
    fun setMixAnalyzeOnCellular(enabled: Boolean) = run { app.preferences.edit { it[MixAnalyzeOnCellularKey] = enabled } }
    fun setSmartDuration(enabled: Boolean) = editEffects { EqualizerEdits.setSmartDuration(it, enabled) }

    fun run(operation: String = "action", action: suspend () -> Unit): Job = viewModelScope.launch {
        try { action() } catch(error: Exception) {
            // Rethrow only a real cancellation of this job; any other CancellationException is a failure.
            currentCoroutineContext().ensureActive()
            fail(error, operation) { run(operation, action) }
        }
    }
    /** Explains a failure; [retry] repeats the same operation and is offered only when the reason says it can help. */
    internal fun fail(error: Throwable, operation: String, title: String = uiText("alerts.operations.$operation"), retry: (() -> Unit)? = null) {
        DiagnosticsLog.error("OpenfyViewModel", "Operation failed: $operation", error)
        // Thrown here with one of our own texts.
        if (error is UserMessage) { alert.value = AppAlert(error.text, "", AlertSeverity.Warning); return }
        val reason = Alerts.classify(Alerts.failure(error, networkAvailable))
        val action = when (reason.action) { AlertAction.Retry -> "common.retry"; AlertAction.Refresh -> "common.refresh"; AlertAction.None -> null }
        alert.value = AppAlert(title, uiText("alerts.reasons." + reason.key), reason.severity,
            action = action?.takeIf { retry != null }?.let { uiText(it) }, retry = retry)
    }
    private class UserMessage(val text: String) : IllegalStateException(text)
    private fun stop(key: String): Nothing = throw UserMessage(uiText(key))

    fun importUris(uris: List<android.net.Uri>) { if (uris.isNotEmpty()) run("import") { announceImport(app.repository.importUris(uris)) } }
    fun importFolder(uri: android.net.Uri) = run("import") { announceImport(app.repository.importFolder(uri)) }
    private suspend fun announceImport(result: app.openfy.android.data.ImportResult) {
        val error = result.error
        if (error != null) fail(error, "import", uiStrings.tp("alerts.importFailed", result.failed.size, "name" to result.failed.first().second)) {
            run("import") { announceImport(app.repository.importAll(result.failed)) }
        } else if (result.imported > 0) notice.value = uiStrings.tp("alerts.success.imported", result.imported)
        else alert.value = AppAlert(uiText("alerts.importUnsupported"), "", AlertSeverity.Warning)
    }
    private fun updatePlayer(events: Player.Events? = null) {
        val c = controller ?: return
        val previous = player.value
        val id = c.currentMediaItem?.mediaId
        val duration = c.duration.takeIf { it > 0 } ?: library.value.songs.find { it.id == id }?.duration ?: 0
        val queue = if (events == null || events.contains(Player.EVENT_TIMELINE_CHANGED)) {
            (0 until c.mediaItemCount).map { c.getMediaItemAt(it).mediaId }
        } else previous.queue
        val context = c.currentMediaItem?.mediaMetadata?.extras?.getString("openfy.context")
            ?.let { runCatching { Json.decodeFromString<RecentContext>(it) }.getOrNull() }?.takeIf { it.kind != "song" }?.let { contextTitle(it.kind, it.title) }
        val bridge = app.playbackCommands
        val shuffleMode = if (bridge != null) app.shuffleMode.value
            else if (c.shuffleModeEnabled) ShuffleMode.Shuffle else ShuffleMode.Off
        val shuffle = shuffleMode != ShuffleMode.Off
        val currentIndex = c.currentMediaItemIndex
        // PlaybackService physically reorders pending items after currentMediaItemIndex with ExoPlayer shuffle disabled.
        val upcoming = if (!shuffle) null
            else if (events != null && !events.containsAny(
                    Player.EVENT_TIMELINE_CHANGED,
                    Player.EVENT_SHUFFLE_MODE_ENABLED_CHANGED,
                    Player.EVENT_MEDIA_ITEM_TRANSITION,
                ) && previous.upcoming != null && previous.index == currentIndex && previous.shuffle == shuffle
            ) previous.upcoming
            else if (bridge != null) {
                if (currentIndex in queue.indices) ((currentIndex + 1) until queue.size).toList() else emptyList()
            } else buildList {
                val timeline = c.currentTimeline
                var index = currentIndex
                while (size < timeline.windowCount) {
                    index = timeline.getNextWindowIndex(index, Player.REPEAT_MODE_OFF, true)
                    if (index == C.INDEX_UNSET) break
                    add(index)
                }
            }
        val nextIndex = when {
            c.repeatMode == Player.REPEAT_MODE_ONE -> null
            bridge != null -> when {
                currentIndex !in queue.indices -> null
                currentIndex + 1 < queue.size -> currentIndex + 1
                c.repeatMode == Player.REPEAT_MODE_ALL && queue.size > 1 -> 0
                else -> null
            }
            else -> c.nextMediaItemIndex.takeIf { it in queue.indices && it != currentIndex }
        }
        val updated = PlayerState(
            id = id,
            playing = c.isPlaying,
            position = previous.position,
            duration = duration,
            queue = queue,
            index = currentIndex,
            shuffle = shuffle,
            repeat = c.repeatMode,
            context = context,
            upcoming = upcoming,
            nextIndex = nextIndex,
            buffering = c.playbackState == Player.STATE_BUFFERING && c.playWhenReady,
            failed = c.playerError != null,
            shuffleMode = shuffleMode,
            verificationUrl = if (c.playerError != null) app.audioLoginRequirement?.verificationUrlFor(id) else null,
        )
        val now = c.currentPosition
        if (updated != previous) player.value = updated.copy(position = now)
        positionClock.value = now
    }
    /** Each tab keeps its open pages. Selecting the active tab again returns to its first page. */
    fun selectTab(value: Int) {
        cancelFeaturedPlayback()
        detailJob?.cancel(); generation++
        val pages = history + listOfNotNull(detail.value?.forHistory())
        val restored = tabPages.select(tab.value, value, pages)
        tab.value=value
        history.clear()
        history.addAll(restored.dropLast(1))
        val page = restored.lastOrNull()
        detail.value = page
        if (page != null && page.loading) loadRemote(page.kind, page.id, page.title)
    }
    /** Pages open above the first one of the active tab. */
    val detailDepth: Int get() = if (detail.value == null) 0 else history.size + 1

    /** Pages open in any tab, as "kind:id". */
    fun openPageKeys(): Set<String> =
        (history + listOfNotNull(detail.value) + tabPages.all()).mapTo(mutableSetOf()) { "${it.kind}:${it.id}" }

    fun deletePlaylist(row: PlaylistRow) = run("deletePlaylist") {
        app.repository.deletePlaylist(row)
        socialPlaylistEdits.emit(row.id)
        val deleted: (DetailState) -> Boolean = { it.kind == "playlist" && it.id == row.id }
        tabPages.remove(deleted)
        history.removeAll(deleted)
        if (detail.value?.let(deleted) == true) back()
    }
    fun back(): Boolean {
        if(detail.value==null) return false
        detailJob?.cancel(); generation++
        val restored=if(history.isEmpty()) null else history.removeAt(history.lastIndex)
        detail.value=restored
        if(restored!=null && restored.loading) loadRemote(restored.kind,restored.id,restored.title)
        return true
    }
    fun playFromSearch(query: String) {
        // The assistant can launch the Activity before the playback service is connected.
        controllerFuture.addListener({
            if (runCatching { controllerFuture.get().isConnected }.getOrDefault(false)) {
                app.playbackCommands?.playFromSearch(query)
            }
        }, ContextCompat.getMainExecutor(app))
    }

    fun play(song: Song, songs: List<Song> = listOf(song), shuffled: Boolean = false, explicitContext: RecentContext? = null) = run("play") {
        socialManual.value++
        if (app.playbackCommands == null && controller == null) stop("android.ui.errPreparing")
        val source=detail.value
        val playlistsSnapshot=library.value.playlists
        val prepared = withContext(Dispatchers.Default) {
            val playable=songs.filter { it.source=="youtube" || it.path!=null }
            if(playable.isEmpty()) return@withContext null
            val contextJson=(explicitContext ?: source?.let { page ->
                val kind=when(page.kind) { "playlist","favorites" -> page.kind; "album","localalbum" -> "album"; "artist","localartist" -> "artist"; else -> "song" }
                if(kind=="song") null else RecentContext(kind,if(page.kind in setOf("album","artist")) "youtube:${page.id}" else if(page.kind.startsWith("local")) "local:${page.id}" else page.id,
                    playlistsSnapshot.find { it.id==page.id }?.name ?: page.title,page.subtitle,page.artwork ?: playable.firstOrNull()?.artwork)
            })?.let { Json.encodeToString(it) }
            val youtubeObjects = playable.mapNotNull { row ->
                if (row.source == "youtube") Json.parseToJsonElement(row.metadata).jsonObject else null
            }
            val items = playable.map { value -> PlaybackService.mediaItem(value, contextOverrideJson = contextJson, allowCounterpart = false) }
            val resolvedIndex = playable.indexOfFirst { it.id==song.id }.coerceAtLeast(0)
            Triple(youtubeObjects, items, resolvedIndex)
        } ?: return@run
        val (youtubeObjects, items, resolvedIndex) = prepared
        if (youtubeObjects.isNotEmpty()) {
            // Persist the tapped song immediately so PlaybackService can read it at once,
            // and save the rest of the queue asynchronously so large playlists never delay playback.
            val tappedId = song.id.removePrefix("youtube:")
            val tappedObj = youtubeObjects.firstOrNull { it["videoId"]?.jsonPrimitive?.contentOrNull == tappedId }
            val remaining = if (tappedObj != null) youtubeObjects.filterNot { it === tappedObj } else youtubeObjects
            if (tappedObj != null) {
                withContext(Dispatchers.IO) { app.repository.saveRemote(tappedObj) }
            }
            if (remaining.isNotEmpty()) {
                app.scope.launch {
                    runCatching {
                        app.database.withTransaction { for (obj in remaining) app.repository.saveRemote(obj) }
                    }
                }
            }
        }
        val bridge = app.playbackCommands
        if (bridge != null) {
            // Collection "Aleatorio" passes tracks.firstOrNull() with shuffled = true; startIndex < 0 shuffles the full list.
            val startIndex = if (shuffled) -1 else resolvedIndex
            bridge.playQueue(items, startIndex, shuffled)
        } else {
            val c = controller ?: stop("android.ui.errPreparing")
            VideoModeStore.ensureInitialized(app)
            VideoModeStore.setVideoMode(false)
            c.setMediaItems(items, resolvedIndex, 0)
            c.shuffleModeEnabled = shuffled
            c.prepare()
            c.play()
        }
    }

    /** Starts playing a list of music videos in Video mode and requests expanding the full player. */
    fun playVideos(videos: List<YouTubeVideoItem>, startIndex: Int, shuffled: Boolean = false, explicitContext: RecentContext? = null) = run("play") {
        socialManual.value++
        if (videos.isEmpty()) return@run
        if (app.playbackCommands == null && controller == null) stop("android.ui.errPreparing")
        val safeIndex = startIndex.coerceIn(0, videos.lastIndex)
        app.prepareMusicVideo(videos[safeIndex].videoId)
        val source = detail.value
        val playlistsSnapshot = library.value.playlists
        val prepared = withContext(Dispatchers.Default) {
            val youtubeObjects = videos.map { videoToJsonObject(it) }
            val playable = youtubeObjects.map { remoteSong(it) }
            if (playable.isEmpty()) return@withContext null
            val contextJson = (explicitContext ?: source?.let { page ->
                val kind = when (page.kind) { "playlist", "favorites" -> page.kind; "album", "localalbum" -> "album"; "artist", "localartist" -> "artist"; else -> "song" }
                if (kind == "song") null else RecentContext(
                    kind,
                    if (page.kind in setOf("album", "artist")) "youtube:${page.id}" else if (page.kind.startsWith("local")) "local:${page.id}" else page.id,
                    playlistsSnapshot.find { it.id == page.id }?.name ?: page.title,
                    page.subtitle,
                    page.artwork ?: playable.firstOrNull()?.artwork,
                )
            })?.let { Json.encodeToString(it) }
            val items = playable.map { value -> PlaybackService.mediaItem(value, contextOverrideJson = contextJson) }
            Triple(youtubeObjects, items, safeIndex)
        } ?: return@run
        val (youtubeObjects, items, resolvedIndex) = prepared
        if (youtubeObjects.isNotEmpty()) {
            withContext(Dispatchers.IO) {
                app.database.withTransaction { for (obj in youtubeObjects) app.repository.saveRemote(obj) }
            }
        }
        VideoModeStore.ensureInitialized(app)
        val bridge = app.playbackCommands
        if (bridge != null) {
            bridge.playVideoQueue(items, resolvedIndex, shuffled)
        } else {
            VideoModeStore.setVideoMode(true)
            val c = controller ?: stop("android.ui.errPreparing")
            c.setMediaItems(items, resolvedIndex, 0)
            c.shuffleModeEnabled = shuffled
            c.prepare()
            c.play()
        }
        requestExpandPlayer()
    }

    fun requestExpandPlayer() {
        _expandPlayerRequest.value = _expandPlayerRequest.value + 1L
    }

    fun setVideoMode(enabled: Boolean) {
        VideoModeStore.ensureInitialized(app)
        val bridge = app.playbackCommands
        if (bridge != null) bridge.setVideoMode(enabled)
        else VideoModeStore.setVideoMode(enabled)
    }

    fun setVideoCaptions(enabled: Boolean) {
        VideoModeStore.ensureInitialized(app)
        val bridge = app.playbackCommands
        if (bridge != null) bridge.setVideoCaptions(enabled)
        else VideoModeStore.setVideoCaptions(enabled)
    }

    fun toggleVideoCaptions() {
        setVideoCaptions(!VideoModeStore.videoCaptions.value)
    }

    fun resolveCurrentVideo(song: Song) {
        VideoModeStore.ensureInitialized(app)
        app.playbackCommands?.resolveCurrentVideo(song)
    }

    /** YouTube video IDs that already have a cached match (including no-clip) or a recorded miss. */
    val resolvedVideoIds: StateFlow<Set<String>> get() = VideoModeStore.resolvedVideoIds

    /** Returns `true` when [song] already has a cached match (including no-clip) or a recorded miss. */
    fun isVideoResolved(song: Song?): Boolean = VideoModeStore.isResolved(song)

    /**
     * Requests lazy video resolution for visible Big Picture queue song IDs (max 2 concurrent,
     * FIFO, deduplicated, dropping queued not-yet-started items that left view).
     */
    fun resolveQueueVideos(ids: List<String>) {
        VideoModeStore.ensureInitialized(app)
        if (ids.isEmpty()) {
            VideoModeStore.resolveQueueVideos(emptyList())
            return
        }
        val byId = library.value.songs.associateBy { it.id }
        val songs = ids.mapNotNull { byId[it] }
        VideoModeStore.resolveQueueVideos(songs)
    }

    private fun videoToJsonObject(video: YouTubeVideoItem): JsonObject = buildJsonObject {
        put("videoId", video.videoId)
        put("title", video.title)
        put("artists", JsonArray(video.artists.map(::JsonPrimitive)))
        video.album?.let { put("album", it) }
        video.artwork?.let { put("artwork", it) }
        video.duration?.let { put("duration", it) }
        if (video.artistRefs.isNotEmpty()) {
            put("artistRefs", providerJson.encodeToJsonElement(video.artistRefs))
        }
        video.albumId?.let { put("albumId", it) }
        video.videoType?.let { put("videoType", it) }
        video.views?.let { put("views", it) }
    }

    internal suspend fun artworkFor(songId: String?): String? {
        if (songId == null) return null
        library.value.songs.firstOrNull { it.id == songId }?.artwork?.let { return it }
        return withContext(Dispatchers.IO) { dao.song(songId)?.artwork }
    }

    private var featuredPlayJob: Job? = null
    private var featuredPlayGeneration = 0L

    private fun cancelFeaturedPlayback() {
        featuredPlayJob?.cancel()
        featuredPlayGeneration++
    }

    private fun currentFeaturedThemeKey(): String? {
        val s = search.value
        return if (s.kind == "all") s.featured?.themeKey else null
    }

    fun playFeatured(featured: FeaturedSearchResult, fallbackSongs: List<Song> = emptyList()) {
        cancelFeaturedPlayback()
        val id = when (featured) {
            is FeaturedSearchResult.SongResult -> {
                play(featured.song, fallbackSongs.ifEmpty { listOf(featured.song) })
                return
            }
            is FeaturedSearchResult.Artist -> featured.id
            is FeaturedSearchResult.Album -> featured.id
        }
        val kind = if (featured.isArtist) "artist" else "album"
        val token = featuredPlayGeneration
        featuredPlayJob = run("play") {
            val value = app.provider.call(kind, buildJsonObject { put("id", id) })
            if (token != featuredPlayGeneration || currentFeaturedThemeKey() != featured.themeKey) return@run
            val songs = (value[if (featured.isArtist) "topSongs" else "songs"] as? JsonArray)
                .orEmpty().map { remoteSong(it.jsonObject) }
            val first = songs.firstOrNull() ?: stop("android.ui.errNothingToPlay")
            val context = RecentContext(kind, "youtube:$id", featured.title, featured.subtitle, featured.artwork ?: first.artwork)
            play(first, songs, explicitContext = context)
        }
    }
    internal fun retryBlockedAudio(url: String) {
        val current = player.value
        if (current.failed && current.verificationUrl == url && current.id != null) {
            app.playbackCommands?.retryBlockedAudio(current.id, url)
        }
    }
    internal fun retryAudio(id: String) {
        val c = controller ?: return
        if (c.currentMediaItem?.mediaId != id || c.playerError == null || c.isPlaying) return
        app.recoveryNotice.value = null
        alert.value = null
        c.prepare()
        c.play()
    }
    fun toggle() {
        socialManual.value++
        // MediaController posts commands asynchronously. A pending pause could otherwise
        // arrive after playQueue has already started the next selection.
        app.playbackCommands?.togglePlayback() ?: controller?.togglePlayPause()
    }
    fun openRecap(periodId: String) { activeRecapPeriodId.value = periodId }
    fun openLatestRecap() { recapPeriods.value.firstOrNull()?.let { activeRecapPeriodId.value = it.id } }
    fun closeRecap() { activeRecapPeriodId.value = null }
    fun markRecapSeen(periodId: String) {
        viewModelScope.launch {
            runCatching {
                app.preferences.edit { prefs ->
                    val current = prefs[recapSeenKey]?.let { raw ->
                        runCatching { Json.decodeFromString<List<String>>(raw) }.getOrNull()
                    }.orEmpty()
                    if (periodId !in current) {
                        prefs[recapSeenKey] = Json.encodeToString(current + periodId)
                    }
                }
            }
        }
    }
    fun setRecapMuted(muted: Boolean) {
        viewModelScope.launch {
            runCatching { app.preferences.edit { it[recapMutedKey] = muted } }
        }
    }
    fun setWallpaperFps(wallpaperFps: WallpaperFps) {
        viewModelScope.launch {
            runCatching { app.preferences.edit { it[WallpaperFpsPref] = wallpaperFps.prefValue } }
        }
    }
    fun setMixLayout(arrangement: MixScene.Arrangement) {
        viewModelScope.launch {
            runCatching { app.preferences.edit { it[MixLayoutPref] = arrangement.key } }
        }
    }
    fun setWallpaperFallbackLockSet(on: Boolean) {
        viewModelScope.launch {
            runCatching { app.preferences.edit { it[WallpaperFallbackLockPref] = on } }
        }
    }
    fun setWallpaperFallbackHomeSet(on: Boolean) {
        viewModelScope.launch {
            runCatching { app.preferences.edit { it[WallpaperFallbackHomePref] = on } }
        }
    }
    /** Detach the listener even if the user explicitly replaces the song. */
    internal fun pauseForRecognition(interrupt: () -> Unit): (Boolean) -> Unit {
        val remote = controller ?: return {}
        val id = remote.currentMediaItem?.mediaId
        val restore = remote.playWhenReady && id != null
        if (restore) remote.pause()
        var changed = false
        val observer = object : Player.Listener {
            override fun onPlayWhenReadyChanged(playWhenReady: Boolean, reason: Int) {
                if (playWhenReady) { changed = true; interrupt() }
            }
            override fun onPositionDiscontinuity(old: Player.PositionInfo, new: Player.PositionInfo, reason: Int) {
                changed = true
            }
            override fun onMediaItemTransition(mediaItem: MediaItem?, reason: Int) {
                changed = true
            }
        }
        remote.addListener(observer)
        return { resume ->
            remote.removeListener(observer)
            if (resume && restore && !changed && controller === remote &&
                !remote.playWhenReady && remote.currentMediaItem?.mediaId == id) remote.play()
        }
    }

    fun pauseMainPlayerForRecap() {
        val current = controller?.takeIf { it.isPlaying } ?: return
        app.playbackCommands?.pausePlayback() ?: current.pause()
    }
    fun resumeMainPlayerForRecap() { controller?.takeIf { !it.isPlaying }?.let { it.prepare(); it.play() } }
    fun openRecent(card: RecentContext) {
        when(card.kind) {
            "song" -> library.value.songs.find { it.id==card.id }?.let { play(it) }
            "favorites" -> openLocal("favorites","favorites","Tus favoritas",emptyList(),card.artwork)
            "playlist" -> openLocal("playlist",card.id,card.title,emptyList(),card.artwork)
            else -> if(card.id.startsWith("youtube:")) openRemote(card.kind,card.id.removePrefix("youtube:"),card.title)
                else openLocal(if(card.kind=="album") "localalbum" else "localartist",card.id.removePrefix("local:"),card.title,emptyList(),card.artwork)
        }
    }
    fun next() { socialManual.value++; controller?.seekToNextMediaItem() }
    fun previous() { socialManual.value++; controller?.let { if(it.currentPosition>3000) it.seekTo(0) else it.seekToPreviousMediaItem() } }
    fun seek(position: Long) {
        val player = controller ?: return
        player.seekTo(position.coerceAtLeast(0))
        positionClock.value = player.currentPosition
        socialManual.value++
    }
    fun jump(index: Int) { socialManual.value++; controller?.let { it.seekTo(index,0); it.play() } }
    /** Repeat-all preview of the following round, published by PlaybackService (empty without the in-process bridge). */
    val nextRound: StateFlow<List<app.openfy.android.NextRoundSong>> get() = app.nextRound
    /** Plays a song of the next round; the service adopts that round as the queue first. */
    fun jumpToNextRound(queueId: String) {
        app.playbackCommands?.playFromNextRound(queueId) ?: return
        controller?.play()
    }
    fun shuffle() {
        val bridge = app.playbackCommands
        if (bridge != null) {
            bridge.cycleShuffle()
        } else {
            controller?.let { it.shuffleModeEnabled = !it.shuffleModeEnabled }
        }
    }
    fun repeat() { controller?.let { it.repeatMode = nextRepeatMode(it.repeatMode) } }
    val sleepTimer: StateFlow<SleepTimerState> = SleepTimerStore.state

    fun setSleepTimer(minutes: Int) {
        require(minutes in SleepTimer.options)
        SleepTimerStore.set(SleepTimerState.At(System.currentTimeMillis() + minutes * 60_000L, minutes))
        run {
            val strings = LocaleManager.strings(app, app.themePreferences.data.first()[LanguagePref])
            notice.value = strings.t("player.sleepTimerSet", "minutes" to minutes)
        }
    }

    fun setSleepTimerEndOfTrack() {
        SleepTimerStore.set(SleepTimerState.EndOfTrack)
        run {
            notice.value = LocaleManager.strings(app, app.themePreferences.data.first()[LanguagePref])
                .t("player.sleepTimerSetEndOfTrack")
        }
    }

    fun cancelSleepTimer() {
        SleepTimerStore.set(SleepTimerState.Off)
        run {
            notice.value = LocaleManager.strings(app, app.themePreferences.data.first()[LanguagePref])
                .t("player.sleepTimerOff")
        }
    }

    fun queue(song: Song) = enqueue(listOf(song), next = false)

    fun queue(songs: List<Song>) {
        enqueue(songs, next = false)
    }

    fun playNext(songs: List<Song>) {
        enqueue(songs, next = true)
    }

    private fun enqueue(songs: List<Song>, next: Boolean) = run {
        if (songs.isEmpty()) return@run
        for (song in songs) {
            if (song.source == "youtube") app.repository.saveRemote(Json.parseToJsonElement(song.metadata).jsonObject)
        }
        val prefs = app.preferences.data.first()
        val position = if (next) QueuePosition.Next else QueuePosition.from(prefs[QueuePositionPref])
        controller?.let { c ->
            val at = queueInsertIndex(position, c.currentMediaItemIndex, c.mediaItemCount) { index ->
                c.getMediaItemAt(index).mediaMetadata.extras?.getBoolean(ManualQueueExtra) == true
            }
            val items = songs.map { song ->
                val item = PlaybackService.mediaItem(song)
                val extras = Bundle(item.mediaMetadata.extras ?: Bundle.EMPTY).apply {
                    putBoolean(ManualQueueExtra, position == QueuePosition.Next)
                }
                item.buildUpon().setMediaMetadata(item.mediaMetadata.buildUpon().setExtras(extras).build()).build()
            }
            c.addMediaItems(at, items)
        }
        val strings = LocaleManager.strings(app, app.themePreferences.data.first()[LanguagePref])
        notice.value = if (songs.size == 1) {
            strings.t(if (next) "player.addedNext" else "player.addedToQueue")
        } else {
            strings.t(if (next) "collection.addedNext" else "collection.addedToQueue", "count" to songs.size)
        }
    }

    private suspend fun notify(key: String, vararg args: Pair<String, Any?>) {
        notice.value = LocaleManager.strings(app, app.themePreferences.data.first()[LanguagePref]).t(key, *args)
    }

    fun addToPlaylist(playlist: PlaylistRow, song: Song) = run("addToPlaylist") {
        app.repository.addToPlaylist(playlist, song)
        socialPlaylistEdits.emit(playlist.id)
        notify("player.addedToPlaylist", "name" to playlist.name)
    }

    /** Creates a playlist and, when it was started from a song, adds that song to it. */
    fun createPlaylist(name: String, song: Song?) = run("createPlaylist") {
        val created = app.repository.createPlaylist(name)
        if (song != null) {
            app.repository.addToPlaylist(created, song)
            notify("player.addedToPlaylist", "name" to created.name)
        }
    }

    fun setDownloadsPaused(ids: List<String>, paused: Boolean) = ids.forEach { app.downloads.pause(it, paused) }

    fun removeFromPlaylist(playlist: PlaylistRow, song: Song) {
        run("updatePlaylist") {
            val current = dao.playlist(playlist.id) ?: return@run
            val ids = CollectionRules.entries(current.entries)
            if (song.id !in ids) return@run
            val entries = CollectionRules.encode(ids.filterNot { it == song.id })
            app.repository.savePlaylist(current.copy(entries = entries))
            socialPlaylistEdits.emit(current.id)
            notice.value = LocaleManager.strings(app, app.themePreferences.data.first()[LanguagePref])
                .t("player.removedFromPlaylist")
        }
    }
    fun removeQueue(index: Int) { controller?.removeMediaItem(index) }
    fun deleteLocalSong(song: Song) {
        if (song.source != "local") return
        controller?.let { media ->
            for (i in media.mediaItemCount - 1 downTo 0) {
                if (media.getMediaItemAt(i).mediaId != song.id) continue
                if (media.mediaItemCount == 1) {
                    media.stop()
                    media.clearMediaItems()
                } else {
                    media.removeMediaItem(i)
                }
            }
        }
        run("deleteSong") { app.repository.deleteLocalSong(song.id) }
    }
    fun moveQueue(from: Int,to: Int) { controller?.moveMediaItem(from,to) }
    fun favorite(song: Song) = run("favorite") {
        if(song.source=="youtube") app.repository.saveRemote(Json.parseToJsonElement(song.metadata).jsonObject)
        app.repository.favorite(app.database.library().song(song.id) ?: song)
    }
    val keptAlbums: StateFlow<Set<String>> = app.preferences.data.map { KeptAlbums.decode(it[KeptAlbums.key]).keys }
        .stateIn(viewModelScope, SharingStarted.Eagerly, emptySet())

    val keptAlbumTitles: StateFlow<Map<String, String>> = app.preferences.data
        .map { prefs -> KeptAlbums.decode(prefs[KeptAlbums.key]).mapValues { it.value.title } }
        .stateIn(viewModelScope, SharingStarted.Eagerly, emptyMap())

    fun stopKeepingAlbum(id: String) = run {
        app.preferences.edit { it[KeptAlbums.key] = KeptAlbums.encode(KeptAlbums.decode(it[KeptAlbums.key]) - id) }
    }

    fun stopKeepingPlaylist(playlist: PlaylistRow) = run {
        app.repository.savePlaylist(playlist.copy(keepDownloaded = false))
    }

    fun keepAlbum(id: String, title: String, artwork: String?, songs: List<Song>, enabled: Boolean) = run {
        if (enabled) saveAlbumSongs(songs)
        app.preferences.edit {
            val albums = KeptAlbums.decode(it[KeptAlbums.key])
            it[KeptAlbums.key] = KeptAlbums.encode(
                if (enabled) albums + (id to KeptAlbum(title, artwork, songs.map(Song::id), System.currentTimeMillis())) else albums - id
            )
        }
        if (enabled) app.downloads.syncCollections()
    }

    /** Keeps the open album whole in the library, without downloading it or adding loose songs. */
    fun toggleSavedAlbum(id: String) = run("saveAlbum") {
        if (dao.savedAlbum(id)?.deleted == false) { app.repository.removeSavedAlbum(id); return@run }
        val page = detail.value?.takeIf { it.kind == "album" && it.id == id && it.songs.isNotEmpty() } ?: return@run
        app.repository.saveAlbum(id, page.title, JsonArray(page.artistRefs.filter { it.name.isNotBlank() }.map { artist ->
            buildJsonObject { put("id", artist.id); put("name", artist.name) }
        }), page.artwork, page.year, page.songs.map { Json.parseToJsonElement(it.metadata).jsonObject })
    }

    /** A saved album opens with its stored tracks when YouTube Music cannot answer. */
    private suspend fun storedAlbum(kind: String, id: String): DetailState? {
        if (kind != "album") return null
        val album = dao.savedAlbum(id)?.takeUnless { it.deleted }?.let(::parseSavedAlbum) ?: return null
        return DetailState("album", id, album.row.title, artwork = album.row.artwork, songs = album.songs, year = album.row.year,
            artist = album.artist.ifBlank { null }, artistRefs = parseArtistRefsArray(Json.parseToJsonElement(album.row.artists).jsonArray))
    }

    private suspend fun refreshKeptAlbum(page: DetailState) {
        if (page.id !in KeptAlbums.decode(app.preferences.data.first()[KeptAlbums.key]) || page.songs.isEmpty()) return
        saveAlbumSongs(page.songs)
        app.preferences.edit {
            it[KeptAlbums.key] = KeptAlbums.encode(KeptAlbums.refresh(KeptAlbums.decode(it[KeptAlbums.key]),
                page.id, page.title, page.artwork, page.songs.map(Song::id), System.currentTimeMillis()))
        }
        app.downloads.syncCollections()
    }

    private suspend fun saveAlbumSongs(songs: List<Song>) {
        for (song in songs) if (dao.song(song.id)?.saved != true) {
            app.repository.saveRemote(Json.parseToJsonElement(song.metadata).jsonObject)
            dao.save(song.id)
        }
    }

    fun download(song: Song) = run("download") {
        if(song.source=="youtube") { val saved=app.repository.saveRemote(Json.parseToJsonElement(song.metadata).jsonObject); app.database.library().save(song.id); app.downloads.add(saved) }
    }
    fun livePositionMs(): Long = controller?.currentPosition ?: positionClock.value

    private fun scheduleNetworkLyricsRefresh() {
        networkRefreshJob?.cancel()
        networkRefreshJob = viewModelScope.launch {
            delay(1500)
            val songId = player.value.id ?: return@launch
            val currentRow = lyrics.value?.takeIf { it.id == songId }
            val song = dao.song(songId) ?: return@launch
            if (LyricsRepository.needsRefresh(currentRow, song, System.currentTimeMillis()) &&
                !(lyricsJob?.isActive == true && activeLyricsSongId == songId)
            ) {
                loadLyrics(refresh = false)
            }
        }
    }

    fun loadLyrics(refresh: Boolean = false) {
        lyricsJob?.cancel()
        val id = player.value.id
        if (id == null) {
            activeLyricsSongId = null
            lyrics.value = null
            return
        }
        activeLyricsSongId = id
        val current = lyrics.value
        val keepVisible = current != null && current.id == id &&
            current.status != "error" && (!refresh || current.status != "not_found")
        if (!keepVisible) {
            lyrics.value = null
        }
        lyricsJob = run("lyrics") {
            val song = dao.song(id) ?: return@run
            val cached = dao.lyrics(id)
            if (player.value.id == id && cached != null && cached.status != "error") {
                lyrics.value = cached
            }
            val result = app.lyrics.resolve(song, refresh)
            if (player.value.id == id) lyrics.value = result
        }
    }

    private fun cancelSearchJobs() {
        searchDebounceJob?.cancel()
        searchDebounceJob = null
        searchBucketJobs.values.forEach { it.cancel() }
        searchBucketJobs.clear()
        searchGeneration++
    }

    private val searchBucketKinds = setOf("songs", "artists", "albums", "videos")

    private fun SearchState.bucketRef(targetKind: String): SearchBucket<*> = when (targetKind) {
        "songs" -> songBucket
        "artists" -> artistBucket
        "albums" -> albumBucket
        "videos" -> videoBucket
        else -> error("Unsupported search bucket: $targetKind")
    }

    private fun <T> SearchBucket<T>.withSuccess(
        incoming: List<T>,
        nextCursor: String?,
        more: Boolean,
        refresh: Boolean,
        key: (T) -> Any?,
    ): SearchBucket<T> = SearchBucket(
        items = ((if (more && !refresh) items else emptyList()) + incoming).distinctBy(key),
        cursor = nextCursor,
        status = SearchBucketStatus.Success,
        error = null,
        expired = false,
    )

    private fun <T> SearchBucket<T>.withFailure(
        message: String,
        expired: Boolean,
        more: Boolean,
        refresh: Boolean,
    ): SearchBucket<T> = SearchBucket(
        items = if (more || refresh) items else emptyList(),
        cursor = if (expired) null else cursor,
        status = SearchBucketStatus.Error,
        error = message,
        expired = expired,
    )

    private inline fun SearchState.mapBucket(
        bucketKind: String,
        crossinline transformSongs: (SearchBucket<Song>) -> SearchBucket<Song> = { it },
        crossinline transformCards: (SearchBucket<JsonObject>) -> SearchBucket<JsonObject> = { it },
        crossinline transformVideos: (SearchBucket<YouTubeVideoItem>) -> SearchBucket<YouTubeVideoItem> = { it },
    ): SearchState = when (bucketKind) {
        "songs" -> copy(songBucket = transformSongs(songBucket))
        "artists" -> copy(artistBucket = transformCards(artistBucket))
        "albums" -> copy(albumBucket = transformCards(albumBucket))
        "videos" -> copy(videoBucket = transformVideos(videoBucket))
        else -> this
    }

    fun selectSearchCategory(kind: String) {
        val before = search.value
        if (kind == before.kind) return
        cancelFeaturedPlayback()
        search.update { it.copy(kind = kind) }
        if (kind == "videos" && networkAvailable && !player.value.buffering && !player.value.playing) {
            app.prepareAudioForSearch(video = true)
        }
        val current = search.value
        if (kind in searchBucketKinds && current.query.trim().length >= 2 && !current.pending) {
            if (current.bucketRef(kind).status == SearchBucketStatus.Idle && searchBucketJobs[kind]?.isActive != true) {
                val own = searchGeneration
                searchBucketJobs[kind] = viewModelScope.launch {
                    fetchSearchBucket(kind, more = false, refresh = false, own = own)
                }
            }
        }
    }

    private val suggestionItems = MutableStateFlow<List<String>>(emptyList())
    val searchSuggestions: StateFlow<List<String>> = suggestionItems.asStateFlow()
    private var suggestionDebounce: Job? = null
    private var suggestionGeneration = 0L
    private var lastSubmittedQuery = ""

    internal fun clearSuggestions() {
        suggestionGeneration++
        suggestionDebounce?.cancel()
        suggestionDebounce = null
        suggestionItems.value = emptyList()
    }

    private fun requestSuggestions(query: String) {
        clearSuggestions()
        val trimmed = SearchSuggestions.trimQuery(query)
        if (trimmed.length < SearchSuggestions.minChars || trimmed == lastSubmittedQuery || !networkAvailable) return
        val generation = suggestionGeneration
        suggestionDebounce = viewModelScope.launch {
            delay(SearchSuggestions.debounceMs)
            suggestionDebounce = null
            if (!networkAvailable || search.value.query != query || player.value.buffering ||
                searchBucketJobs.values.any { it.isActive }
            ) return@launch
            val terms = try {
                // Cancelling an evaluation tears down the shared QuickJS session.
                val suggestions = withContext(NonCancellable) { app.provider.searchSuggestions(trimmed) }
                SearchSuggestions.visible(trimmed, suggestions)
            } catch (_: Exception) {
                emptyList()
            }
            if (isActive && generation == suggestionGeneration && networkAvailable && search.value.query == query) {
                suggestionItems.value = terms
            }
        }
    }

    val recentSearches: StateFlow<List<String>> = app.preferences.data.map { it.recentSearches() }
        .stateIn(viewModelScope, SharingStarted.Eagerly, emptyList())

    private fun Preferences.recentSearches(): List<String> = RecentSearches.restore(
        this[recentSearchesKey]?.let { stored -> runCatching { Json.decodeFromString<List<String>>(stored) }.getOrNull() }.orEmpty()
    )

    private fun changeRecentSearches(change: (List<String>) -> List<String>) {
        viewModelScope.launch {
            app.preferences.edit { it[recentSearchesKey] = Json.encodeToString(change(it.recentSearches())) }
        }
    }

    /** Submitting, picking a term or opening a result keeps the query; typing alone does not. */
    fun recordSearch() {
        val query = search.value.query
        changeRecentSearches { RecentSearches.record(it, query) }
    }
    fun openSearchResult(kind: String, id: String, title: String) { recordSearch(); openRemote(kind, id, title) }
    fun removeRecentSearch(term: String) = changeRecentSearches { RecentSearches.remove(it, term) }
    fun clearRecentSearches() = changeRecentSearches { emptyList() }

    fun pickSuggestion(term: String) {
        query(term)
        submitSearch()
    }

    fun query(value: String, kind: String = search.value.kind) {
        val nextQuery = value.take(200)
        val before = search.value
        if (nextQuery == before.query && kind == before.kind) return
        if (nextQuery == before.query && kind != before.kind) {
            selectSearchCategory(kind)
            return
        }
        cancelSearchJobs()
        cancelFeaturedPlayback()
        requestSuggestions(nextQuery)
        val nextKind = if (nextQuery.trim().isEmpty()) "all" else kind
        if (nextQuery.trim().length < 2) {
            search.value = SearchState(query = nextQuery, kind = nextKind)
            return
        }
        val own = searchGeneration
        search.value = SearchState(query = nextQuery, kind = nextKind, pending = true)
        searchDebounceJob = viewModelScope.launch {
            delay(300)
            startInitialSearch(own, search.value.kind)
        }
    }

    fun submitSearch() {
        clearSuggestions()
        val current = search.value
        recordSearch()
        lastSubmittedQuery = SearchSuggestions.trimQuery(current.query)
        if (networkAvailable && !player.value.buffering && !player.value.playing &&
            current.query.trim().length >= 2 && current.kind in setOf("all", "songs", "videos"))
            app.prepareAudioForSearch(video = current.kind == "videos")
        if (!current.pending || current.query.trim().length < 2) return
        searchDebounceJob?.cancel()
        searchDebounceJob = null
        startInitialSearch(searchGeneration, current.kind)
    }

    private fun startInitialSearch(own: Long, priorityKind: String) {
        if (own != searchGeneration) return
        val includeVideos = priorityKind == "videos"
        search.update { state ->
            if (own != searchGeneration) return@update state
            state.copy(
                pending = false,
                songBucket = if (state.songBucket.status == SearchBucketStatus.Idle) state.songBucket.copy(status = SearchBucketStatus.Loading, error = null) else state.songBucket,
                artistBucket = if (state.artistBucket.status == SearchBucketStatus.Idle) state.artistBucket.copy(status = SearchBucketStatus.Loading, error = null) else state.artistBucket,
                albumBucket = if (state.albumBucket.status == SearchBucketStatus.Idle) state.albumBucket.copy(status = SearchBucketStatus.Loading, error = null) else state.albumBucket,
                videoBucket = if (includeVideos && state.videoBucket.status == SearchBucketStatus.Idle) state.videoBucket.copy(status = SearchBucketStatus.Loading, error = null) else state.videoBucket,
            )
        }
        val orderedKinds = when (priorityKind) {
            "artists" -> listOf("artists", "songs", "albums")
            "albums" -> listOf("albums", "songs", "artists")
            "videos" -> listOf("videos", "songs", "artists", "albums")
            else -> listOf("songs", "artists", "albums")
        }
        for (bucketKind in orderedKinds) {
            searchBucketJobs[bucketKind]?.cancel()
            searchBucketJobs[bucketKind] = viewModelScope.launch {
                fetchSearchBucket(bucketKind, more = false, refresh = false, own = own)
            }
        }
    }

    fun moreSearch() {
        val current = search.value
        val kind = current.kind
        if (kind == "all" || current.pending || current.loading || current.cursor == null || current.error != null) return
        val own = searchGeneration
        searchBucketJobs[kind]?.cancel()
        searchBucketJobs[kind] = viewModelScope.launch {
            fetchSearchBucket(kind, more = true, refresh = false, own = own)
        }
    }

    fun retrySearch(targetKind: String = search.value.kind) {
        val current = search.value
        if (targetKind !in searchBucketKinds || current.query.trim().length < 2) return
        val bucket = current.bucketRef(targetKind)
        if (bucket.loading) return
        val refresh = bucket.expired
        val more = !refresh && bucket.cursor != null && bucket.items.isNotEmpty()
        val own = searchGeneration
        searchBucketJobs[targetKind]?.cancel()
        searchBucketJobs[targetKind] = viewModelScope.launch {
            fetchSearchBucket(targetKind, more = more, refresh = refresh, own = own)
        }
    }

    private suspend fun fetchSearchBucket(bucketKind: String, more: Boolean, refresh: Boolean, own: Long) {
        val before = search.value
        if (own != searchGeneration || before.query.trim().length < 2) return
        val cursor = before.bucketRef(bucketKind).cursor.takeIf { more && !refresh }
        search.update { current ->
            if (own != searchGeneration) return@update current
            current.mapBucket(
                bucketKind,
                transformSongs = { it.copy(status = SearchBucketStatus.Loading, error = null) },
                transformCards = { it.copy(status = SearchBucketStatus.Loading, error = null) },
                transformVideos = { it.copy(status = SearchBucketStatus.Loading, error = null) },
            ).copy(pending = false)
        }
        try {
            if (bucketKind == "videos") {
                val page = app.provider.searchVideos(before.query.trim(), cursor)
                currentCoroutineContext().ensureActive()
                search.update { current ->
                    if (own != searchGeneration) return@update current
                    current.copy(
                        videoBucket = current.videoBucket.withSuccess(
                            page.videos,
                            page.nextCursor,
                            more,
                            refresh,
                        ) { it.videoId }
                    )
                }
            } else {
                val result = app.provider.call(
                    "search",
                    buildJsonObject {
                        put("query", before.query.trim())
                        put("kind", bucketKind)
                        if (cursor != null) put("cursor", cursor)
                    }
                )
                currentCoroutineContext().ensureActive()
                val nextCursor = result["nextCursor"]?.jsonPrimitive?.contentOrNull
                if (bucketKind == "songs") {
                    val incoming = result["songs"]?.jsonArray?.map { remoteSong(it.jsonObject) }.orEmpty()
                    search.update { current ->
                        if (own != searchGeneration) return@update current
                        current.copy(songBucket = current.songBucket.withSuccess(incoming, nextCursor, more, refresh) { it.id })
                    }
                } else {
                    val incoming = searchCards(bucketKind, result)
                    search.update { current ->
                        if (own != searchGeneration) return@update current
                        current.mapBucket(
                            bucketKind,
                            transformCards = { it.withSuccess(incoming, nextCursor, more, refresh) { card -> card["id"] } },
                        )
                    }
                }
            }
        } catch (error: Exception) {
            currentCoroutineContext().ensureActive()
            val expired = Regex("caduc|expired", RegexOption.IGNORE_CASE).containsMatchIn(error.message.orEmpty())
            val message = if (expired) uiText("android.ui.errSearchExpired") else uiText("android.ui.errSearch")
            // A failed first page must not leave the previous query's results under the new one.
            search.update { current ->
                if (own != searchGeneration) return@update current
                current.mapBucket(
                    bucketKind,
                    transformSongs = { it.withFailure(message, expired, more, refresh) },
                    transformCards = { it.withFailure(message, expired, more, refresh) },
                    transformVideos = { it.withFailure(message, expired, more, refresh) },
                )
            }
        }
    }
    fun openLocal(kind: String,id: String,title: String,songs: List<Song>,artwork: String? = null,artist: String? = null) {
        cancelFeaturedPlayback()
        detail.value?.let { history.add(it.forHistory()) }; detailJob?.cancel(); generation++
        detail.value=DetailState(kind,id,title,artwork=artwork,songs=songs,artist=artist)
    }
    fun canOpenArtistLink(ref: ArtistLinkRef, librarySongs: Collection<Song>): Boolean =
        !ref.id.isNullOrBlank() || librarySongs.any { it.artist == ref.name }

    fun openArtistLink(ref: ArtistLinkRef, fallbackArtwork: String? = null) {
        val id = ref.id?.takeIf(String::isNotBlank)
        if (id != null) {
            openRemote("artist", id, ref.name)
            return
        }
        val localSongs = library.value.songs.filter { it.artist == ref.name }
        if (localSongs.isNotEmpty()) {
            openLocal("localartist", ref.name, ref.name, localSongs, fallbackArtwork ?: localSongs.firstNotNullOfOrNull { it.artwork })
        }
    }

    fun openRemote(kind: String,id: String,title: String) {
        cancelFeaturedPlayback()
        detail.value?.let { history.add(it.forHistory()) }
        loadRemote(kind,id,title)
    }
    private fun loadRemote(kind: String,id: String,title: String) {
        detailJob?.cancel(); val token=++generation
        detail.value=DetailState(kind,id,title,loading=true)
        detailJob=run("load") {
            if(!networkAvailable) storedAlbum(kind,id)?.let { if(token==generation) detail.value=it; return@run }
            try {
                val value=app.provider.call(kind,buildJsonObject { put("id",id) })
                if(token!=generation) return@run
                val parsedVideos = value["videos"]?.jsonArray.orEmpty().mapNotNull { elem ->
                    runCatching { providerJson.decodeFromJsonElement<YouTubeVideoItem>(elem) }.getOrNull()
                }
                val parsedArtists = parseArtistRefsArray(value["artists"]?.jsonArray)
                detail.value=DetailState(kind,id,value["title"]?.jsonPrimitive?.content ?: value["name"]?.jsonPrimitive?.content ?: title,
                    value["description"]?.jsonPrimitive?.contentOrNull.orEmpty(),value["artwork"]?.jsonPrimitive?.contentOrNull,
                    (value["songs"] ?: value["topSongs"])?.jsonArray?.map { remoteSong(it.jsonObject) }.orEmpty(),
                    value["albums"]?.jsonArray.orEmpty().map { it.jsonObject },
                    value["similar"]?.jsonArray?.map { it.jsonObject }.orEmpty(),
                    moreSongs=value["expandable"]?.jsonObject?.get("songs")?.jsonPrimitive?.booleanOrNull ?: false,
                    moreAlbums=value["expandable"]?.jsonObject?.get("albums")?.jsonPrimitive?.booleanOrNull ?: false,
                    moreSingles=value["expandable"]?.jsonObject?.get("singles")?.jsonPrimitive?.booleanOrNull ?: false,
                    year=value["year"]?.jsonPrimitive?.intOrNull,
                    artist=parsedArtists.joinToString(", ") { it.name }.ifBlank { null },
                    banner=value["banner"]?.jsonPrimitive?.contentOrNull,
                    singles=value["singles"]?.jsonArray.orEmpty().map { it.jsonObject },
                    videos=parsedVideos,
                    moreVideos=value["expandable"]?.jsonObject?.get("videos")?.jsonPrimitive?.booleanOrNull ?: false,
                    artistRefs=parsedArtists)
                if(kind=="album") detail.value?.let { page -> run { refreshKeptAlbum(page) } }
            } catch(error: Exception) {
                // A provider timeout is a failure with Reintentar, unlike leaving the page.
                currentCoroutineContext().ensureActive()
                val stored=storedAlbum(kind,id)
                if(token==generation) detail.value=stored ?: detail.value?.copy(loading=false,error=uiText("android.ui.errPage"))
            }
        }
    }
    fun artistSongs() {
        val old=detail.value ?: return
        if(old.loading) return
        val token=generation
        detailJob=run("load") {
            detail.value=old.copy(loading=true)
            try {
                val value=app.provider.call("artistSongs",buildJsonObject { put("id",old.id); old.cursor?.let { put("cursor",it) } })
                val cursor=value["nextCursor"]?.jsonPrimitive?.contentOrNull
                if(token==generation) detail.value=old.copy(songs=(old.songs+value.getValue("songs").jsonArray.map { remoteSong(it.jsonObject) }).distinctBy { it.id },
                    cursor=cursor,moreSongs=cursor!=null,loading=false,error=null)
            } catch(error: Exception) { currentCoroutineContext().ensureActive(); if(token==generation) detail.value=old.copy(error=uiText("android.ui.errMoreSongs")) }
        }
    }
    fun artistReleases(kind: String) {
        val old=detail.value ?: return
        if(old.loading) return
        val token=generation
        detailJob=run("load") {
            detail.value=old.copy(loading=true)
            try {
                val value=app.provider.call("artistReleases",buildJsonObject { put("id",old.id); put("kind",kind); old.releaseCursors[kind]?.let { put("cursor",it) } })
                val cursor=value["nextCursor"]?.jsonPrimitive?.contentOrNull
                val additions=value.getValue("albums").jsonArray.map { it.jsonObject }
                if(token==generation) detail.value=old.copy(
                    albums=if(kind=="albums") (old.albums+additions).distinctBy { it["id"] } else old.albums,
                    singles=if(kind=="singles") (old.singles+additions).distinctBy { it["id"] } else old.singles,
                    loading=false,error=null,
                    moreAlbums=if(kind=="albums") cursor!=null else old.moreAlbums,moreSingles=if(kind=="singles") cursor!=null else old.moreSingles,
                    releaseCursors=if(cursor==null) old.releaseCursors-kind else old.releaseCursors+(kind to cursor))
            } catch(error: Exception) { currentCoroutineContext().ensureActive(); if(token==generation) detail.value=old.copy(error=uiText("android.ui.errMoreReleases")) }
        }
    }
    fun artistVideos() {
        val old = detail.value ?: return
        if (old.loading) return
        if (networkAvailable && !player.value.buffering && !player.value.playing) {
            app.prepareAudioForSearch(video = true)
        }
        val token = generation
        detailJob = run("load") {
            detail.value = old.copy(loading = true)
            try {
                val page = app.provider.artistVideos(old.id, old.videoCursor)
                val cursor = page.nextCursor
                if (token == generation) {
                    detail.value = old.copy(
                        videos = (old.videos + page.videos).distinctBy { it.videoId },
                        videoCursor = cursor,
                        moreVideos = cursor != null,
                        loading = false,
                        error = null,
                    )
                }
            } catch (error: Exception) {
                currentCoroutineContext().ensureActive()
                if (token == generation) detail.value = old.copy(error = uiText("android.ui.errMoreVideos"))
            }
        }
    }
    fun discover(force: Boolean = false) {
        if (discoveryJob?.isActive == true) return
        discoveryJob = viewModelScope.launch {
            loadDiscoveryCache.join()
            val now = System.currentTimeMillis()
            val cacheAge = discoveryCache.value?.let { now - it.fetchedAt }
            if (!force && cacheAge != null && cacheAge in 0..discoveryCacheTtl) return@launch

            val snapshot = library.first { it.ready }
            val seeds = withContext(Dispatchers.Default) { discoverySeeds(snapshot) }
            if (seeds.isEmpty()) return@launch
            discoveryLoading.value = true
            discoveryFailed.value = false
            try {
                val year = homeYear()
                val excluded = withContext(Dispatchers.Default) {
                    val inputs = DiscoveryInputs(snapshot)
                    JsonArray((inputs.collectionIds() + inputs.listenedIds).mapNotNull { id ->
                        id.takeIf { it.startsWith("youtube:") }?.removePrefix("youtube:")?.let(::JsonPrimitive)
                    })
                }
                val songGroups = mutableListOf<List<Song>>()
                val albumGroups = mutableListOf<List<JsonObject>>()
                for (seed in seeds) {
                    val data = app.provider.call("recommendations", buildJsonObject {
                        put("seed", Json.parseToJsonElement(seed.metadata))
                        put("excluded", excluded)
                        put("year", year)
                    })
                    songGroups.add(data["songs"]?.jsonArray?.map { remoteSong(it.jsonObject) }.orEmpty())
                    albumGroups.add(data["albums"]?.jsonArray?.map { it.jsonObject }.orEmpty())
                }
                val latest = library.value
                val result = withContext(Dispatchers.Default) {
                    val exclusions = DiscoveryExclusions(DiscoveryInputs(latest))
                    val songs = interleaveDiscovery(songGroups) { it.id }.filter { exclusions.permits(it) }.take(12).toList()
                    val albums = interleaveDiscovery(albumGroups) { it.homeAlbumId to it["year"] }
                        .filter { it.homeAlbumId !in exclusions.albumIds }.toList()
                    DiscoveryCache(songs, currentYearReleases(albums, year), System.currentTimeMillis())
                }
                discoveryCache.value = result
                try {
                    app.preferences.edit { it[discoveryCacheKey] = Json.encodeToString(result) }
                } catch (_: IOException) {
                    // The refreshed selection is still available in memory.
                }
            } catch (_: Exception) {
                currentCoroutineContext().ensureActive()
                discoveryFailed.value = true
            } finally {
                discoveryLoading.value = false
            }
        }
    }
    override fun onCleared() {
        social.release()
        networkRefreshJob?.cancel()
        lyricsJob?.cancel()
        if (networkCallbackRegistered) {
            try {
                connectivity?.unregisterNetworkCallback(networkCallback)
            } catch (_: Exception) {
                // Already unregistered or system service unavailable.
            }
            networkCallbackRegistered = false
        }
        MediaController.releaseFuture(controllerFuture)
        super.onCleared()
    }

    companion object {
        private fun parseSavedAlbum(row: SavedAlbumRow) = SavedAlbum(row, Json.parseToJsonElement(row.songs).jsonArray.map { remoteSong(it.jsonObject) })
        fun remoteSong(value: JsonObject)=Song(id="youtube:${value.getValue("videoId").jsonPrimitive.content}",title=value.getValue("title").jsonPrimitive.content,
            artist=value["artists"]?.jsonArray?.joinToString(", ") { it.jsonPrimitive.content }.orEmpty(),album=value["album"]?.jsonPrimitive?.contentOrNull.orEmpty(),
            duration=((value["duration"]?.jsonPrimitive?.doubleOrNull ?: 0.0)*1000).toLong(),artwork=value["artwork"]?.jsonPrimitive?.contentOrNull,metadata=value.toString(),
            artistId=value["artistRefs"]?.jsonArray?.firstOrNull()?.jsonObject?.get("id")?.jsonPrimitive?.contentOrNull,albumId=value["albumId"]?.jsonPrimitive?.contentOrNull)
    }
}
