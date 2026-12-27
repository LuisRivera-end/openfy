package app.openfy.android.provider

import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.util.Base64

/** Opaque SDK entries in private disposable storage. No credentials, sessions or audio URLs. */
internal class AudioSdkCache(private val directory: File) {
    private val safeKey = Regex("[A-Za-z0-9_.-]{1,128}")

    @Synchronized
    fun access(operation: String, key: String, encoded: String = ""): String {
        if (!safeKey.matches(key)) return ""
        val file = File(directory, "entry-$key")
        try {
            when (operation) {
                "get" -> {
                    if (file.length() !in 1L..MAX_BYTES || System.currentTimeMillis() - file.lastModified() !in 0L..MAX_AGE) {
                        file.delete()
                        return ""
                    }
                    return Base64.getEncoder().encodeToString(file.readBytes())
                }
                "set" -> {
                    if (encoded.length > 4 * ((MAX_BYTES + 2) / 3)) return ""
                    val bytes = Base64.getDecoder().decode(encoded)
                    if (bytes.isEmpty() || bytes.size > MAX_BYTES) return ""
                    directory.mkdirs()
                    val temp = File(directory, "pending")
                    try {
                        temp.writeBytes(bytes)
                        Files.move(temp.toPath(), file.toPath(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING)
                    } finally { temp.delete() }
                    directory.listFiles()?.filter { it != file && it.name.startsWith("entry-") }
                        ?.sortedByDescending { it.lastModified() }?.drop(MAX_ENTRIES - 1)?.forEach { it.delete() }
                }
                "remove" -> file.delete()
            }
        } catch (_: IOException) {
            // Cache misses and failed writes must never block playback.
        } catch (_: IllegalArgumentException) {
            // Ignore malformed base64 supplied by the bridge.
        }
        return ""
    }

    private companion object {
        const val MAX_ENTRIES = 4
        const val MAX_BYTES = 512 * 1024
        const val MAX_AGE = 24 * 60 * 60 * 1000L
    }
}
