package app.openfy.android

import app.openfy.android.social.*
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import javax.crypto.SecretKey
import javax.crypto.spec.SecretKeySpec

class FriendsNativeTest {
    @get:Rule val temp = TemporaryFolder()

    private class TestKey(var key: SecretKey? = null) : FriendsKey {
        override fun existing() = key
        override fun create(): SecretKey = SecretKeySpec(ByteArray(32) { 7 }, "AES").also { key = it }
    }

    @Test fun recordsAreProtectedAndBoundToTheirName() {
        val folder = temp.newFolder()
        val key = TestKey()
        val store = FriendsStore(folder, key)
        assertNull(store.access("read", "account:a"))
        store.access("write", "account:a", JsonPrimitive("uno"))
        store.access("write", "account:b", JsonPrimitive("dos"))
        assertEquals("uno", FriendsStore(folder, key).access("read", "account:a")!!.jsonPrimitive.content)
        val (a, b) = folder.listFiles { f -> f.name.startsWith("record-") }!!.sortedBy { it.name }
        a.copyTo(b, overwrite = true)
        assertEquals(1, listOf("account:a", "account:b").count { runCatching { FriendsStore(folder, key).access("read", it) }.isFailure })
        store.access("delete", "account:a")
        assertNull(store.access("read", "account:a"))
    }

    @Test fun imagesAreLimitedAndPurged() {
        val folder = temp.newFolder()
        val store = FriendsStore(folder, TestKey())
        store.access("write", "active-session", JsonPrimitive("queda"))
        repeat(75) { store.access("write", "media:$it", JsonPrimitive(it)) }
        assertEquals(70, folder.listFiles { f: File -> f.name.startsWith("image-") }!!.size)
        assertEquals(74, store.access("read", "media:74")!!.jsonPrimitive.int)
        store.access("purge", "media:")
        assertEquals(0, folder.listFiles { f: File -> f.name.startsWith("image-") }!!.size)
        assertEquals("queda", store.access("read", "active-session")!!.jsonPrimitive.content)
    }

    @Test fun losingTheDeviceKeyStartsOver() {
        val folder = temp.newFolder()
        FriendsStore(folder, TestKey()).access("write", "active-session", JsonPrimitive("x"))
        val next = FriendsStore(folder, TestKey())
        assertNull(runCatching { next.access("read", "active-session") }.getOrNull())
        next.access("write", "active-session", JsonPrimitive("y"))
        assertEquals("y", next.access("read", "active-session")!!.jsonPrimitive.content)
    }

    @Test fun pageStaysUnderTheSidePanel() {
        fun view(route: String, base: String = "") = FriendsView(route = route, base = base, visit = 1)
        assertEquals("", view("friends").page)
        assertTrue(view("friends").drawer)
        assertEquals("mine", view("search", "mine").page)
        assertTrue(view("search", "mine").profilePage)
        assertEquals("edit", view("edit").page)
        assertEquals("mine", view("share").page)
        assertFalse(view("share").drawer)
    }

    @Test fun coloursAndLabelsMatchTheSharedPanel() {
        assertEquals(0x80112233.toInt(), FriendsColors.parse("#11223380")!!.let { android(it) })
        assertEquals(0xff112233.toInt(), FriendsColors.parse("#112233")!!.let { android(it) })
        assertNull(FriendsColors.parse("red"))
        val person = Person("1", "Ana", "ana", visibility = "private")
        assertEquals("Solicitar seguimiento", person.followLabel)
        assertEquals("Cancelar solicitud", person.copy(rel = Relation(requested = true)).followLabel)
        assertEquals("unfollow", person.copy(rel = Relation(follower = true)).followCommand)
        assertEquals("@ana", person.status)
        assertEquals("En línea", person.copy(online = true).status)
        assertEquals("30", clipLength(Tune("a", "b", duration = 200.0)))
        assertEquals("12", clipLength(Tune("a", "b", duration = 12.0)))
    }
    private fun android(color: androidx.compose.ui.graphics.Color) = (color.value shr 32).toInt()

    @Test fun imagesRespectTheirLimits() {
        fun message(count: Int, size: Int, fps: Int) = buildJsonObject {
            putJsonArray("parts") { repeat(count) { add("A".repeat(size)) } }; put("fps", fps)
        }
        assertEquals(60, friendsImage(message(80, 4, 50))!!.parts.size)
        assertEquals(10.0, friendsImage(message(80, 4, 50))!!.fps, 0.0)
        assertNull(friendsImage(message(2, 800_000, 5)))
        assertNull(friendsImage(message(0, 1, 5)))
    }
}
