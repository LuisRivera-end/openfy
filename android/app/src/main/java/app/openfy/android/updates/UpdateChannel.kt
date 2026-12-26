package app.openfy.android.updates

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.*

object UpdateChannel {
    @Serializable data class Installed(val version: String, val build: Long, val channel: String = "stable")
    @Serializable data class Candidate(val tag: String, val draft: Boolean, val prerelease: Boolean)

    private val version = Regex("""[0-9]{1,9}\.[0-9]{1,9}\.[0-9]{1,9}""")
    private val tag = Regex("""v($version)-build\.([0-9]{1,15})""")

    fun compare(left: String, right: String): Int {
        val a = left.split('.')
        val b = right.split('.')
        for (i in 0..2) {
            val order = a[i].toInt().compareTo(b[i].toInt())
            if (order != 0) return order
        }
        return 0
    }

    fun offers(installed: Installed, candidate: Candidate): Boolean {
        if (candidate.draft || (candidate.prerelease && installed.channel != "beta")) return false
        if (!version.matches(installed.version)) return false
        val (next, build) = tag.matchEntire(candidate.tag)?.destructured ?: return false
        val order = compare(next, installed.version)
        return order > 0 || (order == 0 && build.toLong() > installed.build)
    }

    fun offeredTag(installed: Installed, release: JsonObject): String? {
        val candidate = Candidate(
            (release["tag_name"] as? JsonPrimitive)?.contentOrNull ?: return null,
            (release["draft"] as? JsonPrimitive)?.booleanOrNull ?: return null,
            (release["prerelease"] as? JsonPrimitive)?.booleanOrNull ?: return null
        )
        return candidate.tag.takeIf { offers(installed, candidate) }
    }
}
