package app.openfy.android

import android.graphics.*
import android.net.Uri
import android.util.Base64
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import app.openfy.android.social.FriendsCrop
import app.openfy.android.social.FriendsMedia
import app.openfy.android.social.FriendsMediaException
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/** The decoders and the JPEG encoder belong to the system, so they only run on a device. */
@RunWith(AndroidJUnit4::class)
class FriendsMediaDeviceTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext

    private fun <T> file(name: String, bytes: ByteArray, work: (Uri) -> T): T {
        val file = File(context.cacheDir, name).apply { writeBytes(bytes) }
        try { return work(Uri.fromFile(file)) } finally { file.delete() }
    }
    private fun JsonObject.parts() = getValue("parts").jsonArray.map { Base64.decode(it.jsonPrimitive.content, Base64.DEFAULT) }
    private fun near(expected: Int, actual: Int) = listOf(Color::red, Color::green, Color::blue).forEach { assertEquals(it(expected).toFloat(), it(actual).toFloat(), 12f) }

    @Test fun animatedBannerKeepsItsFramesAndLimits() = file("banner.gif", Base64.decode(
        "R0lGODlhDAAEAPAAAPjstvbYsyH/C05FVFNDQVBFMi4wAwEAAAAh+QQAKAAAACwAAAAADAAEAAAIDgABCBxIsKDBgwgTDgwIACH5BAAoAAAALAAAAAAMAAQAgPjstvbYswgOAAMIHEiwoMGDCBMODAgAOw==", Base64.DEFAULT)) { uri ->
        FriendsMedia.open(context, uri, banner = true).use { media ->
            assertTrue(media.animated)
            val result = media.encode(FriendsCrop()) { true }
            assertEquals(10, result.getValue("fps").jsonPrimitive.int)
            val parts = result.parts()
            assertEquals(8, parts.size)
            val frames = parts.map { BitmapFactory.decodeByteArray(it, 0, it.size) }
            assertTrue(frames.all { it.width == 480 && it.height == 160 })
            near(Color.parseColor("#f8ecb6"), frames.first().getPixel(240, 80))
            near(Color.parseColor("#f6d8b3"), frames.last().getPixel(240, 80))
            assertTrue(result.getValue("poster").jsonPrimitive.content.isNotEmpty())
            assertEquals("hidden", assertThrows(FriendsMediaException::class.java) { media.encode(FriendsCrop()) { false } }.code)
        }
    }

    @Test fun photoUsesTheChosenRectangle() {
        val source = Bitmap.createBitmap(1200, 600, Bitmap.Config.ARGB_8888)
        Canvas(source).apply { drawColor(Color.RED); drawRect(600f, 0f, 1200f, 600f, Paint().apply { color = Color.BLUE }) }
        val bytes = java.io.ByteArrayOutputStream().also { source.compress(Bitmap.CompressFormat.PNG, 100, it) }.toByteArray()
        file("photo.png", bytes) { uri ->
            FriendsMedia.open(context, uri, banner = false).use { media ->
                for ((x, color) in listOf(0.0 to Color.RED, 100.0 to Color.BLUE)) {
                    val part = media.encode(FriendsCrop(x = x)) { true }.parts().single()
                    assertTrue(part.size <= 34_000)
                    val image = BitmapFactory.decodeByteArray(part, 0, part.size)
                    assertEquals(256, image.width)
                    assertEquals(256, image.height)
                    near(color, image.getPixel(128, 128))
                }
            }
        }
    }

    @Test fun refusesOtherFiles() {
        fun code(name: String) = file(name, "no es una imagen".toByteArray()) { uri ->
            assertThrows(FriendsMediaException::class.java) { FriendsMedia.open(context, uri, banner = false) }.code
        }
        assertEquals("format", code("notes.txt"))
        assertEquals("format", code("clip.mp4"))
        assertEquals("open", code("broken.png"))
    }
}
