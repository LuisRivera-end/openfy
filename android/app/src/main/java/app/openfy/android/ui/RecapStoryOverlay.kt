package app.openfy.android.ui

import android.os.SystemClock
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.focusable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.VolumeOff
import androidx.compose.material.icons.automirrored.filled.VolumeUp
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Share
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.changedToUp
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.semantics.toggleableState
import androidx.compose.ui.state.ToggleableState
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import app.openfy.android.OpenfyApplication
import app.openfy.android.data.Song
import app.openfy.android.recap.RecapArtistPhotos
import app.openfy.android.recap.RecapAudioPlayer
import app.openfy.android.recap.RecapShareRenderer
import app.openfy.android.recap.RecapSlideKind
import app.openfy.android.recap.RecapSlideSpec
import app.openfy.android.recap.RecapSummary
import app.openfy.android.recap.StoryToneHexPalette
import app.openfy.android.recap.buildStorySlides
import app.openfy.android.recap.capitalizeFirst
import app.openfy.android.recap.collectCoverUrls
import app.openfy.android.recap.contiguousTrackDwellMs
import app.openfy.android.recap.formatDateRange
import app.openfy.android.recap.formatDayMonth
import app.openfy.android.recap.formatHoursMinutesParts
import app.openfy.android.recap.formatInteger
import app.openfy.android.recap.formatMinutes
import app.openfy.android.recap.formatMinutesText
import app.openfy.android.recap.formatPeriodLabel
import app.openfy.android.recap.formatPeriodReadySubject
import app.openfy.android.recap.formatStreakSpan
import app.openfy.android.recap.minutesFromMs
import app.openfy.android.recap.normalizeTrackGradientColor
import app.openfy.android.recap.parsePeriodParts
import app.openfy.android.recap.streakCalendarMonth
import app.openfy.android.recap.tonePalette
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlin.math.abs
import kotlin.math.roundToInt

private val TrackGradientFallbacks = listOf("#166b5b", "#4d228f", "#7a5210", "#2b4f6e", "#106482")

@Composable
internal fun RecapStoryOverlay(
    summary: RecapSummary,
    songMap: Map<String, Song>,
    initialMuted: Boolean,
    mainPlaying: Boolean,
    effectsEnabled: Boolean,
    motionPref: Boolean,
    onPauseMain: () -> Unit,
    onResumeMain: () -> Unit,
    onSetMuted: (Boolean) -> Unit,
    onMarkSeen: (String) -> Unit,
    onDismiss: () -> Unit,
) {
    val context = LocalContext.current
    val app = context.applicationContext as OpenfyApplication
    val strings = LocalStrings.current
    val locale = strings.locale
    val scope = rememberCoroutineScope()
    val lifecycle = LocalLifecycleOwner.current.lifecycle

    val systemReduced = LocalReducedMotion.current
    val reducedMotion = systemReduced || !effectsEnabled || !motionPref

    val slides = remember(summary) { buildStorySlides(summary) }
    var currentIndex by remember(summary.periodId) { mutableIntStateOf(0) }
    val currentSlide = slides.getOrElse(currentIndex) { slides.first() }
    val pal = remember(currentSlide.tone) { tonePalette(currentSlide.tone) }

    var holdPaused by remember { mutableStateOf(false) }
    var sharePaused by remember { mutableStateOf(false) }
    var lifecyclePaused by remember { mutableStateOf(false) }
    val paused = holdPaused || sharePaused || lifecyclePaused

    var sharing by remember { mutableStateOf(false) }
    var shareStatus by remember { mutableStateOf<String?>(null) }

    // Resolve YouTube artist portraits via in-process YouTubeRuntime (bounded timeout + memory cache).
    val artistPortraits by produceState<Map<String, String>>(
        initialValue = remember(summary) {
            buildMap {
                summary.top.artists.forEach { group ->
                    RecapArtistPhotos.cachedPortrait(group.name, group.id)?.let { put(group.name, it) }
                }
            }
        },
        summary.periodId,
    ) {
        value = RecapArtistPhotos.resolveTopArtists(context, app.provider, summary.top.artists) { partial ->
            value = partial
        }
    }

    // Extract dominant colors for the top 5 tracks gradient.
    val trackGradientColors by produceState<List<Color>>(
        initialValue = TrackGradientFallbacks.map(::hexToComposeColor),
        summary.periodId,
    ) {
        val topFive = summary.top.tracks.take(5)
        if (topFive.isNotEmpty()) {
            value = topFive.mapIndexed { idx, track ->
                val fallback = TrackGradientFallbacks[idx % TrackGradientFallbacks.size]
                val dom = CoverPalette.albumDominant(context, track.artwork) ?: fallback
                hexToComposeColor(normalizeTrackGradientColor(dom))
            }
        }
    }

    val latestOnPauseMain by rememberUpdatedState(onPauseMain)
    val latestOnResumeMain by rememberUpdatedState(onResumeMain)
    val latestIsMainPlaying by rememberUpdatedState(mainPlaying)

    val audioPlayer = remember(app) {
        RecapAudioPlayer(
            app = app,
            scope = scope,
            initialMuted = initialMuted,
            isMainPlaying = { latestIsMainPlaying },
            pauseMain = { latestOnPauseMain() },
            resumeMain = { latestOnResumeMain() },
        )
    }

    DisposableEffect(audioPlayer) {
        onDispose { audioPlayer.stopAndRelease() }
    }

    LaunchedEffect(mainPlaying) {
        audioPlayer.onMainPlayerStateChanged(mainPlaying)
    }

    LaunchedEffect(initialMuted) {
        audioPlayer.setMuted(initialMuted)
    }

    LaunchedEffect(currentIndex, slides) {
        val key = currentSlide.trackKey
        val dwell = contiguousTrackDwellMs(slides, currentIndex)
        audioPlayer.play(key, key?.let(songMap::get), dwell.takeIf { it > 0L })
        if (currentIndex >= slides.lastIndex || currentSlide.id == RecapSlideKind.Summary) {
            onMarkSeen(summary.periodId)
        }
    }

    LaunchedEffect(paused) {
        if (paused) audioPlayer.pause() else audioPlayer.resume()
    }

    DisposableEffect(lifecycle) {
        val observer = LifecycleEventObserver { _, event ->
            when (event) {
                Lifecycle.Event.ON_PAUSE, Lifecycle.Event.ON_STOP -> lifecyclePaused = true
                Lifecycle.Event.ON_RESUME -> lifecyclePaused = false
                else -> Unit
            }
        }
        lifecycle.addObserver(observer)
        onDispose { lifecycle.removeObserver(observer) }
    }

    fun closeOverlay() {
        onMarkSeen(summary.periodId)
        audioPlayer.stopAndRelease()
        onDismiss()
    }

    BackHandler { closeOverlay() }

    fun goToSlide(index: Int) {
        val bounded = index.coerceIn(0, slides.lastIndex)
        sharePaused = false
        shareStatus = null
        currentIndex = bounded
    }

    fun prevSlide() {
        if (currentIndex == 0) {
            goToSlide(0)
        } else {
            goToSlide(currentIndex - 1)
        }
    }

    fun nextSlide() {
        if (currentIndex < slides.lastIndex) {
            goToSlide(currentIndex + 1)
        }
    }

    fun triggerShare() {
        if (sharing) return
        sharing = true
        sharePaused = true
        shareStatus = strings.t("recap.actions.preparingImage")
        scope.launch {
            val result = RecapShareRenderer.shareSlide(
                context = context,
                summary = summary,
                slide = currentSlide,
                strings = strings,
                artistPortraits = artistPortraits,
            )
            sharing = false
            sharePaused = false
            shareStatus = if (result.isFailure) strings.t("recap.states.shareError") else null
        }
    }

    // Slide progress fill (0..1)
    var progressFill by remember(currentIndex, reducedMotion) {
        mutableFloatStateOf(if (reducedMotion || currentSlide.dwellMs == null) 1f else 0f)
    }

    LaunchedEffect(currentIndex, slides, reducedMotion) {
        val dwell = currentSlide.dwellMs
        if (reducedMotion || dwell == null || dwell <= 0L) {
            progressFill = 1f
            return@LaunchedEffect
        }
        var elapsed = 0L
        var lastTick = 0L
        progressFill = 0f
        while (elapsed < dwell) {
            if (paused) {
                lastTick = 0L
                snapshotFlow { paused }.first { !it }
            }
            val now = SystemClock.uptimeMillis()
            if (lastTick > 0L) {
                elapsed += (now - lastTick).coerceAtLeast(0L)
            }
            lastTick = now
            val ratio = (elapsed.toFloat() / dwell.toFloat()).coerceIn(0f, 1f)
            progressFill = ratio
            if (ratio >= 1f) {
                nextSlide()
                return@LaunchedEffect
            }
            delay(16L)
        }
    }

    SystemBarAppearance(dark = true)

    val periodLabel = remember(summary.periodId, summary.partial, locale, strings) {
        formatPeriodLabel(summary.periodId, summary.partial, locale, strings)
    }
    val brandSubtitle = if (paused && !reducedMotion) {
        strings.t("recap.story.pausedPrefix", "period" to periodLabel)
    } else if (currentSlide.id == RecapSlideKind.Intro) {
        strings.t("recap.title")
    } else {
        periodLabel
    }

    var spotlightSettled by remember(currentIndex, reducedMotion) { mutableStateOf(reducedMotion) }
    val overlayFocus = remember { FocusRequester() }

    LaunchedEffect(Unit) {
        overlayFocus.requestFocus()
    }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(Color(0xFF07080A))
            .focusRequester(overlayFocus)
            .focusable()
            .onPreviewKeyEvent { keyEvent ->
                if (keyEvent.type != KeyEventType.KeyUp) return@onPreviewKeyEvent false
                when (keyEvent.key) {
                    Key.DirectionRight -> { nextSlide(); true }
                    Key.DirectionLeft -> { prevSlide(); true }
                    Key.Escape -> { closeOverlay(); true }
                    else -> false
                }
            }
            .blockUnderlyingTouches(),
    ) {
        // Stage background layer
        StoryStageBackground(
            slide = currentSlide,
            summary = summary,
            pal = pal,
            trackGradientColors = trackGradientColors,
            spotlightSettled = spotlightSettled,
            paused = paused,
            reducedMotion = reducedMotion,
            modifier = Modifier.matchParentSize(),
        )

        Column(
            modifier = Modifier
                .fillMaxSize()
                .statusBarsPadding()
                .navigationBarsPadding(),
        ) {
            // Top Chrome: segmented progress + brand header + controls
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp, vertical = 10.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                StoryProgressBar(
                    total = slides.size,
                    currentIndex = currentIndex,
                    activeFill = progressFill,
                )

                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .heightIn(min = 44.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceBetween,
                ) {
                    Row(
                        modifier = Modifier.weight(1f),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(9.dp),
                    ) {
                        RecapBrandMark(accent = Color(pal.accent), modifier = Modifier.size(26.dp))
                        Column(verticalArrangement = Arrangement.spacedBy(1.dp)) {
                            Text(
                                text = if (currentSlide.id == RecapSlideKind.Intro) "Openfy" else strings.t("recap.title"),
                                color = Color.White,
                                style = MaterialTheme.typography.labelLarge.copy(
                                    fontSize = 13.5.sp,
                                    fontWeight = FontWeight.Bold,
                                ),
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                            Text(
                                text = brandSubtitle,
                                color = Color(pal.textMuted),
                                style = MaterialTheme.typography.bodySmall.copy(fontSize = 12.sp),
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                    }

                    Row(
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        // Mute button: exact 44.dp, contentDescription «Silenciar», state in semantics
                        val mutedStateDesc = strings.t(if (initialMuted) "recap.actions.mutedState" else "recap.actions.unmutedState")
                        StoryCircleButton(
                            onClick = { onSetMuted(!initialMuted) },
                            contentDescription = strings.t("recap.actions.mute"),
                            extraSemantics = {
                                stateDescription = mutedStateDesc
                                toggleableState = if (initialMuted) ToggleableState.On else ToggleableState.Off
                            },
                        ) {
                            Icon(
                                imageVector = if (initialMuted) Icons.AutoMirrored.Filled.VolumeOff else Icons.AutoMirrored.Filled.VolumeUp,
                                contentDescription = null,
                                tint = Color.White,
                                modifier = Modifier.size(19.dp),
                            )
                        }

                        StoryCircleButton(
                            onClick = ::triggerShare,
                            enabled = !sharing,
                            contentDescription = strings.t("recap.actions.shareCard"),
                        ) {
                            Icon(
                                imageVector = Icons.Default.Share,
                                contentDescription = null,
                                tint = Color.White,
                                modifier = Modifier.size(18.dp),
                            )
                        }

                        StoryCircleButton(
                            onClick = ::closeOverlay,
                            contentDescription = strings.t("common.close"),
                        ) {
                            Icon(
                                imageVector = Icons.Default.Close,
                                contentDescription = null,
                                tint = Color.White,
                                modifier = Modifier.size(20.dp),
                            )
                        }
                    }
                }

                if (!shareStatus.isNullOrBlank()) {
                    Box(
                        modifier = Modifier
                            .align(Alignment.End)
                            .clip(CircleShape)
                            .background(Color(0xCC080B12))
                            .border(1.dp, Color(0x45FFFFFF), CircleShape)
                            .padding(horizontal = 12.dp, vertical = 6.dp),
                    ) {
                        Text(
                            text = shareStatus!!,
                            color = Color.White,
                            style = MaterialTheme.typography.labelMedium.copy(fontWeight = FontWeight.SemiBold),
                        )
                    }
                }
            }

            // Stage body with 1/3 left / 2/3 right tap & hold-to-pause (>= 180 ms)
            Box(
                modifier = Modifier
                    .weight(1f)
                    .fillMaxWidth()
                    .pointerInput(slides.size, currentIndex, reducedMotion) {
                        val slopPx = 14.dp.toPx()
                        awaitEachGesture {
                            val down = awaitFirstDown(requireUnconsumed = false)
                            val downPos = down.position
                            var held = false
                            var moved = false
                            val deadline = SystemClock.uptimeMillis() + 180L
                            while (true) {
                                val remaining = deadline - SystemClock.uptimeMillis()
                                val event = if (!held && remaining > 0L) {
                                    withTimeoutOrNull(remaining) { awaitPointerEvent(PointerEventPass.Main) }
                                } else {
                                    awaitPointerEvent(PointerEventPass.Main)
                                }
                                if (event == null) {
                                    if (!reducedMotion && !moved) {
                                        held = true
                                        holdPaused = true
                                    }
                                    continue
                                }
                                val change = event.changes.firstOrNull { it.id == down.id } ?: event.changes.firstOrNull()
                                if (change == null) break
                                if (change.isConsumed && !held) {
                                    moved = true
                                    break
                                }
                                val dx = abs(change.position.x - downPos.x)
                                val dy = abs(change.position.y - downPos.y)
                                if (dx > slopPx || dy > slopPx) {
                                    moved = true
                                }
                                if (change.changedToUp() || !change.pressed) {
                                    if (held) {
                                        holdPaused = false
                                    } else if (!moved && !change.isConsumed) {
                                        if (downPos.x < size.width / 3f) prevSlide() else nextSlide()
                                    }
                                    break
                                }
                            }
                            if (held) holdPaused = false
                        }
                    },
            ) {
                AnimatedContent(
                    targetState = currentSlide,
                    transitionSpec = {
                        if (reducedMotion) fadeIn(snap()) togetherWith fadeOut(snap())
                        else fadeIn(tween(220)) togetherWith fadeOut(tween(180))
                    },
                    label = "recapSlideTransition",
                ) { slide ->
                    when (slide.id) {
                        RecapSlideKind.Intro -> SlideIntro(summary, pal)
                        RecapSlideKind.Minutes -> SlideMinutes(summary, pal, reducedMotion)
                        RecapSlideKind.TopTrack -> SlideTopTrack(summary, songMap, pal, paused, reducedMotion)
                        RecapSlideKind.TopTracks -> SlideTopTracks(summary, pal)
                        RecapSlideKind.TopArtist -> RecapSpotlight(
                            items = summary.top.artists.take(5),
                            variant = RecapSpotlightVariant.Artist,
                            title = strings.t("recap.story.topArtistTitle"),
                            tone = slide.tone,
                            artistPortraits = artistPortraits,
                            leadSong = null,
                            paused = paused,
                            reducedMotion = reducedMotion,
                            onSettledChange = { spotlightSettled = it },
                        )
                        RecapSlideKind.TopArtists -> SlideTopArtists(summary, pal, artistPortraits)
                        RecapSlideKind.TopAlbum -> {
                            val topAlbum = summary.top.albums.firstOrNull()
                            RecapSpotlight(
                                items = summary.top.albums.take(5),
                                variant = RecapSpotlightVariant.Album,
                                title = strings.t("recap.story.topAlbumTitle"),
                                tone = slide.tone,
                                artistPortraits = artistPortraits,
                                leadSong = topAlbum?.trackKey?.let(songMap::get),
                                paused = paused,
                                reducedMotion = reducedMotion,
                                onSettledChange = { spotlightSettled = it },
                            )
                        }
                        RecapSlideKind.TopAlbums -> SlideTopAlbums(summary, pal)
                        RecapSlideKind.TopGenres -> SlideTopGenres(summary, pal, reducedMotion)
                        RecapSlideKind.Hour -> SlideHourFallback(summary, pal)
                        RecapSlideKind.Weekday -> SlideWeekday(summary, pal, reducedMotion)
                        RecapSlideKind.Streak -> SlideStreak(summary, pal, reducedMotion)
                        RecapSlideKind.Discoveries -> SlideDiscoveries(summary, pal, reducedMotion)
                        RecapSlideKind.Summary -> SlideSummary(
                            summary = summary,
                            pal = pal,
                            sharing = sharing,
                            onShare = ::triggerShare,
                            onDone = ::closeOverlay,
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun StoryStageBackground(
    slide: RecapSlideSpec,
    summary: RecapSummary,
    pal: StoryToneHexPalette,
    trackGradientColors: List<Color>,
    spotlightSettled: Boolean,
    paused: Boolean,
    reducedMotion: Boolean,
    modifier: Modifier = Modifier,
) {
    val topTrackArtwork = summary.top.tracks.firstOrNull()?.artwork?.takeIf { it.isNotBlank() }
    val topAlbumArtwork = summary.top.albums.firstOrNull()?.artwork?.takeIf { it.isNotBlank() }
    val isTopTrackAmbient = slide.id == RecapSlideKind.TopTrack && topTrackArtwork != null
    val isTopAlbumAmbient = slide.id == RecapSlideKind.TopAlbum && spotlightSettled && topAlbumArtwork != null
    val ambientSource = when {
        isTopTrackAmbient -> topTrackArtwork
        isTopAlbumAmbient -> topAlbumArtwork
        else -> null
    }
    val isTopTracks = slide.id == RecapSlideKind.TopTracks
    val isSpotlight = slide.id == RecapSlideKind.TopArtist || slide.id == RecapSlideKind.TopAlbum

    Box(modifier = modifier) {
        if (isTopTracks) {
            val drift = if (!paused && !reducedMotion) {
                rememberInfiniteTransition(label = "tracksGradientDrift").animateFloat(
                    initialValue = -0.025f,
                    targetValue = 0.025f,
                    animationSpec = infiniteRepeatable(
                        animation = tween(18_000, easing = FastOutSlowInEasing),
                        repeatMode = RepeatMode.Reverse,
                    ),
                    label = "tracksDriftOffset",
                ).value
            } else {
                0f
            }
            val stops = remember(trackGradientColors) {
                if (trackGradientColors.size <= 1) {
                    val c = trackGradientColors.firstOrNull() ?: Color(pal.bgTop)
                    arrayOf(0f to c, 1f to c)
                } else {
                    buildList {
                        add(0f to trackGradientColors.first())
                        trackGradientColors.forEachIndexed { idx, color ->
                            val pct = 0.32f + (idx.toFloat() / (trackGradientColors.size - 1)) * 0.50f
                            add(pct to color)
                        }
                        add(1f to trackGradientColors.last())
                    }.toTypedArray()
                }
            }
            Box(
                modifier = Modifier
                    .matchParentSize()
                    .clipToBounds(),
            ) {
                Box(
                    modifier = Modifier
                        .matchParentSize()
                        .graphicsLayer {
                            val s = if (reducedMotion) 1f else 1.08f
                            scaleX = s
                            scaleY = s
                            translationY = size.height * drift
                        }
                        .background(Brush.verticalGradient(*stops)),
                )
                Box(
                    modifier = Modifier
                        .matchParentSize()
                        .background(
                            Brush.verticalGradient(
                                0.0f to Color(0x7A060910),
                                0.20f to Color(0x70060910),
                                0.38f to Color(0x38060910),
                                0.84f to Color(0x33060910),
                                1.0f to Color(0x47060910),
                            )
                        ),
                )
            }
        } else {
            val bgTop = Color(pal.bgTop)
            val bgMid = Color(pal.bgMid)
            val bgBot = Color(pal.bgBot)
            val bgOrb = Color(pal.bgOrb)
            val accent = Color(pal.accent)
            val accentAlt = Color(pal.accentAlt)

            Canvas(modifier = Modifier.matchParentSize()) {
                drawRect(Brush.verticalGradient(listOf(bgMid, bgBot)))
                drawRect(
                    Brush.radialGradient(
                        colors = listOf(bgTop, Color.Transparent),
                        center = Offset(size.width * 0.18f, size.height * 0.08f),
                        radius = size.maxDimension * 0.72f,
                    )
                )
                drawRect(
                    Brush.radialGradient(
                        colors = listOf(bgOrb, Color.Transparent),
                        center = Offset(size.width * 0.88f, size.height * 0.92f),
                        radius = size.maxDimension * 0.65f,
                    )
                )
                if (!isSpotlight) {
                    drawCircle(
                        color = accent.copy(alpha = 0.18f),
                        radius = size.width * 0.46f,
                        center = Offset(size.width * 0.85f, size.height * 0.25f),
                        style = Stroke(width = 1.5.dp.toPx()),
                    )
                    drawCircle(
                        color = Color.White.copy(alpha = 0.11f),
                        radius = size.width * 0.67f,
                        center = Offset(size.width * 0.85f, size.height * 0.25f),
                        style = Stroke(width = 1.dp.toPx()),
                    )
                    drawCircle(
                        color = accentAlt.copy(alpha = 0.17f),
                        radius = size.width * 0.54f,
                        center = Offset(size.width * 0.15f, size.height * 0.83f),
                        style = Stroke(width = 1.5.dp.toPx()),
                    )
                }
            }
        }

        if (ambientSource != null) {
            AmbientBackground(
                source = ambientSource,
                playing = !paused && !reducedMotion,
                modifier = Modifier.matchParentSize(),
                enabled = true,
                playerBands = false,
            )
            Box(
                modifier = Modifier
                    .matchParentSize()
                    .background(
                        Brush.verticalGradient(
                            0.0f to Color(0x85060910),
                            0.48f to Color(0x5E060910),
                            0.84f to Color(0xBA060910),
                            1.0f to Color(0xD9060910),
                        )
                    ),
            )
        }
    }
}

@Composable
private fun StoryProgressBar(total: Int, currentIndex: Int, activeFill: Float) {
    Row(
        modifier = Modifier.fillMaxWidth().height(3.5.dp),
        horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        for (i in 0 until total) {
            val fill = when {
                i < currentIndex -> 1f
                i == currentIndex -> activeFill.coerceIn(0f, 1f)
                else -> 0f
            }
            Box(
                modifier = Modifier
                    .weight(1f)
                    .fillMaxHeight()
                    .clip(CircleShape)
                    .background(Color.White.copy(alpha = 0.27f)),
            ) {
                if (fill > 0f) {
                    Box(
                        modifier = Modifier
                            .fillMaxHeight()
                            .fillMaxWidth(fill)
                            .clip(CircleShape)
                            .background(Color.White),
                    )
                }
            }
        }
    }
}

@Composable
private fun StoryCircleButton(
    onClick: () -> Unit,
    contentDescription: String,
    enabled: Boolean = true,
    extraSemantics: (androidx.compose.ui.semantics.SemanticsPropertyReceiver.() -> Unit)? = null,
    content: @Composable () -> Unit,
) {
    IconButton(
        onClick = onClick,
        enabled = enabled,
        modifier = Modifier
            .size(44.dp)
            .clip(CircleShape)
            .background(Color(0x55080B12))
            .border(1.5.dp, Color(0x52FFFFFF), CircleShape)
            .semantics {
                this.contentDescription = contentDescription
                role = Role.Button
                extraSemantics?.invoke(this)
            },
    ) {
        content()
    }
}

@Composable
private fun RecapBrandMark(accent: Color, modifier: Modifier = Modifier) {
    Canvas(modifier = modifier) {
        val w = size.width
        val h = size.height
        val r = (112f / 512f) * w
        drawRoundRect(
            color = Color(0xFF09090B),
            cornerRadius = CornerRadius(r, r),
            size = size,
        )
        val center = Offset(w / 2f, h / 2f)
        drawCircle(color = accent, radius = (155f / 512f) * w, center = center)
        drawCircle(
            color = Color(0xFF09090B),
            radius = (91f / 512f) * w,
            center = center,
            style = Stroke(width = (18f / 512f) * w),
        )
        drawCircle(color = Color(0xFF09090B), radius = (29f / 512f) * w, center = center)
        drawLine(
            color = accent,
            start = Offset((304f / 512f) * w, (161f / 512f) * h),
            end = Offset((304f / 512f) * w, (272f / 512f) * h),
            strokeWidth = (33f / 512f) * w,
        )
    }
}

@Composable
private fun StoryHead(title: String, subtitle: String?, pal: StoryToneHexPalette, large: Boolean = false) {
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Text(
            text = title,
            color = Color.White,
            style = MaterialTheme.typography.headlineMedium.copy(
                fontSize = if (large) 34.sp else 29.sp,
                fontWeight = FontWeight.ExtraBold,
                lineHeight = if (large) 36.sp else 32.sp,
                letterSpacing = (-0.8).sp,
            ),
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
        )
        if (!subtitle.isNullOrBlank()) {
            Text(
                text = subtitle,
                color = Color(pal.textMuted),
                style = MaterialTheme.typography.bodyLarge.copy(
                    fontSize = 15.sp,
                    fontWeight = FontWeight.Medium,
                    lineHeight = 20.sp,
                ),
            )
        }
    }
}

@Composable
private fun rememberAnimatedCount(target: Int, reducedMotion: Boolean, fromOne: Boolean = false): Int {
    if (reducedMotion || target <= 0) return target
    val start = if (fromOne || target <= 30) 1 else (target * 0.65f).roundToInt()
    val anim = remember(target) { Animatable(start.toFloat()) }
    LaunchedEffect(target) {
        anim.snapTo(start.toFloat())
        anim.animateTo(target.toFloat(), tween(720, easing = FastOutSlowInEasing))
    }
    return anim.value.roundToInt()
}

// ---------------------------------------------------------------------------
// Slides
// ---------------------------------------------------------------------------

@Composable
private fun SlideIntro(summary: RecapSummary, pal: StoryToneHexPalette) {
    val strings = LocalStrings.current
    val locale = strings.locale
    val year = parsePeriodParts(summary.periodId).year
    val title = if (summary.partial) strings.t("recap.story.introTitleYearPartial", "year" to year)
    else strings.t("recap.story.introTitleYear", "year" to year)
    val covers = remember(summary) { collectCoverUrls(summary, 512, 3) }
    val c0 = covers.getOrNull(0)
    val c1 = covers.getOrNull(1) ?: c0
    val c2 = covers.getOrNull(2) ?: c0

    Column(
        modifier = Modifier.fillMaxSize().padding(start = 22.dp, end = 22.dp, top = 8.dp, bottom = 18.dp),
        verticalArrangement = Arrangement.SpaceBetween,
    ) {
        BoxWithConstraints(modifier = Modifier.fillMaxWidth().weight(1f)) {
            val mainSize = minOf(maxWidth * 0.54f, maxHeight * 0.66f, 204.dp)
            val secSize = minOf(maxWidth * 0.38f, maxHeight * 0.46f, 144.dp)
            val terSize = minOf(maxWidth * 0.35f, maxHeight * 0.42f, 132.dp)

            Box(
                modifier = Modifier
                    .offset(x = 0.dp, y = 20.dp)
                    .size(mainSize)
                    .shadow(22.dp, RoundedCornerShape(20.dp))
                    .clip(RoundedCornerShape(20.dp))
                    .border(2.dp, Color(pal.accent), RoundedCornerShape(20.dp)),
            ) {
                RecapMediaBox(c0, null, Color(pal.bgTop), Color(pal.bgOrb), Color(pal.surfaceRaised), Color(pal.accent), 512, Modifier.fillMaxSize())
            }
            Box(
                modifier = Modifier
                    .align(Alignment.TopEnd)
                    .size(secSize)
                    .shadow(20.dp, RoundedCornerShape(20.dp))
                    .clip(RoundedCornerShape(20.dp))
                    .border(2.dp, Color(pal.accentAlt), RoundedCornerShape(20.dp)),
            ) {
                RecapMediaBox(c1, null, Color(pal.bgTop), Color(pal.bgOrb), Color(pal.surfaceRaised), Color(pal.accentAlt), 256, Modifier.fillMaxSize())
            }
            Box(
                modifier = Modifier
                    .align(Alignment.BottomEnd)
                    .offset(x = (-14).dp, y = (-4).dp)
                    .size(terSize)
                    .shadow(20.dp, RoundedCornerShape(20.dp))
                    .clip(RoundedCornerShape(20.dp))
                    .border(2.dp, Color(pal.border), RoundedCornerShape(20.dp)),
            ) {
                RecapMediaBox(c2, null, Color(pal.bgTop), Color(pal.bgOrb), Color(pal.surfaceRaised), Color(pal.border), 256, Modifier.fillMaxSize())
            }
        }

        Spacer(Modifier.height(16.dp))
        StoryHead(title, strings.t("recap.story.introSub"), pal, large = true)
        Spacer(Modifier.height(18.dp))

        Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Box(Modifier.fillMaxWidth().height(1.5.dp).background(Color(pal.hairline)))
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = formatDateRange(summary.from, summary.to, locale),
                    color = Color(pal.textMuted),
                    style = MaterialTheme.typography.bodyMedium.copy(fontSize = 15.sp, fontWeight = FontWeight.SemiBold),
                    modifier = Modifier.weight(1f),
                )
                Spacer(Modifier.width(10.dp))
                Text(
                    text = strings.tp("recap.meta.activeDay", summary.totals.activeDays, "count" to formatInteger(summary.totals.activeDays, locale)),
                    color = Color(pal.textMuted),
                    style = MaterialTheme.typography.bodyMedium.copy(fontSize = 15.sp, fontWeight = FontWeight.SemiBold),
                )
            }
        }
    }
}

@Composable
private fun SlideMinutes(summary: RecapSummary, pal: StoryToneHexPalette, reducedMotion: Boolean) {
    val strings = LocalStrings.current
    val locale = strings.locale
    val totalMins = minutesFromMs(summary.totals.listenedMs)
    val displayMins = rememberAnimatedCount(totalMins, reducedMotion)
    val hm = formatHoursMinutesParts(summary.totals.listenedMs, locale, strings)
    val sub = if (hm.hasHours) {
        strings.t("recap.story.minutesSubHours", "hours" to hm.hoursText, "minutes" to hm.minutesText)
    } else {
        strings.t("recap.story.minutesSubShort", "minutes" to hm.minutesText)
    }

    Column(
        modifier = Modifier.fillMaxSize().padding(start = 22.dp, end = 22.dp, top = 8.dp, bottom = 18.dp),
        verticalArrangement = Arrangement.SpaceBetween,
    ) {
        StoryHead(strings.t("recap.story.minutesTitle"), sub, pal)

        Column(
            modifier = Modifier
                .fillMaxWidth()
                .shadow(22.dp, RoundedCornerShape(26.dp))
                .clip(RoundedCornerShape(26.dp))
                .background(Color(pal.surface))
                .border(2.dp, Color(pal.border), RoundedCornerShape(26.dp))
                .padding(horizontal = 22.dp, vertical = 28.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Text(
                text = formatInteger(displayMins, locale),
                color = Color.White,
                style = MaterialTheme.typography.displayLarge.copy(
                    fontSize = 76.sp,
                    fontWeight = FontWeight.Black,
                    lineHeight = 72.sp,
                    letterSpacing = (-2).sp,
                ),
            )
            Text(
                text = strings.t("recap.sections.minutesListened"),
                color = Color(pal.accent),
                style = MaterialTheme.typography.titleLarge.copy(
                    fontSize = 22.sp,
                    fontWeight = FontWeight.ExtraBold,
                ),
            )
        }

        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            val cells = listOf(
                Triple(1.32f, formatInteger(summary.totals.plays, locale), strings.t("recap.sections.plays")),
                Triple(1.0f, formatInteger(summary.totals.distinctTracks, locale), strings.t("recap.sections.tracksShort")),
                Triple(0.9f, formatInteger(summary.totals.distinctArtists, locale), strings.t("recap.sections.artistsShort")),
            )
            cells.forEach { (weight, value, label) ->
                Column(
                    modifier = Modifier
                        .weight(weight)
                        .clip(RoundedCornerShape(16.dp))
                        .background(Color(pal.surface))
                        .border(1.5.dp, Color(pal.border), RoundedCornerShape(16.dp))
                        .padding(horizontal = 10.dp, vertical = 13.dp),
                    verticalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    Text(
                        text = value,
                        color = Color.White,
                        style = MaterialTheme.typography.titleLarge.copy(fontSize = 24.sp, fontWeight = FontWeight.ExtraBold),
                        maxLines = 1,
                    )
                    Text(
                        text = label,
                        color = Color(pal.textMuted),
                        style = MaterialTheme.typography.bodySmall.copy(fontSize = 14.sp, fontWeight = FontWeight.SemiBold),
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
        }
    }
}

@Composable
private fun SlideTopTrack(
    summary: RecapSummary,
    songMap: Map<String, Song>,
    pal: StoryToneHexPalette,
    paused: Boolean,
    reducedMotion: Boolean,
) {
    val track = summary.top.tracks.firstOrNull() ?: return
    val song = track.song ?: songMap[track.key]
    val strings = LocalStrings.current
    val locale = strings.locale
    val periodLower = formatPeriodReadySubject(summary.periodId, locale)
    val sub = if (track.plays > 0) {
        strings.t("recap.story.topTrackSubPlays", "plays" to strings.tp("recap.meta.playFull", track.plays, "count" to formatInteger(track.plays, locale)), "period" to periodLower)
    } else {
        strings.t("recap.story.topTrackSubMinutes", "minutes" to formatMinutesText(minutesFromMs(track.listenedMs), locale, strings), "period" to periodLower)
    }
    val artShape = RoundedCornerShape(24.dp)

    Column(
        modifier = Modifier.fillMaxSize().padding(start = 22.dp, end = 22.dp, top = 8.dp, bottom = 18.dp),
        verticalArrangement = Arrangement.SpaceBetween,
    ) {
        StoryHead(strings.t("recap.story.topTrackTitle"), sub, pal)

        Box(
            modifier = Modifier
                .fillMaxWidth()
                .weight(1f),
            contentAlignment = Alignment.Center,
        ) {
            Box(
                modifier = Modifier
                    .size(248.dp)
                    .shadow(24.dp, artShape)
                    .clip(artShape)
                    .border(2.5.dp, Color(pal.accent), artShape),
            ) {
                if (!reducedMotion && song != null && !track.album.isNullOrBlank()) {
                    MotionArtwork(
                        artist = song.motionArtist(),
                        album = track.album,
                        fallback = track.artwork,
                        playing = !paused,
                        modifier = Modifier.fillMaxSize(),
                        shape = artShape,
                    )
                } else {
                    Cover(track.artwork, Modifier.fillMaxSize(), 512, Color(pal.surfaceRaised))
                }
            }
        }

        Column(
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(20.dp))
                .background(Color(0xBD0A0E16))
                .border(1.5.dp, Color(0x3DFFFFFF), RoundedCornerShape(20.dp))
                .padding(horizontal = 18.dp, vertical = 16.dp),
            verticalArrangement = Arrangement.spacedBy(5.dp),
        ) {
            Text(
                text = track.title,
                color = Color.White,
                style = MaterialTheme.typography.headlineSmall.copy(
                    fontSize = 25.sp,
                    fontWeight = FontWeight.ExtraBold,
                    lineHeight = 28.sp,
                ),
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                text = track.artist,
                color = Color(pal.accent),
                style = MaterialTheme.typography.titleMedium.copy(fontSize = 17.sp, fontWeight = FontWeight.Bold),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Spacer(Modifier.height(4.dp))
            Box(Modifier.fillMaxWidth().height(1.dp).background(Color(pal.hairline)))
            Spacer(Modifier.height(4.dp))
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = track.album?.let { strings.t("recap.meta.albumPrefix", "album" to it) } ?: strings.t("recap.meta.singleLabel"),
                    color = Color(pal.textMuted),
                    style = MaterialTheme.typography.bodyMedium.copy(fontSize = 15.sp, fontWeight = FontWeight.SemiBold),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                Spacer(Modifier.width(10.dp))
                Text(
                    text = strings.t("recap.meta.minuteShort", "count" to formatMinutes(track.listenedMs, locale)),
                    color = Color.White,
                    style = MaterialTheme.typography.titleMedium.copy(fontSize = 17.sp, fontWeight = FontWeight.ExtraBold),
                )
            }
        }
    }
}

@Composable
private fun SlideTopTracks(summary: RecapSummary, pal: StoryToneHexPalette) {
    val strings = LocalStrings.current
    val locale = strings.locale
    val tracks = summary.top.tracks
    val lead = tracks.firstOrNull() ?: return
    val periodLower = formatPeriodReadySubject(summary.periodId, locale)

    Column(
        modifier = Modifier
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .padding(start = 22.dp, end = 22.dp, top = 8.dp, bottom = 18.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        StoryHead(
            title = strings.t("recap.story.topTracksTitle", "count" to tracks.size),
            subtitle = strings.t("recap.story.topTracksSub", "period" to periodLower),
            pal = pal,
        )

        HeroRankCard(
            title = lead.title,
            subtitle = lead.artist,
            metric = "${strings.t("recap.meta.minuteShort", "count" to formatMinutes(lead.listenedMs, locale))} · ${strings.t("recap.meta.playShort", "count" to formatInteger(lead.plays, locale))}",
            artwork = lead.artwork,
            pal = pal,
            darkOverlay = true,
            isArtist = false,
            vinylDisc = false,
        )

        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            tracks.drop(1).take(4).forEachIndexed { idx, track ->
                RankedRowCard(
                    rank = idx + 2,
                    title = track.title,
                    subtitle = track.artist,
                    primaryVal = strings.t("recap.meta.minuteShort", "count" to formatMinutes(track.listenedMs, locale)),
                    secondaryVal = strings.t("recap.meta.playShort", "count" to formatInteger(track.plays, locale)),
                    artwork = track.artwork,
                    pal = pal,
                    darkOverlay = true,
                    circle = false,
                )
            }
        }
    }
}

@Composable
private fun SlideTopArtists(summary: RecapSummary, pal: StoryToneHexPalette, artistPortraits: Map<String, String>) {
    val strings = LocalStrings.current
    val locale = strings.locale
    val artists = summary.top.artists
    val lead = artists.firstOrNull() ?: return

    Column(
        modifier = Modifier
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .padding(start = 22.dp, end = 22.dp, top = 8.dp, bottom = 18.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        StoryHead(
            title = strings.t("recap.story.topArtistsTitleYear"),
            subtitle = strings.t("recap.story.topArtistsSub", "total" to formatInteger(summary.totals.distinctArtists, locale), "count" to artists.size),
            pal = pal,
        )

        HeroRankCard(
            title = lead.name,
            subtitle = null,
            metric = "${strings.t("recap.meta.minuteShort", "count" to formatMinutes(lead.listenedMs, locale))} · ${strings.t("recap.meta.playShort", "count" to formatInteger(lead.plays, locale))}",
            artwork = artistPortraits[lead.name],
            pal = pal,
            darkOverlay = false,
            isArtist = true,
            vinylDisc = false,
            fallbackInitial = lead.name,
        )

        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            artists.drop(1).take(4).forEachIndexed { idx, artist ->
                RankedRowCard(
                    rank = idx + 2,
                    title = artist.name,
                    subtitle = strings.t("recap.meta.playShort", "count" to formatInteger(artist.plays, locale)),
                    primaryVal = strings.t("recap.meta.minuteShort", "count" to formatMinutes(artist.listenedMs, locale)),
                    secondaryVal = null,
                    artwork = artistPortraits[artist.name],
                    pal = pal,
                    darkOverlay = false,
                    circle = true,
                    fallbackInitial = artist.name,
                )
            }
        }
    }
}

@Composable
private fun SlideTopAlbums(summary: RecapSummary, pal: StoryToneHexPalette) {
    val strings = LocalStrings.current
    val locale = strings.locale
    val albums = summary.top.albums
    val lead = albums.firstOrNull() ?: return

    Column(
        modifier = Modifier
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .padding(start = 22.dp, end = 22.dp, top = 8.dp, bottom = 18.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        StoryHead(
            title = strings.t("recap.story.topAlbumsTitle"),
            subtitle = strings.t("recap.story.topAlbumsSub"),
            pal = pal,
        )

        HeroRankCard(
            title = lead.name,
            subtitle = lead.subtitle,
            metric = "${strings.t("recap.meta.minuteShort", "count" to formatMinutes(lead.listenedMs, locale))} · ${strings.t("recap.meta.playShort", "count" to formatInteger(lead.plays, locale))}",
            artwork = lead.artwork,
            pal = pal,
            darkOverlay = false,
            isArtist = false,
            vinylDisc = true,
        )

        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            albums.drop(1).take(4).forEachIndexed { idx, album ->
                RankedRowCard(
                    rank = idx + 2,
                    title = album.name,
                    subtitle = album.subtitle,
                    primaryVal = strings.t("recap.meta.minuteShort", "count" to formatMinutes(album.listenedMs, locale)),
                    secondaryVal = strings.t("recap.meta.playShort", "count" to formatInteger(album.plays, locale)),
                    artwork = album.artwork,
                    pal = pal,
                    darkOverlay = false,
                    circle = false,
                )
            }
        }
    }
}

@Composable
private fun HeroRankCard(
    title: String,
    subtitle: String?,
    metric: String,
    artwork: String?,
    pal: StoryToneHexPalette,
    darkOverlay: Boolean,
    isArtist: Boolean,
    vinylDisc: Boolean,
    fallbackInitial: String? = null,
) {
    val strings = LocalStrings.current
    val bg = if (darkOverlay) Color(0xC7080C16) else Color(pal.surfaceRaised)
    val accent = Color(pal.accent)
    val shape = RoundedCornerShape(22.dp)

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .shadow(18.dp, shape)
            .clip(shape)
            .background(bg)
            .border(2.dp, accent, shape)
            .padding(14.dp),
        horizontalArrangement = Arrangement.spacedBy(14.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (vinylDisc) {
            Box(modifier = Modifier.width(112.dp).height(92.dp)) {
                Box(
                    modifier = Modifier
                        .align(Alignment.CenterEnd)
                        .size(84.dp)
                        .clip(CircleShape)
                        .background(
                            Brush.radialGradient(
                                0.0f to accent,
                                0.28f to accent,
                                0.30f to Color(0xFF120910),
                                0.62f to Color(0xFF3B1C2A),
                                1.0f to Color(0xFF140A10),
                            )
                        )
                        .border(1.5.dp, Color(pal.border), CircleShape),
                )
                Box(
                    modifier = Modifier
                        .size(92.dp)
                        .clip(RoundedCornerShape(12.dp))
                        .border(2.dp, accent, RoundedCornerShape(12.dp)),
                ) {
                    RecapMediaBox(artwork, null, Color(pal.bgTop), Color(pal.bgOrb), Color(pal.surfaceRaised), accent, 256, Modifier.fillMaxSize())
                }
            }
        } else {
            val artShape = if (isArtist) CircleShape else RoundedCornerShape(14.dp)
            val artSize = if (isArtist) 96.dp else 92.dp
            Box(
                modifier = Modifier
                    .size(artSize)
                    .clip(artShape)
                    .border(if (isArtist) 3.dp else 2.dp, accent, artShape),
            ) {
                RecapMediaBox(artwork, fallbackInitial, Color(pal.bgTop), Color(pal.bgOrb), Color(pal.surfaceRaised), accent, 256, Modifier.fillMaxSize())
            }
        }

        Column(
            modifier = Modifier.weight(1f),
            verticalArrangement = Arrangement.spacedBy(3.dp),
        ) {
            Box(
                modifier = Modifier
                    .clip(CircleShape)
                    .background(accent)
                    .padding(horizontal = 11.dp, vertical = 3.dp),
            ) {
                Text(
                    text = strings.t("recap.meta.rankBadge", "rank" to 1),
                    color = Color(pal.onAccent),
                    style = MaterialTheme.typography.labelMedium.copy(fontSize = 13.5.sp, fontWeight = FontWeight.ExtraBold),
                )
            }
            Text(
                text = title,
                color = Color.White,
                style = MaterialTheme.typography.titleLarge.copy(
                    fontSize = 21.sp,
                    fontWeight = FontWeight.ExtraBold,
                    lineHeight = 24.sp,
                ),
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
            if (!subtitle.isNullOrBlank()) {
                Text(
                    text = subtitle,
                    color = Color(pal.textMuted),
                    style = MaterialTheme.typography.bodyMedium.copy(fontSize = 14.5.sp, fontWeight = FontWeight.SemiBold),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            Text(
                text = metric,
                color = accent,
                style = MaterialTheme.typography.bodyMedium.copy(fontSize = 14.5.sp, fontWeight = FontWeight.Bold),
                maxLines = 1,
            )
        }
    }
}

@Composable
private fun RankedRowCard(
    rank: Int,
    title: String,
    subtitle: String,
    primaryVal: String,
    secondaryVal: String?,
    artwork: String?,
    pal: StoryToneHexPalette,
    darkOverlay: Boolean,
    circle: Boolean,
    fallbackInitial: String? = null,
    highlightFirst: Boolean = false,
) {
    val bg = when {
        darkOverlay -> Color(0xC2080C16)
        highlightFirst -> Color(pal.surfaceRaised)
        else -> Color(pal.surface)
    }
    val border = when {
        highlightFirst -> Color(pal.accent)
        darkOverlay -> Color(0x3DFFFFFF)
        else -> Color(pal.border)
    }
    val shape = RoundedCornerShape(15.dp)
    val artShape = if (circle) CircleShape else RoundedCornerShape(9.dp)

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(bg)
            .border(if (highlightFirst) 2.dp else 1.5.dp, border, shape)
            .padding(horizontal = 12.dp, vertical = 9.dp),
        horizontalArrangement = Arrangement.spacedBy(10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            text = rank.toString(),
            color = Color(pal.accent),
            style = MaterialTheme.typography.titleMedium.copy(fontSize = 18.sp, fontWeight = FontWeight.ExtraBold),
            textAlign = TextAlign.Center,
            modifier = Modifier.width(22.dp),
        )
        Box(
            modifier = Modifier
                .size(48.dp)
                .clip(artShape)
                .border(1.5.dp, Color(pal.border), artShape),
        ) {
            RecapMediaBox(artwork, fallbackInitial, Color(pal.bgTop), Color(pal.bgOrb), Color(pal.surfaceRaised), Color(pal.accent), 128, Modifier.fillMaxSize())
        }
        Column(
            modifier = Modifier.weight(1f),
            verticalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            Text(
                text = title,
                color = Color.White,
                style = MaterialTheme.typography.titleSmall.copy(
                    fontSize = 15.5.sp,
                    fontWeight = FontWeight.Bold,
                    lineHeight = 19.sp,
                ),
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
            if (subtitle.isNotBlank()) {
                Text(
                    text = subtitle,
                    color = Color(pal.textMuted),
                    style = MaterialTheme.typography.bodySmall.copy(fontSize = 14.sp),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        Column(horizontalAlignment = Alignment.End) {
            Text(
                text = primaryVal,
                color = Color.White,
                style = MaterialTheme.typography.titleSmall.copy(fontSize = 15.sp, fontWeight = FontWeight.ExtraBold),
                maxLines = 1,
            )
            if (!secondaryVal.isNullOrBlank()) {
                Text(
                    text = secondaryVal,
                    color = Color(pal.accent),
                    style = MaterialTheme.typography.bodySmall.copy(fontSize = 13.5.sp, fontWeight = FontWeight.SemiBold),
                    maxLines = 1,
                )
            }
        }
    }
}

@Composable
private fun SlideTopGenres(summary: RecapSummary, pal: StoryToneHexPalette, reducedMotion: Boolean) {
    val strings = LocalStrings.current
    val locale = strings.locale
    val genres = summary.top.genres.take(5)
    val topGenre = genres.firstOrNull() ?: return
    val sumMs = genres.sumOf { it.listenedMs }.coerceAtLeast(1L)
    val maxMs = genres.maxOfOrNull { it.listenedMs }?.coerceAtLeast(1L) ?: 1L
    val pct = ((topGenre.listenedMs.toDouble() / sumMs) * 100.0).roundToInt()

    val fillAnim = remember(summary.periodId, reducedMotion) { Animatable(if (reducedMotion) 1f else 0f) }
    LaunchedEffect(summary.periodId, reducedMotion) {
        if (reducedMotion) fillAnim.snapTo(1f)
        else {
            fillAnim.snapTo(0f)
            fillAnim.animateTo(1f, tween(680, easing = FastOutSlowInEasing))
        }
    }

    Column(
        modifier = Modifier.fillMaxSize().padding(start = 22.dp, end = 22.dp, top = 8.dp, bottom = 18.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        StoryHead(
            title = strings.t("recap.story.topGenresTitle", "genre" to topGenre.name),
            subtitle = strings.t("recap.story.topGenresSub", "pct" to pct),
            pal = pal,
        )

        Column(
            modifier = Modifier
                .weight(1f)
                .fillMaxWidth()
                .clip(RoundedCornerShape(22.dp))
                .background(Color(pal.surface))
                .border(1.5.dp, Color(pal.border), RoundedCornerShape(22.dp))
                .padding(16.dp),
            verticalArrangement = Arrangement.SpaceEvenly,
        ) {
            genres.forEachIndexed { idx, genre ->
                val isFirst = idx == 0
                val fraction = (genre.listenedMs.toFloat() / maxMs.toFloat()).coerceIn(0.04f, 1f) * fillAnim.value
                Column(verticalArrangement = Arrangement.spacedBy(7.dp)) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(
                            text = "${idx + 1}. ${genre.name}",
                            color = if (isFirst) Color(pal.accent) else Color.White,
                            style = MaterialTheme.typography.titleMedium.copy(
                                fontSize = if (isFirst) 20.sp else 17.sp,
                                fontWeight = FontWeight.ExtraBold,
                            ),
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f),
                        )
                        Spacer(Modifier.width(8.dp))
                        Text(
                            text = strings.t("recap.meta.minuteShort", "count" to formatMinutes(genre.listenedMs, locale)),
                            color = Color(pal.textMuted),
                            style = MaterialTheme.typography.bodyMedium.copy(fontSize = 15.sp, fontWeight = FontWeight.Bold),
                        )
                    }
                    Box(
                        modifier = Modifier
                            .fillMaxWidth()
                            .height(if (isFirst) 19.dp else 14.dp)
                            .clip(CircleShape)
                            .background(Color(pal.bgBot))
                            .border(1.5.dp, Color(pal.border), CircleShape),
                    ) {
                        Box(
                            modifier = Modifier
                                .fillMaxHeight()
                                .fillMaxWidth(fraction.coerceAtLeast(0.04f))
                                .clip(CircleShape)
                                .background(if (isFirst) Color(pal.accent) else Color(pal.accentAlt)),
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun SlideHourFallback(summary: RecapSummary, pal: StoryToneHexPalette) {
    // Omitted in on-device Room summaries (favoriteHour == null), kept as clean fallback if ever supplied.
    SlideWeekday(summary, pal, reducedMotion = true)
}

@Composable
private fun SlideWeekday(summary: RecapSummary, pal: StoryToneHexPalette, reducedMotion: Boolean) {
    val strings = LocalStrings.current
    val locale = strings.locale
    val favDay = summary.habits.favoriteWeekday ?: 0
    val weekdayMins = summary.habits.weekdays.map(::minutesFromMs)
    val maxMins = weekdayMins.maxOrNull()?.coerceAtLeast(1) ?: 1
    val secondDay = summary.habits.weekdays.mapIndexed { idx, ms -> idx to ms }
        .sortedByDescending { it.second }
        .getOrNull(1)
        ?.takeIf { it.second > 0L }

    val sub = if (secondDay != null) {
        strings.t(
            "recap.story.weekdaySub",
            "minutes" to formatMinutesText(weekdayMins.getOrElse(favDay) { 0 }, locale, strings),
            "weekday" to strings.t("recap.weekdays.full$favDay"),
            "second" to strings.t("recap.weekdays.full${secondDay.first}"),
        )
    } else {
        strings.t(
            "recap.story.weekdaySubSingle",
            "minutes" to formatMinutesText(weekdayMins.getOrElse(favDay) { 0 }, locale, strings),
            "weekday" to strings.t("recap.weekdays.full$favDay"),
        )
    }

    val barAnim = remember(summary.periodId, reducedMotion) { Animatable(if (reducedMotion) 1f else 0f) }
    LaunchedEffect(summary.periodId, reducedMotion) {
        if (reducedMotion) barAnim.snapTo(1f)
        else {
            barAnim.snapTo(0f)
            barAnim.animateTo(1f, tween(600, easing = FastOutSlowInEasing))
        }
    }

    Column(
        modifier = Modifier.fillMaxSize().padding(start = 22.dp, end = 22.dp, top = 8.dp, bottom = 18.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        StoryHead(
            title = strings.t("recap.story.weekdayTitle", "weekday" to strings.t("recap.weekdays.plural$favDay")),
            subtitle = sub,
            pal = pal,
        )

        Box(
            modifier = Modifier
                .weight(1f)
                .fillMaxWidth()
                .clip(RoundedCornerShape(22.dp))
                .background(Color(pal.surface))
                .border(1.5.dp, Color(pal.border), RoundedCornerShape(22.dp))
                .padding(horizontal = 12.dp, vertical = 18.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxSize(),
                horizontalArrangement = Arrangement.spacedBy(6.dp),
                verticalAlignment = Alignment.Bottom,
            ) {
                weekdayMins.take(7).forEachIndexed { day, mins ->
                    val isPeak = day == favDay
                    val hFrac = (if (mins > 0) maxOf(0.06f, mins.toFloat() / maxMins.toFloat()) else 0.03f) * barAnim.value
                    Column(
                        modifier = Modifier.weight(1f).fillMaxHeight(),
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.Bottom,
                    ) {
                        Text(
                            text = formatInteger(mins, locale),
                            color = if (isPeak) Color(pal.accent) else Color(pal.textMuted),
                            style = MaterialTheme.typography.labelMedium.copy(
                                fontSize = 13.5.sp,
                                fontWeight = if (isPeak) FontWeight.ExtraBold else FontWeight.Bold,
                            ),
                            maxLines = 1,
                        )
                        Spacer(Modifier.height(7.dp))
                        Box(
                            modifier = Modifier.weight(1f).fillMaxWidth(),
                            contentAlignment = Alignment.BottomCenter,
                        ) {
                            Box(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .fillMaxHeight(hFrac.coerceAtLeast(0.03f))
                                    .clip(RoundedCornerShape(topStart = 10.dp, topEnd = 10.dp, bottomStart = 4.dp, bottomEnd = 4.dp))
                                    .background(if (isPeak) Color(pal.accent) else Color(pal.barMuted)),
                            )
                        }
                        Spacer(Modifier.height(7.dp))
                        Text(
                            text = strings.t("recap.weekdays.short$day"),
                            color = if (isPeak) Color.White else Color(pal.textMuted),
                            style = MaterialTheme.typography.labelMedium.copy(
                                fontSize = 14.sp,
                                fontWeight = if (isPeak) FontWeight.ExtraBold else FontWeight.Bold,
                            ),
                            maxLines = 1,
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun SlideStreak(summary: RecapSummary, pal: StoryToneHexPalette, reducedMotion: Boolean) {
    val strings = LocalStrings.current
    val locale = strings.locale
    val streak = summary.habits.longestStreak
    val biggest = summary.habits.biggestDay
    val streakDays = rememberAnimatedCount(streak?.days ?: 0, reducedMotion, fromOne = true)
    val cal = remember(summary) { streakCalendarMonth(summary) }
    val calTitle = remember(cal, locale, strings) {
        capitalizeFirst(formatPeriodLabel("${cal.year}-${cal.month.toString().padStart(2, '0')}", false, locale, strings), locale)
    }

    Column(
        modifier = Modifier.fillMaxSize().padding(start = 22.dp, end = 22.dp, top = 8.dp, bottom = 18.dp),
        verticalArrangement = Arrangement.SpaceBetween,
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(
                text = strings.tp("recap.meta.day", streakDays, "count" to streakDays),
                color = Color.White,
                style = MaterialTheme.typography.displayMedium.copy(fontSize = 54.sp, fontWeight = FontWeight.Black, lineHeight = 52.sp),
            )
            StoryHead(
                title = strings.t("recap.story.streakTitle"),
                subtitle = streak?.let {
                    val (f, t) = formatStreakSpan(it.from, it.to, locale)
                    strings.t("recap.story.streakSub", "from" to f, "to" to t)
                },
                pal = pal,
            )
        }

        Column(
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(22.dp))
                .background(Color(pal.surface))
                .border(1.5.dp, Color(pal.border), RoundedCornerShape(22.dp))
                .padding(14.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                Text(calTitle, color = Color(pal.textMuted), style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.Bold))
                Text(
                    strings.tp("recap.meta.activeDay", summary.totals.activeDays, "count" to formatInteger(summary.totals.activeDays, locale)),
                    color = Color(pal.textMuted),
                    style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.Bold),
                )
            }
            val rows = (1..cal.count).chunked(7)
            Column(verticalArrangement = Arrangement.spacedBy(5.dp)) {
                rows.forEach { week ->
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(5.dp),
                    ) {
                        for (col in 0 until 7) {
                            val d = week.getOrNull(col)
                            if (d == null) {
                                Spacer(Modifier.weight(1f).height(32.dp))
                            } else {
                                val iso = "${cal.year}-${cal.month.toString().padStart(2, '0')}-${d.toString().padStart(2, '0')}"
                                val inStreak = streak != null && iso >= streak.from && iso <= streak.to
                                val isBiggest = biggest?.day == iso
                                Box(
                                    modifier = Modifier
                                        .weight(1f)
                                        .height(32.dp)
                                        .clip(RoundedCornerShape(8.dp))
                                        .background(if (inStreak) Color(pal.accent) else Color(0x14FFFFFF))
                                        .border(
                                            width = if (isBiggest) 2.dp else 1.dp,
                                            color = if (isBiggest) Color.White else if (inStreak) Color(pal.accent) else Color(0x24FFFFFF),
                                            shape = RoundedCornerShape(8.dp),
                                        ),
                                    contentAlignment = Alignment.Center,
                                ) {
                                    Text(
                                        text = d.toString(),
                                        color = if (inStreak) Color(pal.onAccent) else Color(pal.textMuted),
                                        style = MaterialTheme.typography.labelMedium.copy(
                                            fontSize = 13.5.sp,
                                            fontWeight = if (inStreak) FontWeight.ExtraBold else FontWeight.Bold,
                                        ),
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }

        if (biggest != null) {
            val weekdayIdx = app.openfy.android.recap.weekdayOf(biggest.day)
            val weekdayName = capitalizeFirst(strings.t("recap.weekdays.full$weekdayIdx"), locale)
            val biggestInStreak = streak != null && biggest.day >= streak.from && biggest.day <= streak.to
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(18.dp))
                    .background(Color(pal.surfaceRaised))
                    .border(2.dp, Color(pal.accent), RoundedCornerShape(18.dp))
                    .padding(horizontal = 16.dp, vertical = 14.dp),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(
                        text = strings.t("recap.story.streakBiggestTitle", "date" to formatDayMonth(biggest.day, locale)),
                        color = Color.White,
                        style = MaterialTheme.typography.titleSmall.copy(fontSize = 15.5.sp, fontWeight = FontWeight.ExtraBold),
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Text(
                        text = strings.t(
                            if (biggestInStreak) "recap.story.streakBiggestSubInStreak" else "recap.story.streakBiggestSub",
                            "weekday" to weekdayName,
                        ),
                        color = Color(pal.textMuted),
                        style = MaterialTheme.typography.bodySmall.copy(fontSize = 14.sp),
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                Spacer(Modifier.width(12.dp))
                Text(
                    text = strings.t("recap.meta.minuteShort", "count" to formatMinutes(biggest.listenedMs, locale)),
                    color = Color(pal.accent),
                    style = MaterialTheme.typography.titleLarge.copy(fontSize = 22.sp, fontWeight = FontWeight.ExtraBold),
                )
            }
        }
    }
}

@Composable
private fun SlideDiscoveries(summary: RecapSummary, pal: StoryToneHexPalette, reducedMotion: Boolean) {
    val strings = LocalStrings.current
    val locale = strings.locale
    val periodLower = formatPeriodReadySubject(summary.periodId, locale)
    val newTracks = rememberAnimatedCount(summary.discoveries.newTracks, reducedMotion)
    val newArtists = rememberAnimatedCount(summary.discoveries.newArtists, reducedMotion)

    Column(
        modifier = Modifier
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .padding(start = 22.dp, end = 22.dp, top = 8.dp, bottom = 18.dp),
        verticalArrangement = Arrangement.SpaceBetween,
    ) {
        StoryHead(
            title = strings.t("recap.story.discoveriesTitle"),
            subtitle = strings.t("recap.story.discoveriesSub", "period" to periodLower),
            pal = pal,
        )

        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            listOf(
                formatInteger(newTracks, locale) to strings.t("recap.story.discoveriesNewSongs"),
                formatInteger(newArtists, locale) to strings.t("recap.story.discoveriesNewArtists"),
            ).forEach { (num, label) ->
                Column(
                    modifier = Modifier
                        .weight(1f)
                        .clip(RoundedCornerShape(20.dp))
                        .background(Color(pal.surfaceRaised))
                        .border(1.5.dp, Color(pal.border), RoundedCornerShape(20.dp))
                        .padding(horizontal = 14.dp, vertical = 16.dp),
                    verticalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    Text(
                        text = num,
                        color = Color(pal.accent),
                        style = MaterialTheme.typography.displayMedium.copy(fontSize = 48.sp, fontWeight = FontWeight.Black),
                    )
                    Text(
                        text = label,
                        color = Color(pal.textMuted),
                        style = MaterialTheme.typography.bodyMedium.copy(fontSize = 14.5.sp, fontWeight = FontWeight.SemiBold),
                    )
                }
            }
        }

        if (summary.discoveries.topNew.isNotEmpty()) {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(
                    text = strings.t("recap.story.discoveriesTopHeading", "count" to summary.discoveries.topNew.size),
                    color = Color.White,
                    style = MaterialTheme.typography.titleSmall.copy(fontSize = 15.5.sp, fontWeight = FontWeight.Bold),
                )
                summary.discoveries.topNew.take(3).forEachIndexed { idx, track ->
                    RankedRowCard(
                        rank = idx + 1,
                        title = track.title,
                        subtitle = track.artist,
                        primaryVal = strings.t("recap.meta.minuteShort", "count" to formatMinutes(track.listenedMs, locale)),
                        secondaryVal = strings.t("recap.meta.playShort", "count" to formatInteger(track.plays, locale)),
                        artwork = track.artwork,
                        pal = pal,
                        darkOverlay = false,
                        circle = false,
                        highlightFirst = idx == 0,
                    )
                }
            }
        }
    }
}

@Composable
private fun SlideSummary(
    summary: RecapSummary,
    pal: StoryToneHexPalette,
    sharing: Boolean,
    onShare: () -> Unit,
    onDone: () -> Unit,
) {
    val strings = LocalStrings.current
    val locale = strings.locale
    val periodLabel = formatPeriodLabel(summary.periodId, summary.partial, locale, strings)
    val periodLower = formatPeriodReadySubject(summary.periodId, locale)
    val covers = remember(summary) { collectCoverUrls(summary, 128, 4) }
    val topTrack = summary.top.tracks.firstOrNull()
    val topArtist = summary.top.artists.firstOrNull()
    val topGenre = summary.top.genres.firstOrNull()
    val topAlbum = summary.top.albums.firstOrNull()
    val favWeekday = summary.habits.favoriteWeekday?.let { capitalizeFirst(strings.t("recap.weekdays.full$it"), locale) } ?: "—"
    val streakDays = summary.habits.longestStreak?.days ?: 0

    Column(
        modifier = Modifier
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .padding(start = 22.dp, end = 22.dp, top = 8.dp, bottom = 18.dp),
        verticalArrangement = Arrangement.SpaceBetween,
    ) {
        StoryHead(
            title = strings.t("recap.story.summaryTitle", "period" to periodLower),
            subtitle = strings.t("recap.story.summarySub"),
            pal = pal,
        )

        Spacer(Modifier.height(10.dp))

        Column(
            modifier = Modifier
                .fillMaxWidth()
                .weight(1f, fill = false)
                .shadow(22.dp, RoundedCornerShape(24.dp))
                .clip(RoundedCornerShape(24.dp))
                .background(
                    Brush.linearGradient(
                        listOf(Color(0xFF144E4B), Color(0xFF0C2A30), Color(0xFF281956)),
                    )
                )
                .border(2.dp, Color(pal.border), RoundedCornerShape(24.dp))
                .padding(18.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(
                        text = formatMinutes(summary.totals.listenedMs, locale),
                        color = Color.White,
                        style = MaterialTheme.typography.displayMedium.copy(fontSize = 46.sp, fontWeight = FontWeight.Black, lineHeight = 44.sp),
                    )
                    Text(
                        text = strings.t("recap.sections.minutesListened"),
                        color = Color(pal.accent),
                        style = MaterialTheme.typography.bodyMedium.copy(fontSize = 15.sp, fontWeight = FontWeight.Bold),
                    )
                }

                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    repeat(2) { r ->
                        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            repeat(2) { c ->
                                val src = covers.getOrNull(r * 2 + c) ?: covers.firstOrNull()
                                Box(
                                    modifier = Modifier
                                        .size(56.dp)
                                        .clip(RoundedCornerShape(10.dp))
                                        .border(1.5.dp, Color(0x40FFFFFF), RoundedCornerShape(10.dp)),
                                ) {
                                    RecapMediaBox(src, null, Color(pal.bgTop), Color(pal.bgOrb), Color(pal.surfaceRaised), Color(pal.accent), 128, Modifier.fillMaxSize())
                                }
                            }
                        }
                    }
                }
            }

            Box(Modifier.fillMaxWidth().height(1.5.dp).background(Color(pal.hairline)))

            val kvPairs = listOf(
                strings.t("recap.story.summaryTopTrack") to (topTrack?.title ?: "—"),
                strings.t("recap.story.summaryTopArtist") to (topArtist?.name ?: "—"),
                (if (topGenre != null) strings.t("recap.story.summaryTopGenre") else strings.t("recap.story.summaryTopAlbum")) to (topGenre?.name ?: topAlbum?.name ?: "—"),
                strings.t("recap.story.summaryFavDay") to favWeekday,
                strings.t("recap.story.summaryStreak") to strings.tp("recap.meta.day", streakDays, "count" to streakDays),
                strings.t("recap.story.summaryNewTracks") to formatInteger(summary.discoveries.newTracks, locale),
            )
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                kvPairs.chunked(2).forEach { rowPairs ->
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        rowPairs.forEach { (label, valText) ->
                            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                Text(
                                    text = label,
                                    color = Color(pal.textMuted),
                                    style = MaterialTheme.typography.bodySmall.copy(fontSize = 13.5.sp, fontWeight = FontWeight.SemiBold),
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                Text(
                                    text = valText,
                                    color = Color.White,
                                    style = MaterialTheme.typography.titleSmall.copy(fontSize = 15.5.sp, fontWeight = FontWeight.ExtraBold),
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                        }
                    }
                }
            }

            Box(Modifier.fillMaxWidth().height(1.5.dp).background(Color(pal.hairline)))
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                Text("Openfy", color = Color.White, style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.Bold))
                Text(periodLabel, color = Color(pal.textMuted), style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.Bold))
            }
        }

        Spacer(Modifier.height(12.dp))

        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Button(
                onClick = onShare,
                enabled = !sharing,
                modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp),
                shape = CircleShape,
                colors = ButtonDefaults.buttonColors(
                    containerColor = Color(pal.accent),
                    contentColor = Color(pal.onAccent),
                ),
                contentPadding = PaddingValues(horizontal = 22.dp, vertical = 12.dp),
            ) {
                Text(
                    text = if (sharing) strings.t("recap.actions.preparingImage") else strings.t("recap.actions.share"),
                    style = MaterialTheme.typography.titleSmall.copy(fontSize = 15.5.sp, fontWeight = FontWeight.ExtraBold),
                )
            }
            OutlinedButton(
                onClick = onDone,
                modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp),
                shape = CircleShape,
                border = androidx.compose.foundation.BorderStroke(2.dp, Color(pal.border)),
                colors = ButtonDefaults.outlinedButtonColors(
                    containerColor = Color(pal.surfaceRaised),
                    contentColor = Color.White,
                ),
                contentPadding = PaddingValues(horizontal = 22.dp, vertical = 12.dp),
            ) {
                Text(
                    text = strings.t("recap.actions.done"),
                    style = MaterialTheme.typography.titleSmall.copy(fontSize = 15.5.sp, fontWeight = FontWeight.ExtraBold),
                )
            }
        }
    }
}

private fun hexToComposeColor(hex: String): Color {
    val clean = hex.trim().removePrefix("#")
    val rgb = clean.toLongOrNull(16) ?: 0x166B5BL
    return Color((0xFF000000L or rgb).toInt())
}
