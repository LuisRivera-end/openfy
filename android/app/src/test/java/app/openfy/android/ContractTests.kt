package app.openfy.android

import app.openfy.android.data.CollectionRules
import app.openfy.android.lyrics.LYRICS_FORMAT
import app.openfy.android.lyrics.Lrc
import app.openfy.android.lyrics.LrcRecord
import app.openfy.android.lyrics.LyricsLine
import app.openfy.android.lyrics.LyricsSignatureInfo
import app.openfy.android.lyrics.LyricsWord
import app.openfy.android.lyrics.Lyricsfile
import app.openfy.android.lyrics.MAX_LYRICSFILE_LENGTH
import app.openfy.android.lyrics.activeLyricsWord
import app.openfy.android.lyrics.matchesLyrics
import app.openfy.android.lyrics.parseTitleMetadata
import app.openfy.android.lyrics.scoreLyricsCandidate
import app.openfy.android.playback.ListeningClock
import app.openfy.android.ui.ArtworkUrls
import app.openfy.android.ui.CoverPalette
import app.openfy.android.ui.AMBIENT
import app.openfy.android.ui.ambientFade
import app.openfy.android.ui.ambientMeanLuma
import app.openfy.android.ui.ambientPaletteTexture
import app.openfy.android.ui.ambientScrim
import app.openfy.android.ui.gradeAmbient
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Test
import kotlin.math.pow

class ContractTests {
    @Test fun partialAudioRequiresTheSameEncodedResource() {
        val original="abcdefghijk:140:1700000:123456:audio/mp4"
        app.openfy.android.playback.AudioResource.requireSame(original,original,true)
        app.openfy.android.playback.AudioResource.requireSame(null,null,false)
        for(replacement in listOf(null,"abcdefghijk:140:1700001:123456:audio/mp4","abcdefghijk:141:1700000:123456:audio/mp4")) {
            assertThrows(java.io.IOException::class.java) { app.openfy.android.playback.AudioResource.requireSame(original,replacement,true) }
        }
        assertThrows(java.io.IOException::class.java) { app.openfy.android.playback.AudioResource.requireSame(null,original,true) }
    }
    private fun fixture(name: String)=Json.parseToJsonElement(javaClass.classLoader!!.getResourceAsStream(name)!!.bufferedReader().readText()).jsonObject
    @Test fun ambientLightingUsesTheSameContractAsWindowsAndWeb() {
        val contract = fixture("ambient-contract.json")
        val parameters = buildJsonObject {
            put("textureSize", AMBIENT.textureSize)
            put("lumaFloor", AMBIENT.lumaFloor)
            put("lumaCeiling", AMBIENT.lumaCeiling)
            put("saturation", AMBIENT.saturation)
            put("scrimMin", AMBIENT.scrimMin)
            put("scrimMax", AMBIENT.scrimMax)
            put("scrimPivot", AMBIENT.scrimPivot)
            put("scrimSlope", AMBIENT.scrimSlope)
            put("lyricsScrim", AMBIENT.lyricsScrim)
            put("motionSpeed", AMBIENT.motionSpeed)
            put("fadeSeconds", AMBIENT.fadeSeconds)
        }
        assertEquals(contract.getValue("parameters"), parameters)
        fun JsonObject.number(key: String) = getValue(key).jsonPrimitive.double
        for (example in contract.getValue("grade").jsonArray.map { it.jsonObject }) {
            val (r, g, b) = example.getValue("rgb").jsonArray.map { it.jsonPrimitive.double }
            val expected = example.getValue("expected").jsonArray.map { it.jsonPrimitive.double }
            gradeAmbient(r, g, b).forEachIndexed { index, value ->
                assertEquals(expected[index], value, 0.00005)
            }
        }
        for (example in contract.getValue("scrim").jsonArray.map { it.jsonObject }) {
            assertEquals(example.number("expected"), ambientScrim(example.number("luma")), 0.0000005)
        }
        for (example in contract.getValue("fade").jsonArray.map { it.jsonObject }) {
            assertEquals(example.number("expected"), ambientFade(example.number("elapsed")), 0.0000005)
        }
        val palette = contract.getValue("palette").jsonObject
        val pixels = ambientPaletteTexture(palette.getValue("colors").jsonArray.map { it.jsonPrimitive.content })
        assertEquals(AMBIENT.textureSize * AMBIENT.textureSize * 4, pixels.size)
        for (sample in palette.getValue("samples").jsonArray.map { it.jsonObject }) {
            val offset = (sample.number("y").toInt() * AMBIENT.textureSize + sample.number("x").toInt()) * 4
            assertEquals(sample.getValue("rgb").jsonArray.map { it.jsonPrimitive.int }, pixels.drop(offset).take(3).map { it.toInt() and 255 })
        }
        assertEquals(0.5, ambientMeanLuma(byteArrayOf(-1, -1, -1, -1, 0, 0, 0, -1)), 0.0000005)
        assertEquals(listOf(0x28, 0x48, 0x3e),
            ambientPaletteTexture(listOf("nope", "", "#zzzzzz"), 2).take(3).map { it.toInt() and 255 })
    }
    @Test fun artworkUsesTheSameContractAsWeb() {
        for(item in fixture("artwork-contract.json").getValue("cases").jsonArray.map { it.jsonObject }) {
            val input=item.getValue("input").jsonPrimitive.content
            assertEquals(input,item.getValue("large").jsonPrimitive.content,ArtworkUrls.large(input))
            assertEquals(input,item.getValue("identity").jsonPrimitive.content,ArtworkUrls.identity(input))
            for((size,expected) in item.getValue("sized").jsonObject) {
                assertEquals("$input at $size px",expected.jsonPrimitive.content,ArtworkUrls.sized(input,size.toInt()))
            }
        }
        assertNull(ArtworkUrls.sized(null,128))
        assertEquals("https://i.ytimg.com/vi/RGXHqQR9XrQ/hqdefault.jpg",
            ArtworkUrls.fallback("https://i.ytimg.com/vi/RGXHqQR9XrQ/maxresdefault.jpg"))
        assertNull(ArtworkUrls.fallback("https://i.ytimg.com/vi/RGXHqQR9XrQ/hqdefault.jpg"))
        assertNull(ArtworkUrls.fallback("https://notytimg.com/vi/RGXHqQR9XrQ/maxresdefault.jpg"))
    }
    @Test fun coverSurfaceMixesTheTintAndMeetsWhiteTextContrast() {
        assertEquals(0xff263647.toInt(),CoverPalette.surface(0xff6496c8.toInt()))
        assertEquals(0xff131d1b.toInt(),CoverPalette.surface(null))
        for(tint in listOf(null,0xff000000.toInt(),0xff6496c8.toInt(),0xffffffff.toInt())) {
            val surface=CoverPalette.surface(tint)
            fun channel(shift: Int): Double {
                val srgb=((surface ushr shift) and 255)/255.0
                return if(srgb<=0.04045) srgb/12.92 else ((srgb+0.055)/1.055).pow(2.4)
            }
            val luminance=0.2126*channel(16)+0.7152*channel(8)+0.0722*channel(0)
            assertTrue(1.05/(luminance+0.05)>=4.5)
        }
    }
    @Test fun mixedPlaylistProjectionPreservesAllLocalSlots() {
        assertEquals(listOf("local-a","youtube:12345678901","local-b","youtube:abcdefghijk","youtube:ABCDEFGHIJK","local-c"),
            CollectionRules.applyPortable(listOf("local-a","youtube:abcdefghijk","local-b","youtube:12345678901","local-c"),listOf("youtube:12345678901","youtube:abcdefghijk","youtube:ABCDEFGHIJK")))
        assertEquals(listOf("local-a","local-b"),CollectionRules.applyPortable(listOf("local-a","youtube:abcdefghijk","local-b"),emptyList()))
        assertEquals(listOf("local-a","youtube:abcdefghijk"),CollectionRules.applyPortable(listOf("local-a"),listOf("youtube:abcdefghijk")))
    }
    @Test fun listeningUsesTheSameFixturesAsWindowsAndWeb() {
        val contract=fixture("listening-contract.json")
        val start=contract.getValue("startedAt").jsonPrimitive.long
        for(item in contract.getValue("cases").jsonArray.map { it.jsonObject }) {
            val name=item.getValue("name").jsonPrimitive.content
            val samples=item.getValue("samples").jsonArray.map { it.jsonArray }
            val clock=ListeningClock()
            var dailyTotal=0L
            for((index,sample) in samples.withIndex()) {
                val position=(sample[0].jsonPrimitive.double*1000).toLong()
                val elapsed=sample[1].jsonPrimitive.long
                val playing=sample[2].jsonPrimitive.boolean
                val wallElapsed=sample.getOrNull(3)?.jsonPrimitive?.long ?: elapsed
                if(index==0) clock.reset(position,elapsed,start+wallElapsed,playing)
                else dailyTotal += clock.sample(position,100000,elapsed,start+wallElapsed,playing).first.values.sum()
            }
            assertEquals(name,dailyTotal,clock.listenedMs)
            assertEquals(name,item.getValue("listenedMs").jsonPrimitive.long,clock.listenedMs)
            assertEquals(name,item.getValue("qualified").jsonPrimitive.boolean,clock.qualified)
        }
    }
    @Test fun lyricsUseTheExistingCrossPlatformParsingContract() {
        val contract = fixture("lyrics-contract.json")
        for (item in contract.getValue("parse").jsonArray.map { it.jsonObject }) {
            val expected = item.getValue("lines").jsonArray
            val actual = Lrc.parse(item.getValue("lrc").jsonPrimitive.content)
            assertEquals(item.getValue("name").jsonPrimitive.content, expected.size, actual.size)
            for (index in actual.indices) {
                val wanted = expected[index].jsonObject; val got = actual[index]
                assertEquals(wanted.getValue("time").jsonPrimitive.double, got.time, 0.00001)
                assertEquals(wanted.getValue("text").jsonPrimitive.content, got.text)
                val words = wanted["words"]?.jsonArray.orEmpty()
                assertEquals("${item["name"]}: words", words.size, got.words.size)
                words.forEachIndexed { i, word ->
                    assertEquals(word.jsonObject.getValue("text").jsonPrimitive.content, got.words[i].text)
                    assertEquals(word.jsonObject.getValue("time").jsonPrimitive.double, got.words[i].time, 0.00001)
                    val wantedEnd = word.jsonObject["end"]?.jsonPrimitive?.doubleOrNull
                    assertEquals(wantedEnd, got.words[i].end)
                }
                assertEquals(wanted["end"]?.jsonPrimitive?.doubleOrNull, got.end)
            }
        }
        assertFalse(Json.encodeToString(LyricsWord(10.0, "Hola ")).contains("\"end\""))
        assertTrue(Json.encodeToString(LyricsWord(10.0, "Uno ", 10.5)).contains("\"end\":10.5"))
    }

    @Test fun lyricsfileUsesTheCrossPlatformContractAndRejectsUnsafeYaml() {
        assertEquals(4, LYRICS_FORMAT)
        val contract = fixture("lyrics-contract.json")
        for (item in contract.getValue("lyricsfile").jsonArray.map { it.jsonObject }) {
            val name = item.getValue("name").jsonPrimitive.content
            val parsed = Lyricsfile.parse(item.getValue("yaml").jsonPrimitive.content)
            val expected = item.getValue("lines")
            if (expected is JsonNull) {
                assertNull(name, parsed)
                continue
            }
            assertNotNull(name, parsed)
            val expectedLines = expected.jsonArray
            val actualLines = parsed!!.lines
            assertEquals(name, expectedLines.size, actualLines.size)
            for (index in actualLines.indices) {
                val wanted = expectedLines[index].jsonObject
                val got = actualLines[index]
                assertEquals("$name [$index] time", wanted.getValue("time").jsonPrimitive.double, got.time, 0.00001)
                assertEquals("$name [$index] text", wanted.getValue("text").jsonPrimitive.content, got.text)
                val wantedWords = wanted["words"]?.jsonArray.orEmpty()
                assertEquals("$name [$index] words", wantedWords.size, got.words.size)
                if (got.words.isNotEmpty()) {
                    assertEquals(got.text, got.words.joinToString("") { it.text })
                }
                wantedWords.forEachIndexed { i, word ->
                    val w = word.jsonObject
                    assertEquals(w.getValue("text").jsonPrimitive.content, got.words[i].text)
                    assertEquals(w.getValue("time").jsonPrimitive.double, got.words[i].time, 0.00001)
                    val wantedEnd = w["end"]?.jsonPrimitive?.doubleOrNull
                    if (wantedEnd == null) assertNull(got.words[i].end)
                    else assertEquals(wantedEnd, got.words[i].end!!, 0.00001)
                }
                val wantedLineEnd = wanted["end"]?.jsonPrimitive?.doubleOrNull
                if (wantedLineEnd == null) assertNull(got.end)
                else assertEquals(wantedLineEnd, got.end!!, 0.00001)
            }
        }

        // Security and strict schema rejections matching server/PWA unit tests.
        assertNull(Lyricsfile.parse("version: '1.0'\nmetadata:\n  title: Dup\n  title: Dup2\n  artist: A\nlines:\n- text: Hi\n  start_ms: 0\n"))
        assertNull(Lyricsfile.parse("version: '1.0'\nmetadata: &m\n  title: A\n  artist: B\nplain: *m\n"))
        assertNull(Lyricsfile.parse("version: '1.0'\nmetadata:\n  title: &s A\n  artist: *s\nplain: hi\n"))
        assertNull(Lyricsfile.parse("version: '1.0'\nmetadata:\n  title: !tag A\n  artist: B\nplain: hi\n"))
        assertNull(Lyricsfile.parse("version: '1.0'\nmetadata:\n  title: A\n  artist: B\n---\nother: 1\n"))
        assertNull(Lyricsfile.parse("a".repeat(MAX_LYRICSFILE_LENGTH + 1)))

        val instrumental = Lyricsfile.parse("version: '1.0'\nmetadata:\n  title: Inst\n  artist: A\n  instrumental: true\n")
        assertNotNull(instrumental)
        assertTrue(instrumental!!.instrumental)
        assertTrue(instrumental.lines.isEmpty())

        val plainBlock = Lyricsfile.parse("\uFEFFversion: '1.0'\nmetadata:\n  title: Plain\n  artist: A\nplain: |\n  Línea 1\n  Línea 2\n")
        assertNotNull(plainBlock)
        assertFalse(plainBlock!!.instrumental)
        assertTrue(plainBlock.lines.isEmpty())
        assertEquals("Línea 1\nLínea 2", plainBlock.plainText)
    }

    @Test fun activeWordUsesTheCrossPlatformContractIncludingWordEnd() {
        val contract = fixture("lyrics-contract.json")
        val linesByKey = contract.getValue("lines").jsonObject
        val contractJson = Json { ignoreUnknownKeys = true }
        for (example in contract.getValue("active").jsonArray.map { it.jsonObject }) {
            val lineKey = example.getValue("line").jsonPrimitive.content
            val line = contractJson.decodeFromJsonElement<LyricsLine>(linesByKey.getValue(lineKey))
            val next = example["next"]?.jsonPrimitive?.doubleOrNull
            val position = example.getValue("position").jsonPrimitive.double
            val actual = activeLyricsWord(line, next, position)
            val expected = example.getValue("expected")
            if (expected is JsonNull) {
                assertNull("$lineKey @ $position", actual)
            } else {
                assertNotNull("$lineKey @ $position", actual)
                val obj = expected.jsonObject
                assertEquals("$lineKey @ $position index", obj.getValue("index").jsonPrimitive.int, actual!!.first)
                assertEquals("$lineKey @ $position progress", obj.getValue("progress").jsonPrimitive.float, actual.second, 0.00001f)
            }
        }
    }

    @Test fun lyricsMatchingAndRankingUsesTheCrossPlatformContract() {
        val matching = fixture("lyrics-contract.json").getValue("matching").jsonObject
        fun toSig(obj: JsonObject) = LyricsSignatureInfo(
            title = obj.getValue("title").jsonPrimitive.content,
            artists = obj.getValue("artists").jsonArray.map { it.jsonPrimitive.content },
            album = obj["album"]?.jsonPrimitive?.contentOrNull,
            duration = obj["duration"]?.jsonPrimitive?.doubleOrNull
        )
        fun toRecord(obj: JsonObject, instrumental: Boolean = false) = LrcRecord(
            id = obj.getValue("id").jsonPrimitive.long,
            trackName = obj.getValue("trackName").jsonPrimitive.content,
            artistName = obj.getValue("artistName").jsonPrimitive.content,
            albumName = obj["albumName"]?.jsonPrimitive?.contentOrNull.orEmpty(),
            duration = obj["duration"]?.jsonPrimitive?.doubleOrNull,
            instrumental = instrumental,
            hasWordSync = null,
            plainLyrics = null,
            syncedLyrics = null,
            lyricsfile = null
        )

        for (item in matching.getValue("titleParsing").jsonArray.map { it.jsonObject }) {
            val title = item.getValue("title").jsonPrimitive.content
            val artists = item.getValue("artists").jsonArray.map { it.jsonPrimitive.content }
            val expected = item.getValue("expected").jsonObject
            val parsed = parseTitleMetadata(title, artists)
            assertEquals(title, expected.getValue("base").jsonPrimitive.content, parsed.base)
            assertEquals(title, expected.getValue("searchTitle").jsonPrimitive.content, parsed.searchTitle)
            assertEquals(title, expected.getValue("versions").jsonArray.map { it.jsonPrimitive.content }, parsed.versions)
            assertEquals(title, expected.getValue("feats").jsonArray.map { it.jsonPrimitive.content }, parsed.feats)
        }

        for (item in matching.getValue("candidateMatching").jsonArray.map { it.jsonObject }) {
            val name = item.getValue("name").jsonPrimitive.content
            val sig = toSig(item.getValue("signature").jsonObject)
            val rec = toRecord(item.getValue("record").jsonObject)
            assertEquals(name, item.getValue("expected").jsonPrimitive.boolean, matchesLyrics(rec, sig))
        }

        for (item in matching.getValue("candidateRanking").jsonArray.map { it.jsonObject }) {
            val name = item.getValue("name").jsonPrimitive.content
            val sig = toSig(item.getValue("signature").jsonObject)
            var bestId = -1L
            var bestScore = -1
            for (recEl in item.getValue("records").jsonArray.map { it.jsonObject }) {
                val tier = recEl.getValue("tier").jsonPrimitive.int
                val rec = toRecord(recEl, instrumental = tier == 1)
                if (!matchesLyrics(rec, sig)) continue
                val score = scoreLyricsCandidate(rec, sig, tier)
                if (score > bestScore) {
                    bestScore = score
                    bestId = rec.id
                }
            }
            assertEquals(name, item.getValue("expectedId").jsonPrimitive.long, bestId)
        }
    }
}
