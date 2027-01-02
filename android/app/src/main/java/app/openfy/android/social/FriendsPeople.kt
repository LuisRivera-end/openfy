package app.openfy.android.social

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.*
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.Icon
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

@Composable
internal fun FriendsHeader(social: SocialState, view: FriendsView, colors: FriendsColors) {
    Row(Modifier.fillMaxWidth().padding(start = 18.dp, end = 8.dp, top = 6.dp, bottom = 6.dp), verticalAlignment = Alignment.CenterVertically) {
        if (view.route == "search") FriendsIcon(Icons.AutoMirrored.Filled.ArrowBack, "Volver a Amigos", colors, flat = true) { social.command("friends") }
        Box(Modifier.weight(1f)) {
            Box(Modifier.heightIn(min = 48.dp).clip(friendsShape(10.dp)).clickable(role = Role.Button) { social.command("friends") }, Alignment.CenterStart) {
                FriendsText("Amigos", colors.text, 23, Modifier.semantics { heading() }, bold = true, lines = 1)
            }
        }
        FriendsIcon(Icons.Default.Search, "Buscar personas", colors, flat = true, selected = view.route == "search") { social.command("search") }
        if (view.signed || view.returning) FriendsIcon(Icons.Default.Sensors, "Conectar cerca", colors, flat = true) { social.command("near") }
        MeButton(social, view, colors)
        FriendsIcon(Icons.Default.Close, "Cerrar Amigos", colors, flat = true, onClick = social::dismiss)
    }
    Spacer(Modifier.fillMaxWidth().height(1.dp).background(colors.hair))
}

@Composable
internal fun MeButton(social: SocialState, view: FriendsView, colors: FriendsColors) {
    val me = view.me
    if (me != null) Box(Modifier.size(48.dp).clip(CircleShape).clickable(role = Role.Button) { social.command("mine") }
        .semantics { contentDescription = "Mi perfil" }, Alignment.Center) { FriendFace(social, me.id, me.name, me.avatar, me.color, 32.dp) }
    else if (!view.returning) FriendsButton("Entrar", colors) { social.command("auth") }
}

@Composable
internal fun FriendsPeople(social: SocialState, view: FriendsView, colors: FriendsColors) {
    val search = view.route == "search"
    var query by remember(view.route, social.visit) { mutableStateOf(view.query) }
    var leaving by remember { mutableStateOf(false) }
    LazyColumn(Modifier.fillMaxSize().testTag("friends-list"), contentPadding = PaddingValues(18.dp, 16.dp, 18.dp, 28.dp)) {
        item("notices") { Column { FriendsNotices(view, colors, social) } }
        if (search) {
            item("query") { SearchBox(query, colors, { text ->
                query = text
                if (view.searched && text != view.query) social.command("clear", text)
            }) { if (query.isNotBlank()) social.command("query", query.trim()) } }
            if (!view.searched) item("hint") {
                FriendsText("También puedes pegar la referencia de un perfil o una playlist.", colors.muted, 14, Modifier.padding(top = 12.dp))
            }
        } else if (view.signed) item("feed") { FeedHead(social, view, colors) }
        else if (view.returning) item("returning") { Returning(social, view, colors) { leaving = true } }
        else { item("welcome") { Welcome(social) }; item("benefits") { Benefits(colors) } }
        if (search && view.searched || !search && view.signed) {
            if (view.rows.isEmpty() && !view.lost) item("empty") { Empty(social, view.route, colors) }
            items(view.rows, { it.id }) { PersonRow(social, view, it, colors) }
        }
    }
    if (leaving) SignOutDialog(social) { leaving = false }
}

@Composable
private fun SearchBox(query: String, colors: FriendsColors, change: (String) -> Unit, submit: () -> Unit) {
    val focus = remember { FocusRequester() }
    LaunchedEffect(Unit) { runCatching { focus.requestFocus() } }
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        Row(Modifier.weight(1f).clip(friendsShape(12.dp)).background(colors.lift).border(1.dp, colors.hair, friendsShape(12.dp))
            .heightIn(min = 48.dp).padding(horizontal = 12.dp), Arrangement.spacedBy(8.dp), Alignment.CenterVertically) {
            Icon(Icons.Default.Search, null, Modifier.size(19.dp), tint = colors.muted)
            BasicTextField(query, change, Modifier.weight(1f).focusRequester(focus).testTag("friends-query")
                .semantics { contentDescription = "Buscar por nombre, @usuario o referencia" }, singleLine = true,
                textStyle = TextStyle(color = colors.text, fontSize = 15.sp), cursorBrush = SolidColor(colors.accent),
                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search), keyboardActions = KeyboardActions(onSearch = { submit() }),
                decorationBox = { field ->
                    Box(contentAlignment = Alignment.CenterStart) {
                        if (query.isEmpty()) FriendsText("Nombre, @usuario o referencia", colors.muted, 15, Modifier.clearAndSetSemantics { }, lines = 1)
                        field()
                    }
                })
        }
        FriendsButton("Buscar", colors, primary = true, enabled = query.isNotBlank(), onClick = submit)
    }
}

@Composable
private fun FeedHead(social: SocialState, view: FriendsView, colors: FriendsColors) {
    val hidden = view.pending || view.minutes > 0
    Column(Modifier.padding(bottom = 8.dp), Arrangement.spacedBy(12.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                FriendsText("Lo que escuchan", colors.text, 18, Modifier.semantics { heading() }, bold = true)
                FriendsText("Últimas 24 horas", colors.muted, 13)
            }
            FriendsButton(if (view.pending) "Aplicar en todos" else if (view.minutes > 0) "Privada · ${view.minutes} min" else "Sesión privada",
                colors, Modifier.semantics { selected = hidden }, icon = Icons.Default.Lock) { social.command("private") }
        }
        // Discord belongs to the Windows client, so phones do not mention it.
        if (hidden) FriendsText(if (view.pending) "Oculta en este equipo. Pendiente de conexión para aplicarla a toda la cuenta."
            else "Tu actividad está oculta en todos los equipos. El historial personal sigue activo.", colors.muted, 13)
        if (view.locked || view.sync) Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).clip(friendsShape(10.dp))
            .clickable(role = Role.Button) { social.command("backup") }, verticalAlignment = Alignment.CenterVertically) {
            FriendsText(if (view.locked) "Desbloquear biblioteca privada" else "Revisar sincronización pendiente", colors.text, 15, Modifier.weight(1f), bold = true)
            Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null, tint = colors.muted)
        }
        Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState())) {
            TABS.forEach { (key, label) ->
                val on = view.route == key
                Column(Modifier.width(IntrinsicSize.Max).selectable(on, role = Role.Tab) { social.command(key) }, horizontalAlignment = Alignment.CenterHorizontally) {
                    FriendsText(if (key == "incoming" && view.incoming > 0) "$label ${view.incoming}" else label, if (on) colors.text else colors.muted, 14,
                        Modifier.heightIn(min = 46.dp).padding(horizontal = 9.dp).wrapContentHeight(), bold = true, lines = 1)
                    Spacer(Modifier.fillMaxWidth().height(2.dp).background(if (on) colors.accent else Color.Transparent))
                }
            }
        }
    }
}
private val TABS = listOf("friends" to "Amigos", "incoming" to "Solicitudes", "followers" to "Seguidores", "following" to "Siguiendo")

@Composable
private fun PersonRow(social: SocialState, view: FriendsView, person: Person, colors: FriendsColors) {
    Row(Modifier.fillMaxWidth().padding(vertical = 2.dp), verticalAlignment = Alignment.CenterVertically) {
        Row(Modifier.weight(1f).clip(friendsShape(12.dp)).clickable(role = Role.Button) { social.command("profile", person.id) }.padding(vertical = 8.dp),
            Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
            Box {
                FriendFace(social, person.id, person.name, person.avatar, person.color, 44.dp)
                if (person.online) Spacer(Modifier.align(Alignment.BottomEnd).size(12.dp).clip(CircleShape).background(colors.surface).padding(2.dp)
                    .clip(CircleShape).background(if (colors.light) Color(0xff147a43) else Color(0xff3ddc84)).semantics { contentDescription = "En línea" })
            }
            Column(Modifier.weight(1f)) {
                Row(horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.CenterVertically) {
                    FriendsText(person.name, colors.text, 15, Modifier.weight(1f, false), bold = true, lines = 1)
                    if (person.private) Icon(Icons.Default.Lock, "Perfil privado", Modifier.size(13.dp), tint = colors.muted)
                }
                FriendsText(person.status, colors.muted, 13, lines = 1)
            }
        }
        when {
            view.route == "incoming" -> {
                FriendsButton("Aceptar", colors) { social.command("accept", person.id) }
                FriendsIcon(Icons.Default.Close, "Descartar", colors, flat = true) { social.command("reject", person.id) }
            }
            person.now != null || person.last != null -> FriendsIcon(Icons.Default.PlayArrow, "Escuchar canción", colors, flat = true, ink = colors.text) {
                social.command(if (person.now != null) "now" else "last", person.id)
            }
            view.route == "search" && !person.rel.follower -> FriendsButton(person.followLabel, colors) { social.command(person.followCommand, person.id) }
            else -> FriendsIcon(Icons.AutoMirrored.Filled.KeyboardArrowRight, "Ver perfil", colors, flat = true) { social.command("profile", person.id) }
        }
    }
}

@Composable
private fun Empty(social: SocialState, route: String, colors: FriendsColors) {
    Column(Modifier.fillMaxWidth().padding(12.dp, 30.dp, 12.dp, 0.dp), Arrangement.spacedBy(12.dp), Alignment.CenterHorizontally) {
        Icon(Icons.Outlined.People, null, Modifier.size(36.dp), tint = colors.muted)
        FriendsText(when (route) {
            "search" -> "Sin coincidencias"
            "friends" -> "Encuentra a tu gente"
            "incoming" -> "No tienes solicitudes pendientes"
            else -> "Todavía no hay personas aquí"
        }, colors.text, 19, bold = true, align = TextAlign.Center)
        if (route == "search" || route == "friends") FriendsText(if (route == "search") "Prueba con el @usuario exacto."
            else "Cuando dos personas se siguen, aparecen aquí como amigas.", colors.muted, 14, Modifier.widthIn(max = 260.dp), align = TextAlign.Center)
        if (route == "friends") {
            FriendsButton("Buscar personas", colors, Modifier.fillMaxWidth(), Icons.Default.PersonAdd, primary = true) { social.command("search") }
            FriendsButton("Conectar cerca", colors, Modifier.fillMaxWidth(), Icons.Default.Sensors) { social.command("near") }
        }
    }
}

@Composable
private fun Returning(social: SocialState, view: FriendsView, colors: FriendsColors, leave: () -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        FriendsText("Tu cuenta sigue en el dispositivo", colors.text, 23, Modifier.semantics { heading() }, bold = true)
        FriendsText("Reconecta para ver los perfiles. También puedes guardar una invitación para después.", colors.muted, 15)
        if (view.cached) FriendsButton("Abrir biblioteca sin conexión", colors, Modifier.fillMaxWidth(), Icons.Default.LibraryMusic) { social.command("collection") }
        FriendsButton(if (view.pending) "Sesión privada pendiente de conexión" else "Activar sesión privada", colors, Modifier.fillMaxWidth(),
            Icons.Default.Lock, enabled = !view.pending) { social.command("private") }
        FriendsButton("Reintentar", colors, Modifier.fillMaxWidth(), primary = true) { social.command("retry") }
        FriendsButton("Conectar cerca", colors, Modifier.fillMaxWidth(), Icons.Default.Sensors) { social.command("near") }
        FriendsButton("Cerrar sesión", colors, Modifier.fillMaxWidth(), Icons.Outlined.Logout, ink = colors.danger, onClick = leave)
    }
}

@Composable
private fun Welcome(social: SocialState) {
    Box(Modifier.fillMaxWidth().clip(friendsShape(22.dp)).background(Color(0xff103b36)).drawBehind {
        fun record(x: Float, y: Float, radius: Float, disc: Color, ring: Color, label: Color) {
            val center = Offset(size.width - x.dp.toPx(), y.dp.toPx())
            drawCircle(disc, radius.dp.toPx(), center)
            for (i in 0 until 18) drawCircle(ring.copy(alpha = .22f + i % 4 * .09f), (radius * (.3f + i * .038f)).dp.toPx(), center, style = Stroke(1.dp.toPx()))
            drawCircle(label, (radius * .28f).dp.toPx(), center)
            drawCircle(disc, (radius * .07f).dp.toPx(), center)
        }
        record(75f, 52f, 104f, Color(0xff0d4843), Color(0xff79f9d1), Color(0xff4bb8a4))
        record(8f, 128f, 78f, Color(0xfffb9171), Color(0xff844232), Color(0xff350f23))
        // Keeps the white text readable where it meets the records.
        drawRect(Brush.verticalGradient(0f to Color.Transparent, .16f to Color(0x55103b36), .46f to Color(0xf0103b36)))
    }.heightIn(min = 360.dp).padding(25.dp), Alignment.BottomStart) {
        val paper = FriendsColors(Color(0xff103b36), Color(0xff103b36), Color(0xff103b36), Color(0x22ffffff), Color.White, Color(0xfff0fffa),
            Color(0x44ffffff), Color.White, Color(0xff102e29), false)
        Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
            FriendsText("La música\nde tu gente", Color.White, 34, Modifier.semantics { heading() }, bold = true)
            FriendsText("Encuentra a tus amigos, escucha sus recomendaciones y comparte tus playlists a tu manera.", paper.muted, 15)
            FriendsButton("Iniciar sesión", paper, primary = true) { social.command("auth") }
            FriendsLink("Explorar perfiles", Color.White) { social.command("search") }
        }
    }
}

@Composable
private fun Benefits(colors: FriendsColors) {
    Column(Modifier.padding(top = 20.dp), Arrangement.spacedBy(18.dp)) {
        Benefit(Icons.Default.Sensors, "Escucha con amigos", "Síganse mutuamente para ver la música que comparten.", colors)
        Benefit(Icons.Outlined.Shield, "Tú eliges quién ve qué", "Tu actividad comienza oculta. Comparte cada playlist por separado.", colors)
        Benefit(Icons.Outlined.Cloud, "Tu colección viaja contigo", "Recupera tu catálogo en otro equipo. Los archivos y las descargas se quedan aquí.", colors)
    }
}
@Composable
private fun Benefit(icon: ImageVector, title: String, hint: String, colors: FriendsColors) {
    Row(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
        Icon(icon, null, Modifier.size(22.dp), tint = colors.muted)
        Column {
            FriendsText(title, colors.text, 16, bold = true)
            FriendsText(hint, colors.muted, 14)
        }
    }
}
