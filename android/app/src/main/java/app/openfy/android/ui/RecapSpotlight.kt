package app.openfy.android.ui

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.openfy.android.data.Song
import app.openfy.android.recap.RecapGroup
import app.openfy.android.recap.StoryTone
import app.openfy.android.recap.formatInteger
import app.openfy.android.recap.formatMinutes
import app.openfy.android.recap.tonePalette
import kotlinx.coroutines.flow.first
import kotlin.math.roundToInt

internal enum class RecapSpotlightVariant {
    Artist,
    Album,
}

private const val SPOTLIGHT_TOTAL_MS = 1080

/**
 * Animated 5-item spotlight reveal for Top Artist & Top Album stories, matching `RecapSpotlight.vue`:
 * - 4 satellite items scatter outward and fade out while #1 grows into a centered rounded-square frame (not edge-to-edge).
 * - For `Album`, `MotionArtwork` and `AmbientBackground` activate only after the reveal settles.
 * - Under reduced motion, renders the settled final state immediately.
 */
@Composable
internal fun RecapSpotlight(
    items: List<RecapGroup>,
    variant: RecapSpotlightVariant,
    title: String,
    tone: StoryTone,
    artistPortraits: Map<String, String>,
    leadSong: Song?,
    paused: Boolean,
    reducedMotion: Boolean,
    modifier: Modifier = Modifier,
    onSettledChange: (Boolean) -> Unit = {},
) {
    val leadItem = items.firstOrNull() ?: return
    val secondaryItems = remember(items) { items.drop(1).take(4) }
    val strings = LocalStrings.current
    val locale = strings.locale
    val pal = remember(tone) { tonePalette(tone) }
    val accentColor = Color(pal.accent)
    val mutedColor = Color(pal.textMuted)
    val bgTopColor = Color(pal.bgTop)
    val bgOrbColor = Color(pal.bgOrb)
    val surfaceRaisedColor = Color(pal.surfaceRaised)

    val leadArtwork = remember(leadItem, variant, artistPortraits) {
        when (variant) {
            RecapSpotlightVariant.Artist -> artistPortraits[leadItem.name]
            RecapSpotlightVariant.Album -> leadItem.artwork
        }
    }
    val hasLeadArtwork = !leadArtwork.isNullOrBlank()

    val metaLine = remember(leadItem, variant, locale, strings) {
        val mins = strings.t("recap.meta.minuteShort", "count" to formatMinutes(leadItem.listenedMs, locale))
        val plays = strings.t("recap.meta.playShort", "count" to formatInteger(leadItem.plays, locale))
        if (variant == RecapSpotlightVariant.Album && leadItem.subtitle.isNotBlank()) {
            "${leadItem.subtitle} · $mins · $plays"
        } else {
            "$mins · $plays"
        }
    }

    val timeline = remember(variant, leadItem.name, leadItem.id, reducedMotion) {
        Animatable(if (reducedMotion) 1f else 0f)
    }
    var settled by remember(variant, leadItem.name, leadItem.id, reducedMotion) {
        mutableStateOf(reducedMotion)
    }

    LaunchedEffect(settled) {
        onSettledChange(settled)
    }

    LaunchedEffect(variant, leadItem.name, leadItem.id, reducedMotion) {
        if (reducedMotion) {
            timeline.snapTo(1f)
            settled = true
            return@LaunchedEffect
        }
        timeline.snapTo(0f)
        settled = false
        while (timeline.value < 1f) {
            if (paused) {
                snapshotFlow { paused }.first { !it }
            }
            val remainingMs = ((1f - timeline.value) * SPOTLIGHT_TOTAL_MS).roundToInt().coerceAtLeast(16)
            timeline.animateTo(
                targetValue = 1f,
                animationSpec = tween(durationMillis = remainingMs, easing = LinearEasing),
            )
            if (timeline.value >= 0.999f) break
        }
        settled = true
    }

    val p = timeline.value
    val satEntrance = segment(p, 0f, 0.22f)
    val satScatter = easeOutCubic(segment(p, 0.18f, 0.62f))
    val satFadeOut = 1f - segment(p, 0.44f, 0.72f)
    val satAlpha = (satEntrance * satFadeOut).coerceIn(0f, 1f)
    val introHeadAlpha = (1f - segment(p, 0.20f, 0.46f)).coerceIn(0f, 1f)
    val heroProgress = easeInOutCubic(segment(p, 0.24f, 0.80f))
    val copyProgress = easeOutCubic(segment(p, 0.68f, 1.0f))

    val scatterVectors = remember {
        listOf(
            -58f to -40f,
            58f to -36f,
            -54f to 52f,
            54f to 52f,
        )
    }

    Box(modifier = modifier.fillMaxSize()) {
        // Intro header that fades out as satellites scatter
        if (introHeadAlpha > 0.01f && !settled) {
            Text(
                text = title,
                color = Color.White,
                style = MaterialTheme.typography.headlineMedium.copy(
                    fontSize = 28.sp,
                    fontWeight = FontWeight.ExtraBold,
                    lineHeight = 31.sp,
                ),
                modifier = Modifier
                    .padding(horizontal = 22.dp, vertical = 10.dp)
                    .graphicsLayer {
                        alpha = introHeadAlpha
                        translationY = -10.dp.toPx() * (1f - introHeadAlpha)
                    },
            )
        }

        // Satellites (ranks #2..#5) during scatter phase
        if (satAlpha > 0.01f && !settled) {
            BoxWithConstraints(
                modifier = Modifier
                    .fillMaxSize()
                    .padding(horizontal = 22.dp, vertical = 72.dp),
            ) {
                val satOffsets = if (variant == RecapSpotlightVariant.Artist) {
                    listOf(
                        4.dp to maxHeight * 0.30f,
                        (maxWidth - 112.dp) to maxHeight * 0.34f,
                        24.dp to maxHeight * 0.62f,
                        (maxWidth - 108.dp) to maxHeight * 0.72f,
                    )
                } else {
                    listOf(
                        8.dp to maxHeight * 0.10f,
                        (maxWidth - 96.dp) to maxHeight * 0.10f,
                        8.dp to maxHeight * 0.66f,
                        (maxWidth - 96.dp) to maxHeight * 0.66f,
                    )
                }
                secondaryItems.forEachIndexed { idx, item ->
                    val base = satOffsets.getOrElse(idx) { 0.dp to 0.dp }
                    val vec = scatterVectors.getOrElse(idx) { 0f to 48f }
                    val sizeDp: Dp = if (variant == RecapSpotlightVariant.Artist) {
                        listOf(96.dp, 110.dp, 102.dp, 98.dp).getOrElse(idx) { 96.dp }
                    } else {
                        88.dp
                    }
                    val satArt = if (variant == RecapSpotlightVariant.Artist) artistPortraits[item.name] else item.artwork
                    val satShape = if (variant == RecapSpotlightVariant.Artist) CircleShape else RoundedCornerShape(14.dp)
                    Box(
                        modifier = Modifier
                            .offset(x = base.first, y = base.second)
                            .size(sizeDp)
                            .graphicsLayer {
                                translationX = vec.first.dp.toPx() * satScatter
                                translationY = vec.second.dp.toPx() * satScatter
                                val s = lerpFloat(0.88f, 1f, satEntrance) * lerpFloat(1f, 0.76f, satScatter)
                                scaleX = s
                                scaleY = s
                                alpha = satAlpha
                            }
                            .clip(satShape)
                            .border(1.5.dp, Color(pal.border), satShape),
                    ) {
                        RecapMediaBox(
                            artwork = satArt,
                            fallbackInitial = if (variant == RecapSpotlightVariant.Artist) item.name else null,
                            bgTop = bgTopColor,
                            bgOrb = bgOrbColor,
                            surfaceRaised = surfaceRaisedColor,
                            accent = accentColor,
                            sizePx = 256,
                            modifier = Modifier.fillMaxSize(),
                        )
                    }
                }
            }
        }

        // Centered hero rounded-square frame + bottom copy
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(start = 22.dp, end = 22.dp, top = 28.dp, bottom = 22.dp),
            verticalArrangement = Arrangement.SpaceBetween,
        ) {
            BoxWithConstraints(
                modifier = Modifier
                    .weight(1f)
                    .fillMaxWidth(),
                contentAlignment = Alignment.Center,
            ) {
                val frameSize = if (variant == RecapSpotlightVariant.Artist) {
                    minOf(maxWidth * 0.78f, maxHeight * 0.76f, 304.dp)
                } else {
                    minOf(maxWidth * 0.74f, maxHeight * 0.72f, 272.dp)
                }
                val cornerRadius = if (variant == RecapSpotlightVariant.Artist) 28.dp else 18.dp
                val frameShape = RoundedCornerShape(cornerRadius)
                val startScale = if (variant == RecapSpotlightVariant.Artist) 0.56f else 0.46f
                val currentScale = lerpFloat(startScale, 1f, heroProgress)
                val startY = if (variant == RecapSpotlightVariant.Artist) -36f else -14f
                val currentY = lerpFloat(startY, 0f, heroProgress)
                val frameAlpha = if (variant == RecapSpotlightVariant.Artist) {
                    lerpFloat(0.25f, 1f, segment(p, 0.28f, 0.62f)).coerceAtLeast(satEntrance * 0.9f)
                } else {
                    1f
                }

                Box(
                    modifier = Modifier
                        .size(frameSize)
                        .graphicsLayer {
                            scaleX = currentScale
                            scaleY = currentScale
                            translationY = currentY.dp.toPx()
                            alpha = frameAlpha
                        }
                        .shadow(26.dp, frameShape)
                        .clip(frameShape)
                        .border(1.5.dp, Color.White.copy(alpha = 0.26f), frameShape),
                ) {
                    if (variant == RecapSpotlightVariant.Album && settled && !reducedMotion && leadSong != null) {
                        MotionArtwork(
                            artist = leadSong.motionArtist(),
                            album = leadItem.name,
                            fallback = leadArtwork,
                            playing = !paused,
                            modifier = Modifier.fillMaxSize(),
                            shape = frameShape,
                        )
                    } else {
                        RecapMediaBox(
                            artwork = leadArtwork,
                            fallbackInitial = if (variant == RecapSpotlightVariant.Artist) leadItem.name else null,
                            bgTop = bgTopColor,
                            bgOrb = bgOrbColor,
                            surfaceRaised = surfaceRaisedColor,
                            accent = accentColor,
                            sizePx = 1024,
                            modifier = Modifier.fillMaxSize(),
                        )
                    }
                }
            }

            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .graphicsLayer {
                        alpha = copyProgress
                        translationY = 16.dp.toPx() * (1f - copyProgress)
                    },
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                Text(
                    text = title,
                    color = if (variant == RecapSpotlightVariant.Artist) accentColor else mutedColor,
                    style = MaterialTheme.typography.titleMedium.copy(
                        fontSize = 16.sp,
                        fontWeight = FontWeight.SemiBold,
                    ),
                )
                Text(
                    text = leadItem.name,
                    color = Color.White,
                    style = MaterialTheme.typography.displaySmall.copy(
                        fontSize = if (variant == RecapSpotlightVariant.Artist) 40.sp else 34.sp,
                        fontWeight = FontWeight.ExtraBold,
                        lineHeight = if (variant == RecapSpotlightVariant.Artist) 42.sp else 37.sp,
                        letterSpacing = (-0.8).sp,
                    ),
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
                Spacer(Modifier.height(2.dp))
                Text(
                    text = metaLine,
                    color = if (variant == RecapSpotlightVariant.Artist) mutedColor else accentColor,
                    style = MaterialTheme.typography.bodyMedium.copy(
                        fontSize = 15.sp,
                        fontWeight = FontWeight.SemiBold,
                    ),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
    }
}

@Composable
internal fun RecapMediaBox(
    artwork: String?,
    fallbackInitial: String?,
    bgTop: Color,
    bgOrb: Color,
    surfaceRaised: Color,
    accent: Color,
    sizePx: Int,
    modifier: Modifier = Modifier,
) {
    if (!artwork.isNullOrBlank()) {
        Cover(
            source = artwork,
            modifier = modifier,
            sizePx = sizePx,
            background = surfaceRaised,
        )
    } else {
        Box(
            modifier = modifier.background(
                Brush.linearGradient(listOf(bgTop, surfaceRaised, bgOrb))
            ),
            contentAlignment = Alignment.Center,
        ) {
            val ch = fallbackInitial?.trim()?.take(1)?.uppercase().orEmpty()
            if (ch.isNotEmpty()) {
                Text(
                    text = ch,
                    color = Color.White.copy(alpha = 0.94f),
                    style = MaterialTheme.typography.displayLarge.copy(
                        fontSize = if (sizePx >= 512) 112.sp else 22.sp,
                        fontWeight = FontWeight.Black,
                    ),
                )
            } else {
                Box(
                    modifier = Modifier
                        .fillMaxSize(0.56f)
                        .aspectRatio(1f)
                        .clip(CircleShape)
                        .border(2.dp, accent.copy(alpha = 0.4f), CircleShape),
                    contentAlignment = Alignment.Center,
                ) {
                    Box(
                        modifier = Modifier
                            .fillMaxSize(0.30f)
                            .clip(CircleShape)
                            .background(accent.copy(alpha = 0.4f)),
                    )
                }
            }
        }
    }
}

private fun segment(value: Float, start: Float, end: Float): Float =
    if (end <= start) 1f else ((value - start) / (end - start)).coerceIn(0f, 1f)

private fun easeOutCubic(t: Float): Float {
    val inv = 1f - t.coerceIn(0f, 1f)
    return 1f - inv * inv * inv
}

private fun easeInOutCubic(t: Float): Float {
    val x = t.coerceIn(0f, 1f)
    return if (x < 0.5f) 4f * x * x * x else 1f - ((-2f * x + 2f).let { it * it * it }) / 2f
}

private fun lerpFloat(start: Float, end: Float, fraction: Float): Float =
    start + (end - start) * fraction
