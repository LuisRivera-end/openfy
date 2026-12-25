package app.openfy.android.data

import android.content.Context
import android.os.Build
import android.os.Process
import android.util.Log
import androidx.media3.common.util.UnstableApi
import app.openfy.android.BuildConfig
import app.openfy.android.OpenfyApplication
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone

/**
 * Redacted, persistent ring-buffer diagnostic logger for playback, cache, and download events.
 *
 * Writes bounded plain-text lines into `filesDir/diagnostics/events.log` so users can export
 * crash-surviving diagnostics from Settings without requiring USB/ADB access. Signed URLs,
 * query strings, and bearer tokens are stripped before anything is written or exported.
 */
object DiagnosticsLog {
    private const val MAX_FILE_BYTES = 256 * 1024L
    private const val TRIM_TARGET_BYTES = 160 * 1024L
    private const val MAX_MESSAGE_CHARS = 800
    private val lock = Any()
    @Volatile private var logFile: File? = null

    private val urlWithQueryRegex = Regex("https?://[^\\s\\])'\"]+")
    private val bearerRegex = Regex("(?i)Bearer\\s+[A-Za-z0-9._~+/=-]+")
    private val sigParamRegex = Regex("(?i)(sig|signature|\\bs|token|key)=[^&\\s\\])'\"]+")

    fun init(context: Context) {
        val dir = File(context.applicationContext.filesDir, "diagnostics")
        dir.mkdirs()
        logFile = File(dir, "events.log")
    }

    /** Strips signed URLs, query parameters, and tokens from any diagnostic text. */
    fun redact(raw: String?): String {
        if (raw.isNullOrBlank()) return ""
        var out = raw
        out = urlWithQueryRegex.replace(out) { match ->
            val value = match.value
            val queryIdx = value.indexOf('?')
            val base = if (queryIdx >= 0) value.substring(0, queryIdx) else value
            if (base.contains("googlevideo.com", ignoreCase = true)) {
                "https://<redacted-googlevideo>"
            } else if (queryIdx >= 0) {
                "$base?<redacted>"
            } else {
                base
            }
        }
        out = bearerRegex.replace(out, "Bearer <redacted>")
        out = sigParamRegex.replace(out) { "${it.groupValues[1]}=<redacted>" }
        return out.replace('\r', ' ').replace('\n', ' ').take(MAX_MESSAGE_CHARS)
    }

    fun info(tag: String, message: String) = record("I", tag, message, null)
    fun warn(tag: String, message: String, error: Throwable? = null) = record("W", tag, message, error)
    fun error(tag: String, message: String, error: Throwable? = null) = record("E", tag, message, error)

    private fun record(level: String, tag: String, message: String, error: Throwable?) {
        val safeMessage = redact(message)
        val causeSummary = error?.let { summarizeThrowable(it) }
        val fullLine = if (causeSummary != null) "$safeMessage | $causeSummary" else safeMessage
        when (level) {
            "E" -> Log.e(tag, fullLine)
            "W" -> Log.w(tag, fullLine)
            else -> Log.i(tag, fullLine)
        }
        val file = logFile ?: return
        val timestamp = formatUtcTimestamp(System.currentTimeMillis())
        val entry = "$timestamp $level/$tag: $fullLine\n"
        synchronized(lock) {
            runCatching {
                file.parentFile?.mkdirs()
                if (file.exists() && file.length() > MAX_FILE_BYTES) {
                    trimFile(file)
                }
                file.appendText(entry)
            }
        }
    }

    fun summarizeThrowable(error: Throwable): String {
        val chain = generateSequence<Throwable>(error) { it.cause }.take(6).map { t ->
            val name = t.javaClass.simpleName.ifBlank { t.javaClass.name }
            val msg = redact(t.message)
            if (msg.isNotBlank()) "$name: $msg" else name
        }.toList()
        return chain.joinToString(" <- ")
    }

    private fun trimFile(file: File) {
        val bytes = file.readBytes()
        if (bytes.size <= TRIM_TARGET_BYTES) return
        val start = (bytes.size - TRIM_TARGET_BYTES.toInt()).coerceAtLeast(0)
        var lineStart = start
        while (lineStart < bytes.size && bytes[lineStart] != '\n'.code.toByte()) {
            lineStart++
        }
        val offset = if (lineStart + 1 < bytes.size) lineStart + 1 else start
        file.writeBytes(bytes.copyOfRange(offset, bytes.size))
    }

    private fun formatUtcTimestamp(epochMs: Long): String {
        val fmt = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", Locale.US)
        fmt.timeZone = TimeZone.getTimeZone("UTC")
        return fmt.format(Date(epochMs))
    }

    fun exportFileName(epochMs: Long = System.currentTimeMillis()): String {
        val fmt = SimpleDateFormat("yyyyMMdd-HHmmss", Locale.US)
        return "openfy-android-logs-${fmt.format(Date(epochMs))}.txt"
    }

    /** Builds a complete, redacted diagnostic report ready to save or share. */
    @androidx.annotation.OptIn(UnstableApi::class)
    suspend fun buildReport(app: OpenfyApplication): String = withContext(Dispatchers.IO) {
        val sb = StringBuilder(16 * 1024)
        sb.appendLine("=== Openfy Android Diagnostics ===")
        sb.appendLine("Generated (UTC): ${formatUtcTimestamp(System.currentTimeMillis())}")
        sb.appendLine("App: ${BuildConfig.APPLICATION_ID} ${BuildConfig.VERSION_NAME} (code ${BuildConfig.VERSION_CODE}, debug=${BuildConfig.DEBUG})")
        sb.appendLine("Device: ${Build.MANUFACTURER} ${Build.MODEL} (${Build.DEVICE}) · Android ${Build.VERSION.RELEASE} (SDK ${Build.VERSION.SDK_INT})")
        sb.appendLine("ABIs: ${Build.SUPPORTED_ABIS.joinToString(", ")}")
        sb.appendLine("PID: ${Process.myPid()}")
        sb.appendLine()

        sb.appendLine("--- Cache & Storage Health ---")
        val audioDir = File(app.filesDir, "downloads/audio")
        val exoFiles = runCatching {
            audioDir.walkTopDown().filter { it.isFile && it.name.endsWith(".exo") }.count()
        }.getOrDefault(-1)
        val cacheCheck = runCatching {
            app.cache.checkInitialization()
            "OK (keys=${app.cache.keys.size}, spaceBytes=${app.cache.cacheSpace}, uid=${app.cache.uid})"
        }.getOrElse { "FAILED (${summarizeThrowable(it)})" }
        sb.appendLine("Audio SimpleCache: $cacheCheck")
        sb.appendLine("Audio .exo files on disk: $exoFiles (dirExists=${audioDir.exists()})")
        val dbFile = app.getDatabasePath("exoplayer_internal.db")
        val motionDbFile = app.getDatabasePath("exoplayer_motion.db")
        val roomDbFile = app.getDatabasePath("openfy.db")
        sb.appendLine("exoplayer_internal.db: exists=${dbFile.exists()} bytes=${if (dbFile.exists()) dbFile.length() else 0}")
        sb.appendLine("exoplayer_motion.db: exists=${motionDbFile.exists()} bytes=${if (motionDbFile.exists()) motionDbFile.length() else 0}")
        sb.appendLine("openfy.db: exists=${roomDbFile.exists()} bytes=${if (roomDbFile.exists()) roomDbFile.length() else 0}")
        sb.appendLine("filesDir freeBytes=${app.filesDir.usableSpace}")
        sb.appendLine()

        sb.appendLine("--- Library & Downloads Summary ---")
        runCatching {
            val dao = app.database.library()
            val songs = dao.songs()
            val downloads = dao.downloads()
            val ytSongs = songs.count { it.source == "youtube" }
            val localSongs = songs.count { it.source == "local" }
            val offlineReady = songs.count { it.source == "youtube" && it.offlineReady }
            val byState = downloads.groupingBy { it.state }.eachCount()
            sb.appendLine("Songs: total=${songs.size}, youtube=$ytSongs, local=$localSongs, ytOfflineReady=$offlineReady")
            sb.appendLine("DownloadRows: total=${downloads.size}, byState=$byState")
            downloads.filter { it.state == "error" }.take(15).forEach { row ->
                sb.appendLine("  Error download: id=${row.id}, bytes=${row.bytes}/${row.total}, err=${redact(row.error)}")
            }
        }.onFailure { error ->
            sb.appendLine("Failed to query Room summary: ${summarizeThrowable(error)}")
        }
        sb.appendLine()

        sb.appendLine("--- Persistent Openfy Events ---")
        val persisted = synchronized(lock) {
            runCatching { logFile?.takeIf { it.isFile }?.readText() }.getOrNull().orEmpty()
        }
        if (persisted.isBlank()) {
            sb.appendLine("(no recorded events yet)")
        } else {
            sb.appendLine(persisted.trimEnd())
        }
        sb.appendLine()

        sb.appendLine("--- Recent Process Logcat (redacted) ---")
        val logcat = readProcessLogcat()
        if (logcat.isBlank()) {
            sb.appendLine("(unavailable)")
        } else {
            sb.appendLine(logcat)
        }
        sb.toString()
    }

    /** Creates a temporary file in `cacheDir/diagnostics/` for sharing via FileProvider. */
    @androidx.annotation.OptIn(UnstableApi::class)
    suspend fun writeShareableReport(app: OpenfyApplication): File = withContext(Dispatchers.IO) {
        val dir = File(app.cacheDir, "diagnostics").apply { mkdirs() }
        // Clean previous temporary exports older than 1 hour.
        val cutoff = System.currentTimeMillis() - 3_600_000L
        dir.listFiles()?.forEach { old -> if (old.isFile && old.lastModified() < cutoff) old.delete() }
        val file = File(dir, exportFileName())
        file.writeText(buildReport(app), Charsets.UTF_8)
        file
    }

    private fun readProcessLogcat(): String = runCatching {
        val pid = Process.myPid().toString()
        val proc = ProcessBuilder("logcat", "-d", "-v", "time", "--pid=$pid", "-t", "350")
            .redirectErrorStream(true)
            .start()
        val output = proc.inputStream.bufferedReader().use { it.readText() }
        proc.waitFor()
        output.lineSequence()
            .filter { it.isNotBlank() }
            .map { redact(it) }
            .joinToString("\n")
    }.getOrDefault("")
}
