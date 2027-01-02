package app.openfy.android.social

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.ArrowForward
import androidx.compose.material.icons.automirrored.filled.Logout
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.autofill.ContentType
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.input.*
import androidx.compose.ui.unit.dp
import app.openfy.android.ui.OpenfyTheme
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull

/** Draws one form of the shared session with Compose controls. The rules live in social/native/forms. */
@Composable
internal fun FriendsNativeForm(social: SocialState, view: FriendsView, route: String, colors: FriendsColors) {
    val form = social.forms[route]
    if (form == null) {
        Box(Modifier.fillMaxSize(), Alignment.Center) { CircularProgressIndicator(color = colors.accent) }
        return
    }
    Box(Modifier.fillMaxSize(), Alignment.TopCenter) {
        Column(Modifier.widthIn(max = 640.dp).fillMaxSize().verticalScroll(rememberScrollState()).testTag("friends-native-form")
            .padding(18.dp, 12.dp, 18.dp, 28.dp), Arrangement.spacedBy(12.dp)) {
            FriendsButton(form.back, colors, icon = Icons.AutoMirrored.Filled.ArrowBack) { social.back() }
            FriendsText(form.title, colors.text, 24, Modifier.semantics { heading() }, bold = true)
            FriendsNotices(view, colors, social)
            form.nodes.forEach { node -> key(node.key) { FormControl(social, route, node, form, colors) } }
        }
        form.sheet?.let { FormDialog(social, route, form, it) }
        if (form.busy) LinearProgressIndicator(Modifier.fillMaxWidth().semantics { contentDescription = "Actualizando" }, colors.accent, colors.lift)
    }
}

@Composable
internal fun FormControl(social: SocialState, route: String, node: FormNode, form: FriendsFormView, colors: FriendsColors) {
    val tag = Modifier.testTag("form-" + node.key)
    when (node.kind) {
        "text" -> {
            val live = if (node.live) tag.semantics { liveRegion = LiveRegionMode.Polite } else tag
            when (node.style) {
                "heading" -> FriendsText(node.text, colors.text, 18, live.semantics { heading() }, bold = true)
                "hint" -> FriendsText(node.text, colors.muted, 13, live)
                "error" -> FriendsText(node.text, colors.danger, 14, live)
                "note" -> FriendsText(node.text, colors.text, 14, live.fillMaxWidth().clip(friendsShape(13.dp)).background(colors.lift).padding(14.dp))
                else -> FriendsText(node.text, colors.text, 15, live)
            }
        }
        "button" -> {
            val keyboard = LocalSoftwareKeyboardController.current
            val run = { if (node.submit) keyboard?.hide(); social.input(route, node.key) }
            val ink = if (node.tone == "danger") colors.danger else if (node.tone == "primary") colors.onAccent else colors.text
            if (node.tone == "link") TextButton(run, tag, !node.disabled, colors = ButtonDefaults.textButtonColors(contentColor = colors.accent)) {
                formIcon(node.icon)?.let { Icon(it, null, Modifier.padding(end = 8.dp).size(17.dp)) }
                Text(node.label)
            } else FriendsButton(node.label, colors, tag.fillMaxWidth(), formIcon(node.icon), node.tone == "primary", !node.disabled, ink = ink, onClick = run)
        }
        "field" -> FormField(social, route, node, form, colors, tag)
        "toggle" -> {
            val on = node.value?.booleanOrNull == true
            Row(tag.fillMaxWidth().heightIn(min = 48.dp).clip(friendsShape(10.dp)).toggleable(on, !node.disabled, Role.Switch) {
                social.input(route, node.key, JsonPrimitive(it))
            }, Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
                FriendsText(node.label, colors.text, 15, Modifier.weight(1f))
                Switch(on, null, enabled = !node.disabled, colors = SwitchDefaults.colors(checkedTrackColor = colors.accent, checkedThumbColor = colors.onAccent,
                    uncheckedTrackColor = colors.lift, uncheckedThumbColor = colors.muted, uncheckedBorderColor = colors.muted))
            }
        }
        "select" -> if (node.segmented) Row(tag.fillMaxWidth().selectableGroup().semantics { contentDescription = node.label }, Arrangement.spacedBy(8.dp)) {
            node.options.forEach { option ->
                val on = option.value == node.value?.content
                Row(Modifier.weight(1f).heightIn(min = 48.dp).friendsControl(colors, if (on) colors.accent else colors.lift, on)
                    .selectable(on, !node.disabled, Role.RadioButton) { social.input(route, node.key, JsonPrimitive(option.value)) }.padding(10.dp),
                    Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally), Alignment.CenterVertically) {
                    val ink = if (on) colors.onAccent else colors.text
                    formIcon(option.icon)?.let { Icon(it, null, Modifier.size(17.dp), tint = ink) }
                    FriendsText(option.label, ink, 14, bold = true)
                }
            }
        } else FormSelect(social, route, node, colors, tag)
        "details" -> {
            var open by remember { mutableStateOf(false) }
            Column(tag.fillMaxWidth()) {
                Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).clip(friendsShape(10.dp)).clickable(role = Role.Button) { open = !open }
                    .semantics { stateDescription = if (open) "Desplegado" else "Plegado" }, verticalAlignment = Alignment.CenterVertically) {
                    FriendsText(node.label, colors.text, 15, Modifier.weight(1f), bold = true)
                    Icon(if (open) Icons.Default.ExpandLess else Icons.Default.ExpandMore, null, tint = colors.muted)
                }
                if (open) FriendsText(node.text, colors.muted, 14)
            }
        }
        "portrait" -> FormPortrait(social, route, node, tag)
        "crop" -> FormCrop(social, route, node, colors, tag)
        "row" -> FormRow(social, route, node, colors, tag)
        "slider" -> FormSlider(social, route, node, colors, tag)
        "color" -> FormColor(social, route, node, colors, tag)
        "clip" -> FormClip(social, route, node, colors, tag)
        "actions" -> FormActions(social, route, node, colors, tag)
        "code" -> FormCode(node, colors, tag)
        "qr" -> FormQr(node, tag)
        "cover" -> FormCover(node, colors, tag)
        "progress" -> LinearProgressIndicator(tag.fillMaxWidth().semantics { contentDescription = node.label }, colors.accent, colors.lift)
    }
}

/** Keystrokes stay on screen at once. The session only replaces them when its answer already includes the last one. */
@Composable
private fun FormField(social: SocialState, route: String, node: FormNode, form: FriendsFormView, colors: FriendsColors, modifier: Modifier) {
    // A password comes without a value, so the field keeps what was typed.
    val remote = node.value?.content
    var text by remember { mutableStateOf(remote.orEmpty()) }
    var seq by remember { mutableIntStateOf(node.seq) }
    LaunchedEffect(remote, node.seq) { if (remote != null && node.seq >= seq) { seq = node.seq; text = remote } }
    var shown by remember { mutableStateOf(false) }
    val secret = node.input == "password"
    val fields = form.nodes.filter { it.kind == "field" }
    val last = fields.lastOrNull()?.key == node.key
    val submit = form.nodes.firstOrNull { it.submit && !it.disabled }
    val keyboard = LocalSoftwareKeyboardController.current
    OutlinedTextField(text, { next ->
        text = node.max?.toInt()?.let(next::take) ?: next
        social.input(route, node.key, JsonPrimitive(text), ++seq)
    }, modifier.fillMaxWidth().semantics {
        when (node.complete) {
            "email" -> contentType = ContentType.EmailAddress
            "username" -> contentType = ContentType.NewUsername
            "current-password" -> contentType = ContentType.Password
            "new-password" -> contentType = ContentType.NewPassword
        }
    }, enabled = !node.disabled, label = { Text(node.label) }, placeholder = node.placeholder?.let { { Text(it) } },
        singleLine = node.input != "multiline", minLines = if (node.input == "multiline") 3 else 1, shape = friendsShape(14.dp),
        visualTransformation = if (secret && !shown) PasswordVisualTransformation() else VisualTransformation.None,
        trailingIcon = if (secret) ({
            IconButton({ shown = !shown }) {
                Icon(if (shown) Icons.Default.VisibilityOff else Icons.Default.Visibility, if (shown) "Ocultar contraseña" else "Mostrar contraseña")
            }
        }) else null,
        keyboardOptions = KeyboardOptions(
            capitalization = if (node.input == "text" || node.input == "multiline") KeyboardCapitalization.Sentences else KeyboardCapitalization.None,
            autoCorrectEnabled = node.input == "text" || node.input == "multiline",
            keyboardType = if (secret) KeyboardType.Password else if (node.input == "email") KeyboardType.Email else KeyboardType.Text,
            imeAction = if (node.input == "multiline") ImeAction.Default else if (last) ImeAction.Done else ImeAction.Next),
        keyboardActions = KeyboardActions(onDone = { keyboard?.hide(); submit?.let { social.input(route, it.key) } }),
        colors = OutlinedTextFieldDefaults.colors(focusedTextColor = colors.text, unfocusedTextColor = colors.text, cursorColor = colors.accent,
            focusedBorderColor = colors.accent, unfocusedBorderColor = colors.hair, focusedLabelColor = colors.accent, unfocusedLabelColor = colors.muted,
            focusedPlaceholderColor = colors.muted, unfocusedPlaceholderColor = colors.muted,
            focusedTrailingIconColor = colors.muted, unfocusedTrailingIconColor = colors.muted))
}

@Composable
private fun FormSelect(social: SocialState, route: String, node: FormNode, colors: FriendsColors, modifier: Modifier) {
    var open by remember { mutableStateOf(false) }
    val app = OpenfyTheme.colors
    Box(modifier.fillMaxWidth()) {
        Row(Modifier.fillMaxWidth().heightIn(min = 52.dp).friendsControl(colors, colors.lift, round = 14.dp)
            .clickable(!node.disabled, role = Role.DropdownList) { open = true }.padding(horizontal = 14.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                FriendsText(node.label, colors.muted, 12)
                FriendsText(node.options.find { it.value == node.value?.content }?.label.orEmpty(), colors.text, 15, bold = true)
            }
            Icon(Icons.Default.ArrowDropDown, null, tint = colors.muted)
        }
        DropdownMenu(open, { open = false }, containerColor = app.raised) {
            node.options.forEach { option ->
                DropdownMenuItem({ Text(option.label, color = app.text) }, {
                    open = false
                    social.input(route, node.key, JsonPrimitive(option.value))
                }, trailingIcon = if (option.value == node.value?.content) ({ Icon(Icons.Default.Check, null, tint = app.accent) }) else null)
            }
        }
    }
}

internal fun formIcon(name: String?): ImageVector? = when (name) {
    "back" -> Icons.AutoMirrored.Filled.ArrowBack
    "next" -> Icons.AutoMirrored.Filled.ArrowForward
    "retry" -> Icons.Default.Refresh
    "lock" -> Icons.Default.Lock
    "globe" -> Icons.Default.Public
    "mail" -> Icons.Default.Mail
    "check" -> Icons.Default.Check
    "close" -> Icons.Default.Close
    "search" -> Icons.Default.Search
    "share" -> Icons.Default.Share
    "copy" -> Icons.Default.ContentCopy
    "play" -> Icons.Default.PlayArrow
    "trash" -> Icons.Default.Delete
    "stop" -> Icons.Default.Stop
    "camera" -> Icons.Default.PhotoCamera
    "image" -> Icons.Default.AddPhotoAlternate
    "eye" -> Icons.Default.Visibility
    "heart" -> Icons.Default.Favorite
    "music" -> Icons.Default.MusicNote
    "plus" -> Icons.Default.Add
    "reset" -> Icons.Default.RestartAlt
    "up" -> Icons.Default.KeyboardArrowUp
    "down" -> Icons.Default.KeyboardArrowDown
    "qr" -> Icons.Default.QrCode
    "flag" -> Icons.Default.Flag
    "bookmark" -> Icons.Default.Bookmark
    "shuffle" -> Icons.Default.Shuffle
    "edit" -> Icons.Default.Edit
    "download" -> Icons.Default.Download
    "logout" -> Icons.AutoMirrored.Filled.Logout
    else -> null
}
