package app.openfy.android.ui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import app.openfy.android.data.DownloadRow
import app.openfy.android.data.PlaylistRow
import app.openfy.android.data.Song
import java.util.Locale

/** Active transfers first and finished songs last, by title inside each group. */
internal fun orderedDownloads(downloads: List<DownloadRow>, songMap: Map<String, Song>): List<DownloadRow> =
    downloads.filter { it.state != "removed" && it.id in songMap }.sortedWith(
        compareBy<DownloadRow> {
            when (it.state) { "downloading", "verifying" -> 0; "queued" -> 1; "paused" -> 2; "error" -> 3; else -> 4 }
        }.thenBy(String.CASE_INSENSITIVE_ORDER) { songMap.getValue(it.id).title }.thenBy { it.id }
    )

/** The download notification reports the same whole percentage. */
internal fun downloadPercent(row: DownloadRow): Int? =
    if (row.total > 0) ((row.bytes * 100) / row.total).toInt().coerceIn(0, 100) else null

@OptIn(ExperimentalLayoutApi::class)
internal fun LazyListScope.downloadsItems(vm: OpenfyViewModel,downloads: List<DownloadRow>,playlists: List<PlaylistRow>,
    keptAlbums: Map<String,String>,songMap: Map<String,Song>,currentId: String?,strings: OpenfyStrings,
    download: (Song)->Unit,onRemove: (Song)->Unit,onSongActions: (Song)->Unit) {
    val visible=orderedDownloads(downloads,songMap)
    val keptPlaylists=playlists.filter { it.keepDownloaded }
    if(visible.isEmpty() && keptPlaylists.isEmpty() && keptAlbums.isEmpty()) {
        gutterItem("downloads:empty") {
            Column(Modifier.padding(top=SectionGap),verticalArrangement=Arrangement.spacedBy(8.dp)) {
                Text(strings.t("downloads.emptyTitle"),style=MaterialTheme.typography.titleLarge)
                Text(strings.t("downloads.emptySubtitle"),color=OpenfyTheme.colors.textMuted,style=MaterialTheme.typography.bodyMedium)
                PrimaryActionButton(strings.t("home.searchMusic"),icon=Icons.Default.Search) { vm.selectTab(1) }
            }
        }
        return
    }
    val ready=visible.filter { it.state=="ready" }.map { songMap.getValue(it.id) }
    val megabytes=String.format(Locale.US,"%.1f",visible.sumOf { it.bytes }.toDouble()/1_048_576)
    gutterItem("downloads:summary") {
        Row(Modifier.fillMaxWidth().padding(vertical=8.dp),verticalAlignment=Alignment.CenterVertically,
            horizontalArrangement=Arrangement.spacedBy(12.dp)) {
            Text("${strings.tp("counts.song",ready.size)} · $megabytes MB",Modifier.weight(1f),
                color=OpenfyTheme.colors.textMuted,style=MaterialTheme.typography.bodyMedium)
            if(ready.isNotEmpty()) PrimaryActionButton(strings.t("collection.play"),icon=Icons.Default.PlayArrow) { vm.play(ready.first(),ready) }
        }
    }
    val active=visible.filter { it.state=="downloading" || it.state=="queued" }.map { it.id }
    val paused=visible.filter { it.state=="paused" }.map { it.id }
    val failed=visible.filter { it.state=="error" }
    if(active.isNotEmpty() || paused.isNotEmpty() || failed.isNotEmpty()) gutterItem("downloads:controls") {
        FlowRow(horizontalArrangement=Arrangement.spacedBy(8.dp),verticalArrangement=Arrangement.spacedBy(8.dp)) {
            if(active.isNotEmpty()) SecondaryActionButton(strings.t("downloads.pauseAll"),icon=Icons.Default.Pause) { vm.setDownloadsPaused(active,true) }
            if(paused.isNotEmpty()) SecondaryActionButton(strings.t("downloads.resumeAll"),icon=Icons.Default.PlayArrow) { vm.setDownloadsPaused(paused,false) }
            if(failed.isNotEmpty()) SecondaryActionButton(strings.t("downloads.retryFailed"),icon=Icons.Default.Refresh) {
                failed.forEach { download(songMap.getValue(it.id)) }
            }
        }
    }
    if(keptPlaylists.isNotEmpty() || keptAlbums.isNotEmpty()) {
        gutterItem("downloads:kept") { SectionTitle(strings.t("downloads.keptDownloaded")) }
        gutterItems(keptPlaylists,key={ "downloads:kept-playlist:${it.id}" }) { row ->
            KeptRow(row.name,strings) { vm.stopKeepingPlaylist(row) }
        }
        gutterItems(keptAlbums.entries.toList(),key={ "downloads:kept-album:${it.key}" }) { (id,title) ->
            KeptRow(title,strings) { vm.stopKeepingAlbum(id) }
        }
        if(visible.isNotEmpty()) gutterItem("downloads:songs") { SectionTitle(strings.t("library.tabs.songs")) }
    }
    gutterItems(visible,key={ "downloads:song:${it.id}" }) { row ->
        val song=songMap.getValue(row.id)
        var menuOpen by remember { mutableStateOf(false) }
        SongRow(
            song,currentId,{ if(row.state=="ready") vm.play(song,ready) else vm.play(song) },{ menuOpen=true },
            status={ if(row.state!="ready") DownloadStatus(row) },
            actions={
                when(row.state) {
                    "error" -> ActionIcon(Icons.Default.Refresh,strings.t("common.retry"),action={ download(song) })
                    "paused" -> ActionIcon(Icons.Default.PlayArrow,strings.t("downloads.resume")) { vm.app.downloads.pause(row.id,false) }
                    "downloading","queued" -> ActionIcon(Icons.Default.Pause,strings.t("downloads.pause")) { vm.app.downloads.pause(row.id,true) }
                }
            },
            menu={
                val isClay = OpenfyTheme.style == OpenfyThemeStyle.Clay
                val isMinimal = OpenfyTheme.isMinimal
                DropdownMenu(
                    expanded=menuOpen,
                    onDismissRequest={ menuOpen=false },
                    shape=if (isMinimal) MinimalControlShape else MenuDefaults.shape,
                    tonalElevation=if (isMinimal) 0.dp else MenuDefaults.TonalElevation,
                    shadowElevation=if (isMinimal) 0.dp else MenuDefaults.ShadowElevation,
                    border=if (isMinimal) BorderStroke(1.dp, minimalControlBorderColor(OpenfyTheme.tokens)) else null,
                    containerColor=when {
                        isMinimal -> OpenfyTheme.colors.surface
                        isClay -> OpenfyTheme.colors.glassSolid
                        else -> MenuDefaults.containerColor
                    }
                ) {
                    DropdownMenuItem(text={ Text(strings.t(if(row.state=="ready") "player.removeDownload" else "downloads.cancelDownload")) },
                        onClick={ menuOpen=false; onRemove(song) })
                    DropdownMenuItem(text={ Text(strings.t("player.songOptions")) },
                        onClick={ menuOpen=false; onSongActions(song) })
                }
            }
        )
    }
}

@Composable
private fun KeptRow(title: String,strings: OpenfyStrings,stop: ()->Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min=56.dp),verticalAlignment=Alignment.CenterVertically) {
        Text(title,Modifier.weight(1f),color=OpenfyTheme.colors.text,style=MaterialTheme.typography.titleSmall,
            maxLines=2,overflow=TextOverflow.Ellipsis)
        TextButton(onClick=stop,modifier=Modifier.heightIn(min=48.dp).semantics {
            contentDescription="${strings.t("downloads.stopUpdating")}: $title"
        }) { Text(strings.t("downloads.stopUpdating")) }
    }
}

@Composable
private fun DownloadStatus(row: DownloadRow) {
    val colors=OpenfyTheme.colors
    val strings=LocalStrings.current
    val percent=downloadPercent(row)
    val status=when(row.state) {
        "verifying" -> strings.t("downloads.verifying")
        "paused" -> listOfNotNull(strings.t("player.pausedStatus"),percent?.let { "$it %" }).joinToString(" · ")
        "error" -> strings.t("downloads.failed")
        "downloading" -> percent?.let { strings.t("downloads.downloading","progress" to it) } ?: strings.t("downloads.preparing")
        else -> strings.t("downloads.queued")
    }
    Text(status,color=colors.textMuted,style=MaterialTheme.typography.bodySmall,maxLines=2,overflow=TextOverflow.Ellipsis)
    val isMinimal = OpenfyTheme.isMinimal
    val progressModifier=Modifier.fillMaxWidth().padding(top=4.dp,end=8.dp).height(if (isMinimal) 2.dp else 3.dp)
    val trackColor = if (isMinimal) minimalControlBorderColor(OpenfyTheme.tokens) else colors.raised
    val cap = if (isMinimal) StrokeCap.Butt else StrokeCap.Round
    if(row.total>0 && (row.state=="downloading" || row.state=="paused")) {
        LinearProgressIndicator(
            progress={ (row.bytes.toFloat()/row.total).coerceIn(0f,1f) },modifier=progressModifier,
            color=colors.accent,trackColor=trackColor,strokeCap=cap,gapSize=0.dp,drawStopIndicator={}
        )
    } else if(row.state=="downloading" || row.state=="verifying") {
        LinearProgressIndicator(modifier=progressModifier,color=colors.accent,trackColor=trackColor,strokeCap=cap)
    }
}
