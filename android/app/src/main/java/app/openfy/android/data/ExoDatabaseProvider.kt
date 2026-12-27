package app.openfy.android.data

import android.content.Context
import android.database.SQLException
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import android.util.Log
import androidx.media3.common.util.UnstableApi
import androidx.media3.database.DatabaseProvider

/**
 * Shared WAL-enabled [DatabaseProvider] for Media3 caches and download indices.
 *
 * Media3's [androidx.media3.database.StandaloneDatabaseProvider] creates a fresh [SQLiteOpenHelper]
 * every time it is instantiated without enabling WAL, which triggers `SQLiteDatabaseLockedException`
 * when `SimpleCache`, `DownloadManager`, and `motionVideoCache` initialize concurrently on startup.
 * Using one singleton instance per database file with WAL and a 5 s busy timeout prevents lock
 * contention while keeping full schema compatibility with `"exoplayer_internal.db"`.
 */
@UnstableApi
class ExoDatabaseProvider(
    context: Context,
    databaseName: String,
) : SQLiteOpenHelper(context.applicationContext, databaseName, null, VERSION), DatabaseProvider {

    init {
        setWriteAheadLoggingEnabled(true)
    }

    override fun onConfigure(db: SQLiteDatabase) {
        super.onConfigure(db)
        runCatching {
            db.rawQuery("PRAGMA busy_timeout = $BUSY_TIMEOUT_MS", null).use { it.moveToFirst() }
        }.onFailure { error ->
            Log.w(TAG, "Failed to configure SQLite busy_timeout", error)
        }
    }

    override fun onCreate(db: SQLiteDatabase) {
        // Media3 components create and version their own tables via VersionTable.
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {
        // Media3 components handle per-table upgrades via VersionTable.
    }

    override fun onDowngrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {
        wipeDatabase(db)
    }

    companion object {
        private const val TAG = "ExoDatabaseProvider"
        private const val VERSION = 1
        private const val BUSY_TIMEOUT_MS = 5_000

        private fun wipeDatabase(db: SQLiteDatabase) {
            db.query("sqlite_master", arrayOf("type", "name"), null, null, null, null, null).use { cursor ->
                while (cursor.moveToNext()) {
                    val type = cursor.getString(0)
                    val name = cursor.getString(1)
                    if (name != "sqlite_sequence") {
                        val sql = "DROP $type IF EXISTS $name"
                        try {
                            db.execSQL(sql)
                        } catch (error: SQLException) {
                            Log.e(TAG, "Error executing $sql", error)
                        }
                    }
                }
            }
        }
    }
}
