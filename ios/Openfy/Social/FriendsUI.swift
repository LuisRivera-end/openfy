#if os(iOS)
import SwiftUI

/// Colours of one Friends surface: the app theme, or the palette of the visible profile.
/// Twin of FriendsColors in FriendsUi.kt.
struct FriendsColors: Equatable {
    var bg: Color, top: Color, surface: Color, lift: Color, text: Color, muted: Color, hair: Color, accent: Color, onAccent: Color
    var light: Bool

    var danger: Color { Color(openfyHex: light ? "#b4232a" : "#ff807e") }
    /// The side panel borrows the profile colours. Its accent is the text so that it reads over any banner.
    var drawer: FriendsColors {
        var next = self
        next.surface = top
        next.accent = text
        next.onAccent = bg
        return next
    }

    init(_ app: OpenfyColors) {
        bg = app.bg; top = app.surface; surface = app.surface; lift = app.raised; text = app.text; muted = app.textMuted
        hair = app.line; accent = app.accent; onAccent = app.onAccent; light = !app.isDark
    }

    init?(theme: [String: String]?) {
        guard let theme else { return nil }
        func color(_ name: String) -> Color? { theme[name].flatMap(Self.parse) }
        guard let bg = color("--of-bg"), let top = color("--of-top"), let surface = color("--of-surface"), let lift = color("--of-lift"),
              let text = color("--text"), let muted = color("--of-muted"), let hair = color("--of-hair"),
              let accent = color("--of-accent"), let ink = color("--of-ink") else { return nil }
        self.bg = bg; self.top = top; self.surface = surface; self.lift = lift; self.text = text; self.muted = muted
        self.hair = hair; self.accent = accent; onAccent = ink; light = theme["colorScheme"] == "light"
    }

    static func parse(_ value: String) -> Color? {
        var hex = value.hasPrefix("#") ? String(value.dropFirst()) : value
        if hex.count == 3 { hex = hex.map { "\($0)\($0)" }.joined() }
        guard hex.count == 6 || hex.count == 8, UInt64(hex, radix: 16) != nil else { return nil }
        return Color(openfyHex: hex)
    }

    /// Same variables for a form page that opens over these colours.
    static func css(_ theme: [String: String], drawer: Bool) -> [String: String] {
        guard drawer else { return theme }
        var next = theme
        next["--of-surface"] = theme["--of-top"]
        next["--of-drawer-end"] = theme["--of-bg"]
        next["--of-accent"] = theme["--text"]
        next["--of-ink"] = theme["--of-bg"]
        return next
    }
}

extension Color {
    /// `#rrggbb` for the local forms.
    var friendsHex: String? {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a) else { return nil }
        func byte(_ value: CGFloat) -> Int { Int((min(1, max(0, value)) * 255).rounded()) }
        return String(format: "#%02x%02x%02x", byte(r), byte(g), byte(b))
    }
}

/// Shape and material of the active style. The colours always come from the surface.
private struct FriendsControl: ViewModifier {
    @Environment(\.openfyColors) private var app
    let colors: FriendsColors
    let fill: Color
    let primary: Bool
    let round: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: app.style == .minimal ? 4 : round, style: .continuous)
        switch app.style {
        case .minimal:
            content.background(shape.fill(primary ? fill : .clear)).overlay(shape.strokeBorder(primary ? .clear : colors.hair, lineWidth: 1))
        case .glass:
            content.background(shape.fill(fill))
                .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.2), colors.hair], startPoint: .top, endPoint: .bottom), lineWidth: 1))
        case .clay:
            // The relief follows the light of this surface, which a profile can set against the app.
            let clay = colors.light == !app.isDark ? app.clay : nil
            let high = clay?.highlight ?? .white.opacity(colors.light ? 0.75 : 0.16)
            let low = clay?.shade ?? .black.opacity(colors.light ? 0.10 : 0.34)
            content.background {
                shape.fill(fill)
                    .shadow(color: clay?.dropContact ?? .black.opacity(colors.light ? 0.14 : 0.34), radius: 2, y: 1.5)
                    .shadow(color: clay?.dropAmbient ?? .black.opacity(colors.light ? 0.10 : 0.24), radius: 6, y: 3)
            }
            .overlay(shape.strokeBorder(LinearGradient(colors: [high, .clear, low], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.25))
        case .classic:
            content.background(shape.fill(fill))
        }
    }
}

private struct FriendsShape: ViewModifier {
    @Environment(\.openfyColors) private var app
    let round: CGFloat, fill: Color, line: Color?
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: app.style == .minimal ? 4 : round, style: .continuous)
        content.background(shape.fill(fill)).clipShape(shape)
            .overlay { if let line { shape.strokeBorder(line, lineWidth: 1) } }
            .contentShape(shape)
    }
}

extension View {
    func friendsControl(_ colors: FriendsColors, fill: Color, primary: Bool = false, round: CGFloat = 100) -> some View {
        modifier(FriendsControl(colors: colors, fill: fill, primary: primary, round: round))
    }
    func friendsShape(_ round: CGFloat, fill: Color = .clear, line: Color? = nil) -> some View {
        modifier(FriendsShape(round: round, fill: fill, line: line))
    }
    func friendsFont(_ size: CGFloat, bold: Bool = false) -> some View {
        font(OpenfyType.font(size: size, weight: bold ? .bold : .regular, relativeTo: size >= 20 ? .title2 : size >= 15 ? .body : .footnote))
    }
}

/// Friends texts stay in Spanish on every platform, like the forms and the messages of the service.
struct FriendsText: View {
    let text: String, color: Color, size: CGFloat
    var bold = false
    var lines: Int?

    init(_ text: String, _ color: Color, _ size: CGFloat, bold: Bool = false, lines: Int? = nil) {
        self.text = text
        self.color = color
        self.size = size
        self.bold = bold
        self.lines = lines
    }

    var body: some View {
        Text(verbatim: text).friendsFont(size, bold: bold).tracking(bold && size >= 18 ? -0.03 * size : 0)
            .foregroundStyle(color).lineLimit(lines)
    }
}

struct FriendsButton: View {
    let label: String
    let colors: FriendsColors
    var icon: String?
    var primary = false
    var wide = false
    var ink: Color?
    let action: () -> Void

    var body: some View {
        let ink = self.ink ?? (primary ? colors.onAccent : colors.text)
        Button(action: action) {
            HStack(spacing: 8) {
                if let icon { Image(systemName: icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(ink).accessibilityHidden(true) }
                FriendsText(label, ink, 14, bold: true, lines: 2).multilineTextAlignment(.center)
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
            .frame(maxWidth: wide ? .infinity : nil, minHeight: 40)
            .friendsControl(colors, fill: primary ? colors.accent : colors.lift, primary: primary)
            .frame(minHeight: Theme.Size.minTouchTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(FriendsPress())
    }
}

struct FriendsPress: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(!enabled ? 0.52 : configuration.isPressed ? 0.7 : 1)
    }
}

/// Square button with an accessible name.
struct FriendsIcon: View {
    let icon: String, label: String
    let colors: FriendsColors
    var flat = false
    var selected = false
    var ink: Color?
    var size: CGFloat = 36
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            FriendsGlyph(icon: icon, colors: colors, flat: flat, selected: selected, ink: ink, size: size)
        }
        .buttonStyle(FriendsPress())
        .accessibilityLabel(Text(verbatim: label))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct FriendsGlyph: View {
    let icon: String
    let colors: FriendsColors
    var flat = false
    var selected = false
    var ink: Color?
    var size: CGFloat = 36

    var body: some View {
        let image = Image(systemName: icon).font(.system(size: 17, weight: .medium))
            .foregroundStyle(ink ?? (selected ? colors.onAccent : flat ? colors.muted : colors.text))
            .frame(width: size, height: size)
        Group {
            if flat { image.background(Circle().fill(selected ? colors.accent : .clear)) }
            else { image.friendsControl(colors, fill: selected ? colors.accent : colors.lift, primary: selected) }
        }
        .frame(minWidth: Theme.Size.minTouchTarget, minHeight: Theme.Size.minTouchTarget)
        .contentShape(Rectangle())
    }
}

struct FriendFace: View {
    let social: SocialSession
    let owner: String, name: String, avatar: String?, color: String?
    let size: CGFloat

    private var large: Bool { size > 60 }

    var body: some View {
        let image = avatar.flatMap { social.faces[SocialSession.faceKey(owner, $0, large: large)] }
        ZStack {
            (color.flatMap(FriendsColors.parse) ?? Color(openfyHex: "#29976e"))
            LinearGradient(colors: [.white.opacity(0.086), .black.opacity(0.467)], startPoint: .topLeading, endPoint: .bottomTrailing)
            if let image { Image(uiImage: image).resizable().scaledToFill() }
            else { Text(verbatim: Person.initial(name)).font(.system(size: size * 0.4, weight: .bold)).foregroundStyle(.white) }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
        .task(id: [owner, avatar ?? "", String(image == nil), String(social.visit)]) {
            if let avatar, image == nil { social.wantFace(owner, avatar, large: large) }
        }
    }
}

struct FriendsNotices: View {
    let social: SocialSession, view: FriendsView, colors: FriendsColors

    var body: some View {
        if view.lost { notice("Reconectando con Amigos… El contenido compartido volverá cuando se confirme el acceso.") }
        if view.paused {
            notice("Se alcanzó el límite diario de actividad. Tus escuchas siguen en este equipo. La publicación se reanudará mañana a las 00:00 UTC.")
        }
        if !view.error.isEmpty { notice(view.error, error: true) { social.command("dismiss") } }
        if social.clipFailed, view.profilePage, !view.drawer {
            notice("No se pudo escuchar el fragmento.", error: true) { social.clipFailed = false }
        }
        if !view.notice.isEmpty { notice(view.notice) { social.command("dismiss") } }
    }

    private func notice(_ text: String, error: Bool = false, dismiss: (() -> Void)? = nil) -> some View {
        let ink = error ? Color(openfyHex: "#fff2f2") : colors.text
        return HStack(spacing: 4) {
            FriendsText(text, ink, 14).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 12)
            if let dismiss { FriendsIcon(icon: "xmark", label: "Cerrar aviso", colors: colors, flat: true, ink: ink, action: dismiss) }
        }
        .padding(.leading, 16).padding(.trailing, dismiss == nil ? 16 : 4)
        .friendsShape(13, fill: error ? Color(openfyHex: "#512a31") : colors.lift)
        .padding(.bottom, 12)
        .onAppear { AccessibilityNotification.Announcement(text).post() }
        .id(text)
    }
}

extension View {
    /// Keep this text in step with SignOutDialog.vue and ConfirmSignOutAsync on Windows.
    func signOutDialog(_ shown: Binding<Bool>, _ social: SocialSession) -> some View {
        alert(Text(verbatim: "¿Cerrar sesión?"), isPresented: shown) {
            Button(role: .destructive) { social.signOut() } label: { Text(verbatim: "Cerrar sesión") }
            Button(role: .cancel) {} label: { Text(verbatim: "Cancelar") }
        } message: {
            Text(verbatim: "Tu música y tus descargas seguirán en este dispositivo. Para volver a usar tu cuenta tendrás que iniciar sesión.")
        }
    }
}
#endif
