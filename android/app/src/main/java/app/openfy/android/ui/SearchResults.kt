package app.openfy.android.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.openfy.android.provider.YouTubeVideoItem
import kotlinx.serialization.json.*

private val VideoBadgeBackground = Color.Black.copy(alpha = 0.78f)

/**
 * Cards exist only for artist and album searches. A song search answers `{ songs }`, whose items carry
 * `videoId` and no `id`; treating them as cards crashed the search list on its `id` keys.
 */
fun searchCards(kind: String, result: JsonObject): List<JsonObject> =
    if(kind !in setOf("artists","albums")) emptyList()
    else (result[kind] as? JsonArray).orEmpty().mapNotNull { item ->
        (item as? JsonObject)?.takeIf { ((it["id"] as? JsonPrimitive)?.takeUnless { id -> id is JsonNull }?.contentOrNull) != null }
    }

/** Formats the secondary metadata line for a music video card (`artists · views`). */
internal fun videoSubtitle(artists: List<String>, views: String?): String =
    listOfNotNull(
        artists.filter(String::isNotBlank).joinToString(", ").takeIf(String::isNotBlank),
        views?.takeIf(String::isNotBlank),
    ).joinToString(" · ")

internal fun LazyListScope.videoSearchItems(
    videos: List<YouTubeVideoItem>,
    currentId: String?,
    onPlay: (Int) -> Unit,
) {
    itemsIndexed(
        items = videos,
        key = { _, video -> "search:video:${video.videoId}" },
        contentType = { _, _ -> "video-card" },
    ) { index, video ->
        Box(Modifier.fillMaxWidth().padding(horizontal = Gutter, vertical = 6.dp)) {
            VideoSearchCard(
                video = video,
                playing = currentId == "youtube:${video.videoId}",
                onClick = { onPlay(index) },
            )
        }
    }
}

/**
 * 16:9 music video search result card (thumbnail with duration badge, title, and `artists · views`).
 * Adapts to Material 3, Minimal, Clay, Glass, and Classic themes using OpenfyTheme tokens.
 */
@Composable
internal fun VideoSearchCard(
    video: YouTubeVideoItem,
    playing: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val strings = LocalStrings.current
    val colors = OpenfyTheme.colors
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val isMinimal = OpenfyTheme.isMinimal
    val isGlass = OpenfyTheme.isGlass
    val isMaterial = OpenfyTheme.material
    val clay = OpenfyTheme.clay
    val locale = strings.locale
    val durationText = video.duration?.takeIf { it.isFinite() && it > 0.0 }
        ?.let { formatTrackDuration((it * 1000.0).toLong()) }
        .orEmpty()
    val subtitle = videoSubtitle(video.artists, video.views)
    val playLabel = strings.t("catalog.playVideo", "title" to video.title)
    val nowPlayingLabel = strings.t("player.nowPlaying")

    val thumbShape = when {
        isMinimal -> MinimalPanelShape
        isClay -> clayArtShape(clay)
        else -> RoundedCornerShape(Radii.card)
    }
    val thumbBg = when {
        isMinimal -> minimalArtworkFallbackColor(OpenfyTheme.tokens)
        isClay -> clayArtworkFallbackColor(colors, clay, OpenfyTheme.isDark)
        isGlass -> glassTileColor(OpenfyTheme.style, OpenfyTheme.tokens, colors.raised)
        else -> colors.raised
    }

    val semanticsMod = Modifier.semantics(mergeDescendants = true) {
        contentDescription = playLabel
        if (playing) stateDescription = nowPlayingLabel
    }

    val content: @Composable () -> Unit = {
        Column(
            modifier = Modifier.fillMaxWidth(),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .aspectRatio(16f / 9f)
                    .clip(thumbShape)
                    .background(thumbBg),
            ) {
                Cover(
                    source = video.artwork,
                    modifier = Modifier.fillMaxSize(),
                    sizePx = 512,
                    background = thumbBg,
                )
                if (playing) {
                    Box(
                        modifier = Modifier
                            .align(Alignment.TopStart)
                            .padding(10.dp)
                            .size(32.dp)
                            .clip(CircleShape)
                            .background(colors.accent),
                        contentAlignment = Alignment.Center,
                    ) {
                        Icon(
                            imageVector = Icons.Default.PlayArrow,
                            contentDescription = null,
                            tint = colors.onAccent,
                            modifier = Modifier.size(18.dp),
                        )
                    }
                }
                if (durationText.isNotEmpty()) {
                    Box(
                        modifier = Modifier
                            .align(Alignment.BottomEnd)
                            .padding(8.dp)
                            .clip(RoundedCornerShape(6.dp))
                            .background(VideoBadgeBackground)
                            .padding(horizontal = 6.dp, vertical = 2.dp),
                    ) {
                        Text(
                            text = durationText,
                            color = PlayerText,
                            fontSize = 11.sp,
                            lineHeight = 14.sp,
                            fontWeight = FontWeight.SemiBold,
                            maxLines = 1,
                        )
                    }
                }
            }
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = if (isMinimal) 0.dp else 4.dp),
                verticalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                Text(
                    text = video.title,
                    color = if (playing) colors.accent else colors.text,
                    style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold)
                        .let { if (isMinimal) it.minimalWrapping(locale) else it },
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
                if (subtitle.isNotEmpty()) {
                    Text(
                        text = subtitle,
                        color = colors.textMuted,
                        style = MaterialTheme.typography.bodySmall
                            .let { if (isMinimal) it.minimalWrapping(locale) else it },
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
        }
    }

    when {
        isMinimal -> {
            Column(
                modifier
                    .fillMaxWidth()
                    .minimalFocusRing(MinimalPanelShape, inward = true)
                    .clickable(
                        interactionSource = null,
                        indication = minimalPressIndication(MinimalPanelShape),
                        role = Role.Button,
                        onClick = onClick,
                    )
                    .then(semanticsMod)
                    .padding(vertical = 6.dp),
            ) {
                content()
            }
        }
        isClay -> {
            val cardShape = clayCardShape(clay)
            Box(
                modifier
                    .fillMaxWidth()
                    .clayPressFeedback(clay, cardShape, scaleTarget = 0.98f)
                    .clay(
                        tier = ClayTier.Molded,
                        shape = cardShape,
                        colors = colors,
                        clay = clay,
                        moldedVariant = ClayMoldedVariant.CardLight,
                        focusable = true,
                    )
                    .clickable(role = Role.Button, onClick = onClick)
                    .then(semanticsMod)
                    .padding(10.dp),
            ) {
                content()
            }
        }
        isGlass -> {
            val cardShape = RoundedCornerShape(Radii.feature)
            Box(
                modifier
                    .fillMaxWidth()
                    .motionPressScale(MotionPressTier.Card)
                    .openfyFocusRing(cardShape)
                    .openfyGlass(cardShape, GlassLevel.Surface)
                    .clickable(role = Role.Button, onClick = onClick)
                    .then(semanticsMod)
                    .padding(10.dp),
            ) {
                content()
            }
        }
        isMaterial -> {
            Card(
                onClick = onClick,
                modifier = modifier
                    .fillMaxWidth()
                    .then(semanticsMod),
                shape = RoundedCornerShape(Radii.feature),
                colors = CardDefaults.cardColors(
                    containerColor = MaterialTheme.colorScheme.surfaceContainerLow,
                    contentColor = MaterialTheme.colorScheme.onSurface,
                ),
            ) {
                Box(Modifier.padding(10.dp)) { content() }
            }
        }
        else -> {
            val cardShape = RoundedCornerShape(Radii.card)
            Box(
                modifier
                    .fillMaxWidth()
                    .motionPressScale(MotionPressTier.Card)
                    .clip(cardShape)
                    .background(colors.surface)
                    .clickable(role = Role.Button, onClick = onClick)
                    .then(semanticsMod)
                    .padding(10.dp),
            ) {
                content()
            }
        }
    }
}

sealed class FeaturedSearchResult {
    abstract val title: String
    abstract val subtitle: String
    abstract val artwork: String?
    abstract val themeKey: String
    abstract val isArtist: Boolean

    data class Artist(
        val id: String,
        val name: String,
        override val artwork: String?
    ) : FeaturedSearchResult() {
        override val title: String get() = name
        override val subtitle: String get() = "Artista"
        override val themeKey: String get() = "youtube:$id"
        override val isArtist: Boolean get() = true
    }

    data class Album(
        val id: String,
        override val title: String,
        val artist: String,
        override val artwork: String?
    ) : FeaturedSearchResult() {
        override val subtitle: String get() = if (artist.isNotBlank()) "Álbum · $artist" else "Álbum"
        override val themeKey: String get() = "youtube:album:$id"
        override val isArtist: Boolean get() = false
    }

    data class SongResult(
        val song: app.openfy.android.data.Song
    ) : FeaturedSearchResult() {
        override val title: String get() = song.title
        override val subtitle: String get() = if (song.artist.isNotBlank()) "Canción · ${song.artist}" else "Canción"
        override val artwork: String? get() = song.artwork
        override val themeKey: String get() = song.id
        override val isArtist: Boolean get() = false
    }
}
