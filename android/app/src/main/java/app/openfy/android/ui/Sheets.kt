@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
package app.openfy.android.ui

import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.selection.selectable
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.draw.clip
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.semantics.Role
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material.icons.automirrored.rounded.PlaylistPlay
import androidx.compose.material.icons.rounded.Share
import androidx.compose.material.icons.rounded.Bedtime
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.platform.LocalContext
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.unit.dp
import app.openfy.android.data.CollectionRules
import app.openfy.android.data.ListeningRow
import app.openfy.android.data.PlaylistRow
import app.openfy.android.data.Song
import kotlinx.coroutines.launch
import kotlinx.serialization.json.*
import java.util.Collections

@Composable internal fun SongActionsSheet(vm: OpenfyViewModel,song: Song,playlist: PlaylistRow?,dismiss: ()->Unit,
    onDownload: (Song)->Unit,onRemoveDownload: (Song)->Unit,onDeleteLocal: ((Song)->Unit)? = null,onOpenRemote: (String,String,String)->Unit,onPlaylistPicker: (Song)->Unit,onOpenEqualizer: (()->Unit)? = null,
    onSleepTimer: (() -> Unit)? = null) {
    val strings = LocalStrings.current
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val scope = rememberCoroutineScope()
    fun dismissSheet(after: () -> Unit = {}) {
        scope.launch { sheetState.hide() }.invokeOnCompletion {
            dismiss()
            after()
        }
    }
    PlayerActionSheet(song.title, sheetState, dismiss, song.artist, { Cover(song.artwork, it, 48.dp) }) {
        val context = LocalContext.current
        SheetAction(if(song.favorite) Icons.Default.Favorite else Icons.Default.FavoriteBorder,strings.t(if (song.favorite) "player.unfavorite" else "player.favorite")) { vm.favorite(song); dismissSheet() }
        SheetAction(Icons.AutoMirrored.Rounded.PlaylistPlay, strings.t("player.playNext")) {
            vm.playNext(listOf(song))
            dismissSheet()
        }
        SheetAction(Icons.Default.QueueMusic, strings.t("player.addToQueue")) { vm.queue(song); dismissSheet() }
        if (ShareLink.youTubeMusicUrl(song) != null) {
            SheetAction(Icons.Rounded.Share, strings.t("player.share")) {
                dismissSheet { ShareLink.share(context, song, strings) }
            }
        }
        if(song.source=="youtube") SheetAction(Icons.Default.Download,strings.t(if(song.offlineReady) "player.removeDownload" else "collection.download")) {
            if(song.offlineReady) dismissSheet { onRemoveDownload(song) }
            else { onDownload(song); dismissSheet() }
        }
        if(song.source=="local" && onDeleteLocal != null) SheetAction(Icons.Default.DeleteOutline, strings.t("player.deleteFromLibrary")) {
            dismissSheet { onDeleteLocal(song) }
        }
        song.albumId?.let { id -> SheetAction(Icons.Default.Album,strings.t("player.goToAlbum")) { dismissSheet { onOpenRemote("album",id,song.album) } } }
        song.artistId?.let { id -> SheetAction(Icons.Default.Person,strings.t("player.goToArtist")) { dismissSheet { onOpenRemote("artist",id,song.artist) } } }
        SheetAction(Icons.Default.PlaylistAdd,strings.t("player.addToPlaylist")) { dismissSheet { onPlaylistPicker(song) } }
        onOpenEqualizer?.let { open -> SheetAction(Icons.Default.GraphicEq,strings.t("settings.equalizer.open")) { dismissSheet { open() } } }
        onSleepTimer?.let { open ->
            val timer by vm.sleepTimer.collectAsState()
            SheetAction(Icons.Rounded.Bedtime, strings.t("player.sleepTimer"), supporting = sleepTimerLabel(timer)) {
                dismissSheet { open() }
            }
        }
        playlist?.let { row ->
            val ids=CollectionRules.entries(row.entries)
            val index=ids.indexOf(song.id)
            if(index>=0) {
                SheetAction(Icons.Default.RemoveCircleOutline, strings.t("player.removeFromPlaylist")) {
                    vm.removeFromPlaylist(row, song)
                    dismissSheet()
                }
                fun moveEntry(target: Int) {
                    val next = ids.toMutableList()
                    Collections.swap(next, index, target)
                    vm.run {
                        vm.app.repository.savePlaylist(row.copy(entries = CollectionRules.encode(next)))
                        vm.socialPlaylistEdits.emit(row.id)
                    }
                    dismissSheet()
                }
                if(index>0) SheetAction(Icons.Default.ArrowUpward,strings.t("android.playlist.moveUp")) { moveEntry(index - 1) }
                if(index<ids.lastIndex) SheetAction(Icons.Default.ArrowDownward,strings.t("android.playlist.moveDown")) { moveEntry(index + 1) }
            }
        }
    }
}

@Composable internal fun PlayerActionSheet(
    title: String,
    sheetState: SheetState,
    dismiss: () -> Unit,
    subtitle: String? = null,
    artwork: (@Composable (Modifier) -> Unit)? = null,
    content: @Composable ColumnScope.() -> Unit,
) {
    val colors = OpenfyTheme.colors
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val isMinimal = OpenfyTheme.isMinimal
    val sheetBg = when {
        isMinimal -> colors.surface
        isClay -> colors.surface
        OpenfyTheme.isGlass -> colors.glassSolid
        else -> colors.surface
    }
    ModalBottomSheet(
        onDismissRequest=dismiss,
        sheetState=sheetState,
        shape=when {
            isMinimal -> MinimalSheetShape
            isClay -> claySheetShape()
            else -> BottomSheetDefaults.ExpandedShape
        },
        tonalElevation=if (isMinimal) 0.dp else BottomSheetDefaults.Elevation,
        scrimColor=if (isMinimal) minimalScrimColor(colors) else BottomSheetDefaults.ScrimColor,
        containerColor=sheetBg,
        contentColor=colors.text,
        dragHandle=when {
            isMinimal -> null
            isClay -> ({ BottomSheetDefaults.DragHandle(color = clayBorderColor(OpenfyTheme.clay)) })
            else -> ({ BottomSheetDefaults.DragHandle() })
        }
    ) {
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).then(if (isMinimal) Modifier.minimalSheetTopBorder(minimalControlBorderColor(OpenfyTheme.tokens)) else Modifier)) {
            if (isMinimal) {
                Box(Modifier.fillMaxWidth().padding(top = 12.dp, bottom = 4.dp), contentAlignment = Alignment.Center) {
                    Box(Modifier.size(width = 36.dp, height = 2.dp).background(minimalControlBorderColor(OpenfyTheme.tokens)))
                }
            }
            Row(Modifier.fillMaxWidth().padding(horizontal=24.dp,vertical=12.dp),verticalAlignment=Alignment.CenterVertically,
                horizontalArrangement=Arrangement.spacedBy(12.dp)) {
                artwork?.invoke(Modifier.size(48.dp).clip(sheetArtShape()))
                Column(Modifier.weight(1f)) {
                    Text(title,style=MaterialTheme.typography.titleMedium,maxLines=2,overflow=TextOverflow.Ellipsis)
                    if(!subtitle.isNullOrBlank()) Text(subtitle,color=colors.textMuted,style=MaterialTheme.typography.bodySmall,maxLines=1,overflow=TextOverflow.Ellipsis)
                }
            }
            if (isMinimal) MinimalHairlineDivider(colors.line)
            content()
            Spacer(Modifier.height(24.dp))
        }
    }
}

@Composable private fun sheetArtShape(): Shape = when {
    OpenfyTheme.isMinimal -> MinimalPanelShape
    OpenfyTheme.isClay -> clayArtShape(OpenfyTheme.clay)
    else -> RoundedCornerShape(Radii.tile)
}

@Composable internal fun SheetAction(icon: ImageVector, label: String, supporting: String? = null,
    checked: Boolean = false, action: () -> Unit) {
    val supportingContent: (@Composable () -> Unit)? = supporting?.let { { Text(it, style = MaterialTheme.typography.bodySmall, color = OpenfyTheme.colors.textMuted) } }
    val check: (@Composable () -> Unit)? = if (checked) ({ Icon(Icons.Default.Check, null, tint = OpenfyTheme.colors.text) }) else null
    val row = Modifier.fillMaxWidth().heightIn(min = 52.dp)
        .then(if (checked) Modifier.semantics { selected = true } else Modifier)
    val colors = OpenfyTheme.colors
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val isMinimal = OpenfyTheme.isMinimal
    if (isMinimal) {
        Column(Modifier.fillMaxWidth()) {
            ListItem(
                headlineContent={ Text(label,style=MaterialTheme.typography.bodyMedium) },
                supportingContent=supportingContent, trailingContent=check,
                leadingContent={ Icon(icon,null,tint=colors.text) },
                modifier=row
                    .minimalFocusRing(RectangleShape, inward = true)
                    .clickable(
                        interactionSource = null,
                        indication = minimalPressIndication(RectangleShape),
                        role = Role.Button,
                        onClick = action
                    ),
                colors=ListItemDefaults.colors(containerColor=Color.Transparent, headlineColor=colors.text, leadingIconColor=colors.text)
            )
            MinimalHairlineDivider(colors.line)
        }
        return
    }
    val rowBg = if (OpenfyTheme.isGlass || isClay) Color.Transparent else colors.surface
    ListItem(
        headlineContent={ Text(label,style=MaterialTheme.typography.bodyMedium) },
        supportingContent=supportingContent, trailingContent=check,
        leadingContent={ Icon(icon,null) },
        modifier=row
            .then(if (isClay) Modifier.openfyFocusRing(RoundedCornerShape(14.dp), offset = (-2).dp) else Modifier)
            .clickable(role = Role.Button, onClick = action),
        colors=ListItemDefaults.colors(containerColor=rowBg)
    )
}

@Composable internal fun LibraryAddSheet(
    dismiss: ()->Unit,importFiles: ()->Unit,importFolder: ()->Unit,createPlaylist: ()->Unit
) {
    val colors = OpenfyTheme.colors
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val isMinimal = OpenfyTheme.isMinimal
    val sheetBg = when {
        isMinimal -> colors.surface
        isClay -> colors.surface
        OpenfyTheme.isGlass -> colors.glassSolid
        else -> colors.surface
    }
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val scope = rememberCoroutineScope()
    fun dismissAndRun(action: () -> Unit) {
        scope.launch { sheetState.hide() }.invokeOnCompletion {
            dismiss()
            action()
        }
    }
    ModalBottomSheet(
        onDismissRequest=dismiss,
        shape=when {
            isMinimal -> MinimalSheetShape
            isClay -> claySheetShape()
            else -> BottomSheetDefaults.ExpandedShape
        },
        tonalElevation=if (isMinimal) 0.dp else BottomSheetDefaults.Elevation,
        scrimColor=if (isMinimal) minimalScrimColor(colors) else BottomSheetDefaults.ScrimColor,
        containerColor=sheetBg,
        contentColor=colors.text,
        dragHandle=when {
            isMinimal -> null
            isClay -> ({ BottomSheetDefaults.DragHandle(color = clayBorderColor(OpenfyTheme.clay)) })
            else -> ({ BottomSheetDefaults.DragHandle() })
        },
        sheetState=sheetState
    ) {
        Column(Modifier.fillMaxWidth().then(if (isMinimal) Modifier.minimalSheetTopBorder(minimalControlBorderColor(OpenfyTheme.tokens)) else Modifier)) {
            if (isMinimal) {
                Box(Modifier.fillMaxWidth().padding(top = 12.dp, bottom = 4.dp), contentAlignment = Alignment.Center) {
                    Box(Modifier.size(width = 36.dp, height = 2.dp).background(minimalControlBorderColor(OpenfyTheme.tokens)))
                }
            }
            Text(uiText("android.ui.addToLibrary"),style=MaterialTheme.typography.titleLarge,
                modifier=Modifier.padding(start=Gutter,end=Gutter,top=if (isMinimal) 8.dp else 0.dp,bottom=8.dp))
            if (isMinimal) MinimalHairlineDivider(colors.line)
            SheetAction(Icons.Default.UploadFile,uiText("android.settings.importFiles")) { dismissAndRun(importFiles) }
            SheetAction(Icons.Default.FolderOpen,uiText("android.settings.importFolder")) { dismissAndRun(importFolder) }
            SheetAction(Icons.Default.PlaylistAdd,uiText("collection.createPlaylist")) { dismissAndRun(createPlaylist) }
            Spacer(Modifier.height(16.dp))
        }
    }
}

@Composable internal fun PlaylistPickerSheet(playlists: List<PlaylistRow>,dismiss: ()->Unit,onSelect: (PlaylistRow)->Unit,onCreate: ()->Unit,songMap: Map<String,Song> = emptyMap()) {
    val colors = OpenfyTheme.colors
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val isMinimal = OpenfyTheme.isMinimal
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val scope = rememberCoroutineScope()
    fun dismissAndRun(action: () -> Unit) {
        scope.launch { sheetState.hide() }.invokeOnCompletion {
            dismiss()
            action()
        }
    }
    ModalBottomSheet(
        onDismissRequest=dismiss,
        sheetState=sheetState,
        shape=when {
            isMinimal -> MinimalSheetShape
            isClay -> claySheetShape()
            else -> BottomSheetDefaults.ExpandedShape
        },
        tonalElevation=if (isMinimal) 0.dp else BottomSheetDefaults.Elevation,
        scrimColor=if (isMinimal) minimalScrimColor(colors) else BottomSheetDefaults.ScrimColor,
        containerColor=when {
            isMinimal -> colors.surface
            isClay -> colors.surface
            OpenfyTheme.isGlass -> colors.glassSolid
            else -> BottomSheetDefaults.ContainerColor
        },
        contentColor=if (isClay || isMinimal) colors.text else contentColorFor(BottomSheetDefaults.ContainerColor),
        dragHandle=when {
            isMinimal -> null
            isClay -> ({ BottomSheetDefaults.DragHandle(color = clayBorderColor(OpenfyTheme.clay)) })
            else -> ({ BottomSheetDefaults.DragHandle() })
        }
    ) {
        Column(Modifier.fillMaxWidth().then(if (isMinimal) Modifier.minimalSheetTopBorder(minimalControlBorderColor(OpenfyTheme.tokens)) else Modifier)) {
            if (isMinimal) {
                Box(Modifier.fillMaxWidth().padding(top = 12.dp, bottom = 4.dp), contentAlignment = Alignment.Center) {
                    Box(Modifier.size(width = 36.dp, height = 2.dp).background(minimalControlBorderColor(OpenfyTheme.tokens)))
                }
            }
            Text(LocalStrings.current.t("player.addToPlaylist"),style=MaterialTheme.typography.titleLarge,modifier=Modifier.padding(24.dp))
            if (isMinimal) MinimalHairlineDivider(colors.line)
            LazyColumn(Modifier.heightIn(max=440.dp)) {
                items(playlists,key={ it.id }) { row ->
                    val ids=remember(row.entries) { CollectionRules.entries(row.entries) }
                    val artwork=remember(ids,songMap) { ids.asSequence().mapNotNull { songMap[it]?.artwork }.distinct().take(4).toList() }
                    Row(Modifier.fillMaxWidth()
                        .then(if (isMinimal) Modifier.minimalFocusRing(RectangleShape, inward = true) else Modifier.openfyFocusRing(RectangleShape, offset = (-2).dp))
                        .clickable(role=Role.Button) { dismissAndRun { onSelect(row) } }.heightIn(min=64.dp).padding(horizontal=24.dp,vertical=8.dp),
                        verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(12.dp)) {
                        val cover=Modifier.size(48.dp).clip(sheetArtShape())
                        if(artwork.isEmpty()) Cover(null,cover,48.dp,background=colors.raised) else ArtworkMosaic(artwork,cover,48.dp)
                        Column(Modifier.weight(1f)) {
                            Text(row.name,color=colors.text,style=MaterialTheme.typography.titleSmall,maxLines=1,overflow=TextOverflow.Ellipsis)
                            Text(LocalStrings.current.tp("counts.song",ids.size),color=colors.textMuted,style=MaterialTheme.typography.bodySmall)
                        }
                    }
                    if (isMinimal) MinimalHairlineDivider(colors.line)
                }
                item {
                    if (isMinimal) {
                        Box(Modifier.padding(horizontal = 16.dp, vertical = 12.dp)) {
                            MinimalSecondaryButton(onClick = { dismissAndRun(onCreate) }) { Text(LocalStrings.current.t("collection.createPlaylist")) }
                        }
                    } else {
                        TextButton(onClick={ dismissAndRun(onCreate) },modifier=Modifier.padding(horizontal=12.dp).heightIn(min=48.dp)) { Text(LocalStrings.current.t("collection.createPlaylist")) }
                    }
                }
            }
        }
    }
}

@Composable internal fun PlaylistNameDialog(playlist: PlaylistRow?,dismiss: ()->Unit,save: (String)->Unit) {
    val colors = OpenfyTheme.colors
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val isMinimal = OpenfyTheme.isMinimal
    var name by rememberSaveable(playlist?.id) { mutableStateOf(playlist?.name.orEmpty()) }
    AlertDialog(
        onDismissRequest=dismiss,
        modifier=if (isMinimal) Modifier.border(1.dp, minimalControlBorderColor(OpenfyTheme.tokens), MinimalDialogShape) else Modifier,
        shape=when {
            isMinimal -> MinimalDialogShape
            isClay -> clayDialogShape()
            else -> AlertDialogDefaults.shape
        },
        tonalElevation=if (isMinimal) 0.dp else AlertDialogDefaults.TonalElevation,
        containerColor=when {
            isMinimal -> colors.surface
            isClay -> colors.surface
            OpenfyTheme.isGlass -> colors.glassSolid
            else -> AlertDialogDefaults.containerColor
        },
        titleContentColor=if (isClay || isMinimal) colors.text else AlertDialogDefaults.titleContentColor,
        title={ Text(LocalStrings.current.t(if (playlist == null) "collection.createPlaylist" else "common.rename")) },
        text={
            OutlinedTextField(
                name,
                { name=it.take(100) },
                label={ Text(LocalStrings.current.t("collection.playlistNameLabel")) },
                singleLine=true,
                shape=when {
                    isMinimal -> MinimalControlShape
                    isClay -> RoundedCornerShape(18.dp)
                    else -> OutlinedTextFieldDefaults.shape
                },
                colors=when {
                    isMinimal -> minimalTextFieldColors(colors)
                    isClay -> clayTextFieldColors(colors)
                    else -> OutlinedTextFieldDefaults.colors()
                }
            )
        },
        confirmButton={ TextButton(enabled=name.isNotBlank(),onClick={ save(name) }) { Text(LocalStrings.current.t("common.save")) } },
        dismissButton={ TextButton(onClick=dismiss) { Text(LocalStrings.current.t("common.cancel")) } }
    )
}

private data class SongMetadataKey(val id: String, val metadata: String)
private val genreCache = object : LinkedHashMap<SongMetadataKey, List<String>>(128, 0.75f, true) {
    override fun removeEldestEntry(eldest: Map.Entry<SongMetadataKey, List<String>>?) = size > 2000
}
private fun songGenres(song: Song): List<String> = synchronized(genreCache) {
    genreCache.getOrPut(SongMetadataKey(song.id, song.metadata)) {
        runCatching {
            Json.parseToJsonElement(song.metadata).jsonObject["genres"]?.jsonArray?.mapNotNull { it.jsonPrimitive.contentOrNull }
        }.getOrNull().orEmpty()
    }
}

/** Stored value of the option for songs without a genre, the same one the web uses. */
internal const val NoGenre = "Sin género"
internal fun genresOrNone(song: Song): List<String> = songGenres(song).ifEmpty { listOf(NoGenre) }

/** Distinct values to choose from, ignoring case and accents, in alphabetical order. */
internal fun filterOptions(values: Sequence<String>): List<String> =
    values.map(String::trim).filter(String::isNotEmpty).distinctBy(::foldForSearch).sortedBy(::foldForSearch).toList()

@kotlinx.serialization.Serializable
internal data class Filters(val source: String = "all",val downloaded: Boolean = false,val favorite: Boolean = false,
    val artist: String = "",val album: String = "",val genre: String = "",val sort: String = "default",val descending: Boolean = false) {
    val hasActiveFilters: Boolean
        get()=source!="all" || downloaded || favorite || artist.isNotEmpty() || album.isNotEmpty() || genre.isNotBlank()

    fun clearFilters() = Filters(sort=sort,descending=descending)

    fun apply(songs: List<Song>,query: String,stats: Map<String,List<ListeningRow>>): List<Song> {
        val artist=foldForSearch(artist); val album=foldForSearch(album); val genre=foldForSearch(genre); val text=foldForSearch(query)
        val filtered=if (!hasActiveFilters && text.isEmpty()) songs else songs.filter { song ->
            (source=="all" || song.source==source) && (!downloaded || song.offlineReady) && (!favorite || song.favorite) &&
                (artist.isEmpty() || artist==foldForSearch(song.artist)) && (album.isEmpty() || album==foldForSearch(song.album)) &&
                (genre.isEmpty() || genresOrNone(song).any { genre==foldForSearch(it) }) &&
                (text.isEmpty() || text in foldForSearch("${song.title} ${song.artist} ${song.album}"))
        }
        val comparator: Comparator<Song>?=when(sort) { "title" -> compareBy { it.title.lowercase() }; "artist" -> compareBy { it.artist.lowercase() }; "album" -> compareBy { it.album.lowercase() }
            "duration" -> compareBy { it.duration }; "plays" -> compareBy { stats[it.id]?.sumOf { row -> row.plays } ?: 0 }
            "minutes" -> compareBy { stats[it.id]?.sumOf { row -> row.listenedMs } ?: 0 }; "added" -> compareBy { it.addedAt }; else -> null }
        return if(comparator==null) filtered else filtered.sortedWith(if(descending) comparator.reversed() else comparator)
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable internal fun FilterDialog(initial: Filters,songs: List<Song>,save: (Filters)->Unit,dismiss: ()->Unit) {
    val colors = OpenfyTheme.colors
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val isMinimal = OpenfyTheme.isMinimal
    val strings = LocalStrings.current
    var value by remember { mutableStateOf(initial) }
    var choosing by remember { mutableStateOf<FilterField?>(null) }
    val fieldShape = when {
        isMinimal -> MinimalControlShape
        isClay -> RoundedCornerShape(18.dp)
        else -> OutlinedTextFieldDefaults.shape
    }
    val fieldColors = when {
        isMinimal -> minimalTextFieldColors(colors)
        isClay -> clayTextFieldColors(colors)
        else -> OutlinedTextFieldDefaults.colors()
    }
    val checkboxColors = when {
        isMinimal -> minimalCheckboxColors(colors)
        isClay -> CheckboxDefaults.colors(
            checkedColor = colors.accent,
            checkmarkColor = colors.onAccent,
            uncheckedColor = clayBorderColor(OpenfyTheme.clay)
        )
        else -> CheckboxDefaults.colors()
    }
    AlertDialog(
        onDismissRequest=dismiss,
        modifier=if (isMinimal) Modifier.border(1.dp, minimalControlBorderColor(OpenfyTheme.tokens), MinimalDialogShape) else Modifier,
        shape=when {
            isMinimal -> MinimalDialogShape
            isClay -> clayDialogShape()
            else -> AlertDialogDefaults.shape
        },
        tonalElevation=if (isMinimal) 0.dp else AlertDialogDefaults.TonalElevation,
        containerColor=when {
            isMinimal -> colors.surface
            isClay -> colors.surface
            OpenfyTheme.isGlass -> colors.glassSolid
            else -> AlertDialogDefaults.containerColor
        },
        titleContentColor=if (isClay || isMinimal) colors.text else AlertDialogDefaults.titleContentColor,
        textContentColor=if (isClay || isMinimal) colors.text else AlertDialogDefaults.textContentColor,
        title={ Text(strings.t(choosing?.label ?: "library.filters.showFilters")) },text={
        choosing?.let { field ->
            FilterChoices(field,songs,when(field) { FilterField.Artist -> value.artist; FilterField.Album -> value.album; FilterField.Genre -> value.genre },fieldShape,fieldColors) { chosen ->
                value=when(field) {
                    FilterField.Artist -> value.copy(artist=chosen)
                    FilterField.Album -> value.copy(album=chosen)
                    FilterField.Genre -> value.copy(genre=chosen)
                }
                choosing=null
            }
        } ?:
        Column(Modifier.verticalScroll(rememberScrollState()),verticalArrangement=Arrangement.spacedBy(8.dp)) {
            FilterValueRow(strings.t("library.filters.artistLabel"),value.artist.ifBlank { strings.t("library.filters.allArtists") }) { choosing=FilterField.Artist }
            FilterValueRow(strings.t("library.filters.albumLabel"),value.album.ifBlank { strings.t("library.filters.allAlbums") }) { choosing=FilterField.Album }
            FilterValueRow(strings.t("library.filters.genreLabel"),genreLabel(value.genre,strings).ifBlank { strings.t("library.filters.allGenres") }) { choosing=FilterField.Genre }
            if (isClay || isMinimal) {
                FlowRow(horizontalArrangement=Arrangement.spacedBy(8.dp), verticalArrangement=Arrangement.spacedBy(8.dp)) {
                    listOf("all" to strings.t("mostPlayed.period.allShort"),"local" to "Local","youtube" to "YouTube").forEach { (id,label) ->
                        PillChip(label, value.source == id) { value = value.copy(source = id) }
                    }
                }
            } else {
                Row(horizontalArrangement=Arrangement.spacedBy(8.dp)) { listOf("all" to strings.t("mostPlayed.period.allShort"),"local" to "Local","youtube" to "YouTube").forEach { (id,label) -> FilterChip(value.source==id,{ value=value.copy(source=id) },label={ Text(label) }) } }
            }
            Row(verticalAlignment=Alignment.CenterVertically) { Checkbox(value.downloaded,{ value=value.copy(downloaded=it) },colors=checkboxColors); Text(strings.t("library.filters.downloadedOnly")) }
            Row(verticalAlignment=Alignment.CenterVertically) { Checkbox(value.favorite,{ value=value.copy(favorite=it) },colors=checkboxColors); Text(strings.t("library.filters.favoritesOnly")) }
            var menu by remember { mutableStateOf(false) }
            val labels=mapOf("default" to "default","title" to "title","artist" to "artist","album" to "album","duration" to "duration","plays" to "plays","minutes" to "minutes","added" to "recentlyAdded").mapValues { strings.t("library.sort.${it.value}") }
            Box {
                if (isMinimal) MinimalSecondaryButton(onClick={ menu=true }) { Text(strings.t("library.filters.sortLabel","label" to labels[value.sort])) }
                else TextButton(onClick={ menu=true }) { Text(strings.t("library.filters.sortLabel","label" to labels[value.sort])) }
                DropdownMenu(
                    menu,
                    { menu=false },
                    shape=if (isMinimal) MinimalControlShape else MenuDefaults.shape,
                    tonalElevation=if (isMinimal) 0.dp else MenuDefaults.TonalElevation,
                    shadowElevation=if (isMinimal) 0.dp else MenuDefaults.ShadowElevation,
                    border=if (isMinimal) BorderStroke(1.dp, minimalControlBorderColor(OpenfyTheme.tokens)) else null,
                    containerColor=when {
                        isMinimal -> colors.surface
                        isClay -> colors.glassSolid
                        else -> MenuDefaults.containerColor
                    }
                ) {
                    labels.forEach { (id,label) -> DropdownMenuItem(text={ Text(label) },onClick={ value=value.copy(sort=id); menu=false }) }
                }
            }
            Row(verticalAlignment=Alignment.CenterVertically) { Checkbox(value.descending,{ value=value.copy(descending=it) },colors=checkboxColors); Text(strings.t("library.filters.descending")) }
        }
    },confirmButton={ if(choosing==null) TextButton(onClick={ save(value) }) { Text(strings.t("android.filters.apply")) } },
    dismissButton={
        if(choosing!=null) TextButton(onClick={ choosing=null }) { Text(strings.t("common.back")) }
        else TextButton(onClick={ value=Filters() }) { Text(strings.t("android.filters.reset")) }
    })
}

private enum class FilterField(val label: String,val all: String) {
    Artist("library.filters.artistLabel","library.filters.allArtists"),
    Album("library.filters.albumLabel","library.filters.allAlbums"),
    Genre("library.filters.genreLabel","library.filters.allGenres"),
}

private fun genreLabel(value: String,strings: OpenfyStrings) = if(value==NoGenre) strings.t("library.filters.noGenre") else value

@Composable private fun FilterValueRow(label: String,value: String,onClick: ()->Unit) {
    val colors=OpenfyTheme.colors
    val shape=if(OpenfyTheme.isMinimal) RectangleShape else RoundedCornerShape(Radii.row)
    Row(Modifier.fillMaxWidth().openfyFocusRing(shape).clip(shape).clickable(role=Role.Button,onClick=onClick).heightIn(min=52.dp),
        verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(8.dp)) {
        Column(Modifier.weight(1f)) {
            Text(label,color=colors.textMuted,style=MaterialTheme.typography.bodySmall)
            Text(value,color=colors.text,style=MaterialTheme.typography.bodyLarge,maxLines=1,overflow=TextOverflow.Ellipsis)
        }
        Icon(Icons.Default.ChevronRight,null,tint=colors.textMuted)
    }
}

@Composable private fun FilterChoices(field: FilterField,songs: List<Song>,current: String,shape: Shape,fieldColors: TextFieldColors,choose: (String)->Unit) {
    val strings=LocalStrings.current
    val colors=OpenfyTheme.colors
    val options=remember(field,songs) {
        filterOptions(songs.asSequence().flatMap { song -> when(field) {
            FilterField.Artist -> sequenceOf(song.artist)
            FilterField.Album -> sequenceOf(song.album)
            FilterField.Genre -> genresOrNone(song).asSequence()
        } })
    }
    var text by remember(field) { mutableStateOf("") }
    val shown=remember(options,text) { val query=foldForSearch(text); if(query.isEmpty()) options else options.filter { query in foldForSearch(it) } }
    Column(verticalArrangement=Arrangement.spacedBy(8.dp)) {
        if(options.size>10) OutlinedTextField(text,{ text=it },Modifier.fillMaxWidth(),label={ Text(strings.t("nav.search")) },singleLine=true,shape=shape,colors=fieldColors)
        LazyColumn(Modifier.heightIn(max=360.dp).selectableGroup()) {
            if(text.isBlank()) item(key="all") { FilterChoice(strings.t(field.all),current.isBlank(),colors) { choose("") } }
            items(shown,key={ "option:$it" }) { option ->
                FilterChoice(if(field==FilterField.Genre) genreLabel(option,strings) else option,foldForSearch(option)==foldForSearch(current),colors) { choose(option) }
            }
        }
    }
}

@Composable private fun FilterChoice(label: String,selected: Boolean,colors: OpenfyColors,onClick: ()->Unit) {
    Row(Modifier.fillMaxWidth().openfyFocusRing(RectangleShape,offset=(-2).dp).selectable(selected,role=Role.RadioButton,onClick=onClick).heightIn(min=48.dp),
        verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(8.dp)) {
        Text(label,Modifier.weight(1f),color=colors.text,style=MaterialTheme.typography.bodyLarge,maxLines=2,overflow=TextOverflow.Ellipsis)
        if(selected) Icon(Icons.Default.Check,null,tint=colors.accent)
    }
}
