import SwiftUI

/// The right panel of Amigos: people, requests, search, nearby and sign-in.
struct SocialPanel: View {
    let model: SocialModel
    @Environment(\.openfyColors) private var colors

    var body: some View {
        VStack(spacing: 0) {
            if let form = model.panelForm, form.target != "share" {
                // The form brings its own header, the same one in every client.
                SocialFormView(form: form)
            } else {
                SocialPanelHeader(model: model)
                content
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .modifier(SocialPanelSurface(palette: palette))
        .environment(\.openfyColors, palette?.colors ?? colors)
        .environment(\.colorScheme, (palette?.colors ?? colors).isDark ? .dark : .light)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Amigos"))
        .accessibilityIdentifier("social.panel")
    }

    private var palette: SocialPalette? {
        model.profileTheme.flatMap { SocialPalette.make($0, base: model.baseColors ?? colors, panel: true) }
    }

    @ViewBuilder private var content: some View {
        if model.phase == .failed {
            SocialFailure(retry: { model.retry() }, close: { model.close() })
        } else if let view = model.view {
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if view.drawsForm(view.route) {
                        SocialNativeForm(model: model, view: view, route: view.route)
                    } else {
                    SocialNotices(model: model, view: view)
                    if !view.signed, view.returning, view.route != "search" {
                        SocialReturning(model: model, view: view)
                    } else if !view.signed, view.route != "search" {
                        SocialWelcome(model: model)
                    } else {
                        if view.route == "search" { SocialSearch(model: model, view: view) } else { SocialFeedHeader(model: model, view: view) }
                        SocialPeople(model: model, view: view)
                    }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 20)
            }
        } else {
            ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityLabel(Text("Abriendo Amigos…"))
        }
    }
}

private struct SocialPanelSurface: ViewModifier {
    let palette: SocialPalette?
    @Environment(\.openfyColors) private var colors
    @Environment(\.displayScale) private var displayScale

    func body(content: Content) -> some View {
        let style = colors.style
        let radius: CGFloat = style == .minimal ? 0 : style == .clay ? ShellMetrics.clayShellRadius : ShellMetrics.sidePanelRadius
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background {
                if let palette {
                    shape.fill(palette.wash)
                        .shadow(color: .black.opacity(style == .minimal ? 0 : 0.28), radius: 22, y: 10)
                } else if style == .minimal {
                    colors.surface
                } else {
                    Color.clear.openfyShellChrome(shape, interactive: false)
                }
            }
            .clipShape(shape)
            .overlay {
                if palette != nil, style != .minimal { shape.strokeBorder(palette?.colors.line ?? .clear, lineWidth: 1) }
            }
            .overlay(alignment: .leading) {
                if style == .minimal {
                    Rectangle().fill((palette?.colors ?? colors).line).frame(width: 1 / max(displayScale, 1)).accessibilityHidden(true)
                }
            }
    }
}

private struct SocialPanelHeader: View {
    let model: SocialModel
    @Environment(\.openfyColors) private var colors

    var body: some View {
        let view = model.view
        HStack(spacing: 4) {
            if view?.route == "search" {
                SocialIconButton(systemImage: "chevron.left", label: "Volver a Amigos", identifier: "social.back") { model.back() }
            }
            Button { model.command("friends") } label: {
                Text("Amigos").appFont(.social(21, .bold)).foregroundStyle(colors.text)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 4)
            if let view {
                if view.route != "search" {
                    SocialIconButton(systemImage: "magnifyingglass", label: "Buscar personas", identifier: "social.search") {
                        model.command("search")
                    }
                }
                if view.signed || view.returning {
                    SocialIconButton(systemImage: "dot.radiowaves.left.and.right", label: "Conectar cerca", identifier: "social.near") {
                        model.command("near")
                    }
                }
                if view.signed {
                    Button { model.command("mine") } label: {
                        SocialAvatar(image: model.ownAvatar, name: model.identity?.name ?? "", color: model.identity?.color, size: 30)
                    }
                    .buttonStyle(OpenfyPressButtonStyle())
                    .help("Mi perfil")
                    .accessibilityLabel(Text("Mi perfil"))
                    .accessibilityIdentifier("social.mine")
                } else if !view.returning {
                    MacActionPill("Entrar") { model.command("auth") }
                }
            }
            SocialIconButton(systemImage: "xmark", label: "Cerrar Amigos", identifier: "social.close") { model.dismissPanel() }
        }
        .padding(.leading, 16).padding(.trailing, 10)
        .frame(height: 58)
    }
}

// MARK: - Without a session

private struct SocialReturning: View {
    let model: SocialModel
    let view: SocialView
    @Environment(\.openfyColors) private var colors

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Tu cuenta sigue en el dispositivo").appFont(.social(19, .bold)).foregroundStyle(colors.text)
            Text("Reconecta para ver los perfiles. También puedes guardar una invitación para después.")
                .appFont(.social(13)).foregroundStyle(colors.secondaryForeground)
            MacActionPill("Reintentar", systemImage: "arrow.clockwise", style: .primary) { model.command("retry") }
            if view.cached {
                MacActionPill("Abrir biblioteca sin conexión", systemImage: "music.note.list") { model.command("collection") }
            }
            MacActionPill(view.pending ? "Sesión privada pendiente de conexión" : "Activar sesión privada", systemImage: "eye.slash") {
                model.command("private")
            }
            .disabled(view.pending)
            MacActionPill("Conectar cerca", systemImage: "dot.radiowaves.left.and.right") { model.command("near") }
            MacActionPill("Cerrar sesión", style: .destructive) { SocialDialogs.signOut(model) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, 8)
    }
}

private struct SocialWelcome: View {
    let model: SocialModel
    @Environment(\.openfyColors) private var colors

    private struct Detail: Identifiable { let id: Int; let icon: String; let title: LocalizedStringKey; let text: LocalizedStringKey }
    private let details = [
        Detail(id: 0, icon: "headphones", title: "Escucha con amigos", text: "Síganse mutuamente para ver la música que comparten."),
        Detail(id: 1, icon: "eye", title: "Tú eliges quién ve qué", text: "Tu actividad comienza oculta. Comparte cada playlist por separado."),
        Detail(id: 2, icon: "icloud", title: "Tu colección viaja contigo", text: "Recupera tu catálogo en otro equipo. Los archivos y las descargas se quedan aquí."),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 14) {
                SocialRecords().frame(height: 148).accessibilityHidden(true)
                Text("La música\nde tu gente").appFont(.social(31, .bold)).foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Encuentra a tus amigos, escucha sus recomendaciones y comparte tus playlists a tu manera.")
                    .appFont(.social(13.5)).foregroundStyle(.white.opacity(0.88))
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    hero("Iniciar sesión", fill: .white, ink: Color(openfyHex: "#102E29")) { model.command("auth") }
                        .accessibilityIdentifier("social.signin")
                    hero("Explorar perfiles", fill: .white.opacity(0.16), ink: .white) { model.command("search") }
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(LinearGradient(colors: [Color(openfyHex: "#092C2A"), Color(openfyHex: "#167D6D")],
                                       startPoint: .topLeading, endPoint: .bottomTrailing))
            .clipShape(RoundedRectangle(cornerRadius: colors.style == .minimal ? 4 : 16, style: .continuous))

            ForEach(details) { detail in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: detail.icon).font(.system(size: 16, weight: .medium)).foregroundStyle(colors.accentText)
                        .frame(width: 24).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(detail.title).appFont(.social(14, .semibold)).foregroundStyle(colors.text)
                        Text(detail.text).appFont(.social(12.5)).foregroundStyle(colors.secondaryForeground)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func hero(_ title: LocalizedStringKey, fill: Color, ink: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).appFont(.social(13, .semibold)).foregroundStyle(ink).lineLimit(1)
                .padding(.horizontal, 15).frame(minHeight: 34)
                .background(RoundedRectangle(cornerRadius: colors.style == .minimal ? 4 : 17, style: .continuous).fill(fill))
                .contentShape(Rectangle())
        }
        .buttonStyle(OpenfyPressButtonStyle())
    }
}

/// The two vinyl records of the welcome card.
private struct SocialRecords: View {
    var body: some View {
        Canvas { context, _ in
            func record(_ center: CGPoint, _ radius: CGFloat, disc: String, label: String) {
                func circle(_ r: CGFloat) -> Path { Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r)) }
                context.fill(circle(radius), with: .color(Color(openfyHex: disc)))
                for ring in 1...17 {
                    let r = radius - CGFloat(ring) * 3
                    if r > radius * 0.3 { context.stroke(circle(r), with: .color(.white.opacity(0.2)), lineWidth: 0.6) }
                }
                context.fill(circle(radius * 0.28), with: .color(Color(openfyHex: label)))
                context.fill(circle(4), with: .color(Color(openfyHex: "#092C2A")))
            }
            record(CGPoint(x: 70, y: 72), 70, disc: "#104440", label: "#79F9D1")
            record(CGPoint(x: 158, y: 92), 54, disc: "#E28C67", label: "#662D37")
        }
    }
}

// MARK: - People

private struct SocialSearch: View {
    let model: SocialModel
    let view: SocialView
    @State private var text = ""
    @FocusState private var focused: Bool
    @Environment(\.openfyColors) private var colors

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                TextField("Nombre, @usuario o referencia", text: $text)
                    .textFieldStyle(.plain)
                    .appFont(.social(13.5))
                    .foregroundStyle(colors.text)
                    .focused($focused)
                    .onSubmit(search)
                    .padding(.horizontal, 12).frame(height: 36)
                    .background(RoundedRectangle(cornerRadius: colors.style == .minimal ? 4 : 18, style: .continuous).fill(colors.text.opacity(0.09)))
                    .overlay {
                        RoundedRectangle(cornerRadius: colors.style == .minimal ? 4 : 18, style: .continuous)
                            .strokeBorder(focused ? colors.text.opacity(0.6) : colors.line, lineWidth: 1)
                    }
                    .accessibilityLabel(Text("Buscar por nombre, @usuario o referencia"))
                    .accessibilityIdentifier("social.query")
                MacActionPill("Buscar", style: .primary, action: search)
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            Text("También puedes pegar la referencia de un perfil o una playlist.")
                .appFont(.social(12)).foregroundStyle(colors.secondaryForeground)
        }
        .onAppear {
            text = view.query
            DispatchQueue.main.async { focused = true }
        }
        .onChange(of: text) { _, value in
            if view.searched, value.trimmingCharacters(in: .whitespacesAndNewlines) != view.query { model.command("clear", value) }
        }
    }

    private func search() {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty { model.command("query", query) }
    }
}

private struct SocialFeedHeader: View {
    let model: SocialModel
    let view: SocialView
    @Environment(\.openfyColors) private var colors
    @Environment(\.locale) private var locale

    private var privacy: (title: String, icon: String) {
        if view.pending { return ("Aplicar en todos", "arrow.clockwise") }
        if view.minutes > 0 {
            return (String(format: AppearancePreferences.localized("Privada · %@ min", locale: locale), String(view.minutes)), "eye.slash.fill")
        }
        return ("Sesión privada", "eye.slash")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Lo que escuchan").appFont(.social(17, .bold)).foregroundStyle(colors.text)
                    Text("Últimas 24 horas").appFont(.social(12)).foregroundStyle(colors.secondaryForeground)
                }
                Spacer(minLength: 8)
                MacActionPill(LocalizedStringKey(privacy.title), systemImage: privacy.icon) { model.command(view.pending ? "retry" : "private") }
                    .accessibilityIdentifier("social.private")
            }
            if view.pending {
                hint("Oculta en este equipo. Pendiente de conexión para aplicarla a toda la cuenta.")
            } else if view.minutes > 0 {
                hint("Tu actividad está oculta en todos los equipos y en Discord. El historial personal sigue activo.")
            }
            if view.locked {
                MacActionPill("Desbloquear biblioteca privada", systemImage: "lock") { model.command("backup") }
            } else if view.sync {
                MacActionPill("Revisar sincronización pendiente", systemImage: "exclamationmark.arrow.triangle.2.circlepath") { model.command("backup") }
            }
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    tab("friends", "Amigos")
                    tab("incoming", "Solicitudes", count: view.incoming)
                    tab("followers", "Seguidores")
                    tab("following", "Siguiendo")
                }
            }
            .scrollIndicators(.never)
        }
    }

    private func hint(_ text: LocalizedStringKey) -> some View {
        Text(text).appFont(.social(12)).foregroundStyle(colors.secondaryForeground).fixedSize(horizontal: false, vertical: true)
    }

    private func tab(_ route: String, _ title: LocalizedStringKey, count: Int = 0) -> some View {
        let active = view.route == route
        return Button { model.command(route) } label: {
            HStack(spacing: 5) {
                Text(title)
                if count > 0 { Text(verbatim: String(count)).monospacedDigit() }
            }
            .appFont(.social(12.5, .semibold))
            .foregroundStyle(active ? colors.onAccent : colors.text)
            .padding(.horizontal, 12).frame(height: 30)
            .background(RoundedRectangle(cornerRadius: colors.style == .minimal ? 4 : 15, style: .continuous)
                .fill(active ? colors.accent : colors.text.opacity(0.09)))
            .contentShape(Rectangle())
        }
        .buttonStyle(OpenfyPressButtonStyle())
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier("social.tab.\(route)")
    }
}

private struct SocialPeople: View {
    let model: SocialModel
    let view: SocialView
    @Environment(\.openfyColors) private var colors

    var body: some View {
        if view.rows.isEmpty {
            if !view.lost { empty.padding(.top, 10) }
        } else {
            ForEach(view.rows) { person in
                SocialRow(model: model, person: person, route: view.route)
            }
        }
    }

    @ViewBuilder private var empty: some View {
        switch view.route {
        case "search":
            if view.searched { message("Sin coincidencias", "Prueba con el @usuario exacto.") }
        case "friends":
            VStack(alignment: .leading, spacing: 12) {
                message("Encuentra a tu gente", "Cuando dos personas se siguen, aparecen aquí como amigas.")
                HStack(spacing: 8) {
                    MacActionPill("Buscar personas", systemImage: "magnifyingglass", style: .primary) { model.command("search") }
                    MacActionPill("Conectar cerca") { model.command("near") }
                }
            }
        case "incoming": message("No tienes solicitudes pendientes", nil)
        default: message("Todavía no hay personas aquí", nil)
        }
    }

    private func message(_ title: LocalizedStringKey, _ detail: LocalizedStringKey?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).appFont(.social(15, .semibold)).foregroundStyle(colors.text)
            if let detail { Text(detail).appFont(.social(12.5)).foregroundStyle(colors.secondaryForeground) }
        }
    }
}

private struct SocialRow: View {
    let model: SocialModel
    let person: SocialPerson
    let route: String
    @State private var hovering = false
    @Environment(\.openfyColors) private var colors
    @Environment(\.locale) private var locale

    private func line(_ song: YouTubeSong) -> String { ([song.title] + [song.artists.joined(separator: ", ")]).filter { !$0.isEmpty }.joined(separator: " · ") }

    private var detail: String {
        if let now = person.now { return line(now) }
        if let last = person.last {
            return String(format: AppearancePreferences.localized("Última escucha · %@", locale: locale), line(last))
        }
        return person.online ? AppearancePreferences.localized("En línea", locale: locale) : "@" + person.handle
    }

    var body: some View {
        HStack(spacing: 10) {
            Button { model.command("profile", person.id) } label: {
                HStack(spacing: 11) {
                    SocialPersonAvatar(model: model, person: person, size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Text(verbatim: person.name).appFont(.social(14, .semibold)).foregroundStyle(colors.text).lineLimit(1)
                            if person.isPrivate {
                                Image(systemName: "lock.fill").font(.system(size: 9)).foregroundStyle(colors.secondaryForeground)
                                    .accessibilityLabel(Text("Privada"))
                            }
                        }
                        Text(verbatim: detail).appFont(.social(12.5)).foregroundStyle(colors.secondaryForeground).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(Text("Ver perfil"))
            actions
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: colors.style == .minimal ? 2 : 12, style: .continuous)
            .fill(colors.text.opacity(hovering ? 0.07 : 0)))
        .padding(.horizontal, -8)
        .onHover { hovering = $0 }
        .contextMenu {
            Button("Ver perfil") { model.command("profile", person.id) }
            if person.now != nil || person.last != nil { Button("Escuchar canción", action: listen) }
        }
    }

    private func listen() { model.command(person.now != nil ? "now" : "last", person.id) }

    @ViewBuilder private var actions: some View {
        if route == "incoming" {
            MacActionPill("Aceptar", style: .primary) { model.command("accept", person.id) }
            SocialIconButton(systemImage: "xmark", label: "Descartar") { model.command("reject", person.id) }
        } else if person.now != nil || person.last != nil {
            SocialIconButton(systemImage: "play.fill", label: "Escuchar canción", action: listen)
        } else if route == "search", !person.rel.mine, !person.rel.follower {
            let follow = SocialRules.follow(person)
            MacActionPill(LocalizedStringKey(follow.title)) { model.command(follow.command, person.id) }
        }
    }
}
