package app.openfy.android

import app.openfy.android.lyrics.BIG_PICTURE_SCENES
import app.openfy.android.lyrics.KineticWord
import app.openfy.android.lyrics.LyricIcon
import app.openfy.android.lyrics.LyricsLine
import app.openfy.android.lyrics.SceneName
import app.openfy.android.lyrics.WordStyle
import app.openfy.android.lyrics.bigPictureStyle
import app.openfy.android.lyrics.fnv1a
import app.openfy.android.lyrics.interpolateWords
import app.openfy.android.lyrics.kineticStack
import app.openfy.android.lyrics.kineticWords
import app.openfy.android.lyrics.lyricIcon
import app.openfy.android.lyrics.normalizeLyricToken
import app.openfy.android.lyrics.sceneAt
import app.openfy.android.lyrics.sceneSections
import app.openfy.android.ui.SceneRgb
import app.openfy.android.ui.contrastRatio
import app.openfy.android.ui.oklchChroma
import app.openfy.android.ui.parseSceneHex
import app.openfy.android.ui.resolveScenesPalette
import app.openfy.android.ui.wordOnsetPulse
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.double
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.floor

class KineticContractTest {
    private val contractJson = Json { ignoreUnknownKeys = true }

    private fun fixture(): JsonObject =
        Json.parseToJsonElement(
            javaClass.classLoader!!.getResourceAsStream("kinetic-lyrics-contract.json")!!
                .bufferedReader()
                .readText()
        ).jsonObject

    private fun roundMs(value: Double): Double = floor(value * 1000.0 + 0.5) / 1000.0

    @Test
    fun constantsMatchContract() {
        val constants = fixture().getValue("constants").jsonObject
        assertEquals(constants.getValue("wordInMs").jsonPrimitive.int, BIG_PICTURE_SCENES.wordInMs)
        assertEquals(constants.getValue("sceneFadeMs").jsonPrimitive.int, BIG_PICTURE_SCENES.sceneFadeMs)
        assertEquals(constants.getValue("gap").jsonPrimitive.double, BIG_PICTURE_SCENES.gap, 1e-9)
        assertEquals(constants.getValue("linger").jsonPrimitive.double, BIG_PICTURE_SCENES.linger, 1e-9)
        assertEquals(constants.getValue("lead").jsonPrimitive.double, BIG_PICTURE_SCENES.lead, 1e-9)
        assertEquals(constants.getValue("sectionLines").jsonPrimitive.int, BIG_PICTURE_SCENES.sectionLines)
        assertEquals(constants.getValue("minWord").jsonPrimitive.double, BIG_PICTURE_SCENES.minWord, 1e-9)
        assertEquals(constants.getValue("maxWordPerToken").jsonPrimitive.double, BIG_PICTURE_SCENES.maxWordPerToken, 1e-9)
        assertEquals(constants.getValue("defaultWordPerToken").jsonPrimitive.double, BIG_PICTURE_SCENES.defaultWordPerToken, 1e-9)
    }

    @Test
    fun bigPictureStyleNormalizesValues() {
        for (item in fixture().getValue("styles").jsonArray.map { it.jsonObject }) {
            val raw = item.getValue("input")
            val input: Any? = when {
                raw is JsonNull -> null
                raw is JsonPrimitive && raw.isString -> raw.content
                raw is JsonPrimitive -> raw.doubleOrNull ?: raw.content
                else -> raw
            }
            val expected = item.getValue("expected").jsonPrimitive.content
            assertEquals("input=$raw", expected, bigPictureStyle(input).value)
        }
    }

    @Test
    fun fnv1aMatchesUtf8ContractHashes() {
        for (item in fixture().getValue("hashes").jsonArray.map { it.jsonObject }) {
            val input = item.getValue("input").jsonPrimitive.content
            val expected = item.getValue("expected").jsonPrimitive.long
            assertEquals("input=$input", expected, fnv1a(input))
        }
    }

    @Test
    fun interpolateWordsMatchesContract() {
        for ((index, item) in fixture().getValue("interpolation").jsonArray.map { it.jsonObject }.withIndex()) {
            val song = item.getValue("song").jsonPrimitive.content
            val line = contractJson.decodeFromJsonElement<LyricsLine>(item.getValue("line"))
            val nextTime = item["nextTime"]?.takeUnless { it is JsonNull }?.jsonPrimitive?.doubleOrNull
            val expected = item.getValue("expected").jsonArray.map { it.jsonObject }
            val actual = interpolateWords(line, nextTime)

            assertEquals("$song[$index] size", expected.size, actual.size)
            actual.forEachIndexed { wordIndex, got ->
                val want = expected[wordIndex]
                val label = "$song[$index][$wordIndex]"
                assertEquals("$label text", want.getValue("text").jsonPrimitive.content, got.text)
                assertEquals("$label time", want.getValue("time").jsonPrimitive.double, got.time, 1e-9)
                assertEquals("$label end", want.getValue("end").jsonPrimitive.double, got.end, 1e-9)
            }
        }
    }

    @Test
    fun songsWordsSectionsStacksAndScenesMatchContract() {
        val contract = fixture()
        for (songObj in contract.getValue("songs").jsonArray.map { it.jsonObject }) {
            val name = songObj.getValue("name").jsonPrimitive.content
            val trackId = songObj.getValue("trackId").jsonPrimitive.content
            val lines = songObj.getValue("lines").jsonArray.map { contractJson.decodeFromJsonElement<LyricsLine>(it) }

            val expectedWords = songObj.getValue("words").jsonArray.map { it.jsonObject }
            val words = kineticWords(lines, trackId)
            assertEquals("$name words size", expectedWords.size, words.size)
            words.forEachIndexed { index, got ->
                val want = expectedWords[index]
                val label = "$name word[$index]"
                assertEquals("$label text", want.getValue("text").jsonPrimitive.content, got.text)
                assertEquals("$label time", want.getValue("time").jsonPrimitive.double, got.time, 1e-9)
                assertEquals("$label end", want.getValue("end").jsonPrimitive.double, got.end, 1e-9)
                assertEquals("$label line", want.getValue("line").jsonPrimitive.int, got.line)
                assertEquals("$label word", want.getValue("word").jsonPrimitive.int, got.word)
                assertEquals("$label style", want.getValue("style").jsonPrimitive.content, got.style.value)
                val wantIcon = want["icon"]?.takeUnless { it is JsonNull }?.jsonPrimitive?.content
                assertEquals("$label icon", wantIcon, got.icon?.value)
                if (index > 0) {
                    assertTrue(
                        "$label consecutive box styles are forbidden",
                        !(got.style == WordStyle.Box && words[index - 1].style == WordStyle.Box)
                    )
                    assertTrue(
                        "$label consecutive icon styles are forbidden",
                        !(got.style == WordStyle.Icon && words[index - 1].style == WordStyle.Icon)
                    )
                }
            }

            val expectedSections = songObj.getValue("sections").jsonArray.map { it.jsonObject }
            val sections = sceneSections(words, trackId)
            assertEquals("$name sections size", expectedSections.size, sections.size)
            sections.forEachIndexed { index, got ->
                val want = expectedSections[index]
                val label = "$name section[$index]"
                assertEquals("$label index", want.getValue("index").jsonPrimitive.int, got.index)
                assertEquals("$label start", want.getValue("start").jsonPrimitive.double, got.start, 1e-9)
                assertEquals("$label scene", want.getValue("scene").jsonPrimitive.content, got.scene.value)
            }

            for (stackObj in songObj.getValue("stacks").jsonArray.map { it.jsonObject }) {
                val position = stackObj.getValue("position").jsonPrimitive.double
                val got = kineticStack(words, position)
                val label = "$name stack@$position"
                assertWordRef("$label prev", stackObj.getValue("prev"), got.prev)
                assertWordRef("$label current", stackObj.getValue("current"), got.current)
                assertWordRef("$label next", stackObj.getValue("next"), got.next)
                assertEquals(
                    "$label progress",
                    stackObj.getValue("progress").jsonPrimitive.double,
                    roundMs(got.progress),
                    1e-9
                )
            }

            for (sceneObj in songObj.getValue("scenes").jsonArray.map { it.jsonObject }) {
                val position = sceneObj.getValue("position").jsonPrimitive.double
                val expectedIndex = sceneObj.getValue("section").jsonPrimitive.int
                assertEquals("$name scene@$position", expectedIndex, sceneAt(sections, position).index)
            }
        }
    }

    @Test
    fun emptySongProducesSingleSectionFromTrackOffset() {
        val emptySong = fixture().getValue("emptySong").jsonObject
        val trackId = emptySong.getValue("trackId").jsonPrimitive.content
        val expectedSections = emptySong.getValue("sections").jsonArray.map { it.jsonObject }
        val sections = sceneSections(emptyList(), trackId)
        assertEquals(expectedSections.size, sections.size)
        expectedSections.forEachIndexed { index, want ->
            assertEquals(want.getValue("index").jsonPrimitive.int, sections[index].index)
            assertEquals(want.getValue("start").jsonPrimitive.double, sections[index].start, 1e-9)
            assertEquals(want.getValue("scene").jsonPrimitive.content, sections[index].scene.value)
        }
        assertEquals(sections[0], sceneAt(sections, 0.0))
        assertEquals(sections[0], sceneAt(sections, 120.0))
    }

    @Test
    fun scenesPaletteRespectsChromaFloorAndBoxInkContrast() {
        val boxInk = parseSceneHex("#09080e")!!
        val neutralGrey = SceneRgb(0.45f, 0.45f, 0.46f)
        assertTrue("Neutral grey must have chroma < 0.08", oklchChroma(neutralGrey) < 0.08)
        for (scene in SceneName.entries) {
            val fromNull = resolveScenesPalette(scene, null)
            val fromGrey = resolveScenesPalette(scene, neutralGrey)
            assertEquals("$scene low-chroma falls back to video accent", fromNull.accent, fromGrey.accent)
            assertTrue("$scene box ink contrast >= 7:1", contrastRatio(fromNull.accent, boxInk) >= 7.0)
            assertTrue("$scene grey-cover box ink contrast >= 7:1", contrastRatio(fromGrey.accent, boxInk) >= 7.0)
        }
        val saturatedCobalt = parseSceneHex("#2652cc")!!
        assertTrue("Saturated cobalt must have chroma >= 0.08", oklchChroma(saturatedCobalt) >= 0.08)
        for (scene in SceneName.entries) {
            val resolved = resolveScenesPalette(scene, saturatedCobalt)
            assertTrue("$scene saturated-cover box ink contrast >= 7:1", contrastRatio(resolved.accent, boxInk) >= 7.0)
        }
    }

    @Test
    fun wordOnsetPulseDecaysMonotonicallyAndStaysBounded() {
        val word = KineticWord("stars", time = 10.0, end = 10.6, line = 0, word = 0, style = WordStyle.Box)
        val start = wordOnsetPulse(word, 10.0)
        val mid = wordOnsetPulse(word, 10.25)
        val late = wordOnsetPulse(word, 11.0)
        assertTrue(start.bass in 0f..1f && start.mid in 0f..1f && start.high in 0f..1f)
        assertTrue(start.bass > mid.bass && mid.bass > late.bass)
        assertTrue(start.high > mid.high && mid.high > late.high)
        val zero = wordOnsetPulse(null, 10.0)
        assertEquals(0f, zero.bass, 1e-6f)
        assertEquals(0f, zero.mid, 1e-6f)
        assertEquals(0f, zero.high, 1e-6f)
    }

    @Test
    fun semanticLyricIconsMatchAndParseSharedGeometry() {
        val raw = javaClass.classLoader!!.getResourceAsStream("lyric-icons.json")!!
            .bufferedReader().readText()
        val obj = Json.parseToJsonElement(raw).jsonObject
        assertEquals(LyricIcon.entries.size, obj.size)
        for (icon in LyricIcon.entries) {
            val entry = obj.getValue(icon.value).jsonObject
            val paths = entry.getValue("paths").jsonArray
            assertTrue("${icon.value} must have paths", paths.isNotEmpty())
        }
        assertEquals("star", normalizeLyricToken("«Star's!»"))
        assertEquals("corazon", normalizeLyricToken("¡Corazón!"))
        assertEquals(LyricIcon.Star, lyricIcon("stars"))
        assertNull(lyricIcon("missing"))
    }

    private fun assertWordRef(label: String, expected: kotlinx.serialization.json.JsonElement, actual: KineticWord?) {
        if (expected is JsonNull) {
            assertNull(label, actual)
        } else {
            assertNotNull(label, actual)
            val obj = expected.jsonObject
            assertEquals("$label line", obj.getValue("line").jsonPrimitive.int, actual!!.line)
            assertEquals("$label word", obj.getValue("word").jsonPrimitive.int, actual.word)
        }
    }
}
