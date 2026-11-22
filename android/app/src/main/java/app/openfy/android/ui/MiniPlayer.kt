package app.openfy.android.ui

import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.tween
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.SkipNext
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.FilledIconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.minimumInteractiveComponentSize
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import app.openfy.android.data.Song
import coil3.compose.AsyncImage
import java.io.File

@Composable
internal fun MiniPlayer(
    song: Song,
    state: PlayerState,
    toggle: () -> Unit,
    next: () -> Unit,
    modifier: Modifier = Modifier,
    shape: Shape = RoundedCornerShape(16.dp),
    startPadding: Dp = 6.dp,
    glassColor: Color? = null,
    expand: () -> Unit
) {
    val colors = OpenfyTheme.colors
    val lilacGlass = glassColor == null && isLilacGlass(colors)
    val material = glassColor == null && OpenfyTheme.material
    val artTint = !lilacGlass && !material
    val translucent = isGlassTranslucent(OpenfyTheme.effects)
    val context = LocalContext.current
    val reduced = rememberReducedMotion()
    val dominant by produceState<Int?>(null, song.artwork, artTint) {
        value = if (artTint) CoverPalette.dominant(context, song.artwork) else null
    }
    val surface by animateColorAsState(Color(CoverPalette.surface(dominant)),
        if (reduced) snap() else tween(300), label = "miniplayer cover tint")
    val size = 44.dp
    val playerBg = glassColor ?: surface
    val lightGlass = lilacGlass && isLightGlass(colors)
    val containerModifier = if (lilacGlass) {
        modifier
            .openfyFocusRing(shape)
            .openfyGlass(shape, colors, GlassLevel.MiniPlayer, translucent)
    } else if (material) {
        Modifier.fillMaxSize().openfyFocusRing(shape, offset = (-2).dp) // inside the Card clip
    } else {
        modifier
            .shadow(10.dp, shape)
            .clip(shape)
            // Glass edge, matching the web and Windows pill: a hairline over the cover or page tint.
            .border(0.5.dp, Color.White.copy(alpha = 0.16f), shape)
    }
    val titleColor = if (lilacGlass || material) colors.text else Color.White
    val artistColor = if (lilacGlass || material) colors.textMuted else Color.White.copy(alpha = 0.7f)
    val coverBg = when {
        lilacGlass -> lilacTileColor(colors)
        material -> colors.surface
        else -> PlayerSurface
    }
    val blurredArtworkUrl = remember(song.artwork, lilacGlass, translucent) {
        if (lilacGlass && translucent) ArtworkUrls.sized(song.artwork, 160) else null
    }
    val playerContent: @Composable () -> Unit = {
        Box(
            containerModifier
                .semantics { contentDescription = "Abrir reproductor" }.clickable(role = Role.Button, onClick = expand)
                .playerSwipe(down = false, onSwipe = expand), contentAlignment = Alignment.CenterStart
        ) {
            if (lilacGlass) {
                // Solid base prevents sharp unblurred list text from bleeding through; on API 31+ a blurred copy
                // of the current artwork adds soft colour behind the protective glass fill without losing contrast.
                Box(Modifier.matchParentSize().background(colors.glassSolid))
                if (blurredArtworkUrl != null) {
                    AsyncImage(
                        model = if (blurredArtworkUrl.startsWith("https:")) blurredArtworkUrl else File(blurredArtworkUrl),
                        contentDescription = null,
                        contentScale = ContentScale.Crop,
                        modifier = Modifier
                            .matchParentSize()
                            .lilacArtworkBlur(24.dp)
                            .alpha(if (lightGlass) 0.22f else 0.24f)
                    )
                }
                if (translucent) {
                    Box(Modifier.matchParentSize().background(glassFillColor(colors, true)))
                    Box(Modifier.matchParentSize().background(glassSpecularSheen(lightGlass)))
                }
            } else if (!material) {
                Box(Modifier.matchParentSize().background(playerBg))
            }
            Row(Modifier.fillMaxWidth().padding(start = startPadding, top = 4.dp, bottom = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                Cover(song.artwork, Modifier.size(size).clip(RoundedCornerShape(if (lilacGlass) 10.dp else Radii.tile)), size, background = coverBg)
                Column(Modifier.weight(1f).padding(start = 10.dp)) {
                    Text(song.title, maxLines = 1, overflow = TextOverflow.Ellipsis, color = titleColor,
                        fontSize = 14.sp, lineHeight = 18.sp, fontWeight = FontWeight.SemiBold)
                    Text(song.artist, maxLines = 1, overflow = TextOverflow.Ellipsis, color = artistColor,
                        fontSize = 12.sp, lineHeight = 16.sp)
                }
                if (material) {
                    FilledIconButton(
                        onClick = toggle,
                        modifier = Modifier.minimumInteractiveComponentSize()
                            .openfyFocusRing(CircleShape, offset = 0.dp).size(34.dp)
                    ) {
                        Icon(if (state.playing) Icons.Default.Pause else Icons.Default.PlayArrow,
                            if (state.playing) "Pausar" else "Reproducir", Modifier.size(20.dp))
                    }
                    ActionIcon(Icons.Default.SkipNext, "Siguiente", tint = colors.text,
                        modifier = Modifier.openfyFocusRing(CircleShape, offset = 0.dp), action = next)
                } else if (lilacGlass) {
                    IconButton(
                        onClick = toggle,
                        modifier = Modifier.sizeIn(minWidth = 48.dp, minHeight = 48.dp).openfyFocusRing(CircleShape, offset = 0.dp)
                    ) {
                        Box(Modifier.size(34.dp).background(colors.accent, CircleShape), contentAlignment = Alignment.Center) {
                            Icon(
                                if (state.playing) Icons.Default.Pause else Icons.Default.PlayArrow,
                                if (state.playing) "Pausar" else "Reproducir",
                                tint = colors.onAccent,
                                modifier = Modifier.size(20.dp)
                            )
                        }
                    }
                    ActionIcon(
                        Icons.Default.SkipNext, "Siguiente", tint = colors.text,
                        modifier = Modifier.openfyFocusRing(CircleShape, offset = 0.dp), action = next
                    )
                } else {
                    ActionIcon(if (state.playing) Icons.Default.Pause else Icons.Default.PlayArrow,
                        if (state.playing) "Pausar" else "Reproducir", tint = PlayerText, action = toggle)
                    ActionIcon(Icons.Default.SkipNext, "Siguiente", tint = PlayerText, action = next)
                }
            }
            val progressTrack = when {
                material -> MaterialTheme.colorScheme.surfaceContainerHighest
                lilacGlass -> colors.overlay.copy(alpha = 0.14f)
                else -> Color.White.copy(alpha = 0.2f)
            }
            val progressFill = if (lilacGlass || material) colors.accent else Color.White
            MiniProgress(
                state.duration,
                progressTrack,
                progressFill,
                Modifier.align(Alignment.BottomCenter).padding(horizontal = 14.dp).fillMaxWidth().height(2.dp).clip(RoundedCornerShape(1.dp))
            )
        }
    }
    if (material) {
        // Elevation and an outline keep the floating card apart from the tonal content scrolling under it.
        Card(modifier, shape = shape, colors = CardDefaults.cardColors(containerColor = colors.raised),
            elevation = CardDefaults.cardElevation(defaultElevation = 3.dp), border = BorderStroke(1.dp, colors.line)) { playerContent() }
    } else playerContent()
}

@Composable
private fun MiniProgress(duration: Long, trackColor: Color, fillColor: Color, modifier: Modifier) {
    val vm: OpenfyViewModel = viewModel()
    val position = vm.position.collectAsStateWithLifecycle()
    Canvas(modifier) {
        val fraction = if (duration > 0) (position.value.toFloat() / duration).coerceIn(0f, 1f) else 0f
        val progress = size.width * fraction
        val from = if (layoutDirection == LayoutDirection.Rtl) size.width - progress else 0f
        drawRect(trackColor)
        drawRect(fillColor, topLeft = Offset(from, 0f), size = Size(progress, size.height))
    }
}
