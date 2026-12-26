package app.openfy.android

import app.openfy.android.updates.UpdateChannel
import app.openfy.android.updates.AndroidRelease
import app.openfy.android.updates.selectAndroidUpdate
import java.security.MessageDigest
import kotlinx.coroutines.runBlocking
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

    @Test fun githubAssetsAndChannels() = runBlocking {
        val hash = "a".repeat(64)
        val apk = AndroidRelease(1, "app.openfy.android", "1.0.0", 201, 29, listOf("arm64-v8a"),
            "Openfy-1.0.0-201-release.apk", 128, hash, hash)
        val raw = Json.encodeToString(AndroidRelease.serializer(), apk).encodeToByteArray()
        val digest = AndroidRelease.hex(MessageDigest.getInstance("SHA-256").digest(raw))
        val tag = "v1.0.0-build.201"
        val root = "https://github.com/${AndroidRelease.REPOSITORY}/releases/download/$tag/"
        fun asset(name: String, size: Long, sha: String) = buildJsonObject {
            put("name", name)
            put("size", size)
            put("browser_download_url", root + name)
            put("digest", "sha256:$sha")
        }
        suspend fun check(channel: String, preview: Boolean, sha: String = digest, version: String = "1.0.0"): AndroidRelease? {
            val releases = buildJsonArray {
                addJsonObject {
                    put("tag_name", tag)
                    put("draft", false)
                    put("prerelease", preview)
                    putJsonArray("assets") {
                        add(asset(AndroidRelease.DESCRIPTOR, raw.size.toLong(), sha))
                        add(asset(apk.file, apk.bytes, hash))
                    }
                }
            }
            val installed = UpdateChannel.Installed(version, 200, channel)
            return selectAndroidUpdate(releases, installed, 29, apk.abis, hash) { url, _ ->
                assertEquals(root + AndroidRelease.DESCRIPTOR, url)
                raw
            }?.first
        }
        assertEquals(null, check("stable", true))
        assertEquals(apk, check("beta", true))
        assertEquals(apk, check("beta", false))
        for (version in listOf("0.9.0", "0.19.5", "1.0.0")) {
            assertEquals(apk, check("stable", false, version = version))
            assertEquals(null, check("stable", true, version = version))
        }
        assertEquals(null, check("beta", true, "0".repeat(64)))
    }
}
