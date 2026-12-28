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
        assertEquals(sample.getValue("expectedTrackIds"), lists.first().jsonObject["trackIds"])
        assertFalse(library.toString().contains("localAudio"))
        assertFalse(library.toString().contains("cat33333333"))
        assertEquals(1, library.getValue("favorites").jsonArray.size)
    }
}
