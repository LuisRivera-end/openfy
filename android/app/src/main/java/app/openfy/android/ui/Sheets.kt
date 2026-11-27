@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
package app.openfy.android.ui

import androidx.compose.foundation.clickable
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
    onDownload: (Song)->Unit,onRemoveDownload: (Song)->Unit,onOpenRemote: (String,String,String)->Unit,onPlaylistPicker: (Song)->Unit,onOpenEqualizer: (()->Unit)? = null) {
    val strings = LocalStrings.current
    val colors = OpenfyTheme.colors
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val sheetBg = when {
        isClay -> colors.surface
        isLilacGlass(colors) -> colors.glassSolid
        else -> colors.surface
    }
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val scope = rememberCoroutineScope()
    fun dismissSheet(after: () -> Unit = {}) {
        scope.launch { sheetState.hide() }.invokeOnCompletion {
            dismiss()
            after()
        }
    }
    ModalBottomSheet(
        onDismissRequest=dismiss,
        sheetState=sheetState,
        shape=if (isClay) claySheetShape() else BottomSheetDefaults.ExpandedShape,
        containerColor=sheetBg,
        contentColor=colors.text,
        dragHandle=if (isClay) ({ BottomSheetDefaults.DragHandle(color = clayBorderColor(colors)) }) else ({ BottomSheetDefaults.DragHandle() })
    ) {
        Text(song.title,style=MaterialTheme.typography.titleMedium,modifier=Modifier.padding(horizontal=24.dp,vertical=12.dp))
        SheetAction(if(song.favorite) Icons.Default.Favorite else Icons.Default.FavoriteBorder,if(song.favorite) "Quitar de favoritas" else "Añadir a favoritas") { vm.favorite(song); dismissSheet() }
        SheetAction(Icons.Default.QueueMusic,"Añadir a la cola") { vm.queue(song); dismissSheet() }
        if(song.source=="youtube") SheetAction(Icons.Default.Download,if(song.offlineReady) "Eliminar descarga" else "Descargar") {
            if(song.offlineReady) dismissSheet { onRemoveDownload(song) }
            else { onDownload(song); dismissSheet() }
        }
        song.albumId?.let { id -> SheetAction(Icons.Default.Album,"Ir al álbum") { dismissSheet { onOpenRemote("album",id,song.album) } } }
        song.artistId?.let { id -> SheetAction(Icons.Default.Person,"Ir al artista") { dismissSheet { onOpenRemote("artist",id,song.artist) } } }
        SheetAction(Icons.Default.PlaylistAdd,"Añadir a playlist") { dismissSheet { onPlaylistPicker(song) } }
        onOpenEqualizer?.let { open -> SheetAction(Icons.Default.GraphicEq,strings.t("settings.equalizer.open")) { dismissSheet { open() } } }
        playlist?.let { row ->
            val ids=CollectionRules.entries(row.entries)
            val index=ids.indexOf(song.id)
            if(index>=0) {
                SheetAction(Icons.Default.RemoveCircleOutline,"Quitar de esta playlist") { vm.run { vm.app.repository.savePlaylist(row.copy(entries=CollectionRules.encode(ids.filterNot { it==song.id }))) }; dismissSheet() }
                if(index>0) SheetAction(Icons.Default.ArrowUpward,"Subir en la playlist") { val next=ids.toMutableList(); Collections.swap(next,index,index-1); vm.run { vm.app.repository.savePlaylist(row.copy(entries=CollectionRules.encode(next))) }; dismissSheet() }
                if(index<ids.lastIndex) SheetAction(Icons.Default.ArrowDownward,"Bajar en la playlist") { val next=ids.toMutableList(); Collections.swap(next,index,index+1); vm.run { vm.app.repository.savePlaylist(row.copy(entries=CollectionRules.encode(next))) }; dismissSheet() }
            }
        }
        Spacer(Modifier.height(24.dp))
    }
}

@Composable private fun SheetAction(icon: ImageVector,label: String,action: ()->Unit) {
    val colors = OpenfyTheme.colors
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val rowBg = if (isLilacGlass(colors) || isClay) Color.Transparent else colors.surface
    ListItem(
        headlineContent={ Text(label,style=MaterialTheme.typography.bodyMedium) },
        leadingContent={ Icon(icon,null) },
        modifier=Modifier.fillMaxWidth().heightIn(min=52.dp)
            .then(if (isClay) Modifier.openfyFocusRing(RoundedCornerShape(14.dp), offset = (-2).dp) else Modifier)
            .clickable(onClick=action),
        colors=ListItemDefaults.colors(containerColor=rowBg)
    )
}

@Composable internal fun LibraryAddSheet(
    dismiss: ()->Unit,importFiles: ()->Unit,importFolder: ()->Unit,createPlaylist: ()->Unit
) {
    val colors = OpenfyTheme.colors
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    val sheetBg = when {
        isClay -> colors.surface
        isLilacGlass(colors) -> colors.glassSolid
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
        shape=if (isClay) claySheetShape() else BottomSheetDefaults.ExpandedShape,
        containerColor=sheetBg,
        contentColor=colors.text,
        dragHandle=if (isClay) ({ BottomSheetDefaults.DragHandle(color = clayBorderColor(colors)) }) else ({ BottomSheetDefaults.DragHandle() }),
        sheetState=sheetState
    ) {
        Text("Añadir a tu biblioteca",style=MaterialTheme.typography.titleLarge,
            modifier=Modifier.padding(start=Gutter,end=Gutter,bottom=8.dp))
        SheetAction(Icons.Default.UploadFile,"Importar archivos") { dismissAndRun(importFiles) }
        SheetAction(Icons.Default.FolderOpen,"Importar carpeta") { dismissAndRun(importFolder) }
        SheetAction(Icons.Default.PlaylistAdd,"Crear playlist") { dismissAndRun(createPlaylist) }
        Spacer(Modifier.height(16.dp))
    }
}

@Composable internal fun PlaylistPickerSheet(playlists: List<PlaylistRow>,dismiss: ()->Unit,onSelect: (PlaylistRow)->Unit,onCreate: ()->Unit) {
    val colors = OpenfyTheme.colors
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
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
        shape=if (isClay) claySheetShape() else BottomSheetDefaults.ExpandedShape,
        containerColor=when {
            isClay -> colors.surface
            isLilacGlass(colors) -> colors.glassSolid
            else -> BottomSheetDefaults.ContainerColor
        },
        contentColor=if (isClay) colors.text else contentColorFor(BottomSheetDefaults.ContainerColor),
        dragHandle=if (isClay) ({ BottomSheetDefaults.DragHandle(color = clayBorderColor(colors)) }) else ({ BottomSheetDefaults.DragHandle() })
    ) {
        Text("Añadir a playlist",style=MaterialTheme.typography.titleLarge,modifier=Modifier.padding(24.dp))
        LazyColumn(Modifier.heightIn(max=440.dp)) {
            items(playlists,key={ it.id }) { row ->
                TextButton(onClick={ dismissAndRun { onSelect(row) } },modifier=Modifier.fillMaxWidth().heightIn(min=48.dp)) { Text(row.name,Modifier.fillMaxWidth()) }
            }
            item { TextButton(onClick={ dismissAndRun(onCreate) },modifier=Modifier.heightIn(min=48.dp)) { Text("Crear playlist") } }
        }
    }
}

@Composable internal fun PlaylistNameDialog(playlist: PlaylistRow?,dismiss: ()->Unit,save: (String)->Unit) {
    val colors = OpenfyTheme.colors
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    var name by rememberSaveable(playlist?.id) { mutableStateOf(playlist?.name.orEmpty()) }
    AlertDialog(
        onDismissRequest=dismiss,
        shape=if (isClay) clayDialogShape() else AlertDialogDefaults.shape,
        containerColor=when {
            isClay -> colors.surface
            isLilacGlass(colors) -> colors.glassSolid
            else -> AlertDialogDefaults.containerColor
        },
        titleContentColor=if (isClay) colors.text else AlertDialogDefaults.titleContentColor,
        title={ Text(if(playlist==null) "Crear playlist" else "Cambiar nombre") },
        text={
            OutlinedTextField(
                name,
                { name=it.take(100) },
                label={ Text("Nombre") },
                singleLine=true,
                shape=if (isClay) RoundedCornerShape(18.dp) else OutlinedTextFieldDefaults.shape,
                colors=if (isClay) clayTextFieldColors(colors) else OutlinedTextFieldDefaults.colors()
            )
        },
        confirmButton={ TextButton(enabled=name.isNotBlank(),onClick={ save(name) }) { Text("Guardar") } },
        dismissButton={ TextButton(onClick=dismiss) { Text("Cancelar") } }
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

@kotlinx.serialization.Serializable
internal data class Filters(val source: String = "all",val downloaded: Boolean = false,val favorite: Boolean = false,
    val artist: String = "",val album: String = "",val genre: String = "",val sort: String = "default",val descending: Boolean = false) {
    val hasActiveFilters: Boolean
        get()=source!="all" || downloaded || favorite || artist.isNotEmpty() || album.isNotEmpty() || genre.isNotBlank()

    fun clearFilters() = Filters(sort=sort,descending=descending)

    fun apply(songs: List<Song>,query: String,stats: Map<String,List<ListeningRow>>): List<Song> {
        val filtered=songs.filter { song ->
            (source=="all" || song.source==source) && (!downloaded || song.offlineReady) && (!favorite || song.favorite) &&
                song.artist.contains(artist,true) && song.album.contains(album,true) &&
                (genre.isBlank() || songGenres(song).any { it.contains(genre,true) }) && "${song.title} ${song.artist} ${song.album}".contains(query,true)
        }
        val comparator: Comparator<Song>?=when(sort) { "title" -> compareBy { it.title.lowercase() }; "artist" -> compareBy { it.artist.lowercase() }; "album" -> compareBy { it.album.lowercase() }
            "duration" -> compareBy { it.duration }; "plays" -> compareBy { stats[it.id]?.sumOf { row -> row.plays } ?: 0 }
            "minutes" -> compareBy { stats[it.id]?.sumOf { row -> row.listenedMs } ?: 0 }; "added" -> compareBy { it.addedAt }; else -> null }
        return if(comparator==null) filtered else filtered.sortedWith(if(descending) comparator.reversed() else comparator)
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable internal fun FilterDialog(initial: Filters,save: (Filters)->Unit,dismiss: ()->Unit) {
    val colors = OpenfyTheme.colors
    val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
    var value by remember { mutableStateOf(initial) }
    val fieldShape = if (isClay) RoundedCornerShape(18.dp) else OutlinedTextFieldDefaults.shape
    val fieldColors = if (isClay) clayTextFieldColors(colors) else OutlinedTextFieldDefaults.colors()
    val checkboxColors = if (isClay) CheckboxDefaults.colors(
        checkedColor = colors.accent,
        checkmarkColor = colors.onAccent,
        uncheckedColor = clayBorderColor(colors)
    ) else CheckboxDefaults.colors()
    AlertDialog(
        onDismissRequest=dismiss,
        shape=if (isClay) clayDialogShape() else AlertDialogDefaults.shape,
        containerColor=when {
            isClay -> colors.surface
            isLilacGlass(colors) -> colors.glassSolid
            else -> AlertDialogDefaults.containerColor
        },
        titleContentColor=if (isClay) colors.text else AlertDialogDefaults.titleContentColor,
        textContentColor=if (isClay) colors.text else AlertDialogDefaults.textContentColor,
        title={ Text("Filtros y orden") },text={
        Column(Modifier.verticalScroll(rememberScrollState()),verticalArrangement=Arrangement.spacedBy(8.dp)) {
            OutlinedTextField(value.artist,{ value=value.copy(artist=it) },label={ Text("Artista") },shape=fieldShape,colors=fieldColors)
            OutlinedTextField(value.album,{ value=value.copy(album=it) },label={ Text("Álbum") },shape=fieldShape,colors=fieldColors)
            OutlinedTextField(value.genre,{ value=value.copy(genre=it) },label={ Text("Género") },shape=fieldShape,colors=fieldColors)
            if (isClay) {
                FlowRow(horizontalArrangement=Arrangement.spacedBy(8.dp), verticalArrangement=Arrangement.spacedBy(8.dp)) {
                    listOf("all" to "Todo","local" to "Local","youtube" to "YouTube").forEach { (id,label) ->
                        PillChip(label, value.source == id) { value = value.copy(source = id) }
                    }
                }
            } else {
                Row { listOf("all" to "Todo","local" to "Local","youtube" to "YouTube").forEach { (id,label) -> FilterChip(value.source==id,{ value=value.copy(source=id) },label={ Text(label) }) } }
            }
            Row(verticalAlignment=Alignment.CenterVertically) { Checkbox(value.downloaded,{ value=value.copy(downloaded=it) },colors=checkboxColors); Text("Solo descargadas") }
            Row(verticalAlignment=Alignment.CenterVertically) { Checkbox(value.favorite,{ value=value.copy(favorite=it) },colors=checkboxColors); Text("Solo favoritas") }
            var menu by remember { mutableStateOf(false) }
            val labels=mapOf("default" to "Original","title" to "Título","artist" to "Artista","album" to "Álbum","duration" to "Duración","plays" to "Reproducciones","minutes" to "Minutos","added" to "Fecha")
            Box { TextButton(onClick={ menu=true }) { Text("Orden: ${labels[value.sort]}") }; DropdownMenu(menu,{ menu=false },containerColor=if(isClay) colors.glassSolid else MenuDefaults.containerColor) {
                labels.forEach { (id,label) -> DropdownMenuItem(text={ Text(label) },onClick={ value=value.copy(sort=id); menu=false }) }
            } }
            Row(verticalAlignment=Alignment.CenterVertically) { Checkbox(value.descending,{ value=value.copy(descending=it) },colors=checkboxColors); Text("Orden descendente") }
        }
    },confirmButton={ TextButton(onClick={ save(value) }) { Text("Aplicar") } },dismissButton={ TextButton(onClick={ save(Filters()) }) { Text("Restablecer") } })
}
