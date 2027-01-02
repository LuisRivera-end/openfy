#if os(iOS)
import SwiftUI

struct FriendsHeader: View {
    let social: SocialSession, view: FriendsView, colors: FriendsColors

    var body: some View {
        HStack(spacing: 0) {
            if view.route == "search" {
                FriendsIcon(icon: "arrow.left", label: "Volver a Amigos", colors: colors, flat: true) { social.command("friends") }
            }
            Button { social.command("friends") } label: {
                FriendsText("Amigos", colors.text, 23, bold: true, lines: 1).minimumScaleFactor(0.6)
                    .frame(minHeight: Theme.Size.minTouchTarget).contentShape(Rectangle())
            }
            .buttonStyle(FriendsPress()).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 4)
            FriendsIcon(icon: "magnifyingglass", label: "Buscar personas", colors: colors, flat: true, selected: view.route == "search") { social.command("search") }
            if view.signed || view.returning {
                FriendsIcon(icon: "dot.radiowaves.left.and.right", label: "Conectar cerca", colors: colors, flat: true) { social.command("near") }
            }
            MeButton(social: social, view: view, colors: colors)
            FriendsIcon(icon: "xmark", label: "Cerrar Amigos", colors: colors, flat: true) { social.dismiss() }
        }
        .padding(.leading, 18).padding(.trailing, 8).padding(.vertical, 6)
        .overlay(alignment: .bottom) { Rectangle().fill(colors.hair).frame(height: 1) }
    }
}

struct MeButton: View {
    let social: SocialSession, view: FriendsView, colors: FriendsColors

    var body: some View {
        if let me = view.me {
            Button { social.command("mine") } label: {
                FriendFace(social: social, owner: me.id, name: me.name, avatar: me.avatar, color: me.color, size: 32)
                    .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget).contentShape(Rectangle())
            }
            .buttonStyle(FriendsPress()).accessibilityLabel(Text(verbatim: "Mi perfil"))
        } else if !view.returning {
            FriendsButton(label: "Entrar", colors: colors) { social.command("auth") }
        }
    }
}

struct FriendsPeople: View {
    let social: SocialSession, view: FriendsView, colors: FriendsColors
    @State private var query = ""
    @State private var leaving = false
    @FocusState private var typing: Bool

    private var search: Bool { view.route == "search" }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                FriendsNotices(social: social, view: view, colors: colors)
                if search {
                    searchBox
                    if !view.searched {
                        FriendsText("También puedes pegar la referencia de un perfil o una playlist.", colors.muted, 14).padding(.top, 12)
                    }
                } else if view.signed {
                    FeedHead(social: social, view: view, colors: colors)
                } else if view.returning {
                    returning
                } else {
                    FriendsWelcome(social: social)
                    benefits
                }
                if search ? view.searched : view.signed {
                    if view.rows.isEmpty, !view.lost { empty }
                    ForEach(view.rows) { PersonRow(social: social, route: view.route, person: $0, colors: colors) }
                }
            }
            .padding(.horizontal, 18).padding(.top, 16).padding(.bottom, 28)
        }
        .scrollDismissesKeyboard(.interactively)
        .accessibilityIdentifier("friends.list")
        .signOutDialog($leaving, social)
        .onChange(of: search, initial: true) { _, on in
            query = view.query
            typing = on
        }
    }

    private func submit() {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { social.command("query", text) }
    }

    private var searchBox: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(colors.muted).accessibilityHidden(true)
                TextField(text: $query, prompt: Text(verbatim: "Nombre, @usuario o referencia").foregroundStyle(colors.muted)) {
                    Text(verbatim: "Buscar por nombre, @usuario o referencia")
                }
                .friendsFont(15).foregroundStyle(colors.text).tint(colors.accent)
                .textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.search)
                .focused($typing).onSubmit(submit)
                .accessibilityLabel(Text(verbatim: "Buscar por nombre, @usuario o referencia"))
                .accessibilityIdentifier("friends.query")
                .onChange(of: query) { _, text in if view.searched, text != view.query { social.command("clear", text) } }
            }
            .padding(.horizontal, 12).frame(minHeight: 48)
            .friendsShape(12, fill: colors.lift, line: colors.hair)
            FriendsButton(label: "Buscar", colors: colors, primary: true, action: submit)
                .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    private var empty: some View {
        let title = switch view.route {
        case "search": "Sin coincidencias"
        case "friends": "Encuentra a tu gente"
        case "incoming": "No tienes solicitudes pendientes"
        default: "Todavía no hay personas aquí"
        }
        return VStack(spacing: 12) {
            Image(systemName: "person.2").font(.system(size: 32)).foregroundStyle(colors.muted).accessibilityHidden(true)
            FriendsText(title, colors.text, 19, bold: true)
            if view.route == "search" { FriendsText("Prueba con el @usuario exacto.", colors.muted, 14) }
            if view.route == "friends" {
                FriendsText("Cuando dos personas se siguen, aparecen aquí como amigas.", colors.muted, 14).frame(maxWidth: 260)
                FriendsButton(label: "Buscar personas", colors: colors, icon: "person.badge.plus", primary: true, wide: true) { social.command("search") }
                FriendsButton(label: "Conectar cerca", colors: colors, icon: "dot.radiowaves.left.and.right", wide: true) { social.command("near") }
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity).padding(.horizontal, 12).padding(.top, 30)
    }

    private var returning: some View {
        VStack(alignment: .leading, spacing: 12) {
            FriendsText("Tu cuenta sigue en el dispositivo", colors.text, 23, bold: true).accessibilityAddTraits(.isHeader)
            FriendsText("Reconecta para ver los perfiles. También puedes guardar una invitación para después.", colors.muted, 15)
            if view.cached {
                FriendsButton(label: "Abrir biblioteca sin conexión", colors: colors, icon: "music.note.list", wide: true) { social.command("collection") }
            }
            FriendsButton(label: view.pending ? "Sesión privada pendiente de conexión" : "Activar sesión privada", colors: colors,
                          icon: "lock.fill", wide: true) { social.command("private") }.disabled(view.pending)
            FriendsButton(label: "Reintentar", colors: colors, primary: true, wide: true) { social.command("retry") }
            FriendsButton(label: "Conectar cerca", colors: colors, icon: "dot.radiowaves.left.and.right", wide: true) { social.command("near") }
            FriendsButton(label: "Cerrar sesión", colors: colors, icon: "rectangle.portrait.and.arrow.right", wide: true, ink: colors.danger) { leaving = true }
        }
    }

    private var benefits: some View {
        VStack(alignment: .leading, spacing: 18) {
            benefit("dot.radiowaves.left.and.right", "Escucha con amigos", "Síganse mutuamente para ver la música que comparten.")
            benefit("shield", "Tú eliges quién ve qué", "Tu actividad comienza oculta. Comparte cada playlist por separado.")
            benefit("cloud", "Tu colección viaja contigo", "Recupera tu catálogo en otro equipo. Los archivos y las descargas se quedan aquí.")
        }
        .padding(.top, 20)
    }

    private func benefit(_ icon: String, _ title: String, _ hint: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon).frame(width: 24).foregroundStyle(colors.muted).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                FriendsText(title, colors.text, 16, bold: true)
                FriendsText(hint, colors.muted, 14)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct FeedHead: View {
    private static let tabs = [("friends", "Amigos"), ("incoming", "Solicitudes"), ("followers", "Seguidores"), ("following", "Siguiendo")]
    let social: SocialSession, view: FriendsView, colors: FriendsColors

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack { title; Spacer(minLength: 8); privacy }
                VStack(alignment: .leading, spacing: 8) { title; privacy }
            }
            // Phones leave out the mention of Discord.
            if view.pending || view.minutes > 0 {
                FriendsText(view.pending ? "Oculta en este equipo. Pendiente de conexión para aplicarla a toda la cuenta."
                    : "Tu actividad está oculta en todos los equipos. El historial personal sigue activo.", colors.muted, 13)
            }
            if view.locked || view.sync {
                Button { social.command("backup") } label: {
                    HStack {
                        FriendsText(view.locked ? "Desbloquear biblioteca privada" : "Revisar sincronización pendiente", colors.text, 15, bold: true)
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(colors.muted).accessibilityHidden(true)
                    }
                    .frame(minHeight: 48).contentShape(Rectangle())
                }
                .buttonStyle(FriendsPress())
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) { ForEach(Self.tabs, id: \.0) { tab($0.0, $0.1) } }
            }
        }
        .padding(.bottom, 8)
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: 0) {
            FriendsText("Lo que escuchan", colors.text, 18, bold: true, lines: 1).accessibilityAddTraits(.isHeader)
            FriendsText("Últimas 24 horas", colors.muted, 13, lines: 1)
        }
    }

    private var privacy: some View {
        let label = view.pending ? "Aplicar en todos" : view.minutes > 0 ? "Privada · \(view.minutes) min" : "Sesión privada"
        return FriendsButton(label: label, colors: colors, icon: "lock.fill") { social.command("private") }
            .accessibilityAddTraits(view.pending || view.minutes > 0 ? .isSelected : [])
            .accessibilityIdentifier("friends.private")
    }

    private func tab(_ key: String, _ name: String) -> some View {
        let on = view.route == key
        return Button { social.command(key) } label: {
            FriendsText(key == "incoming" && view.incoming > 0 ? "\(name) \(view.incoming)" : name, on ? colors.text : colors.muted, 14, bold: true, lines: 1)
                .padding(.horizontal, 9).frame(minHeight: 46)
                .overlay(alignment: .bottom) { Rectangle().fill(on ? colors.accent : .clear).frame(height: 2) }
                .contentShape(Rectangle())
        }
        .buttonStyle(FriendsPress()).accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct PersonRow: View {
    let social: SocialSession, route: String, person: Person, colors: FriendsColors

    var body: some View {
        HStack(spacing: 4) {
            Button { social.command("profile", person.id) } label: {
                HStack(spacing: 12) {
                    FriendFace(social: social, owner: person.id, name: person.name, avatar: person.avatar, color: person.color, size: 44)
                        .overlay(alignment: .bottomTrailing) {
                            if person.online {
                                Circle().fill(Color(openfyHex: colors.light ? "#147a43" : "#3ddc84")).frame(width: 8, height: 8)
                                    .padding(2).background(Circle().fill(colors.surface)).accessibilityLabel(Text(verbatim: "En línea"))
                            }
                        }
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 4) {
                            FriendsText(person.name, colors.text, 15, bold: true, lines: 1)
                            if person.isPrivate {
                                Image(systemName: "lock.fill").font(.caption2).foregroundStyle(colors.muted).accessibilityLabel(Text(verbatim: "Perfil privado"))
                            }
                        }
                        FriendsText(person.status, colors.muted, 13, lines: 1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 8).contentShape(Rectangle())
            }
            .buttonStyle(FriendsPress())
            action
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder private var action: some View {
        if route == "incoming" {
            FriendsButton(label: "Aceptar", colors: colors) { social.command("accept", person.id) }
            FriendsIcon(icon: "xmark", label: "Descartar", colors: colors, flat: true) { social.command("reject", person.id) }
        } else if person.now != nil || person.last != nil {
            FriendsIcon(icon: "play.fill", label: "Escuchar canción", colors: colors, flat: true, ink: colors.text) {
                social.command(person.now != nil ? "now" : "last", person.id)
            }
        } else if route == "search", !person.rel.follower {
            FriendsButton(label: person.followLabel, colors: colors) { social.command(person.followCommand, person.id) }
        } else {
            FriendsIcon(icon: "chevron.right", label: "Ver perfil", colors: colors, flat: true) { social.command("profile", person.id) }
        }
    }
}

private struct FriendsWelcome: View {
    let social: SocialSession

    var body: some View {
        let ground = Color(openfyHex: "#103b36")
        VStack(alignment: .leading, spacing: 14) {
            FriendsText("La música\nde tu gente", .white, 34, bold: true).accessibilityAddTraits(.isHeader)
            FriendsText("Encuentra a tus amigos, escucha sus recomendaciones y comparte tus playlists a tu manera.", Color(openfyHex: "#f0fffa"), 15)
            Button { social.command("auth") } label: {
                FriendsText("Iniciar sesión", Color(openfyHex: "#102e29"), 14, bold: true)
                    .padding(.horizontal, 16).frame(minHeight: Theme.Size.minTouchTarget).friendsShape(100, fill: .white)
            }
            .buttonStyle(FriendsPress())
            Button { social.command("search") } label: {
                FriendsText("Explorar perfiles", .white, 14, bold: true).padding(8)
                    .frame(minHeight: Theme.Size.minTouchTarget).contentShape(Rectangle())
            }
            .buttonStyle(FriendsPress())
        }
        .padding(25)
        .frame(maxWidth: .infinity, minHeight: 360, alignment: .bottomLeading)
        .background {
            // Keeps the white text readable where it meets the records.
            LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: ground.opacity(0.33), location: 0.16),
                                   .init(color: ground.opacity(0.94), location: 0.46)], startPoint: .top, endPoint: .bottom)
        }
        .background {
            Canvas { context, size in
                record(&context, CGPoint(x: size.width - 75, y: 52), 104, "#0d4843", "#79f9d1", "#4bb8a4")
                record(&context, CGPoint(x: size.width - 8, y: 128), 78, "#fb9171", "#844232", "#350f23")
            }
            .accessibilityHidden(true)
        }
        .friendsShape(22, fill: ground)
    }

    private func record(_ context: inout GraphicsContext, _ center: CGPoint, _ radius: CGFloat, _ disc: String, _ ring: String, _ label: String) {
        func circle(_ r: CGFloat) -> Path { Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)) }
        context.fill(circle(radius), with: .color(Color(openfyHex: disc)))
        for i in 0..<18 {
            context.stroke(circle(radius * (0.3 + CGFloat(i) * 0.038)), with: .color(Color(openfyHex: ring).opacity(0.22 + Double(i % 4) * 0.09)), lineWidth: 1)
        }
        context.fill(circle(radius * 0.28), with: .color(Color(openfyHex: label)))
        context.fill(circle(radius * 0.07), with: .color(Color(openfyHex: disc)))
    }
}
#endif
