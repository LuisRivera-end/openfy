@file:OptIn(androidx.compose.foundation.layout.ExperimentalLayoutApi::class)
package app.openfy.android.ui

import androidx.compose.foundation.clickable
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyListScope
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

internal fun LazyListScope.libraryItems(vm: OpenfyViewModel,librarySongs: List<Song>,savedAlbums: List<SavedAlbum>,playlists: List<PlaylistRow>,
    tracks: List<Song>,songMap: Map<String,Song>,currentId: String?,mode: String,onMode: (String)->Unit,
    query: String,onQuery: (String)->Unit,onFilters: ()->Unit,importFiles: ()->Unit,importFolder: ()->Unit,
    createPlaylist: ()->Unit,onSongActions: (Song)->Unit,filtersActive: Boolean,onClearFilters: ()->Unit,
    rankingArtwork: List<String>,isPlaying: Boolean = false) {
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
                        PillChip(label, mode == label, greenSelection = true) { onMode(label) }
                    }
                }
                Spacer(Modifier.width(4.dp))
                ClayIconPillButton(Icons.Default.Add, "Añadir", onClick = { showAdd = true })
            }
        } else {
            Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically) {
                Row(
                    Modifier.weight(1f).horizontalScroll(rememberScrollState()).selectableGroup(),
                    horizontalArrangement=Arrangement.spacedBy(8.dp)
                ) {
                    listOf("Canciones","Álbumes","Artistas","Playlists").forEach { label ->
                        PillChip(label,mode==label,greenSelection=true) { onMode(label) }
                    }
                }
                Spacer(Modifier.width(4.dp))
                if (OpenfyTheme.isMinimal) {
                    MinimalIconButton(Icons.Default.Add, "Añadir", onClick = { showAdd = true }, outlined = true)
                } else {
                    ActionIcon(Icons.Default.Add,"Añadir",modifier=Modifier.openfyFocusRing(CircleShape, offset = 0.dp)) { showAdd=true }
                }
            }
        }
        if(showAdd) {
            LibraryAddSheet(dismiss={ showAdd=false },importFiles=importFiles,importFolder=importFolder,
                createPlaylist=createPlaylist)
        }
    }
    val isFiltered=query.isNotEmpty() || filtersActive
    if(mode=="Playlists" || mode=="Canciones") {
        gutterItem("library:favorites") {
            val coverShape = if (OpenfyTheme.style == OpenfyThemeStyle.Clay) clayArtShape(OpenfyTheme.clay) else RoundedCornerShape(Radii.row)
            LibraryCollectionRow("Tus favoritas","Playlist",{ vm.openLocal("favorites","favorites","Tus favoritas",emptyList()) }) {
                FavoritesCover(Modifier.size(44.dp).clip(coverShape),44.dp)
            }
        }
        gutterItem("library:ranking") {
            val coverShape = if (OpenfyTheme.style == OpenfyThemeStyle.Clay) clayArtShape(OpenfyTheme.clay) else RoundedCornerShape(Radii.row)
            LibraryCollectionRow("Más reproducidas","Historial",{ vm.openLocal("top","top","Más reproducidas",emptyList()) }) {
                ArtworkMosaic(rankingArtwork,Modifier.size(44.dp).clip(coverShape),44.dp)
            }
        }
    }
    if(mode=="Canciones") {
        collectionFilterItem("library:filter",query,onQuery,onFilters,filtersActive,
            if(isFiltered) tracks.size else null,placeholder="Buscar en tu biblioteca")
    }
    if(mode=="Playlists") {
        gutterItems(playlists,key={ "library:playlist:${it.id}" }) { row ->
            val entries=CollectionRules.entries(row.entries)
            val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
            val coverShape = if (isClay) clayArtShape(OpenfyTheme.clay) else RoundedCornerShape(Radii.row)
            LibraryCollectionRow(row.name,"Playlist · ${songCount(entries.size)}",{
                vm.openLocal("playlist",row.id,row.name,emptyList())
            }) {
                Cover(entries.firstNotNullOfOrNull { songMap[it]?.artwork },
                    Modifier.size(44.dp).clip(coverShape),44.dp,
                    background=if (OpenfyTheme.isMinimal) minimalArtworkFallbackColor(OpenfyTheme.tokens) else if (isClay) clayArtworkFallbackColor(OpenfyTheme.colors, OpenfyTheme.clay, OpenfyTheme.isDark) else if(OpenfyTheme.isGlass) glassTileColor(OpenfyTheme.style, OpenfyTheme.tokens, OpenfyTheme.colors.raised) else OpenfyTheme.colors.surface)
            }
        }
    }
    if(mode=="Álbumes" || mode=="Artistas") {
        val albums=mode=="Álbumes"
        val kind=if(albums) "localalbum" else "localartist"
        val type=if(albums) "Álbum" else "Artista"
        val untitled=if(albums) "Sin álbum" else "Artista desconocido"
        val groups=librarySongs.groupBy {
            if(albums) {
                val albumArtist = it.albumArtist()
                if (albumArtist.isNotBlank()) "$albumArtist\u0000${it.album}" else it.album
            } else it.artist
        }.map { (key,songs) ->
            LibraryGroup(key,if(albums) songs.first().album.ifBlank { untitled } else key.ifBlank { untitled },songs)
        }.filterNot { group -> albums && savedAlbums.any { SavedAlbums.coversGroup(it.id,it.songIds,group.songs) } }
        // A saved album shows complete and replaces the group its loose songs would form.
        val whole=if(albums) savedAlbums.map { LibraryGroup("saved:${it.id}",it.row.title,it.songs,it) } else emptyList()
        gutterItems((groups+whole).sortedBy { it.name },key={ "library:$kind:${it.id}" }) { group ->
            val (id,name,songs,saved)=group
            val artwork=saved?.row?.artwork ?: songs.firstNotNullOfOrNull { it.artwork }
            val distinctArtists = songs.map { it.albumArtist() }.filter(String::isNotBlank).distinct()
            val albumArtist = if (distinctArtists.size == 1) distinctArtists.first() else null
            val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
            val shape = if (albums) {
                if (isClay) clayArtShape(OpenfyTheme.clay) else RoundedCornerShape(Radii.row)
            } else CircleShape
            LibraryCollectionRow(name,"$type · ${songCount(songs.size)}",{
                if(saved!=null) vm.openRemote("album",saved.id,name)
                else vm.openLocal(kind,id,name,songs,artwork,artist=albumArtist)
            }) {
                Cover(artwork,Modifier.size(44.dp).clip(shape),44.dp,
                    background=if (OpenfyTheme.isMinimal) minimalArtworkFallbackColor(OpenfyTheme.tokens) else if (isClay) clayArtworkFallbackColor(OpenfyTheme.colors, OpenfyTheme.clay, OpenfyTheme.isDark) else if(OpenfyTheme.isGlass) glassTileColor(OpenfyTheme.style, OpenfyTheme.tokens, OpenfyTheme.colors.raised) else OpenfyTheme.colors.surface)
            }
        }
    }
    if(librarySongs.isEmpty() && (mode!="Álbumes" || savedAlbums.isEmpty()) && mode!="Playlists" && (mode!="Canciones" || !isFiltered)) {
        gutterItem("library:empty") { Empty("Tu biblioteca está vacía","Guarda canciones o importa tus archivos.") }
    }
    if(mode=="Canciones") {
        if(isFiltered && tracks.isEmpty()) noCollectionMatches("library:no-matches",onClearFilters)
        songItems(
            tracks, songMap, currentId, { vm.play(it, tracks) }, onSongActions,
            artworkSize = 44.dp, isPlaying = isPlaying, uniqueIds = tracks === librarySongs,
            swipe = SongSwipe(onQueue = { vm.queue(it) }, leading = SongSwipeLeft.Favorite { vm.favorite(it) })
        )
    }
}

private data class LibraryGroup(val id: String,val name: String,val songs: List<Song>,val saved: SavedAlbum? = null)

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
