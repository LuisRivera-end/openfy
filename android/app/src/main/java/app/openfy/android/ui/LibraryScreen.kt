@file:OptIn(androidx.compose.foundation.layout.ExperimentalLayoutApi::class)
package app.openfy.android.ui

import androidx.compose.foundation.clickable
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import app.openfy.android.data.CollectionRules
import app.openfy.android.data.PlaylistRow
import app.openfy.android.data.SavedAlbum
import app.openfy.android.data.SavedAlbums
import app.openfy.android.data.Song

internal fun LazyListScope.libraryItems(vm: OpenfyViewModel,librarySongs: List<Song>,savedAlbums: List<SavedAlbum>,shownAlbums: List<SavedAlbum>,playlists: List<PlaylistRow>,
    tracks: List<Song>,songMap: Map<String,Song>,currentId: String?,mode: String,onMode: (String)->Unit,
    query: String,onQuery: (String)->Unit,onFilters: ()->Unit,importFiles: ()->Unit,importFolder: ()->Unit,
    createPlaylist: ()->Unit,onSongActions: (Song)->Unit,filtersActive: Boolean,onClearFilters: ()->Unit,
    filteredIds: Set<String>,rankingArtwork: List<String>,isPlaying: Boolean = false,gridColumns: Int = 2) {
    gutterItem("library:categories") {
        var showAdd by rememberSaveable { mutableStateOf(false) }
        val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
        if (isClay) {
            Row(
                Modifier.fillMaxWidth().padding(vertical = 4.dp),
                verticalAlignment = Alignment.Top
            ) {
                FlowRow(
                    Modifier.weight(1f).selectableGroup(),
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    listOf("Canciones", "Álbumes", "Artistas", "Playlists").forEach { label ->
                        PillChip(libraryModeLabel(label), mode == label, greenSelection = true) { onMode(label) }
                    }
                }
                Spacer(Modifier.width(4.dp))
                ClayIconPillButton(Icons.Default.Add, uiText("android.ui.add"), onClick = { showAdd = true })
            }
        } else {
            Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically) {
                Row(
                    Modifier.weight(1f).horizontalScroll(rememberScrollState()).selectableGroup(),
                    horizontalArrangement=Arrangement.spacedBy(8.dp)
                ) {
                    listOf("Canciones","Álbumes","Artistas","Playlists").forEach { label ->
                        PillChip(libraryModeLabel(label),mode==label,greenSelection=true) { onMode(label) }
                    }
                }
                Spacer(Modifier.width(4.dp))
                if (OpenfyTheme.isMinimal) {
                    MinimalIconButton(Icons.Default.Add, uiText("android.ui.add"), onClick = { showAdd = true }, outlined = true)
                } else {
                    ActionIcon(Icons.Default.Add,uiText("android.ui.add"),modifier=Modifier.openfyFocusRing(CircleShape, offset = 0.dp)) { showAdd=true }
                }
            }
        }
        if(showAdd) {
            LibraryAddSheet(dismiss={ showAdd=false },importFiles=importFiles,importFolder=importFolder,
                createPlaylist=createPlaylist)
        }
    }
    val isFiltered=query.isNotEmpty() || filtersActive
    val shownPlaylists=if(mode!="Playlists" || !isFiltered) playlists else {
        val text=foldForSearch(query)
        val eligible=if(filtersActive) filteredIds else null
        playlists.filter { row ->
            (text.isEmpty() || text in foldForSearch(row.name)) &&
                (eligible==null || CollectionRules.entries(row.entries).any(eligible::contains))
        }
    }
    val albums=mode=="Álbumes"
    val groups=if(albums || mode=="Artistas") libraryGroups(tracks,albums,savedAlbums,shownAlbums) else emptyList()
    val matches=when(mode) { "Canciones" -> tracks.size; "Playlists" -> shownPlaylists.size; else -> groups.size }
    collectionFilterItem("library:filter",query,onQuery,onFilters,filtersActive,
        if(isFiltered) matches else null,placeholder=uiText("android.ui.searchLibrary"),countLabel=when(mode) {
            "Playlists" -> null; "Álbumes" -> "counts.album"; "Artistas" -> "counts.artist"; else -> "counts.song"
        })
    if(mode=="Playlists" || mode=="Canciones") {
        gutterItem("library:favorites") {
            val coverShape = if (OpenfyTheme.style == OpenfyThemeStyle.Clay) clayArtShape(OpenfyTheme.clay) else RoundedCornerShape(Radii.row)
            LibraryCollectionRow(uiText("nav.favorites"),uiText("common.playlist"),{ vm.openLocal("favorites","favorites","Tus favoritas",emptyList()) }) {
                FavoritesCover(Modifier.size(44.dp).clip(coverShape),44.dp)
            }
        }
        gutterItem("library:ranking") {
            val coverShape = if (OpenfyTheme.style == OpenfyThemeStyle.Clay) clayArtShape(OpenfyTheme.clay) else RoundedCornerShape(Radii.row)
            LibraryCollectionRow(uiText("mostPlayed.title"),uiText("android.ui.history"),{ vm.openLocal("top","top","Más reproducidas",emptyList()) }) {
                ArtworkMosaic(rankingArtwork,Modifier.size(44.dp).clip(coverShape),44.dp)
            }
        }
    }
    if(mode=="Playlists") {
        gutterItems(shownPlaylists,key={ "library:playlist:${it.id}" }) { row ->
            val entries=CollectionRules.entries(row.entries)
            val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
            val coverShape = if (isClay) clayArtShape(OpenfyTheme.clay) else RoundedCornerShape(Radii.row)
            LibraryCollectionRow(row.name,"${uiText("common.playlist")} · ${songCount(entries.size)}",{
                vm.openLocal("playlist",row.id,row.name,emptyList())
            }) {
                Cover(entries.firstNotNullOfOrNull { songMap[it]?.artwork },
                    Modifier.size(44.dp).clip(coverShape),44.dp,
                    background=if (OpenfyTheme.isMinimal) minimalArtworkFallbackColor(OpenfyTheme.tokens) else if (isClay) clayArtworkFallbackColor(OpenfyTheme.colors, OpenfyTheme.clay, OpenfyTheme.isDark) else if(OpenfyTheme.isGlass) glassTileColor(OpenfyTheme.style, OpenfyTheme.tokens, OpenfyTheme.colors.raised) else OpenfyTheme.colors.surface)
            }
        }
    }
    if(albums || mode=="Artistas") {
        val kind=if(albums) "localalbum" else "localartist"
        items(groups.chunked(gridColumns),key={ row -> "library:$kind:${row.first().id}" },contentType={ "library-grid" }) { row ->
            val strings=LocalStrings.current
            Row(Modifier.fillMaxWidth().padding(horizontal=Gutter,vertical=8.dp),horizontalArrangement=Arrangement.spacedBy(12.dp)) {
                row.forEach { group ->
                    val name=group.name.ifBlank { strings.t(if(albums) "library.noAlbum" else "library.unknownArtist") }
                    LibraryGridCard(name,listOfNotNull(group.artist.takeIf { albums },strings.tp("counts.song",group.songs.size)).joinToString(" · "),
                        group.artwork,!albums,Modifier.weight(1f)) {
                        if(group.savedId!=null) vm.openRemote("album",group.savedId,name)
                        else vm.openLocal(kind,group.id,name,group.songs,group.artwork,artist=group.artist)
                    }
                }
                repeat(gridColumns-row.size) { Spacer(Modifier.weight(1f)) }
            }
        }
        if(isFiltered && groups.isEmpty()) noCollectionMatches("library:no-matches",onClearFilters)
    }
    if(mode=="Playlists" && shownPlaylists.isEmpty()) {
        if(isFiltered) noCollectionMatches("library:no-matches",onClearFilters)
        else gutterItem("library:no-playlists") {
            val strings=LocalStrings.current
            Empty(strings.t("library.empty.playlistsTitle"),strings.t("library.empty.playlistsSubtitle"))
            PrimaryActionButton(strings.t("collection.createPlaylist"),icon=Icons.Default.Add,onClick=createPlaylist)
        }
    }
    if(librarySongs.isEmpty() && mode!="Playlists" && !isFiltered && !(albums && groups.isNotEmpty())) {
        gutterItem("library:empty") {
            val strings=LocalStrings.current
            Empty(strings.t("library.emptyTitle"),strings.t("library.emptySubtitle"))
            FlowRow(horizontalArrangement=Arrangement.spacedBy(12.dp),verticalArrangement=Arrangement.spacedBy(8.dp)) {
                PrimaryActionButton(strings.t("home.searchMusic"),icon=Icons.Default.Search) { vm.selectTab(1) }
                SecondaryActionButton(strings.t("android.settings.importFiles"),onClick=importFiles)
            }
        }
    }
    if(mode=="Canciones") {
        if(tracks.isNotEmpty()) gutterItem("library:play") {
            val strings=LocalStrings.current
            Row(Modifier.fillMaxWidth().padding(vertical=8.dp),horizontalArrangement=Arrangement.spacedBy(12.dp)) {
                PrimaryActionButton(strings.t("collection.play"),Modifier.weight(1f),Icons.Default.PlayArrow) { vm.play(tracks.first(),tracks) }
                SecondaryActionButton(strings.t("collection.shuffle"),Modifier.weight(1f),Icons.Default.Shuffle) { vm.play(tracks.first(),tracks,true) }
            }
        }
        if(isFiltered && tracks.isEmpty()) noCollectionMatches("library:no-matches",onClearFilters)
        songItems(
            tracks, songMap, currentId, { vm.play(it, tracks) }, onSongActions,
            artworkSize = 44.dp, isPlaying = isPlaying, uniqueIds = tracks === librarySongs,
            swipe = SongSwipe(onQueue = { vm.queue(it) }, leading = SongSwipeLeft.Favorite { vm.favorite(it) })
        )
    }
}

/** The section names double as saved state, so only their labels are translated. */
private fun libraryModeLabel(mode: String): String = uiText(when(mode) {
    "Álbumes" -> "library.tabs.albums"
    "Artistas" -> "library.tabs.artists"
    "Playlists" -> "library.tabs.playlists"
    else -> "library.tabs.songs"
})

internal data class LibraryGroup(val id: String,val name: String,val artist: String?,val artwork: String?,val songs: List<Song>,
    val savedId: String? = null)

/**
 * Albums by album artist and title, or artists by name, in alphabetical order. A saved album replaces the
 * group its loose songs would form and shows complete while it is in [shown], the ones passing the filters.
 */
internal fun libraryGroups(songs: List<Song>,albums: Boolean,saved: List<SavedAlbum> = emptyList(),
    shown: List<SavedAlbum> = saved): List<LibraryGroup> = songs.groupBy {
    if(!albums) it.artist else {
        val albumArtist=it.albumArtist()
        if(albumArtist.isNotBlank()) "$albumArtist\u0000${it.album}" else it.album
    }
}.map { (id,group) ->
    LibraryGroup(id,if(albums) group.first().album else id,
        group.map { it.albumArtist() }.filter(String::isNotBlank).distinct().singleOrNull(),
        group.firstNotNullOfOrNull { it.artwork },group)
}.filterNot { group -> albums && saved.any { SavedAlbums.coversGroup(it.id,it.songIds,group.songs) } }.plus(
    if(albums) shown.map { LibraryGroup("saved:${it.id}",it.row.title,it.artist.ifBlank { null },
        it.row.artwork ?: it.songs.firstNotNullOfOrNull(Song::artwork),it.songs,it.id) } else emptyList()
).sortedWith(compareBy(String.CASE_INSENSITIVE_ORDER) { it.name })

/** Covers are at least 140 dp wide, or 240 dp with very large text. */
internal fun libraryGridColumns(screenWidthDp: Int,fontScale: Float): Int {
    val minimum=if(fontScale>=1.6f) 240 else 140
    return ((screenWidthDp-2*Gutter.value+12)/(minimum+12)).toInt().coerceAtLeast(1)
}

@Composable private fun LibraryGridCard(title: String,subtitle: String,artwork: String?,circular: Boolean,modifier: Modifier,onClick: ()->Unit) {
    val colors=OpenfyTheme.colors
    val shape=when {
        circular -> CircleShape
        OpenfyTheme.isMinimal -> MinimalPanelShape
        OpenfyTheme.isClay -> clayArtShape(OpenfyTheme.clay)
        else -> RoundedCornerShape(Radii.card)
    }
    val cardShape=if(OpenfyTheme.isMinimal) RectangleShape else RoundedCornerShape(Radii.card)
    val focus=when {
        OpenfyTheme.isMinimal -> Modifier.minimalFocusRing(cardShape)
        OpenfyTheme.isClay -> Modifier.clayFocusRing(cardShape,focusColor=colors.focus,offset=3.dp)
        else -> Modifier.openfyFocusRing(cardShape)
    }
    Column(modifier.motionPressScale(MotionPressTier.Card).then(focus).clip(cardShape).clickable(role=Role.Button,onClick=onClick),
        verticalArrangement=Arrangement.spacedBy(4.dp)) {
        Cover(artwork,Modifier.fillMaxWidth().aspectRatio(1f).clip(shape),160.dp,background=when {
            OpenfyTheme.isMinimal -> minimalArtworkFallbackColor(OpenfyTheme.tokens)
            OpenfyTheme.isClay -> clayArtworkFallbackColor(colors,OpenfyTheme.clay,OpenfyTheme.isDark)
            OpenfyTheme.isGlass -> glassTileColor(OpenfyTheme.style,OpenfyTheme.tokens,colors.raised)
            else -> colors.raised
        })
        Text(title,Modifier.padding(top=4.dp),color=colors.text,style=MaterialTheme.typography.titleSmall,maxLines=1,overflow=TextOverflow.Ellipsis)
        Text(subtitle,color=colors.textMuted,style=MaterialTheme.typography.bodySmall,maxLines=1,overflow=TextOverflow.Ellipsis)
    }
}

@Composable private fun LibraryCollectionRow(title: String,subtitle: String,onClick: ()->Unit,artwork: @Composable ()->Unit) {
    val colors = OpenfyTheme.colors
    if (OpenfyTheme.isMinimal) {
        Column(Modifier.fillMaxWidth()) {
            Row(
                Modifier
                    .fillMaxWidth()
                    .heightIn(min = 64.dp)
                    .minimalFocusRing(RectangleShape, inward = true)
                    .clickable(
                        interactionSource = null,
                        indication = minimalPressIndication(RectangleShape),
                        role = Role.Button,
                        onClick = onClick
                    )
                    .padding(vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                artwork()
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(title, color = colors.text, style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold), maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Text(subtitle, color = colors.textMuted, style = MaterialTheme.typography.bodySmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
                Icon(Icons.Default.ChevronRight, contentDescription = null, tint = colors.textMuted, modifier = Modifier.size(18.dp))
            }
            MinimalHairlineDivider(colors.line)
        }
        return
    }
    if (OpenfyTheme.style == OpenfyThemeStyle.Clay) {
        val rowShape = RoundedCornerShape(Radii.row)
        // Collection rows sit flat on the slab in Clay (zero per-row shadows inside LazyColumn).
        Row(
            Modifier
                .fillMaxWidth()
                .heightIn(min = 64.dp)
                .motionPressScale(MotionPressTier.Row)
                .clayFocusRing(rowShape, focusColor = colors.focus, offset = 3.dp)
                .clip(rowShape)
                .clickable(role = Role.Button, onClick = onClick)
                .padding(start = 10.dp, top = 4.dp, bottom = 4.dp, end = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            artwork()
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(
                    title,
                    color = colors.text,
                    style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.SemiBold),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
                Text(subtitle, color = colors.textMuted, style = MaterialTheme.typography.bodySmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
        return
    }
    if (OpenfyTheme.isGlass) {
        val shape = RoundedCornerShape(Radii.card)
        Box(Modifier.fillMaxWidth().padding(vertical = 3.dp)) {
            Row(
                Modifier.fillMaxWidth().heightIn(min = 64.dp).openfyFocusRing(shape)
                    .openfyGlass(shape, GlassLevel.Surface)
                    .clickable(role = Role.Button, onClick = onClick)
                    .padding(horizontal = 10.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                artwork()
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(title, color = colors.text, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Text(subtitle, color = colors.textMuted, style = MaterialTheme.typography.bodySmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
            }
        }
        return
    }
    Row(
        Modifier.fillMaxWidth().heightIn(min=64.dp).clip(RoundedCornerShape(Radii.row))
            .clickable(role=Role.Button,onClick=onClick),
        verticalAlignment=Alignment.CenterVertically,
        horizontalArrangement=Arrangement.spacedBy(12.dp)
    ) {
        artwork()
        Column(verticalArrangement=Arrangement.spacedBy(2.dp)) {
            Text(title,style=MaterialTheme.typography.titleSmall,maxLines=1,overflow=TextOverflow.Ellipsis)
            Text(subtitle,color=colors.textMuted,style=MaterialTheme.typography.bodySmall,maxLines=1,overflow=TextOverflow.Ellipsis)
        }
    }
}
