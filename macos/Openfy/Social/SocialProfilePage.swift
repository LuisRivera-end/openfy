import SwiftUI

/// A profile, one's own or someone else's.
struct SocialProfilePage: View {
    let model: SocialModel
    let view: SocialView
    let person: SocialPerson
    /// The name has gone under the toolbar.
    let onScroll: (Double) -> Void

    @State private var width: CGFloat = 900
    @State private var paused = false
    @Environment(\.openfyColors) private var colors
    @Environment(\.openfyShellBottomInset) private var bottomInset
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale

    private var mine: Bool { person.rel.mine }
    private var isNarrow: Bool { width <= 580 }
    private var stacks: Bool { width < (mine ? 820 : 1000) }
    private var padding: CGFloat { min(max(width * 0.03, 14), 36) }
    private var bannerHeight: CGFloat { min(max(width / 3, 208), 560) }
    private var portrait: CGFloat { isNarrow ? 86 : min(max(width * 0.12, 86), 130) }
    private var banner: SocialBanner? { model.banner.flatMap { $0.owner == person.id && $0.id == person.banner ? $0 : nil } }
    private var moves: Bool { model.foreground && !paused && !view.showsPanel }
    private func text(_ key: String, _ values: CVarArg...) -> String {
        String(format: AppearancePreferences.localized(key, locale: locale), arguments: values)
    }

    private struct BannerRequest: Equatable { let owner: String; let id: String?; let round: Int }

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 0) {
                cover
                VStack(alignment: .leading, spacing: 24) {
                    header.padding(.top, -(isNarrow ? 26 : 48))
                    SocialNotices(model: model, view: view)
                    about
                    sections
                }
                .padding(.horizontal, padding)
                .padding(.bottom, bottomInset + 34)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .task(id: BannerRequest(owner: person.id, id: person.banner, round: model.mediaRound)) {
            model.requestPicture("banner", owner: person.id, id: person.banner)
        }
        .onChange(of: banner?.still, initial: true) { _, still in
            if let still { paused = still }
        }
        .onChange(of: person.id) { paused = reduceMotion }
        .onAppear { paused = reduceMotion }
        .accessibilityIdentifier("social.profile")
    }

    // MARK: - Banner

    private var cover: some View {
        ZStack {
            LinearGradient(colors: [Color(openfyHex: person.mood?.color ?? person.color ?? "#30343B"), Color(openfyHex: "#11171F")],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            if let banner {
                SocialBannerView(banner: banner, playing: moves)
            } else {
                SocialOrbit(mood: person.mood, moving: moves)
            }
            LinearGradient(stops: [
                .init(color: Color(openfyHex: "#08090D88"), location: 0), .init(color: Color(openfyHex: "#08090D00"), location: 0.42),
                .init(color: Color(openfyHex: "#08090D00"), location: 0.65), .init(color: Color(openfyHex: "#08090D30"), location: 1),
            ], startPoint: .top, endPoint: .bottom)
        }
        .frame(height: bannerHeight)
        .frame(maxWidth: .infinity)
        .clipped()
        .accessibilityHidden(true)
        .overlay(alignment: .topTrailing) {
            coverActions.padding(.top, ShellMetrics.toolbarHeight + 12).padding(.trailing, padding)
        }
        .overlay(alignment: .bottomTrailing) {
            if (person.frames ?? 0) > 1 || banner?.moves == true || person.banner == nil && person.mood?.effect != "still" {
                round(paused ? "play.fill" : "pause.fill", paused ? "Reproducir animación" : "Pausar animación") {
                    // A still picture was all that reduced motion asked for: the rest arrives on request.
                    if paused, banner?.still == true { model.requestPicture("banner", owner: person.id, id: person.banner, moving: true) }
                    paused.toggle()
                }
                .padding(.trailing, padding).padding(.bottom, 14)
            }
        }
    }

    private var coverActions: some View {
        HStack(spacing: 8) {
            round("person.2", "Amigos") { model.command("friends") }
            round("magnifyingglass", "Buscar personas") { model.command("search") }
            if view.signed {
                round("dot.radiowaves.left.and.right", "Conectar cerca") { model.command("near") }
                if mine { round("square.and.arrow.up.on.square", "Compartir playlist") { model.command("share") } }
                else { round("person.crop.circle", "Mi perfil") { model.command("mine") } }
            } else {
                round("person.crop.circle.badge.plus", "Entrar") { model.command("auth") }
            }
        }
    }

    private func round(_ icon: String, _ label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 15, weight: .medium)).foregroundStyle(.white)
                .frame(width: 38, height: 38)
                .background(Circle().fill(Color(openfyHex: "#0E10168C")))
                .overlay(Circle().strokeBorder(.white.opacity(0.2), lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(OpenfyPressButtonStyle())
        .help(label)
        .accessibilityLabel(Text(label))
    }

    // MARK: - Header

    private var header: some View {
        let layout = stacks ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
            : AnyLayout(HStackLayout(alignment: .bottom, spacing: 18))
        return layout {
            HStack(alignment: .bottom, spacing: isNarrow ? 12 : 18) {
                SocialPersonAvatar(model: model, person: person, size: portrait)
                    .padding(5)
                    .background(Circle().fill(colors.bg))
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 7) {
                        Text(verbatim: person.name)
                            .appFont(.social(isNarrow ? 24 : min(max(width * 0.03, 28), 44), .bold))
                            .foregroundStyle(colors.text).lineLimit(2).minimumScaleFactor(0.7)
                            .accessibilityAddTraits(.isHeader)
                        if person.isPrivate {
                            Image(systemName: "lock.fill").font(.system(size: 14)).foregroundStyle(colors.secondaryForeground)
                                .help("Perfil privado").accessibilityLabel(Text("Perfil privado"))
                        }
                    }
                    Text(verbatim: "@" + person.handle).appFont(.social(13.5)).foregroundStyle(colors.secondaryForeground)
                        .textSelection(.enabled)
                }
                .padding(.bottom, 8)
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .scrollView).maxY } action: { bottom in
                    onScroll(Double(min(max((ShellMetrics.toolbarHeight + 60 - bottom) / 48, 0), 1)))
                }
            }
            if !stacks { Spacer(minLength: 8) }
            actions.padding(.bottom, stacks ? 0 : 10)
        }
    }

    private var actions: some View {
        HStack(spacing: 8) {
            if mine {
                MacActionPill("Editar perfil", systemImage: "pencil", style: .primary) { model.command("edit") }
                    .accessibilityIdentifier("social.edit")
            } else {
                let follow = SocialRules.follow(person)
                MacActionPill(LocalizedStringKey(follow.title), style: follow.command == "follow" ? .primary : .secondary) {
                    model.command(follow.command, person.id)
                }
                .accessibilityIdentifier("social.follow")
            }
            SocialIconButton(systemImage: "arrow.clockwise", label: "Actualizar perfil") {
                model.command(mine ? "mine" : "profile", mine ? "" : person.id)
            }
            if let link = person.link {
                SocialIconButton(systemImage: "square.and.arrow.up", label: "Compartir perfil") { SocialDialogs.share("Compartir perfil", link: link) }
            }
            if !mine, view.signed {
                Menu {
                    if person.rel.follows { Button("Retirar seguidor") { model.command("remove", person.id) } }
                    Button("Denunciar perfil") { report("profile") }
                    if person.avatar != nil { Button("Denunciar foto") { report("avatar") } }
                    if person.banner != nil { Button("Denunciar banner") { report("banner") } }
                    Divider()
                    Button("Bloquear", role: .destructive) { SocialDialogs.block(person.handle) { model.command("block", person.id) } }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 14, weight: .semibold)).foregroundStyle(colors.text)
                        .frame(width: 32, height: 32).contentShape(Circle())
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .help("Opciones de perfil")
                .accessibilityLabel(Text("Opciones de perfil"))
            }
        }
    }

    private func report(_ kind: String) {
        let id = person.id
        SocialDialogs.report { model.command("report", id, kind: kind, data: $0) }
    }

    // MARK: - About

    @ViewBuilder private var about: some View {
        if let bio = person.bio, !bio.isEmpty {
            Text(verbatim: bio).appFont(.social(14.5)).foregroundStyle(colors.text).textSelection(.enabled)
                .frame(maxWidth: 680, alignment: .leading)
        }
        if let song = person.anthem {
            SocialAnthem(song: song, playing: model.preview.key == "page") { model.toggleAnthem() }
        }
        HStack(spacing: 18) {
            if let count = person.followerCount { stat(text(count == 1 ? "%@ seguidor" : "%@ seguidores", count.formatted())) }
            if let count = person.followingCount { stat(text("%@ siguiendo", count.formatted())) }
            if person.rel.friend { stat(text("Amigos")) }
            if person.online {
                HStack(spacing: 6) {
                    Circle().fill(Color(openfyHex: "#2FD775")).frame(width: 8, height: 8).accessibilityHidden(true)
                    stat(text("En línea"))
                }
            }
        }
        if mine {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    MacActionPill("Privacidad", systemImage: "hand.raised") { model.command("privacy") }
                    MacActionPill("Biblioteca privada", systemImage: "lock.icloud") { model.command("backup") }
                    MacActionPill("Cuenta", systemImage: "person.badge.key") { model.command("account") }
                    if view.moderator { MacActionPill("Revisar denuncias", systemImage: "flag") { model.command("moderation") } }
                }
            }
            .scrollIndicators(.never)
        }
    }

    private func stat(_ text: String) -> some View {
        Text(verbatim: text).appFont(.social(13, .semibold)).foregroundStyle(colors.secondaryForeground)
    }

    // MARK: - Music

    @ViewBuilder private var sections: some View {
        if !person.rel.approved, !mine {
            VStack(alignment: .leading, spacing: 4) {
                Label("Esta cuenta es privada", systemImage: "lock.fill").appFont(.social(17, .bold)).foregroundStyle(colors.text)
                Text("Solicita seguirla para ver la música que comparte con sus seguidores.")
                    .appFont(.social(13.5)).foregroundStyle(colors.secondaryForeground)
            }
        } else {
            if let now = person.now { section("Escuchando ahora") { song(now, "now") } }
            if let last = person.last, last.videoId != person.now?.videoId {
                section("Última canción escuchada") { song(last, "last") }
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    title("Playlists compartidas")
                    Spacer(minLength: 8)
                    if mine { MacActionPill("Compartir playlist", systemImage: "plus") { model.command("share") } }
                }
                if person.lists.isEmpty {
                    Text("Todavía no hay playlists para mostrar.").appFont(.social(13.5)).foregroundStyle(colors.secondaryForeground)
                }
                ForEach(person.lists) { list in
                    SocialListRow(list: list) { model.command("playlist", list.id) }
                }
            }
        }
        if mine {
            MacActionPill("Cerrar sesión", systemImage: "rectangle.portrait.and.arrow.right", style: .destructive) { SocialDialogs.signOut(model) }
                .accessibilityIdentifier("social.signout")
        }
    }

    private func title(_ key: LocalizedStringKey) -> some View {
        Text(key).appFont(.social(18, .bold)).foregroundStyle(colors.text).accessibilityAddTraits(.isHeader)
    }

    private func section(_ key: LocalizedStringKey, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) { title(key); content() }
    }

    private func song(_ song: YouTubeSong, _ command: String) -> some View {
        SocialMediaRow(source: SocialRules.cover(song), title: song.title, detail: song.artists.joined(separator: ", "),
                       icon: "play.fill", label: "Escuchar canción") { model.command(command, person.id) }
    }
}

private struct SocialMediaRow: View {
    let source: String
    let title: String
    let detail: String
    let icon: String
    let label: LocalizedStringKey
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.openfyColors) private var colors

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                ArtworkView(source: source, resolution: .sized(44), cornerRadius: min(colors.radii.art, 10)).frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title).appFont(.social(14, .semibold)).foregroundStyle(colors.text).lineLimit(1)
                    Text(verbatim: detail).appFont(.social(12.5)).foregroundStyle(colors.secondaryForeground).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: icon).font(.system(size: 13, weight: .semibold)).foregroundStyle(colors.text)
                    .frame(width: 28).opacity(hovering ? 1 : 0.6).accessibilityHidden(true)
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: min(colors.radii.card, 14), style: .continuous)
                .fill(colors.text.opacity(hovering ? 0.10 : 0.05)))
            .contentShape(Rectangle())
        }
        .buttonStyle(OpenfyPressButtonStyle())
        .onHover { hovering = $0 }
        .accessibilityLabel(Text(verbatim: title + ", " + detail))
        .accessibilityHint(Text(label))
    }
}

private struct SocialListRow: View {
    let list: SocialList
    let open: () -> Void
    @Environment(\.locale) private var locale

    var body: some View {
        HStack(spacing: 6) {
            SocialMediaRow(source: list.firstVideo.map(SocialRules.cover(video:)) ?? "", title: list.name,
                           detail: String(format: AppearancePreferences.localized(list.count == 1 ? "%@ canción" : "%@ canciones", locale: locale), list.count.formatted()),
                           icon: "chevron.right", label: "Abrir playlist", action: open)
            if let link = list.link {
                SocialIconButton(systemImage: "square.and.arrow.up", label: "Compartir playlist") { SocialDialogs.share("Compartir playlist", link: link) }
            }
        }
    }
}

/// The profile song: one click plays the chosen 30 seconds, another stops them.
struct SocialAnthem: View {
    let song: YouTubeSong
    let playing: Bool
    let action: () -> Void
    @Environment(\.openfyColors) private var colors

    private var detail: String {
        let seconds = min(song.duration ?? Double(SocialWire.clipSeconds), Double(SocialWire.clipSeconds))
        return song.artists.joined(separator: ", ") + " · \(Int(seconds)) s"
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                ArtworkView(source: SocialRules.cover(song), resolution: .sized(42), cornerRadius: min(colors.radii.art, 9)).frame(width: 42, height: 42)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: song.title).appFont(.social(13.5, .semibold)).foregroundStyle(colors.text).lineLimit(1)
                    Text(verbatim: detail).appFont(.social(12)).foregroundStyle(colors.secondaryForeground).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: playing ? "stop.fill" : "play.fill").font(.system(size: 13, weight: .bold))
                    .foregroundStyle(colors.onAccent).frame(width: 32, height: 32).background(Circle().fill(colors.accent))
            }
            .padding(9)
            .background(RoundedRectangle(cornerRadius: min(colors.radii.card, 16), style: .continuous).fill(colors.text.opacity(0.08)))
            .contentShape(Rectangle())
        }
        .buttonStyle(OpenfyPressButtonStyle())
        .frame(minWidth: 240, maxWidth: 450, alignment: .leading)
        .accessibilityLabel(playing ? Text("Detener fragmento") : Text("Reproducir canción de perfil"))
        .accessibilityValue(Text(verbatim: song.title + ", " + detail))
    }
}
