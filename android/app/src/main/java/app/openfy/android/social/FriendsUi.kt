package app.openfy.android.social

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.*
import app.openfy.android.ui.*

/** Colours of one Friends surface: the app theme, or the palette of the visible profile. */
@Immutable
internal data class FriendsColors(
    val bg: Color, val top: Color, val surface: Color, val lift: Color, val text: Color, val muted: Color,
    val hair: Color, val accent: Color, val onAccent: Color, val light: Boolean,
) {
    val danger get() = if (light) Color(0xffb4232a) else Color(0xffff807e)
    /** The side panel borrows the profile colours. Its accent is the text so that it reads over any banner. */
    fun drawer() = copy(surface = top, accent = text, onAccent = bg)

    companion object {
        fun parse(value: String): Color? {
            val hex = value.removePrefix("#").let { if (it.length == 3) it.map { c -> "$c$c" }.joinToString("") else it }
            val number = hex.toLongOrNull(16) ?: return null
            return when (hex.length) {
                6 -> Color(0xff000000 or number)
                // CSS keeps the alpha at the end.
                8 -> Color((number and 0xff shl 24) or (number shr 8))
                else -> null
            }
        }
        fun of(theme: Map<String, String>?): FriendsColors? {
            fun color(name: String) = theme?.get(name)?.let(::parse)
            return FriendsColors(color("--of-bg") ?: return null, color("--of-top") ?: return null, color("--of-surface") ?: return null,
                color("--of-lift") ?: return null, color("--text") ?: return null, color("--of-muted") ?: return null,
                color("--of-hair") ?: return null, color("--of-accent") ?: return null, color("--of-ink") ?: return null,
                theme?.get("colorScheme") == "light")
        }
        /** Same variables for a form page that opens over these colours. */
        fun css(theme: Map<String, String>, drawer: Boolean) = if (!drawer) theme else theme + mapOf(
            "--of-surface" to theme.getValue("--of-top"), "--of-drawer-end" to theme.getValue("--of-bg"),
            "--of-accent" to theme.getValue("--text"), "--of-ink" to theme.getValue("--of-bg"))
    }
}

@Composable internal fun appFriendsColors(): FriendsColors = with(OpenfyTheme.colors) {
    FriendsColors(bg, surface, surface, raised, text, textMuted, line, accent, onAccent, bg.luminance() > .5f)
}

/** Shape and material of the active style. The colours always come from the surface. */
@Composable internal fun Modifier.friendsControl(colors: FriendsColors, fill: Color, primary: Boolean = false, round: Dp = 100.dp): Modifier {
    val style = OpenfyTheme.style
    val shape = friendsShape(round)
    return when (style) {
        OpenfyThemeStyle.Minimal -> clip(shape).then(if (primary) Modifier.background(fill) else Modifier.border(1.dp, colors.hair, shape))
        // The relief follows the light of this surface, which a profile can set against the app.
        OpenfyThemeStyle.Clay -> clay(ClayTier.Molded, shape, OpenfyTheme.colors,
            if (colors.light != OpenfyTheme.isDark) OpenfyTheme.clay else if (colors.light) LilacClayClayLight else OpenfyTheme.darkClay,
            dark = !colors.light, moldedVariant = ClayMoldedVariant.Control, backgroundColor = fill)
        OpenfyThemeStyle.Glass -> clip(shape).background(fill)
            .border(1.dp, Brush.verticalGradient(listOf(Color.White.copy(alpha = .2f), colors.hair)), shape)
        else -> clip(shape).background(fill)
    }
}
@Composable internal fun friendsShape(round: Dp): Shape = RoundedCornerShape(if (OpenfyTheme.isMinimal) 4.dp else round)

@Composable internal fun FriendsText(text: String, color: Color, size: Int, modifier: Modifier = Modifier, bold: Boolean = false,
    lines: Int = Int.MAX_VALUE, align: TextAlign? = null) {
    Text(text, modifier, color = color, maxLines = lines, overflow = TextOverflow.Ellipsis, textAlign = align,
        style = MaterialTheme.typography.bodyMedium.merge(TextStyle(fontSize = size.sp, lineHeight = (size * 1.3f).sp,
            fontWeight = if (bold) FontWeight.Bold else FontWeight.Normal, letterSpacing = if (bold && size >= 18) (-.03).em else TextUnit.Unspecified)))
}

@Composable internal fun FriendsButton(label: String, colors: FriendsColors, modifier: Modifier = Modifier, icon: ImageVector? = null,
    primary: Boolean = false, enabled: Boolean = true, fill: Color = if (primary) colors.accent else colors.lift,
    ink: Color = if (primary) colors.onAccent else colors.text, onClick: () -> Unit) {
    Row(modifier.minimumInteractiveComponentSize().alphaIf(!enabled).friendsControl(colors, fill, primary)
        .clickable(enabled, role = Role.Button, onClick = onClick).heightIn(min = 40.dp).padding(horizontal = 16.dp, vertical = 8.dp),
        Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally), Alignment.CenterVertically) {
        if (icon != null) Icon(icon, null, Modifier.size(17.dp), tint = ink)
        FriendsText(label, ink, 14, bold = true, lines = 2, align = TextAlign.Center)
    }
}

private fun Modifier.alphaIf(faded: Boolean) = if (faded) graphicsLayer { alpha = .52f } else this

@Composable internal fun FriendsLink(label: String, color: Color, modifier: Modifier = Modifier, onClick: () -> Unit) {
    Box(modifier.minimumInteractiveComponentSize().clip(friendsShape(10.dp)).clickable(role = Role.Button, onClick = onClick).padding(8.dp)) {
        FriendsText(label, color, 14, bold = true)
    }
}

@Composable internal fun FriendsIcon(icon: ImageVector, label: String, colors: FriendsColors, modifier: Modifier = Modifier, flat: Boolean = false,
    selected: Boolean = false, ink: Color = if (flat) (if (selected) colors.accent else colors.muted) else if (selected) colors.onAccent else colors.text,
    fill: Color = if (selected) colors.accent else colors.lift, size: Dp = 36.dp, onClick: () -> Unit) {
    Box(modifier.minimumInteractiveComponentSize().then(if (flat) Modifier.clip(CircleShape) else Modifier.friendsControl(colors, fill, selected))
        .clickable(role = Role.Button, onClick = onClick).size(size)
        .semantics { contentDescription = label; if (selected) this.selected = true }, Alignment.Center) {
        Icon(icon, null, Modifier.size(20.dp), tint = ink)
    }
}

@Composable internal fun FriendFace(social: SocialState, owner: String, name: String, avatar: String?, color: String?, size: Dp, modifier: Modifier = Modifier) {
    val large = size > 60.dp
    val image = avatar?.let { social.faces[social.faceKey(owner, it, large)] }
    LaunchedEffect(owner, avatar, image == null, social.visit) { if (avatar != null && image == null) social.wantFace(owner, avatar, large) }
    val base = color?.let(FriendsColors::parse) ?: Color(0xff29976e)
    Box(modifier.size(size).clip(CircleShape).background(base).background(Brush.linearGradient(listOf(Color(0x16ffffff), Color(0x77000000)))), Alignment.Center) {
        if (image != null) Image(image, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
        else FriendsText(initial(name), Color.White, (size.value * .4f).toInt(), Modifier.clearAndSetSemantics { }, bold = true)
    }
}

internal fun initial(name: String): String {
    val text = name.trim()
    if (text.isEmpty()) return "♪"
    return text.substring(0, text.offsetByCodePoints(0, 1)).uppercase()
}

@Composable internal fun FriendsNotices(view: FriendsView, colors: FriendsColors, social: SocialState) {
    if (view.lost) Notice("Reconectando con Amigos… El contenido compartido volverá cuando se confirme el acceso.", colors)
    if (view.paused) Notice("Se alcanzó el límite diario de actividad. Tus escuchas siguen en este equipo. La publicación se reanudará mañana a las 00:00 UTC.", colors)
    if (view.error.isNotEmpty()) Notice(view.error, colors, error = true) { social.command("dismiss") }
    if (social.clipFailed && view.profilePage && !view.drawer) Notice("No se pudo escuchar el fragmento.", colors, error = true) { social.clipFailed = false }
    if (view.notice.isNotEmpty()) Notice(view.notice, colors) { social.command("dismiss") }
}

@Composable private fun Notice(text: String, colors: FriendsColors, error: Boolean = false, dismiss: (() -> Unit)? = null) {
    val ink = if (error) Color(0xfffff2f2) else colors.text
    Row(Modifier.fillMaxWidth().padding(bottom = 12.dp).clip(friendsShape(13.dp)).background(if (error) Color(0xff512a31) else colors.lift)
        .semantics { liveRegion = if (error) LiveRegionMode.Assertive else LiveRegionMode.Polite }
        .padding(start = 16.dp, top = 4.dp, bottom = 4.dp, end = if (dismiss == null) 16.dp else 4.dp), verticalAlignment = Alignment.CenterVertically) {
        FriendsText(text, ink, 14, Modifier.weight(1f).padding(vertical = 8.dp))
        if (dismiss != null) FriendsIcon(Icons.Default.Close, "Cerrar aviso", colors, flat = true, ink = ink, onClick = dismiss)
    }
}

/** Dialog in the active style, like [Confirm], with free content. */
@Composable internal fun FriendsDialog(title: String, dismiss: () -> Unit, confirm: String, enabled: Boolean = true, danger: Boolean = false,
    cancel: String = uiText("common.cancel"), onConfirm: () -> Unit, content: @Composable ColumnScope.() -> Unit) {
    val colors = OpenfyTheme.colors
    val minimal = OpenfyTheme.isMinimal
    val clay = OpenfyTheme.isClay
    AlertDialog(dismiss, modifier = if (minimal) Modifier.border(1.dp, minimalControlBorderColor(OpenfyTheme.tokens), MinimalDialogShape) else Modifier,
        shape = if (minimal) MinimalDialogShape else if (clay) clayDialogShape(OpenfyTheme.clay) else AlertDialogDefaults.shape,
        tonalElevation = 0.dp, containerColor = if (OpenfyTheme.isGlass) colors.glassSolid else colors.surface,
        titleContentColor = colors.text, textContentColor = colors.textMuted,
        title = { Text(title) }, text = { Column(Modifier.verticalScroll(rememberScrollState()), Arrangement.spacedBy(12.dp), content = content) },
        confirmButton = { TextButton(onConfirm, enabled = enabled,
            colors = if (danger) ButtonDefaults.textButtonColors(contentColor = if (colors.bg.luminance() > .5f) Color(0xffb4232a) else Color(0xffff807e)) else ButtonDefaults.textButtonColors()) { Text(confirm) } },
        dismissButton = { TextButton(dismiss) { Text(cancel) } })
}

/** Keep this text in step with SignOutDialog.vue and ConfirmSignOutAsync on Windows. */
@Composable internal fun SignOutDialog(social: SocialState, dismiss: () -> Unit) =
    FriendsDialog("¿Cerrar sesión?", dismiss, "Cerrar sesión", danger = true, onConfirm = { dismiss(); social.signOut() }) {
        Text("Tu música y tus descargas seguirán en este dispositivo. Para volver a usar tu cuenta tendrás que iniciar sesión.")
    }
