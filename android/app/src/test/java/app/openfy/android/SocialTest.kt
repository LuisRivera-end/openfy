package app.openfy.android

import app.openfy.android.ui.SocialWire
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Test

class SocialTest {
    @Test fun publicWireAndFiltering() {
        val text = javaClass.classLoader!!.getResource("social-contract.json")!!.readText()
        val sample = Json.parseToJsonElement(text).jsonObject
        val code = sample.getValue("invite").jsonPrimitive.content
        val sharing = sample.getValue("sharing").jsonObject
        sharing.getValue("examples").jsonArray.forEach { item ->
            val reference = item.jsonObject.getValue("reference").jsonPrimitive.content
            val native = item.jsonObject.getValue("native").jsonPrimitive.content
            assertTrue(SocialWire.socialLink(native))
            assertEquals(reference, native.replace("openfy-social://", "openfy-").replace("/", ":v1:"))
            assertFalse(SocialWire.socialLink(sharing.getValue("origin").jsonPrimitive.content + "/open#" + reference))
        }
        sample.getValue("links").jsonArray.forEach { assertTrue(SocialWire.socialLink(it.jsonPrimitive.content)) }
        sample.getValue("invalidLinks").jsonArray.forEach { assertFalse(SocialWire.socialLink(it.jsonPrimitive.content)) }
        assertTrue(SocialWire.invitation(code))
        sample.getValue("reject").jsonArray.forEach { assertFalse(SocialWire.invitation(it.jsonPrimitive.content)) }
        val radio = sample.getValue("bluetooth").jsonObject
        assertEquals(radio.getValue("service").jsonPrimitive.content, SocialWire.service.toString())
        assertEquals(radio.getValue("value").jsonPrimitive.content, SocialWire.characteristic.toString())
        assertEquals(radio.getValue("bytes").jsonPrimitive.int, SocialWire.bytes(code.substringAfterLast(':'))!!.size)
        assertTrue(SocialWire.oauth("https://accounts.google.com/o/oauth2/v2/auth?state=test"))
        assertFalse(SocialWire.oauth("https://accounts.google.com.example.org/o/oauth2/v2/auth?state=test"))
        val library = SocialWire.catalog(sample)
        val lists = library.getValue("playlists").jsonArray
        assertEquals(1, lists.size)
        val cache = sample.getValue("playlistCache").jsonObject
        assertEquals(cache.getValue("order").jsonArray.map { "youtube:" + it.jsonPrimitive.content },
            lists.first().jsonObject.getValue("trackIds").jsonArray.map { it.jsonPrimitive.content })
        assertEquals(0, cache.getValue("accessCheckMs").jsonPrimitive.int)
        assertEquals(listOf("classic", "glass", "clay", "minimal"), sample.getValue("friendsPanel").jsonObject.getValue("styles").jsonArray.map { it.jsonPrimitive.content })
        assertEquals("true", sample.getValue("friendsPanel").jsonObject.getValue("profilePalette").jsonPrimitive.content)
        val contrast = sample.getValue("friendsPanel").jsonObject.getValue("contrast").jsonObject
        assertEquals("4.5", contrast.getValue("text").jsonPrimitive.content)
        assertEquals(3, contrast.getValue("boundary").jsonPrimitive.int)
        assertEquals("#000000", contrast.getValue("lightInk").jsonPrimitive.content)
        assertEquals("#FFFFFF", contrast.getValue("darkInk").jsonPrimitive.content)
        assertEquals("true", sample.getValue("friendsPanel").jsonObject.getValue("keepsPage").jsonPrimitive.content)
        assertEquals(sample.getValue("friendsPanel").jsonObject.getValue("width").jsonPrimitive.int, SocialWire.DRAWER_WIDTH)
        val anthem = sample.getValue("profileSong").jsonObject
        assertEquals(anthem.getValue("clipSeconds").jsonPrimitive.int, SocialWire.CLIP_SECONDS)
        assertEquals("true", anthem.getValue("resumeOnRelease").jsonPrimitive.content)
        assertEquals(SocialWire.PROGRESS_MS, anthem.getValue("progressMs").jsonPrimitive.int)
        val maxCue = anthem.getValue("maxCue").jsonPrimitive.int
        assertTrue(SocialWire.validCue(maxCue))
        assertFalse(SocialWire.validCue(maxCue + 1))
        assertFalse(SocialWire.validCue(-1))
        assertEquals("false", anthem.getValue("autoplay").jsonPrimitive.content)
        assertEquals("cat11111111", anthem.getValue("videoId").jsonPrimitive.content)
        assertTrue(SocialWire.cover(anthem.getValue("cover").jsonPrimitive.content))
        assertFalse(SocialWire.cover(anthem.getValue("blocked").jsonPrimitive.content))
        val events = sample.getValue("events").jsonObject
        assertEquals(1, events.getValue("protocol").jsonPrimitive.int)
        assertEquals(3600000, events.getValue("maxTrackMs").jsonPrimitive.int)
        assertEquals(sample.getValue("expectedTrackIds"), lists.first().jsonObject["trackIds"])
        assertFalse(library.toString().contains("localAudio"))
        assertFalse(library.toString().contains("cat33333333"))
        assertEquals(1, library.getValue("favorites").jsonArray.size)
    }
}
