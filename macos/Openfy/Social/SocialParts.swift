import AppKit
import SwiftUI

extension Theme.Typography {
    static func social(_ size: CGFloat, _ emphasis: OpenfyFontWeight = .regular) -> Theme.Typography {
        Theme.Typography(size: size, relativeTo: .body, emphasis: emphasis)
    }
}

struct SocialAvatar: View {
    let image: NSImage?
    let name: String
    let color: String?
    let size: CGFloat
    var online = false

    private var initials: String {
        name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
    }

    var body: some View {
        ZStack {
            Circle().fill(Color(openfyHex: color ?? "#30343B", fallback: .gray))
            Text(verbatim: initials)
                .font(.system(size: size * 0.36, weight: .semibold))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.35), radius: 1)
            if let image {
                Image(nsImage: image).resizable().interpolation(.high).scaledToFill()
                    .frame(width: size, height: size).clipShape(Circle())
            }
        }
        .frame(width: size, height: size)
        .overlay(alignment: .bottomTrailing) {
            if online {
                Circle().fill(Color(openfyHex: "#2FD775"))
                    .frame(width: max(9, size * 0.2), height: max(9, size * 0.2))
                    .overlay(Circle().strokeBorder(.black.opacity(0.35), lineWidth: 1))
            }
        }
        .accessibilityHidden(true)
    }
}

/// An avatar that asks the session for its picture when it appears.
struct SocialPersonAvatar: View {
    let model: SocialModel
    let person: SocialPerson
    let size: CGFloat

    private struct Request: Equatable { let id: String?; let round: Int }

    var body: some View {
        SocialAvatar(image: model.avatar(person), name: person.name, color: person.color, size: size, online: person.online)
            .task(id: Request(id: person.avatar, round: model.mediaRound)) {
                model.requestPicture("avatar", owner: person.id, id: person.avatar)
            }
    }
}

struct SocialIconButton: View {
    let systemImage: String
    let label: LocalizedStringKey
    var size: CGFloat = 32
    var identifier = ""
    let action: () -> Void
    @Environment(\.openfyColors) private var colors
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: size * 0.44, weight: .medium))
                .foregroundStyle(colors.text)
                .frame(width: size, height: size)
                .background(Circle().fill(colors.text.opacity(hovering ? 0.10 : 0)))
                .contentShape(Circle())
        }
        .buttonStyle(OpenfyPressButtonStyle())
        .onHover { hovering = $0 }
        .help(label)
        .accessibilityLabel(Text(label))
        .accessibilityIdentifier(identifier)
    }
}

struct SocialNotice: View {
    let text: Text
    var isError = false
    var close: (() -> Void)?
    @Environment(\.openfyColors) private var colors

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            text.appFont(.social(12.5)).foregroundStyle(isError ? colors.danger : colors.text)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let close { SocialIconButton(systemImage: "xmark", label: "Cerrar aviso", size: 24, action: close) }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(colors.text.opacity(0.08)))
        .accessibilityElement(children: .contain)
    }
}

struct SocialNotices: View {
    let model: SocialModel
    let view: SocialView
    @Environment(\.locale) private var locale

    /// Plain text: the message of a service never becomes a link.
    private func message(_ text: String) -> Text { Text(verbatim: AppearancePreferences.localized(text, locale: locale)) }

    var body: some View {
        if view.lost {
            SocialNotice(text: Text("Reconectando con Amigos… El contenido compartido volverá cuando se confirme el acceso."))
        }
        if view.paused {
            SocialNotice(text: Text("Se alcanzó el límite diario de actividad. La publicación se reanudará mañana a las 00:00 UTC."))
        }
        if !view.error.isEmpty {
            SocialNotice(text: message(view.error), isError: true) { model.command("dismiss") }
        }
        if !view.notice.isEmpty {
            SocialNotice(text: message(view.notice)) { model.command("dismiss") }
        }
    }
}

struct SocialFailure: View {
    let retry: () -> Void
    let close: () -> Void
    @Environment(\.openfyColors) private var colors

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "person.2").font(.system(size: 30)).foregroundStyle(colors.secondaryForeground).accessibilityHidden(true)
            Text("No se pudo abrir Amigos.").appFont(.social(15, .semibold)).foregroundStyle(colors.text)
            HStack(spacing: 10) {
                MacActionPill("Reintentar", style: .primary, action: retry)
                MacActionPill("Cerrar", action: close)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Questions that interrupt: sharing a link, reporting, blocking and signing out.
enum SocialDialogs {
    @MainActor private static func ask(_ alert: NSAlert, _ answer: @escaping (NSApplication.ModalResponse) -> Void) {
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow else { return }
        alert.beginSheetModal(for: window, completionHandler: answer)
    }

    @MainActor private static func alert(_ title: String, _ detail: String = "", buttons: [String]) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        for button in buttons { alert.addButton(withTitle: DesktopText.localized(button)) }
        return alert
    }

    @MainActor static func share(_ title: String, link: String) {
        let alert = alert(DesktopText.localized(title), buttons: ["Copiar enlace", "Cerrar"])
        let field = NSTextField(wrappingLabelWithString: link)
        field.isSelectable = true
        field.frame = NSRect(x: 0, y: 0, width: 320, height: min(120, field.sizeThatFits(NSSize(width: 320, height: 400)).height))
        alert.accessoryView = field
        ask(alert) { if $0 == .alertFirstButtonReturn { PlatformActions.copy(link) } }
    }

    @MainActor static func report(_ send: @escaping (String) -> Void) {
        let alert = alert(DesktopText.localized("Denunciar contenido"),
                          DesktopText.localized("Describe el problema sin incluir tus datos personales."),
                          buttons: ["Enviar denuncia", "Cancelar"])
        let scroll = NSTextView.scrollableTextView()
        scroll.frame = NSRect(x: 0, y: 0, width: 320, height: 90)
        scroll.borderType = .bezelBorder
        alert.accessoryView = scroll
        let text = scroll.documentView as? NSTextView
        text?.isRichText = false
        text?.font = .systemFont(ofSize: NSFont.systemFontSize)
        text?.setAccessibilityLabel(DesktopText.localized("Describe el problema sin incluir tus datos personales."))
        let button = alert.buttons[0]
        button.isEnabled = false
        let observer = NotificationCenter.default.addObserver(forName: NSText.didChangeNotification, object: text, queue: .main) { _ in
            MainActor.assumeIsolated {
                let count = text?.string.trimmingCharacters(in: .whitespacesAndNewlines).utf16.count ?? 0
                button.isEnabled = (3...400).contains(count)
            }
        }
        alert.window.initialFirstResponder = text
        ask(alert) { answer in
            NotificationCenter.default.removeObserver(observer)
            let reason = text?.string.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if answer == .alertFirstButtonReturn, (3...400).contains(reason.utf16.count) { send(reason) }
        }
    }

    @MainActor static func block(_ handle: String, _ confirm: @escaping () -> Void) {
        let alert = alert(String(format: DesktopText.localized("Bloquear a %@"), "@" + handle),
                          DesktopText.localized("Ambos dejarán de verse con estas cuentas. Se eliminarán los seguimientos y las solicitudes. Lo publicado para invitados seguirá visible sin sesión."),
                          buttons: ["Confirmar bloqueo", "Cancelar"])
        alert.buttons[0].hasDestructiveAction = true
        ask(alert) { if $0 == .alertFirstButtonReturn { confirm() } }
    }

    @MainActor static func signOut(_ model: SocialModel) {
        let alert = alert(DesktopText.localized("¿Cerrar sesión?"),
                          DesktopText.localized("Tu música y tus descargas seguirán en este dispositivo. Para volver a usar tu cuenta tendrás que iniciar sesión."),
                          buttons: ["Cerrar sesión", "Cancelar"])
        alert.buttons[0].hasDestructiveAction = true
        ask(alert) { if $0 == .alertFirstButtonReturn { model.signOut() } }
    }
}
