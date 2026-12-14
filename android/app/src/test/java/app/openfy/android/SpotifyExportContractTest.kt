package app.openfy.android

import app.openfy.android.spotify.SpotifyExport
import app.openfy.android.spotify.SpotifyExportException
import app.openfy.android.spotify.SpotifyLibrary
import kotlinx.serialization.json.*
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.zip.CRC32
import java.util.zip.Deflater

/**
 * Runs every case of tests/fixtures/spotify-export-contract.json through SpotifyExport.
 * The zip writer mirrors buildZip in tests/unit/spotify-export.test.ts so both sides read the same bytes.
 */
class SpotifyExportContractTest {
    private val contract = Json.parseToJsonElement(
        javaClass.classLoader!!.getResourceAsStream("spotify-export-contract.json")!!.bufferedReader().readText()
    ).jsonObject

    @Test
    fun matchesEveryFixtureCase() {
        val failures = mutableListOf<String>()
        val cases = contract["cases"]!!.jsonArray
        for (element in cases) {
            val case = element.jsonObject
            val name = case["name"]!!.jsonPrimitive.content
            val actual: JsonElement = try {
                libraryJson(SpotifyExport.read(fixtureInput(case).inputStream()))
            } catch (error: SpotifyExportException) {
                buildJsonObject { put("error", error.reason.name) }
            }
            val wanted: JsonElement = case["error"]?.let { buildJsonObject { put("error", it) } } ?: case["expected"]!!
            if (actual != wanted) failures += "$name\n  esperado: $wanted\n  obtenido: $actual"
        }
        assertTrue("Casos que no coinciden con el contrato (${failures.size}/${cases.size}):\n" + failures.joinToString("\n"), failures.isEmpty())
    }

    private fun libraryJson(library: SpotifyLibrary): JsonObject = buildJsonObject {
        putJsonArray("tracks") {
            library.tracks.forEach { track ->
                add(buildJsonObject {
                    put("title", track.title)
                    putJsonArray("artists") { track.artists.forEach { add(JsonPrimitive(it)) } }
                    track.album?.let { put("album", it) }
                    track.uri?.let { put("uri", it) }
                    track.durationMs?.let { put("durationMs", JsonPrimitive(it)) }
                    track.isrc?.let { put("isrc", it) }
                    put("saved", track.saved)
                })
            }
        }
        putJsonArray("playlists") {
            library.playlists.forEach { playlist ->
                add(buildJsonObject {
                    put("name", playlist.name)
                    putJsonArray("tracks") { playlist.tracks.forEach { add(JsonPrimitive(it)) } }
                })
            }
        }
    }

    private fun fixtureInput(case: JsonObject): ByteArray {
        if (case["kind"]!!.jsonPrimitive.content == "json") {
            val text = case["text"]?.jsonPrimitive?.content ?: case["content"].toString()
            return text.toByteArray(Charsets.UTF_8)
        }
        val entries = mutableListOf<ZipInput>()
        case["entries"]?.jsonArray?.forEach { element ->
            val entry = element.jsonObject
            val data = (entry["text"]?.jsonPrimitive?.content ?: entry["json"].toString()).toByteArray(Charsets.UTF_8)
            val declared = entry["declaredSize"]?.jsonPrimitive?.long
            entries += ZipInput(entry["name"]!!.jsonPrimitive.content, data, declaredSize = declared)
        }
        case["filler"]?.jsonObject?.let { filler ->
            val count = filler["count"]!!.jsonPrimitive.int
            val zeros = ByteArray(filler["bytes"]!!.jsonPrimitive.int)
            for (index in 0 until count) entries += ZipInput("filler/$index.bin", zeros)
        }
        return buildZip(entries)
    }

    private class ZipInput(val name: String, val data: ByteArray, val declaredSize: Long? = null, val dataDescriptor: Boolean = false)

    private fun buildZip(entries: List<ZipInput>): ByteArray {
        val locals = ByteArrayOutputStream()
        val centrals = ByteArrayOutputStream()
        var offset = 0
        for (entry in entries) {
            val name = entry.name.toByteArray(Charsets.UTF_8)
            val compressed = deflateRaw(entry.data)
            val crc = CRC32().apply { update(entry.data) }.value.toInt()
            val flags = 0x0800 or (if (entry.dataDescriptor) 0x08 else 0)
            val local = ByteBuffer.allocate(30).order(ByteOrder.LITTLE_ENDIAN)
                .putInt(0x04034b50).putShort(20).putShort(flags.toShort()).putShort(8).putShort(0).putShort(0)
                .putInt(if (entry.dataDescriptor) 0 else crc)
                .putInt(if (entry.dataDescriptor) 0 else compressed.size)
                .putInt(if (entry.dataDescriptor) 0 else (entry.declaredSize ?: entry.data.size.toLong()).toInt())
                .putShort(name.size.toShort()).putShort(0)
            val descriptor = ByteBuffer.allocate(if (entry.dataDescriptor) 16 else 0).order(ByteOrder.LITTLE_ENDIAN)
            if (entry.dataDescriptor) {
                descriptor.putInt(0x08074b50).putInt(crc).putInt(compressed.size).putInt(entry.data.size)
            }
            locals.write(local.array()); locals.write(name); locals.write(compressed); locals.write(descriptor.array())

            val central = ByteBuffer.allocate(46).order(ByteOrder.LITTLE_ENDIAN)
                .putInt(0x02014b50).putShort(20).putShort(20).putShort(flags.toShort()).putShort(8).putShort(0).putShort(0)
                .putInt(crc).putInt(compressed.size).putInt(entry.data.size)
                .putShort(name.size.toShort()).putShort(0).putShort(0).putShort(0).putShort(0).putInt(0)
                .putInt(offset)
            centrals.write(central.array()); centrals.write(name)

            offset += 30 + name.size + compressed.size + descriptor.capacity()
        }
        val directory = centrals.toByteArray()
        val end = ByteBuffer.allocate(22).order(ByteOrder.LITTLE_ENDIAN)
            .putInt(0x06054b50).putShort(0).putShort(0)
            .putShort(entries.size.toShort()).putShort(entries.size.toShort())
            .putInt(directory.size).putInt(offset).putShort(0)
        val out = ByteArrayOutputStream()
        out.write(locals.toByteArray()); out.write(directory); out.write(end.array())
        return out.toByteArray()
    }

    private fun deflateRaw(data: ByteArray): ByteArray {
        val deflater = Deflater(Deflater.DEFAULT_COMPRESSION, true)
        deflater.setInput(data)
        deflater.finish()
        val out = ByteArrayOutputStream()
        val chunk = ByteArray(64 * 1024)
        while (!deflater.finished()) out.write(chunk, 0, deflater.deflate(chunk))
        deflater.end()
        return out.toByteArray()
    }
}
