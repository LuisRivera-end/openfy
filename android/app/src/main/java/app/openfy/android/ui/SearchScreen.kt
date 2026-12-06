@file:OptIn(
    androidx.compose.foundation.ExperimentalFoundationApi::class,
    androidx.compose.foundation.layout.ExperimentalLayoutApi::class
)
package app.openfy.android.ui

import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.coerceAtLeast
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.openfy.android.data.Song
import kotlinx.serialization.json.*

internal fun LazyListScope.searchItems(vm: OpenfyViewModel,search: SearchState,tracks: List<Song>,songMap: Map<String,Song>,
    currentId: String?,onSongActions: (Song)->Unit) {
    stickyHeader(key="search:controls") {
        val colors = OpenfyTheme.colors
        val lilac = OpenfyTheme.isGlass
        val minimal = OpenfyTheme.isMinimal
        // Read only inside the atmosphere's draw block: scrolling redraws the header without recomposing it.
        val topY = remember { mutableFloatStateOf(0f) }
        val headerBg = when {
            minimal -> Modifier.background(colors.bg).openfyHairline(colors.line, HairlineEdge.Bottom)
            lilac -> Modifier.onGloballyPositioned { topY.floatValue = it.positionInRoot().y }
                .background(colors.bg).glassAtmosphere(OpenfyTheme.style, OpenfyTheme.tokens, yOffsetPx = { topY.floatValue })
            else -> Modifier.background(colors.bg)
        }
        Column(Modifier.fillMaxWidth().then(headerBg).padding(horizontal=Gutter).padding(top=if (minimal) 12.dp else 4.dp, bottom=if (minimal) 6.dp else 0.dp)) {
            val strings = LocalStrings.current
            val categories = remember(strings) {
                listOf(
                    "songs" to strings.t("search.songs"),
                    "artists" to strings.t("search.artists"),
                    "albums" to strings.t("search.albums"),
                    "videos" to strings.t("search.videos"),
                )
            }
            SearchPill(search.query,{ vm.query(it) },"¿Qué quieres escuchar?",Modifier.fillMaxWidth(),
                height=52.dp,clearLabel="Borrar búsqueda")
            if (OpenfyTheme.style == OpenfyThemeStyle.Clay) {
                FlowRow(
                    Modifier.fillMaxWidth().padding(top = 8.dp, bottom = 6.dp).selectableGroup(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    categories.forEach { (kind,label) ->
                        PillChip(label,search.kind==kind) { if(search.kind!=kind) vm.query(search.query,kind) }
                    }
                }
            } else {
                Row(
                    Modifier.horizontalScroll(rememberScrollState()).selectableGroup(),
                    horizontalArrangement=Arrangement.spacedBy(8.dp)
                ) {
                    categories.forEach { (kind,label) ->
                        PillChip(label,search.kind==kind) { if(search.kind!=kind) vm.query(search.query,kind) }
                    }
                }
            }
        }
    }
    if(search.query.trim().length<2) {
        gutterItem("search:prompt") {
            Text(
                if(search.query.isBlank()) "Escribe el nombre de una canción, artista o álbum."
                else "Escribe al menos dos caracteres.",
                Modifier.padding(top=16.dp),color=OpenfyTheme.colors.textMuted,style=MaterialTheme.typography.bodyMedium
            )
        }
        return
    }
    if(search.pending) {
        skeletons("search:loading")
        return
    }
    val isSongSearch=search.kind=="songs"
    val isVideoSearch=search.kind=="videos"
    val hasResults=when {
        isSongSearch -> tracks.isNotEmpty()
        isVideoSearch -> search.videos.isNotEmpty()
        else -> search.cards.isNotEmpty()
    }
    val error=search.error
    if(!hasResults) {
        when {
            error!=null -> gutterItem("search:error") { Retry(error,vm::retrySearch) }
            search.loading -> skeletons("search:loading")
            else -> gutterItem("search:no-results") {
                Empty("Sin resultados","Prueba con otro título o nombre.")
            }
        }
        return
    }

    if(isSongSearch) {
        val featured = tracks.firstOrNull()?.let { FeaturedSearchResult.SongResult(it) }
        val remainingTracks = tracks.drop(1)
        if (featured != null) {
            gutterItem("search:featured-title") { SectionTitle("Resultado más relevante") }
            item(key = "search:featured:${featured.themeKey}") {
                Box(Modifier.padding(horizontal = Gutter)) {
                    FeaturedCard(featured, vm, onPlay = { vm.playFeatured(featured, tracks) }, onClick = { vm.play(featured.song, tracks) })
                }
            }
        }
        if (remainingTracks.isNotEmpty()) {
            songItems(remainingTracks, songMap, currentId, { vm.play(it, tracks) }, onSongActions, keyPrefix = "search:song")
        }
    } else if (isVideoSearch) {
        videoSearchItems(search.videos, currentId) { index ->
            vm.playVideos(search.videos, index)
        }
    } else {
        val isArtist = search.kind == "artists"
        val kind = if(isArtist) "artist" else "album"
        val firstCard = search.cards.firstOrNull()
        val featured = firstCard?.let { card ->
            val id = card.getValue("id").jsonPrimitive.content
            if (isArtist) {
                val name = (card["name"] ?: card["title"])?.jsonPrimitive?.content.orEmpty()
                FeaturedSearchResult.Artist(id, name, card["artwork"]?.jsonPrimitive?.contentOrNull)
            } else {
                val title = card["title"]?.jsonPrimitive?.content.orEmpty()
                val artistName = (card["artists"] as? JsonArray).orEmpty().mapNotNull {
                    (it as? JsonObject)?.get("name")?.jsonPrimitive?.contentOrNull
                }.joinToString(", ")
                FeaturedSearchResult.Album(id, title, artistName, card["artwork"]?.jsonPrimitive?.contentOrNull)
            }
        }
        val remainingCards = search.cards.drop(1)
        if (featured != null) {
            gutterItem("search:featured-title") { SectionTitle("Resultado más relevante") }
            item(key = "search:featured:${featured.themeKey}") {
                Box(Modifier.padding(horizontal = Gutter)) {
                    FeaturedCard(featured, vm,
                        onPlay = { vm.playFeatured(featured) },
                        onClick = {
                            if (featured is FeaturedSearchResult.Artist) vm.openRemote("artist", featured.id, featured.name)
                            else if (featured is FeaturedSearchResult.Album) vm.openRemote("album", featured.id, featured.title)
                        }
                    )
                }
            }
        }
        if (remainingCards.isNotEmpty()) {
            gutterItems(remainingCards.chunked(2), key = { "search:$kind:${it.first().getValue("id").jsonPrimitive.content}" }) {
                SearchCardPair(it, kind, vm::openRemote)
            }
        }
    }
    when {
        error!=null -> gutterItem("search:page-error") { Retry(error,vm::retrySearch) }
        search.loading -> gutterItem("search:page-loading") {
            Box(Modifier.fillMaxWidth().padding(16.dp),contentAlignment=Alignment.Center) {
                CircularProgressIndicator(Modifier.size(24.dp).semantics {
                    contentDescription="Cargando más resultados"
                },strokeWidth=2.dp)
            }
        }
    }
}

@Composable
private fun SearchCardPair(cards: List<JsonObject>,kind: String,open: (String,String,String)->Unit) {
    val colors=OpenfyTheme.colors
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val isMinimal = OpenfyTheme.isMinimal
    val clay = OpenfyTheme.clay
    val lilac = OpenfyTheme.isGlass
    val locale = LocalStrings.current.locale
    val shape=if(kind=="artist") CircleShape else if (isMinimal) RoundedCornerShape(MinimalPanelRadius) else if (isClay) clayArtShape(clay) else RoundedCornerShape(Radii.card)
    BoxWithConstraints(Modifier.fillMaxWidth()) {
        val gap=if(lilac || isClay) 12.dp else 16.dp
        val size=((maxWidth-gap)/2).coerceAtLeast(1.dp)
        Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.spacedBy(gap)) {
            cards.forEach { card ->
                val id=card.getValue("id").jsonPrimitive.content
                val name=(card["name"] ?: card["title"])?.jsonPrimitive?.content.orEmpty()
                if (isMinimal) {
                    Column(
                        Modifier.weight(1f).padding(bottom = 16.dp)
                            .minimalFocusRing(MinimalPanelShape, inward = true)
                            .clickable(
                                interactionSource = null,
                                indication = minimalPressIndication(MinimalPanelShape),
                                onClick = { open(kind, id, name) }
                            ),
                        verticalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        Cover(card["artwork"]?.jsonPrimitive?.contentOrNull,
                            Modifier.fillMaxWidth().aspectRatio(1f).clip(shape), size, background = minimalArtworkFallbackColor(OpenfyTheme.tokens))
                        Text(name, color = colors.text, maxLines = 2, overflow = TextOverflow.Ellipsis,
                            style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold).minimalWrapping(locale))
                    }
                } else if (isClay) {
                    val cardShape = clayCardShape(clay)
                    Column(
                        Modifier.weight(1f).padding(bottom=12.dp)
                            .clayPressFeedback(clay, cardShape, scaleTarget = 0.97f)
                            .clay(
                                tier = ClayTier.Molded,
                                shape = cardShape,
                                colors = colors,
                                clay = clay,
                                moldedVariant = ClayMoldedVariant.CardLight,
                                focusable = true
                            )
                            .clickable { open(kind,id,name) }.padding(8.dp),
                        verticalArrangement=Arrangement.spacedBy(8.dp)
                    ) {
                        Cover(card["artwork"]?.jsonPrimitive?.contentOrNull,
                            Modifier.fillMaxWidth().aspectRatio(1f).clip(shape),size,background=clayArtworkFallbackColor(colors, clay, OpenfyTheme.isDark))
                        Text(name,color=colors.text,maxLines=2,overflow=TextOverflow.Ellipsis,style=MaterialTheme.typography.bodyMedium.copy(fontWeight=FontWeight.SemiBold))
                    }
                } else if (lilac) {
                    val cardShape = RoundedCornerShape(Radii.feature)
                    Column(
                        Modifier.weight(1f).padding(bottom=12.dp).openfyFocusRing(cardShape)
                            .openfyGlass(cardShape, GlassLevel.Surface)
                            .clickable { open(kind,id,name) }.padding(8.dp),
                        verticalArrangement=Arrangement.spacedBy(8.dp)
                    ) {
                        Cover(card["artwork"]?.jsonPrimitive?.contentOrNull,
                            Modifier.fillMaxWidth().aspectRatio(1f).clip(shape),size,background=glassTileColor(OpenfyTheme.style, OpenfyTheme.tokens, colors.raised))
                        Text(name,color=colors.text,maxLines=2,overflow=TextOverflow.Ellipsis,style=MaterialTheme.typography.titleSmall)
                    }
                } else {
                    Column(
                        Modifier.weight(1f).padding(bottom=16.dp).clickable { open(kind,id,name) },
                        verticalArrangement=Arrangement.spacedBy(8.dp)
                    ) {
                        Cover(card["artwork"]?.jsonPrimitive?.contentOrNull,
                            Modifier.fillMaxWidth().aspectRatio(1f).clip(shape),size,background=colors.raised)
                        Text(name,maxLines=2,overflow=TextOverflow.Ellipsis,style=MaterialTheme.typography.titleSmall)
                    }
                }
            }
            if(cards.size==1) Spacer(Modifier.weight(1f))
        }
    }
}

@Composable
private fun FeaturedCard(
    featured: FeaturedSearchResult,
    vm: OpenfyViewModel,
    onClick: () -> Unit,
    onPlay: () -> Unit
) {
    val appColors = OpenfyTheme.colors
    if (OpenfyTheme.isMinimal) {
        val locale = LocalStrings.current.locale
        val imageShape = if (featured.isArtist) CircleShape else MinimalPanelShape
        Column(Modifier.fillMaxWidth()) {
            Row(
                Modifier
                    .fillMaxWidth()
                    .minimalFocusRing(MinimalPanelShape, inward = true)
                    .clickable(
                        interactionSource = null,
                        indication = minimalPressIndication(MinimalPanelShape),
                        onClickLabel = "Abrir ${featured.title}",
                        role = Role.Button,
                        onClick = onClick
                    )
                    .semantics(mergeDescendants = true) {
                        contentDescription = "${featured.subtitle}: ${featured.title}"
                    }
                    .padding(vertical = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(16.dp)
            ) {
                Cover(featured.artwork, Modifier.size(88.dp).clip(imageShape), 88.dp, background = minimalArtworkFallbackColor(OpenfyTheme.tokens))
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(
                        featured.title,
                        color = appColors.text,
                        style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.SemiBold).minimalWrapping(locale),
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis
                    )
                    Text(
                        featured.subtitle,
                        color = appColors.textMuted,
                        style = MaterialTheme.typography.bodyMedium.minimalWrapping(locale),
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                }
                Box(
                    Modifier
                        .size(48.dp)
                        .minimalFocusRing(MinimalControlShape, inward = false)
                        .clip(MinimalControlShape)
                        .background(appColors.accent, MinimalControlShape)
                        .clickable(
                            interactionSource = null,
                            indication = null,
                            role = Role.Button,
                            onClick = onPlay
                        )
                        .semantics { contentDescription = "Reproducir ${featured.title}" },
                    contentAlignment = Alignment.Center
                ) {
                    Icon(
                        Icons.Default.PlayArrow,
                        contentDescription = null,
                        tint = appColors.onAccent,
                        modifier = Modifier.size(26.dp)
                    )
                }
            }
            MinimalHairlineDivider(appColors.line)
        }
        return
    }
    val context = LocalContext.current
    val artistId = (featured as? FeaturedSearchResult.Artist)?.id
    val theme = (if (artistId != null) vm.artistThemes["youtube:$artistId"] else null)
        ?: featured.artwork?.let { vm.artistThemes[it] }
        ?: NEUTRAL
    LaunchedEffect(artistId, featured.artwork) {
        vm.loadSearchTheme(context, artistId, featured.artwork)
    }
    val colors = remember(theme) { ArtistPageColors(theme) }
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val clay = OpenfyTheme.clay
    val reduced = LocalReducedMotion.current
    val tintSpec = if (reduced) snap<Color>() else tween<Color>(280)
    val animatedBase = animateColorAsState(colors.base, tintSpec, label = "featuredBase")
    val animatedDeep = animateColorAsState(colors.deep, tintSpec, label = "featuredDeep")
    val shape = if (isClay) clayCardShape(clay) else RoundedCornerShape(Radii.feature)
    val cardModifier = if (isClay) {
        val eff = clayEffectivePalette(appColors, clay, OpenfyTheme.isDark, tinted = true, darkFallbackColors = OpenfyTheme.darkColors, darkFallbackClay = OpenfyTheme.darkClay)
        Modifier
            .fillMaxWidth()
            .clayPressFeedback(eff.clay, shape, scaleTarget = 0.97f)
            .clay(
                tier = ClayTier.Molded,
                shape = shape,
                colors = eff.colors,
                clay = eff.clay,
                moldedVariant = ClayMoldedVariant.Surface,
                backgroundColor = Color.Transparent,
                backgroundBrush = { Brush.verticalGradient(listOf(animatedBase.value, animatedDeep.value)) },
                tinted = true,
                focusable = true
            )
    } else {
        val shadowMod = if (isLightGlass(OpenfyTheme.style, OpenfyTheme.isDark)) {
            val shadowTint = glassShadowColor(OpenfyTheme.style, OpenfyTheme.tokens)
            Modifier.shadow(6.dp, shape, ambientColor = shadowTint, spotColor = shadowTint)
        } else Modifier
        Modifier
            .fillMaxWidth()
            .openfyFocusRing(shape)
            .then(shadowMod)
            .clip(shape)
            .drawBehind { drawRect(Brush.verticalGradient(listOf(animatedBase.value, animatedDeep.value))) }
    }

    Box(
        cardModifier
            .clickable(onClickLabel = "Abrir ${featured.title}", role = Role.Button, onClick = onClick)
            .semantics(mergeDescendants = true) {
                contentDescription = "${featured.subtitle}: ${featured.title}"
            }
            .padding(20.dp)
    ) {
        Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            val imageShape = if (featured.isArtist) CircleShape else if (isClay) clayArtShape(clay) else RoundedCornerShape(Radii.card)
            Cover(featured.artwork, Modifier.size(120.dp).clip(imageShape), 120.dp, background = colors.surface)

            Row(
                Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.Bottom,
                horizontalArrangement = Arrangement.SpaceBetween
            ) {
                Column(Modifier.weight(1f).padding(end = 12.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(
                        featured.title,
                        color = if (isClay) TintedPageText else Color.White,
                        style = MaterialTheme.typography.headlineMedium.copy(fontSize = 28.sp, fontWeight = FontWeight.Bold),
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis
                    )
                    Text(
                        featured.subtitle,
                        color = ArtistSecondaryText,
                        style = MaterialTheme.typography.bodyMedium
                    )
                }

                if (isClay) {
                    val eff = clayEffectivePalette(appColors, clay, OpenfyTheme.isDark, tinted = true, darkFallbackColors = OpenfyTheme.darkColors, darkFallbackClay = OpenfyTheme.darkClay)
                    // Page-level primary "Reproducir": accent-filled molded circle (NO gloss, NO bounce glow).
                    Box(
                        Modifier
                            .size(56.dp)
                            .clayPressFeedback(eff.clay, CircleShape, scaleTarget = 0.97f)
                            .clay(
                                tier = ClayTier.Molded,
                                shape = CircleShape,
                                colors = eff.colors,
                                clay = eff.clay,
                                moldedVariant = ClayMoldedVariant.Accent,
                                tinted = true,
                                focusable = true
                            )
                            .clickable(role = Role.Button, onClick = onPlay)
                            .semantics { contentDescription = "Reproducir ${featured.title}" },
                        contentAlignment = Alignment.Center
                    ) {
                        Icon(
                            Icons.Default.PlayArrow,
                            contentDescription = null,
                            tint = eff.colors.onAccent,
                            modifier = Modifier.size(32.dp)
                        )
                    }
                } else {
                    val playBg = Color.White
                    val playInk = colors.deep
                    IconButton(
                        onClick = onPlay,
                        modifier = Modifier
                            .size(56.dp)
                            .background(playBg, CircleShape)
                            .semantics { contentDescription = "Reproducir ${featured.title}" }
                    ) {
                        Icon(
                            Icons.Default.PlayArrow,
                            contentDescription = null,
                            tint = playInk,
                            modifier = Modifier.size(32.dp)
                        )
                    }
                }
            }
        }
    }
}
