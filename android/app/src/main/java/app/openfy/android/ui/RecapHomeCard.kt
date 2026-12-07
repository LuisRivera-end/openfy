package app.openfy.android.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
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
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.openfy.android.recap.RecapPeriod
import app.openfy.android.recap.formatMinutes
import app.openfy.android.recap.formatPeriodReadySubject

private val RecapHomeWidth = 260.dp
private val RecapHomeHeight = 325.dp

private val RecapCardBg = Color(0xFF0D3236)
private val RecapArtBg = Color(0xFF0B262E)
private val RecapMosaicBg = Color(0xFF0B2429)
private val RecapEmeraldGlow = Color(0xFF167A69)
private val RecapPurpleGlow = Color(0xFF5528A3)
private val RecapAccent = Color(0xFF6CF5BA)
private val RecapOnAccent = Color(0xFF062216)
private val RecapAccentAlt = Color(0xFFD5C4FF)
private val RecapSubtitleInk = Color(0xFFC5E6DC)
private val RecapSeenBorder = Color(0x5C8CB2FF)
private val RecapBandMid = Color(0xEB0A2024)
private val RecapBandBot = Color(0xFF0A2024)

@Composable
internal fun RecapHomeCard(
    period: RecapPeriod,
    covers: List<String>,
    seen: Boolean,
    onClick: () -> Unit,
) {
    val strings = LocalStrings.current
    val locale = strings.locale
    val subject = formatPeriodReadySubject(period.id, locale)
    val headline = strings.t("recap.homeCard.readyYear", "year" to subject)
    val subtitle = strings.t("recap.homeCard.subtitle", "minutes" to formatMinutes(period.listenedMs, locale))
    val ctaLabel = strings.t(if (seen) "recap.homeCard.revisit" else "recap.homeCard.view")
    val cardAria = strings.t("recap.homeCard.aria", "title" to headline)

    val cardShape = when {
        OpenfyTheme.isMinimal -> MinimalPanelShape
        OpenfyTheme.material -> MaterialTheme.shapes.large
        OpenfyTheme.isClay -> clayCardShape(OpenfyTheme.clay)
        else -> RoundedCornerShape(Radii.feature)
    }
    val borderColor = if (seen) RecapSeenBorder else RecapAccent
    val borderWidth = if (OpenfyTheme.isClay) 0.dp else 1.5.dp

    Box(
        modifier = Modifier
            .size(RecapHomeWidth, RecapHomeHeight)
            .then(
                if (!seen && OpenfyTheme.style != OpenfyThemeStyle.Clay) {
                    Modifier.shadow(14.dp, cardShape, ambientColor = RecapAccent.copy(alpha = 0.25f), spotColor = RecapAccent.copy(alpha = 0.25f))
                } else {
                    Modifier
                }
            )
            .then(if (OpenfyTheme.isMinimal) Modifier.minimalFocusRing(cardShape, inward = true) else Modifier.openfyFocusRing(cardShape))
            .motionPressScale(MotionPressTier.Card)
            .clip(cardShape)
            .background(RecapCardBg)
            .then(if (borderWidth > 0.dp) Modifier.border(borderWidth, borderColor, cardShape) else Modifier)
            .clickable(role = Role.Button, onClick = onClick)
            .semantics(mergeDescendants = true) {
                contentDescription = "$cardAria. $subtitle. $ctaLabel"
            },
    ) {
        // Upper 1:1 jewel stage with concentric acoustic arcs and 2x2 cover mosaic
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .aspectRatio(1f)
                .background(RecapArtBg)
                .padding(start = 12.dp, top = 12.dp, end = 12.dp, bottom = 24.dp),
            contentAlignment = Alignment.Center,
        ) {
            Canvas(modifier = Modifier.matchParentSize()) {
                drawRect(
                    Brush.radialGradient(
                        colors = listOf(RecapEmeraldGlow, Color.Transparent),
                        center = Offset(size.width * 0.15f, size.height * 0.15f),
                        radius = size.maxDimension * 0.95f,
                    )
                )
                drawRect(
                    Brush.radialGradient(
                        colors = listOf(RecapPurpleGlow, Color.Transparent),
                        center = Offset(size.width * 0.88f, size.height * 0.88f),
                        radius = size.maxDimension * 0.85f,
                    )
                )
                val center = Offset(size.width / 2f, size.height / 2f)
                drawCircle(
                    color = RecapAccent.copy(alpha = if (seen) 0.14f else 0.24f),
                    radius = size.minDimension * 0.37f,
                    center = center,
                    style = Stroke(width = 1.5.dp.toPx()),
                )
                drawCircle(
                    color = RecapAccentAlt.copy(alpha = if (seen) 0.10f else 0.16f),
                    radius = size.minDimension * 0.49f,
                    center = center,
                    style = Stroke(width = 1.dp.toPx()),
                )
            }

            if (!seen) {
                Box(
                    modifier = Modifier
                        .align(Alignment.TopEnd)
                        .padding(4.dp)
                        .size(10.dp)
                        .clip(CircleShape)
                        .background(RecapAccent)
                        .border(2.dp, RecapArtBg, CircleShape),
                )
            }

            // 2x2 Mosaic
            val mosaicShape = RoundedCornerShape(18.dp)
            Box(
                modifier = Modifier
                    .fillMaxWidth(0.76f)
                    .aspectRatio(1f)
                    .shadow(16.dp, mosaicShape)
                    .clip(mosaicShape)
                    .background(RecapMosaicBg)
                    .border(1.5.dp, RecapAccent.copy(alpha = 0.6f), mosaicShape)
                    .padding(7.dp),
            ) {
                Column(
                    modifier = Modifier.fillMaxSize(),
                    verticalArrangement = Arrangement.spacedBy(7.dp),
                ) {
                    repeat(2) { row ->
                        Row(
                            modifier = Modifier.weight(1f).fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(7.dp),
                        ) {
                            repeat(2) { col ->
                                val idx = row * 2 + col
                                val src = covers.getOrNull(idx) ?: covers.firstOrNull()
                                val tileShape = RoundedCornerShape(10.dp)
                                if (src != null) {
                                    Cover(
                                        source = src,
                                        modifier = Modifier.weight(1f).fillMaxHeight().clip(tileShape),
                                        size = 96.dp,
                                        background = RecapCardBg,
                                    )
                                } else {
                                    Box(
                                        modifier = Modifier
                                            .weight(1f)
                                            .fillMaxHeight()
                                            .clip(tileShape)
                                            .background(
                                                Brush.linearGradient(
                                                    listOf(RecapEmeraldGlow.copy(alpha = 0.55f), RecapPurpleGlow.copy(alpha = 0.55f)),
                                                )
                                            ),
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }

        // Bottom info band + CTA pill
        Column(
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .fillMaxWidth()
                .background(
                    Brush.verticalGradient(
                        0.0f to Color.Transparent,
                        0.36f to RecapBandMid,
                        1.0f to RecapBandBot,
                    )
                )
                .padding(start = 14.dp, end = 14.dp, top = 26.dp, bottom = 14.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Text(
                text = headline,
                color = Color.White,
                style = MaterialTheme.typography.titleSmall.copy(
                    fontSize = 16.sp,
                    fontWeight = FontWeight.Bold,
                    lineHeight = 20.sp,
                ),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )

            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Text(
                    text = subtitle,
                    color = RecapSubtitleInk,
                    style = MaterialTheme.typography.bodySmall.copy(
                        fontSize = 11.sp,
                        fontWeight = FontWeight.SemiBold,
                        letterSpacing = (-0.15).sp,
                    ),
                    modifier = Modifier.weight(1f),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )

                Box(
                    modifier = Modifier
                        .heightIn(min = 32.dp)
                        .clip(CircleShape)
                        .background(if (seen) Color.White.copy(alpha = 0.08f) else RecapAccent)
                        .then(
                            if (seen) Modifier.border(1.5.dp, Color.White.copy(alpha = 0.38f), CircleShape)
                            else Modifier
                        )
                        .padding(horizontal = 11.dp, vertical = 6.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    Text(
                        text = ctaLabel,
                        color = if (seen) Color.White else RecapOnAccent,
                        style = MaterialTheme.typography.labelMedium.copy(
                            fontSize = 12.sp,
                            fontWeight = FontWeight.Bold,
                        ),
                        maxLines = 1,
                    )
                }
            }
        }
    }
}
