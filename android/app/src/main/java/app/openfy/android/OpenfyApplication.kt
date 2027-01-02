package app.openfy.android

import android.app.Application
import androidx.lifecycle.ProcessLifecycleOwner
import androidx.datastore.core.handlers.ReplaceFileCorruptionHandler
import androidx.datastore.preferences.core.emptyPreferences
import androidx.datastore.preferences.preferencesDataStore
import androidx.media3.database.StandaloneDatabaseProvider
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.cache.CacheDataSource
import androidx.media3.datasource.cache.LeastRecentlyUsedCacheEvictor
import androidx.media3.datasource.cache.NoOpCacheEvictor
import androidx.media3.datasource.cache.SimpleCache
import androidx.room.Room
import app.openfy.android.data.*
import app.openfy.android.provider.YouTubeRuntime
import app.openfy.android.playback.AudioLoginRequirement
import app.openfy.android.playback.NowPlaying
import app.openfy.android.playback.PlaybackCommandBridge
import app.openfy.android.playback.RecoveryNotice
import app.openfy.android.playback.SchemeRoutingDataSource
import app.openfy.android.playback.ShuffleMode
import app.openfy.android.playback.TrackMixAnalysis
import app.openfy.android.playback.YouTubeDataSource
import app.openfy.android.playback.YouTubeVideoDataSource
import app.openfy.android.downloads.Downloads
import app.openfy.android.lyrics.LyricsRepository
import app.openfy.android.sync.SyncClient
import app.openfy.android.sync.TelemetrySync
import app.openfy.android.ui.MotionRepository
import app.openfy.android.ui.Motion
import app.openfy.android.ui.motionArtist
import app.openfy.android.ui.motionNetworkChanges
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import okhttp3.OkHttpClient
import java.io.File

val android.content.Context.preferences by preferencesDataStore("openfy")
// Theme and mode only, in their own small file: MainActivity reads it before the first frame, and a damaged file
// falls back to Clásico instead of crashing.
val android.content.Context.themePreferences by preferencesDataStore("openfy-theme",
    corruptionHandler = ReplaceFileCorruptionHandler { emptyPreferences() })

/** One song of the repeat-all next round: [queueId] tells repeated songs apart. */
data class NextRoundSong(val songId: String, val queueId: String)

@androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
class OpenfyApplication : Application() {
    val scope = CoroutineScope(SupervisorJob()+Dispatchers.IO)
    val database by lazy {
        Room.databaseBuilder(this, LibraryDatabase::class.java, "openfy.db")
            .addMigrations(
                LibraryDatabase.MIGRATION_1_2,
                LibraryDatabase.MIGRATION_2_3,
                LibraryDatabase.MIGRATION_3_4,
                LibraryDatabase.MIGRATION_4_5,
                LibraryDatabase.MIGRATION_5_6,
                LibraryDatabase.MIGRATION_6_7,
                LibraryDatabase.MIGRATION_7_8,
                LibraryDatabase.MIGRATION_8_9,
            )
            .build()
    }
    // Read lazily on the runtime's own thread: the bundle is ~2 MB and first access happens on Main.
    private fun providerSources() = assets.open("provider/polyfills.js").bufferedReader().use { it.readText() } to
        assets.open("provider/openfy-provider.js").bufferedReader().use { it.readText() }
    val http by lazy { OkHttpClient.Builder().connectTimeout(15,java.util.concurrent.TimeUnit.SECONDS).readTimeout(15,java.util.concurrent.TimeUnit.SECONDS).build() }
    val provider by lazy { YouTubeRuntime(::providerSources, baseHttpClient = http) }
    val repository by lazy { LibraryRepository(this,database,provider) }
    // A long catalog request must never hold up audio URL renewal or the next track.
    val audioProvider by lazy {
        YouTubeRuntime(::providerSources, baseHttpClient = http, audioCacheDirectory = File(cacheDir, "audio-sdk-v1"))
    }
    private val audioPreparationRequested = java.util.concurrent.atomic.AtomicBoolean()

    private val videoPreparationRequested = java.util.concurrent.atomic.AtomicBoolean()

    // Explicit selection only. Warm the two format caches while the queue is being built.
    internal fun prepareMusicVideo(id: String) {
        if (app.openfy.android.playback.VideoModeStore.access.value != app.openfy.android.playback.VideoAccess.Stream) return
        scope.launch {
            try {
                audioProvider.call("prepareVideo", buildJsonObject {
                    put("id", id)
                    put("quality", playbackCommands?.videoController?.preferredVideoQuality() ?: 360)
                })
            } catch (error: CancellationException) {
                throw error
            } catch (_: Exception) {
                // On-demand resolution owns errors and login prompts.
            }
        }
    }

    // An explicit search may warm a session, never a particular media item.
    internal fun prepareAudioForSearch(video: Boolean = false) {
        val requested = if (video) videoPreparationRequested else audioPreparationRequested
        if (requested.get()) return
        scope.launch {
            val connection = getSystemService(android.net.ConnectivityManager::class.java) ?: return@launch
            val network = connection.getNetworkCapabilities(connection.activeNetwork) ?: return@launch
            if (connection.isActiveNetworkMetered ||
                !network.hasCapability(android.net.NetworkCapabilities.NET_CAPABILITY_NOT_METERED) ||
                !network.hasCapability(android.net.NetworkCapabilities.NET_CAPABILITY_VALIDATED) ||
                connection.restrictBackgroundStatus == android.net.ConnectivityManager.RESTRICT_BACKGROUND_STATUS_ENABLED ||
                !requested.compareAndSet(false, true)) return@launch
            try {
                audioProvider.call(if (video) "prepareVideo" else "prepareAudio", buildJsonObject {})
            } catch (error: CancellationException) {
                throw error
            } catch (_: Exception) {
                // The normal playback path will try again on demand.
            }
        }
    }

    // MediaSession does not preserve the original provider exception across the controller boundary.
    internal var audioLoginRequirement: AudioLoginRequirement? = null
    /** Why the song with this media id stopped, for the alert; same boundary as above. */
    @Volatile internal var playbackFailure: Pair<String, Throwable>? = null
    internal val recoveryNotice = MutableStateFlow<RecoveryNotice?>(null)
    // Instrumented debug tests can supply deterministic failures without contacting a provider.
    @Volatile internal var testAudioSource: DataSource.Factory? = null
    // Single WAL-enabled SQLiteOpenHelper shared by SimpleCache(downloads/audio) and DownloadManager
    // to prevent SQLiteDatabaseLockedException across concurrent startup writes on exoplayer_internal.db.
    internal val downloadsDatabaseProvider by lazy { ExoDatabaseProvider(this, StandaloneDatabaseProvider.DATABASE_NAME) }
    // Ephemeral motion-video cache uses its own SQLite file so HLS cache writes never contend with downloads.
    private val motionDatabaseProvider by lazy { ExoDatabaseProvider(this, "exoplayer_motion.db") }
    val cache by lazy { SimpleCache(File(filesDir,"downloads/audio"),NoOpCacheEvictor(),downloadsDatabaseProvider) }
    internal val motion by lazy { MotionRepository(this) }
    /** Published by PlaybackService, read by the live wallpaper. */
    internal val nowPlaying = MutableStateFlow(NowPlaying())
    internal val wallpaperAttached = MutableStateFlow(false)
    internal val wallpaperVideoReady = MutableSharedFlow<String>()

    /** One transfer for both destinations, cancelled on track, network or preference changes. */
    private suspend fun prepareWallpaperArt() {
        wallpaperAttached.collectLatest { attached ->
            if (!attached) return@collectLatest
            combine(nowPlaying, motionNetworkChanges(this), preferences.data) { playback, allowed, prefs ->
                playback.songId?.takeIf { playback.active && allowed && prefs[Motion] != false }
            }.distinctUntilChanged().collectLatest prepare@{ id ->
                if (id == null) return@prepare
                delay(1500) // Skip tracks the listener immediately advances past.
                try {
                    val song = database.library().song(id) ?: return@prepare
                    if (motion.prepareWallpaper(song.motionArtist(), song.album)) wallpaperVideoReady.emit(id)
                } catch (error: CancellationException) {
                    throw error
                } catch (_: Exception) {
                    // An optional artwork failure must not interrupt audio or the next lookup.
                }
            }
        }
    }
    /** Current 3-state Shuffle mode (`Off`, `Shuffle`, `Smart`), published by [PlaybackService]. */
    val shuffleMode = MutableStateFlow(ShuffleMode.Off)
    /** Repeat-all preview of the round after the current one, in the order [PlaybackService] will play it; empty otherwise. */
    val nextRound = MutableStateFlow<List<NextRoundSong>>(emptyList())
    /** In-process command bridge to [PlaybackService] for 3-state shuffle and queue replacement. */
    @Volatile var playbackCommands: PlaybackCommandBridge? = null
    private val _mixAnalyzed = MutableSharedFlow<Pair<String, TrackMixAnalysis>>(extraBufferCapacity = 32)
    internal val mixAnalyzed: SharedFlow<Pair<String, TrackMixAnalysis>> = _mixAnalyzed.asSharedFlow()
    internal fun notifyMixAnalyzed(songId: String, analysis: TrackMixAnalysis) {
        _mixAnalyzed.tryEmit(songId to analysis)
    }
    /** Set only by debug design QA (DesignQaTest); release builds ignore it. */
    @Volatile internal var qaUnmetered = false
    internal val isDebuggable get() = applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE != 0
    internal val motionVideoCache by lazy {
        SimpleCache(File(cacheDir, "motion-video"), LeastRecentlyUsedCacheEvictor(300L * 1024 * 1024), motionDatabaseProvider)
    }
    /** Audio effects (equalizer, "Ajustar volumen"): one controller and one settings store per process. */
    val effects by lazy { app.openfy.android.playback.EffectsController() }
    val effectsSettings by lazy { app.openfy.android.playback.EffectsSettingsStore(this, scope) }
    /** YouTube reports a loudness with every resolve; it feeds the gain and is stored on the song row once per change. */
    internal fun onYouTubeLoudness(videoId: String, loudnessDb: Double) {
        val songId = "youtube:$videoId"
        val lufs = app.openfy.android.playback.youtubeLoudnessToLufs(loudnessDb)
        if (effects.loudnessOf(songId)?.integrated == lufs) return
        effects.setLoudness(songId, app.openfy.android.playback.LoudnessInfo(lufs, null))
        scope.launch { runCatching { database.library().setStreamLoudness(songId, lufs) } }
    }
    // Used by DownloadManager: validates and persists openfy.resource metadata in app.cache.
    val upstreamFactory by lazy { DefaultDataSource.Factory(this,YouTubeDataSource.Factory(audioProvider,http,cache,::onYouTubeLoudness,writeCacheMetadata=true)) }
    // Used by playback: read-only against app.cache so streaming never writes to exoplayer_internal.db.
    private val playbackUpstreamFactory by lazy { DefaultDataSource.Factory(this,YouTubeDataSource.Factory(audioProvider,http,cache,::onYouTubeLoudness,writeCacheMetadata=false)) }
    // Playback reads explicit downloads when available, falls back to upstream on cache errors, and routes local files directly.
    val audioFactory: DataSource.Factory by lazy {
        val cachedYouTube = CacheDataSource.Factory()
            .setCache(cache)
            .setCacheWriteDataSinkFactory(null)
            .setUpstreamDataSourceFactory(playbackUpstreamFactory)
            .setFlags(CacheDataSource.FLAG_IGNORE_CACHE_ON_ERROR)
        val localFiles = DefaultDataSource.Factory(this)
        DataSource.Factory {
            val fixture = if (BuildConfig.DEBUG) testAudioSource else null
            fixture?.createDataSource() ?: SchemeRoutingDataSource(cachedYouTube, localFiles)
        }
    }
    // Direct uncached streaming for `openfy://youtube-video/<id>/<q>`: video bytes are never written to disk.
    val videoFactory: DataSource.Factory by lazy { YouTubeVideoDataSource.Factory(audioProvider, http) }
    val downloads by lazy { Downloads(this) }
    val lyrics by lazy { LyricsRepository(this) }
    val sync by lazy { SyncClient(this) }
    val telemetry by lazy { TelemetrySync(this) }
    val updates by lazy { app.openfy.android.updates.GitHubUpdates(this) }
    override fun onCreate() {
        super.onCreate()
        DiagnosticsLog.init(this)
        DiagnosticsLog.info("OpenfyApp", "onCreate version=${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE})")
        repository.onChanged = { sync.schedule() }
        sync.startMonitoring(ProcessLifecycleOwner.get().lifecycle)
        scope.launch { runCatching { telemetry.ensureBackfill() } }
        scope.launch { downloads.reconcile(); sync.schedule() }
        scope.launch { downloads.upgradeArtwork() }
        scope.launch { prepareWallpaperArt() }
        // Parsing the ~2 MB provider bundle dominated the first tap-to-play; do it before the user asks.
        // It stays local: YouTube is still contacted only when playback is requested.
        scope.launch { delay(1500); runCatching { audioProvider.warm() } }
        // The neutral ambient texture is shared by the player and the wallpaper preview in Ajustes.
        scope.launch { runCatching { app.openfy.android.ui.neutralLightTexture() } }
        // Pre-warm branding catalogs and system font typefaces off Main after audio warm-up.
        scope.launch {
            delay(2500)
            runCatching {
                app.openfy.android.ui.BrandingCatalog.warm(this@OpenfyApplication)
                app.openfy.android.ui.FontStore.warmSystemPresets(this@OpenfyApplication)
            }
        }
        // Songs imported without ReplayGain tags or mix cues get measured on the device when nothing is playing.
        scope.launch {
            delay(8000)
            runCatching { app.openfy.android.playback.LoudnessScanWorker.schedule(this@OpenfyApplication) }
            runCatching { app.openfy.android.playback.MixScanWorker.schedule(this@OpenfyApplication) }
        }
        // Both scans end as soon as something plays; what is left continues once it stops.
        scope.launch {
            nowPlaying.map { it.playing }.distinctUntilChanged().drop(1).collectLatest { playing ->
                if (playing) return@collectLatest
                delay(15_000)
                val dao = database.library()
                runCatching {
                    if (dao.unscanned().isNotEmpty()) app.openfy.android.playback.LoudnessScanWorker.schedule(this@OpenfyApplication)
                    if (dao.unscannedMix().isNotEmpty()) app.openfy.android.playback.MixScanWorker.schedule(this@OpenfyApplication)
                }
            }
        }
    }
}
