package app.openfy.android

import app.openfy.android.playback.SceneSpectrum
import app.openfy.android.ui.SceneContract
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Test
import kotlin.math.PI
import kotlin.math.sin

class SceneStudioTest {
    @Test fun localResourcesAndCommands() {
        val fixture = javaClass.classLoader!!.getResource("scenes-studio-contract.json")!!.readText()
        val native = Json.parseToJsonElement(fixture).jsonObject.getValue("native").jsonObject
        val mobile = native.getValue("mobile").jsonObject
        assertEquals(SceneContract.HZ, native.getValue("clockHz").jsonPrimitive.int)
        assertEquals(SceneSpectrum.SIZE, mobile.getValue("fftSize").jsonPrimitive.int)
        assertEquals(SceneContract.shared, mobile.getValue("settings").jsonArray.map { it.jsonPrimitive.content })
        assertEquals(SceneContract.stage, mobile.getValue("stage").jsonArray.map { it.jsonPrimitive.content })
        assertTrue(SceneContract.preferences("""{"openfy-scenes-3d":"on"}"""))
        assertFalse(SceneContract.preferences("""{"openfy-account":"token"}"""))
        assertFalse(SceneContract.preferences("""{"openfy-scenes-variant":[]}"""))
        assertFalse(SceneContract.preferences("x".repeat(65537)))
        assertEquals("text/javascript", SceneContract.asset("/assets/index-A9b_.js"))
        assertEquals("image/webp", SceneContract.asset("/scenes/3d-spiral-galaxy.webp"))
        for (path in listOf("/../index.html", "/assets/../../file.js", "/assets/a.html", "/scenes/a.txt", "/state")) {
            assertNull(SceneContract.asset(path))
        }
    }

    @Test fun bandsUseAudibleTimeAndResetOnSeek() {
        listOf(93.75, 750.0, 6000.0).forEachIndexed { band, hz ->
            val meter = SceneSpectrum()
            meter.flush(2_000_000)
            val samples = DoubleArray(SceneSpectrum.SIZE) { 0.4 * sin(2 * PI * it * hz / 48000) }
            meter.add(samples, samples.size, 1, 48000, true)
            assertEquals(SceneSpectrum.Bands(), meter.sample(2000))
            val hit = meter.sample(2050)
            val levels = listOf(hit.bass, hit.mid, hit.high)
            assertTrue(levels[band] > 0.2)
            assertEquals(levels.max(), levels[band], 0.0001)
            meter.flush(0)
            assertEquals(SceneSpectrum.Bands(), meter.sample(2050))
            meter.add(samples, samples.size, 1, 48000, false)
            assertEquals(SceneSpectrum.Bands(), meter.sample(50))
        }
    }
}
