package app.openfy.android.recap

import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.os.Build
import android.provider.MediaStore
import androidx.core.content.FileProvider
import java.io.File
import java.util.Base64
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** The WebView waits for each acknowledgement before sending the next block. */
internal class RecapExport(private val context: Context) {
    private var pending: File? = null
    private var name: String? = null

    suspend fun append(part: RecapPlayerToHostMessage.ShareChunk) = withContext(Dispatchers.IO) {
        val mime = when (part.filename.substringAfterLast('.')) {
            "mp4" -> "video/mp4"
            "png" -> "image/png"
            "gif" -> "image/gif"
            else -> error("Invalid format")
        }
        require(part.filename.matches(Regex("Openfy-[A-Za-z0-9-]{1,80}\\.(mp4|gif|png)")))
        val dir = File(context.cacheDir, "recap-share").apply { mkdirs() }
        val data = Base64.getDecoder().decode(part.base64)
        val file = synchronized(this@RecapExport) {
            if (part.offset == 0) {
                close()
                pending = File.createTempFile("story-", ".tmp", dir)
                name = part.filename
            }
            val target = checkNotNull(pending)
            require(name == part.filename && target.length() == part.offset.toLong())
            require(target.length() + data.size <= 192L * 1024 * 1024)
            target.appendBytes(data)
            if (part.last) pending = null
            target
        }
        if (part.last) {
            try {
                if (Build.VERSION.SDK_INT >= 29) {
                    val resolver = context.contentResolver
                    val values = ContentValues().apply {
                        put(MediaStore.MediaColumns.DISPLAY_NAME, part.filename)
                        put(MediaStore.MediaColumns.MIME_TYPE, mime)
                        put(MediaStore.MediaColumns.IS_PENDING, 1)
                    }
                    val uri = checkNotNull(resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values))
                    try {
                        checkNotNull(resolver.openOutputStream(uri)).use { out -> file.inputStream().use { it.copyTo(out) } }
                        values.clear()
                        values.put(MediaStore.MediaColumns.IS_PENDING, 0)
                        check(resolver.update(uri, values, null, null) == 1)
                    } catch (error: Throwable) {
                        resolver.delete(uri, null, null)
                        throw error
                    }
                } else {
                    val target = File(dir, part.filename)
                    file.copyTo(target, overwrite = true)
                    val uri = FileProvider.getUriForFile(context, context.packageName + ".updates", target)
                    withContext(Dispatchers.Main) {
                        val intent = Intent(Intent.ACTION_SEND).setType(mime).putExtra(Intent.EXTRA_STREAM, uri)
                            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        context.startActivity(Intent.createChooser(intent, "Guardar Recap").addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    }
                }
            } finally {
                file.delete()
            }
        }
    }

    @Synchronized fun close() {
        pending?.delete()
        pending = null
    }
}
