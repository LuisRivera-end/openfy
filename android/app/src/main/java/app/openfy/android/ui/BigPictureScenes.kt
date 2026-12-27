package app.openfy.android.ui

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas as AndroidCanvas
import android.graphics.Paint
import android.graphics.RuntimeShader
import android.os.Build
import androidx.annotation.RequiresApi
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathFillType
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.vector.PathParser
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.layout
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTag
import androidx.compose.ui.text.PlatformTextStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.em
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import app.openfy.android.R
import app.openfy.android.lyrics.BIG_PICTURE_SCENES
import app.openfy.android.lyrics.KineticWord
import app.openfy.android.lyrics.LyricIcon
import app.openfy.android.lyrics.LyricsLine
import app.openfy.android.lyrics.SCENES
import app.openfy.android.lyrics.SceneName
import app.openfy.android.lyrics.SceneSection
import app.openfy.android.lyrics.WordStyle
import app.openfy.android.lyrics.kineticStack
import app.openfy.android.lyrics.kineticWords
import app.openfy.android.lyrics.sceneAt
import app.openfy.android.lyrics.sceneSections
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.float
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cbrt
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.hypot
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sin

// ── Palette & cover tint (twin of app/lib/scenes-palette.ts) ──

internal data class SceneRgb(val r: Float, val g: Float, val b: Float) {
    fun toColor(alpha: Float = 1f): Color = Color(
        red = r.coerceIn(0f, 1f),
        green = g.coerceIn(0f, 1f),
        blue = b.coerceIn(0f, 1f),
        alpha = alpha.coerceIn(0f, 1f)
    )
}

internal data class ScenesPalette(
    val tint: SceneRgb,
    val accent: SceneRgb,
    val vignette: SceneRgb
)

private data class VideoSceneColors(val accent: SceneRgb, val vignette: SceneRgb)

private val sceneHexRegex = Regex("^#?([0-9a-f]{6})$", RegexOption.IGNORE_CASE)

internal fun parseSceneHex(value: String): SceneRgb? {
    val hex = sceneHexRegex.matchEntire(value.trim())?.groupValues?.get(1) ?: return null
    val rgb = hex.toInt(16)
    return SceneRgb(
        ((rgb ushr 16) and 0xFF) / 255f,
        ((rgb ushr 8) and 0xFF) / 255f,
        (rgb and 0xFF) / 255f
    )
}

private val VideoColors: Map<SceneName, VideoSceneColors> = mapOf(
    SceneName.Aurora to VideoSceneColors(parseSceneHex("#c8fa7a")!!, parseSceneHex("#38ae80")!!),
    SceneName.Relief to VideoSceneColors(parseSceneHex("#f6a9ed")!!, parseSceneHex("#e026d6")!!),
    SceneName.Contours to VideoSceneColors(parseSceneHex("#89edf7")!!, parseSceneHex("#454548")!!)
)

internal val ScenesBoxInk = Color(0xFF09080E)
internal val ScenesVoid = Color(0xFF050508)
internal val ScenesBoxInset = 14.dp
private val ScenesPlainInk = Color(0xFFF6F7FB)
// Raised to 90% alpha (matching app/assets/main.css) so small ~15 dp neighbors pass WCAG AA 4.5:1 over the 0.36 scrim ceiling.
private val ScenesNeighborInk = Color(0xFFEAF3F7).copy(alpha = 0.90f)
private val ScenesEase = CubicBezierEasing(0.22f, 1f, 0.36f, 1f)

internal val ScenesFontFamily by lazy {
    FontFamily(Font(R.font.nunito_black, FontWeight.Black))
}

private fun srgbChannelToLinear(srgb: Double): Double =
    if (srgb <= 0.04045) srgb / 12.92 else ((srgb + 0.055) / 1.055).pow(2.4)

/** OKLCH chroma is the length of the OKLab a/b vector, measured before grading or lifting. */
internal fun oklchChroma(rgb: SceneRgb): Double {
    val r = srgbChannelToLinear(rgb.r.toDouble())
    val g = srgbChannelToLinear(rgb.g.toDouble())
    val b = srgbChannelToLinear(rgb.b.toDouble())
    val l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
    val m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
    val s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
    val a = 1.9779984951 * l - 2.428592205 * m + 0.4505937099 * s
    val bLab = 0.0259040371 * l + 0.7827717662 * m - 0.808675766 * s
    return hypot(a, bLab)
}

internal fun relativeLuminance(rgb: SceneRgb): Double = ambientLuma(
    srgbChannelToLinear(rgb.r.toDouble()),
    srgbChannelToLinear(rgb.g.toDouble()),
    srgbChannelToLinear(rgb.b.toDouble())
)

private val BoxInkLuminance = relativeLuminance(parseSceneHex("#09080e")!!)

internal fun contrastRatio(a: SceneRgb, b: SceneRgb): Double {
    val la = relativeLuminance(a)
    val lb = relativeLuminance(b)
    return (maxOf(la, lb) + 0.05) / (minOf(la, lb) + 0.05)
}

internal fun resolveScenesPalette(scene: SceneName, cover: SceneRgb?): ScenesPalette {
    val video = VideoColors.getValue(scene)
    val tint = cover ?: video.vignette
    val vignette = if (cover != null) {
        val graded = gradeAmbient(cover.r.toDouble(), cover.g.toDouble(), cover.b.toDouble())
        SceneRgb(graded[0].toFloat(), graded[1].toFloat(), graded[2].toFloat())
    } else tint
    var accent = if (cover != null && oklchChroma(cover) >= 0.08) vignette else video.accent
    // Lift until bright enough to read over the scene and back dark box ink with > 13:1 contrast (>= 7:1 required).
    var guard = 0
    while ((relativeLuminance(accent) + 0.05) / (BoxInkLuminance + 0.05) < 13.0 && guard++ < 64) {
        accent = SceneRgb(
            (accent.r + (1f - accent.r) * 0.14f),
            (accent.g + (1f - accent.g) * 0.14f),
            (accent.b + (1f - accent.b) * 0.14f)
        )
    }
    return ScenesPalette(tint = tint, accent = accent, vignette = vignette)
}

private class TintBucket {
    var score = 0.0
    var count = 0
    var sumR = 0L
    var sumG = 0L
    var sumB = 0L
}

/** Saturation-weighted histogram keeping dark cover borders out of the tint (twin of sampleScenesTint). */
internal fun sampleScenesTint(bitmap: Bitmap): SceneRgb? {
    val size = AMBIENT.textureSize
    val scaled = Bitmap.createScaledBitmap(bitmap, size, size, true)
    val pixels = IntArray(size * size)
    try {
        scaled.getPixels(pixels, 0, size, 0, 0, size, size)
    } finally {
        if (scaled !== bitmap) scaled.recycle()
    }
    val buckets = arrayOfNulls<TintBucket>(4096)
    val rgba = IntArray(pixels.size * 4)
    for (i in pixels.indices) {
        val p = pixels[i]
        val a = (p ushr 24) and 0xFF
        val r = (p ushr 16) and 0xFF
        val g = (p ushr 8) and 0xFF
        val b = p and 0xFF
        val offset = i * 4
        rgba[offset] = r
        rgba[offset + 1] = g
        rgba[offset + 2] = b
        rgba[offset + 3] = a
        if (a < 128) continue
        if (ambientLuma(r.toDouble(), g.toDouble(), b.toDouble()) < 0.14 * 255.0) continue
        val saturation = (maxOf(r, g, b) - minOf(r, g, b)) / 255.0
        val key = (r ushr 4) * 256 + (g ushr 4) * 16 + (b ushr 4)
        val bucket = buckets[key] ?: TintBucket().also { buckets[key] = it }
        bucket.score += 1.0 + saturation * saturation * 14.0
        bucket.count++
        bucket.sumR += r
        bucket.sumG += g
        bucket.sumB += b
    }
    var best: TintBucket? = null
    for (bucket in buckets) {
        if (bucket != null && (best == null || bucket.score > best.score)) {
            best = bucket
        }
    }
    if (best == null) {
        val darkDominant = albumDominant(rgba, size, size, 4)
        return darkDominant?.let(::parseSceneHex)
    }
    val count = best.count.toDouble()
    return SceneRgb(
        (best.sumR / count / 255.0).toFloat(),
        (best.sumG / count / 255.0).toFloat(),
        (best.sumB / count / 255.0).toFloat()
    )
}

private object ScenesTintCache {
    private val entries = object : LinkedHashMap<String, SceneRgb>(128, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, SceneRgb>?): Boolean = size > 128
    }

    suspend fun read(context: Context, source: String?): SceneRgb? {
        if (source.isNullOrBlank()) return null
        val key = ArtworkUrls.identity(source)
        synchronized(entries) { entries[key] }?.let { return it }
        val url = ArtworkUrls.sized(source, 128) ?: return null
        val candidates = sequenceOf(url, source, ArtworkUrls.fallback(url)).filterNotNull().distinct()
        val bitmap = readArtwork(context, candidates, AMBIENT.textureSize, offline = false) ?: return null
        val tint = withContext(Dispatchers.Default) { sampleScenesTint(bitmap) }
        if (tint != null) synchronized(entries) { entries[key] = tint }
        return tint
    }
}

// ── Word-onset pulse (no audio analyzer, no RECORD_AUDIO permission) ──

internal data class WordPulse(val bass: Float, val mid: Float, val high: Float)

internal val ZeroPulse = WordPulse(0f, 0f, 0f)

/** Derives smooth bass/mid/high impulses from the current word onset in the kinetic contract. */
internal fun wordOnsetPulse(current: KineticWord?, positionSec: Double): WordPulse {
    if (current == null) return ZeroPulse
    val age = (positionSec - current.time).coerceAtLeast(0.0)
    if (age > 1.8) return ZeroPulse
    val emphasis = when (current.style) {
        WordStyle.Plain -> 1.0
        WordStyle.Accent -> 1.25
        WordStyle.Icon -> 1.38
        WordStyle.Box -> 1.45
    }
    val bass = (exp(-age * 4.6) * 0.56 * emphasis).toFloat().coerceIn(0f, 1f)
    val mid = (exp(-age * 3.1) * 0.44 * emphasis).toFloat().coerceIn(0f, 1f)
    val high = (exp(-age * 7.8) * 0.52 * emphasis).toFloat().coerceIn(0f, 1f)
    return WordPulse(bass, mid, high)
}

// ── Shared runtime state bridging background shader and kinetic stack ──

private val StaticSceneTime: Map<SceneName, Float> = mapOf(
    SceneName.Aurora to 11.4f,
    SceneName.Relief to 16.2f,
    SceneName.Contours to 29.8f
)

@Stable
internal class BigPictureScenesState(initialScene: SceneName) {
    var fromScene by mutableIntStateOf(SCENES.indexOf(initialScene))
    var toScene by mutableIntStateOf(SCENES.indexOf(initialScene))
    var mix by mutableFloatStateOf(1f)
    var phase by mutableFloatStateOf(StaticSceneTime.getValue(initialScene))
    var bass by mutableFloatStateOf(0f)
    var mid by mutableFloatStateOf(0f)
    var high by mutableFloatStateOf(0f)
    var fadeMs = BIG_PICTURE_SCENES.sceneFadeMs.toDouble()
    var hasScene = false

    // Normalized lyric scrim ellipse updated from the stack's measured layout.
    var scrimCenterY by mutableFloatStateOf(0.5f)
    var scrimFullRight by mutableFloatStateOf(0f)
    var scrimWordRight by mutableFloatStateOf(0f)
    var scrimRightSmoothed by mutableFloatStateOf(0f)

    fun setScene(scene: SceneName, instant: Boolean) {
        val next = SCENES.indexOf(scene)
        if (instant || !hasScene) {
            fromScene = next
            toScene = next
            fadeMs = BIG_PICTURE_SCENES.sceneFadeMs.toDouble()
            mix = 1f
            phase = StaticSceneTime.getValue(scene)
            hasScene = true
        } else if (toScene != next) {
            // Seeking mid-crossfade transitions from whichever scene dominates the current frame.
            if (fadeMs >= BIG_PICTURE_SCENES.sceneFadeMs / 2.0) fromScene = toScene
            toScene = next
            fadeMs = 0.0
            mix = 0f
        }
    }
}

@Immutable
internal data class ScenesWordWindow(
    val prev: KineticWord?,
    val current: KineticWord?,
    val next: KineticWord?
)

private val EmptyWordWindow = ScenesWordWindow(null, null, null)

@Stable
internal class ScenesControllerState(
    initialLines: List<LyricsLine>?,
    initialWords: List<KineticWord>,
    initialSections: List<SceneSection>,
    initialPositionMs: Long,
    initialPlaying: Boolean,
    initialStaticScene: Boolean,
    initialReducedWords: Boolean
) {
    private var lines by mutableStateOf(initialLines)
    private var words by mutableStateOf(initialWords)
    private var sections by mutableStateOf(initialSections)
    private var playing by mutableStateOf(initialPlaying)
    var staticScene by mutableStateOf(initialStaticScene)
        private set
    var reducedWords by mutableStateOf(initialReducedWords)
        private set

    // Updated in coroutines and read only via derivedStateOf / deferred draw scopes so the host screen never recomposes on ticks.
    var positionMs by mutableLongStateOf(initialPositionMs)
    var sampledTint by mutableStateOf<SceneRgb?>(null)

    internal var lastTrackId: String? = null
    internal var lastStaticScene: Boolean = initialStaticScene

    val animating: Boolean
        get() = playing && !staticScene

    val hasWords: Boolean
        get() = words.isNotEmpty()

    val section: SceneSection by derivedStateOf {
        sceneAt(sections, positionMs / 1000.0)
    }

    val scene: SceneName
        get() = section.scene

    val sectionIndex: Int
        get() = section.index

    val palette: ScenesPalette by derivedStateOf {
        resolveScenesPalette(scene, sampledTint)
    }

    // Excludes per-frame `progress` so the stack recomposes only on actual word transitions.
    val wordWindow: ScenesWordWindow by derivedStateOf {
        val currentWords = words
        if (currentWords.isEmpty()) EmptyWordWindow
        else {
            val s = kineticStack(currentWords, positionMs / 1000.0)
            ScenesWordWindow(prev = s.prev, current = s.current, next = s.next)
        }
    }

    val fullLine: String? by derivedStateOf {
        val current = wordWindow.current ?: return@derivedStateOf null
        lines?.getOrNull(current.line)?.text?.takeIf { it.isNotBlank() }
    }

    val runtime = BigPictureScenesState(sceneAt(initialSections, initialPositionMs / 1000.0).scene)

    fun updateConfig(
        lines: List<LyricsLine>?,
        words: List<KineticWord>,
        sections: List<SceneSection>,
        playing: Boolean,
        staticScene: Boolean,
        reducedWords: Boolean
    ) {
        // Pure snapshot writes (no reads) so calling from rememberBigPictureScenesController never subscribes MobileBigPicture.
        this.lines = lines
        this.words = words
        this.sections = sections
        this.playing = playing
        this.staticScene = staticScene
        this.reducedWords = reducedWords
    }
}

@Composable
internal fun rememberBigPictureScenesController(
    vm: OpenfyViewModel,
    trackId: String,
    artwork: String?,
    lines: List<LyricsLine>?,
    playing: Boolean,
    effects: Boolean
): ScenesControllerState {
    val context = LocalContext.current
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val systemReduced = LocalReducedMotion.current
    val motionUiActive = LocalMotionUiConfig.current.active
    val staticScene = systemReduced || !effects
    val reducedWords = staticScene || !motionUiActive
    val animating = playing && !staticScene

    val words = remember(lines, trackId) {
        if (lines.isNullOrEmpty()) emptyList() else kineticWords(lines, trackId)
    }
    val sections = remember(words, trackId) { sceneSections(words, trackId) }

    val controller = remember {
        ScenesControllerState(
            initialLines = lines,
            initialWords = words,
            initialSections = sections,
            initialPositionMs = vm.livePositionMs(),
            initialPlaying = playing,
            initialStaticScene = staticScene,
            initialReducedWords = reducedWords
        )
    }

    controller.updateConfig(
        lines = lines,
        words = words,
        sections = sections,
        playing = playing,
        staticScene = staticScene,
        reducedWords = reducedWords
    )
    // Applied synchronously during composition once per key change; the returned key only satisfies lint.
    remember(controller, trackId) {
        controller.positionMs = vm.livePositionMs()
        trackId
    }
    remember(controller, artwork) {
        controller.sampledTint = null
        artwork
    }

    // Sync coarse playback position (pause/seek recovery) inside an effect so the host screen never observes position ticks.
    LaunchedEffect(controller, vm, trackId, playing, lifecycle) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            vm.position.collect { basePositionMs ->
                if (!playing) {
                    controller.positionMs = basePositionMs
                } else if (abs(controller.positionMs - basePositionMs) > 500L) {
                    controller.positionMs = vm.livePositionMs()
                }
            }
        }
    }

    // Separate lightweight clock when words are active in static-scene mode (shader loop does not run).
    LaunchedEffect(controller, vm, trackId, playing, words.isNotEmpty(), staticScene, lifecycle) {
        if (!playing || words.isEmpty() || !staticScene) return@LaunchedEffect
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            while (isActive) {
                controller.positionMs = vm.livePositionMs()
                delay(33L)
            }
        }
    }

    LaunchedEffect(controller, artwork, lifecycle) {
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            controller.sampledTint = ScenesTintCache.read(context, artwork)
        }
    }

    // Observe section/scene changes via snapshotFlow so scene switches never invalidate MobileBigPicture.
    LaunchedEffect(controller, trackId, staticScene, animating) {
        val trackChanged = trackId != controller.lastTrackId
        val enteredStatic = staticScene && !controller.lastStaticScene
        controller.lastTrackId = trackId
        controller.lastStaticScene = staticScene
        if (!animating) {
            controller.runtime.bass = 0f
            controller.runtime.mid = 0f
            controller.runtime.high = 0f
        }
        var firstEmission = true
        snapshotFlow { controller.scene }.collect { currentScene ->
            val instant = (firstEmission && (trackChanged || enteredStatic)) || !animating
            firstEmission = false
            controller.runtime.setScene(currentScene, instant)
        }
    }

    // Unified 30 FPS render & live position loop when animating; stops completely when paused or not visible.
    LaunchedEffect(controller, vm, animating, trackId, words, lifecycle) {
        if (!animating) return@LaunchedEffect
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            var lastFrameNanos = 0L
            val runtime = controller.runtime
            while (isActive) {
                withFrameNanos { frameNanos ->
                    if (lastFrameNanos == 0L) {
                        lastFrameNanos = frameNanos
                        if (words.isNotEmpty()) controller.positionMs = vm.livePositionMs()
                        return@withFrameNanos
                    }
                    val deltaNanos = frameNanos - lastFrameNanos
                    if (deltaNanos < AmbientFrameIntervalNs) return@withFrameNanos
                    lastFrameNanos = frameNanos
                    val seconds = (deltaNanos / 1_000_000_000.0).coerceAtMost(0.1)
                    runtime.phase += (seconds * AmbientPhoneMotion).toFloat()
                    if (runtime.fadeMs < BIG_PICTURE_SCENES.sceneFadeMs) {
                        runtime.fadeMs = minOf(BIG_PICTURE_SCENES.sceneFadeMs.toDouble(), runtime.fadeMs + seconds * 1000.0)
                        runtime.mix = (runtime.fadeMs / BIG_PICTURE_SCENES.sceneFadeMs).toFloat().coerceIn(0f, 1f)
                        if (runtime.mix >= 1f) runtime.fromScene = runtime.toScene
                    }
                    val pulse = if (words.isEmpty()) {
                        ZeroPulse
                    } else {
                        val nowMs = vm.livePositionMs()
                        controller.positionMs = nowMs
                        val nowSec = nowMs / 1000.0
                        wordOnsetPulse(kineticStack(words, nowSec).current, nowSec)
                    }
                    runtime.bass = pulse.bass
                    runtime.mid = pulse.mid
                    runtime.high = pulse.high
                    runtime.scrimRightSmoothed = maxOf(runtime.scrimWordRight, runtime.scrimRightSmoothed - 0.018f)
                }
            }
        }
    }

    return controller
}

// ── Background layer (API 33+ AGSL RuntimeShader; API 29-32 AmbientArtwork fallback) ──

@Composable
internal fun BigPictureScenesBackground(
    artwork: String?,
    controller: ScenesControllerState,
    effects: Boolean,
    modifier: Modifier = Modifier
) {
    val shader = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
        remember { runCatching { ScenesShader() }.getOrNull() }
    } else null

    Box(
        modifier
            .background(ScenesVoid)
            .clipToBounds()
            .clearAndSetSemantics { }
    ) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU && shader != null) {
            val runtime = controller.runtime
            Canvas(Modifier.fillMaxSize().scenesResolution()) {
                val hasWords = controller.hasWords
                val animating = controller.animating
                val vignette = controller.palette.vignette
                val scrimCenter: Float
                val scrimRight: Float
                val scrimCeiling: Float
                if (!hasWords) {
                    scrimCenter = 0f
                    scrimRight = 0f
                    scrimCeiling = 0f
                } else if (!animating) {
                    scrimCenter = runtime.scrimCenterY
                    scrimRight = runtime.scrimFullRight
                    scrimCeiling = 0.32f
                } else {
                    val currentStyle = controller.wordWindow.current?.style
                    scrimCenter = runtime.scrimCenterY
                    scrimRight = runtime.scrimRightSmoothed
                    scrimCeiling = if (currentStyle == WordStyle.Accent || currentStyle == WordStyle.Icon) 0.32f else 0.36f
                }
                drawIntoCanvas { canvas ->
                    shader.draw(
                        canvas = canvas.nativeCanvas,
                        width = size.width,
                        height = size.height,
                        time = runtime.phase,
                        bass = runtime.bass,
                        mid = runtime.mid,
                        high = runtime.high,
                        vignette = vignette,
                        scrimCenter = scrimCenter,
                        scrimRight = scrimRight,
                        scrimCeiling = scrimCeiling,
                        sceneFrom = runtime.fromScene,
                        sceneTo = runtime.toScene,
                        mix = runtime.mix
                    )
                }
            }
        } else {
            // API 29-32 fallback: existing AmbientArtwork gradient/layers approach with subtle scene edge tint.
            AmbientBackground(
                source = artwork,
                playing = controller.animating,
                modifier = Modifier.fillMaxSize(),
                enabled = effects && !controller.staticScene,
                playerBands = false
            )
            Box(
                Modifier
                    .fillMaxSize()
                    .drawWithCache {
                        val edgeColor = controller.palette.vignette.toColor(alpha = 0.30f)
                        val brush = Brush.radialGradient(
                            colors = listOf(edgeColor, Color.Transparent),
                            center = Offset(size.width * 0.92f, size.height * 0.42f),
                            radius = maxOf(size.width, size.height) * 0.72f
                        )
                        onDrawBehind {
                            drawRect(brush)
                        }
                    }
            )
        }
    }
}

private fun Modifier.scenesResolution(): Modifier = layout { measurable, constraints ->
    val width = constraints.maxWidth
    val height = constraints.maxHeight
    if (width == 0 || height == 0) {
        layout(width, height) {}
    } else {
        val scale = ambientRenderScale(width, height, density)
        val renderWidth = (width * scale).roundToInt().coerceAtLeast(1)
        val renderHeight = (height * scale).roundToInt().coerceAtLeast(1)
        val child = measurable.measure(Constraints.fixed(renderWidth, renderHeight))
        layout(width, height) {
            child.placeWithLayer(0, 0) {
                compositingStrategy = CompositingStrategy.Offscreen
                transformOrigin = TransformOrigin(0f, 0f)
                scaleX = width.toFloat() / renderWidth
                scaleY = height.toFloat() / renderHeight
            }
        }
    }
}

// ── Kinetic stack composable (left half, vertically centered) ──

@Composable
internal fun BigPictureScenesStack(
    controller: ScenesControllerState,
    stageHeightPx: Float,
    rootOrigin: Offset,
    rootWidthPx: Float,
    rootHeightPx: Float,
    modifier: Modifier = Modifier
) {
    val stack = controller.wordWindow
    val accentColor = remember(controller.palette.accent) { controller.palette.accent.toColor() }
    val density = LocalDensity.current
    val textMeasurer = rememberTextMeasurer()
    val useFallbackScrim = Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU

    Box(modifier.fillMaxSize()) {
        // Screen readers receive the full current line (not word by word); liveRegion stays off to avoid chatter.
        controller.fullLine?.let { lineText ->
            Box(
                Modifier
                    .size(1.dp)
                    .semantics {
                        testTag = "scenes-full-line"
                        contentDescription = lineText
                    }
            )
        }

        BoxWithConstraints(
            Modifier
                .fillMaxWidth(0.54f)
                .fillMaxHeight()
                .align(Alignment.CenterStart)
                .clearAndSetSemantics { }
        ) {
            val areaWidthPx = constraints.maxWidth.toFloat().coerceAtLeast(1f)
            val areaHeightPx = constraints.maxHeight.toFloat().coerceAtLeast(1f)
            val effectiveStageHeight = if (stageHeightPx > 1f) stageHeightPx else areaHeightPx
            val boxInsetPx = with(density) { ScenesBoxInset.toPx() }
            val availableWidthPx = (areaWidthPx - boxInsetPx * 2f).coerceAtLeast(1f)
            val rowGapDp = with(density) { (effectiveStageHeight * 0.014f).toDp() }.coerceIn(6.dp, 16.dp)
            val rowGapPx = with(density) { rowGapDp.toPx() }

            // Target ~22% of landscape height, capped so the 3-row stack (including box padding and gaps)
            // fits cleanly above the compact song line and dock without clipping or overlapping.
            val targetCurrentPx = minOf(
                effectiveStageHeight * 0.22f,
                // Three rows take about 1.87× the current size with line height and 0.28× neighbours; 0.42 keeps them inside
                // the area above the compact song line even with the dock visible (0.52 overflowed onto the title).
                ((areaHeightPx - rowGapPx * 2f) * 0.42f).coerceAtLeast(0f)
            ).coerceAtLeast(with(density) { 26.dp.toPx() })

            val current = stack.current
            val prev = stack.prev
            val next = stack.next

            val currentFit = remember(current?.text, current?.style, targetCurrentPx, availableWidthPx, density) {
                if (current == null) WordFit(targetCurrentPx, 0f)
                else fitWordPx(
                    measurer = textMeasurer,
                    text = current.text,
                    baseSizePx = targetCurrentPx,
                    availableWidthPx = availableWidthPx,
                    style = current.style,
                    letterSpacingEm = -0.025f,
                    density = density
                )
            }
            val neighborTargetPx = (currentFit.fontSizePx * 0.28f).coerceAtLeast(with(density) { 13.dp.toPx() })
            val prevFit = remember(prev?.text, neighborTargetPx, availableWidthPx, density) {
                if (prev == null) WordFit(neighborTargetPx, 0f)
                else fitWordPx(
                    measurer = textMeasurer,
                    text = prev.text,
                    baseSizePx = neighborTargetPx,
                    availableWidthPx = availableWidthPx / 1.16f,
                    style = WordStyle.Plain,
                    letterSpacingEm = -0.015f,
                    density = density
                )
            }
            val nextFit = remember(next?.text, neighborTargetPx, availableWidthPx, density) {
                if (next == null) WordFit(neighborTargetPx, 0f)
                else fitWordPx(
                    measurer = textMeasurer,
                    text = next.text,
                    baseSizePx = neighborTargetPx,
                    availableWidthPx = availableWidthPx,
                    style = WordStyle.Plain,
                    letterSpacingEm = -0.015f,
                    density = density
                )
            }

            val maxWordRightPx = maxOf(
                if (current != null) boxInsetPx + currentFit.totalWidthPx else 0f,
                if (prev != null) boxInsetPx + prevFit.totalWidthPx * 1.16f else 0f,
                if (next != null) boxInsetPx + nextFit.totalWidthPx else 0f
            )

            val updateScrim: (LayoutCoordinates) -> Unit = { coords ->
                if (rootWidthPx > 1f && rootHeightPx > 1f) {
                    val pos = coords.positionInRoot()
                    val left = pos.x - rootOrigin.x
                    val top = pos.y - rootOrigin.y
                    val center = (top + coords.size.height / 2f) / rootHeightPx
                    val fullRight = ((left + coords.size.width) / rootWidthPx + 0.025f).coerceIn(0f, 1f)
                    val wordRight = if (maxWordRightPx > 0f) {
                        ((left + maxWordRightPx) / rootWidthPx + 0.025f).coerceIn(0f, 1f)
                    } else 0f
                    controller.runtime.scrimCenterY = center.coerceIn(0.1f, 0.9f)
                    controller.runtime.scrimFullRight = fullRight
                    controller.runtime.scrimWordRight = wordRight
                    if (!controller.animating) {
                        controller.runtime.scrimRightSmoothed = fullRight
                    } else {
                        controller.runtime.scrimRightSmoothed = maxOf(controller.runtime.scrimRightSmoothed, wordRight)
                    }
                }
            }

            // Keep scrim wordRight updated even when layout size stays constant between word changes.
            var stackLeftPx by remember { mutableFloatStateOf(0f) }
            LaunchedEffect(maxWordRightPx, rootWidthPx, stackLeftPx) {
                if (rootWidthPx > 1f) {
                    val wordRight = if (maxWordRightPx > 0f) {
                        ((stackLeftPx + maxWordRightPx) / rootWidthPx + 0.025f).coerceIn(0f, 1f)
                    } else 0f
                    controller.runtime.scrimWordRight = wordRight
                    if (controller.animating) {
                        controller.runtime.scrimRightSmoothed = maxOf(controller.runtime.scrimRightSmoothed, wordRight)
                    }
                }
            }

            val neighborSlotHeight = with(density) { (neighborTargetPx * 1.12f).toDp() }
            val hasAnyWord = prev != null || current != null || next != null

            Box(
                Modifier
                    .fillMaxSize()
                    .onGloballyPositioned { coords ->
                        stackLeftPx = coords.positionInRoot().x - rootOrigin.x
                        updateScrim(coords)
                    }
                    .drawBehind {
                        if (useFallbackScrim && hasAnyWord) {
                            drawRect(
                                Brush.radialGradient(
                                    0.0f to ScenesVoid.copy(alpha = 0.88f),
                                    0.62f to ScenesVoid.copy(alpha = 0.78f),
                                    1.0f to Color.Transparent,
                                    center = Offset(size.width * 0.44f, size.height * 0.50f),
                                    radius = maxOf(size.width, size.height) * 0.78f
                                )
                            )
                        }
                    },
                contentAlignment = Alignment.CenterStart
            ) {
                Column(
                    Modifier
                        .fillMaxWidth()
                        .padding(start = with(density) { boxInsetPx.toDp() }),
                    verticalArrangement = Arrangement.spacedBy(rowGapDp, Alignment.CenterVertically),
                    horizontalAlignment = Alignment.Start
                ) {
                    // Row 1: previous word
                    Box(Modifier.fillMaxWidth().heightIn(min = neighborSlotHeight), contentAlignment = Alignment.CenterStart) {
                        if (prev != null) {
                            NeighborWord(
                                word = prev,
                                fontSizePx = prevFit.fontSizePx,
                                isPrev = true,
                                reduced = controller.reducedWords
                            )
                        }
                    }

                    // Row 2: current word
                    if (current != null) {
                        CurrentWord(
                            word = current,
                            fontSizePx = currentFit.fontSizePx,
                            accentColor = accentColor,
                            boxInsetPx = boxInsetPx,
                            reduced = controller.reducedWords
                        )
                    } else {
                        Box(Modifier.height(with(density) { (targetCurrentPx * 1.04f).toDp() }))
                    }

                    // Row 3: next word
                    Box(Modifier.fillMaxWidth().heightIn(min = neighborSlotHeight), contentAlignment = Alignment.CenterStart) {
                        if (next != null) {
                            NeighborWord(
                                word = next,
                                fontSizePx = nextFit.fontSizePx,
                                isPrev = false,
                                reduced = controller.reducedWords
                            )
                        }
                    }
                }
            }
        }
    }
}

private data class WordFit(val fontSizePx: Float, val totalWidthPx: Float)

private fun fitWordPx(
    measurer: androidx.compose.ui.text.TextMeasurer,
    text: String,
    baseSizePx: Float,
    availableWidthPx: Float,
    style: WordStyle,
    letterSpacingEm: Float,
    density: androidx.compose.ui.unit.Density
): WordFit {
    if (text.isEmpty()) return WordFit(baseSizePx, 0f)
    val baseSp = with(density) { baseSizePx.toSp() }
    val measuredTextWidth = measurer.measure(
        text = text,
        style = TextStyle(
            fontFamily = ScenesFontFamily,
            fontWeight = FontWeight.Black,
            fontSize = baseSp,
            letterSpacing = letterSpacingEm.em,
            platformStyle = PlatformTextStyle(includeFontPadding = false)
        ),
        maxLines = 1,
        softWrap = false,
        overflow = TextOverflow.Visible
    ).size.width.toFloat().coerceAtLeast(1f)

    // Account for style chrome (semantic icon + gap, or box horizontal padding) before scaling.
    val chromeWidthPx = when (style) {
        WordStyle.Icon -> baseSizePx * (0.72f + 0.17f)
        WordStyle.Box -> baseSizePx * 0.34f
        else -> 0f
    }
    val totalBase = measuredTextWidth + chromeWidthPx + 4f
    val ratio = minOf(1f, availableWidthPx / totalBase)
    val fittedPx = (baseSizePx * ratio).coerceAtLeast(1f)
    return WordFit(fittedPx, totalBase * ratio)
}

@Composable
private fun NeighborWord(
    word: KineticWord,
    fontSizePx: Float,
    isPrev: Boolean,
    reduced: Boolean
) {
    val density = LocalDensity.current
    val key = "${word.line}:${word.word}"
    val anim = remember(key) { Animatable(0f) }
    LaunchedEffect(key, reduced) {
        anim.snapTo(0f)
        if (reduced) {
            anim.animateTo(1f, tween(durationMillis = 120, easing = FastOutSlowInEasing))
        } else if (isPrev) {
            anim.animateTo(1f, tween(durationMillis = BIG_PICTURE_SCENES.wordInMs, easing = ScenesEase))
        } else {
            anim.animateTo(1f, tween(durationMillis = 140, easing = ScenesEase))
        }
    }
    val fontSizeSp = with(density) { fontSizePx.toSp() }
    val lineHeightSp = with(density) { (fontSizePx * 1.04f).toSp() }
    Text(
        text = word.text,
        color = ScenesNeighborInk,
        style = TextStyle(
            fontFamily = ScenesFontFamily,
            fontWeight = FontWeight.Black,
            fontSize = fontSizeSp,
            lineHeight = lineHeightSp,
            letterSpacing = (-0.015).em,
            platformStyle = PlatformTextStyle(includeFontPadding = false)
        ),
        maxLines = 1,
        softWrap = false,
        overflow = TextOverflow.Visible,
        modifier = Modifier.graphicsLayer {
            val p = anim.value
            transformOrigin = TransformOrigin(0f, 0.5f)
            if (reduced) {
                alpha = p
            } else if (isPrev) {
                translationY = (1f - p) * 6.dp.toPx()
                val scale = 1.16f - 0.16f * p
                scaleX = scale
                scaleY = scale
            } else {
                alpha = 0.35f + 0.65f * p
            }
        }
    )
}

@Composable
private fun CurrentWord(
    word: KineticWord,
    fontSizePx: Float,
    accentColor: Color,
    boxInsetPx: Float,
    reduced: Boolean
) {
    val density = LocalDensity.current
    val key = "${word.line}:${word.word}"
    val anim = remember(key) { Animatable(0f) }
    LaunchedEffect(key, reduced) {
        anim.snapTo(0f)
        if (reduced) {
            anim.animateTo(1f, tween(durationMillis = 120, easing = FastOutSlowInEasing))
        } else {
            anim.animateTo(1f, tween(durationMillis = BIG_PICTURE_SCENES.wordInMs, easing = ScenesEase))
        }
    }

    val fontSizeSp = with(density) { fontSizePx.toSp() }
    val lineHeightSp = with(density) { (fontSizePx * 1.02f).toSp() }
    val fontSizeDp = with(density) { fontSizePx.toDp() }
    val wordStyleBase = TextStyle(
        fontFamily = ScenesFontFamily,
        fontWeight = FontWeight.Black,
        fontSize = fontSizeSp,
        lineHeight = lineHeightSp,
        letterSpacing = (-0.025).em,
        platformStyle = PlatformTextStyle(includeFontPadding = false)
    )
    val motionMod = Modifier.graphicsLayer {
        val p = anim.value
        transformOrigin = TransformOrigin(0f, 0.5f)
        if (reduced) {
            alpha = p
        } else {
            translationY = (1f - p) * 12.dp.toPx()
            val scale = 0.92f + 0.08f * p
            scaleX = scale
            scaleY = scale
        }
    }

    when (word.style) {
        WordStyle.Box -> {
            val padX = fontSizeDp * 0.16f
            val padTop = fontSizeDp * 0.04f
            val padBottom = fontSizeDp * 0.10f
            val radius = fontSizeDp * 0.14f
            val shiftLeftPx = minOf(with(density) { padX.toPx() }, boxInsetPx).roundToInt()
            val shape = RoundedCornerShape(radius)
            Box(
                motionMod
                    .offset { IntOffset(-shiftLeftPx, 0) }
                    .shadow(6.dp, shape, ambientColor = Color(0x44000000), spotColor = Color(0x44000000))
                    .background(accentColor, shape)
                    .padding(start = padX, end = padX, top = padTop, bottom = padBottom)
            ) {
                Text(
                    text = word.text,
                    color = ScenesBoxInk,
                    style = wordStyleBase,
                    maxLines = 1,
                    softWrap = false,
                    overflow = TextOverflow.Visible
                )
            }
        }
        WordStyle.Icon -> {
            Row(
                motionMod,
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(fontSizeDp * 0.17f)
            ) {
                SemanticLyricIcon(
                    icon = word.icon ?: LyricIcon.Star,
                    size = fontSizeDp * 0.72f,
                    color = accentColor
                )
                Text(
                    text = word.text,
                    color = accentColor,
                    style = wordStyleBase,
                    maxLines = 1,
                    softWrap = false,
                    overflow = TextOverflow.Visible
                )
            }
        }
        WordStyle.Accent -> {
            Text(
                text = word.text,
                color = accentColor,
                style = wordStyleBase,
                maxLines = 1,
                softWrap = false,
                overflow = TextOverflow.Visible,
                modifier = motionMod
            )
        }
        WordStyle.Plain -> {
            Text(
                text = word.text,
                color = ScenesPlainInk,
                style = wordStyleBase,
                maxLines = 1,
                softWrap = false,
                overflow = TextOverflow.Visible,
                modifier = motionMod
            )
        }
    }
}

internal data class LyricIconGlyph(val tilt: Float, val paths: List<Path>)

private object LyricIconGlyphStore {
    @Volatile private var cached: Map<LyricIcon, LyricIconGlyph>? = null

    fun get(context: Context): Map<LyricIcon, LyricIconGlyph> {
        cached?.let { return it }
        return synchronized(this) {
            cached ?: runCatching {
                val raw = context.assets.open("lyric-icons.json").bufferedReader().use { it.readText() }
                parseLyricIcons(raw)
            }.getOrDefault(emptyMap()).also { cached = it }
        }
    }

    private fun parseLyricIcons(raw: String): Map<LyricIcon, LyricIconGlyph> {
        val root = Json.parseToJsonElement(raw).jsonObject
        val parser = PathParser()
        return buildMap {
            for ((key, value) in root) {
                val icon = LyricIcon.fromValue(key) ?: continue
                val obj = value.jsonObject
                val tilt = obj.getValue("tilt").jsonPrimitive.float
                val paths = obj.getValue("paths").jsonArray.map { item ->
                    parser.parsePathString(item.jsonPrimitive.content).toPath().apply {
                        fillType = PathFillType.EvenOdd
                    }
                }
                put(icon, LyricIconGlyph(tilt, paths))
            }
        }
    }
}

/** Crisp 24x24 solid vector silhouette from shared/lyric-icons.json (never falls back to system emojis). */
@Composable
private fun SemanticLyricIcon(icon: LyricIcon, size: Dp, color: Color) {
    val context = LocalContext.current
    val glyph = remember(icon, context) { LyricIconGlyphStore.get(context)[icon] }
    Canvas(Modifier.size(size)) {
        if (glyph != null) {
            val sx = this.size.width / 24f
            val sy = this.size.height / 24f
            rotate(degrees = glyph.tilt, pivot = Offset(this.size.width / 2f, this.size.height / 2f)) {
                scale(scaleX = sx, scaleY = sy, pivot = Offset.Zero) {
                    for (path in glyph.paths) {
                        drawPath(path, color = color)
                    }
                }
            }
        } else {
            // Minimal geometric fallback if an asset wasn't bundled in an isolated preview.
            val cx = this.size.width / 2f
            val cy = this.size.height / 2f
            val outer = minOf(cx, cy) * 0.94f
            val inner = outer * 0.42f
            val path = Path()
            for (i in 0 until 10) {
                val angle = -PI / 2.0 + i * PI / 5.0
                val r = if (i % 2 == 0) outer else inner
                val x = cx + (cos(angle) * r).toFloat()
                val y = cy + (sin(angle) * r).toFloat()
                if (i == 0) path.moveTo(x, y) else path.lineTo(x, y)
            }
            path.close()
            rotate(degrees = -11f, pivot = Offset(cx, cy)) {
                drawPath(path, color = color)
            }
        }
    }
}

// ── AGSL single-pass scene shader (API 33+, ported from app/lib/scenes-gl.ts SCENES_FRAGMENT) ──

@RequiresApi(Build.VERSION_CODES.TIRAMISU)
internal class ScenesShader {
    private val shader = RuntimeShader(ScenesAgsl)
    private val paint = Paint().apply { shader = this@ScenesShader.shader }

    fun draw(
        canvas: AndroidCanvas,
        width: Float,
        height: Float,
        time: Float,
        bass: Float,
        mid: Float,
        high: Float,
        vignette: SceneRgb,
        scrimCenter: Float,
        scrimRight: Float,
        scrimCeiling: Float,
        sceneFrom: Int,
        sceneTo: Int,
        mix: Float
    ) {
        shader.setFloatUniform("uTime", time)
        shader.setFloatUniform("uResolution", width.coerceAtLeast(1f), height.coerceAtLeast(1f))
        shader.setFloatUniform("uBass", bass)
        shader.setFloatUniform("uMid", mid)
        shader.setFloatUniform("uHigh", high)
        shader.setFloatUniform("uVignette", vignette.r, vignette.g, vignette.b)
        shader.setFloatUniform("uLyricScrim", scrimCenter, scrimRight, scrimCeiling)
        shader.setFloatUniform("uSceneFrom", sceneFrom.toFloat())
        shader.setFloatUniform("uSceneTo", sceneTo.toFloat())
        shader.setFloatUniform("uMix", mix)
        canvas.drawRect(0f, 0f, width, height, paint)
    }
}

// AGSL port of SCENES_FRAGMENT (app/lib/scenes-gl.ts). fragCoord is already top-down (0,0 top-left).
private const val ScenesAgsl = """
uniform float uTime;
uniform float2 uResolution;
uniform float uBass;
uniform float uMid;
uniform float uHigh;
uniform float3 uVignette;
uniform float3 uLyricScrim;
uniform float uSceneFrom;
uniform float uSceneTo;
uniform float uMix;

float hash21(float2 p) {
    float3 p3 = fract(float3(p.x, p.y, p.x) * 0.1031);
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.x + p3.y) * p3.z);
}

float vnoise(float2 p) {
    float2 i = floor(p);
    float2 f = fract(p);
    float2 u = f * f * (3.0 - 2.0 * f);
    float a = hash21(i);
    float b = hash21(i + float2(1.0, 0.0));
    float c = hash21(i + float2(0.0, 1.0));
    float d = hash21(i + float2(1.0, 1.0));
    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float fbm3(float2 p) {
    float v = 0.0;
    float a = 0.54;
    v += a * vnoise(p); p = p * 2.04 + float2(13.7, 7.1); a *= 0.5;
    v += a * vnoise(p); p = p * 2.03 + float2(5.3, 19.4); a *= 0.5;
    v += a * vnoise(p);
    return v;
}

float fbm2(float2 p) {
    return vnoise(p) * 0.66 + vnoise(p * 2.07 + float2(11.3, 6.7)) * 0.34;
}

float smax(float a, float b, float k) {
    float h = clamp(0.5 + 0.5 * (b - a) / k, 0.0, 1.0);
    return mix(a, b, h) + k * h * (1.0 - h);
}

float3 auroraGreen() {
    return float3(0.22, 0.88, 0.62);
}

// --- Scene 0: Aurora curtains (upper 45%) + drifting perspective topographic sea (lower 55%) ---

float seaHeight(float2 p, float t, float bass) {
    float2 q = p + float2(0.0, t * 0.46);
    float2 warp = float2(
        fbm2(q * 0.73 + float2(1.7, 3.2)),
        fbm2(q * 0.73 + float2(8.3, 2.8))
    ) - 0.5;
    float ridges = fbm3(q * 0.87 + warp * 1.48);
    float2 cell = fract((q + warp * 1.30) * 0.22 + 0.5) - 0.5;
    float dist2 = dot(cell, cell);
    float eddy = (1.0 - smoothstep(0.22, 0.48, sqrt(dist2)))
               * exp(-dist2 * 10.0) * 0.22 * cos(sqrt(dist2) * 25.0);
    return (ridges + eddy) * (1.0 + bass * 0.20);
}

float3 evalAuroraSky(float2 uv, float skyY, float t, float bass, float mid, float high) {
    float3 night = float3(0.010, 0.014, 0.026);
    float3 ag = auroraGreen();

    float sway = sin(uv.x * 3.8 + t * 0.22) * 0.18 + cos(uv.x * 2.1 - t * 0.15) * 0.12;
    float n1 = fbm3(float2(uv.x * 4.4 + sway + t * 0.06, skyY * 0.24 - t * 0.025));
    float n2 = fbm2(float2(uv.x * 10.5 - t * 0.09 + n1 * 0.85, skyY * 0.18 + 3.1));

    float shaftA = 0.55 + 0.45 * sin(uv.x * 34.0 + n1 * 8.5 + t * 0.50);
    float shaftB = 0.65 + 0.35 * sin(uv.x * 62.0 - n2 * 6.0 - t * 0.35);
    float curtain = smoothstep(0.14, 0.86, n1 * 0.66 + n2 * 0.44) * shaftA * shaftB;

    float darkPocket = 1.0 - 0.85 * smoothstep(0.48, 0.88, uv.x) * smoothstep(0.08, 0.70, skyY);

    float3 lowBand = mix(float3(0.50, 1.0, 0.20), ag * float3(1.32, 1.06, 0.66), 0.64);
    float3 midBand = mix(float3(0.20, 0.88, 0.86), ag * 0.72 + float3(0.08, 0.16, 0.30), 0.55);
    float3 highBand = mix(float3(0.72, 0.16, 0.89), ag.rbg * 0.52 + float3(0.30, 0.03, 0.30), 0.32);

    float horizonGlow = exp(-skyY * (3.15 - bass * 0.28));
    float midDistance = (skyY - 0.43 + sway * 0.22) * 3.15;
    float midMask = exp(-midDistance * midDistance);
    float upperMask = smoothstep(0.42, 0.97, skyY + sway * 0.32);

    float3 col = night;
    col += lowBand * horizonGlow * (0.75 + 0.48 * curtain) * (1.0 + bass * 0.16);
    col += midBand * midMask * (0.38 + 0.85 * curtain) * (0.89 + mid * 0.18) * darkPocket;
    col += highBand * upperMask * (0.35 + 0.90 * curtain) * (1.0 + high * 0.22) * darkPocket;

    col *= mix(1.0, 0.66, smoothstep(0.90, 1.0, skyY));
    return col;
}

float3 sceneAurora(float2 uv, float aspect, float t, float bass, float mid, float high) {
    float horizon = 0.45;
    float3 ag = auroraGreen();

    if (uv.y < horizon) {
        float skyY = clamp((horizon - uv.y) / horizon, 0.0, 1.0);
        float3 sky = evalAuroraSky(uv, skyY, t, bass, mid, high);
        float rim = smoothstep(0.0, 0.018, skyY);
        return sky * mix(0.18, 1.0, rim);
    }

    float seaY = clamp((uv.y - horizon) / (1.0 - horizon), 0.0, 1.0);
    float depth = 1.0 / (seaY + 0.068);
    float2 p = float2((uv.x - 0.5) * aspect * depth * 1.22 + 2.40, depth * 1.55);

    float reflFade = exp(-seaY * 4.2);
    float waterRipple = sin(p.x * 3.4 + p.y * 5.6 + t * 1.3) * 0.016;
    float3 reflSky = evalAuroraSky(
        float2(clamp(uv.x + waterRipple, 0.0, 1.0), 0.0),
        clamp(seaY * 0.52, 0.0, 1.0),
        t, bass, mid, high
    );
    float3 seaBase = float3(0.014, 0.017, 0.028) + reflSky * reflFade * 0.28;

    float depthStep = 1.0 / (seaY + 0.068 + 1.0 / (uResolution.y * (1.0 - horizon))) - depth;
    float2 pxX = float2(aspect * depth * 1.22 / uResolution.x, 0.0);
    float2 pxY = float2((uv.x - 0.5) * aspect * 1.22, 1.55) * depthStep;
    float level = seaHeight(p, t, bass) * 19.5;
    float levelX = seaHeight(p + pxX, t, bass) * 19.5;
    float levelY = seaHeight(p + pxY, t, bass) * 19.5;
    float footprint = length(float2(levelX - level, levelY - level));
    float dist = abs(fract(level + 0.5) - 0.5);
    float width = clamp(footprint * 0.92 + 0.031, 0.031, 0.39);
    float resolved = 1.0 - smoothstep(width * 0.25, width, dist);
    float line = mix(resolved, 0.12, smoothstep(0.27, 0.74, footprint));
    float major = 1.0 - step(0.1, fract(floor(level + 0.5) * 0.25));

    float horizonMask = smoothstep(0.012, 0.14, seaY);
    float nearFade = 0.52 + 0.48 * smoothstep(0.06, 0.68, seaY);

    float3 lineCol = mix(float3(0.68, 0.61, 0.74), ag * 0.38 + float3(0.54, 0.58, 0.71), 0.46);
    float3 col = seaBase + lineCol * line * (0.74 + major * 0.25) * horizonMask * nearFade * (0.94 + high * 0.28);

    col *= mix(0.20, 1.0, smoothstep(0.0, 0.016, seaY));
    return col;
}

// --- Scene 1: 3/4 perspective fine point-cloud height-field terrain on black with colored edge vignette ---

float reliefHeight(float2 p, float t, float bass) {
    float2 q = p + float2(t * 0.12, -t * 0.08);
    float n1 = 1.0 - abs(vnoise(q * 2.6) * 2.0 - 1.0);
    float n2 = 1.0 - abs(vnoise(q * 5.8 + float2(7.3, 4.1)) * 2.0 - 1.0);
    float n3 = 1.0 - abs(vnoise(q * 11.4 + float2(2.1, 11.4)) * 2.0 - 1.0);
    float ridge = n1 * n1 * 0.52 + n2 * n2 * 0.32 + n3 * 0.18;
    float edgeX = smoothstep(-0.74, -0.22, p.x) * (1.0 - 0.76 * smoothstep(0.36, 0.74, p.x));
    float ridgeBias = smoothstep(0.0, 0.58, p.y) * (1.0 - 0.61 * smoothstep(0.68, 1.0, p.y));
    return ridge * edgeX * ridgeBias * (0.78 + bass * 0.30);
}

float3 sceneRelief(float2 uv, float aspect, float t, float bass, float mid, float high) {
    float2 d = (uv - 0.5) * 2.0;
    float superR = pow(
        max(pow(max(abs(d.x), 0.0001), 3.4) + pow(max(abs(d.y), 0.0001), 3.4), 0.0001),
        1.0 / 3.4
    );
    float vig = smoothstep(0.74, 1.16, superR);
    float rightGlow = smoothstep(0.44, 1.0, d.x) * (1.0 - smoothstep(0.16, 0.94, abs(d.y - 0.21)));
    float horizontalGlow = smoothstep(0.73, 1.0, abs(d.y)) * (1.0 - smoothstep(0.02, 0.81, abs(d.x + 0.23)));
    float rim = smoothstep(0.969, 1.0, max(abs(d.x), abs(d.y)));

    float3 magenta = float3(0.88, 0.15, 0.84);
    float3 vigColor = mix(magenta, uVignette, 0.44);
    float3 col = float3(0.012, 0.009, 0.016);
    col += vigColor * (vig * vig * (0.10 + mid * 0.08) + rightGlow * rightGlow * 0.47
                     + horizontalGlow * horizontalGlow * 0.34 + rim * 0.13);

    float x = (uv.x - 0.5) * clamp(aspect / 1.78, 0.95, 1.14) + 0.5;
    float y = uv.y;

    float minY = 10.0;
    float3 terrainAcc = float3(0.0, 0.0, 0.0);
    float terrainAlpha = 0.0;

    for (int i = 0; i < 42; i++) {
        float rowT = float(i) / 41.0;
        float width = mix(0.80, 0.75, rowT);
        float across = (x - (0.035 + rowT * 0.10)) / width;
        if (across < 0.0 || across > 1.0) continue;
        float depthRise = mix(0.18, 0.42, smoothstep(0.0, 0.36, across));
        float baseY = 0.55 + across * 0.30 - rowT * depthRise;
        if (y > baseY + 0.009 || y < baseY - 0.30) continue;

        float u = (across - 0.5) * 1.48;
        float h = reliefHeight(float2(u, rowT), t, bass);
        float crestY = baseY - h * 0.32;

        if (y <= minY + 0.006) {
            float colCoord = u * 74.0;
            float colFrac = abs(fract(colCoord + 0.5) - 0.5);
            float colDot = 1.0 - smoothstep(0.10, 0.38, colFrac);

            float colId = floor(colCoord + 0.5);
            float sparkle = 0.68 + 0.32 * hash21(float2(colId, float(i) * 1.7));

            float crestDist = abs(y - crestY);
            float crestDot = (1.0 - smoothstep(0.0015, 0.0086, crestDist)) * colDot;

            float onSlope = step(crestY, y) * step(y, min(minY, baseY + 0.003));
            float slopeDepth = clamp((y - crestY) * 10.5, 0.0, 1.0);
            float vBead = 1.0 - smoothstep(0.14, 0.44, abs(fract((y - crestY) * 153.0 + sparkle) - 0.5));
            float slopeDots = onSlope * colDot * vBead * exp(-slopeDepth * 0.67);

            if (y >= crestY && y <= baseY) {
                terrainAlpha = max(terrainAlpha, 0.96);
            }

            float intensity = max(crestDot, slopeDots) * sparkle;
            if (intensity > 0.005) {
                float depthFade = mix(1.0, 0.81, rowT);
                float peakGlow = 0.91 + 0.69 * smoothstep(0.04, 0.50, h);
                float3 dotColor = mix(
                    float3(0.98, 0.98, 1.0),
                    magenta * 0.40 + float3(0.74, 0.74, 0.74),
                    0.14 + 0.14 * smoothstep(0.38, 0.80, h)
                );
                terrainAcc = max(terrainAcc, dotColor * intensity * depthFade * peakGlow * (1.06 + high * 0.34));
            }
        }

        minY = min(minY, crestY);
    }

    col = mix(col, float3(0.015, 0.011, 0.019), terrainAlpha);
    col += terrainAcc;
    return col;
}

// --- Scene 2: Near-white parallel level curves bending around bottom-left with right->left traveling wave ---

float contourField(float2 uv, float aspect, float t, float bass) {
    float2 q = float2(uv.x + 0.03, (1.0 - uv.y) + 0.03);

    float rightMask = smoothstep(0.12, 0.64, uv.x);
    float w1 = sin(uv.x * 11.5 + t * 2.1 + sin(uv.y * 5.4 - t * 0.78) * 1.25);
    float w2 = sin(uv.x * 23.0 + t * 3.2 - uv.y * 7.8 + fbm2(float2(uv.x * 4.2 + t * 0.52, uv.y * 4.6)) * 2.8);
    float w3 = (fbm2(float2(uv.x * 5.8 + t * 0.68, uv.y * 6.2)) - 0.5) * 2.0;

    float amp = (0.035 + bass * 0.025) * rightMask;
    float waveX = (w1 * 0.44 + w2 * 0.28 + w3 * 0.56) * amp;
    float waveY = (w1 * 0.24 - w3 * 0.26) * amp * 0.36;

    float ax = (q.x + waveX) * mix(0.88, 1.0, clamp(aspect / 1.777, 0.7, 1.15));
    float ay = (q.y + waveY) * 1.04;
    float d = smax(ax, ay, 0.024);
    return pow(max(d, 0.002), 2.34) * 78.0;
}

float3 sceneContours(float2 uv, float aspect, float t, float bass, float mid, float high) {
    float f = contourField(uv, aspect, t, bass);
    float epsX = 1.3 / max(1.0, uResolution.x);
    float epsY = 1.3 / max(1.0, uResolution.y);
    float fx = contourField(uv + float2(epsX, 0.0), aspect, t, bass);
    float fy = contourField(uv + float2(0.0, epsY), aspect, t, bass);
    float gradPx = length(float2(fx - f, fy - f));

    float dist = abs(fract(f + 0.5) - 0.5);
    float halfWidth = clamp(gradPx * 0.90 + 0.042, 0.042, 0.44);
    float line = 1.0 - smoothstep(halfWidth * 0.30, halfWidth, dist);

    float crestWave = sin(uv.x * 11.5 + t * 2.1 + sin(uv.y * 5.6 - t * 0.85) * 1.4);
    float crestWave2 = cos(uv.x * 6.5 + t * 1.4 - uv.y * 4.2);
    float shimmer = pow(max(clamp(0.5 + 0.5 * crestWave * crestWave2, 0.0, 1.0), 0.0001), 2.4)
                  * smoothstep(0.36, 0.94, uv.x)
                  * (0.38 + high * 0.36);

    float3 grey = float3(0.97, 0.97, 0.97);
    float3 bg = float3(0.016, 0.016, 0.016) + grey * shimmer * 0.28;
    float3 col = bg + grey * line * (0.88 + shimmer * 0.46 + mid * 0.08);
    return col;
}

float3 renderScene(int idx, float2 uv, float aspect, float t, float bass, float mid, float high) {
    if (idx == 1) return sceneRelief(uv, aspect, t, bass, mid, high);
    float3 col = idx == 0
        ? sceneAurora(uv, aspect, t, bass, mid, high)
        : sceneContours(uv, aspect, t, bass, mid, high);
    float2 edge = smoothstep(float2(0.62, 0.62), float2(1.0, 1.0), abs(uv * 2.0 - 1.0));
    float vignette = max(edge.x, edge.y);
    return mix(col, uVignette * 0.48, vignette * vignette * 0.34);
}

float3 darkenBehindLyrics(float3 col, float2 uv) {
    if (uLyricScrim.y <= 0.0) return col;
    float2 offset = (uv - float2(0.10, uLyricScrim.x)) / float2(max(0.18, uLyricScrim.y - 0.10), 0.34);
    float2 squared = offset * offset;
    float mask = 1.0 - smoothstep(1.02, 1.36, sqrt(length(squared)));
    float level = sqrt(dot(col * col, float3(0.2126, 0.7152, 0.0722)));
    float knee = 0.23;
    float range = max(uLyricScrim.z - knee, 0.001);
    float excess = max(0.0, level - knee);
    float compressed = level - excess + range * (1.0 - exp(-excess / range));
    return col * mix(1.0, compressed / max(level, 0.001), mask);
}

half4 main(float2 fragCoord) {
    float2 res = max(uResolution, float2(1.0, 1.0));
    float2 uv = fragCoord / res;
    float aspect = res.x / res.y;

    int fromIdx = int(uSceneFrom + 0.5);
    int toIdx = int(uSceneTo + 0.5);
    float mixAmt = clamp(uMix, 0.0, 1.0);
    float3 col;
    if (fromIdx == toIdx || mixAmt <= 0.001) {
        col = renderScene(fromIdx, uv, aspect, uTime, uBass, uMid, uHigh);
    } else if (mixAmt >= 0.999) {
        col = renderScene(toIdx, uv, aspect, uTime, uBass, uMid, uHigh);
    } else {
        float k = mixAmt * mixAmt * (3.0 - 2.0 * mixAmt);
        float3 a = renderScene(fromIdx, uv, aspect, uTime, uBass, uMid, uHigh);
        float3 b = renderScene(toIdx, uv, aspect, uTime, uBass, uMid, uHigh);
        col = mix(a, b, k);
    }

    col = darkenBehindLyrics(clamp(col, 0.0, 1.0), uv);

    float2 pixel = uv * res;
    float dither = (hash21(pixel) + hash21(pixel + float2(19.19, 7.31)) - 1.0) / 255.0;
    return half4(clamp(col + dither, 0.0, 1.0), 1.0);
}
"""
