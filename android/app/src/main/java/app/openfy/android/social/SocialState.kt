package app.openfy.android.social

import android.content.Context
import android.graphics.BitmapFactory
import android.net.ConnectivityManager
import android.os.Handler
import android.os.Looper
import android.util.Base64
import androidx.compose.runtime.*
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import app.openfy.android.BuildConfig
import app.openfy.android.data.exportLibrary
import app.openfy.android.data.importLibrary
import app.openfy.android.provider.SocialRuntime
import app.openfy.android.ui.OpenfyViewModel
import app.openfy.android.ui.ProfileClip
import app.openfy.android.ui.SocialWire
import kotlinx.coroutines.*
import kotlinx.serialization.json.*
import java.io.File

/** What only the visible screen can do for a form: system pickers, permissions, the radio and the camera. */
internal interface FriendsScreen {
    /** Answers with an error, or null once the file is written. */
    fun export(text: String, done: (String?) -> Unit)
    fun copy(text: String): Boolean
    fun share(text: String, title: String)
    fun near(token: String)
    fun external(url: String)
    fun scan()
    fun pick(banner: Boolean)
}

/**
 * Owner of the only Friends session. It outlives the panel, so events, privacy and the Home summary keep working with
 * Friends closed and no browser. Everything public runs on the main thread.
 */
internal class SocialState(private val vm: OpenfyViewModel, private val scope: CoroutineScope, testOrigin: String? = null, folder: String = "friends") {
    private val context = vm.app
    private val origin = testOrigin?.takeIf { BuildConfig.DEBUG && it.startsWith("http://127.0.0.1:") }
    private val flags = context.getSharedPreferences("openfy-social-state", Context.MODE_PRIVATE)
    private val store = FriendsStore(File(context.noBackupFilesDir, folder))
    @OptIn(ExperimentalCoroutinesApi::class)
    private val storage = Dispatchers.IO.limitedParallelism(1)
    private val main = Handler(Looper.getMainLooper())
    private val clip = ProfileClip(vm, scope)
    private var engine: SocialRuntime? = null
    private var migration: FriendsPage? = null
    private var deadline: Job? = null
    private val pages = mutableListOf<FriendsPage>()
    private val wanted = mutableSetOf<String>()
    var screen: FriendsScreen? = null

    var started by mutableStateOf(flags.getBoolean("signed", false)); private set
    var signed by mutableStateOf(started); private set
    var showing by mutableStateOf(false); private set
    var source by mutableStateOf(""); private set
    var summary by mutableStateOf<List<String>>(emptyList()); private set
    var ready by mutableStateOf(false); private set
    var failed by mutableStateOf(false); private set
    var view by mutableStateOf<FriendsView?>(null); private set
    var visit by mutableIntStateOf(0); private set
    /** Owner of the profile song that is playing. */
    var singing by mutableStateOf<String?>(null); private set
    /** The profile song could not be heard. */
    var clipFailed by mutableStateOf(false)
    val faces = mutableStateMapOf<String, ImageBitmap>()
    var banner by mutableStateOf<Pair<String, FriendsImage>?>(null); private set
    var palette by mutableStateOf<Pair<String, Map<String, String>>?>(null); private set
    val forms = mutableStateMapOf<String, FriendsFormView>()
    /** Banners that an open form shows, by owner and version. */
    val formBanners = mutableStateMapOf<String, FriendsImage>()
    /** File that the open form is cropping. */
    var picked by mutableStateOf<FriendsMedia?>(null); private set
    private var foreground = false
    private var reduced = false

    fun open(playlist: String = "") {
        visit++
        clearView()
        source = playlist
        started = true
        showing = true
        failed = false
        start()
        sendVisibility()
    }

    fun close() {
        if (!showing) return
        showing = false
        source = ""
        clearView()
        sendVisibility()
        // Without an account there is nothing to keep up to date.
        if (!signed && migration == null) { stop(); started = false }
    }

    fun setScreen(foreground: Boolean, reduced: Boolean) {
        val saver = context.getSystemService(ConnectivityManager::class.java)?.restrictBackgroundStatus ==
            ConnectivityManager.RESTRICT_BACKGROUND_STATUS_ENABLED
        if (this.foreground == foreground && this.reduced == (reduced || saver) && engine != null) return
        this.foreground = foreground
        this.reduced = reduced || saver
        if (!foreground) stopClip()
        start()
        sendVisibility()
    }

    fun retry() { failed = false; stop(); start() }

    /** The account moved to this process, so leaving the screen for good must close its channel. */
    fun release() {
        showing = false
        clearView()
        stop()
        migration?.close()
        migration = null
    }

    private fun clearView() {
        stopClip()
        view = null
        forms.clear()
        formBanners.clear()
        releasePicked()
        faces.clear()
        wanted.clear()
        banner = null
        palette = null
    }

    private fun stop() {
        engine?.close()
        engine = null
        ready = false
    }

    private fun fail() {
        stop()
        migration?.close()
        migration = null
        deadline?.cancel()
        clearView()
        summary = emptyList()
        failed = true
    }

    private fun start() {
        if (!started || engine != null || migration != null || failed) return
        if (!store.imported) {
            if (flags.contains("signed") && origin == null) { migrate(); return }
            store.markImported()
        }
        lateinit var next: SocialRuntime
        next = SocialRuntime({ context.assets.open("social/session.js").bufferedReader().use { it.readText() } }, context.http,
            allowLocal = BuildConfig.DEBUG, receive = { receive(next, it) }, failed = { main.post { if (engine === next) fail() } })
        engine = next
        next.send(buildJsonObject {
            put("action", "init"); put("process", SocialWire.process); put("foreground", foreground); put("reduced", reduced)
            putJsonArray("forms") { NATIVE_FORMS.forEach { add(it) } }
            if (origin != null) put("origin", origin)
        })
        scope.launch { delay(12_000); if (engine === next && !ready) fail() }
    }

    /** Runs once. The former panel kept its records in the browser with a key that only the browser can use. */
    private fun migrate() {
        val page = FriendsPage(context, "", "", 0, receive = { message ->
            val page = this
            when (message.str("action")) {
                "ready" -> send("migrate")
                "import" -> scope.launch {
                    val name = message.str("name")
                    val saved = withContext(storage) {
                        runCatching {
                            require(name == "active-session" || name == "library-owner" || listOf("account:", "unlock:", "pending:").any(name::startsWith))
                            store.access("write", name, message.getValue("value"))
                        }.isSuccess
                    }
                    if (migration === page) if (saved) reply(message.str("id")) else fail()
                }
                "imported" -> {
                    store.markImported()
                    finishMigration()
                    start()
                }
                "migrationError" -> fail()
            }
        }, fail = ::fail)
        migration = page
        deadline = scope.launch { delay(30_000); if (migration === page) fail() }
    }

    private fun finishMigration() {
        deadline?.cancel()
        // The message callback still belongs to this browser. End it after returning.
        migration?.let { old -> main.post { old.close() } }
        migration = null
    }

    private fun post(action: String, fields: JsonObjectBuilder.() -> Unit = {}) {
        engine?.send(buildJsonObject { put("action", action); fields() })
    }

    private fun sendVisibility() {
        if (ready) post("visibility") {
            put("visible", showing); put("visit", visit); put("foreground", foreground); put("value", source); put("reduced", reduced)
        }
    }

    fun command(target: String, value: String = "", kind: String? = null, data: String? = null) = post("command") {
        put("target", target); put("value", value); put("visit", visit)
        if (kind != null) put("kind", kind)
        if (data != null) put("data", data)
    }

    fun input(route: String, key: String, value: JsonElement = JsonNull, seq: Int? = null) = post("input") {
        put("target", route); put("key", key); put("data", value); put("visit", visit)
        if (seq != null) put("seq", seq)
    }

    /** Opens what the system picker returned and lets the form continue. */
    fun pick(route: String, uri: android.net.Uri, banner: Boolean) {
        val at = visit
        scope.launch {
            val result = withContext(Dispatchers.IO) { runCatching { FriendsMedia.open(context, uri, banner) } }
            val media = result.getOrNull()
            if (at != visit || route !in forms) { media?.close(); return@launch }
            releasePicked()
            picked = media
            input(route, "@picked", buildJsonObject {
                if (media != null) put("animated", media.animated) else put("error", mediaError(result.exceptionOrNull()))
            })
        }
    }
    fun savePicked(route: String, crop: FriendsCrop) {
        val media = picked ?: return
        input(route, "@encoding")
        scope.launch {
            val result = withContext(Dispatchers.Default) { runCatching { media.encode(crop) { foreground } } }
            input(route, "@encoded", result.getOrNull() ?: buildJsonObject { put("error", mediaError(result.exceptionOrNull())) })
        }
    }
    fun releasePicked() { picked?.close(); picked = null }
    private fun mediaError(error: Throwable?) = (error as? FriendsMediaException)?.code ?: "open"

    /** What the radio or the camera found for the form that asked. */
    fun found(action: String, value: String) = post(action) { put("value", value); put("visit", visit) }

    fun signOut() = post("signout") { put("owner", view?.me?.id ?: view?.owner) }
    fun playback(fields: JsonObjectBuilder.() -> Unit) = post("playback", fields)
    fun libraryChanged(edited: String? = null) = post("changed") { if (edited != null) put("edited", edited) }

    /** Returns false when Friends should close instead. */
    fun back() {
        val now = view
        val page = now?.takeIf { it.form && !it.native }?.let { form -> pages.lastOrNull { it.route == form.route && it.ready } }
        when {
            page != null -> page.send("back")
            now == null || now.base.isEmpty() && now.route == "friends" -> close()
            else -> command("back")
        }
    }

    /** Dismisses only the side panel when a page is under it. */
    fun dismiss() = if (view?.base.isNullOrEmpty()) close() else command("dismissDrawer")

    fun wantFace(owner: String, id: String, large: Boolean) {
        val key = faceKey(owner, id, large)
        if (key in faces) return
        wanted += key
        wantMedia(owner, id, "avatar")
    }
    fun faceKey(owner: String, id: String, large: Boolean) = owner + "/" + id + if (large) "/large" else ""
    fun wantMedia(owner: String, id: String, kind: String, play: Boolean = false) = post("media") {
        put("owner", owner); put("id", id); put("kind", kind); put("visit", visit); put("expanded", play)
    }
    fun wantPalette(owner: String, id: String, pixels: IntArray) = post("palette") {
        put("owner", owner); put("id", id); put("visit", visit)
        putJsonArray("pixels") { pixels.forEach { add(it shr 16 and 255); add(it shr 8 and 255); add(it and 255); add(255) } }
    }

    fun toggleAnthem(person: Person) = if (singing != null) stopClip() else command("anthem", person.id)
    fun stopClip() { clip.stop(); singing = null }

    private fun receive(from: SocialRuntime, message: JsonObject) {
        // Still on the engine thread. Decoding here keeps large messages away from the interface.
        when (val action = message.str("action")) {
            "record" -> scope.launch(storage) {
                val result = runCatching { store.access(message.str("op"), message.str("name"), message["value"]) }
                from.send(buildJsonObject {
                    put("action", "reply"); put("id", message.str("id"))
                    result.getOrNull()?.let { put("data", it) }
                    if (result.isFailure) put("error", "No se puede abrir el almacenamiento protegido de este dispositivo.")
                })
            }
            "view" -> {
                val next = friendsJson.decodeFromJsonElement<FriendsView>(message)
                main.post { if (from === engine && showing && next.visit == visit) show(next) }
            }
            "form" -> {
                val next = friendsJson.decodeFromJsonElement<FriendsFormView>(message)
                main.post { if (from === engine && showing && next.visit == visit) forms[next.route] = next }
            }
            "media" -> {
                if (message.str("kind") == "avatar") {
                    val face = friendsImage(message)?.parts?.first() ?: return
                    val bytes = runCatching { Base64.decode(face, Base64.DEFAULT) }.getOrNull() ?: return
                    main.post { if (from === engine && current(message)) showFace(message, bytes) }
                } else {
                    val image = friendsImage(message) ?: return
                    main.post {
                        if (from === engine && current(message) && forms.isNotEmpty()) formBanners[message.str("owner") + "/" + message.str("id")] = image
                        val profile = view?.profile
                        if (from === engine && current(message) && profile?.id == message.str("owner") && profile.banner == message.str("id"))
                            banner = profile.id + "/" + profile.banner to image
                    }
                }
            }
            else -> main.post { if (from === engine) handle(action, message) }
        }
    }

    private fun current(message: JsonObject) = showing && (message["visit"] as? JsonPrimitive)?.intOrNull == visit

    private fun showFace(message: JsonObject, bytes: ByteArray) {
        for (large in listOf(false, true)) {
            val key = faceKey(message.str("owner"), message.str("id"), large)
            if (!wanted.remove(key)) continue
            scope.launch {
                val image = withContext(Dispatchers.Default) {
                    BitmapFactory.decodeByteArray(bytes, 0, bytes.size, BitmapFactory.Options().apply { inSampleSize = if (large) 1 else 2 })?.asImageBitmap()
                } ?: return@launch
                if (current(message)) faces[key] = image
            }
        }
    }

    private fun show(next: FriendsView) {
        val profile = next.profile
        if (profile?.id != singing) stopClip()
        if (profile?.id != view?.profile?.id) clipFailed = false
        view = next
        forms.keys.filter { !next.nativeForm(it) }.forEach { forms.remove(it) }
        if (forms.isEmpty() && !next.native && !next.nativeBase) { formBanners.clear(); releasePicked() }
        // A withdrawn person or picture must not stay in memory waiting to be drawn again.
        val visible = buildSet {
            next.me?.let { add(it.id + "/" + it.avatar) }
            next.rows.forEach { add(it.id + "/" + it.avatar) }
            profile?.let { add(it.id + "/" + it.avatar) }
            forms.values.forEach { form ->
                form.nodes.forEach { node ->
                    node.face?.let { add(it.owner + "/" + it.avatar) }
                    if (node.kind == "portrait") add(node.owner + "/" + node.avatar)
                }
            }
        }
        faces.keys.filter { it.removeSuffix("/large") !in visible }.forEach { faces.remove(it) }
        val art = profile?.let { it.id + "/" + it.banner }
        if (banner?.first != art) banner = null
        if (palette?.first != art) palette = null
    }

    private fun handle(action: String, message: JsonObject) {
        when (action) {
            "ready" -> { ready = true; sendVisibility() }
            "failed" -> fail()
            "status" -> {
                signed = message.bool("signed")
                flags.edit().putBoolean("signed", signed).apply()
                summary = if (signed) message["summary"]?.jsonArray.orEmpty().take(4).map { it.jsonPrimitive.content.take(520) } else emptyList()
                if (!signed) screen?.near("")
            }
            "answer", "formState" -> if (current(message)) pages.forEach { page ->
                if (page.visit == visit && (action == "answer" || page.route == message.str("route") && page.list == message.str("list"))) page.send(message)
            }
            "palette" -> if (current(message)) message["theme"]?.jsonObject?.let { theme ->
                val profile = view?.profile
                if (profile?.id == message.str("owner") && profile.banner == message.str("id"))
                    palette = profile.id + "/" + profile.banner to theme.mapValues { it.value.jsonPrimitive.content }
            }
            "anthem" -> if (current(message) && foreground) {
                val owner = message.str("owner")
                val token = SocialWire.newToken()
                if (view?.profile?.id == owner) {
                    singing = owner
                    clipFailed = false
                    clip.play(token, message.str("videoId"), message.getValue("start").jsonPrimitive.int, { _, _ -> }) { failed ->
                        if (singing == owner) { singing = null; clipFailed = failed }
                    }
                }
            }
            "pick" -> if (current(message)) screen?.pick(message.str("kind") == "banner")
            "scrubPreview" -> if (foreground) clip.scrub(message.str("token"), message["start"]?.jsonPrimitive?.intOrNull)
            "stopPreview" -> clip.stop(message.str("token"))
            "searchSongs", "preview" -> engine?.let { answer(it, action, message) }
            "external" -> if (current(message)) message.str("url").takeIf(SocialWire::oauth)?.let { screen?.external(it) }
            // A form that closes stops the radio after its visit has ended.
            "near" -> screen?.near(if (current(message)) message.str("token") else "")
            "scan" -> if (current(message)) screen?.scan()
            "copy", "share", "export" -> engine?.let { ask(it, action, message) }
            "play" -> if (current(message)) scope.launch { runCatching { play(message) } }
            "catalog", "save" -> scope.launch {
                val from = engine ?: return@launch
                val id = message.str("id")
                val result = library(action, message)
                from.send(buildJsonObject {
                    put("action", "reply"); put("id", id)
                    result.getOrNull()?.let { put("data", it) }
                    if (result.isFailure) put("error", LIBRARY_ERROR)
                })
            }
        }
    }

    /** Songs and fragments for the forms that the app draws. */
    private fun answer(from: SocialRuntime, action: String, message: JsonObject) {
        val id = message.str("id")
        fun reply(data: JsonElement? = null, error: String? = null) = from.send(buildJsonObject {
            put("action", "reply"); put("id", id)
            if (data != null) put("data", data)
            if (error != null) put("error", error)
        })
        scope.launch {
            try {
                if (action == "searchSongs") { reply(searchSongs(message)); return@launch }
                require(foreground && showing)
                val token = message.str("token")
                singing = null
                clip.play(token, message.str("videoId"), message.getValue("start").jsonPrimitive.int, { cue, elapsed ->
                    post("previewProgress") { put("id", id); put("token", token); put("start", cue); put("elapsed", elapsed) }
                }) { failed -> reply(error = if (failed) "No se pudo escuchar el fragmento." else null) }
            } catch (error: CancellationException) { throw error } catch (_: Exception) { reply(error = "No se pudo completar la operación.") }
        }
    }

    /** What a form asks of the visible screen and waits for. */
    private fun ask(from: SocialRuntime, action: String, message: JsonObject) {
        fun reply(error: String? = null) = from.send(buildJsonObject {
            put("action", "reply"); put("id", message.str("id"))
            if (error != null) put("error", error)
        })
        scope.launch {
            try {
                val shown = checkNotNull(screen).also { check(current(message) && foreground) }
                when (action) {
                    "copy" -> check(shown.copy(message.str("text")))
                    "share" -> shown.share(message.str("text"), message.str("title"))
                    else -> { shown.export(withContext(Dispatchers.Default) { backup(message) }, ::reply); return@launch }
                }
                reply()
            } catch (error: CancellationException) { throw error } catch (_: Exception) { reply("No se pudo completar la operación.") }
        }
    }

    private suspend fun library(action: String, message: JsonObject): Result<JsonObject?> = try {
        Result.success(withContext(Dispatchers.IO) {
            if (action == "catalog") SocialWire.catalog(Json.parseToJsonElement(vm.app.repository.exportLibrary()).jsonObject)
            else { vm.app.repository.importLibrary(backup(message)); null }
        })
    } catch (error: CancellationException) { throw error } catch (error: Exception) { Result.failure(error) }

    private fun backup(message: JsonObject) = buildJsonObject {
        put("version", 1)
        put("library", SocialWire.catalog(message.getValue("library").jsonObject))
    }.toString()

    private fun play(message: JsonObject) {
        clip.stop(restore = false)
        singing = null
        val rows = message.getValue("songs").jsonArray
        val index = message.getValue("start").jsonPrimitive.int
        require(index in rows.indices && rows.size <= 5000)
        val songs = rows.map { OpenfyViewModel.remoteSong(requireNotNull(SocialWire.song(it.jsonObject))) }
        vm.play(songs[index], songs)
    }

    /** Opens the browser of one form. The caller must [closePage] it. */
    fun openPage(context: Context, view: FriendsView, route: String): FriendsPage =
        FriendsPage(context, route, if (view.route == route) view.list else "", visit, receive = ::receiveForm, fail = ::fail).also { pages += it }
    fun closePage(page: FriendsPage) {
        pages -= page
        if (pages.isEmpty()) { stopClip(); screen?.near("") }
        page.close()
    }
    /** Brings a form that waited under the side panel up to date. */
    fun refreshPage(page: FriendsPage) = post("formReady") { put("target", page.route); put("visit", visit) }

    private fun receiveForm(page: FriendsPage, message: JsonObject) {
        val action = message.str("action")
        if (action == "ready" || !current(message) || message.str("target") != view?.route || page.route != view?.route) return
        val id = message.str("id")
        when (action) {
            "call", "formReady", "watch" -> engine?.send(message)
            "navigate" -> command(message.str("command"), message.str("value"))
            "close" -> dismiss()
            "near" -> screen?.near(message.str("token"))
            "scan" -> screen?.scan()
            "external" -> message.str("url").takeIf(SocialWire::oauth)?.let { screen?.external(it) }
            "scrubPreview" -> if (foreground) clip.scrub(message.str("token"), message["start"]?.jsonPrimitive?.intOrNull)
            "stopPreview" -> clip.stop(message.str("token"))
            "catalog", "save", "export", "searchSongs", "preview", "play" -> {
                if (action != "play" && SocialWire.bytes(id) == null) return
                scope.launch {
                    try {
                        when (action) {
                            "catalog", "save" -> page.reply(id, library(action, message).getOrThrow())
                            "export" -> checkNotNull(screen).export(withContext(Dispatchers.Default) { backup(message) }) { page.reply(id, error = it) }
                            "play" -> play(message)
                            "searchSongs" -> page.reply(id, searchSongs(message))
                            "preview" -> {
                                require(foreground)
                                val token = message.str("token")
                                singing = null
                                clip.play(token, message.str("videoId"), message.getValue("start").jsonPrimitive.int, { cue, elapsed ->
                                    page.send("previewProgress") { put("id", id); put("token", token); put("start", cue); put("elapsed", elapsed) }
                                }) { page.reply(id, error = if (it) "No se pudo escuchar el fragmento." else null) }
                            }
                        }
                    } catch (error: CancellationException) { throw error } catch (_: Exception) {
                        if (id.isNotEmpty()) page.reply(id, error = LIBRARY_ERROR)
                    }
                }
            }
        }
    }

    private suspend fun searchSongs(message: JsonObject): JsonObject {
        val query = message.str("query")
        val cursor = message.str("cursor")
        require(query.length in 2..120 && cursor.length <= 8192)
        val result = vm.app.provider.call("search", buildJsonObject {
            put("query", query); put("kind", "songs")
            if (cursor.isNotBlank()) put("cursor", cursor)
        })
        return buildJsonObject {
            put("songs", JsonArray(result["songs"]?.jsonArray.orEmpty().mapNotNull { SocialWire.song(it.jsonObject) }))
            result["nextCursor"]?.let { put("nextCursor", it) }
        }
    }

    private companion object {
        /** Forms that Compose draws. The rest still open a temporary page. */
        val NATIVE_FORMS = listOf("auth", "edit", "privacy", "account", "backup", "moderation", "near", "playlist", "collection", "share")
        const val LIBRARY_ERROR = "No se pudo leer o guardar la biblioteca en este teléfono."
    }
}
