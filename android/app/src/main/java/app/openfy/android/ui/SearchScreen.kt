@file:OptIn(
    androidx.compose.foundation.ExperimentalFoundationApi::class,
    androidx.compose.foundation.layout.ExperimentalLayoutApi::class
)
package app.openfy.android.ui

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.EnterTransition
import androidx.compose.animation.ExitTransition
import androidx.compose.animation.expandVertically
import androidx.compose.animation.shrinkVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.core.MutableTransitionState
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.rounded.NorthWest
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.History
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.Mic
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.window.Popup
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
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.coerceAtLeast
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.openfy.android.data.Song
import kotlinx.serialization.json.*

private fun searchText(strings: OpenfyStrings, key: String, fallback: String): String =
    strings.t(key).takeUnless { it == key } ?: fallback

@Composable
private fun SearchField(vm: OpenfyViewModel, query: String) {
    val strings = LocalStrings.current
    val focus = LocalFocusManager.current
    val keyboard = LocalSoftwareKeyboardController.current
    val suggestions by vm.searchSuggestions.collectAsState()
    var focused by remember { mutableStateOf(false) }
    // The arrow only edits the field. Keep the current results until typing resumes or IME search.
    var draft by remember(query) { mutableStateOf<String?>(null) }
    DisposableEffect(vm) { onDispose { vm.clearSuggestions() } }
    SearchPill(
        draft ?: query,
        { draft = null; vm.query(it) },
        searchText(strings, "search.youtubePlaceholder", "¿Qué quieres escuchar?"),
        Modifier.fillMaxWidth().onFocusChanged { focused = it.isFocused },
        height = 52.dp,
        clearLabel = "Borrar búsqueda",
        onSubmit = {
            draft?.let(vm::pickSuggestion) ?: vm.submitSearch()
            draft = null
        }
    )
    val terms = if (focused && draft == null) suggestions else emptyList()
    val visibility = remember { MutableTransitionState(false) }
    visibility.targetState = terms.isNotEmpty()
    if (visibility.currentState || visibility.targetState || !visibility.isIdle) {
        val reduced = LocalReducedMotion.current
        // Anchor to the bottom edge of the field without measuring the popup as header content.
        BoxWithConstraints(Modifier.fillMaxWidth()) {
            val width = maxWidth
            Popup(onDismissRequest = vm::clearSuggestions) {
                AnimatedVisibility(
                    visibleState = visibility,
                    enter = if (reduced) EnterTransition.None else fadeIn(tween(140)) + expandVertically(tween(140), Alignment.Top),
                    exit = if (reduced) ExitTransition.None else fadeOut(tween(100)) + shrinkVertically(tween(100), Alignment.Top)
                ) {
                    // Retain the rows during the exit transition.
                    val rows = remember { mutableStateOf(terms) }
                    if (terms.isNotEmpty()) rows.value = terms
                    SuggestionCard(rows.value, Modifier.width(width), onPick = {
                        vm.pickSuggestion(it)
                        keyboard?.hide()
                        focus.clearFocus()
                    }, onFill = {
                        draft = it.take(200)
                        vm.clearSuggestions()
                    })
                }
            }
        }
    }
}

@Composable
private fun SuggestionCard(terms: List<String>, modifier: Modifier, onPick: (String) -> Unit, onFill: (String) -> Unit) {
    val strings = LocalStrings.current
    val colors = OpenfyTheme.colors
    val shape = when {
        OpenfyTheme.isMinimal -> RoundedCornerShape(MinimalPanelRadius)
        OpenfyTheme.style == OpenfyThemeStyle.Clay -> clayCardShape(OpenfyTheme.clay)
        else -> RoundedCornerShape(Radii.feature)
    }
    Surface(
        modifier = modifier.semantics { contentDescription = strings.t("search.suggestions") },
        shape = shape,
        color = if (OpenfyTheme.isGlass) colors.glassSolid else colors.raised,
        border = BorderStroke(androidx.compose.ui.unit.Dp.Hairline, colors.line)
    ) {
        Column(Modifier.verticalScroll(rememberScrollState())) {
            terms.forEach { term ->
                Row(
                    Modifier.fillMaxWidth().heightIn(min = 48.dp)
                        .clickable(onClickLabel = strings.t("search.suggestionItem", "term" to term), role = Role.Button) { onPick(term) }
                        .padding(start = 14.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Icon(Icons.Rounded.Search, null, Modifier.size(20.dp), tint = colors.textMuted)
                    Text(term, Modifier.weight(1f).padding(start = 12.dp), color = colors.text,
                        style = MaterialTheme.typography.bodyLarge, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    IconButton(onClick = { onFill(term) }, modifier = Modifier.size(48.dp)) {
                        Icon(Icons.Rounded.NorthWest, "${strings.t("common.edit")} «$term»", tint = colors.textMuted)
                    }
                }
            }
        }
    }
}

internal fun LazyListScope.searchItems(
    vm: OpenfyViewModel,
    search: SearchState,
    tracks: List<Song>,
    songMap: Map<String,Song>,
    currentId: String?,
    onSongActions: (Song)->Unit,
    onSelectCategory: (String) -> Unit = vm::selectSearchCategory,
) {
    stickyHeader(key="search:controls") {
        val colors = OpenfyTheme.colors
        val lilac = OpenfyTheme.isGlass
        val minimal = OpenfyTheme.isMinimal
        val strings = LocalStrings.current
        // Read only inside the atmosphere's draw block: scrolling redraws the header without recomposing it.
        val topY = remember { mutableFloatStateOf(0f) }
        val headerBg = when {
            minimal -> Modifier.background(colors.bg).openfyHairline(colors.line, HairlineEdge.Bottom)
            lilac -> Modifier.onGloballyPositioned { topY.floatValue = it.positionInRoot().y }
                .background(colors.bg).glassAtmosphere(OpenfyTheme.style, OpenfyTheme.tokens, yOffsetPx = { topY.floatValue })
            else -> Modifier.background(colors.bg)
        }
        val categories = listOf(
            "all" to searchText(strings, "search.catAll", "Todo"),
            "songs" to searchText(strings, "search.songs", "Canciones"),
            "artists" to searchText(strings, "search.artists", "Artistas"),
            "albums" to searchText(strings, "search.albums", "Álbumes"),
            "videos" to searchText(strings, "search.videos", "Vídeos"),
        )
        Column(Modifier.fillMaxWidth().then(headerBg).padding(horizontal=Gutter).padding(top=if (minimal) 12.dp else 4.dp, bottom=if (minimal) 6.dp else 0.dp)) {
            var recognizing by remember { mutableStateOf(false) }
            val focus = LocalFocusManager.current
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) { SearchField(vm, search.query) }
                IconButton(onClick = {
                    focus.clearFocus()
                    vm.clearSuggestions()
                    recognizing = true
                }, modifier = Modifier.size(48.dp)) {
                    Icon(Icons.Rounded.Mic, strings.t("android.recognition.title"), tint = colors.text)
                }
            }
            if (recognizing) RecognitionSheet(vm) { recognizing = false }
            if (OpenfyTheme.style == OpenfyThemeStyle.Clay) {
                FlowRow(
                    Modifier.fillMaxWidth().padding(top = 8.dp, bottom = 6.dp).selectableGroup(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    categories.forEach { (kind,label) ->
                        PillChip(label,search.kind==kind) { if(search.kind!=kind) onSelectCategory(kind) }
                    }
                }
            } else {
                Row(
                    Modifier.horizontalScroll(rememberScrollState()).selectableGroup(),
                    horizontalArrangement=Arrangement.spacedBy(8.dp)
                ) {
                    categories.forEach { (kind,label) ->
                        PillChip(label,search.kind==kind) { if(search.kind!=kind) onSelectCategory(kind) }
                    }
                }
            }
        }
    }
    if(search.query.trim().length<2) {
        gutterItem("search:prompt") {
            val strings = LocalStrings.current
            val recent by vm.recentSearches.collectAsState()
            if (search.query.isBlank() && recent.isNotEmpty()) RecentSearchList(vm, recent)
            else             Text(
                strings.t(if (search.query.isBlank()) "search.songPrompt" else "search.minimumQuery"),
                Modifier.padding(top=16.dp),color=OpenfyTheme.colors.textMuted,style=MaterialTheme.typography.bodyMedium
            )
        }
        return
    }
    if(search.pending) {
        skeletons("search:loading")
        return
    }
    if (search.kind == "all") {
        searchOverviewItems(vm, search, tracks, songMap, currentId, onSongActions, onSelectCategory)
        return
    }
    val isSongSearch = search.kind == "songs"
    val isVideoSearch = search.kind == "videos"
    val bucket = when (search.kind) {
        "songs" -> search.songBucket
        "artists" -> search.artistBucket
        "videos" -> search.videoBucket
        else -> search.albumBucket
    }
    val hasResults = when {
        isSongSearch -> tracks.isNotEmpty()
        isVideoSearch -> search.videos.isNotEmpty()
        else -> bucket.items.isNotEmpty()
    }
    val error = bucket.error
    if(!hasResults) {
        when {
            error != null -> gutterItem("search:error") {
                Retry(error, if (bucket.expired) "Actualizar búsqueda" else "Reintentar") { vm.retrySearch(search.kind) }
            }
            bucket.loading || bucket.status == SearchBucketStatus.Idle -> skeletons("search:loading")
            else -> gutterItem("search:no-results") {
                Empty("Sin resultados","Prueba con otro título o nombre.")
            }
        }
        return
    }

    when {
        isSongSearch -> {
            songItems(
                tracks, songMap, currentId, { vm.recordSearch(); vm.play(it, tracks) }, onSongActions,
                keyPrefix = "search:song", onFavorite = vm::favorite,
                swipe = SongSwipe(onQueue = { vm.queue(it) }, leading = SongSwipeLeft.Favorite { vm.favorite(it) })
            )
        }
        isVideoSearch -> {
            videoSearchItems(search.videos, currentId) { vm.recordSearch(); vm.playVideos(search.videos, it) }
        }
        else -> {
            val kind = if (search.kind == "artists") "artist" else "album"
            val cards = if (search.kind == "artists") search.artists else search.albums
            gutterItems(cards.chunked(2), key = { "search:$kind:${it.first().getValue("id").jsonPrimitive.content}" }) {
                SearchCardPair(it, kind, vm::openSearchResult)
            }
        }
    }
    when {
        error != null -> gutterItem("search:page-error") {
            Retry(error, if (bucket.expired) "Actualizar búsqueda" else "Reintentar") { vm.retrySearch(search.kind) }
        }
        bucket.loading -> gutterItem("search:page-loading") {
            Box(Modifier.fillMaxWidth().padding(16.dp),contentAlignment=Alignment.Center) {
                CircularProgressIndicator(Modifier.size(24.dp).semantics {
                    contentDescription="Cargando más resultados"
                },strokeWidth=2.dp)
            }
        }
        bucket.cursor == null -> gutterItem("search:page-end") {
            val label = when (search.kind) {
                "songs" -> "canciones"
                "artists" -> "artistas"
                "videos" -> "vídeos"
                else -> "álbumes"
            }
            Text(
                "No hay más $label para esta búsqueda.",
                Modifier.padding(vertical = 12.dp),
                color = OpenfyTheme.colors.textMuted,
                style = MaterialTheme.typography.bodySmall
            )
        }
    }
}

private fun LazyListScope.searchOverviewItems(
    vm: OpenfyViewModel,
    search: SearchState,
    tracks: List<Song>,
    songMap: Map<String, Song>,
    currentId: String?,
    onSongActions: (Song) -> Unit,
    onSelectCategory: (String) -> Unit,
) {
    gutterItem("search:featured-title") {
        val strings = LocalStrings.current
        SectionTitle(searchText(strings, "search.featured", "Resultado más relevante"))
    }
    when {
        !search.settled -> gutterItem("search:featured-loading") {
            val strings = LocalStrings.current
            SearchLoadingNote(searchText(strings, "search.searchingMatches", "Buscando coincidencias…"))
        }
        search.featured != null -> {
            val featured = search.featured!!
            item(key = "search:featured:${featured.themeKey}") {
                Box(Modifier.padding(horizontal = Gutter)) {
                    FeaturedCard(
                        featured,
                        vm,
                        onPlay = { vm.recordSearch(); vm.playFeatured(featured, tracks) },
                        onClick = {
                            vm.recordSearch()
                            when (featured) {
                                is FeaturedSearchResult.SongResult -> vm.play(featured.song, tracks)
                                is FeaturedSearchResult.Artist -> vm.openRemote("artist", featured.id, featured.name)
                                is FeaturedSearchResult.Album -> vm.openRemote("album", featured.id, featured.title)
                            }
                        }
                    )
                }
            }
        }
        else -> gutterItem("search:featured-empty") {
            val strings = LocalStrings.current
            Text(
                searchText(strings, "search.noMatches", "No hay coincidencias disponibles. Prueba con otra búsqueda."),
                color = OpenfyTheme.colors.textMuted,
                style = MaterialTheme.typography.bodyMedium
            )
        }
    }

    gutterItem("search:all:songs-title") {
        val strings = LocalStrings.current
        SearchSectionHeader(
            title = searchText(strings, "search.songs", "Canciones"),
            actionLabel = searchText(strings, "search.seeAllFem", "Ver todas"),
            onAction = { onSelectCategory("songs") }
        )
    }
    val previewSongs = tracks.take(4)
    if (previewSongs.isNotEmpty()) {
        songItems(
            previewSongs, songMap, currentId, { vm.recordSearch(); vm.play(it, tracks) }, onSongActions,
            keyPrefix = "search:all:song", onFavorite = vm::favorite,
            swipe = SongSwipe(onQueue = { vm.queue(it) }, leading = SongSwipeLeft.Favorite { vm.favorite(it) })
        )
    }
    searchOverviewStatus("songs", search.songBucket, "canciones", previewSongs.isEmpty()) { vm.retrySearch("songs") }

    gutterItem("search:all:artists-title") {
        val strings = LocalStrings.current
        SearchSectionHeader(
            title = searchText(strings, "search.artists", "Artistas"),
            actionLabel = searchText(strings, "search.seeAll", "Ver todos"),
            onAction = { onSelectCategory("artists") }
        )
    }
    val previewArtists = search.artists.take(6)
    if (previewArtists.isNotEmpty()) {
        item(key = "search:all:artists-rail") {
            Cards(previewArtists, "artist", vm::openSearchResult)
        }
    }
    searchOverviewStatus("artists", search.artistBucket, "artistas", previewArtists.isEmpty()) { vm.retrySearch("artists") }

    gutterItem("search:all:albums-title") {
        val strings = LocalStrings.current
        SearchSectionHeader(
            title = searchText(strings, "search.albums", "Álbumes"),
            actionLabel = searchText(strings, "search.seeAll", "Ver todos"),
            onAction = { onSelectCategory("albums") }
        )
    }
    val previewAlbums = search.albums.take(6)
    if (previewAlbums.isNotEmpty()) {
        item(key = "search:all:albums-rail") {
            Cards(previewAlbums, "album", vm::openSearchResult, showYear = true)
        }
    }
    searchOverviewStatus("albums", search.albumBucket, "álbumes", previewAlbums.isEmpty()) { vm.retrySearch("albums") }
}

private fun <T> LazyListScope.searchOverviewStatus(
    kind: String,
    bucket: SearchBucket<T>,
    pluralLabel: String,
    empty: Boolean,
    onRetry: () -> Unit,
) {
    when {
        bucket.status == SearchBucketStatus.Idle || bucket.loading -> gutterItem("search:all:$kind-status") {
            SearchLoadingNote("Buscando $pluralLabel…")
        }
        bucket.error != null -> gutterItem("search:all:$kind-status") {
            Retry(bucket.error, if (bucket.expired) "Actualizar búsqueda" else "Reintentar", onRetry)
        }
        empty -> gutterItem("search:all:$kind-status") {
            Text(
                "No hay $pluralLabel que coincidan. Prueba con otro título o artista.",
                color = OpenfyTheme.colors.textMuted,
                style = MaterialTheme.typography.bodySmall
            )
        }
    }
}

@Composable
private fun RecentSearchList(vm: OpenfyViewModel, terms: List<String>) {
    val strings = LocalStrings.current
    val colors = OpenfyTheme.colors
    val focus = LocalFocusManager.current
    Column(Modifier.fillMaxWidth()) {
        SearchSectionHeader(strings.t("search.recentTitle"), strings.t("search.clearRecent"), vm::clearRecentSearches)
        terms.forEach { term ->
            Row(
                Modifier.fillMaxWidth().heightIn(min = 48.dp)
                    .clickable(onClickLabel = strings.t("search.suggestionItem", "term" to term), role = Role.Button) {
                        vm.pickSuggestion(term)
                        focus.clearFocus()
                    },
                verticalAlignment = Alignment.CenterVertically
            ) {
                Icon(Icons.Rounded.History, null, Modifier.size(20.dp), tint = colors.textMuted)
                Text(term, Modifier.weight(1f).padding(start = 12.dp), color = colors.text,
                    style = MaterialTheme.typography.bodyLarge, maxLines = 1, overflow = TextOverflow.Ellipsis)
                IconButton(onClick = { vm.removeRecentSearch(term) }, modifier = Modifier.size(48.dp)) {
                    Icon(Icons.Rounded.Close, strings.t("search.removeRecent", "term" to term), tint = colors.textMuted)
                }
            }
        }
    }
}

@Composable
private fun SearchLoadingNote(text: String) {
    Row(
        Modifier.padding(vertical = 6.dp),
        horizontalArrangement = Arrangement.spacedBy(10.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        CircularProgressIndicator(Modifier.size(16.dp), strokeWidth = 2.dp)
        Text(text, color = OpenfyTheme.colors.textMuted, style = MaterialTheme.typography.bodyMedium)
    }
}

@Composable
private fun SearchSectionHeader(title: String, actionLabel: String? = null, onAction: (() -> Unit)? = null) {
    val colors = OpenfyTheme.colors
    val isMinimal = OpenfyTheme.isMinimal
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val locale = LocalStrings.current.locale
    val titleStyle = if (isMinimal) MaterialTheme.typography.titleLarge.minimalWrapping(locale) else MaterialTheme.typography.titleLarge
    Row(
        Modifier.fillMaxWidth().padding(top = SectionGap, bottom = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.SpaceBetween
    ) {
        Text(
            title,
            style = titleStyle,
            color = colors.text,
            modifier = Modifier.weight(1f).semantics { heading() }
        )
        if (actionLabel != null && onAction != null) {
            val actionMod = when {
                isMinimal -> Modifier.minimalFocusRing(MinimalControlShape, inward = false)
                isClay -> Modifier.clayFocusRing(CircleShape)
                else -> Modifier
            }
            TextButton(
                onClick = onAction,
                modifier = actionMod.heightIn(min = 48.dp),
                colors = ButtonDefaults.textButtonColors(contentColor = if (isMinimal) colors.accent else colors.textMuted)
            ) {
                Text(actionLabel, style = MaterialTheme.typography.labelLarge)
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
                val cardSemantic = "${if (kind == "artist") "Artista" else "Álbum"}: $name"
                if (isMinimal) {
                    Column(
                        Modifier.weight(1f).padding(bottom = 16.dp)
                            .minimalFocusRing(MinimalPanelShape, inward = true)
                            .clickable(
                                interactionSource = null,
                                indication = minimalPressIndication(MinimalPanelShape),
                                role = Role.Button,
                                onClick = { open(kind, id, name) }
                            )
                            .semantics(mergeDescendants = true) { contentDescription = cardSemantic },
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
                            .clickable(role = Role.Button) { open(kind,id,name) }
                            .semantics(mergeDescendants = true) { contentDescription = cardSemantic }
                            .padding(8.dp),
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
                            .clickable(role = Role.Button) { open(kind,id,name) }
                            .semantics(mergeDescendants = true) { contentDescription = cardSemantic }
                            .padding(8.dp),
                        verticalArrangement=Arrangement.spacedBy(8.dp)
                    ) {
                        Cover(card["artwork"]?.jsonPrimitive?.contentOrNull,
                            Modifier.fillMaxWidth().aspectRatio(1f).clip(shape),size,background=glassTileColor(OpenfyTheme.style, OpenfyTheme.tokens, colors.raised))
                        Text(name,color=colors.text,maxLines=2,overflow=TextOverflow.Ellipsis,style=MaterialTheme.typography.titleSmall)
                    }
                } else {
                    Column(
                        Modifier.weight(1f).padding(bottom=16.dp)
                            .clickable(role = Role.Button) { open(kind,id,name) }
                            .semantics(mergeDescendants = true) { contentDescription = cardSemantic },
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
