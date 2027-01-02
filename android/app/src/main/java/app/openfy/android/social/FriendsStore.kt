package app.openfy.android.social

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import kotlinx.serialization.json.*
import java.io.File
import java.io.IOException
import java.security.KeyStore
import java.security.MessageDigest
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/** Protects the data key. The app uses Android Keystore; unit tests supply a plain key. */
internal interface FriendsKey {
    /** Null when the protecting key does not exist, so an existing [wrapped] value can never be opened again. */
    fun existing(): SecretKey?
    fun create(): SecretKey
}

internal object DeviceFriendsKey : FriendsKey {
    private const val ALIAS = "openfy-friends-v1"
    override fun existing() = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }.getKey(ALIAS, null) as SecretKey?
    override fun create(): SecretKey = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").run {
        init(KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256).build())
        generateKey()
    }
}

/**
 * Protected records of Friends. File names never use a name supplied by the session, and each record is bound to its
 * logical name, so one file cannot stand in for another. Call it from one thread at a time.
 */
internal class FriendsStore(private val folder: File, private val device: FriendsKey = DeviceFriendsKey) {
    private val marker = File(folder, "imported")
    private val random = SecureRandom()
    private var dataKey: SecretKey? = null

    /** True once the records of the former browser panel were moved here, or there were none. */
    val imported get() = marker.exists()
    fun markImported() {
        folder.mkdirs()
        marker.writeText("1")
    }

    fun access(op: String, name: String, value: JsonElement? = null): JsonElement? {
        require(name.length in 1..2048)
        val image = name.startsWith("media:")
        val file = File(folder, (if (image) "image-" else "record-") + digest(name))
        when (op) {
            "read" -> {
                if (!file.exists()) return null
                val text = crypt(Cipher.DECRYPT_MODE, file.readBytes(), name)
                return Json.parseToJsonElement(String(text))
            }
            "write" -> {
                write(file, crypt(Cipher.ENCRYPT_MODE, (value ?: JsonNull).toString().toByteArray(), name))
                if (image) images().filter { it != file }.sortedByDescending { it.lastModified() }.drop(MAX_IMAGES - 1).forEach { it.delete() }
            }
            "delete" -> file.delete()
            "purge" -> { require(name == "media:"); images().forEach { it.delete() } }
            else -> throw IllegalArgumentException()
        }
        return null
    }

    private fun images() = folder.listFiles { file -> file.name.startsWith("image-") && !file.name.endsWith(".tmp") }.orEmpty().toList()
    private fun digest(name: String) = MessageDigest.getInstance("SHA-256").digest(name.toByteArray()).joinToString("") { "%02x".format(it) }

    private fun write(file: File, bytes: ByteArray) {
        folder.mkdirs()
        val next = File(folder, file.name + ".tmp")
        next.outputStream().use { it.write(bytes); it.fd.sync() }
        if (!next.renameTo(file)) { next.delete(); throw IOException() }
    }

    private fun crypt(mode: Int, input: ByteArray, name: String) = crypt(mode, key(), input, name)
    private fun crypt(mode: Int, key: SecretKey, input: ByteArray, name: String): ByteArray {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        if (mode == Cipher.ENCRYPT_MODE) {
            // Android Keystore chooses its own nonce and rejects a supplied one.
            if (key is SecretKeySpec) cipher.init(mode, key, GCMParameterSpec(128, ByteArray(NONCE).also(random::nextBytes)))
            else cipher.init(mode, key)
            cipher.updateAAD(name.toByteArray())
            return cipher.iv + cipher.doFinal(input)
        }
        cipher.init(mode, key, GCMParameterSpec(128, input, 0, NONCE))
        cipher.updateAAD(name.toByteArray())
        return cipher.doFinal(input, NONCE, input.size - NONCE)
    }

    /** Images are large and the secure hardware is slow, so Keystore only wraps the key that opens the records. */
    private fun key(): SecretKey = dataKey ?: run {
        val file = File(folder, "key")
        val outer = device.existing()
        if (outer != null && file.exists()) SecretKeySpec(crypt(Cipher.DECRYPT_MODE, outer, file.readBytes(), "key"), "AES")
        else {
            // Without its protecting key nothing stored can be opened. Start over instead of failing forever.
            folder.listFiles { entry -> entry.name.startsWith("record-") || entry.name.startsWith("image-") }.orEmpty().forEach { it.delete() }
            val fresh = ByteArray(32).also(random::nextBytes)
            write(file, crypt(Cipher.ENCRYPT_MODE, outer ?: device.create(), fresh, "key"))
            SecretKeySpec(fresh, "AES")
        }
    }.also { dataKey = it }

    private companion object { const val NONCE = 12; const val MAX_IMAGES = 70 }
}
