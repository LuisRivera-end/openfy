package app.openfy.android

import app.openfy.android.social.FriendsCrop
import app.openfy.android.social.FriendsMedia
import kotlinx.serialization.json.*
import org.junit.Assert.assertEquals
import org.junit.Test
import java.io.File

class FriendsCropTest {
    @Test fun countsThePicturesOfAGif() {
        val gif = java.util.Base64.getDecoder().decode("R0lGODlhDAAEAPAAAPjstvbYsyH/C05FVFNDQVBFMi4wAwEAAAAh+QQAKAAAACwAAAAADAAEAAAIDgABCBxIsKDBgwgTDgwIACH5BAAoAAAALAAAAAAMAAQAgPjstvbYswgOAAMIHEiwoMGDCBMODAgAOw==")
        assertEquals(2, FriendsMedia.gifFrames(gif))
    }

    @Test fun matchesSharedRectangle() {
        val file = generateSequence(File("").absoluteFile) { it.parentFile }.map { File(it, "tests/fixtures/social-crop-contract.json") }.first { it.exists() }
        fun JsonElement.row() = jsonArray.map { it.jsonPrimitive.double }
        fun JsonElement.point() = jsonObject.getValue("x").jsonPrimitive.double to jsonObject.getValue("y").jsonPrimitive.double
        Json.parseToJsonElement(file.readText()).jsonObject.getValue("cases").jsonArray.map { it.jsonObject }.forEach { case ->
            val (w, h) = case.getValue("size").row()
            val (width, height) = case.getValue("view").row()
            val (x, y) = case.getValue("crop").point()
            val crop = FriendsCrop(x, y, case.getValue("crop").jsonObject.getValue("zoom").jsonPrimitive.double)
            val box = crop.place(w, h, width, height)
            case.getValue("rect").row().zip(listOf(box.x, box.y, box.width, box.height)).forEach { assertEquals(it.first, it.second, 1e-4) }
            val move = case.getValue("move").jsonObject
            val next = crop.move(w, h, width, height, move.getValue("zoom").jsonPrimitive.double, move.getValue("from").point(), move.getValue("to").point())
            move.getValue("result").row().zip(listOf(next.x, next.y, next.zoom)).forEach { assertEquals(it.first, it.second, 1e-4) }
        }
    }
}
