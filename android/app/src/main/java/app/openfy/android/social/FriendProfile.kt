package app.openfy.android.social

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.util.Base64
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.*
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.*
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.currentStateAsState
import app.openfy.android.ui.*
import coil3.compose.AsyncImage
import kotlinx.coroutines.*
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sqrt

/** Own or visited profile. It stays composed under the side panel, so its scroll and pause state survive. */
@Composable
internal fun FriendProfile(social: SocialState, view: FriendsView, colors: FriendsColors, interactive: Boolean) {
    val scrolls = remember { mutableMapOf<String, ScrollState>() }
    val person = view.profile
    val base = Modifier.fillMaxSize().background(Brush.verticalGradient(0f to colors.top, .76f to colors.bg)).blockUnderlyingTouches()
    val modifier = if (interactive) base else base.clearAndSetSemantics { }
    if (person == null) {
        // The session withdraws everything shared while access is unconfirmed.
        Column(modifier.safeDrawingPadding().padding(18.dp)) {
            FriendsIcon(Icons.AutoMirrored.Filled.ArrowBack, "Volver", colors, onClick = social::back)
            Spacer(Modifier.height(16.dp))
            FriendsNotices(view, colors, social)
            if (!view.lost) CircularProgressIndicator(Modifier.align(Alignment.CenterHorizontally).padding(24.dp), color = colors.accent)
        }
        return
    }
    val scroll = scrolls.getOrPut(person.id) { ScrollState(0) }
    var menu by remember(person.id) { mutableStateOf(false) }
    var leaving by remember { mutableStateOf(false) }
    var share by remember(person.id) { mutableStateOf(false) }
    var report by remember(person.id) { mutableStateOf<String?>(null) }
    BoxWithConstraints(modifier.testTag("friend-profile")) {
        val density = LocalDensity.current
        val status = WindowInsets.safeDrawing.asPaddingValues()
        val inset = status.calculateTopPadding()
        val bannerHeight = (maxWidth / 3).coerceIn(208.dp, 560.dp)
        val pad = (maxWidth * .03f).coerceIn(14.dp, 36.dp)
        val narrow = maxWidth <= 580.dp
        val face = if (narrow) 86.dp else (maxWidth * .12f).coerceIn(86.dp, 130.dp)
        val overlap = if (narrow) 26.dp else 48.dp
        val nameEnd = with(density) { (bannerHeight + 48.dp - inset - 60.dp).toPx() }
        val compact by remember(scroll, nameEnd) { derivedStateOf { scroll.value > nameEnd } }
        Column(Modifier.fillMaxSize().verticalScroll(scroll)) {
            // Off screen it does not animate.
            val seen by remember(scroll, bannerHeight) { derivedStateOf { scroll.value < with(density) { bannerHeight.toPx() } } }
            Banner(social, person, Modifier.fillMaxWidth().height(bannerHeight), seen, pad)
            Column(Modifier.fillMaxWidth().padding(start = pad, end = pad, bottom = status.calculateBottomPadding() + 40.dp)) {
                Identity(social, view, person, colors, face, overlap, { share = true }, menu, { menu = it }, { report = it })
                Spacer(Modifier.height(12.dp))
                FriendsNotices(view, colors, social)
                if (!person.bio.isNullOrBlank()) FriendsText(person.bio, colors.text, 16, Modifier.padding(top = 8.dp, bottom = 12.dp))
                if (person.anthem != null && person.rel.approved) Anthem(social, person, person.anthem, colors, !view.lost)
                Metrics(person, colors)
                if (person.rel.self) Options(social, view, colors)
                if (!person.rel.approved) Column(Modifier.fillMaxWidth().padding(24.dp), Arrangement.spacedBy(10.dp), Alignment.CenterHorizontally) {
                    Icon(Icons.Default.Lock, null, tint = colors.muted)
                    FriendsText("Esta cuenta es privada", colors.text, 20, bold = true)
                    FriendsText("Solicita seguirla para ver la música que comparte con sus seguidores.", colors.muted, 15, align = androidx.compose.ui.text.style.TextAlign.Center)
                } else Music(social, person, colors)
                if (person.rel.self) Box(Modifier.padding(top = 20.dp)) {
                    FriendsButton("Cerrar sesión", colors, icon = Icons.Outlined.Logout, ink = colors.danger) { leaving = true }
                }
            }
        }
        Row(Modifier.fillMaxWidth().background(if (compact) colors.top else Color.Transparent)
            .padding(start = pad, end = pad, top = inset).heightIn(min = 60.dp), Arrangement.spacedBy(4.dp), Alignment.CenterVertically) {
            FriendsIcon(Icons.AutoMirrored.Filled.ArrowBack, "Volver", colors, onClick = social::back)
            if (compact && person.anthem != null && person.rel.approved) {
                val on = social.singing == person.id
                FriendsIcon(if (on) Icons.Default.Stop else Icons.Default.PlayArrow, if (on) "Detener fragmento" else "Reproducir canción", colors) { social.toggleAnthem(person) }
            }
            if (compact) FriendsText(person.name, colors.text, 17, Modifier.weight(1f).padding(start = 6.dp), bold = true, lines = 1)
            else Spacer(Modifier.weight(1f))
            if (!compact || !narrow) {
                FriendsIcon(Icons.Default.Search, "Buscar personas", colors) { social.command("search") }
                if (view.signed || view.returning) FriendsIcon(Icons.Default.Sensors, "Conectar cerca", colors) { social.command("near") }
                MeButton(social, view, colors)
            }
        }
    }
    if (share) ShareDialog("Compartir perfil", person.name, person.link, "este perfil") { share = false }
    if (leaving) SignOutDialog(social) { leaving = false }
    report?.let { kind -> if (kind == "block") BlockDialog(social, person) { report = null } else ReportDialog(social, person, kind) { report = null } }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun Identity(social: SocialState, view: FriendsView, person: Person, colors: FriendsColors, face: Dp, overlap: Dp,
    share: () -> Unit, menu: Boolean, setMenu: (Boolean) -> Unit, report: (String) -> Unit) {
    Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(12.dp)) {
        Box(Modifier.layoutUp(overlap + 5.dp).clip(CircleShape).background(colors.top).padding(5.dp)) {
            FriendFace(social, person.id, person.name, person.avatar, person.color, face)
        }
        Column(Modifier.weight(1f).padding(top = 6.dp)) {
            FriendsText(person.name, colors.text, if (face > 90.dp) 32 else 24, Modifier.semantics { heading() }.testTag("friend-name"), bold = true, lines = 2)
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                FriendsText("@" + person.handle, colors.muted, 15, Modifier.weight(1f, false), lines = 1)
                if (person.private) Icon(Icons.Default.Lock, "Perfil privado", Modifier.size(14.dp), tint = colors.muted)
            }
        }
    }
    FlowRow(Modifier.fillMaxWidth().padding(top = 8.dp), Arrangement.spacedBy(8.dp), Arrangement.spacedBy(4.dp)) {
        if (person.rel.self) FriendsButton("Editar perfil", colors, icon = Icons.Outlined.Edit) { social.command("edit") }
        else FriendsButton(person.followLabel, colors, primary = !person.rel.follower && !person.rel.requested) { social.command(person.followCommand, person.id) }
        if (view.page == "profile") FriendsIcon(Icons.Default.Refresh, "Actualizar perfil", colors, size = 40.dp) { social.command("profile", person.id) }
        FriendsButton("Compartir perfil", colors, icon = Icons.Outlined.Share, onClick = share)
        if (!person.rel.self) Box {
            FriendsIcon(Icons.Default.MoreHoriz, "Opciones de perfil", colors, size = 40.dp) { setMenu(true) }
            DropdownMenu(menu, { setMenu(false) }, containerColor = OpenfyTheme.colors.glassSolid) {
                @Composable fun entry(label: String, run: () -> Unit) = DropdownMenuItem({ Text(label, color = OpenfyTheme.colors.text) }, { setMenu(false); run() })
                if (person.rel.follows) entry("Retirar seguidor") { social.command("remove", person.id) }
                entry("Denunciar perfil") { report("profile") }
                if (person.avatar != null) entry("Denunciar foto") { report("avatar") }
                if (person.banner != null) entry("Denunciar banner") { report("banner") }
                if (view.signed) entry("Bloquear") { report("block") }
            }
        }
    }
}

/** Draws higher without leaving the gap below that an offset would. */
private fun Modifier.layoutUp(amount: Dp) = layout { measurable, constraints ->
    val item = measurable.measure(constraints)
    val up = amount.roundToPx()
    layout(item.width, (item.height - up).coerceAtLeast(0)) { item.place(0, -up) }
}

@Composable
private fun Anthem(social: SocialState, person: Person, song: Tune, colors: FriendsColors, enabled: Boolean) {
    val playing = social.singing == person.id
    val shape = friendsShape(14.dp)
    Row(Modifier.padding(vertical = 8.dp).widthIn(min = 280.dp, max = 450.dp).width(IntrinsicSize.Max).clip(shape).background(colors.lift).border(1.dp, colors.hair, shape)
        .clickable(enabled, role = Role.Button) { social.toggleAnthem(person) }
        .semantics(mergeDescendants = true) { contentDescription = (if (playing) "Detener fragmento: " else "Reproducir canción de perfil: ") + song.title }
        .padding(7.dp, 7.dp, 12.dp, 7.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
        Sleeve(sharedCover(song), 42.dp, colors)
        Column(Modifier.weight(1f)) {
            FriendsText(song.title, colors.text, 15, bold = true, lines = 1)
            FriendsText((song.artists.joinToString(", ").ifEmpty { null }?.plus(" · ") ?: "") + clipLength(song) + " s", colors.muted, 13, lines = 1)
        }
        Box(Modifier.size(32.dp).clip(CircleShape).background(colors.text), Alignment.Center) {
            Icon(if (playing) Icons.Default.Stop else Icons.Default.PlayArrow, null, Modifier.size(18.dp), tint = colors.bg)
        }
    }
}

@Composable
private fun Sleeve(url: String?, size: Dp, colors: FriendsColors) {
    Box(Modifier.size(size).clip(friendsShape(8.dp)).background(colors.lift), Alignment.Center) {
        Icon(Icons.Default.MusicNote, null, Modifier.size(18.dp), tint = colors.muted)
        if (url != null) AsyncImage(url, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun Metrics(person: Person, colors: FriendsColors) {
    FlowRow(Modifier.padding(top = 10.dp, bottom = 16.dp), Arrangement.spacedBy(14.dp), Arrangement.spacedBy(6.dp)) {
        @Composable fun count(value: Int, label: String) = Row(Modifier.semantics(mergeDescendants = true) { }, Arrangement.spacedBy(4.dp)) {
            FriendsText(value.toString(), colors.text, 14, bold = true); FriendsText(label, colors.muted, 14)
        }
        count(person.followerCount, if (person.followerCount == 1) "seguidor" else "seguidores")
        count(person.followingCount, "siguiendo")
        if (person.rel.friend) FriendsText("Amigos", colors.accent, 14, bold = true)
        if (person.online) FriendsText("En línea", colors.accent, 14, bold = true)
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun Options(social: SocialState, view: FriendsView, colors: FriendsColors) {
    FlowRow(Modifier.fillMaxWidth(), Arrangement.spacedBy(8.dp), Arrangement.spacedBy(4.dp)) {
        FriendsButton("Privacidad", colors, icon = Icons.Outlined.VerifiedUser) { social.command("privacy") }
        FriendsButton("Biblioteca privada", colors, icon = Icons.Outlined.Cloud) { social.command("backup") }
        FriendsButton("Cuenta", colors, icon = Icons.Outlined.Settings) { social.command("account") }
        if (view.moderator) FriendsButton("Revisar denuncias", colors, icon = Icons.Outlined.Flag) { social.command("moderation") }
    }
    Spacer(Modifier.padding(top = 16.dp, bottom = 8.dp).fillMaxWidth().height(1.dp).background(colors.hair))
}

@Composable
private fun Music(social: SocialState, person: Person, colors: FriendsColors) {
    @Composable fun listen(song: Tune, label: String, icon: ImageVector, target: String) =
        Row(Modifier.fillMaxWidth().clip(friendsShape(10.dp)).clickable(role = Role.Button) { social.command(target, person.id) }.heightIn(min = 62.dp).padding(vertical = 7.dp),
            Arrangement.spacedBy(14.dp), Alignment.CenterVertically) {
            Icon(icon, null, Modifier.size(22.dp), tint = colors.text)
            Column(Modifier.weight(1f)) {
                FriendsText(label, colors.muted, 13)
                FriendsText(song.caption, colors.text, 15, bold = true, lines = 1)
            }
            Icon(Icons.Default.PlayArrow, null, tint = colors.text)
        }
    person.now?.let { listen(it, "Escuchando ahora", Icons.Default.GraphicEq, "now") }
    person.last?.takeIf { it.videoId != person.now?.videoId }?.let { listen(it, "Última canción escuchada", Icons.Default.Headphones, "last") }
    Row(Modifier.fillMaxWidth().heightIn(min = 56.dp), verticalAlignment = Alignment.CenterVertically) {
        FriendsText("Playlists compartidas", colors.text, 19, Modifier.weight(1f).semantics { heading() }, bold = true)
        if (person.rel.self) FriendsLink("Compartir playlist", colors.accent) { social.command("share") }
    }
    if (person.lists.isNullOrEmpty()) FriendsText("Todavía no hay playlists para mostrar.", colors.muted, 14)
    person.lists?.forEach { list ->
        key(list.id) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Row(Modifier.weight(1f).clip(friendsShape(10.dp)).clickable(role = Role.Button) { social.command("playlist", list.id) }.padding(vertical = 8.dp),
                    Arrangement.spacedBy(14.dp), Alignment.CenterVertically) {
                    Sleeve(videoCover(list.firstVideo), 44.dp, colors)
                    Column(Modifier.weight(1f)) {
                        FriendsText(list.name, colors.text, 15, bold = true, lines = 1)
                        FriendsText("${list.count} ${if (list.count == 1) "canción" else "canciones"}", colors.muted, 13)
                    }
                    Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null, tint = colors.muted)
                }
                CopyLink(list, colors)
            }
            Spacer(Modifier.fillMaxWidth().height(1.dp).background(colors.hair))
        }
    }
}

@Composable
private fun CopyLink(list: SharedList, colors: FriendsColors) {
    val context = LocalContext.current
    var copied by remember { mutableIntStateOf(0) }
    var manual by remember { mutableStateOf(false) }
    LaunchedEffect(copied) { if (copied > 0) { delay(2600); copied = 0 } }
    Column(horizontalAlignment = Alignment.CenterHorizontally) {
        FriendsIcon(if (copied > 0) Icons.Default.Check else Icons.Default.Link, "Copiar enlace de " + list.name, colors, flat = true) {
            if (copyLink(context, list.link)) copied++ else manual = true
        }
        if (copied > 0) FriendsText("Copiado", colors.text, 11, Modifier.semantics { liveRegion = LiveRegionMode.Polite })
    }
    if (manual) ShareDialog("Compartir playlist", list.name, list.link, "esta playlist") { manual = false }
}

private fun copyLink(context: Context, link: String) = runCatching {
    context.getSystemService(ClipboardManager::class.java).setPrimaryClip(ClipData.newPlainText("Openfy", link))
}.isSuccess

@Composable
private fun ShareDialog(title: String, name: String, link: String, what: String, dismiss: () -> Unit) {
    val context = LocalContext.current
    var copied by remember { mutableStateOf(false) }
    FriendsDialog(title, dismiss, if (copied) "Enlace copiado" else "Copiar enlace", cancel = "Cerrar", onConfirm = { copied = copyLink(context, link) }) {
        Text(name, color = OpenfyTheme.colors.text)
        SelectionContainer { Text(link, color = OpenfyTheme.colors.text, style = MaterialTheme.typography.bodySmall) }
        Text("El enlace respeta los permisos de $what. También puedes pegarlo en la búsqueda de Amigos.")
        TextButton({
            val send = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, link).putExtra(Intent.EXTRA_TITLE, name)
            runCatching { context.startActivity(Intent.createChooser(send, null)) }.onSuccess { dismiss() }
        }) { Text("Compartir con…") }
    }
}

@Composable
private fun ReportDialog(social: SocialState, person: Person, kind: String, dismiss: () -> Unit) {
    var reason by remember { mutableStateOf("") }
    FriendsDialog("Denunciar contenido", dismiss, "Enviar denuncia", enabled = reason.trim().length >= 3,
        onConfirm = { dismiss(); social.command("report", person.id, kind, reason.trim()) }) {
        OutlinedTextField(reason, { reason = it.take(400) }, Modifier.fillMaxWidth(), label = { Text("¿Qué ocurre?") }, minLines = 4,
            placeholder = { Text("Describe el problema sin incluir tus datos personales.") })
    }
}

@Composable
private fun BlockDialog(social: SocialState, person: Person, dismiss: () -> Unit) =
    FriendsDialog("Bloquear a @" + person.handle, dismiss, "Confirmar bloqueo", danger = true, onConfirm = { dismiss(); social.command("block", person.id) }) {
        Text("Ambos dejarán de verse con estas cuentas. Se eliminarán los seguimientos y las solicitudes. Lo publicado para invitados seguirá visible sin sesión.")
    }

/** Uploaded photo or clip, or the generated effect of the chosen colour. Same proportions and timings as Portrait.vue. */
@Composable
private fun Banner(social: SocialState, person: Person, modifier: Modifier, seen: Boolean, pad: Dp) {
    val context = LocalContext.current
    val active = LocalLifecycleOwner.current.lifecycle.currentStateAsState().value == Lifecycle.State.RESUMED
    val reduced = LocalReducedMotion.current
    val saver = remember { context.getSystemService(android.net.ConnectivityManager::class.java)?.restrictBackgroundStatus ==
        android.net.ConnectivityManager.RESTRICT_BACKGROUND_STATUS_ENABLED }
    val id = person.banner
    var playing by remember(person.id, id, reduced) { mutableStateOf(!reduced && !saver) }
    val art = social.banner?.takeIf { id != null && it.first == person.id + "/" + id }?.second
    LaunchedEffect(person.id, id, art == null, active) { if (id != null && art == null && active) social.wantMedia(person.id, id, "banner", playing) }
    LaunchedEffect(art) { if (art?.still == true) playing = false }
    val mood = person.mood ?: Mood()
    val color = FriendsColors.parse(mood.color) ?: Color(0xff30343b)
    val moves = if (id != null) maxOf(person.frames, art?.parts?.size ?: 0) > 1 else mood.effect != "still"
    Box(modifier.clip(RectangleShape).background(color).background(Brush.linearGradient(.06f to Color(0xff0b1825), .9f to Color.Transparent))) {
        if (id == null) GeneratedBanner(mood, color, playing && seen && active)
        else if (art != null) Frames(art, playing && seen && active) { pixels -> social.wantPalette(person.id, id, pixels) }
        Spacer(Modifier.matchParentSize().background(Brush.verticalGradient(0f to Color(0x8808090d), .42f to Color.Transparent, .65f to Color.Transparent, 1f to Color(0x3008090d))))
        if (moves) Box(Modifier.align(Alignment.BottomStart).padding(start = pad, bottom = 30.dp).size(48.dp).clip(CircleShape)
            .clickable(role = Role.Button) {
                playing = !playing
                if (playing && art?.still == true && id != null) social.wantMedia(person.id, id, "banner", true)
            }.semantics { contentDescription = if (playing) "Pausar animación" else "Reproducir animación" }, Alignment.Center) {
            Box(Modifier.size(34.dp).clip(CircleShape).background(Color(0x88000000)), Alignment.Center) {
                Icon(if (playing) Icons.Default.Pause else Icons.Default.PlayArrow, null, Modifier.size(17.dp), tint = Color.White)
            }
        }
    }
}

/** Keeps the frames compressed and decodes one at a time into three reused bitmaps. */
@Composable
private fun Frames(art: FriendsImage, playing: Boolean, sample: (IntArray) -> Unit) {
    var shown by remember(art) { mutableStateOf<ImageBitmap?>(null) }
    val frames = remember(art) { FrameDecoder(art.parts) }
    val send by rememberUpdatedState(sample)
    LaunchedEffect(frames) {
        val first = withContext(Dispatchers.Default) { frames.next()?.let { it to palettePixels(it) } } ?: return@LaunchedEffect
        shown = first.first.asImageBitmap()
        send(first.second)
    }
    LaunchedEffect(frames, playing, shown != null) {
        if (!playing || art.parts.size < 2 || shown == null) return@LaunchedEffect
        while (true) {
            delay((1000 / art.fps).toLong())
            withContext(Dispatchers.Default) { frames.next() }?.let { shown = it.asImageBitmap() }
        }
    }
    shown?.let { Image(it, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop) }
}

private class FrameDecoder(private val parts: List<String>) {
    private val pool = arrayOfNulls<Bitmap>(3)
    private var index = 0
    private var slot = 0
    @Synchronized fun next(): Bitmap? = runCatching {
        val bytes = Base64.decode(parts[index], Base64.DEFAULT)
        index = (index + 1) % parts.size
        fun decode(reuse: Bitmap?) = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, BitmapFactory.Options().apply { inMutable = true; inBitmap = reuse })
        val image = try { decode(pool[slot]) } catch (_: IllegalArgumentException) { decode(null) }
        pool[slot] = image
        slot = (slot + 1) % pool.size
        image
    }.getOrNull()
}

private fun palettePixels(image: Bitmap): IntArray {
    val small = Bitmap.createScaledBitmap(image, 16, 16, true)
    return IntArray(256).also { small.getPixels(it, 0, 16, 0, 0, 16, 16) }
}

@Composable
private fun GeneratedBanner(mood: Mood, color: Color, playing: Boolean) {
    val intensity = (mood.intensity / 100).toFloat().coerceIn(0f, 1f)
    val clock = remember { mutableFloatStateOf(0f) }
    val moves = playing && mood.effect != "still"
    LaunchedEffect(moves, mood.speed) {
        var last = 0L
        while (moves) MotionFrames.await { now ->
            if (last != 0L) clock.floatValue += (now - last) / 1_000_000_000f
            last = now
        }
    }
    // CSS alternates with ease-in-out. A cosine has the same ends and nearly the same curve.
    val phase = { (1 - cos(clock.floatValue / (5 / mood.speed.coerceAtLeast(.1)).toFloat() * PI.toFloat())) / 2 }
    fun mix(from: Float, to: Float) = from + (to - from) * phase()
    val effect = mood.effect
    // The light reaches past its box. An offscreen layer would cut it with a straight edge.
    Canvas(Modifier.fillMaxSize().graphicsLayer {
        compositingStrategy = CompositingStrategy.ModulateAlpha
        when (effect) {
            "aurora" -> { scaleX = mix(1.2f, 1.35f); scaleY = scaleX; rotationZ = mix(-18f, 15f)
                translationX = size.width * 1.7f * mix(-.24f, .13f); translationY = size.height * 1.7f * mix(.06f, -.09f); alpha = intensity }
            "pulse" -> { scaleX = mix(.61f, 1.22f); scaleY = scaleX; alpha = mix(intensity * .24f, intensity) }
            else -> alpha = intensity
        }
    }) {
        val area = Size(size.width * 1.7f, size.height * 1.7f)
        val origin = Offset(-size.width * .35f, -size.height * .35f)
        glow(origin, area, .42f, .94f, Color(0xaae4ccb4), .39f)
        glow(origin, area, .65f, .48f, color, .53f)
    }
    Canvas(Modifier.fillMaxSize().graphicsLayer {
        compositingStrategy = CompositingStrategy.ModulateAlpha
        when (effect) {
            "waves" -> { scaleX = mix(1.22f, 1.26f); scaleY = scaleX; rotationZ = mix(-22f, 23f); alpha = .25f + intensity * .75f }
            "drift" -> { scaleX = mix(1.12f, 1.1f); scaleY = scaleX; translationX = size.width * mix(-.29f, .05f) * scaleX; alpha = .25f + intensity * .75f }
        }
    }) {
        val scale = maxOf(size.width / 800, size.height / 250)
        translate((size.width - 800 * scale) / 2, (size.height - 250 * scale) / 2) {
            scale(scale, scale, Offset.Zero) { translate(580f, 140f) { rotate(-24f, Offset.Zero) {
                for (i in 1..19) {
                    val rx = 55f + i * 14; val ry = 43f + i * 6
                    drawOval(Color(0x55ffffff), Offset(i * 3 - rx, -ry), Size(rx * 2, ry * 2), style = Stroke(1.2f))
                }
            } } }
        }
    }
}

/** CSS `radial-gradient(ellipse at x y, colour, transparent stop)`, which reaches the farthest corner. */
private fun DrawScope.glow(origin: Offset, area: Size, x: Float, y: Float, color: Color, stop: Float) {
    val rx = maxOf(x, 1 - x) * area.width * sqrt(2f) * stop
    val ry = maxOf(y, 1 - y) * area.height * sqrt(2f) * stop
    val center = Offset(origin.x + x * area.width, origin.y + y * area.height)
    withTransform({ translate(center.x, center.y); scale(1f, ry / rx, Offset.Zero) }) {
        drawCircle(Brush.radialGradient(listOf(color, color.copy(alpha = 0f)), Offset.Zero, rx), rx, Offset.Zero)
    }
}
