package app.openfy.android.smoke

import app.openfy.android.provider.SocialRuntime
import kotlinx.serialization.json.*
import okhttp3.OkHttpClient
import java.io.File
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap

/** The exact Android session bundle against the loopback test service, with an in-memory store. */
fun main(args: Array<String>) {
    // OkHttp keeps idle threads for a minute.
    val result = runCatching { checkSession(args) }.onFailure { it.printStackTrace() }
    kotlin.system.exitProcess(if (result.isSuccess) 0 else 1)
}

private fun checkSession(args: Array<String>) {
    val script = File(args[0]).readText()
    val origin = args[1].also { require(it.startsWith("http://127.0.0.1:")) }
    val stored = ConcurrentHashMap<String, JsonElement>()
    val seen = ConcurrentHashMap<String, JsonObject>()
    val lock = Object()
    var broken = false
    lateinit var engine: SocialRuntime
    fun send(action: String, fields: JsonObjectBuilder.() -> Unit = {}) = engine.send(buildJsonObject { put("action", action); fields() })
    engine = SocialRuntime({ script }, OkHttpClient(), allowLocal = true, receive = { m ->
        val action = m.getValue("action").jsonPrimitive.content
        if (action == "record") {
            val name = m.getValue("name").jsonPrimitive.content
            when (m.getValue("op").jsonPrimitive.content) {
                "write" -> stored[name] = m.getValue("value")
                "delete" -> stored.remove(name)
                "purge" -> stored.keys.removeIf { it.startsWith(name) }
            }
            send("reply") { put("id", m.getValue("id")); stored[name]?.let { put("data", it) } }
        } else if (action == "catalog") send("reply") { put("id", m.getValue("id")); putJsonObject("data") {} }
        synchronized(lock) { seen[action] = m; lock.notifyAll() }
    }, failed = { synchronized(lock) { broken = true; lock.notifyAll() } })
    fun await(what: String, action: String, test: (JsonObject) -> Boolean): JsonObject = synchronized(lock) {
        val end = System.nanoTime() + 15_000_000_000
        while (true) {
            check(!broken) { "El motor no arrancó: $what" }
            seen[action]?.takeIf(test)?.let { return it }
            val left = (end - System.nanoTime()) / 1_000_000
            check(left > 0) { "Sin respuesta: $what (ruta ${seen["view"]?.get("route")}, error ${seen["view"]?.get("error")})" }
            lock.wait(left)
        }
        @Suppress("UNREACHABLE_CODE") error("")
    }
    fun JsonObject.text(name: String) = (this[name] as? JsonPrimitive)?.contentOrNull
    fun command(target: String, value: String = "") = send("command") { put("target", target); put("value", value); put("visit", 1) }
    fun view(route: String, test: (JsonObject) -> Boolean = { true }) = await(route, "view") { it.text("route") == route && test(it) }
    fun rpc(route: String, method: String, vararg list: JsonElement): JsonObject {
        val id = UUID.randomUUID().toString()
        send("call") { put("method", method); put("args", JsonArray(list.toList())); put("target", route); put("id", id); put("visit", 1) }
        return await(method, "answer") { it.text("id") == id }.also { check(it["error"] == null) { "$method: ${it.text("error")}" } }
    }
    val started = System.nanoTime()
    send("init") { put("origin", origin); put("process", UUID.randomUUID().toString().replace("-", "")); put("foreground", true); put("reduced", false); putJsonArray("forms") { add("auth") } }
    await("inicio", "ready") { true }
    val readyMs = (System.nanoTime() - started) / 1_000_000
    send("visibility") { put("visible", true); put("visit", 1); put("foreground", true) }
    view("friends")
    command("auth")
    view("auth")
    val handle = "android_" + UUID.randomUUID().toString().take(8)
    fun form(key: String) = await("formulario $key", "form") { m -> m.getValue("nodes").jsonArray.any { it.jsonObject.text("key") == key } }
    fun input(key: String, value: JsonElement = JsonNull, seq: Int? = null) = send("input") {
        put("target", "auth"); put("key", key); put("data", value); put("visit", 1); if (seq != null) put("seq", seq)
    }
    form("switch")
    input("switch")
    form("terms")
    input("email", JsonPrimitive("$handle@example.test"), 1)
    input("password", JsonPrimitive("Solo-para-pruebas"), 1)
    input("handle", JsonPrimitive(handle), 1)
    input("name", JsonPrimitive(handle), 1)
    input("visibility", JsonPrimitive("public"))
    input("submit")
    view("auth") { it.text("error") == "Lee y acepta las normas para crear tu perfil." }
    input("terms", JsonPrimitive(true))
    input("submit")
    val status = await("sesión", "status") { it["signed"]?.jsonPrimitive?.booleanOrNull == true }
    check(status.getValue("signed").jsonPrimitive.boolean)
    // The form itself leads to the new profile.
    view("mine")
    val login = stored.getValue("active-session").jsonObject.getValue("login").jsonObject
    command("account")
    view("account")
    val devices = rpc("account", "request", JsonPrimitive("devices"))
    check(devices.getValue("data").toString().contains("Android")) { "El dispositivo no se identifica como Android" }
    command("mine")
    val mine = view("mine") { it["profile"] is JsonObject }
    check(mine.getValue("profile").jsonObject.text("handle") == handle)
    check(mine.getValue("me").jsonObject.text("id") == login.text("owner"))
    check(!mine.toString().contains(login.text("session")!!)) { "La vista contiene la credencial" }
    send("palette") { put("owner", login.text("owner")); put("id", "x"); put("visit", 1); put("pixels", JsonArray(List(1024) { JsonPrimitive(if (it % 4 == 3) 255 else 90) })) }
    check(await("paleta", "palette") { true }.getValue("theme").jsonObject.containsKey("--of-top"))
    command("friends")
    view("friends") { it.text("base") == "mine" }
    command("dismissDrawer")
    view("mine")
    command("back")
    view("friends")
    command("private")
    await("privada", "status") { it["private"]?.jsonPrimitive?.booleanOrNull == true }
    send("visibility") { put("visible", true); put("visit", 1); put("foreground", false) }
    Thread.sleep(300)
    send("visibility") { put("visible", true); put("visit", 1); put("foreground", true) }
    view("friends") { it["lost"]?.jsonPrimitive?.booleanOrNull == false && (it["minutes"]?.jsonPrimitive?.intOrNull ?: 0) > 0 }
    send("signout") { put("owner", login.text("owner")) }
    await("cierre", "status") { it["signed"]?.jsonPrimitive?.booleanOrNull == false }
    for (i in 0 until 50) if (stored.containsKey("active-session")) Thread.sleep(50)
    check(!stored.containsKey("active-session")) { "La sesión sigue guardada" }
    engine.close()
    println("Sesión de Android correcta: motor listo en $readyMs ms, acceso nativo, perfil, paleta, panel, sesión privada, segundo plano y cierre")
}
