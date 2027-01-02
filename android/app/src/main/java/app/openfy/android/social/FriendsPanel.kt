package app.openfy.android.social

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.webkit.ValueCallback
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.foundation.*
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.*
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.compose.currentStateAsState
import app.openfy.android.data.Song
import app.openfy.android.ui.*
import kotlinx.coroutines.*
import kotlinx.serialization.json.*

@Composable
internal fun FriendsSummary(social: SocialState) {
    val colors = OpenfyTheme.colors
    Column(Modifier.fillMaxWidth().clickable { social.open() }.padding(16.dp), verticalArrangement = Arrangement.spacedBy(5.dp)) {
        Text("Amigos", color = colors.text, style = MaterialTheme.typography.titleLarge)
        social.summary.forEach { Text(it, color = colors.textMuted, maxLines = 2, style = MaterialTheme.typography.bodyMedium) }
    }
}

/** Native Friends. Only the temporary forms open a browser, and it ends with them. */
@Composable
internal fun SocialPanel(vm: OpenfyViewModel, social: SocialState, current: Song?, player: PlayerState, library: LibraryState) {
    if (!social.started) return
    val context = LocalContext.current
    val active = LocalLifecycleOwner.current.lifecycle.currentStateAsState().value == Lifecycle.State.RESUMED
    var scanning by rememberSaveable { mutableStateOf(false) }
    val reduced = LocalReducedMotion.current
    FriendsEvents(vm, social, current, player, library)
    LaunchedEffect(active && !scanning, reduced, social) { social.setScreen(active && !scanning, reduced) }
    if (!social.showing) return

    val scope = rememberCoroutineScope()
    val canFind by rememberUpdatedState(active && !scanning)
    val pages = remember(social.visit) { mutableStateListOf<FriendsPage>() }
    val radio = remember(social) {
        SocialBluetooth(context.applicationContext) { value -> if (canFind) social.found("near", value) }
    }
    var nearToken by remember { mutableStateOf("") }
    var asked by remember(social.visit) { mutableStateOf(false) }
    val permit = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) {
        if (nearToken.isNotEmpty()) radio.start(nearToken)
    }
    var document by remember { mutableStateOf<Pair<String, (String?) -> Unit>?>(null) }
    val export = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/json")) { uri ->
        val (text, done) = document ?: return@rememberLauncherForActivityResult
        document = null
        scope.launch {
            val saved = withContext(Dispatchers.IO) {
                runCatching { requireNotNull(context.contentResolver.openOutputStream(requireNotNull(uri), "wt")).use { it.write(text.toByteArray()) } }.isSuccess
            }
            done(if (saved) null else "No se guardó la copia. Tu cuenta se conserva.")
        }
    }
    var picking by rememberSaveable { mutableStateOf("") }
    val choose = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri?.scheme == "content") social.pick("edit", uri, picking == "banner")
        picking = ""
    }
    DisposableEffect(social) {
        social.screen = object : FriendsScreen {
            override fun export(text: String, done: (String?) -> Unit) {
                check(document == null)
                document = text to done
                export.launch("Openfy-biblioteca.json")
            }
            override fun copy(text: String): Boolean {
                val clipboard = context.getSystemService(android.content.ClipboardManager::class.java) ?: return false
                return runCatching { clipboard.setPrimaryClip(android.content.ClipData.newPlainText("Openfy", text)) }.isSuccess
            }
            override fun share(text: String, title: String) {
                val send = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, text).putExtra(Intent.EXTRA_SUBJECT, title)
                context.startActivity(Intent.createChooser(send, title))
            }
            override fun near(token: String) {
                nearToken = if (canFind && SocialWire.bytes(token) != null) token else ""
                if (nearToken.isEmpty()) radio.stop()
                else if (radio.allowed() || asked) radio.start(nearToken)
                else { asked = true; permit.launch(SocialBluetooth.permissions) }
            }
            override fun external(url: String) { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url))) }
            override fun pick(banner: Boolean) {
                if (picking.isNotEmpty()) return
                picking = if (banner) "banner" else "avatar"
                choose.launch(if (banner) arrayOf("image/*", "video/*") else arrayOf("image/*"))
            }
            override fun scan() { if (canFind) { radio.stop(); scanning = true } }
        }
        onDispose { radio.stop(); social.screen = null }
    }
    LaunchedEffect(active) { if (!active) radio.stop() }

    BackHandler { social.back() }
    val view = social.view
    val app = appFriendsColors()
    val theme = view?.profile?.let { social.palette?.second ?: it.theme }
    val profileColors = remember(theme) { FriendsColors.of(theme) }
    val layered = view != null && view.base.isNotEmpty()
    val lower = if (profileColors != null && view?.profilePage == true) profileColors else app
    Box(Modifier.fillMaxSize().testTag("social-panel"), Alignment.CenterEnd) {
        if (view == null) {
            val bounds = if (social.source.isEmpty()) Modifier.widthIn(max = SocialWire.DRAWER_WIDTH.dp) else Modifier
            Box(bounds.fillMaxSize().background(app.bg).blockUnderlyingTouches().safeDrawingPadding(), Alignment.Center) {
                if (social.failed) Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    Text("No se pudo abrir Amigos.", color = app.text)
                    Button(onClick = social::retry) { Text("Reintentar") }
                    TextButton(onClick = social::close) { Text("Cerrar") }
                } else CircularProgressIndicator(color = app.accent)
            }
            return@Box
        }
        // The list of the page under the side panel is not part of the view while the panel is open.
        val under = remember(social.visit) { arrayOf("") }
        if (!layered) under[0] = if (view.form && view.route != "share") view.list else ""
        if (view.page.isNotEmpty()) key(view.page, under[0], social.visit) {
            if (view.profilePage) FriendProfile(social, view, lower, interactive = !view.drawer && view.route != "share")
            else Box(Modifier.fillMaxSize().background(app.bg).blockUnderlyingTouches().safeDrawingPadding().imePadding()) {
                if (view.nativeForm(view.page)) FriendsNativeForm(social, view, view.page, app) else FriendsForm(social, view, view.page, app, null, pages)
            }
        }
        if (view.route == "share") {
            if (view.native) ShareSheet(social, view, lower) else FriendsForm(social, view, "share", lower, theme, pages)
        }
        if (view.drawer) {
            if (layered) Box(Modifier.fillMaxSize().clickable(remember { MutableInteractionSource() }, null, onClick = social::dismiss))
            FriendsDrawer(social, view, if (layered && view.profilePage) lower.drawer() else app, layered && view.profilePage) {
                if (view.native) key(view.route) { FriendsNativeForm(social, view, view.route, if (layered && view.profilePage) lower.drawer() else app) }
                else if (view.form) key(view.route) { FriendsForm(social, view, view.route, app, theme?.takeIf { layered }?.let { FriendsColors.css(it, true) }, pages) }
                else FriendsPeople(social, view, if (layered && view.profilePage) lower.drawer() else app)
            }
        }
    }
    if (scanning) QrScannerOverlay(onScanned = {}, onDismiss = { scanning = false }, onInvitation = { raw ->
        scanning = false
        social.found("scan", raw)
    })
    SystemBarAppearance(!(if (view?.drawer == true && !layered) app else lower).light)
    val dark = OpenfyTheme.isDark
    val activity = androidx.activity.compose.LocalActivity.current as? androidx.activity.ComponentActivity
    DisposableEffect(dark) { onDispose { activity?.applyEdgeToEdgeBars(dark) } }
}

/** The library over the profile, to choose what to share. */
@Composable
private fun ShareSheet(social: SocialState, view: FriendsView, colors: FriendsColors) {
    Box(Modifier.fillMaxSize(), Alignment.BottomCenter) {
        // A sibling: a clickable parent would merge the whole sheet into one element for screen readers.
        Box(Modifier.matchParentSize().background(Color(0x99000000)).clickable(remember { MutableInteractionSource() }, null, onClickLabel = "Cerrar") { social.command("back") })
        Box(Modifier.statusBarsPadding().padding(top = 28.dp).widthIn(max = 640.dp).fillMaxSize()
            .clip(androidx.compose.foundation.shape.RoundedCornerShape(topStart = 24.dp, topEnd = 24.dp)).background(colors.surface)
            .blockUnderlyingTouches().navigationBarsPadding().imePadding().testTag("friends-share")) {
            FriendsNativeForm(social, view, "share", colors)
        }
    }
}

/** Playback and library changes that the session publishes, open or closed. */
@Composable
private fun FriendsEvents(vm: OpenfyViewModel, social: SocialState, current: Song?, player: PlayerState, library: LibraryState) {
    val manual by vm.socialManual.collectAsStateWithLifecycle()
    var lastManual by remember { mutableLongStateOf(manual) }
    LaunchedEffect(social.ready, current?.id, player.playing, player.index, manual) {
        if (!social.ready) return@LaunchedEffect
        delay(125)
        val song = current?.takeIf { it.source == "youtube" }?.let {
            runCatching { SocialWire.song(Json.parseToJsonElement(it.metadata).jsonObject) }.getOrNull()
        }
        social.playback {
            put("playing", player.playing)
            put("position", vm.position.value / 1000.0)
            put("event", player.index.toString())
            put("manual", manual != lastManual)
            if (song != null) put("song", song)
        }
        lastManual = manual
    }
    LaunchedEffect(social.ready, vm) { if (social.ready) vm.socialPlaylistEdits.collect { social.libraryChanged(it) } }
    LaunchedEffect(library.playlists, library.songs, library.savedAlbums) {
        if (social.ready && library.ready) { delay(450); social.libraryChanged() }
    }
}

@Composable
private fun FriendsDrawer(social: SocialState, view: FriendsView, colors: FriendsColors, tinted: Boolean, content: @Composable () -> Unit) {
    val reduced = LocalReducedMotion.current
    val enter = remember(social.visit) { Animatable(if (reduced) 1f else 0f) }
    LaunchedEffect(enter) { enter.animateTo(1f, tween(180)) }
    val shift = with(LocalDensity.current) { 32.dp.toPx() }
    val fill = if (OpenfyTheme.isMinimal || !tinted) SolidColor(if (tinted) colors.bg else colors.surface)
        else Brush.verticalGradient(0f to colors.top, .76f to colors.bg)
    Column(Modifier.graphicsLayer { translationX = (1 - enter.value) * shift; alpha = enter.value }
        .widthIn(max = SocialWire.DRAWER_WIDTH.dp).fillMaxSize().background(fill).testTag("friends-drawer")
        .blockUnderlyingTouches().safeDrawingPadding().imePadding()) {
        if (!view.form || view.native) FriendsHeader(social, view, colors)
        content()
    }
}

/** One form inside its own browser. Leaving the composition destroys it. */
@Composable
private fun FriendsForm(social: SocialState, view: FriendsView, route: String, colors: FriendsColors, profile: Map<String, String>?, pages: MutableList<FriendsPage>) {
    val context: Context = LocalContext.current
    val page = remember { social.openPage(context, view, route) }
    var pending by remember { mutableStateOf<ValueCallback<Array<Uri>>?>(null) }
    val choose = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        pending?.onReceiveValue(uri?.takeIf { it.scheme == "content" }?.let { arrayOf(it) })
        pending = null
    }
    DisposableEffect(page) {
        pages += page
        page.chooseFile = { callback, video ->
            pending?.onReceiveValue(null)
            pending = callback
            choose.launch(if (video) arrayOf("image/*", "video/*") else arrayOf("image/*"))
        }
        onDispose { pending?.onReceiveValue(null); pages -= page }
    }
    val style = OpenfyTheme.style
    val app = OpenfyTheme.colors
    val top = view.route == route
    Box(Modifier.fillMaxSize().then(if (route == "share") Modifier.safeDrawingPadding().imePadding() else Modifier), Alignment.Center) {
        BoxWithConstraints(Modifier.fillMaxSize()) {
            val height = maxHeight.value
            LaunchedEffect(page.ready, colors, style, app, profile, height) {
                if (page.ready) page.send("visibility") {
                    put("target", route); put("visit", page.visit); put("height", height)
                    put("light", if (profile != null) profile["colorScheme"] == "light" else colors.light)
                    put("theme", if (style == OpenfyThemeStyle.Plain) "classic" else style.name.lowercase())
                    if (profile != null) putJsonObject("profile") { profile.forEach { (key, value) -> put(key, value) } }
                    putJsonObject("palette") {
                        put("bg", app.bg.hex()); put("surface", app.surface.hex()); put("raised", app.raised.hex())
                        put("text", app.text.hex()); put("text-muted", app.textMuted.hex())
                        put("accent", app.accent.hex()); put("on-accent", app.onAccent.hex())
                    }
                }
            }
            AndroidView({ page.view }, Modifier.fillMaxSize().testTag("friends-form"), onRelease = { social.closePage(page) })
        }
        if (!page.ready) CircularProgressIndicator(color = colors.accent)
    }
    // The page kept its draft under the side panel. Ask for what changed meanwhile.
    var waited by remember { mutableStateOf(false) }
    LaunchedEffect(top, page.ready) {
        if (!top) waited = true
        else if (waited && page.ready) { waited = false; social.refreshPage(page) }
    }
}

private fun Color.hex() = "#%06x".format(toArgb() and 0xffffff)
