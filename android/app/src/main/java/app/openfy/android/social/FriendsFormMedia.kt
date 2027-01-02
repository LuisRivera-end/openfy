package app.openfy.android.social

import android.graphics.BitmapFactory
import android.util.Base64
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.*
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.*
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import app.openfy.android.ui.*
import coil3.compose.AsyncImage
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.*
import kotlin.math.roundToInt

/** A step over the form. The session closes it, because a change may still be on its way. */
@Composable
internal fun FormDialog(social: SocialState, route: String, form: FriendsFormView, sheet: FormSheet) {
    val colors = appFriendsColors()
    Dialog({ if (!sheet.locked) social.command("back") }, DialogProperties(usePlatformDefaultWidth = false)) {
        Column(Modifier.padding(16.dp).widthIn(max = 520.dp).fillMaxWidth().clip(friendsShape(24.dp)).background(OpenfyTheme.colors.glassSolid)
            .imePadding().testTag("form-sheet-" + sheet.key)) {
            Row(Modifier.fillMaxWidth().padding(20.dp, 12.dp, 8.dp, 4.dp), verticalAlignment = Alignment.CenterVertically) {
                FriendsText(sheet.title, colors.text, 20, Modifier.weight(1f).semantics { heading() }, bold = true)
                if (!sheet.locked) FriendsIcon(Icons.Default.Close, "Cerrar", colors, flat = true) { social.input(route, "@dismiss") }
            }
            key(sheet.key) {
                Column(Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState()).padding(20.dp, 4.dp, 20.dp, 20.dp), Arrangement.spacedBy(10.dp)) {
                    val inner = form.copy(nodes = sheet.nodes)
                    sheet.nodes.forEach { node -> key(node.key) { FormControl(social, route, node, inner, colors) } }
                }
            }
        }
    }
}

@Composable
internal fun FormPortrait(social: SocialState, route: String, node: FormNode, modifier: Modifier) {
    val base = node.color?.let(FriendsColors::parse) ?: Color(0xff30343b)
    @Composable fun Cover(shape: Modifier) = Box(shape.fillMaxWidth().aspectRatio(3f).clip(friendsShape(16.dp))
        .background(Brush.linearGradient(listOf(base, Color(0xff11171f))))) {
        node.banner?.let { id ->
            val image = social.formBanners[node.owner + "/" + id]
            LaunchedEffect(node.owner, id, image == null) { if (image == null) social.wantMedia(node.owner, id, "banner", play = true) }
            if (image != null) Frames(image)
        }
    }
    when (node.only) {
        "banner" -> Cover(modifier)
        "avatar" -> Box(modifier.fillMaxWidth(), Alignment.Center) { FriendFace(social, node.owner, node.name, node.avatar, node.color, 240.dp) }
        else -> Box(modifier.fillMaxWidth()) {
            Cover(Modifier.padding(bottom = 40.dp).clickable(!node.disabled, "Cambiar banner", Role.Button) { social.input(route, node.key, JsonPrimitive("banner")) })
            Camera("Cambiar banner", Modifier.align(Alignment.TopEnd).padding(8.dp), !node.disabled, 40.dp) { social.input(route, node.key, JsonPrimitive("banner")) }
            Box(Modifier.align(Alignment.BottomStart).padding(start = 14.dp)) {
                FriendFace(social, node.owner, node.name, node.avatar, node.color, 92.dp,
                    Modifier.clickable(!node.disabled, "Cambiar foto de perfil", Role.Button) { social.input(route, node.key, JsonPrimitive("avatar")) })
                Camera("Cambiar foto de perfil", Modifier.align(Alignment.BottomEnd).offset(8.dp, 6.dp), !node.disabled, 34.dp) { social.input(route, node.key, JsonPrimitive("avatar")) }
            }
        }
    }
}

@Composable
private fun Camera(label: String, modifier: Modifier, enabled: Boolean, size: Dp, run: () -> Unit) {
    Box(modifier.minimumInteractiveComponentSize().size(size).clip(CircleShape).background(Color(0xc80e1016)).border(1.dp, Color(0x33ffffff), CircleShape)
        .clickable(enabled, role = Role.Button, onClick = run).semantics { contentDescription = label }, Alignment.Center) {
        Icon(Icons.Default.PhotoCamera, null, Modifier.size(18.dp), tint = Color.White)
    }
}

@Composable
private fun Frames(image: FriendsImage) {
    val still = LocalReducedMotion.current || image.still
    val frame by produceState<ImageBitmap?>(null, image, still) {
        var index = 0
        do {
            val next = withContext(Dispatchers.Default) {
                runCatching { Base64.decode(image.parts[index], Base64.DEFAULT).let { BitmapFactory.decodeByteArray(it, 0, it.size) }?.asImageBitmap() }.getOrNull()
            } ?: return@produceState
            value = next
            index = (index + 1) % image.parts.size
            delay((1000 / image.fps).toLong())
        } while (isActive && !still && image.parts.size > 1)
    }
    frame?.let { Image(it, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop) }
}

@Composable
internal fun FormRow(social: SocialState, route: String, node: FormNode, colors: FriendsColors, modifier: Modifier) {
    val base = modifier.fillMaxWidth().heightIn(min = 52.dp).clip(friendsShape(12.dp))
    Row(if (node.fixed) base else base.clickable(!node.disabled, role = Role.Button) { social.input(route, node.key) }.graphicsLayer { alpha = if (node.disabled) .45f else 1f },
        Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
        val face = node.face
        if (face != null) FriendFace(social, face.owner, face.name, face.avatar, face.color, 44.dp)
        else Box(Modifier.size(44.dp).clip(friendsShape(8.dp)).background(colors.lift), Alignment.Center) {
            formIcon(node.icon)?.let { Icon(it, null, Modifier.size(20.dp), tint = colors.muted) }
            var attempt by remember(node.art) { mutableIntStateOf(0) }
            node.art.getOrNull(attempt)?.takeIf { it.startsWith("https://") }?.let {
                AsyncImage(it, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop, onError = { attempt++ })
            }
        }
        Column(Modifier.weight(1f)) {
            FriendsText(node.label, colors.text, 15, bold = true, lines = 2)
            node.detail?.takeIf { it.isNotEmpty() }?.let { FriendsText(it, colors.muted, 13, lines = 1) }
        }
        (if (node.end == "next") Icons.AutoMirrored.Filled.KeyboardArrowRight else formIcon(node.end))?.let { Icon(it, null, Modifier.size(20.dp), tint = colors.muted) }
        node.actions.forEach { item ->
            IconButton({ social.input(route, item.key) }, Modifier.testTag("form-" + item.key), !item.disabled,
                colors = IconButtonDefaults.iconButtonColors(contentColor = colors.text, disabledContentColor = colors.muted.copy(alpha = .4f))) {
                formIcon(item.icon)?.let { Icon(it, item.label, Modifier.size(20.dp)) }
            }
        }
    }
}

@Composable
internal fun FormActions(social: SocialState, route: String, node: FormNode, colors: FriendsColors, modifier: Modifier) {
    FlowRow(modifier.fillMaxWidth(), Arrangement.spacedBy(8.dp), Arrangement.spacedBy(8.dp)) {
        node.items.forEach { item ->
            val primary = item.tone == "primary"
            FriendsButton(item.label, colors, Modifier.testTag("form-" + item.key), formIcon(item.icon), primary, !item.disabled,
                ink = if (item.tone == "danger") colors.danger else if (primary) colors.onAccent else colors.text) { social.input(route, item.key) }
        }
    }
}

/** A code to keep or copy by hand. */
@Composable
internal fun FormCode(node: FormNode, colors: FriendsColors, modifier: Modifier) {
    SelectionContainer(modifier.fillMaxWidth().clip(friendsShape(12.dp)).background(colors.lift).padding(14.dp).semantics { contentDescription = node.label + ": " + node.text }) {
        Text(node.text, color = colors.text, fontFamily = FontFamily.Monospace, fontSize = 14.sp, lineHeight = 21.sp)
    }
}

/** Always dark on white, with its quiet zone, so any camera reads it in any theme. */
@Composable
internal fun FormQr(node: FormNode, modifier: Modifier) {
    if (node.size !in 21..177 || node.bits.length != node.size * node.size) return
    Box(modifier.fillMaxWidth(), Alignment.Center) {
        Canvas(Modifier.size(232.dp).clip(friendsShape(14.dp)).background(Color.White).semantics { contentDescription = node.label; role = Role.Image }) {
            val cell = size.width / (node.size + 8)
            for (y in 0 until node.size) for (x in 0 until node.size) if (node.bits[y * node.size + x] == '1')
                drawRect(Color.Black, Offset((x + 4) * cell, (y + 4) * cell), Size(cell + .6f, cell + .6f))
        }
    }
}

@Composable
internal fun FormCover(node: FormNode, colors: FriendsColors, modifier: Modifier) {
    Row(modifier.fillMaxWidth(), Arrangement.spacedBy(16.dp), Alignment.CenterVertically) {
        Box(Modifier.size(104.dp).clip(friendsShape(14.dp)).background(colors.lift), Alignment.Center) {
            Icon(Icons.Default.MusicNote, null, Modifier.size(34.dp), tint = colors.muted)
            var attempt by remember(node.art) { mutableIntStateOf(0) }
            node.art.getOrNull(attempt)?.takeIf { it.startsWith("https://") }?.let {
                AsyncImage(it, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop, onError = { attempt++ })
            }
        }
        Column(Modifier.weight(1f), Arrangement.spacedBy(4.dp)) {
            FriendsText(node.text, colors.accent, 13, bold = true)
            FriendsText(node.detail.orEmpty(), colors.muted, 14)
        }
    }
}

@Composable
private fun sliderColors(colors: FriendsColors) = SliderDefaults.colors(thumbColor = colors.accent, activeTrackColor = colors.accent, inactiveTrackColor = colors.muted.copy(alpha = .32f))

@Composable
internal fun FormSlider(social: SocialState, route: String, node: FormNode, colors: FriendsColors, modifier: Modifier) {
    val remote = node.value?.doubleOrNull ?: node.min
    var value by remember { mutableDoubleStateOf(remote) }
    var held by remember { mutableStateOf(false) }
    LaunchedEffect(remote, held) { if (!held) value = remote }
    Column(modifier.fillMaxWidth()) {
        FriendsText(node.label, colors.text, 15)
        Slider(value.toFloat(), { next ->
            held = true
            val step = node.min + ((next - node.min) / node.step).roundToInt() * node.step
            if (step != value) { value = step; social.input(route, node.key, JsonPrimitive(step)) }
        }, Modifier.semantics { contentDescription = node.label }, !node.disabled, node.min.toFloat()..(node.max ?: 100.0).toFloat(),
            onValueChangeFinished = { held = false }, colors = sliderColors(colors))
    }
}

@Composable
internal fun FormColor(social: SocialState, route: String, node: FormNode, colors: FriendsColors, modifier: Modifier) {
    var open by remember { mutableStateOf(false) }
    val value = node.value?.content ?: "#30343b"
    val shown = FriendsColors.parse(value) ?: Color.Gray
    Column(modifier.fillMaxWidth()) {
        Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).clip(friendsShape(10.dp)).clickable(!node.disabled, role = Role.Button) { open = !open }
            .semantics { stateDescription = value }, verticalAlignment = Alignment.CenterVertically) {
            FriendsText(node.label, colors.text, 15, Modifier.weight(1f))
            Box(Modifier.size(30.dp).clip(CircleShape).background(shown).border(1.dp, colors.hair, CircleShape))
        }
        if (open) {
            // Kept apart from the answer: grey and black have no hue to read back.
            val hsv = remember { mutableStateListOf<Float>().apply { addAll(FloatArray(3).also { android.graphics.Color.colorToHSV(shown.toArgb(), it) }.toList()) } }
            @Composable fun channel(label: String, index: Int, max: Float) {
                FriendsText(label, colors.muted, 13)
                Slider(hsv[index], { hsv[index] = it
                    social.input(route, node.key, JsonPrimitive("#%06x".format(android.graphics.Color.HSVToColor(hsv.toFloatArray()) and 0xffffff)))
                }, Modifier.semantics { contentDescription = label }, valueRange = 0f..max, colors = sliderColors(colors))
            }
            channel("Tono", 0, 360f); channel("Saturación", 1, 1f); channel("Brillo", 2, 1f)
        }
    }
}

/** A window of thirty seconds over the song. Dragging moves only its start. */
@Composable
internal fun FormClip(social: SocialState, route: String, node: FormNode, colors: FriendsColors, modifier: Modifier) {
    val remote = node.value?.doubleOrNull ?: 0.0
    val max = node.max ?: 0.0
    var value by remember { mutableDoubleStateOf(remote) }
    var held by remember { mutableStateOf(false) }
    LaunchedEffect(remote, held) { if (!held) value = remote }
    fun send(start: Double, hold: Boolean) { social.input(route, node.key, buildJsonObject { put("start", start); put("held", hold) }) }
    val sending by rememberUpdatedState(::send)
    val part = (node.length / node.duration.coerceAtLeast(1.0)).coerceIn(0.0, 1.0).toFloat()
    val round = if (OpenfyTheme.isMinimal) 4.dp else 12.dp
    Column(modifier.fillMaxWidth(), Arrangement.spacedBy(8.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            FriendsText(node.shown, colors.text, 16, Modifier.weight(1f), bold = true)
            FriendsText(node.elapsed?.let { time(value + it) } ?: (time(node.length) + " de " + time(node.duration)), colors.muted, 13)
        }
        Box(Modifier.fillMaxWidth().height(52.dp).clip(friendsShape(12.dp)).background(colors.lift)
            .then(if (node.disabled) Modifier else Modifier.pointerInput(max, part) {
                val span = size.width * (1 - part)
                if (span <= 0) return@pointerInput
                detectTapGestures { at -> value = ((at.x - size.width * part / 2) / span * max).coerceIn(0.0, max).roundToInt().toDouble(); sending(value, false) }
            }.pointerInput(max, part) {
                val span = size.width * (1 - part)
                if (span <= 0) return@pointerInput
                var exact = 0.0
                fun end() { held = false; sending(value, false) }
                detectHorizontalDragGestures({ held = true; exact = value; sending(value, true) }, ::end, ::end) { change, by ->
                    change.consume()
                    exact = (exact + by / span * max).coerceIn(0.0, max)
                    val next = exact.roundToInt().toDouble()
                    if (next != value) { value = next; sending(value, true) }
                }
            })
            .semantics {
                contentDescription = node.label
                stateDescription = node.shown
                progressBarRangeInfo = ProgressBarRangeInfo(value.toFloat(), 0f..max.toFloat().coerceAtLeast(.01f))
                if (node.disabled) disabled() else setProgress { value = it.toDouble().coerceIn(0.0, max).roundToInt().toDouble(); sending(value, false); true }
            }.drawBehind {
                val wide = size.width * part
                val start = Offset((size.width - wide) * (if (max > 0) value / max else 0.0).toFloat(), 0f)
                val corner = CornerRadius(round.toPx())
                drawRoundRect(colors.accent, start, Size(wide, size.height), corner)
                node.elapsed?.let { drawRoundRect(Color.White.copy(alpha = .4f), start, Size(wide * (it / node.length.coerceAtLeast(1.0)).toFloat().coerceIn(0f, 1f), size.height), corner) }
            })
    }
}

private fun time(seconds: Double) = "%d:%02d".format(seconds.toInt() / 60, seconds.toInt() % 60)

@Composable
internal fun FormCrop(social: SocialState, route: String, node: FormNode, colors: FriendsColors, modifier: Modifier) {
    val media = social.picked ?: return
    val banner = node.media == "banner"
    val reduced = LocalReducedMotion.current
    var crop by remember(media) { mutableStateOf(FriendsCrop()) }
    var playing by remember(media) { mutableStateOf(banner && media.animated && !reduced) }
    val image by produceState(media.still.asImageBitmap(), media, playing) {
        if (!playing) return@produceState
        var at = 0.0
        while (isActive) {
            value = withContext(Dispatchers.IO) { runCatching { media.frame(at).asImageBitmap() }.getOrNull() } ?: return@produceState
            delay(100)
            at = if (at + .1 >= media.length) 0.0 else at + .1
        }
    }
    val locked by rememberUpdatedState(node.disabled)
    Column(modifier.fillMaxWidth(), Arrangement.spacedBy(10.dp), Alignment.CenterHorizontally) {
        BoxWithConstraints((if (banner) Modifier.fillMaxWidth().aspectRatio(3f) else Modifier.widthIn(max = 300.dp).fillMaxWidth().aspectRatio(1f))
            .clip(if (banner) friendsShape(12.dp) else CircleShape).background(Color.Black).testTag("form-crop-area")) {
            val wide = constraints.maxWidth.toDouble()
            val tall = constraints.maxHeight.toDouble()
            fun move(zoom: Double, from: Pair<Double, Double> = wide / 2 to tall / 2, to: Pair<Double, Double> = from): Boolean {
                if (locked) return false
                crop = crop.move(media.width, media.height, wide, tall, zoom, from, to)
                return true
            }
            Canvas(Modifier.fillMaxSize().pointerInput(media) {
                detectTransformGestures { center, pan, zoom, _ ->
                    move(crop.zoom * zoom, (center.x - pan.x).toDouble() to (center.y - pan.y).toDouble(), center.x.toDouble() to center.y.toDouble())
                }
            }.semantics {
                contentDescription = "Área de recorte"
                customActions = listOf("Mover arriba" to (0.0 to -24.0), "Mover abajo" to (0.0 to 24.0), "Mover a la izquierda" to (-24.0 to 0.0), "Mover a la derecha" to (24.0 to 0.0))
                    .map { (label, by) -> CustomAccessibilityAction(label) { move(crop.zoom, 0.0 to 0.0, by) } }
            }) {
                val box = crop.place(media.width, media.height, size.width.toDouble(), size.height.toDouble())
                drawImage(image, dstOffset = IntOffset(box.x.roundToInt(), box.y.roundToInt()), dstSize = IntSize(box.width.roundToInt(), box.height.roundToInt()),
                    filterQuality = FilterQuality.Medium)
            }
        }
        Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) {
            // The ratio of the view is all that matters here.
            val (wide, tall) = if (banner) 300.0 to 100.0 else 100.0 to 100.0
            Slider(crop.zoom.toFloat(), { crop = crop.move(media.width, media.height, wide, tall, it.toDouble(), wide / 2 to tall / 2) },
                Modifier.weight(1f).semantics { contentDescription = "Acercamiento" }, !node.disabled, 1f..FriendsCrop.MAX_ZOOM.toFloat(), colors = sliderColors(colors))
            FriendsText("${(crop.zoom * 100).roundToInt()}%", colors.muted, 13)
            if (banner && media.animated) FriendsIcon(if (playing) Icons.Default.Pause else Icons.Default.PlayArrow,
                if (playing) "Pausar vista previa" else "Reproducir vista previa", colors) { playing = !playing }
        }
        FriendsText("Arrastra para mover. Usa dos dedos o el control para acercar.", colors.muted, 13)
        FriendsButton(node.label, colors, Modifier.fillMaxWidth().testTag("form-crop-save"), Icons.Default.Check, primary = true, enabled = !node.disabled) { playing = false; social.savePicked(route, crop) }
        FriendsLink("Restablecer", colors.text) { if (!node.disabled) crop = FriendsCrop() }
    }
}
