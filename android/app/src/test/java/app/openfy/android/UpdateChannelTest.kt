package app.openfy.android

import app.openfy.android.updates.UpdateChannel
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.*
import org.junit.Assert.assertEquals
import org.junit.Test

class UpdateChannelTest {
    @Serializable private data class Case(val name: String, val installed: UpdateChannel.Installed,
        val candidate: UpdateChannel.Candidate, val offered: Boolean)
    @Serializable private data class Contract(val cases: List<Case>)

    @Test fun contractAndGitHubResponses() {
        val raw = javaClass.classLoader!!.getResourceAsStream("update-channel-contract.json")!!
            .bufferedReader().use { it.readText() }
        for (case in Json.decodeFromString<Contract>(raw).cases) {
            val candidate = case.candidate
            assertEquals(case.name, case.offered, UpdateChannel.offers(case.installed, candidate))
            val response = buildJsonObject {
                put("tag_name", candidate.tag)
                put("draft", candidate.draft)
                put("prerelease", candidate.prerelease)
                put("assets", JsonArray(emptyList()))
            }
            assertEquals(case.name, candidate.tag.takeIf { case.offered }, UpdateChannel.offeredTag(case.installed, response))
        }
    }
}
