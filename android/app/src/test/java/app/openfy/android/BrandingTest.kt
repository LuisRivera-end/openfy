package app.openfy.android

import app.openfy.android.ui.BrandingCatalog
import app.openfy.android.ui.FontNameReader
import app.openfy.android.ui.LogoCatalogFile
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

class BrandingTest {
    private val lenJson = Json { ignoreUnknownKeys = true }

    private fun repoRoot(): File {
        return listOf(File("."), File(".."), File("../.."), File("../../.."))
            .map { it.canonicalFile }
            .firstOrNull { File(it, "shared/branding/logos.json").isFile }
            ?: error("Could not locate repository root from ${File(".").canonicalPath}")
    }

    @Test
    fun fontNameReaderMatchesSharedContract() {
        val raw = javaClass.classLoader!!.getResourceAsStream("font-name-contract.json")!!.bufferedReader().readText()
        val contract = Json.parseToJsonElement(raw).jsonObject
        val samples = contract["samples"]!!.jsonArray
        assertTrue(samples.isNotEmpty())
        val root = repoRoot()
        for (item in samples) {
            val obj = item.jsonObject
            val relPath = obj["path"]!!.jsonPrimitive.content
            val bytes = File(root, relPath).readBytes()
            val parsed = FontNameReader.parse(bytes)
            assertEquals("format for $relPath", obj["format"]!!.jsonPrimitive.content, parsed.format)
            assertEquals("family for $relPath", obj["family"]!!.jsonPrimitive.content, parsed.family)
            assertEquals("legacyFamily for $relPath", obj["legacyFamily"]!!.jsonPrimitive.content, parsed.legacyFamily)
            assertEquals("weight for $relPath", obj["weight"]?.jsonPrimitive?.intOrNull, parsed.weight)
        }
    }

    @Test
    fun fontNameReaderRejectsCollectionsAndMalformedFiles() {
        assertThrows(IllegalArgumentException::class.java) {
            FontNameReader.parse(byteArrayOf(0x74, 0x74, 0x63)) // too small
        }
        val ttcHeader = ByteArray(16).apply {
            this[0] = 't'.code.toByte()
            this[1] = 't'.code.toByte()
            this[2] = 'c'.code.toByte()
            this[3] = 'f'.code.toByte()
        }
        assertThrows(IllegalArgumentException::class.java) {
            FontNameReader.parse(ttcHeader)
        }
        val badHeader = ByteArray(24) { 0x55 }
        assertThrows(IllegalArgumentException::class.java) {
            FontNameReader.parse(badHeader)
        }
    }

    @Test
    fun launcherVariantResolvesOfficialAndAutoChoices() {
        assertEquals("classic", BrandingCatalog.launcherVariant("auto", "classic"))
        assertEquals("lilac", BrandingCatalog.launcherVariant("auto", "glass"))
        assertEquals("lilac", BrandingCatalog.launcherVariant("auto", "material"))
        assertEquals("lilac", BrandingCatalog.launcherVariant("auto", "clay"))
        assertEquals("lilac", BrandingCatalog.launcherVariant("auto", "minimal"))
        assertEquals("lilac", BrandingCatalog.launcherVariant("auto", "lilac-glass"))
        assertEquals("lilac", BrandingCatalog.launcherVariant("auto", "lilac-material"))
        assertEquals("lilac", BrandingCatalog.launcherVariant("auto", "lilac-clay"))
        assertEquals("lilac", BrandingCatalog.launcherVariant("auto", "lilac-minimal"))
        assertEquals("lilac", BrandingCatalog.launcherVariant("lilac", "classic"))
        assertEquals("classic", BrandingCatalog.launcherVariant("classic", "glass"))
        assertEquals("classic", BrandingCatalog.launcherVariant("custom", "glass"))
        assertEquals("classic", BrandingCatalog.launcherVariant(null, "classic"))
        assertEquals("lilac", BrandingCatalog.launcherVariant("unknown", "glass"))
    }

    @Test
    fun normalizesLogoAndFontChoicesAndMatchesSharedLogos() {
        assertEquals("auto", BrandingCatalog.normalizeLogo("auto"))
        assertEquals("custom", BrandingCatalog.normalizeLogo("custom"))
        assertEquals("classic", BrandingCatalog.normalizeLogo("classic"))
        assertEquals("lilac", BrandingCatalog.normalizeLogo("lilac"))
        assertEquals("auto", BrandingCatalog.normalizeLogo("unknown"))

        assertEquals("openfy", BrandingCatalog.normalizeFont(null))
        assertEquals("openfy", BrandingCatalog.normalizeFont("unknown"))
        assertEquals("openfy", BrandingCatalog.normalizeFont("custom:short"))
        assertEquals("openfy", BrandingCatalog.normalizeFont("custom:GGGGGGGGGGGGGGGG"))
        assertEquals("custom:0123456789abcdef", BrandingCatalog.normalizeFont("custom:0123456789abcdef"))
        assertEquals("serif", BrandingCatalog.normalizeFont("serif"))

        val logosJson = File(repoRoot(), "shared/branding/logos.json").readText()
        val parsed = lenJson.decodeFromString<LogoCatalogFile>(logosJson).logos
        assertEquals(BrandingCatalog.logos(null).map { it.id }, parsed.map { it.id })
        assertEquals(BrandingCatalog.logos(null).map { it.androidAlias }, parsed.map { it.androidAlias })
    }
}
