package app.openfy.android.data

import android.content.Context
import android.media.MediaMetadataRetriever
import android.net.Uri
import androidx.documentfile.provider.DocumentFile
import androidx.room.withTransaction
import app.openfy.android.provider.YouTubeRuntime
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.*
import java.io.File
import java.security.MessageDigest
import java.util.UUID

/** The chosen file is empty, damaged or not a supported audio format. */
class InvalidAudioFileException(cause: Throwable? = null) : IllegalArgumentException("Unsupported audio file", cause)
data class ImportResult(val imported: Int, val failed: List<Pair<Uri,String>>, val error: Exception?)

class LibraryRepository(val context: Context, val db: LibraryDatabase, val provider: YouTubeRuntime) {
    val dao = db.library()
    val importing = MutableStateFlow(false)
    var onChanged: () -> Unit = {}

    suspend fun saveRemote(value: JsonObject): Song {
        val videoId = value.getValue("videoId").jsonPrimitive.content
        require(videoId.matches(Regex("[A-Za-z0-9_-]{11}")))
        val id = "youtube:$videoId"
        val mixObj = value["mixAnalysis"] as? JsonObject
        val srvBpm = mixObj?.get("bpm")?.jsonPrimitive?.doubleOrNull?.takeIf { it.isFinite() && it > 0.0 }
        val srvBeatOffsetMs = mixObj?.get("beatOffsetMs")?.jsonPrimitive?.intOrNull
        val srvCamelot = mixObj?.get("camelot")?.jsonPrimitive?.contentOrNull?.takeIf { it.isNotBlank() }
        val hasServerMix = srvBpm != null && srvBeatOffsetMs != null && srvCamelot != null
        return db.withTransaction {
            val previous = dao.song(id)
            val song = Song(id=id,title=value.getValue("title").jsonPrimitive.content,
                artist=value["artists"]?.jsonArray?.joinToString(", ") { it.jsonPrimitive.content }.orEmpty(),
                album=value["album"]?.jsonPrimitive?.contentOrNull.orEmpty(),
                duration=((value["duration"]?.jsonPrimitive?.doubleOrNull ?: 0.0)*1000).toLong(),
                artwork=previous?.artwork?.takeIf { !it.startsWith("https:") && File(it).exists() } ?: value["artwork"]?.jsonPrimitive?.contentOrNull,
                metadata=value.toString(),favorite=previous?.favorite ?: false,addedAt=previous?.addedAt ?: System.currentTimeMillis(),
                offlineReady=previous?.offlineReady ?: false,
                loudnessLufs=previous?.loudnessLufs,truePeakDb=previous?.truePeakDb,loudnessScanned=previous?.loudnessScanned ?: 0,
                bpm=if (hasServerMix) srvBpm else previous?.bpm,
                beatOffsetMs=if (hasServerMix) srvBeatOffsetMs else previous?.beatOffsetMs,
                camelot=if (hasServerMix) srvCamelot else previous?.camelot,
                bpmConfidence=if (hasServerMix) mixObj["bpmConfidence"]?.jsonPrimitive?.doubleOrNull else previous?.bpmConfidence,
                keyConfidence=if (hasServerMix) mixObj["keyConfidence"]?.jsonPrimitive?.doubleOrNull else previous?.keyConfidence,
                introEndMs=if (hasServerMix) mixObj["introEndMs"]?.jsonPrimitive?.intOrNull else previous?.introEndMs,
                outroStartMs=if (hasServerMix) mixObj["outroStartMs"]?.jsonPrimitive?.intOrNull else previous?.outroStartMs,
                introPeakMs=if (hasServerMix) mixObj["introPeakMs"]?.jsonPrimitive?.intOrNull else previous?.introPeakMs,
                outroFadeStartMs=if (hasServerMix) mixObj["outroFadeStartMs"]?.jsonPrimitive?.intOrNull else previous?.outroFadeStartMs,
                introBpm=if (hasServerMix) mixObj["introBpm"]?.jsonPrimitive?.doubleOrNull else previous?.introBpm,
                introDownbeatMs=if (hasServerMix) mixObj["introDownbeatMs"]?.jsonPrimitive?.intOrNull else previous?.introDownbeatMs,
                introGridConfidence=if (hasServerMix) mixObj["introGridConfidence"]?.jsonPrimitive?.doubleOrNull else previous?.introGridConfidence,
                outroBpm=if (hasServerMix) mixObj["outroBpm"]?.jsonPrimitive?.doubleOrNull else previous?.outroBpm,
                outroDownbeatMs=if (hasServerMix) mixObj["outroDownbeatMs"]?.jsonPrimitive?.intOrNull else previous?.outroDownbeatMs,
                outroGridConfidence=if (hasServerMix) mixObj["outroGridConfidence"]?.jsonPrimitive?.doubleOrNull else previous?.outroGridConfidence,
                audibleEndMs=if (hasServerMix) mixObj["audibleEndMs"]?.jsonPrimitive?.intOrNull else previous?.audibleEndMs,
                mixAnalyzedAt=if (hasServerMix) (mixObj["analyzedAt"]?.jsonPrimitive?.longOrNull ?: 0L) else previous?.mixAnalyzedAt,
                mixScanned=if (hasServerMix) 1 else (previous?.mixScanned ?: 0),
                trackNumber=value["trackNumber"]?.jsonPrimitive?.intOrNull?.takeIf { it > 0 } ?: previous?.trackNumber,
                disc=value["disc"]?.jsonPrimitive?.intOrNull?.takeIf { it > 0 } ?: previous?.disc,
                artistId=value["artistRefs"]?.jsonArray?.firstOrNull()?.jsonObject?.get("id")?.jsonPrimitive?.contentOrNull,
                albumId=value["albumId"]?.jsonPrimitive?.contentOrNull,saved=previous?.saved ?: false)
            dao.putSong(song)
            song
        }
    }

    private suspend fun enqueue(kind: String, id: String, revision: Long, payload: JsonObject) {
        val sequence = (dao.meta("sequence")?.toLongOrNull() ?: 0) + 1
        dao.putMeta(SyncMeta("sequence",sequence.toString()))
        dao.coalesce(id)
        dao.enqueue(OutboxRow(UUID.randomUUID().toString(),sequence,kind,id,revision,payload.toString()))
    }

    suspend fun favorite(song: Song) {
        db.withTransaction {
            val current = dao.song(song.id) ?: return@withTransaction
            dao.favorite(song.id,!current.favorite)
            dao.save(song.id)
            if(song.source == "youtube") enqueue("favorite",song.id,0,buildJsonObject {
                put("song",Json.parseToJsonElement(current.metadata)); put("favorite",!current.favorite)
            })
        }
        onChanged()
    }

    suspend fun createPlaylist(name: String): PlaylistRow {
        require(name.trim().length in 1..100)
        val row = PlaylistRow(UUID.randomUUID().toString(),name.trim())
        savePlaylist(row); return row
    }
    suspend fun savePlaylist(row: PlaylistRow) {
        db.withTransaction {
            val prior = dao.playlist(row.id)
            val next = row.copy(revision=(prior?.revision ?: 0)+1)
            dao.putPlaylist(next)
            if(!row.localOnly) enqueue("playlist",row.id,row.syncRevision,playlistPayload(next))
        }
        onChanged()
    }
    suspend fun playlistPayload(row: PlaylistRow): JsonObject = buildJsonObject {
        put("name",row.name)
        put("trackIds",JsonArray(CollectionRules.portable(CollectionRules.entries(row.entries)).map(::JsonPrimitive)))
        put("songs",JsonArray(CollectionRules.portable(CollectionRules.entries(row.entries)).mapNotNull { dao.song(it)?.metadata?.let(Json::parseToJsonElement) }))
    }
    suspend fun addToPlaylist(row: PlaylistRow, song: Song) {
        if(song.source=="youtube") saveRemote(Json.parseToJsonElement(song.metadata).jsonObject)
        dao.save(song.id)
        val latest = dao.playlist(row.id) ?: return
        savePlaylist(latest.copy(entries=CollectionRules.encode((CollectionRules.entries(latest.entries)+song.id).distinct())))
    }
    suspend fun deletePlaylist(row: PlaylistRow) {
        db.withTransaction {
            val locals = CollectionRules.entries(row.entries).filterNot { it.startsWith("youtube:") }
            if(locals.isNotEmpty()) dao.putPlaylist(PlaylistRow(UUID.randomUUID().toString(),"${row.name} (local)",CollectionRules.encode(locals),localOnly=true))
            dao.deletePlaylist(row.id)
            if(!row.localOnly) enqueue("deletePlaylist",row.id,row.syncRevision,buildJsonObject {})
        }
        onChanged()
    }

    suspend fun deleteLocalSong(songId: String): Boolean {
        val song = dao.song(songId) ?: return false
        if (song.source != "local") return false
        var removeArtwork = false
        db.withTransaction {
            dao.deleteSong(song.id)
            for (playlist in dao.playlists()) {
                val entries = CollectionRules.entries(playlist.entries)
                if (song.id !in entries) continue
                val nextEntries = entries.filterNot { it == song.id }
                dao.putPlaylist(playlist.copy(entries = CollectionRules.encode(nextEntries)))
            }
            val artwork = song.artwork
            if (!artwork.isNullOrBlank()) {
                removeArtwork = dao.countSongsByArtwork(artwork) == 0
            }
        }
        withContext(Dispatchers.IO) {
            val root = runCatching { context.filesDir.canonicalFile }.getOrNull()
            fun deleteOwnedFile(path: String?) {
                if (path.isNullOrBlank()) return
                val file = runCatching { File(path).canonicalFile }.getOrNull() ?: return
                if (root != null && file.path.startsWith(root.path + File.separator)) {
                    file.delete()
                }
            }
            deleteOwnedFile(song.path)
            if (removeArtwork) deleteOwnedFile(song.artwork)
        }
        return true
    }

    /** Imports every file it can; one bad file does not stop the rest. */
    suspend fun importUris(uris: List<Uri>): ImportResult = withContext(Dispatchers.IO) {
        importAll(uris.map { it to (DocumentFile.fromSingleUri(context,it)?.name ?: "Canción") })
    }
    suspend fun importFolder(uri: Uri): ImportResult = withContext(Dispatchers.IO) {
        val files = mutableListOf<Pair<Uri,String>>()
        fun visit(file: DocumentFile) {
            if(file.isDirectory) file.listFiles().forEach { visit(it) }
            else if(file.name?.substringAfterLast('.',"")?.lowercase() in setOf("mp3","m4a","aac","flac")) files += file.uri to (file.name ?: "Canción")
        }
        DocumentFile.fromTreeUri(context,uri)?.let { visit(it) }
        importAll(files)
    }
    internal suspend fun importAll(files: List<Pair<Uri,String>>): ImportResult = withContext(Dispatchers.IO) {
        importing.value = true
        val failed = mutableListOf<Pair<Uri,String>>()
        var error: Exception? = null
        try {
            for((uri,name) in files) try { importFile(uri,name) } catch(failure: Exception) {
                if(failure is kotlinx.coroutines.CancellationException) throw failure
                DiagnosticsLog.warn("LibraryRepository","Import failed",failure)
                failed += uri to name; error = failure
            }
        } finally { importing.value = false }
        ImportResult(files.size-failed.size,failed,error)
    }

    internal suspend fun importFile(uri: Uri, name: String) {
        val extension = name.substringAfterLast('.',"").lowercase()
        if(extension !in setOf("mp3","m4a","aac","flac")) throw InvalidAudioFileException()
        val directory = File(context.filesDir,"originals").apply { mkdirs() }
        val id = UUID.randomUUID().toString()
        val temporary = File(directory,"$id.partial")
        val digest = MessageDigest.getInstance("SHA-256")
        var destination: File? = null
        try {
            context.contentResolver.openInputStream(uri)!!.use { input -> temporary.outputStream().use { output ->
                val buffer = ByteArray(64*1024)
                while(true) { val count=input.read(buffer); if(count<0) break; output.write(buffer,0,count); digest.update(buffer,0,count) }
            } }
            if(temporary.length()==0L) throw InvalidAudioFileException()
            val hash = digest.digest().joinToString("") { "%02x".format(it) }
            if(dao.songByHash(hash) != null) return
            val retriever = MediaMetadataRetriever()
            val song = try {
                try { retriever.setDataSource(temporary.absolutePath) } catch(error: RuntimeException) { throw InvalidAudioFileException(error) }
                fun tag(key: Int) = retriever.extractMetadata(key)
                val artwork = retriever.embeddedPicture?.let { bytes ->
                    File(context.filesDir,"artwork").mkdirs()
                    File(context.filesDir,"artwork/$hash.jpg").also { it.writeBytes(bytes) }.absolutePath
                }
                destination = File(directory,"$id.$extension")
                val gain = app.openfy.android.playback.ReplayGainTags.read(temporary)?.takeIf { it.hasGain }
                val trackNum = tag(MediaMetadataRetriever.METADATA_KEY_CD_TRACK_NUMBER)?.substringBefore('/')?.trim()?.toIntOrNull()?.takeIf { it > 0 }
                val discNum = tag(MediaMetadataRetriever.METADATA_KEY_DISC_NUMBER)?.substringBefore('/')?.trim()?.toIntOrNull()?.takeIf { it > 0 }
                Song(loudnessLufs=gain?.let { app.openfy.android.playback.replayGainToLufs(it.trackGainDb!!) },
                    truePeakDb=gain?.trackPeak?.let { app.openfy.android.playback.replayGainPeakToDb(it) },
                    loudnessScanned=if(gain!=null) 1 else 0,id=id,title=tag(MediaMetadataRetriever.METADATA_KEY_TITLE) ?: name.substringBeforeLast('.'),
                    artist=tag(MediaMetadataRetriever.METADATA_KEY_ARTIST).orEmpty(),album=tag(MediaMetadataRetriever.METADATA_KEY_ALBUM).orEmpty(),
                    duration=tag(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0,
                    artwork=artwork,source="local",path=destination!!.absolutePath,hash=hash,offlineReady=true,saved=true,
                    trackNumber=trackNum,disc=discNum,
                    metadata=buildJsonObject { put("genres",JsonArray(tag(MediaMetadataRetriever.METADATA_KEY_GENRE).orEmpty().split(';',',').filter { it.isNotBlank() }.map { JsonPrimitive(it.trim()) })) }.toString())
            } finally { retriever.release() }
            check(temporary.renameTo(destination!!)) { "No se pudo completar la importación" }
            try { dao.putSong(song) } catch(error: Throwable) { destination?.delete(); throw error }
            if(song.loudnessScanned==0) app.openfy.android.playback.LoudnessScanWorker.schedule(context)
            if(song.mixScanned==0) app.openfy.android.playback.MixScanWorker.schedule(context)
        } finally { temporary.delete() }
    }
}
