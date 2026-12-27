package app.openfy.android.data

import androidx.room.*
import androidx.room.migration.Migration
import androidx.sqlite.db.SupportSQLiteDatabase
import app.openfy.android.playback.TrackMixAnalysis
import kotlinx.coroutines.flow.Flow
import kotlinx.serialization.Serializable

@Serializable
@Entity(tableName = "songs", indices = [Index(value=["hash"], unique=true)])
data class Song(
    @PrimaryKey val id: String, val title: String, val artist: String = "", val album: String = "",
    val duration: Long = 0, val artwork: String? = null, val source: String = "youtube",
    val path: String? = null, val hash: String? = null, val metadata: String = "{}",
    val favorite: Boolean = false, val addedAt: Long = System.currentTimeMillis(),
    val offlineReady: Boolean = false, val artistId: String? = null, val albumId: String? = null,
    @ColumnInfo(defaultValue="0") val saved: Boolean = false,
    /** Integrated loudness in LUFS (ReplayGain, on-device BS.1770 scan or YouTube's loudnessDb); null when unknown. */
    val loudnessLufs: Double? = null,
    /** True peak in dBTP when known; YouTube never provides it. */
    val truePeakDb: Double? = null,
    /** 0 = not scanned, 1 = measured or read from tags, 2 = scan failed or silent. */
    @ColumnInfo(defaultValue="0") val loudnessScanned: Int = 0,
    val bpm: Double? = null,
    val beatOffsetMs: Int? = null,
    val camelot: String? = null,
    val bpmConfidence: Double? = null,
    val keyConfidence: Double? = null,
    val introEndMs: Int? = null,
    val outroStartMs: Int? = null,
    val introPeakMs: Int? = null,
    val outroFadeStartMs: Int? = null,
    val mixAnalyzedAt: Long? = null,
    /** 0 = not scanned, 1 = measured, 2 = unsupported or silent. */
    @ColumnInfo(defaultValue="0") val mixScanned: Int = 0,
    val trackNumber: Int? = null,
    val disc: Int? = null,
    val introBpm: Double? = null,
    val introDownbeatMs: Int? = null,
    val introGridConfidence: Double? = null,
    val outroBpm: Double? = null,
    val outroDownbeatMs: Int? = null,
    val outroGridConfidence: Double? = null,
    val audibleEndMs: Int? = null,
)

fun Song.toMixAnalysis(): TrackMixAnalysis? {
    val b = bpm ?: return null
    val offset = beatOffsetMs ?: return null
    val key = camelot ?: return null
    if (!b.isFinite() || b <= 0.0) return null
    return TrackMixAnalysis(
        bpm = b,
        beatOffsetMs = offset,
        camelot = key,
        introEndMs = introEndMs,
        outroStartMs = outroStartMs,
        introPeakMs = introPeakMs,
        outroFadeStartMs = outroFadeStartMs,
        analyzedAt = mixAnalyzedAt ?: 0L,
        bpmConfidence = bpmConfidence,
        keyConfidence = keyConfidence,
        introBpm = introBpm,
        introDownbeatMs = introDownbeatMs,
        introGridConfidence = introGridConfidence,
        outroBpm = outroBpm,
        outroDownbeatMs = outroDownbeatMs,
        outroGridConfidence = outroGridConfidence,
        audibleEndMs = audibleEndMs,
    )
}

data class SongLoudness(val id: String, val loudnessLufs: Double?, val truePeakDb: Double?)
data class SongMixAnalysis(
    val id: String,
    val bpm: Double?,
    val beatOffsetMs: Int?,
    val camelot: String?,
    val bpmConfidence: Double?,
    val keyConfidence: Double?,
    val introEndMs: Int?,
    val outroStartMs: Int?,
    val introPeakMs: Int?,
    val outroFadeStartMs: Int?,
    val mixAnalyzedAt: Long?,
    val introBpm: Double?,
    val introDownbeatMs: Int?,
    val introGridConfidence: Double?,
    val outroBpm: Double?,
    val outroDownbeatMs: Int?,
    val outroGridConfidence: Double?,
    val audibleEndMs: Int?,
) {
    fun toMixAnalysis(): TrackMixAnalysis? {
        val b = bpm ?: return null
        val offset = beatOffsetMs ?: return null
        val key = camelot ?: return null
        if (!b.isFinite() || b <= 0.0) return null
        return TrackMixAnalysis(
            bpm = b,
            beatOffsetMs = offset,
            camelot = key,
            introEndMs = introEndMs,
            outroStartMs = outroStartMs,
            introPeakMs = introPeakMs,
            outroFadeStartMs = outroFadeStartMs,
            analyzedAt = mixAnalyzedAt ?: 0L,
            bpmConfidence = bpmConfidence,
            keyConfidence = keyConfidence,
            introBpm = introBpm,
            introDownbeatMs = introDownbeatMs,
            introGridConfidence = introGridConfidence,
            outroBpm = outroBpm,
            outroDownbeatMs = outroDownbeatMs,
            outroGridConfidence = outroGridConfidence,
            audibleEndMs = audibleEndMs,
        )
    }
}
data class ScanTarget(val id: String, val path: String)
@Serializable
@Entity(tableName = "playlists")
data class PlaylistRow(@PrimaryKey val id: String, val name: String, val entries: String = "[]",
    val revision: Long = 0, val syncRevision: Long = 0, val keepDownloaded: Boolean = false, val localOnly: Boolean = false)
/** An album kept whole in the library. A removed one stays as a tombstone until every device knows. */
@Entity(tableName = "saved_albums")
data class SavedAlbumRow(@PrimaryKey val id: String, val title: String, val artists: String, val artwork: String?, val year: Int?,
    val songs: String, val savedAt: Long, val updatedAt: Long, val deleted: Boolean = false, val dirty: Boolean = false)
@Entity(tableName = "downloads")
data class DownloadRow(@PrimaryKey val id: String, val state: String = "queued", val bytes: Long = 0,
    val total: Long = 0, val hash: String? = null, val error: String? = null)
@Entity(tableName = "lyrics")
data class LyricsRow(@PrimaryKey val id: String, val status: String, val plainText: String = "",
    val lines: String = "[]", val source: String = "", val fetchedAt: Long = System.currentTimeMillis(),
    val expiresAt: Long = 0, @ColumnInfo(defaultValue = "2") val format: Int = 2)
@Entity(tableName = "listening", indices = [Index("songId")])
data class ListeningRow(@PrimaryKey val id: String, val songId: String, val day: String,
    val listenedMs: Long = 0, val plays: Int = 0, val lastPlayedAt: Long = 0)
@Entity(tableName = "listening_sessions", indices = [Index("remote"), Index("trackKey")])
data class ListeningSessionRow(
    @PrimaryKey val id: String,
    val deviceId: String,
    val sequence: Int,
    val trackKey: String,
    val entryJson: String,
    val startedAt: Long,
    val updatedAt: Long,
    val durationMs: Long? = null,
    val listenedMs: Long = 0L,
    val daysJson: String = "{}",
    val qualifiedAt: Long? = null,
    val contextJson: String? = null,
    val synthetic: Boolean = false,
    val remote: Boolean = false,
    val syncedSequence: Int = 0,
)
@Entity(tableName = "outbox")
data class OutboxRow(@PrimaryKey val operationId: String, val sequence: Long, val kind: String,
    val entityId: String, val baseRevision: Long, val payload: String)
@Entity(tableName = "sync_meta")
data class SyncMeta(@PrimaryKey val key: String, val value: String)
@Serializable data class RecentContext(val kind: String,val id: String,val title: String,val subtitle: String = "",val artwork: String? = null,val lastPlayedAt: Long = 0)

@Dao
interface LibraryDao {
    @Query("SELECT * FROM songs ORDER BY addedAt DESC") fun observeSongs(): Flow<List<Song>>
    @Query("SELECT * FROM playlists ORDER BY name COLLATE NOCASE") fun observePlaylists(): Flow<List<PlaylistRow>>
    @Query("SELECT * FROM downloads") fun observeDownloads(): Flow<List<DownloadRow>>
    @Query("SELECT * FROM listening") fun observeListening(): Flow<List<ListeningRow>>
    @Query("SELECT value FROM sync_meta WHERE `key` LIKE 'recent:%'") fun observeRecents(): Flow<List<String>>
    @Query("SELECT value FROM sync_meta WHERE `key` LIKE 'recent:%'") suspend fun recents(): List<String>
    @Query("DELETE FROM sync_meta WHERE `key`=:key") suspend fun deleteMeta(key: String)
    @Query("DELETE FROM sync_meta WHERE `key` LIKE 'revision:%'") suspend fun resetSyncRevisions()
    @Query("SELECT * FROM songs") suspend fun songs(): List<Song>
    @Query("SELECT * FROM songs WHERE id=:id") suspend fun song(id: String): Song?
    @Query("SELECT favorite FROM songs WHERE id=:id") fun observeFavorite(id: String): Flow<Boolean?>
    @Query("SELECT * FROM songs WHERE id IN (:ids)") suspend fun songsByIds(ids: List<String>): List<Song>
    @Query("SELECT * FROM songs WHERE hash=:hash") suspend fun songByHash(hash: String): Song?
    @Upsert suspend fun putSong(song: Song)
    @Query("DELETE FROM songs WHERE id=:id") suspend fun deleteSong(id: String)
    @Query("SELECT COUNT(*) FROM songs WHERE artwork=:artwork") suspend fun countSongsByArtwork(artwork: String): Int
    @Query("SELECT id, loudnessLufs, truePeakDb FROM songs WHERE id IN (:ids) AND loudnessScanned=1") suspend fun loudnessOf(ids: List<String>): List<SongLoudness>
    @Query("UPDATE songs SET loudnessLufs=:lufs, truePeakDb=:peak, loudnessScanned=:state WHERE id=:id") suspend fun setLoudness(id: String, lufs: Double?, peak: Double?, state: Int)
    @Query("UPDATE songs SET loudnessLufs=:lufs, loudnessScanned=1 WHERE id=:id") suspend fun setStreamLoudness(id: String, lufs: Double)
    @Query("SELECT id, path FROM songs WHERE source='local' AND loudnessScanned=0 AND path IS NOT NULL") suspend fun unscanned(): List<ScanTarget>
    @Query("SELECT id, path FROM songs WHERE source='local' AND mixScanned=0 AND path IS NOT NULL") suspend fun unscannedMix(): List<ScanTarget>
    @Query("UPDATE songs SET bpm=:bpm, beatOffsetMs=:beatOffsetMs, camelot=:camelot, bpmConfidence=:bpmConfidence, keyConfidence=:keyConfidence, introEndMs=:introEndMs, outroStartMs=:outroStartMs, introPeakMs=:introPeakMs, outroFadeStartMs=:outroFadeStartMs, mixAnalyzedAt=:analyzedAt, mixScanned=:state, introBpm=:introBpm, introDownbeatMs=:introDownbeatMs, introGridConfidence=:introGridConfidence, outroBpm=:outroBpm, outroDownbeatMs=:outroDownbeatMs, outroGridConfidence=:outroGridConfidence, audibleEndMs=:audibleEndMs WHERE id=:id")
    suspend fun setMixAnalysis(id: String, bpm: Double?, beatOffsetMs: Int?, camelot: String?, bpmConfidence: Double?, keyConfidence: Double?, introEndMs: Int?, outroStartMs: Int?, introPeakMs: Int?, outroFadeStartMs: Int?, analyzedAt: Long?, state: Int, introBpm: Double? = null, introDownbeatMs: Int? = null, introGridConfidence: Double? = null, outroBpm: Double? = null, outroDownbeatMs: Int? = null, outroGridConfidence: Double? = null, audibleEndMs: Int? = null)
    @Query("SELECT id, bpm, beatOffsetMs, camelot, bpmConfidence, keyConfidence, introEndMs, outroStartMs, introPeakMs, outroFadeStartMs, mixAnalyzedAt, introBpm, introDownbeatMs, introGridConfidence, outroBpm, outroDownbeatMs, outroGridConfidence, audibleEndMs FROM songs WHERE id IN (:ids) AND (mixScanned=1 OR (mixScanned=0 AND bpm IS NOT NULL))")
    suspend fun mixAnalysisOf(ids: List<String>): List<SongMixAnalysis>
    @Query("UPDATE songs SET favorite=:favorite WHERE id=:id") suspend fun favorite(id: String, favorite: Boolean)
    @Query("UPDATE songs SET saved=1 WHERE id=:id") suspend fun save(id: String)
    @Query("UPDATE songs SET offlineReady=:ready WHERE id=:id") suspend fun offlineReady(id: String, ready: Boolean)
    @Query("SELECT * FROM playlists") suspend fun playlists(): List<PlaylistRow>
    @Query("SELECT * FROM playlists WHERE id=:id") suspend fun playlist(id: String): PlaylistRow?
    @Upsert suspend fun putPlaylist(playlist: PlaylistRow)
    @Query("DELETE FROM playlists WHERE id=:id") suspend fun deletePlaylist(id: String)
    @Upsert suspend fun putDownload(row: DownloadRow)
    @Query("SELECT * FROM downloads") suspend fun downloads(): List<DownloadRow>
    @Query("SELECT * FROM downloads WHERE id=:id") suspend fun download(id: String): DownloadRow?
    @Query("DELETE FROM downloads WHERE id=:id") suspend fun deleteDownload(id: String)
    @Query("SELECT * FROM lyrics WHERE id=:id") suspend fun lyrics(id: String): LyricsRow?
    @Upsert suspend fun putLyrics(row: LyricsRow)
    @Query("SELECT * FROM listening WHERE id=:id") suspend fun listening(id: String): ListeningRow?
    @Query("SELECT * FROM listening") suspend fun listeningRows(): List<ListeningRow>
    @Upsert suspend fun putListening(row: ListeningRow)
    @Query("DELETE FROM listening WHERE id=:id") suspend fun deleteListening(id: String)
    @Upsert suspend fun upsertSession(row: ListeningSessionRow)
    @Query("SELECT * FROM listening_sessions WHERE id=:id") suspend fun session(id: String): ListeningSessionRow?
    @Query("SELECT * FROM listening_sessions WHERE remote=0 AND sequence>syncedSequence ORDER BY updatedAt ASC, id ASC LIMIT :limit")
    suspend fun pendingSessions(limit: Int = 100): List<ListeningSessionRow>
    @Query("SELECT * FROM listening_sessions WHERE remote=1") suspend fun remoteSessions(): List<ListeningSessionRow>
    @Query("SELECT * FROM listening_sessions WHERE remote=0") suspend fun ownSessions(): List<ListeningSessionRow>
    @Query("SELECT * FROM listening_sessions") suspend fun allSessions(): List<ListeningSessionRow>
    @Query("SELECT * FROM listening_sessions") fun observeSessions(): Flow<List<ListeningSessionRow>>
    @Query("DELETE FROM listening_sessions WHERE remote=1") suspend fun deleteRemoteSessions()
    @Query("UPDATE listening_sessions SET syncedSequence=0 WHERE remote=0") suspend fun resetSyncedSequences()
    @Query("UPDATE listening_sessions SET syncedSequence=:sequence WHERE id=:id AND remote=0 AND syncedSequence<:sequence AND sequence>=:sequence")
    suspend fun acknowledgeSession(id: String, sequence: Int)
    @Query("SELECT * FROM saved_albums WHERE deleted=0") fun observeSavedAlbums(): Flow<List<SavedAlbumRow>>
    @Query("SELECT * FROM saved_albums WHERE deleted=0") suspend fun savedAlbums(): List<SavedAlbumRow>
    @Query("SELECT * FROM saved_albums WHERE id=:id") suspend fun savedAlbum(id: String): SavedAlbumRow?
    @Upsert suspend fun putSavedAlbum(row: SavedAlbumRow)
    @Query("SELECT * FROM saved_albums WHERE dirty=1 ORDER BY updatedAt, id LIMIT :limit") suspend fun pendingSavedAlbums(limit: Int): List<SavedAlbumRow>
    @Query("SELECT COUNT(*) FROM saved_albums WHERE dirty=1") fun observePendingSavedAlbums(): Flow<Int>
    @Query("UPDATE saved_albums SET dirty=0 WHERE id=:id AND updatedAt=:updatedAt") suspend fun acknowledgeSavedAlbum(id: String, updatedAt: Long)
    @Query("DELETE FROM saved_albums WHERE deleted=1") suspend fun deleteSavedAlbumTombstones()
    @Query("UPDATE saved_albums SET dirty=1") suspend fun markSavedAlbumsPending()
    @Query("SELECT COUNT(*) FROM outbox") fun observeOutboxCount(): Flow<Int>
    @Query("SELECT * FROM outbox ORDER BY sequence LIMIT 100") suspend fun pending(): List<OutboxRow>
    @Query("SELECT * FROM outbox WHERE entityId=:id ORDER BY sequence") suspend fun pendingFor(id: String): List<OutboxRow>
    @Query("DELETE FROM outbox WHERE entityId=:id") suspend fun coalesce(id: String)
    @Query("UPDATE outbox SET baseRevision=:revision WHERE entityId=:id AND sequence>:sequence") suspend fun rebase(id: String, revision: Long, sequence: Long)
    @Query("SELECT COALESCE(MAX(sequence),0) FROM outbox") suspend fun lastSequence(): Long
    @Insert suspend fun enqueue(row: OutboxRow)
    @Query("DELETE FROM outbox WHERE operationId=:id") suspend fun acknowledge(id: String)
    @Query("SELECT value FROM sync_meta WHERE `key`=:key") suspend fun meta(key: String): String?
    @Upsert suspend fun putMeta(row: SyncMeta)
}

@Database(entities=[Song::class,PlaylistRow::class,DownloadRow::class,LyricsRow::class,ListeningRow::class,ListeningSessionRow::class,OutboxRow::class,SyncMeta::class,SavedAlbumRow::class], version=9, exportSchema=true)
abstract class LibraryDatabase : RoomDatabase() {
    abstract fun library(): LibraryDao
    companion object {
        val MIGRATION_1_2=object : Migration(1,2) {
            override fun migrate(db: SupportSQLiteDatabase) {
                db.execSQL("ALTER TABLE songs ADD COLUMN saved INTEGER NOT NULL DEFAULT 0")
                db.execSQL("UPDATE songs SET saved=1 WHERE source='local' OR favorite=1 OR id IN (SELECT id FROM downloads)")
                db.query("SELECT entries FROM playlists").use { cursor -> while(cursor.moveToNext()) {
                    val ids=org.json.JSONArray(cursor.getString(0))
                    for(i in 0 until ids.length()) db.execSQL("UPDATE songs SET saved=1 WHERE id=?",arrayOf(ids.getString(i)))
                } }
            }
        }
        val MIGRATION_2_3 = object : Migration(2, 3) {
            override fun migrate(db: SupportSQLiteDatabase) {
                db.execSQL("ALTER TABLE lyrics ADD COLUMN format INTEGER NOT NULL DEFAULT 2")
            }
        }
        val MIGRATION_3_4 = object : Migration(3, 4) {
            override fun migrate(db: SupportSQLiteDatabase) {
                db.execSQL("ALTER TABLE songs ADD COLUMN loudnessLufs REAL")
                db.execSQL("ALTER TABLE songs ADD COLUMN truePeakDb REAL")
                db.execSQL("ALTER TABLE songs ADD COLUMN loudnessScanned INTEGER NOT NULL DEFAULT 0")
            }
        }
        val MIGRATION_4_5 = object : Migration(4, 5) {
            override fun migrate(db: SupportSQLiteDatabase) {
                db.execSQL("ALTER TABLE songs ADD COLUMN bpm REAL")
                db.execSQL("ALTER TABLE songs ADD COLUMN beatOffsetMs INTEGER")
                db.execSQL("ALTER TABLE songs ADD COLUMN camelot TEXT")
                db.execSQL("ALTER TABLE songs ADD COLUMN introEndMs INTEGER")
                db.execSQL("ALTER TABLE songs ADD COLUMN outroStartMs INTEGER")
                db.execSQL("ALTER TABLE songs ADD COLUMN introPeakMs INTEGER")
                db.execSQL("ALTER TABLE songs ADD COLUMN outroFadeStartMs INTEGER")
                db.execSQL("ALTER TABLE songs ADD COLUMN mixAnalyzedAt INTEGER")
                db.execSQL("ALTER TABLE songs ADD COLUMN mixScanned INTEGER NOT NULL DEFAULT 0")
            }
        }
        val MIGRATION_5_6 = object : Migration(5, 6) {
            override fun migrate(db: SupportSQLiteDatabase) {
                db.execSQL(
                    """
                    CREATE TABLE IF NOT EXISTS `listening_sessions` (
                        `id` TEXT NOT NULL,
                        `deviceId` TEXT NOT NULL,
                        `sequence` INTEGER NOT NULL,
                        `trackKey` TEXT NOT NULL,
                        `entryJson` TEXT NOT NULL,
                        `startedAt` INTEGER NOT NULL,
                        `updatedAt` INTEGER NOT NULL,
                        `durationMs` INTEGER,
                        `listenedMs` INTEGER NOT NULL,
                        `daysJson` TEXT NOT NULL,
                        `qualifiedAt` INTEGER,
                        `contextJson` TEXT,
                        `synthetic` INTEGER NOT NULL,
                        `remote` INTEGER NOT NULL,
                        `syncedSequence` INTEGER NOT NULL,
                        PRIMARY KEY(`id`)
                    )
                    """.trimIndent()
                )
                db.execSQL("CREATE INDEX IF NOT EXISTS `index_listening_sessions_remote` ON `listening_sessions` (`remote`)")
                db.execSQL("CREATE INDEX IF NOT EXISTS `index_listening_sessions_trackKey` ON `listening_sessions` (`trackKey`)")
            }
        }
        val MIGRATION_6_7 = object : Migration(6, 7) {
            override fun migrate(db: SupportSQLiteDatabase) {
                db.execSQL("ALTER TABLE songs ADD COLUMN bpmConfidence REAL")
                db.execSQL("ALTER TABLE songs ADD COLUMN keyConfidence REAL")
                db.execSQL("ALTER TABLE songs ADD COLUMN trackNumber INTEGER")
                db.execSQL("ALTER TABLE songs ADD COLUMN disc INTEGER")
                // Re-queue local tracks scanned by the previous analyzer so confidence scores are computed.
                db.execSQL("UPDATE songs SET mixScanned = 0 WHERE source = 'local' AND mixScanned = 1")
            }
        }
        val MIGRATION_7_8 = object : Migration(7, 8) {
            override fun migrate(db: SupportSQLiteDatabase) {
                db.execSQL("CREATE TABLE IF NOT EXISTS `saved_albums` (`id` TEXT NOT NULL, `title` TEXT NOT NULL, `artists` TEXT NOT NULL, " +
                    "`artwork` TEXT, `year` INTEGER, `songs` TEXT NOT NULL, `savedAt` INTEGER NOT NULL, `updatedAt` INTEGER NOT NULL, " +
                    "`deleted` INTEGER NOT NULL, `dirty` INTEGER NOT NULL, PRIMARY KEY(`id`))")
            }
        }
        /** Beat grids of both ends and the audible end. Old analyses keep working until the songs are measured again. */
        val MIGRATION_8_9 = object : Migration(8, 9) {
            override fun migrate(db: SupportSQLiteDatabase) {
                for (column in listOf("introBpm REAL", "introDownbeatMs INTEGER", "introGridConfidence REAL", "outroBpm REAL",
                    "outroDownbeatMs INTEGER", "outroGridConfidence REAL", "audibleEndMs INTEGER")) {
                    db.execSQL("ALTER TABLE songs ADD COLUMN $column")
                }
                db.execSQL("UPDATE songs SET mixScanned = 0 WHERE source = 'local' AND mixScanned = 1")
            }
        }
    }
}
