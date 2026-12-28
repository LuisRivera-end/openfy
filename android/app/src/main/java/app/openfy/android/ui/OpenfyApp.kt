package app.openfy.android.ui

import android.Manifest
import android.app.WallpaperManager
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.activity.compose.LocalActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.PredictiveBackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.snapshots.SnapshotStateMap
import androidx.compose.runtime.saveable.listSaver
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.ExperimentalSharedTransitionApi
import androidx.compose.animation.SharedTransitionLayout
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.tween
import androidx.compose.animation.core.updateTransition
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.scaleOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.slideOutVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawOutline
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.layoutId
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.intl.Locale
import androidx.compose.ui.text.intl.LocaleList
import androidx.compose.ui.text.style.Hyphens
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.lerp
import androidx.compose.ui.unit.sp
import androidx.core.content.ContextCompat
import androidx.datastore.preferences.core.Preferences
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.emptyPreferences
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import app.openfy.android.BuildConfig
import app.openfy.android.OpenfyApplication
import app.openfy.android.data.CollectionRules
import app.openfy.android.data.PlaylistRow
import app.openfy.android.data.Song
import app.openfy.android.preferences
import app.openfy.android.themePreferences
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.*
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.*
import java.time.LocalDate
import java.time.ZoneId
import kotlin.math.abs

@Composable internal fun OpenfyApp(vm: OpenfyViewModel, initialTheme: Preferences = emptyPreferences()) {
    val themePreferences by vm.app.themePreferences.data.collectAsStateWithLifecycle(initialValue=initialTheme)
    val preferences by vm.app.preferences.data.collectAsStateWithLifecycle(initialValue=emptyPreferences())
    val systemDark = isSystemInDarkTheme()
    val themeId = normalizeTheme(themePreferences[ThemePref])
    val themeMode = normalizeThemeMode(themePreferences[ThemeModePref])
    val dynamic = themePreferences[ThemeDynamicPref] == true
    val persistedThemeColors = remember(themePreferences[ThemeColorsPref]) {
        normalizeThemeColors(themePreferences[ThemeColorsPref])
    }
    var liveColorOverride by remember { mutableStateOf<Pair<String, ColorChoice>?>(null) }
    LaunchedEffect(persistedThemeColors, liveColorOverride) {
        val override = liveColorOverride ?: return@LaunchedEffect
        if (sameColorChoice(colorChoiceFor(persistedThemeColors, override.first), override.second)) {
            liveColorOverride = null
        }
    }
    val themeColorsMap = remember(persistedThemeColors, liveColorOverride) {
        val override = liveColorOverride
        if (override == null) persistedThemeColors else persistedThemeColors + override
    }
    val brandingContext = LocalContext.current
    val logoChoice = BrandingCatalog.normalizeLogo(themePreferences[LogoPref], BrandingCatalog.logos(brandingContext))
    val fontChoice = BrandingCatalog.normalizeFont(themePreferences[FontPref], BrandingCatalog.androidFonts(brandingContext))
    val fontRevision by FontStore.revision.collectAsStateWithLifecycle()
    val fontFamily = remember(fontChoice, fontRevision) { FontStore.resolveFontFamily(brandingContext, fontChoice) }
    val resolvedLauncherVariant = remember(logoChoice, themeId) {
        BrandingCatalog.launcherVariant(logoChoice, themeId, BrandingCatalog.logos(brandingContext))
    }
    LaunchedEffect(resolvedLauncherVariant) {
        (brandingContext.applicationContext as OpenfyApplication).desiredLauncherVariant = resolvedLauncherVariant
    }
    val context = LocalContext.current
    val configuration = LocalConfiguration.current
    val dynamicActive = themeId == ThemeMaterial && dynamic && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S
    var paletteVersion by remember { mutableIntStateOf(0) }
    if (dynamicActive) {
        // Overlay updates also change Android resources or recreate the Activity.
        DisposableEffect(context) {
            val wallpapers = WallpaperManager.getInstance(context)
            val listener = WallpaperManager.OnColorsChangedListener { _, _ -> paletteVersion++ }
            wallpapers.addOnColorsChangedListener(listener, Handler(Looper.getMainLooper()))
            onDispose { wallpapers.removeOnColorsChangedListener(listener) }
        }
    }
    val theme = remember(themeId, themeMode, systemDark, dynamic, themeColorsMap, context, if (dynamicActive) configuration else null, paletteVersion) {
        resolveTheme(themeId, themeMode, systemDark, dynamic, Build.VERSION.SDK_INT, themeColorsMap) { systemColorScheme(context, it) }
    }
    val (themeColors, _, dark) = theme
    val effects = preferences[Effects] ?: true
    val motionUiPref = preferences[MotionUi] ?: true
    val languagePref = themePreferences[LanguagePref] ?: LocaleSystem
    val strings = remember(context, languagePref, configuration) {
        val sysLocale = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) configuration.locales[0] else @Suppress("DEPRECATION") configuration.locale
        LocaleManager.strings(context, languagePref, sysLocale)
    }
    if (uiStrings !== strings) uiStrings = strings
    val rootReducedMotion = rememberReducedMotion()
    val effectiveMotionUi = motionUiPref && !rootReducedMotion
    val rootMotionConfig = rememberMotionUiConfig(motionUiPref, rootReducedMotion, theme.liquid, theme.style)
    CompositionLocalProvider(
        LocalStrings provides strings,
        LocalArtworkNetwork provides vm.networkOnline,
        LocalReducedMotion provides rootReducedMotion,
        LocalMotionUiConfig provides rootMotionConfig
    ) {
    OpenfyTheme(theme, effects, effectiveMotionUi, fontFamily = fontFamily, isDefaultFont = fontChoice == FontOpenfy) {
        val strings = LocalStrings.current
    val colors = OpenfyTheme.colors
        val activity = LocalActivity.current
        LaunchedEffect(activity, colors.bg) { activity?.window?.decorView?.setBackgroundColor(colors.bg.toArgb()) }
        val library by vm.library.collectAsStateWithLifecycle()
        val player by vm.player.collectAsStateWithLifecycle()
        val search by vm.search.collectAsStateWithLifecycle()
        val detail by vm.detail.collectAsStateWithLifecycle()
        val tab by vm.tab.collectAsStateWithLifecycle()
        val notice by vm.notice.collectAsStateWithLifecycle()
        val importing by vm.app.repository.importing.collectAsStateWithLifecycle()
        val suggestions by vm.recommendations.collectAsStateWithLifecycle()
        val releases by vm.releases.collectAsStateWithLifecycle()
        val update by vm.app.updates.state.collectAsStateWithLifecycle()
        val songMap=remember(library.songs) { library.songs.associateBy { it.id } }
        val current=songMap[player.id]
        val social = remember(vm) { SocialState(vm.app) }
        val link by vm.socialLink.collectAsStateWithLifecycle()
        LaunchedEffect(link) {
            val ref = link ?: return@LaunchedEffect
            if (vm.socialLink.compareAndSet(ref, null)) social.open(ref)
        }
        val page=detail
        val snack=remember { SnackbarHostState() }
        var settings by rememberSaveable { mutableStateOf(false) }
        var showSleepTimer by rememberSaveable { mutableStateOf(false) }
        var playerEqualizer by rememberSaveable { mutableStateOf(false) }
        var playerTransitions by rememberSaveable { mutableStateOf(false) }
        var expanded by rememberSaveable { mutableStateOf(false) }
        // Touching a music video (search, artist shelf) opens the full player in video mode.
        val expandPlayerRequest by vm.expandPlayerRequest.collectAsStateWithLifecycle()
        var handledPlayerRequest by rememberSaveable { mutableLongStateOf(0L) }
        LaunchedEffect(expandPlayerRequest) {
            // The ViewModel counter restarts after process death; the saved mark follows it down.
            if (expandPlayerRequest < handledPlayerRequest) handledPlayerRequest = expandPlayerRequest
            else if (expandPlayerRequest > handledPlayerRequest) { handledPlayerRequest = expandPlayerRequest; expanded = true }
        }
        var actions by remember { mutableStateOf<Song?>(null) }
        var playlistPicker by remember { mutableStateOf<Song?>(null) }
        var create by rememberSaveable { mutableStateOf(false) }
        var rename by remember { mutableStateOf<PlaylistRow?>(null) }
        var removeDownload by remember { mutableStateOf<Song?>(null) }
        var deleteLocalSong by remember { mutableStateOf<Song?>(null) }
        var deletePlaylist by remember { mutableStateOf<PlaylistRow?>(null) }
        var playlistSong by remember { mutableStateOf<Song?>(null) }
        var rankingFacet by rememberSaveable { mutableStateOf(RankingFacet.Songs) }
        var period by rememberSaveable { mutableStateOf("30d") }
        var libraryMode by rememberSaveable { mutableStateOf("Canciones") }
        val artistPage = page?.takeIf { it.kind == "artist" || it.kind == "localartist" }
        val filterKey=page?.let { "${it.kind}:${it.id}" } ?: "tab:$tab"
        // A page keeps its search while it stays open in any tab.
        val queries = rememberSaveable(saver = QueriesSaver) { mutableStateMapOf<String, String>() }
        val query = queries[filterKey].orEmpty()
        fun search(value: String) { if (value.isEmpty()) queries.remove(filterKey) else queries[filterKey] = value }
        LaunchedEffect(filterKey) {
            val open = vm.openPageKeys()
            queries.keys.toList().filter { !it.startsWith("tab:") && it !in open }.forEach(queries::remove)
        }
        var filters by remember(filterKey) { mutableStateOf(Filters()) }
        val persistedFilters=if(artistPage==null) preferences[stringPreferencesKey("filters:$filterKey")] else null
        LaunchedEffect(filterKey,persistedFilters) { filters=persistedFilters?.let { runCatching { Json.decodeFromString<Filters>(it) }.getOrNull() } ?: Filters() }
        val keptAlbumTitles by vm.keptAlbumTitles.collectAsStateWithLifecycle()
        var filterDialog by remember { mutableStateOf(false) }
        var pendingReleaseNotes by remember { mutableStateOf<PendingReleaseNotes?>(null) }
        var showReleaseNotes by rememberSaveable { mutableStateOf(false) }
        val releaseNotesScope = rememberCoroutineScope()
        LaunchedEffect(Unit) {
            withFrameNanos { }
            val prefs = runCatching { vm.app.preferences.data.first() }.getOrElse { return@LaunchedEffect }
            val themePrefs = runCatching { vm.app.themePreferences.data.first() }.getOrElse { emptyPreferences() }
            val catalog = withContext(Dispatchers.IO) { ReleaseNotes.loadBundled(context) }
            val hasPreviousInstall = ReleaseNotes.hasPreviousInstallMarker(context, prefs, themePrefs)
            val pending = ReleaseNotes.resolvePending(
                releases = catalog,
                lastSeen = prefs[ReleaseNotesLastSeenPref],
                currentVersionName = BuildConfig.VERSION_NAME,
                hasPreviousInstall = hasPreviousInstall,
            ) ?: return@LaunchedEffect
            if (pending.persistSilently) {
                vm.app.preferences.edit { it[ReleaseNotesLastSeenPref] = pending.currentVersion }
                return@LaunchedEffect
            }
            pendingReleaseNotes = pending
            showReleaseNotes = true
        }
        val importFiles=rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { uris -> vm.importUris(uris) }
        val importFolder=rememberLauncherForActivityResult(ActivityResultContracts.OpenDocumentTree()) { uri -> if(uri!=null) vm.importFolder(uri) }
        val notifications=rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) {}
        fun launchFiles() { importFiles.launch(arrayOf("audio/*")) }
        fun launchFolder() { importFolder.launch(null) }
        fun requestNotifications() {
            if(android.os.Build.VERSION.SDK_INT>=33 && ContextCompat.checkSelfPermission(context,Manifest.permission.POST_NOTIFICATIONS)!=PackageManager.PERMISSION_GRANTED) notifications.launch(Manifest.permission.POST_NOTIFICATIONS)
        }
        fun download(song: Song) { requestNotifications(); vm.download(song) }
        fun createPlaylist(song: Song? = null) { rename=null; playlistSong=song; create=true }
        fun clearFilters() {
            search(""); val cleared=filters.clearFilters(); filters=cleared
            vm.run { vm.app.preferences.edit { it[stringPreferencesKey("filters:$filterKey")]=Json.encodeToString(cleared) } }
        }

        LaunchedEffect(notice) { notice?.let { snack.showSnackbar(it); vm.notice.value=null } }
        LaunchedEffect(tab,page?.id,library.listening.isNotEmpty()) { if(tab==0 && page==null && library.listening.isNotEmpty()) vm.discover(force=false) }
        val activeRecapSummary by vm.activeRecapSummary.collectAsStateWithLifecycle()
        val recapMuted by vm.recapMuted.collectAsStateWithLifecycle()
        val hasSheetOrDialog = showSleepTimer || actions != null || playlistPicker != null || create || removeDownload != null || deletePlaylist != null || filterDialog || showReleaseNotes || activeRecapSummary != null
        var detailBackProgress by remember { mutableFloatStateOf(0f) }
        PredictiveBackHandler(enabled = page != null && !expanded && !settings && !playerEqualizer && !playerTransitions && !hasSheetOrDialog) { progress ->
            try {
                progress.collect { event -> detailBackProgress = event.progress }
                detailBackProgress = 0f
                vm.back()
            } catch (_: CancellationException) {
                detailBackProgress = 0f
            }
        }
        val threshold=when(period) { "7d" -> LocalDate.now(ZoneId.of("America/Mexico_City")).minusDays(6).toString()
            "30d" -> LocalDate.now(ZoneId.of("America/Mexico_City")).minusDays(29).toString()
            "year" -> "${LocalDate.now().year}-01-01"; else -> "0000-01-01" }
        val stats=remember(library.listening,threshold) { library.listening.filter { it.day>=threshold }.groupBy { it.songId } }
        val savedIds=remember(library.playlists) { library.playlists.flatMap { CollectionRules.entries(it.entries) }.toSet() }
        val librarySongs=remember(library.songs,savedIds) { library.songs.filter { it.saved || it.source=="local" || it.favorite || it.offlineReady || it.id in savedIds } }
        val playlist=page?.takeIf { it.kind=="playlist" }?.let { value -> library.playlists.find { it.id==value.id } }
        val topSongs=remember(stats,songMap) { stats.keys.mapNotNull(songMap::get).sortedWith(compareByDescending<Song> { stats[it.id]?.sumOf { s -> s.plays } ?: 0 }.thenByDescending { stats[it.id]?.sumOf { s -> s.listenedMs } ?: 0 }) }
        val source=if(page==null) {
            if(tab==1) search.songs else librarySongs
        } else when(page.kind) {
            "playlist" -> playlist?.let { CollectionRules.entries(it.entries).mapNotNull(songMap::get) }.orEmpty()
            "favorites" -> library.songs.filter { it.favorite }
            "localalbum" -> {
                if (page.id.contains('\u0000')) {
                    val delimiter = page.id.indexOf('\u0000')
                    val targetArtist = page.id.substring(0, delimiter)
                    val targetAlbum = page.id.substring(delimiter + 1)
                    librarySongs.filter { it.album == targetAlbum && it.albumArtist() == targetArtist }
                } else if (!page.artist.isNullOrBlank()) {
                    librarySongs.filter { it.album == page.id && it.albumArtist() == page.artist }
                } else {
                    librarySongs.filter { it.album == page.id }
                }
            }
            "localartist" -> librarySongs.filter { it.artist==page.id }
            "top" -> topSongs
            else -> page.songs
        }
        val tracks=if(artistPage!=null) source else remember(filters,source,query,stats) { filters.apply(source,query,stats) }
        // A saved album shows while any of its songs passes the filters.
        val shownAlbums=remember(filters,library.savedAlbums,songMap,query,stats,page==null && tab==2) {
            if(page==null && tab==2) library.savedAlbums.filter { album -> filters.apply(album.songs.map { songMap[it.id] ?: it },query,stats).isNotEmpty() } else emptyList()
        }
        // Playlists only match the filters, not the text that searches their names.
        val filteredIds=remember(filters,library.songs,stats,page==null && tab==2) {
            if(page==null && tab==2 && filters.hasActiveFilters) filters.apply(library.songs,"",stats).mapTo(mutableSetOf()) { it.id } else emptySet()
        }
        val rankingArtwork=remember(stats,songMap) { stats.entries.sortedByDescending { (_,rows) -> rows.sumOf { it.plays } }.mapNotNull { songMap[it.key]?.artwork }.distinct().take(4) }
        val route=page?.let { "${it.kind}:${it.id}" } ?: "tab:$tab:$libraryMode"
        val scrolls=remember { linkedMapOf<String,LazyListState>() }
        val scroll=scrolls.getOrPut(route) { LazyListState() }
        val artistKey = artistPage?.let { if (it.kind == "artist") "youtube:${it.id}" else "local:${it.id}" }
        val artistImage = artistPage?.let { artist ->
            artist.banner?.takeIf(String::isNotBlank) ?: artist.artwork?.takeIf(String::isNotBlank)
                ?: source.firstNotNullOfOrNull { it.artwork?.takeIf(String::isNotBlank) }
        }
        LaunchedEffect(artistKey, artistImage) {
            if (artistKey != null) vm.loadArtistTheme(context, artistKey, artistImage)
        }
        val resolvedArtistTheme = artistKey?.let { key ->
            vm.artistThemes[key] ?: if (artistPage.loading == false && artistImage.isNullOrBlank()) NEUTRAL else null
        }
        val artistTheme = artistKey?.let { resolvedArtistTheme ?: NEUTRAL }
        val artistColors = remember(artistTheme) { artistTheme?.let(::ArtistPageColors) }
        val reducedArtistMotion = artistColors != null && LocalReducedMotion.current
        val density = LocalDensity.current
        val toolbarBottom = WindowInsets.statusBars.getTop(density) + with(density) { 56.dp.toPx() }

        var compact by rememberSaveable(route) { mutableStateOf(false) }
        LaunchedEffect(route) {
            compact = false
            if (scrolls.size > 24) scrolls.remove(scrolls.keys.first())
        }
        val threshold80Px = with(density) { 80.dp.toPx() }
        val delta8Px = with(density) { 8.dp.toPx() }
        var scrollDelta by remember(route) { mutableFloatStateOf(0f) }
        val nestedScrollConnection = remember(scroll, density) {
            object : NestedScrollConnection {
                override fun onPreScroll(available: Offset, source: NestedScrollSource): Offset {
                    val dy = available.y
                    if (scroll.firstVisibleItemIndex == 0 && scroll.firstVisibleItemScrollOffset < threshold80Px) {
                        compact = false
                        scrollDelta = 0f
                        return Offset.Zero
                    }
                    if (!scroll.canScrollForward) {
                        compact = false
                        scrollDelta = 0f
                        return Offset.Zero
                    }
                    if (dy < 0f) {
                        if (scrollDelta > 0f) scrollDelta = 0f
                        scrollDelta += dy
                        if (scrollDelta <= -delta8Px) {
                            compact = true
                        }
                    } else if (dy > 0f) {
                        if (scrollDelta < 0f) scrollDelta = 0f
                        scrollDelta += dy
                        if (scrollDelta >= delta8Px) {
                            compact = false
                        }
                    }
                    return Offset.Zero
                }
            }
        }
        LaunchedEffect(scroll, density) {
            snapshotFlow { scroll.firstVisibleItemIndex == 0 && scroll.firstVisibleItemScrollOffset < threshold80Px }
                .distinctUntilChanged()
                .collect { nearTop ->
                    if (nearTop) compact = false
                }
        }
        // At the end of the page the dock expands into the space its padding reserves.
        LaunchedEffect(scroll, density) {
            snapshotFlow { !scroll.canScrollForward }
                .distinctUntilChanged()
                .collect { atEnd ->
                    if (atEnd && scroll.layoutInfo.totalItemsCount > 0) compact = false
                }
        }

        val albumPage = page?.takeIf { it.kind == "album" || it.kind == "localalbum" }
        val albumKey = albumPage?.let { "${it.kind}:${it.id}" }
        val albumArtist = albumPage?.let { album ->
            if (album.kind == "localalbum") {
                if (!album.artist.isNullOrBlank()) {
                    album.artist
                } else if (album.id.contains('\u0000')) {
                    album.id.substringBefore('\u0000').takeIf(String::isNotBlank)
                } else {
                    val distinct = source.map { it.albumArtist() }.filter(String::isNotBlank).distinct()
                    if (distinct.size == 1) distinct.first() else null
                }
            } else {
                album.artist?.takeIf(String::isNotBlank) ?: source.firstNotNullOfOrNull { it.artist.takeIf(String::isNotBlank) }
            }
        }
        val albumArtwork = albumPage?.let { album ->
            album.artwork?.takeIf(String::isNotBlank) ?: source.firstNotNullOfOrNull { it.artwork?.takeIf(String::isNotBlank) }
        }
        val resolvedAlbumYear = if (albumPage?.kind == "localalbum") {
            val years = source.mapNotNull { song ->
                runCatching {
                    (Json.parseToJsonElement(song.metadata) as? JsonObject)?.get("year")?.jsonPrimitive?.intOrNull
                }.getOrNull()
            }.filter { it > 0 }.distinct()
            if (years.size == 1) years.first() else albumPage.year
        } else albumPage?.year
        val motion = preferences[Motion] ?: true
        val reducedMotion = LocalReducedMotion.current
        val unmetered = rememberMotionUnmetered(context.applicationContext as OpenfyApplication)
        val coverVisible by remember(scroll, toolbarBottom) {
            derivedStateOf {
                scroll.firstVisibleItemIndex == 0 &&
                    scroll.firstVisibleItemScrollOffset < toolbarBottom + with(density) { 216.dp.toPx() }
            }
        }
        val allowMotion = effects && motion && !reducedMotion && unmetered && coverVisible

        LaunchedEffect(albumKey, albumArtist, albumArtwork, page?.subtitle, allowMotion) {
            if (albumPage != null && albumKey != null && (!albumPage.loading || albumArtwork != null || albumArtist != null)) {
                vm.loadAlbumPresentation(
                    context = context,
                    kind = albumPage.kind,
                    id = albumPage.id,
                    title = albumPage.title,
                    artist = albumArtist,
                    artworkUrl = albumArtwork,
                    youtubeDescription = albumPage.subtitle.takeIf(String::isNotBlank),
                    allowMotion = allowMotion
                )
            }
        }
        val resolvedAlbumTint = albumKey?.let { vm.albumTints[it] }
        val albumTint = resolvedAlbumTint ?: if (albumPage != null) albumTint(null) else null
        val albumPresentation = albumKey?.let { vm.albumPresentations[it] }

        val isAlbumPage = albumPage != null
        val isArtistPage = artistPage != null
        val isTintedPage = isAlbumPage || isArtistPage
        // Tinted album/artist pages stay dark in light mode, so system bar icons stay light over them.
        val effectiveDarkBars = when {
            playerEqualizer || playerTransitions -> dark
            expanded && current != null -> true
            settings -> dark
            else -> dark || isTintedPage
        }
        SystemBarAppearance(dark = effectiveDarkBars)

        val clayRawTint = if (theme.style == OpenfyThemeStyle.Clay && isTintedPage) {
            val sourceHex = when {
                isAlbumPage -> resolvedAlbumTint?.background
                isArtistPage -> resolvedArtistTheme?.base
                else -> null
            }
            sourceHex?.let(::clayTint)
        } else null
        val targetTintedClay = if (theme.style == OpenfyThemeStyle.Clay) {
            if (clayRawTint != null) {
                remember(clayRawTint) { clayTintedPalette(clayRawTint) }
            } else {
                remember(theme.darkColors, theme.darkClay) {
                    clayUnresolvedTintedPalette(theme.darkColors, theme.darkClay)
                }
            }
        } else null

        val neutralChrome = PageChrome(
            background = colors.bg,
            surface = colors.surface,
            muted = colors.textMuted
        )
        val targetChrome = when {
            page == null -> neutralChrome
            theme.style == OpenfyThemeStyle.Clay && isTintedPage && targetTintedClay != null -> PageChrome(
                background = targetTintedClay.colors.bg,
                surface = targetTintedClay.colors.surface,
                muted = targetTintedClay.colors.textMuted
            )
            isAlbumPage -> PageChrome(
                background = albumTint?.backgroundColor ?: TintedPageBg,
                surface = albumTint?.surfaceColor ?: TintedPageSurface,
                muted = albumTint?.mutedColor ?: TintedPageMuted
            )
            isArtistPage -> PageChrome(
                background = artistColors?.base ?: TintedPageBg,
                surface = artistColors?.surface ?: TintedPageSurface,
                muted = ArtistSecondaryText
            )
            else -> neutralChrome
        }

        val chromeEasing = CubicBezierEasing(0.2f, 0f, 0.2f, 1f)
        val chromeSpec = if (reducedMotion || !effects || (theme.material && !isTintedPage)) snap<Color>() else tween<Color>(240, easing = chromeEasing)
        val animatedChromeBg = animateColorAsState(targetChrome.background, chromeSpec, label = "chrome bg")
        val animatedChromeSurface = animateColorAsState(targetChrome.surface, chromeSpec, label = "chrome surface")
        val animatedChromeMuted = animateColorAsState(targetChrome.muted, chromeSpec, label = "chrome muted")
        val activeTintedClay = if (theme.style == OpenfyThemeStyle.Clay && targetTintedClay != null) {
            rememberAnimatedClayPalette(targetTintedClay, chromeSpec)
        } else null
        val artistToolbar by remember(scroll, artistColors, reducedArtistMotion, toolbarBottom, theme.style, animatedChromeBg) {
            derivedStateOf {
                val fadeEnd = if (theme.style == OpenfyThemeStyle.Clay) animatedChromeBg.value else TintedPageBg
                artistColors?.at(scroll.layoutInfo, toolbarBottom, reducedArtistMotion, fadeEnd)
            }
        }

        val glassBaseBg = if (isTintedPage) TintedPageBg else colors.bg
        val glassBgProvider: () -> Color = remember(animatedChromeBg, glassBaseBg) {
            { mixColors(animatedChromeBg.value, glassBaseBg, 0.70f) }
        }

        val availableRelease=update.release
        var heroTitleBottomBelowBar by remember(route) { mutableIntStateOf(0) }
        val showCompactTitle by remember(scroll) {
            derivedStateOf {
                // The hero is the first item, including any update notice.
                scroll.firstVisibleItemIndex>0 || (heroTitleBottomBelowBar>0 &&
                    scroll.firstVisibleItemScrollOffset>=heroTitleBottomBelowBar)
            }
        }
        val searchPositions = remember { mutableMapOf<String, Pair<Int, Int>>() }
        var lastSearchQuery by remember { mutableStateOf(search.query) }
        var lastSearchKind by remember { mutableStateOf(search.kind) }
        LaunchedEffect(search.query) {
            if (lastSearchQuery != search.query) {
                lastSearchQuery = search.query
                searchPositions.clear()
                if (tab == 1) scroll.scrollToItem(0)
            }
        }
        LaunchedEffect(search.kind) {
            if (lastSearchKind != search.kind) {
                lastSearchKind = search.kind
                if (tab == 1) {
                    val (index, offset) = searchPositions[search.kind] ?: (0 to 0)
                    scroll.scrollToItem(index, offset)
                }
            }
        }
        LaunchedEffect(route, search.kind, search.cursor, search.loading, search.error) {
            if(tab==1 && page==null && search.kind != "all" && search.cursor!=null && !search.loading && search.error==null) snapshotFlow {
                val layout=scroll.layoutInfo
                layout.totalItemsCount>0 && (layout.visibleItemsInfo.lastOrNull()?.index ?: 0)>=layout.totalItemsCount-5
            }.filter { it }.take(1).collect { vm.moreSearch() }
        }

        val navBarsBottom = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding()
        val bottomOffset = maxOf(10.dp, navBarsBottom - 12.dp)
        val clayLargeFont = theme.style == OpenfyThemeStyle.Clay && density.fontScale > 1.15f
        val dockBarHeight = if (clayLargeFont) 68.dp else 62.dp
        val miniBaseHeight = if (clayLargeFont) (56f + (density.fontScale - 1f) * 24f).dp else 56.dp
        val miniCompactHeight = maxOf(dockBarHeight, miniBaseHeight)
        val expandedDockHeight = bottomOffset + dockBarHeight + if (current != null) (8.dp + miniBaseHeight) else 0.dp
        val compactTransition = updateTransition(compact, label = "dockCompact")
        val compactProgressState = compactTransition.animateFloat(
            transitionSpec = { if (reducedMotion) snap() else tween(320, easing = FastOutSlowInEasing) },
            label = "compactProgress"
        ) { isCompact -> if (isCompact) 1f else 0f }
        var lastMiniSong by remember { mutableStateOf(current) }
        if (current != null) lastMiniSong = current
        var lastExpandedSong by remember { mutableStateOf(current) }
        if (current != null) lastExpandedSong = current

        val navState = remember(tab, page?.kind, page?.id) {
            NavRouteState(tab = tab, detailKind = page?.kind, detailId = page?.id, depth = if (page == null) 0 else vm.detailDepth)
        }
        val gridColumns = libraryGridColumns(LocalConfiguration.current.screenWidthDp, density.fontScale)

        val pageTintedClay = if (isTintedPage && theme.style == OpenfyThemeStyle.Clay) activeTintedClay else null
        @OptIn(ExperimentalSharedTransitionApi::class)
        SharedTransitionLayout {
        val sharedTransitionScope = this
        Box(Modifier.fillMaxSize()) {
        Scaffold(
            modifier = Modifier.drawBehind { drawRect(animatedChromeBg.value) },
            containerColor = Color.Transparent,
            contentColor = when {
                pageTintedClay != null -> pageTintedClay.colors.text
                isTintedPage -> TintedPageText
                else -> MaterialTheme.colorScheme.onBackground
            },
            snackbarHost = { if (!expanded && !settings) NoticeHost(snack) },
            topBar = {
            val title=playlist?.name ?: page?.title ?: when(tab) {
                0 -> strings.t("home.title")
                1 -> strings.t("nav.search")
                2 -> strings.t("library.title")
                else -> strings.t("nav.downloads")
            }
            val back: (() -> Unit)?=if(page!=null) ({ vm.back() }) else null
            val compactArtistPlay: (() -> Unit)? = if (isArtistPage && tracks.isNotEmpty()) {
                { tracks.firstOrNull()?.let { vm.play(it, tracks) } }
            } else null
            OpenfyTopBar(title, back, back != null && showCompactTitle, artistToolbar, animatedChromeBg, animatedChromeSurface, isTintedPage, compactArtistPlay, artistColors?.deep, pageTintedClay,
                friends = if (tab == 0 && page == null) ({ social.open() }) else null) { settings=true }
        },bottomBar=bottom@{
            if (theme.material && !isTintedPage) {
                Column(Modifier.fillMaxWidth()) {
                    AnimatedVisibility(
                        visible = current != null && !expanded,
                        enter = if (reducedMotion) fadeIn(snap()) else fadeIn(tween(220)) + slideInVertically(tween(240)) { it / 2 },
                        exit = if (reducedMotion) fadeOut(snap()) else fadeOut(tween(180)) + slideOutVertically(tween(180)) { it / 2 }
                    ) {
                        lastMiniSong?.let { song ->
                            MiniPlayer(
                                song, player, vm::toggle, vm::next,
                                modifier = Modifier.padding(horizontal = 12.dp).padding(bottom = 8.dp).fillMaxWidth().height(56.dp),
                                onFavorite = { vm.favorite(song) },
                                sharedTransition = if (rootMotionConfig.active) PlayerSharedTransition(sharedTransitionScope, this@AnimatedVisibility) else null
                            ) { expanded = true }
                        }
                    }
                    MaterialDock(tab, vm::selectTab)
                }
                return@bottom
            }
            if (theme.style == OpenfyThemeStyle.Minimal) {
                Column(Modifier.fillMaxWidth()) {
                    AnimatedVisibility(
                        visible = current != null && !expanded,
                        enter = if (reducedMotion) fadeIn(snap()) else fadeIn(tween(MinimalQuietMotionMs)),
                        exit = if (reducedMotion) fadeOut(snap()) else fadeOut(tween(MinimalQuietMotionMs))
                    ) {
                        lastMiniSong?.let { song ->
                            MiniPlayer(
                                song = song,
                                state = player,
                                toggle = vm::toggle,
                                next = vm::next,
                                modifier = Modifier.fillMaxWidth(),
                                onFavorite = { vm.favorite(song) },
                                minimalChromeSurface = if (isTintedPage) animatedChromeSurface else null,
                                minimalChromeMuted = if (isTintedPage) animatedChromeMuted else null,
                                isTintedMinimal = isTintedPage,
                                sharedTransition = if (rootMotionConfig.active) PlayerSharedTransition(sharedTransitionScope, this@AnimatedVisibility) else null
                            ) { expanded = true }
                        }
                    }
                    MinimalBottomBar(
                        tab = tab,
                        selectTab = vm::selectTab,
                        chromeSurface = animatedChromeSurface,
                        chromeMuted = animatedChromeMuted,
                        isTintedPage = isTintedPage
                    )
                }
                return@bottom
            }

            BoxWithConstraints(Modifier.fillMaxWidth()) {
                val expandedBarWidth = (maxWidth - 24.dp).coerceAtLeast(dockBarHeight)
                val compactMiniWidth = (maxWidth - (dockBarHeight + 32.dp)).coerceAtLeast(0.dp)
                val hasMiniTarget = current != null && !expanded
                val dockPhase1: () -> Float = remember(compactProgressState, hasMiniTarget) {
                    {
                        val p = compactProgressState.value.coerceIn(0f, 1f)
                        if (hasMiniTarget) (p / 0.45f).coerceIn(0f, 1f) else p
                    }
                }
                val dockPhase2: () -> Float = remember(compactProgressState, hasMiniTarget) {
                    {
                        val p = compactProgressState.value.coerceIn(0f, 1f)
                        if (hasMiniTarget) ((p - 0.45f) / 0.55f).coerceIn(0f, 1f) else 0f
                    }
                }
                Layout(
                    content = {
                        OpenfyBottomBar(
                            tab = tab,
                            selectTab = vm::selectTab,
                            glassBg = glassBgProvider,
                            mutedColor = animatedChromeMuted,
                            isTintedPage = isTintedPage,
                            compactProgress = dockPhase1,
                            expandedWidth = expandedBarWidth,
                            onExpand = { compact = false },
                            tintedClayPalette = pageTintedClay,
                            modifier = Modifier.layoutId("dock")
                        )
                        AnimatedVisibility(
                            visible = current != null && !expanded,
                            modifier = Modifier.layoutId("mini"),
                            enter = if (reducedMotion) fadeIn(snap()) else fadeIn(tween(220)) + slideInVertically(tween(240)) { it / 2 },
                            exit = if (reducedMotion) fadeOut(snap()) else fadeOut(tween(180)) + slideOutVertically(tween(180)) { it / 2 }
                        ) {
                            lastMiniSong?.let { song ->
                                MiniPlayer(
                                    song = song,
                                    state = player,
                                    toggle = vm::toggle,
                                    next = vm::next,
                                    modifier = Modifier.fillMaxSize(),
                                    onFavorite = { vm.favorite(song) },
                                    cornerFraction = dockPhase2,
                                    glassColorProvider = if (isTintedPage && theme.style != OpenfyThemeStyle.Clay) glassBgProvider else null,
                                    tintedClay = isTintedPage && theme.style == OpenfyThemeStyle.Clay,
                                    tintedClayPalette = pageTintedClay,
                                    sharedTransition = if (rootMotionConfig.active) PlayerSharedTransition(sharedTransitionScope, this@AnimatedVisibility) else null
                                ) {
                                    expanded = true
                                }
                            }
                        }
                    }
                ) { measurables, constraints ->
                    val t1 = dockPhase1()
                    val t2 = dockPhase2()
                    val sidePadPx = 12.dp.roundToPx()
                    val compactBarPx = dockBarHeight.roundToPx()
                    val bottomOffsetPx = bottomOffset.roundToPx()

                    val tabBarWidthPx = lerp(expandedBarWidth, dockBarHeight, t1).roundToPx().coerceAtLeast(compactBarPx)
                    val dockMeasurable = measurables.first { it.layoutId == "dock" }
                    val dockPlaceable = dockMeasurable.measure(Constraints.fixed(tabBarWidthPx, compactBarPx))

                    val miniWidthPx = lerp(expandedBarWidth, compactMiniWidth, t1).roundToPx().coerceAtLeast(0)
                    val miniHeightPx = lerp(miniBaseHeight, miniCompactHeight, t2).roundToPx().coerceAtLeast(0)
                    val miniStartPx = lerp(12.dp, dockBarHeight + 20.dp, t1).roundToPx()
                    val miniBottomPx = lerp(bottomOffset + dockBarHeight + 8.dp, bottomOffset, t2).roundToPx()

                    val miniMeasurable = measurables.firstOrNull { it.layoutId == "mini" }
                    val miniPlaceable = miniMeasurable?.measure(Constraints(maxWidth = miniWidthPx, maxHeight = miniHeightPx))

                    val barTopFromBottom = bottomOffsetPx + compactBarPx
                    val miniTopFromBottom = if (miniPlaceable != null && miniPlaceable.height > 0) {
                        miniBottomPx + miniPlaceable.height
                    } else 0
                    val layoutHeight = maxOf(barTopFromBottom, miniTopFromBottom)

                    layout(constraints.maxWidth, layoutHeight) {
                        dockPlaceable.placeRelative(sidePadPx, layoutHeight - barTopFromBottom)
                        miniPlaceable?.let {
                            if (it.height > 0) {
                                it.placeRelative(miniStartPx, layoutHeight - miniBottomPx - it.height)
                            }
                        }
                    }
                }
            }
        }) { padding ->
            // The hero consumes the top padding so its background can extend under the toolbar.
            val heroTopPadding=if(page==null) 0.dp else padding.calculateTopPadding()
            val heroTopPaddingPx=with(LocalDensity.current) { heroTopPadding.roundToPx() }
            val layoutDirection=LocalLayoutDirection.current
            val minimalDocked = theme.style == OpenfyThemeStyle.Minimal
            val listPadding=if(page==null) PaddingValues(
                start=padding.calculateStartPadding(layoutDirection),
                top=padding.calculateTopPadding(),
                end=padding.calculateEndPadding(layoutDirection),
                bottom=if (minimalDocked) padding.calculateBottomPadding() else 0.dp
            ) else PaddingValues(
                start=padding.calculateStartPadding(layoutDirection),
                end=padding.calculateEndPadding(layoutDirection),
                bottom=if (minimalDocked) padding.calculateBottomPadding() else 0.dp
            )
            val listBottomPadding = when {
                minimalDocked -> 0.dp
                theme.material && !isTintedPage -> padding.calculateBottomPadding()
                else -> expandedDockHeight
            }
            val release=availableRelease
            val updateNotice: (@Composable ()->Unit)?=if(release==null) null else {{ UpdateNotice(release.version) { settings=true } }}
            val artistBackdrop = artistColors?.run {
                if (theme.style == OpenfyThemeStyle.Clay) Modifier.backdrop(scroll) { animatedChromeBg.value }
                else Modifier.backdrop(scroll)
            } ?: Modifier
            val albumBackdrop = if (albumPage != null) Modifier.drawBehind { drawRect(animatedChromeBg.value) } else Modifier
            val atmosphereBackdrop = if (!isTintedPage && isGlass(theme.style)) Modifier.glassAtmosphere(theme.style, theme.tokens) else Modifier
            val detailBackMod = if (page != null) {
                Modifier.graphicsLayer {
                    val p = detailBackProgress
                    if (!reducedMotion && p > 0f) {
                        val s = 1f - p * 0.04f
                        scaleX = s
                        scaleY = s
                        translationX = p * 24.dp.toPx()
                        val cornerPx = p * 24.dp.toPx()
                        if (cornerPx > 0.5f) {
                            shape = RoundedCornerShape(cornerPx)
                            clip = true
                        }
                    }
                }
            } else Modifier
            // Album and artist pages stay dark and tinted in every theme, so everything on them (skeletons, retry,
            // placeholders, buttons) takes the Clásico palette (or the derived Clay palette) instead of a light theme's colours.
            val pageTheme = if (isTintedPage) {
                when (theme.style) {
                    OpenfyThemeStyle.Clay -> pageTintedClay?.let { clayTintedTheme(it, theme.darkTokens, theme.seed) } ?: theme.darkResolvedTheme()
                    OpenfyThemeStyle.Minimal -> theme.darkResolvedTheme()
                    else -> classicTheme.copy(liquid = theme.liquid)
                }
            } else theme
            val pageMotionConfig = rememberMotionUiConfig(motionUiPref, rootReducedMotion, pageTheme.liquid, pageTheme.style)
            val motionUi = LocalMotionUiConfig.current
            val driftPx = with(density) { 12.dp.roundToPx() }
            CompositionLocalProvider(
                LocalMotionUiConfig provides pageMotionConfig,
                LocalClayTintedPalette provides pageTintedClay
            ) {
            OpenfyTheme(pageTheme, effects, effectiveMotionUi, fontFamily = fontFamily, isDefaultFont = fontChoice == FontOpenfy) {
                AnimatedContent(
                    targetState = navState,
                    contentKey = { it.key },
                    transitionSpec = {
                        when {
                            !motionUi.active -> fadeIn(snap()) togetherWith fadeOut(snap())
                            theme.style == OpenfyThemeStyle.Minimal ->
                                fadeIn(tween(MinimalQuietMotionMs)) togetherWith fadeOut(tween(MinimalQuietMotionMs))
                            targetState.tab != initialState.tab -> {
                                val dir = if (targetState.tab > initialState.tab) 1 else -1
                                (slideInHorizontally(motionUi.specs.defaultSpatial()) { dir * driftPx } +
                                    fadeIn(motionUi.specs.fastEffects())) togetherWith
                                    (slideOutHorizontally(motionUi.specs.fastSpatial()) { -dir * driftPx } +
                                        fadeOut(motionUi.specs.fastEffects()))
                            }
                            targetState.depth > initialState.depth -> {
                                (slideInHorizontally(motionUi.specs.defaultSpatial()) { (it * 0.14f).toInt() } +
                                    scaleIn(motionUi.specs.defaultSpatial(), initialScale = 0.96f) +
                                    fadeIn(motionUi.specs.fastEffects())) togetherWith
                                    (slideOutHorizontally(motionUi.specs.defaultSpatial()) { -(it * 0.07f).toInt() } +
                                        scaleOut(motionUi.specs.defaultEffects(), targetScale = 0.98f) +
                                        fadeOut(motionUi.specs.fastEffects()))
                            }
                            targetState.depth < initialState.depth -> {
                                (slideInHorizontally(motionUi.specs.defaultSpatial()) { -(it * 0.07f).toInt() } +
                                    scaleIn(motionUi.specs.defaultSpatial(), initialScale = 0.98f) +
                                    fadeIn(motionUi.specs.fastEffects())) togetherWith
                                    (slideOutHorizontally(motionUi.specs.defaultSpatial()) { (it * 0.14f).toInt() } +
                                        scaleOut(motionUi.specs.defaultEffects(), targetScale = 0.96f) +
                                        fadeOut(motionUi.specs.fastEffects()))
                            }
                            else -> fadeIn(motionUi.specs.fastEffects()) togetherWith fadeOut(motionUi.specs.fastEffects())
                        }
                    },
                    label = "routeTransition"
                ) { activeNav ->
                    // A popped detail lives until its exit animation finishes. If it
                    // renders the tab instead, two lists attach to the same LazyListState.
                    val activeDetail = activeNav.detailKind?.let { kind ->
                        val live = page?.takeIf { it.kind == kind && it.id == activeNav.detailId }
                        var lastDetail by remember(activeNav.key) { mutableStateOf(live) }
                        if (live != null) SideEffect { lastDetail = live }
                        live ?: lastDetail ?: return@AnimatedContent
                    }
                    val activeRoute = activeDetail?.let { "${it.kind}:${it.id}" } ?: "tab:${activeNav.tab}:$libraryMode"
                    val activeScroll = if (activeRoute == route) scroll else scrolls.getOrPut(activeRoute) { LazyListState() }
                    val isCurrentActiveDetail = activeDetail != null && page != null &&
                        activeDetail.kind == page.kind && activeDetail.id == page.id
                    Box(Modifier.fillMaxSize()) {
                    LazyColumn(
                        state = activeScroll,
                        modifier = Modifier.fillMaxSize()
                            .then(if (isCurrentActiveDetail) detailBackMod else Modifier)
                            .then(atmosphereBackdrop)
                            .nestedScroll(nestedScrollConnection)
                            .padding(listPadding)
                            .then(if (isCurrentActiveDetail) artistBackdrop else Modifier)
                            .then(if (isCurrentActiveDetail && albumPage != null) albumBackdrop else Modifier),
                        contentPadding = PaddingValues(bottom = listBottomPadding + 24.dp),
                        verticalArrangement = Arrangement.spacedBy(if (activeDetail == null && activeNav.tab == 2) 2.dp else 6.dp)
                    ) {
                        if (activeDetail != null) {
                            val activeTracks = if (isCurrentActiveDetail) tracks else activeDetail.songs
                            val activeFullTracks = if (isCurrentActiveDetail) source else activeDetail.songs
                            detailItems(
                                vm = vm,
                                detail = activeDetail,
                                playlist = if (isCurrentActiveDetail) playlist else null,
                                tracks = activeTracks,
                                songMap = songMap,
                                currentId = current?.id,
                                stats = stats,
                                period = period,
                                onPeriod = { period = it },
                                query = query,
                                onQuery = ::search,
                                rankingFacet = rankingFacet,
                                onRankingFacet = { rankingFacet = it },
                                rankingByMinutes = filters.sort == "minutes",
                                onFilters = { filterDialog = true },
                                requestNotifications = ::requestNotifications,
                                onRename = { rename = it; create = true },
                                onDelete = { deletePlaylist = it },
                                onShare = { social.open(it.id) },
                                onSongActions = { actions = it },
                                fullTracks = activeFullTracks,
                                filtersActive = filters.hasActiveFilters,
                                onClearFilters = ::clearFilters,
                                onHeroTitleMeasured = { if (isCurrentActiveDetail) heroTitleBottomBelowBar = it - heroTopPaddingPx },
                                heroTopPadding = heroTopPadding,
                                updateNotice = updateNotice,
                                albumYear = if (isCurrentActiveDetail) resolvedAlbumYear else activeDetail.year,
                                albumArtist = if (isCurrentActiveDetail) albumArtist else activeDetail.artist,
                                artistColors = if (isCurrentActiveDetail) artistColors else null,
                                albumTint = if (isCurrentActiveDetail) albumTint else null,
                                albumPresentation = if (isCurrentActiveDetail) albumPresentation else null,
                                isPlaying = player.playing
                            )
                        } else {
                            if (updateNotice != null) gutterItem(content = updateNotice)
                            when (activeNav.tab) {
                                0 -> {
                                    if (social.summary.isNotEmpty()) item(key = "home:friends") { FriendsSummary(social) }
                                    homeItems(vm,library.listening,library.recents,songMap,current?.id,stats,period,onPeriod={ period=it },
                                        suggestions=suggestions,releases=releases,importFiles=::launchFiles,onSongActions={ actions=it })
                                }
                                1 -> searchItems(vm,search,tracks,songMap,current?.id,onSongActions={ actions=it },onSelectCategory={ nextKind ->
                                    if (tab == 1) searchPositions[search.kind] = scroll.firstVisibleItemIndex to scroll.firstVisibleItemScrollOffset
                                    vm.selectSearchCategory(nextKind)
                                })
                                2 -> libraryItems(vm,librarySongs,library.savedAlbums,shownAlbums,library.playlists,tracks,songMap,current?.id,libraryMode,onMode={ libraryMode=it },
                                    query=query,onQuery=::search,onFilters={ filterDialog=true },importFiles=::launchFiles,importFolder=::launchFolder,
                                    createPlaylist={ createPlaylist() },onSongActions={ actions=it },filtersActive=filters.hasActiveFilters,onClearFilters=::clearFilters,filteredIds=filteredIds,
                                    rankingArtwork=rankingArtwork,isPlaying=player.playing,gridColumns=gridColumns)
                                3 -> downloadsItems(vm,library.downloads,library.playlists,keptAlbumTitles,songMap,current?.id,strings,::download,onRemove={ removeDownload=it },onSongActions={ actions=it })
                            }
                        }
                        if (importing) gutterItem {
                            Row(Modifier.padding(16.dp),horizontalArrangement=Arrangement.spacedBy(16.dp)) { CircularProgressIndicator(Modifier.size(24.dp)); Text(uiText("android.ui.importingMusic")) }
                        }
                    }
                    if (theme.style == OpenfyThemeStyle.Clay && !isTintedPage) {
                        Box(
                            Modifier.align(Alignment.TopCenter)
                                .padding(top = padding.calculateTopPadding())
                                .fillMaxWidth()
                                .height(24.dp)
                                .background(Brush.verticalGradient(listOf(themeColors.bg, Color.Transparent)))
                        )
                    }
                    }
                }
            }
            }
        }

        AnimatedVisibility(
            visible = settings,
            enter = when {
                reducedMotion -> fadeIn(snap())
                theme.style == OpenfyThemeStyle.Minimal -> fadeIn(tween(MinimalQuietMotionMs))
                else -> fadeIn(tween(220)) + slideInHorizontally(tween(240)) { it / 4 }
            },
            exit = when {
                reducedMotion -> fadeOut(snap())
                theme.style == OpenfyThemeStyle.Minimal -> fadeOut(tween(MinimalQuietMotionMs))
                else -> fadeOut(tween(160)) + slideOutHorizontally(tween(180)) { it / 4 }
            }
        ) {
            SettingsScreen(
                vm = vm,
                update = update,
                effects = effects,
                motion = motion,
                motionUi = motionUiPref,
                theme = themeId,
                themeMode = themeMode,
                dark = dark,
                dynamic = dynamic,
                themeColors = themeColorsMap,
                logo = logoChoice,
                font = fontChoice,
                language = languagePref,
                dismiss = { settings = false },
                importFiles = ::launchFiles,
                importFolder = ::launchFolder,
                backEnabled = !expanded && !playerEqualizer && !playerTransitions,
                onPreviewColor = { styleId, choice -> liveColorOverride = styleId to choice },
                onReleaseNotes = {
                    // Ajustes → Novedades: show the release notes history up to the running version.
                    releaseNotesScope.launch {
                        val catalog = withContext(Dispatchers.IO) { ReleaseNotes.loadBundled(context) }
                        val current = ReleaseNotes.normalizeAppVersion(BuildConfig.VERSION_NAME)
                        val releases = ReleaseNotes.releasesSince(catalog, "0.0.0", current)
                        if (releases.isEmpty()) return@launch
                        pendingReleaseNotes = PendingReleaseNotes(current, releases, null, null, null, persistSilently = false)
                        showReleaseNotes = true
                    }
                },
                onCommitColor = { styleId, choice ->
                    val pending = styleId to choice
                    liveColorOverride = pending
                    vm.run {
                        try {
                            vm.app.themePreferences.edit { prefs ->
                                val current = normalizeThemeColors(prefs[ThemeColorsPref]).toMutableMap()
                                current[styleId] = choice
                                prefs[ThemeColorsPref] = serializeThemeColors(current)
                            }
                        } catch (error: Exception) {
                            if (liveColorOverride == pending) liveColorOverride = null
                            throw error
                        }
                    }
                },
            )
        }
        AnimatedVisibility(
            visible = expanded && current != null,
            enter = if (reducedMotion) fadeIn(snap()) else fadeIn(tween(220)) + slideInVertically(tween(260)) { it / 3 },
            exit = if (reducedMotion) fadeOut(snap()) else fadeOut(tween(180)) + slideOutVertically(tween(200)) { it / 3 }
        ) {
            lastExpandedSong?.let { song ->
                val shared = if (rootMotionConfig.active) PlayerSharedTransition(sharedTransitionScope, this@AnimatedVisibility) else null
                val playerContent: @Composable () -> Unit = {
                    FullPlayer(vm,song,player,library,effects,motion,{ expanded=false },{ actions=song },
                        onOpenMixup={ playerTransitions=true },
                        contextTitle=player.context,upcomingIndices=player.upcoming,
                        overlayOpen=showSleepTimer || actions!=null || playlistPicker!=null || create || removeDownload!=null || playerEqualizer || playerTransitions,
                        sharedTransition=shared)
                }
                if (theme.material || theme.style == OpenfyThemeStyle.Clay || theme.style == OpenfyThemeStyle.Minimal) {
                    // Clay keeps its own dark family (opaque canvas, no blur); Material and Minimal keep FullPlayer on the fixed dark Clásico zone.
                    val playerTheme = if (theme.style == OpenfyThemeStyle.Clay) theme.darkResolvedTheme() else classicTheme
                    val classicMotionConfig = rememberMotionUiConfig(motionUiPref, rootReducedMotion, playerTheme.liquid, playerTheme.style)
                    CompositionLocalProvider(LocalMotionUiConfig provides classicMotionConfig) {
                        OpenfyTheme(playerTheme, effects, effectiveMotionUi, fontFamily = fontFamily, isDefaultFont = fontChoice == FontOpenfy, content = playerContent)
                    }
                } else playerContent()
            }
        }
        AnimatedVisibility(
            visible = playerEqualizer,
            enter = if (reducedMotion) fadeIn(snap()) else fadeIn(tween(220)) + slideInHorizontally(tween(240)) { it / 4 },
            exit = if (reducedMotion) fadeOut(snap()) else fadeOut(tween(160)) + slideOutHorizontally(tween(180)) { it / 4 }
        ) {
            EqualizerScreen(vm) { playerEqualizer = false }
        }
        AnimatedVisibility(
            visible = playerTransitions,
            enter = if (reducedMotion) fadeIn(snap()) else fadeIn(tween(220)) + slideInHorizontally(tween(240)) { it / 4 },
            exit = if (reducedMotion) fadeOut(snap()) else fadeOut(tween(160)) + slideOutHorizontally(tween(180)) { it / 4 }
        ) {
            BackHandler { playerTransitions = false }
            Box(Modifier.fillMaxSize().blockUnderlyingTouches()) {
                SystemBarAppearance(dark = OpenfyTheme.isDark, bg = colors.bg)
                Surface(Modifier.fillMaxSize(), color = colors.bg, contentColor = colors.text) {
                    Box(
                        Modifier
                            .fillMaxSize()
                            .glassAtmosphere(OpenfyTheme.style, OpenfyTheme.tokens, active = OpenfyTheme.isGlass)
                            .safeDrawingPadding()
                    ) {
                        TransitionsSettingsPage(vm) { playerTransitions = false }
                    }
                }
            }
        }
        // The expanded player and Ajustes cover the scaffold, so their notices need a host above it.
        if (expanded) NoticeHost(snack, Modifier.align(Alignment.TopCenter).statusBarsPadding().padding(top = 56.dp))
        else if (settings) NoticeHost(snack, Modifier.align(Alignment.BottomCenter).navigationBarsPadding())
        activeRecapSummary?.let { recapSummary ->
            RecapStoryOverlay(
                summary = recapSummary,
                songMap = songMap,
                initialMuted = recapMuted,
                mainPlaying = player.playing,
                effectsEnabled = effects,
                motionPref = motion,
                onPauseMain = vm::pauseMainPlayerForRecap,
                onResumeMain = vm::resumeMainPlayerForRecap,
                onSetMuted = vm::setRecapMuted,
                onMarkSeen = vm::markRecapSeen,
                onDismiss = vm::closeRecap,
            )
        }
        actions?.let { selected ->
            SongActionsSheet(vm,songMap[selected.id] ?: selected,playlist,dismiss={ actions=null },onDownload=::download,
                onRemoveDownload={ removeDownload=it },onDeleteLocal={ deleteLocalSong=it },onOpenRemote={ kind,id,title -> expanded=false; vm.openRemote(kind,id,title) },
                onPlaylistPicker={ playlistPicker=it },
                // Only the full player (and its Big Picture) offers the equalizer entry.
                onOpenEqualizer=if(expanded) ({ playerEqualizer=true }) else null,
                onSleepTimer=if(expanded) ({ showSleepTimer=true }) else null)
        }
        if (showSleepTimer) {
            SleepTimerSheet(vm) { showSleepTimer = false }
        }
        playlistPicker?.let { song ->
            PlaylistPickerSheet(library.playlists,dismiss={ playlistPicker=null },onSelect={ row ->
                vm.addToPlaylist(row,song)
            },onCreate={ createPlaylist(song) },songMap=songMap)
        }
        if(create) {
            val editing=rename
            PlaylistNameDialog(editing,dismiss={ create=false; playlistSong=null },save={ name ->
                if(editing==null) vm.createPlaylist(name,playlistSong)
                else vm.run("updatePlaylist") {
                    vm.app.repository.savePlaylist(editing.copy(name=name.trim()))
                    vm.socialPlaylistEdits.emit(editing.id)
                }
                create=false; playlistSong=null
            })
        }
        RecoveryPanel(vm, player, expanded)
        removeDownload?.let { song -> Confirm(uiText("android.ui.removeDownloadTitle"),uiText("android.ui.removeDownloadBody"),{ removeDownload=null }) { vm.app.downloads.remove(song.id); removeDownload=null } }
        deleteLocalSong?.let { song -> Confirm(strings.t("player.deleteFromLibraryTitle", "title" to song.title), strings.t("player.deleteFromLibraryBody"), { deleteLocalSong = null }) { vm.deleteLocalSong(song); deleteLocalSong = null } }
        deletePlaylist?.let { row -> Confirm(uiText("android.ui.deleteNamed", "name" to row.name),uiText("android.ui.deletePlaylistBody"),{ deletePlaylist=null }) { vm.deletePlaylist(row); deletePlaylist=null } }
        if(filterDialog) FilterDialog(filters,source,{ chosen -> filters=chosen; filterDialog=false; vm.run { vm.app.preferences.edit { it[stringPreferencesKey("filters:$filterKey")]=Json.encodeToString(chosen) } } },{ filterDialog=false })
        pendingReleaseNotes?.let { pending ->
            if (showReleaseNotes) {
                ReleaseNotesSheet(
                    releases = pending.releases,
                    sinceVersion = pending.sinceVersion,
                    onDismiss = {
                        val seenVersion = pending.currentVersion
                        showReleaseNotes = false
                        pendingReleaseNotes = null
                        vm.run { vm.app.preferences.edit { it[ReleaseNotesLastSeenPref] = seenVersion } }
                    },
                )
            }
        }
        SocialPanel(vm, social, current, player, library)
        }
        }
    }
    }
}

@Composable private fun UpdateNotice(version: String,onClick: ()->Unit) {
    TextButton(onClick=onClick) {
        Icon(Icons.Default.SystemUpdate,null)
        Spacer(Modifier.width(8.dp))
        Text(uiText("android.ui.updateAvailable", "version" to version))
    }
}

internal fun detailTopBarTargetFill(
    isArtistPage: Boolean,
    isAlbumPage: Boolean,
    hasBack: Boolean,
    showCompactTitle: Boolean,
    artistTint: Color?,
    chromeBg: Color
): Color = when {
    isArtistPage -> if (showCompactTitle) artistTint!! else artistTint!!.copy(alpha = 0f)
    isAlbumPage -> chromeBg
    hasBack && showCompactTitle -> chromeBg
    else -> chromeBg.copy(alpha = 0f)
}

@Composable private fun OpenfyTopBar(
    title: String,
    back: (() -> Unit)?,
    showCompactTitle: Boolean,
    artistTint: Color?,
    chromeBg: State<Color>,
    surfaceColor: State<Color>,
    isTintedPage: Boolean,
    compactPlay: (() -> Unit)? = null,
    compactPlayInk: Color? = null,
    tintedClay: ClayResolvedPalette? = null,
    friends: (() -> Unit)? = null,
    settings: () -> Unit
) {
    val strings = LocalStrings.current
    val colors = OpenfyTheme.colors
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val isMinimal = OpenfyTheme.isMinimal
    val clayBar = !isTintedPage && isClay
    val minimalBar = !isTintedPage && isMinimal
    val lilacBar = !isTintedPage && OpenfyTheme.isGlass
    val materialBar = !isTintedPage && OpenfyTheme.material
    val translucent = isGlassTranslucent()
    val reducedMotion = LocalReducedMotion.current
    val isArtistPage = artistTint != null
    val isAlbumPage = isTintedPage && !isArtistPage
    // Artist pages stay clear over header art until scrolled; album pages use the flat album tint so
    // scrolling controls and cover art never bleed behind the navigation bar or status bar.
    val barFillState = animateColorAsState(
        detailTopBarTargetFill(
            isArtistPage = isArtistPage,
            isAlbumPage = isAlbumPage,
            hasBack = back != null,
            showCompactTitle = showCompactTitle,
            artistTint = artistTint,
            chromeBg = chromeBg.value
        ),
        if (reducedMotion || isAlbumPage) snap() else tween(180), label = "detailTopBarFill"
    )
    val detailBar = when {
        minimalBar -> Modifier.background(colors.bg).openfyHairline(colors.line, HairlineEdge.Bottom)
        isMinimal && isTintedPage && showCompactTitle ->
            Modifier.drawBehind { drawRect(barFillState.value) }.openfyHairline(MinimalTintedLine, HairlineEdge.Bottom)
        materialBar -> Modifier.background(colors.bg)
        back == null -> Modifier
        else -> Modifier.drawBehind { drawRect(barFillState.value) }
    }
    // Consume unconsumed taps on opaque detail bars so hidden header controls or tracks behind the bar cannot be activated.
    val blocksTouchBehind = back != null && (isAlbumPage || showCompactTitle || minimalBar || materialBar)
    val touchShield = if (blocksTouchBehind) {
        Modifier.pointerInput(Unit) {
            awaitPointerEventScope {
                while (true) {
                    awaitPointerEvent().changes.forEach { it.consume() }
                }
            }
        }
    } else Modifier
    val height = if (isMinimal) Modifier.heightIn(min = 56.dp) else if (back == null) Modifier else Modifier.height(56.dp)
    val glassBg = if (isArtistPage) Color(0xFF0E0F13).copy(alpha = 0.52f) else Color.White.copy(alpha = 0.12f)
    val glassModifier = Modifier
        .size(44.dp)
        .background(glassBg, CircleShape)
        .border(1.dp, Color.White.copy(alpha = 0.24f), CircleShape)
    val backModifier = when {
        isArtistPage -> glassModifier
        isAlbumPage -> Modifier.drawBehind { drawCircle(surfaceColor.value) }
        else -> Modifier
    }
    val avatarModifier = when {
        isArtistPage -> glassModifier
        isTintedPage -> Modifier.drawBehind { drawCircle(surfaceColor.value) }
        else -> Modifier
    }
    val lightThemeBar = !isTintedPage && !OpenfyTheme.isDark
    val detailInk = when {
        isClay && isTintedPage && tintedClay != null -> tintedClay.colors.text
        lightThemeBar || materialBar || clayBar || minimalBar -> colors.text
        else -> TintedPageText
    }
    Row(
        Modifier.fillMaxWidth().then(detailBar).then(touchShield).statusBarsPadding().then(height)
            .padding(start = if (back == null) Gutter else 12.dp, end = 12.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        if (back == null) {
            Text(
                title, Modifier.weight(1f), style = MaterialTheme.typography.headlineMedium,
                maxLines = if (isClay && LocalDensity.current.fontScale >= 1.3f) 2 else 1, overflow = TextOverflow.Ellipsis
            )
        } else {
            if (isMinimal) {
                MinimalIconButton(
                    icon = Icons.AutoMirrored.Filled.ArrowBack,
                    label = strings.t("common.back"),
                    onClick = back,
                    tinted = isTintedPage,
                    outlined = true
                )
            } else if (materialBar) {
                MaterialIconAction(Icons.AutoMirrored.Filled.ArrowBack, strings.t("common.back"), back)
            } else if (clayBar) {
                TopBarClayAction(Icons.AutoMirrored.Filled.ArrowBack, strings.t("common.back"), onClick = back)
            } else if (isClay && isTintedPage) {
                TopBarClayAction(Icons.AutoMirrored.Filled.ArrowBack, strings.t("common.back"), tinted = true, tintedPalette = tintedClay, onClick = back)
            } else if (lilacBar) {
                TopBarGlassAction(Icons.AutoMirrored.Filled.ArrowBack, strings.t("common.back"), colors, translucent, back)
            } else {
                ActionIcon(Icons.AutoMirrored.Filled.ArrowBack, strings.t("common.back"), tint = detailInk, modifier = backModifier, action = back)
            }
            Box(Modifier.weight(1f).padding(start = if (lilacBar || isClay || isMinimal) 4.dp else 8.dp, end = 8.dp), contentAlignment = Alignment.CenterStart) {
                androidx.compose.animation.AnimatedVisibility(
                    visible = showCompactTitle,
                    enter = fadeIn(if (reducedMotion) snap() else tween(if (isMinimal) MinimalQuietMotionMs else 150)),
                    exit = fadeOut(if (reducedMotion) snap() else tween(if (isMinimal) MinimalQuietMotionMs else 150))
                ) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        if (compactPlay != null && isArtistPage) {
                            if (isMinimal) {
                                IconButton(
                                    onClick = compactPlay,
                                    modifier = Modifier.size(48.dp).minimalFocusRing(MinimalControlShape, inward = false, tinted = true)
                                ) {
                                    Box(
                                        Modifier.size(34.dp).background(OpenfyTheme.darkColors.accent, MinimalControlShape),
                                        contentAlignment = Alignment.Center
                                    ) {
                                        Icon(
                                            Icons.Default.PlayArrow,
                                            contentDescription = uiText("search.playItem", "title" to title),
                                            tint = OpenfyTheme.darkColors.onAccent,
                                            modifier = Modifier.size(20.dp)
                                        )
                                    }
                                }
                            } else if (isClay) {
                                val eff = clayEffectivePalette(colors, OpenfyTheme.clay, OpenfyTheme.isDark, tinted = true, tintedPalette = tintedClay, darkFallbackColors = OpenfyTheme.darkColors, darkFallbackClay = OpenfyTheme.darkClay)
                                Box(
                                    Modifier
                                        .size(48.dp)
                                        .clayFocusRing(CircleShape, focusColor = eff.colors.focus, tinted = true, offset = 3.dp)
                                        .clickable(
                                            interactionSource = remember { MutableInteractionSource() },
                                            indication = null,
                                            role = Role.Button,
                                            onClick = compactPlay
                                        ),
                                    contentAlignment = Alignment.Center
                                ) {
                                    Box(
                                        Modifier
                                            .size(34.dp)
                                            .clayPressFeedback(eff.clay, CircleShape, scaleTarget = 0.97f)
                                            .clay(
                                                tier = ClayTier.Molded,
                                                shape = CircleShape,
                                                colors = eff.colors,
                                                clay = eff.clay,
                                                moldedVariant = ClayMoldedVariant.Accent,
                                                tinted = true,
                                                tintedPalette = eff
                                            ),
                                        contentAlignment = Alignment.Center
                                    ) {
                                        Icon(
                                            Icons.Default.PlayArrow,
                                            contentDescription = uiText("search.playItem", "title" to title),
                                            tint = eff.colors.onAccent,
                                            modifier = Modifier.size(20.dp)
                                        )
                                    }
                                }
                            } else {
                                IconButton(
                                    onClick = compactPlay,
                                    modifier = Modifier.size(34.dp).background(Color.White, CircleShape)
                                ) {
                                    Icon(
                                        Icons.Default.PlayArrow,
                                        contentDescription = uiText("search.playItem", "title" to title),
                                        tint = compactPlayInk ?: TintedPageBg,
                                        modifier = Modifier.size(20.dp)
                                    )
                                }
                            }
                        }
                        Text(
                            title, color = detailInk, maxLines = 1, overflow = TextOverflow.Ellipsis,
                            style = MaterialTheme.typography.titleMedium.copy(fontSize = 18.sp, fontWeight = FontWeight.SemiBold)
                        )
                    }
                }
            }
        }
        if (friends != null) {
            when {
                isMinimal -> MinimalIconButton(Icons.Default.PeopleOutline, "Amigos", onClick = friends, outlined = true)
                materialBar -> MaterialIconAction(Icons.Default.PeopleOutline, "Amigos", friends)
                clayBar -> TopBarClayAction(Icons.Default.PeopleOutline, "Amigos", onClick = friends)
                lilacBar -> TopBarGlassAction(Icons.Default.PeopleOutline, "Amigos", colors, translucent, friends)
                else -> ActionIcon(Icons.Default.PeopleOutline, "Amigos", tint = colors.text, action = friends)
            }
        }
        if (isMinimal) {
            MinimalIconButton(
                icon = Icons.Default.Settings,
                label = strings.t("nav.settings"),
                onClick = settings,
                tinted = isTintedPage,
                outlined = true
            )
        } else if (materialBar) {
            MaterialIconAction(Icons.Default.Settings, strings.t("nav.settings"), settings)
        } else if (clayBar) {
            TopBarClayAction(Icons.Default.Settings, strings.t("nav.settings"), onClick = settings)
        } else if (isClay && isTintedPage) {
            TopBarClayAction(Icons.Default.Settings, strings.t("nav.settings"), tinted = true, tintedPalette = tintedClay, onClick = settings)
        } else if (lilacBar) {
            TopBarGlassAction(Icons.Default.Settings, strings.t("nav.settings"), colors, translucent, settings)
        } else {
            ActionIcon(
                Icons.Default.Settings,
                strings.t("nav.settings"),
                tint = if (back == null && !isArtistPage) colors.text else detailInk,
                modifier = avatarModifier,
                action = settings
            )
        }
    }
}

@Composable internal fun TopBarGlassAction(icon: ImageVector, label: String, colors: OpenfyColors, translucent: Boolean, action: () -> Unit) {
    if (OpenfyTheme.style == OpenfyThemeStyle.Clay) TopBarClayAction(icon, label, onClick = action)
    else TopBarGlassActionLiquid(icon, label, colors, translucent, action)
}

@Composable private fun TopBarGlassActionLiquid(
    icon: ImageVector,
    label: String,
    colors: OpenfyColors,
    translucent: Boolean,
    action: () -> Unit
) {
    IconButton(
        onClick = action,
        modifier = Modifier.size(48.dp).openfyFocusRing(CircleShape, offset = (-1).dp)
    ) {
        Box(
            Modifier.size(42.dp).openfyGlass(CircleShape, GlassLevel.Control, translucent),
            contentAlignment = Alignment.Center
        ) {
            Icon(icon, label, tint = colors.text, modifier = Modifier.size(21.dp))
        }
    }
}

@Composable private fun OpenfyBottomBar(
    tab: Int,
    selectTab: (Int) -> Unit,
    glassBg: () -> Color,
    mutedColor: State<Color>,
    isTintedPage: Boolean,
    compactProgress: () -> Float,
    expandedWidth: Dp,
    onExpand: () -> Unit = {},
    tintedClayPalette: ClayResolvedPalette? = null,
    modifier: Modifier = Modifier
) {
    val strings = LocalStrings.current
    val destinations = DockTab.entries
    val colors = OpenfyTheme.colors
    val motion = LocalMotionUiConfig.current
    val view = LocalView.current
    val scope = rememberCoroutineScope()
    val layoutDirection = LocalLayoutDirection.current
    val themedDock = !isTintedPage && OpenfyTheme.isGlass
    val lightClassic = !isTintedPage && OpenfyTheme.isClassic && !OpenfyTheme.isDark
    // Clay dock: opaque v2 molded shell; uses derived tint palette over tinted pages (falling back to dark clay).
    val clayDock = OpenfyTheme.isClay
    val clayDockResolved = if (clayDock) clayEffectivePalette(colors, OpenfyTheme.clay, OpenfyTheme.isDark, isTintedPage, tintedClayPalette, OpenfyTheme.darkColors, OpenfyTheme.darkClay) else null
    val dockColors = clayDockResolved?.colors ?: colors
    val dockClay = clayDockResolved?.clay ?: OpenfyTheme.clay
    val translucent = isGlassTranslucent()
    val lightGlass = themedDock && isLightGlass(OpenfyTheme.style, OpenfyTheme.isDark)
    val barBorder = if (lightClassic) colors.line else Color.White.copy(alpha = 0.09f)
    val selectedBg = if (clayDock) dockClay.well else when {
        themedDock -> colors.accent.copy(alpha = if (lightGlass) 0.12f else 0.18f)
        lightClassic -> colors.overlay.copy(alpha = 0.08f)
        else -> Color.White.copy(alpha = 0.11f)
    }
    val selectedIconTint = if (clayDock) dockColors.accent else when {
        themedDock -> colors.accent
        lightClassic -> colors.text
        else -> Color.White
    }
    val selectedLabelTint = if (clayDock) dockColors.accent else when {
        themedDock -> glassAccentInk(OpenfyTheme.style, OpenfyTheme.isDark, OpenfyTheme.tokens, colors.accent)
        lightClassic -> colors.text
        else -> Color.White
    }
    val indicatorVariant = motion.indicatorVariant
    val liquidDroplet = indicatorVariant == MotionIndicatorVariant.Liquid
    val slidingClayIndicator = clayDock && indicatorVariant == MotionIndicatorVariant.Clay
    val slidingIndicator = motion.active && !liquidDroplet && !clayDock
    val draggableIndicator = liquidDroplet || slidingClayIndicator
    val pillPosition = remember { Animatable(tab.toFloat()) }
    val dragLift = remember { Animatable(0f) }
    var isDragging by remember { mutableStateOf(false) }

    LaunchedEffect(tab, motion.active, indicatorVariant) {
        if (isDragging) return@LaunchedEffect
        if (motion.active) {
            val spec = if (liquidDroplet || slidingClayIndicator) {
                motion.specs.defaultSpatial<Float>()
            } else {
                motion.specs.defaultEffects<Float>()
            }
            pillPosition.animateTo(tab.toFloat(), spec)
        } else {
            pillPosition.snapTo(tab.toFloat())
        }
    }

    val containerSheenModifier = if (themedDock && translucent && liquidDroplet) {
        Modifier
            .graphicsLayer {
                // Layer-phase translation keeps dock sheen aligned with pill scrubbing without recomposing.
                val offsetFraction = (pillPosition.value - 1.5f) / 1.5f
                translationX = offsetFraction * (size.width * 0.12f)
            }
            .drawWithCache {
                val sheen = Brush.radialGradient(
                    colors = listOf(Color.White.copy(alpha = if (lightGlass) 0.22f else 0.08f), Color.Transparent),
                    center = Offset(size.width * 0.5f, size.height * 0.25f),
                    radius = maxOf(size.width * 0.45f, 48.dp.toPx())
                )
                onDrawBehind { drawRect(sheen) }
            }
    } else Modifier

    val dockShellShape = clayShellShape(dockClay)
    val containerModifier = if (clayDock) {
        modifier
            .clay(
                tier = ClayTier.Molded,
                shape = dockShellShape,
                colors = dockColors,
                clay = dockClay,
                dark = clayDockResolved?.dark ?: OpenfyTheme.isDark,
                moldedVariant = ClayMoldedVariant.Shell,
                backgroundColor = clayDockFillColor(dockColors, clayDockResolved?.dark ?: OpenfyTheme.isDark, isTintedPage, clayDockResolved, OpenfyTheme.darkColors),
                tinted = isTintedPage,
                tintedPalette = clayDockResolved,
                darkFallbackColors = OpenfyTheme.darkColors,
                darkFallbackClay = OpenfyTheme.darkClay,
                clipContent = false
            )
            .graphicsLayer {
                // Clip only mid-transition while the dock collapses so focus rings at rest are never clipped.
                val p = compactProgress()
                if (p > 0.001f && p < 0.999f) {
                    shape = dockShellShape
                    clip = true
                }
            }
    } else if (themedDock) {
        modifier.openfyGlass(CircleShape, GlassLevel.Dock, translucent)
    } else {
        val shadowColor = if (lightClassic) colors.scrim.copy(alpha = 0.18f) else Color.Black
        val style = OpenfyTheme.style
        val dark = OpenfyTheme.isDark
        modifier
            .shadow(12.dp, CircleShape, ambientColor = shadowColor, spotColor = shadowColor)
            .drawBehind {
                val fill = dockFillColor(colors, style, dark, isTintedPage, glassBg(), translucent)
                drawOutline(CircleShape.createOutline(size, layoutDirection, this), fill)
            }
            .border(1.dp, barBorder, CircleShape)
            .clip(CircleShape)
    }
    val showTabs by remember(compactProgress) { derivedStateOf { compactProgress() < 0.99f } }
    val showCompactIcon by remember(compactProgress) { derivedStateOf { compactProgress() > 0.01f } }
    Box(containerModifier, contentAlignment = Alignment.CenterStart) {
        if (themedDock && translucent && liquidDroplet) {
            Box(Modifier.matchParentSize().then(containerSheenModifier))
        }
        if (showTabs) {
            val tabGap = 2.dp
            val dragModifier = Modifier.motionDockTabDrag(
                enabled = draggableIndicator,
                tab = tab,
                tabCount = destinations.size,
                horizontalPadding = 6.dp,
                layoutDirection = layoutDirection,
                position = pillPosition,
                motion = motion,
                view = view,
                scope = scope,
                onDraggingChange = { isDragging = it },
                onSelectTab = selectTab,
                dragLift = if (liquidDroplet) dragLift else null
            )

            val pillIndicatorModifier = if (liquidDroplet || slidingIndicator) {
                Modifier.drawBehind {
                    val gapPx = tabGap.toPx()
                    val count = destinations.size
                    val slotWidth = ((size.width - gapPx * (count - 1)) / count.toFloat()).coerceAtLeast(1f)
                    val pos = pillPosition.value.coerceIn(0f, (count - 1).toFloat())
                    val visualPos = if (this.layoutDirection == LayoutDirection.Rtl) (count - 1).toFloat() - pos else pos
                    val leftX = visualPos * (slotWidth + gapPx)
                    val corner = CornerRadius(size.height / 2f, size.height / 2f)
                    if (liquidDroplet) {
                        val velStretch = if (isDragging) 0f else (abs(pillPosition.velocity) * 0.04f).coerceAtMost(0.16f)
                        val lift = dragLift.value
                        val sx = 1f + velStretch + lift * 0.06f
                        val sy = 1f - velStretch * 0.22f + lift * 0.08f
                        val pivot = Offset(leftX + slotWidth / 2f, size.height / 2f)
                        scale(scaleX = sx, scaleY = sy, pivot = pivot) {
                            drawRoundRect(
                                color = selectedBg,
                                topLeft = Offset(leftX, 0f),
                                size = Size(slotWidth, size.height),
                                cornerRadius = corner
                            )
                            if (themedDock && translucent) {
                                drawRoundRect(
                                    brush = Brush.verticalGradient(
                                        0f to Color.White.copy(alpha = if (lightGlass) 0.28f else 0.14f),
                                        1f to Color.Transparent,
                                        startY = 0f,
                                        endY = size.height
                                    ),
                                    topLeft = Offset(leftX, 0f),
                                    size = Size(slotWidth, size.height),
                                    cornerRadius = corner
                                )
                            }
                        }
                    } else {
                        drawRoundRect(
                            color = selectedBg,
                            topLeft = Offset(leftX, 0f),
                            size = Size(slotWidth, size.height),
                            cornerRadius = corner
                        )
                    }
                }
            } else Modifier

            Box(
                Modifier
                    .requiredWidth(expandedWidth)
                    .fillMaxHeight()
                    .graphicsLayer {
                        val p = compactProgress()
                        alpha = (1f - p / 0.45f).coerceIn(0f, 1f)
                    }
                    .then(dragModifier)
                    .padding(6.dp),
                contentAlignment = Alignment.CenterStart
            ) {
                if (slidingClayIndicator) {
                    val tabCount = destinations.size
                    val innerWidth = (expandedWidth - 12.dp).coerceAtLeast(1.dp)
                    val slotWidth = ((innerWidth - tabGap * (tabCount - 1)) / tabCount).coerceAtLeast(1.dp)
                    Box(
                        Modifier
                            .width(slotWidth)
                            .fillMaxHeight()
                            .graphicsLayer {
                                val stepPx = size.width + tabGap.toPx()
                                val pos = pillPosition.value.coerceIn(0f, destinations.lastIndex.toFloat())
                                val dirSign = if (layoutDirection == LayoutDirection.Rtl) -1f else 1f
                                translationX = dirSign * pos * stepPx
                            }
                            .clay(
                                tier = ClayTier.Well,
                                shape = CircleShape,
                                colors = dockColors,
                                clay = dockClay,
                                slimWell = true,
                                tinted = isTintedPage,
                                tintedPalette = clayDockResolved
                            ),
                        contentAlignment = Alignment.BottomCenter
                    ) {
                        Box(
                            Modifier
                                .padding(bottom = 3.dp)
                                .width(22.dp)
                                .height(3.dp)
                                .background(dockColors.accent, CircleShape)
                        )
                    }
                }
                Row(
                    Modifier
                        .fillMaxSize()
                        .selectableGroup()
                        .then(pillIndicatorModifier),
                    horizontalArrangement = Arrangement.spacedBy(tabGap),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    destinations.forEachIndexed { index, destination ->
                        val label = strings.t(destination.labelKey)
                        val selected = tab == index
                        val icon = destination.icon(selected)
                        val unselectedTint = if (clayDock) dockColors.textMuted else if (isTintedPage) mutedColor.value else colors.textMuted
                        val iconTint = if (selected) selectedIconTint else unselectedTint
                        val labelTint = if (selected) selectedLabelTint else unselectedTint
                        if (clayDock) {
                            val dockMetrics = clayDockMetrics(LocalDensity.current.fontScale)
                            val itemShape = CircleShape
                            val usePerTabWell = selected && !slidingClayIndicator
                            val itemSurface = if (usePerTabWell) {
                                Modifier.clay(
                                    tier = ClayTier.Well,
                                    shape = itemShape,
                                    colors = dockColors,
                                    clay = dockClay,
                                    slimWell = true,
                                    tinted = isTintedPage,
                                    tintedPalette = clayDockResolved,
                                    focusable = true,
                                    focusOffset = 3.dp
                                )
                            } else {
                                Modifier
                                    .clayFocusRing(itemShape, focusColor = dockColors.focus, tinted = isTintedPage, offset = 3.dp)
                                    .clip(itemShape)
                            }
                            Box(
                                Modifier
                                    .weight(1f)
                                    .fillMaxHeight()
                                    .clayPressFeedback(dockClay, itemShape, scaleTarget = 0.97f)
                                    .then(itemSurface)
                                    .selectable(
                                        selected = selected,
                                        role = Role.Tab,
                                        onClick = {
                                            MotionHaptics.tick(view, motion)
                                            selectTab(index)
                                        }
                                    ),
                                contentAlignment = Alignment.Center
                            ) {
                                Column(
                                    Modifier.padding(
                                        horizontal = dockMetrics.horizontalPadding,
                                        vertical = 0.dp
                                    ).padding(bottom = if (selected) dockMetrics.selectedBottomPadding else 0.dp),
                                    horizontalAlignment = Alignment.CenterHorizontally,
                                    verticalArrangement = Arrangement.spacedBy(1.dp, Alignment.CenterVertically)
                                ) {
                                    Icon(icon, contentDescription = null, modifier = Modifier.size(dockMetrics.iconSize), tint = iconTint)
                                    if (dockMetrics.largeFont) {
                                        val localeTag = if (strings.locale.startsWith("en", ignoreCase = true)) "en" else "es"
                                        Text(
                                            label,
                                            color = labelTint,
                                            style = LocalTextStyle.current.copy(
                                                fontSize = dockMetrics.fontSize,
                                                lineHeight = dockMetrics.lineHeight,
                                                letterSpacing = dockMetrics.letterSpacing,
                                                fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
                                                textAlign = TextAlign.Center,
                                                hyphens = Hyphens.Auto,
                                                localeList = LocaleList(Locale(localeTag))
                                            ),
                                            maxLines = dockMetrics.maxLines,
                                            overflow = TextOverflow.Ellipsis
                                        )
                                    } else {
                                        Text(
                                            label,
                                            color = labelTint,
                                            fontSize = dockMetrics.fontSize,
                                            lineHeight = dockMetrics.lineHeight,
                                            fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
                                            maxLines = dockMetrics.maxLines,
                                            overflow = TextOverflow.Ellipsis
                                        )
                                    }
                                }
                                if (selected && !slidingClayIndicator) {
                                    Box(
                                        Modifier
                                            .align(Alignment.BottomCenter)
                                            .padding(bottom = 3.dp)
                                            .width(22.dp)
                                            .height(3.dp)
                                            .background(dockColors.accent, CircleShape)
                                    )
                                }
                            }
                        } else {
                            val usePerItemBg = !liquidDroplet && !slidingIndicator && selected
                            Column(
                                Modifier
                                    .weight(1f)
                                    .fillMaxHeight()
                                    .openfyFocusRing(CircleShape, offset = (-1).dp)
                                    .clip(CircleShape)
                                    .then(if (usePerItemBg) Modifier.background(selectedBg, CircleShape) else Modifier)
                                    .selectable(
                                        selected = selected,
                                        role = Role.Tab,
                                        onClick = {
                                            MotionHaptics.tick(view, motion)
                                            selectTab(index)
                                        }
                                    ),
                                horizontalAlignment = Alignment.CenterHorizontally,
                                verticalArrangement = Arrangement.spacedBy(3.dp, Alignment.CenterVertically)
                            ) {
                                Icon(icon, contentDescription = null, modifier = Modifier.size(22.dp), tint = iconTint)
                                Text(
                                    label,
                                    color = labelTint,
                                    fontSize = 10.sp,
                                    lineHeight = 13.sp,
                                    fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis
                                )
                            }
                        }
                    }
                }
            }
        }
        if (showCompactIcon) {
            Box(
                Modifier
                    .fillMaxSize()
                    .graphicsLayer {
                        val p = compactProgress()
                        alpha = ((p - 0.4f) / 0.6f).coerceIn(0f, 1f)
                    }
                    .then(
                        if (clayDock) Modifier.clayFocusRing(CircleShape, focusColor = dockColors.focus, tinted = isTintedPage, offset = 3.dp)
                        else Modifier.openfyFocusRing(CircleShape, offset = (-1).dp)
                    )
                    .clickable(enabled = showCompactIcon, role = Role.Button, onClick = onExpand),
                contentAlignment = Alignment.CenterStart
            ) {
                Box(Modifier.fillMaxHeight().aspectRatio(1f), contentAlignment = Alignment.Center) {
                    val current = destinations[tab.coerceIn(0, destinations.lastIndex)]
                    Icon(current.icon(true), contentDescription = strings.t(current.labelKey), modifier = Modifier.size(24.dp), tint = selectedIconTint)
                }
            }
        }
    }
}

internal data class ClayDockMetrics(
    val largeFont: Boolean,
    val fontSize: TextUnit,
    val lineHeight: TextUnit,
    val letterSpacing: TextUnit,
    val horizontalPadding: Dp,
    val selectedBottomPadding: Dp,
    val iconSize: Dp,
    val maxLines: Int
)

internal fun clayDockMetrics(fontScale: Float): ClayDockMetrics =
    if (fontScale >= 1.3f) {
        ClayDockMetrics(
            largeFont = true,
            fontSize = 8.5.sp,
            lineHeight = 10.sp,
            letterSpacing = 0.sp,
            horizontalPadding = 4.dp,
            selectedBottomPadding = 6.dp,
            iconSize = 18.dp,
            maxLines = 2
        )
    } else {
        ClayDockMetrics(
            largeFont = false,
            fontSize = 10.sp,
            lineHeight = 12.sp,
            letterSpacing = TextUnit.Unspecified,
            horizontalPadding = 6.dp,
            selectedBottomPadding = 5.dp,
            iconSize = 20.dp,
            maxLines = 1
        )
    }

@Composable
private fun NoticeHost(state: SnackbarHostState, modifier: Modifier = Modifier) {
    val colors = OpenfyTheme.colors
    if (OpenfyTheme.style == OpenfyThemeStyle.Minimal) {
        SnackbarHost(state, modifier) { data ->
            Snackbar(
                snackbarData = data,
                modifier = Modifier
                    .padding(12.dp)
                    .border(1.dp, minimalControlBorderColor(OpenfyTheme.tokens), MinimalControlShape),
                shape = MinimalControlShape,
                containerColor = colors.surface,
                contentColor = colors.text,
                actionColor = colors.accent
            )
        }
    } else {
        SnackbarHost(state, modifier)
    }
}

private val QueriesSaver = listSaver<SnapshotStateMap<String, String>, String>(
    save = { queries -> queries.flatMap { listOf(it.key, it.value) } },
    restore = { saved -> mutableStateMapOf<String, String>().apply { saved.chunked(2).forEach { put(it[0], it[1]) } } },
)

private data class NavRouteState(
    val tab: Int,
    val detailKind: String?,
    val detailId: String?,
    val depth: Int
) {
    val key: String get() = detailKind?.let { "detail:$it:$detailId" } ?: "tab:$tab"
}

internal data class PageChrome(
    val background: Color,
    val surface: Color,
    val muted: Color
)

private fun mixColors(a: Color, b: Color, fraction: Float): Color = Color(
    red = a.red * fraction + b.red * (1f - fraction),
    green = a.green * fraction + b.green * (1f - fraction),
    blue = a.blue * fraction + b.blue * (1f - fraction),
    alpha = a.alpha * fraction + b.alpha * (1f - fraction)
)

internal fun Song.albumArtist(): String {
    val metaArtist = runCatching {
        val json = Json.parseToJsonElement(metadata) as? JsonObject
        json?.get("albumArtist")?.jsonPrimitive?.contentOrNull
            ?: json?.get("album_artist")?.jsonPrimitive?.contentOrNull
    }.getOrNull()
    return metaArtist?.takeIf(String::isNotBlank) ?: artist.trim()
}
