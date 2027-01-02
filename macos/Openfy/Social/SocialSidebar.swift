import SwiftUI

/// One's own account at the bottom of the sidebar.
struct SidebarSocialIdentity: View {
    let model: SocialModel
    @State private var showsCard = false
    @Environment(\.openfyColors) private var colors
    @Environment(\.locale) private var locale

    private var connected: Bool { model.identity?.connected == true }
    private var title: String {
        model.identity?.name ?? AppearancePreferences.localized(model.signed ? "Mi perfil" : "Iniciar sesión", locale: locale)
    }
    private var detail: String {
        guard let identity = model.identity else {
            return model.signed ? AppearancePreferences.localized("Abrir Amigos", locale: locale) : "Openfy Social"
        }
        return connected ? "@" + identity.handle : AppearancePreferences.localized("Sin conexión", locale: locale)
    }

    var body: some View {
        Button {
            if model.identity == nil { model.open(shortcut: "mine") } else { showsCard.toggle() }
        } label: {
            HStack(spacing: 10) {
                if let identity = model.identity {
                    SocialAvatar(image: model.ownAvatar, name: identity.name, color: identity.color, size: 32)
                        .overlay(alignment: .bottomTrailing) {
                            Circle().fill(connected ? Color(openfyHex: "#31C77B") : colors.statusOffline).frame(width: 9, height: 9)
                                .overlay(Circle().strokeBorder(colors.surface, lineWidth: 1.5))
                        }
                } else {
                    Image(systemName: "person.crop.circle").font(.system(size: 25)).foregroundStyle(colors.secondaryForeground)
                        .frame(width: 32, height: 32)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: title).appFont(.caption.weight(.semibold)).foregroundStyle(colors.text).lineLimit(1)
                    Text(verbatim: detail).appFont(.caption2).foregroundStyle(colors.secondaryForeground).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(OpenfyPressButtonStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: title + ", " + detail))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("social.identity")
        .popover(isPresented: $showsCard, arrowEdge: .trailing) {
            if let identity = model.identity {
                SocialCard(model: model, identity: identity) { showsCard = false }
                    .environment(\.openfyColors, model.baseColors ?? colors)
            }
        }
        .onChange(of: showsCard) { _, open in model.setCard(open) }
        .onChange(of: model.identity?.owner) { showsCard = false }
        .onDisappear { model.setCard(false) }
    }
}

private struct SocialCard: View {
    let model: SocialModel
    let identity: SocialIdentity
    let close: () -> Void
    @Environment(\.openfyColors) private var base

    var body: some View {
        let palette = (model.cardTheme ?? identity.theme).flatMap { SocialPalette.make($0, base: base) }
        let colors = palette?.colors ?? base
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                Color(openfyHex: identity.color ?? "#30343B")
                if let banner = model.ownBanner { Image(nsImage: banner).resizable().scaledToFill() }
            }
            .frame(width: 300, height: 100).clipped().accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .bottom) {
                    SocialAvatar(image: model.ownAvatar, name: identity.name, color: identity.color, size: 64)
                        .padding(4).background(Circle().fill(palette?.top ?? colors.surface))
                    Spacer()
                    Label(identity.visibility == "private" ? "Perfil privado" : "Perfil público",
                          systemImage: identity.visibility == "private" ? "lock.fill" : "globe")
                        .appFont(.caption.weight(.semibold)).foregroundStyle(colors.secondaryForeground)
                }
                .padding(.top, -36)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: identity.name).appFont(.social(21, .bold)).foregroundStyle(colors.text).lineLimit(1)
                    Text(verbatim: "@" + identity.handle).appFont(.social(12.5)).foregroundStyle(colors.secondaryForeground)
                }
                if let bio = identity.bio, !bio.isEmpty {
                    Text(verbatim: bio).appFont(.social(13)).foregroundStyle(colors.text).lineLimit(2)
                }
                if let song = identity.anthem {
                    SocialAnthem(song: song, playing: model.preview.key == "card") { model.toggleCardAnthem() }
                }
                VStack(alignment: .leading, spacing: 2) {
                    row("Ver mi perfil", "person.crop.circle", colors.text) { model.open(shortcut: "mine") }
                    row("Privacidad", "hand.raised", colors.text) { model.open(shortcut: "privacy") }
                    row("Cuenta y sesiones", "person.badge.key", colors.text) { model.open(shortcut: "account") }
                    row("Cerrar sesión", "rectangle.portrait.and.arrow.right", colors.danger) { SocialDialogs.signOut(model) }
                }
                .padding(.horizontal, -8)
            }
            .padding(16)
        }
        .frame(width: 300)
        .background { if let palette { palette.wash } else { colors.surface } }
        .environment(\.openfyColors, colors)
        .environment(\.colorScheme, colors.isDark ? .dark : .light)
        .accessibilityIdentifier("social.card")
    }

    private func row(_ title: LocalizedStringKey, _ icon: String, _ ink: Color, action: @escaping () -> Void) -> some View {
        Button {
            close()
            // The sheet and the page belong to the main window: the popover leaves first.
            DispatchQueue.main.async(execute: action)
        } label: {
            Label(title, systemImage: icon).appFont(.social(13.5, .medium)).foregroundStyle(ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8).frame(minHeight: 32).contentShape(Rectangle())
        }
        .buttonStyle(OpenfyPressButtonStyle())
    }
}

/// What friends are listening to, at the top of Home.
struct SocialHomeSummary: View {
    let model: SocialModel
    @Environment(\.openfyColors) private var colors

    var body: some View {
        if !model.summary.isEmpty {
            Button { model.open() } label: {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Amigos", systemImage: "person.2").appFont(.social(16, .bold)).foregroundStyle(colors.text)
                    ForEach(Array(model.summary.enumerated()), id: \.offset) { _, line in
                        Text(verbatim: line).appFont(.social(13)).foregroundStyle(colors.secondaryForeground).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 18).padding(.vertical, 13)
                .openfySurface(.surface, cornerRadius: colors.radii.card)
                .contentShape(Rectangle())
            }
            .buttonStyle(OpenfyPressButtonStyle())
            .accessibilityIdentifier("social.home")
        }
    }
}
