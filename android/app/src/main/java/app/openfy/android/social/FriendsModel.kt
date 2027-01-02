package app.openfy.android.social

import app.openfy.android.ui.SocialWire
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.*

/** Public presentation of Friends. It never holds credentials or the catalog. Mirrors `view` in social/windows/session.ts. */
@Serializable
internal data class FriendsView(
    val route: String, val base: String = "", val visit: Int, val query: String = "", val searched: Boolean = false, val list: String = "",
    val form: Boolean = false, val native: Boolean = false, val nativeBase: Boolean = false, val me: Me? = null, val signed: Boolean = false, val returning: Boolean = false, val owner: String? = null,
    val lost: Boolean = false, val error: String = "", val notice: String = "", val pending: Boolean = false, val locked: Boolean = false,
    val sync: Boolean = false, val minutes: Int = 0, val paused: Boolean = false, val incoming: Int = 0, val moderator: Boolean = false,
    val cached: Boolean = false, val rows: List<Person> = emptyList(), val profile: Person? = null,
) {
    val drawer get() = route in DRAWER
    /** The page under the side panel, or the page itself. The playlist picker floats over the own profile. */
    val page get() = when { base.isNotEmpty() -> base; drawer -> ""; route == "share" -> "mine"; else -> route }
    fun nativeForm(name: String) = if (name == route) native else name == base && nativeBase
    val profilePage get() = page == "mine" || page == "profile"

    companion object { val DRAWER = setOf("friends", "followers", "following", "incoming", "search", "near", "auth") }
}

@Serializable internal data class Me(val id: String, val name: String, val avatar: String? = null, val color: String? = null)
@Serializable internal data class Relation(val self: Boolean = false, val follower: Boolean = false, val follows: Boolean = false,
    val requested: Boolean = false, val approved: Boolean = false, val friend: Boolean = false)
@Serializable internal data class Mood(val color: String = "#30343b", val effect: String = "still", val speed: Double = 1.0, val intensity: Double = 65.0)
@Serializable internal data class Tune(val videoId: String, val title: String, val artists: List<String> = emptyList(),
    val artwork: String? = null, val duration: Double? = null) {
    val caption get() = title + if (artists.isEmpty()) "" else " · " + artists.joinToString(", ")
}
@Serializable internal data class SharedList(val id: String, val name: String, val count: Int = 0, val link: String = "", val firstVideo: String? = null)
@Serializable internal data class Person(
    val id: String, val name: String, val handle: String, val visibility: String = "public", val avatar: String? = null, val online: Boolean = false,
    val rel: Relation = Relation(), val now: Tune? = null, val last: Tune? = null, val color: String? = null, val banner: String? = null,
    val frames: Int = 0, val mood: Mood? = null, val bio: String? = null, val anthem: Tune? = null, val start: Int = 0,
    val followerCount: Int = 0, val followingCount: Int = 0, val link: String = "", val theme: Map<String, String>? = null,
    val lists: List<SharedList>? = null,
) {
    val private get() = visibility == "private"
    val status get() = now?.caption ?: last?.let { "Última escucha · " + it.title } ?: if (online) "En línea" else "@$handle"
    val followLabel get() = when {
        rel.requested -> "Cancelar solicitud"
        rel.follower -> "Dejar de seguir"
        private -> "Solicitar seguimiento"
        else -> "Seguir"
    }
    val followCommand get() = if (rel.follower || rel.requested) "unfollow" else "follow"
}

/** One form that the shared session describes and Compose draws. Mirrors social/native/forms/model.ts. */
@Serializable internal data class FriendsFormView(val route: String, val visit: Int, val title: String, val back: String, val busy: Boolean = false, val nodes: List<FormNode> = emptyList(), val sheet: FormSheet? = null)
@Serializable internal data class FormSheet(val key: String, val title: String, val locked: Boolean = false, val nodes: List<FormNode> = emptyList())
@Serializable internal data class FormOption(val value: String, val label: String, val icon: String? = null)
@Serializable internal data class FormFace(val owner: String, val name: String, val avatar: String? = null, val color: String? = null)
@Serializable internal data class FormAction(val key: String, val label: String, val icon: String? = null, val tone: String? = null, val disabled: Boolean = false)
@Serializable internal data class FormNode(
    val kind: String, val key: String, val label: String = "", val text: String = "", val style: String = "body", val tone: String = "outline",
    val icon: String? = null, val disabled: Boolean = false, val live: Boolean = false, val submit: Boolean = false, val value: JsonPrimitive? = null,
    val seq: Int = 0, val input: String = "text", val placeholder: String? = null, val max: Double? = null, val complete: String? = null,
    val options: List<FormOption> = emptyList(), val segmented: Boolean = false,
    val owner: String = "", val name: String = "", val avatar: String? = null, val banner: String? = null, val color: String? = null, val only: String? = null,
    val media: String = "", val detail: String? = null, val art: List<String> = emptyList(), val end: String? = null, val fixed: Boolean = false,
    val face: FormFace? = null, val actions: List<FormAction> = emptyList(), val items: List<FormAction> = emptyList(), val size: Int = 0, val bits: String = "",
    val min: Double = 0.0, val step: Double = 1.0, val length: Double = 0.0, val duration: Double = 0.0, val elapsed: Double? = null, val shown: String = "",
)

internal class FriendsImage(val parts: List<String>, val fps: Double, val still: Boolean)

internal val friendsJson = Json { ignoreUnknownKeys = true; coerceInputValues = true; explicitNulls = false }

internal fun friendsImage(message: JsonObject): FriendsImage? {
    val parts = message["parts"]?.jsonArray.orEmpty().take(60).map { it.jsonPrimitive.content }
    if (parts.isEmpty() || parts.sumOf { it.length } > 1_500_000) return null
    return FriendsImage(parts, (message["fps"]?.jsonPrimitive?.doubleOrNull ?: 1.0).coerceIn(1.0, 10.0),
        message["still"]?.jsonPrimitive?.booleanOrNull == true)
}

/** Seconds of the profile song that play, like `clipLength` in social/shared/anthem.ts. */
internal fun clipLength(song: Tune) = minOf(song.duration?.takeIf { it > 0 } ?: SocialWire.CLIP_SECONDS.toDouble(), SocialWire.CLIP_SECONDS.toDouble())
    .let { if (it % 1.0 == 0.0) it.toInt().toString() else it.toString() }

internal fun sharedCover(song: Tune) = song.artwork?.takeIf(SocialWire::cover) ?: videoCover(song.videoId)
internal fun videoCover(video: String?) = video?.takeIf(SocialWire::validVideo)?.let { "https://i.ytimg.com/vi/$it/hqdefault.jpg" }
