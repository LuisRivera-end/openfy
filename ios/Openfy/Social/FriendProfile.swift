#if os(iOS)
import SwiftUI

/// Own or visited profile. It stays mounted under the side panel, so its scroll and pause state survive.
struct FriendProfile: View {
    let social: SocialSession, view: FriendsView, colors: FriendsColors
    @State private var width: CGFloat = 390
    @State private var compact = false
    @State private var seen = true
    @State private var leaving = false
    @State private var sharing = false
    @State private var blocking = false
    @State private var report: ReportKind?

    private var narrow: Bool { width <= 580 }
    private var pad: CGFloat { min(36, max(14, width * 0.03)) }

    var body: some View {
        ZStack(alignment: .top) {
            LinearGradient(stops: [.init(color: colors.top, location: 0), .init(color: colors.bg, location: 0.76)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
            if let person = view.profile {
                page(person).id(person.id)
                bar(person)
            } else {
                // The session withdraws everything shared while access is unconfirmed.
                VStack(alignment: .leading, spacing: 16) {
                    FriendsIcon(icon: "arrow.left", label: "Volver", colors: colors) { social.back() }
                    FriendsNotices(social: social, view: view, colors: colors)
                    if !view.lost { ProgressView().tint(colors.accent).frame(maxWidth: .infinity).padding(24) }
                }
                .padding(18)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { if $0 > 0 { width = $0 } }
        .accessibilityIdentifier("friends.profile")
        .signOutDialog($leaving, social)
        .onChange(of: view.profile?.id) { _, _ in sharing = false; blocking = false; report = nil; compact = false; seen = true }
        .alert(Text(verbatim: "Bloquear a @" + (view.profile?.handle ?? "")), isPresented: $blocking, presenting: view.profile) { person in
            Button(role: .destructive) { social.command("block", person.id) } label: { Text(verbatim: "Confirmar bloqueo") }
            Button(role: .cancel) {} label: { Text(verbatim: "Cancelar") }
        } message: { _ in
            Text(verbatim: "Ambos dejarán de verse con estas cuentas. Se eliminarán los seguimientos y las solicitudes. Lo publicado para invitados seguirá visible sin sesión.")
        }
        .sheet(isPresented: $sharing) {
            if let person = view.profile { ShareSheet(title: "Compartir perfil", name: person.name, link: person.link, what: "este perfil") }
        }
        .sheet(item: $report) { kind in
            if let person = view.profile { ReportSheet { social.command("report", person.id, kind: kind.rawValue, data: $0) } }
        }
    }

    private func page(_ person: Person) -> some View {
        let height = max(208, min(560, width / 3))
        let face = narrow ? 86 : max(86, min(130, width * 0.12))
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                FriendsBanner(social: social, person: person, seen: seen, pad: pad)
                    .frame(height: height)
                    // Only these two crossings matter, so scrolling does not redraw the profile.
                    .onGeometryChange(for: Bool.self) { $0.frame(in: .scrollView).maxY > 0 } action: { seen = $0 }
                    .onGeometryChange(for: Bool.self) { $0.frame(in: .scrollView).maxY < 60 } action: { compact = $0 }
                VStack(alignment: .leading, spacing: 0) {
                    identity(person, face: face, overlap: narrow ? 26 : 48)
                    VStack(spacing: 0) { FriendsNotices(social: social, view: view, colors: colors) }.padding(.top, 12)
                    if let bio = person.bio, !bio.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        FriendsText(bio, colors.text, 16).padding(.top, 8).padding(.bottom, 12)
                    }
                    if let anthem = person.anthem, person.rel.approved { song(person, anthem) }
                    metrics(person)
                    if person.rel.me { options }
                    if person.rel.approved {
                        ProfileMusic(social: social, person: person, colors: colors)
                    } else {
                        VStack(spacing: 10) {
                            Image(systemName: "lock.fill").foregroundStyle(colors.muted).accessibilityHidden(true)
                            FriendsText("Esta cuenta es privada", colors.text, 20, bold: true)
                            FriendsText("Solicita seguirla para ver la música que comparte con sus seguidores.", colors.muted, 15)
                        }
                        .multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(24)
                    }
                    if person.rel.me {
                        FriendsButton(label: "Cerrar sesión", colors: colors, icon: "rectangle.portrait.and.arrow.right", ink: colors.danger) { leaving = true }
                            .padding(.top, 20)
                    }
                }
                .padding(.horizontal, pad).padding(.bottom, 40)
            }
        }
        .ignoresSafeArea(edges: .top)
    }

    private func bar(_ person: Person) -> some View {
        HStack(spacing: 4) {
            FriendsIcon(icon: "arrow.left", label: "Volver", colors: colors) { social.back() }
            if compact {
                if person.anthem != nil, person.rel.approved {
                    let on = social.singing == person.id
                    FriendsIcon(icon: on ? "stop.fill" : "play.fill", label: on ? "Detener fragmento" : "Reproducir canción", colors: colors) { social.toggleAnthem(person) }
                }
                FriendsText(person.name, colors.text, 17, bold: true, lines: 1).padding(.leading, 6)
            }
            Spacer(minLength: 0)
            if !compact || !narrow {
                FriendsIcon(icon: "magnifyingglass", label: "Buscar personas", colors: colors) { social.command("search") }
                if view.signed || view.returning {
                    FriendsIcon(icon: "dot.radiowaves.left.and.right", label: "Conectar cerca", colors: colors) { social.command("near") }
                }
                MeButton(social: social, view: view, colors: colors)
            }
        }
        .padding(.horizontal, pad).frame(minHeight: 60)
        .background { if compact { colors.top.ignoresSafeArea(edges: .top) } }
    }

    private func identity(_ person: Person, face: CGFloat, overlap: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                FriendFace(social: social, owner: person.id, name: person.name, avatar: person.avatar, color: person.color, size: face)
                    .padding(5).background(Circle().fill(colors.top))
                    .padding(.top, -overlap - 5)
                VStack(alignment: .leading, spacing: 2) {
                    FriendsText(person.name, colors.text, face > 90 ? 32 : 24, bold: true, lines: 2)
                        .accessibilityAddTraits(.isHeader).accessibilityIdentifier("friends.name")
                    HStack(spacing: 6) {
                        FriendsText("@" + person.handle, colors.muted, 15, lines: 1)
                        if person.isPrivate {
                            Image(systemName: "lock.fill").font(.caption).foregroundStyle(colors.muted).accessibilityLabel(Text(verbatim: "Perfil privado"))
                        }
                    }
                }
                .padding(.top, 6)
                Spacer(minLength: 0)
            }
            FriendsFlow(spacing: 8, line: 4) {
                if person.rel.me { FriendsButton(label: "Editar perfil", colors: colors, icon: "pencil") { social.command("edit") } }
                else {
                    FriendsButton(label: person.followLabel, colors: colors, primary: !person.rel.follower && !person.rel.requested) {
                        social.command(person.followCommand, person.id)
                    }
                }
                if view.page == "profile" {
                    FriendsIcon(icon: "arrow.clockwise", label: "Actualizar perfil", colors: colors, size: 40) { social.command("profile", person.id) }
                }
                FriendsButton(label: "Compartir perfil", colors: colors, icon: "square.and.arrow.up") { sharing = true }
                if !person.rel.me { menu(person) }
            }
        }
    }

    private func menu(_ person: Person) -> some View {
        Menu {
            if person.rel.follows { entry("Retirar seguidor") { social.command("remove", person.id) } }
            entry("Denunciar perfil") { report = .profile }
            if person.avatar != nil { entry("Denunciar foto") { report = .avatar } }
            if person.banner != nil { entry("Denunciar banner") { report = .banner } }
            if view.signed { Button(role: .destructive) { blocking = true } label: { Text(verbatim: "Bloquear") } }
        } label: { FriendsGlyph(icon: "ellipsis", colors: colors, size: 40) }
            .accessibilityLabel(Text(verbatim: "Opciones de perfil"))
    }

    private func entry(_ label: String, _ run: @escaping () -> Void) -> some View { Button(action: run) { Text(verbatim: label) } }

    private func song(_ person: Person, _ song: Tune) -> some View {
        let playing = social.singing == person.id
        let artists = song.artists.isEmpty ? "" : song.artists.joined(separator: ", ") + " · "
        return Button { social.toggleAnthem(person) } label: {
            HStack(spacing: 12) {
                FriendsSleeve(url: song.cover, size: 42, colors: colors)
                VStack(alignment: .leading, spacing: 1) {
                    FriendsText(song.title, colors.text, 15, bold: true, lines: 1)
                    FriendsText(artists + song.clip + " s", colors.muted, 13, lines: 1)
                }
                Spacer(minLength: 0)
                Image(systemName: playing ? "stop.fill" : "play.fill").font(.system(size: 13)).foregroundStyle(colors.bg)
                    .frame(width: 32, height: 32).background(Circle().fill(colors.text))
            }
            .padding(.leading, 7).padding(.trailing, 12).padding(.vertical, 7)
            .friendsShape(14, fill: colors.lift, line: colors.hair)
        }
        .buttonStyle(FriendsPress()).disabled(view.lost)
        .frame(maxWidth: 450).padding(.vertical, 8)
        .accessibilityLabel(Text(verbatim: (playing ? "Detener fragmento: " : "Reproducir canción de perfil: ") + song.title))
    }

    private func metrics(_ person: Person) -> some View {
        func count(_ value: Int, _ label: String) -> some View {
            HStack(spacing: 4) { FriendsText(String(value), colors.text, 14, bold: true); FriendsText(label, colors.muted, 14) }
                .accessibilityElement(children: .combine)
        }
        return FriendsFlow(spacing: 14, line: 6) {
            count(person.followerCount, person.followerCount == 1 ? "seguidor" : "seguidores")
            count(person.followingCount, "siguiendo")
            if person.rel.friend { FriendsText("Amigos", colors.accent, 14, bold: true) }
            if person.online { FriendsText("En línea", colors.accent, 14, bold: true) }
        }
        .padding(.top, 10).padding(.bottom, 16)
    }

    private var options: some View {
        VStack(spacing: 16) {
            FriendsFlow(spacing: 8, line: 4) {
                FriendsButton(label: "Privacidad", colors: colors, icon: "checkmark.shield") { social.command("privacy") }
                FriendsButton(label: "Biblioteca privada", colors: colors, icon: "cloud") { social.command("backup") }
                FriendsButton(label: "Cuenta", colors: colors, icon: "gearshape") { social.command("account") }
                if view.moderator { FriendsButton(label: "Revisar denuncias", colors: colors, icon: "flag") { social.command("moderation") } }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Rectangle().fill(colors.hair).frame(height: 1)
        }
        .padding(.bottom, 8)
    }
}

private enum ReportKind: String, Identifiable { case profile, avatar, banner; var id: String { rawValue } }

private struct ProfileMusic: View {
    let social: SocialSession, person: Person, colors: FriendsColors
    @State private var copied: String?
    @State private var copies = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let now = person.now { listen(now, "Escuchando ahora", "waveform", "now") }
            if let last = person.last, last.videoId != person.now?.videoId { listen(last, "Última canción escuchada", "headphones", "last") }
            ViewThatFits(in: .horizontal) {
                HStack { title; Spacer(minLength: 8); share }
                VStack(alignment: .leading, spacing: 0) { title; share }
            }
            .frame(minHeight: 56)
            if person.lists.isEmpty { FriendsText("Todavía no hay playlists para mostrar.", colors.muted, 14) }
            ForEach(person.lists) { list in
                HStack(spacing: 4) {
                    Button { social.command("playlist", list.id) } label: {
                        HStack(spacing: 14) {
                            FriendsSleeve(url: SocialWire.cover(video: list.firstVideo), size: 44, colors: colors)
                            VStack(alignment: .leading, spacing: 1) {
                                FriendsText(list.name, colors.text, 15, bold: true, lines: 1)
                                FriendsText("\(list.count) \(list.count == 1 ? "canción" : "canciones")", colors.muted, 13)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").foregroundStyle(colors.muted).accessibilityHidden(true)
                        }
                        .padding(.vertical, 8).contentShape(Rectangle())
                    }
                    .buttonStyle(FriendsPress())
                    VStack(spacing: 0) {
                        FriendsIcon(icon: copied == list.id ? "checkmark" : "link", label: "Copiar enlace de " + list.name, colors: colors, flat: true) {
                            PlatformActions.copy(list.link)
                            copied = list.id
                            copies += 1
                            AccessibilityNotification.Announcement("Copiado").post()
                        }
                        if copied == list.id { FriendsText("Copiado", colors.text, 11, lines: 1) }
                    }
                }
                .overlay(alignment: .bottom) { Rectangle().fill(colors.hair).frame(height: 1) }
            }
        }
        .task(id: copies) {
            guard copied != nil else { return }
            try? await Task.sleep(for: .milliseconds(2600))
            if !Task.isCancelled { copied = nil }
        }
    }

    private var title: some View {
        FriendsText("Playlists compartidas", colors.text, 19, bold: true).accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private var share: some View {
        if person.rel.me {
            Button { social.command("share") } label: {
                FriendsText("Compartir playlist", colors.accent, 14, bold: true).padding(8)
                    .frame(minHeight: Theme.Size.minTouchTarget).contentShape(Rectangle())
            }
            .buttonStyle(FriendsPress())
        }
    }

    private func listen(_ song: Tune, _ label: String, _ icon: String, _ target: String) -> some View {
        Button { social.command(target, person.id) } label: {
            HStack(spacing: 14) {
                Image(systemName: icon).frame(width: 24).foregroundStyle(colors.text).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    FriendsText(label, colors.muted, 13)
                    FriendsText(song.caption, colors.text, 15, bold: true, lines: 1)
                }
                Spacer(minLength: 0)
                Image(systemName: "play.fill").foregroundStyle(colors.text).accessibilityHidden(true)
            }
            .padding(.vertical, 7).frame(minHeight: 62).contentShape(Rectangle())
        }
        .buttonStyle(FriendsPress())
    }
}

private struct FriendsSleeve: View {
    let url: String?, size: CGFloat, colors: FriendsColors
    var body: some View {
        ZStack {
            Image(systemName: "music.note").foregroundStyle(colors.muted)
            if let url { ArtworkView(source: url, resolution: .sized(size), cornerRadius: 0) }
        }
        .frame(width: size, height: size).friendsShape(8, fill: colors.lift).accessibilityHidden(true)
    }
}

/// Places its children in rows, like a wrapping flex container.
struct FriendsFlow: Layout {
    var spacing: CGFloat, line: CGFloat

    private func rows(_ width: CGFloat, _ subviews: Subviews) -> (places: [CGRect], size: CGSize) {
        var places: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, tall: CGFloat = 0, widest: CGFloat = 0
        for item in subviews {
            var size = item.sizeThatFits(.unspecified)
            if size.width > width { size = item.sizeThatFits(ProposedViewSize(width: width, height: nil)) }
            if x > 0, x + size.width > width { x = 0; y += tall + line; tall = 0 }
            places.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            tall = max(tall, size.height)
            widest = max(widest, x - spacing)
        }
        return (places, CGSize(width: widest, height: y + tall))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        rows(proposal.width ?? .infinity, subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (item, place) in zip(subviews, rows(bounds.width, subviews).places) {
            item.place(at: CGPoint(x: bounds.minX + place.minX, y: bounds.minY + place.minY), proposal: ProposedViewSize(place.size))
        }
    }
}

// MARK: - Dialogs

private struct FriendsSheet<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content
    @Environment(\.openfyColors) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let colors = FriendsColors(app)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    FriendsText(title, colors.text, 20, bold: true).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    FriendsIcon(icon: "xmark", label: "Cerrar", colors: colors, flat: true) { dismiss() }
                }
                content()
            }
            .padding(20)
        }
        .background(app.bg.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

private struct ShareSheet: View {
    let title: String, name: String, link: String, what: String
    @Environment(\.openfyColors) private var app
    @State private var copied = false

    var body: some View {
        let colors = FriendsColors(app)
        FriendsSheet(title: title) {
            FriendsText(name, colors.text, 16, bold: true)
            Text(verbatim: link).friendsFont(13).foregroundStyle(colors.text).textSelection(.enabled)
                .padding(12).frame(maxWidth: .infinity, alignment: .leading).friendsShape(12, fill: colors.lift, line: colors.hair)
                .accessibilityIdentifier("friends.link")
            FriendsText("El enlace respeta los permisos de \(what). También puedes pegarlo en la búsqueda de Amigos.", colors.muted, 14)
            FriendsButton(label: copied ? "Enlace copiado" : "Copiar enlace", colors: colors, icon: copied ? "checkmark" : "link", primary: true, wide: true) {
                PlatformActions.copy(link)
                copied = true
                AccessibilityNotification.Announcement("Enlace copiado").post()
            }
            ShareLink(item: link, subject: Text(verbatim: name)) {
                FriendsText("Compartir con…", colors.accent, 14, bold: true).frame(maxWidth: .infinity, minHeight: Theme.Size.minTouchTarget)
            }
        }
    }
}

private struct ReportSheet: View {
    let send: (String) -> Void
    @Environment(\.openfyColors) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var reason = ""
    @FocusState private var typing: Bool

    var body: some View {
        let colors = FriendsColors(app)
        let text = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        FriendsSheet(title: "Denunciar contenido") {
            FriendsText("¿Qué ocurre?", colors.text, 15, bold: true)
            TextField(text: $reason, prompt: Text(verbatim: "Describe el problema sin incluir tus datos personales.").foregroundStyle(colors.muted), axis: .vertical) {
                Text(verbatim: "¿Qué ocurre?")
            }
            .friendsFont(15).foregroundStyle(colors.text).lineLimit(4...8).focused($typing)
            .padding(12).friendsShape(12, fill: colors.lift, line: colors.hair)
            .onChange(of: reason) { _, value in if value.utf16.count > 400 { reason = String(decoding: value.utf16.prefix(400), as: UTF16.self) } }
            FriendsButton(label: "Enviar denuncia", colors: colors, primary: true, wide: true) { dismiss(); send(text) }.disabled(text.utf16.count < 3)
            FriendsButton(label: "Cancelar", colors: colors, wide: true) { dismiss() }
        }
        .onAppear { typing = true }
    }
}

// MARK: - Banner

/// Uploaded photo or clip, or the generated effect of the chosen colour. Same proportions and timings as Portrait.vue.
private struct FriendsBanner: View {
    let social: SocialSession, person: Person, seen: Bool, pad: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduced
    /// What the person chose. Until then it follows Reduce Motion.
    @State private var choice: Bool?

    private struct Need: Equatable { let person: String, banner: String?, missing: Bool, foreground: Bool, visit: Int }

    var body: some View {
        let art: FriendsImage? = person.banner.flatMap { social.banner?.key == person.id + "/" + $0 ? social.banner?.value : nil }
        let mood = person.mood ?? Mood()
        let color = FriendsColors.parse(mood.color) ?? Color(openfyHex: "#30343b")
        let playing = choice ?? !reduced
        let moving = playing && seen && social.foreground
        let moves = person.banner != nil ? max(person.frames, art?.parts.count ?? 0) > 1 : mood.effect != "still"
        ZStack(alignment: .bottomLeading) {
            color
            LinearGradient(stops: [.init(color: Color(openfyHex: "#0b1825"), location: 0.06), .init(color: .clear, location: 0.9)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            if let id = person.banner {
                if let art { BannerFrames(art: art, playing: moving) { social.wantPalette(person.id, id, pixels: $0) }.id(person.id + id) }
            } else { GeneratedBanner(mood: mood, color: UIColor(color), playing: moving) }
            LinearGradient(stops: [.init(color: Color(openfyHex: "#08090d88"), location: 0), .init(color: .clear, location: 0.42),
                                   .init(color: .clear, location: 0.65), .init(color: Color(openfyHex: "#08090d30"), location: 1)],
                           startPoint: .top, endPoint: .bottom)
            if moves {
                Button {
                    choice = !playing
                    if !playing, art?.still == true, let id = person.banner { social.wantMedia(person.id, id, "banner", play: true) }
                } label: {
                    Image(systemName: playing ? "pause.fill" : "play.fill").font(.system(size: 13)).foregroundStyle(.white)
                        .frame(width: 34, height: 34).background(Circle().fill(.black.opacity(0.53)))
                        .frame(width: 48, height: 48).contentShape(Rectangle())
                }
                .buttonStyle(FriendsPress())
                .accessibilityLabel(Text(verbatim: playing ? "Pausar animación" : "Reproducir animación"))
                .padding(.leading, pad).padding(.bottom, 30)
            }
        }
        .clipped()
        .task(id: Need(person: person.id, banner: person.banner, missing: art == nil, foreground: social.foreground, visit: social.visit)) {
            if let id = person.banner, art == nil, social.foreground { social.wantMedia(person.id, id, "banner", play: playing) }
        }
        .onChange(of: art?.still) { _, still in if still == true { choice = false } }
        .onChange(of: person.banner) { _, _ in choice = nil }
    }
}

/// Keeps the frames compressed and decodes one at a time.
private struct BannerFrames: View {
    let art: FriendsImage, playing: Bool, sample: ([Int]) -> Void
    @State private var shown: UIImage?
    @State private var index = 0

    private struct Clock: Equatable { let art: FriendsImage, playing: Bool, started: Bool }

    var body: some View {
        // The picture fills the banner without taking part in its layout.
        Color.clear.overlay { if let shown { Image(uiImage: shown).resizable().scaledToFill() } }.clipped()
            .accessibilityHidden(true)
            .task(id: art) {
                index = 0
                let data = art.parts[0]
                let first = await Task.detached(priority: .userInitiated) { () -> (UIImage, [Int])? in
                    guard let image = friendsPicture(data, pixels: 1680) else { return nil }
                    return (image, friendsPixels(image))
                }.value
                guard !Task.isCancelled, let first else { return }
                shown = first.0
                if first.1.count == 1024 { sample(first.1) }
            }
            .task(id: Clock(art: art, playing: playing, started: shown != nil)) {
                guard playing, art.parts.count > 1, shown != nil else { return }
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1 / art.fps))
                    guard !Task.isCancelled else { return }
                    let next = (index + 1) % art.parts.count
                    let data = art.parts[next]
                    let image = await Task.detached(priority: .userInitiated) { friendsPicture(data, pixels: 1680) }.value
                    guard !Task.isCancelled else { return }
                    index = next
                    if let image { shown = image }
                }
            }
    }
}

/// RGBA of a 16 × 16 copy, which is what the shared palette reads.
func friendsPixels(_ image: UIImage) -> [Int] {
    var bytes = [UInt8](repeating: 0, count: 1024)
    guard let picture = image.cgImage, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return [] }
    let drawn = bytes.withUnsafeMutableBytes { memory -> Bool in
        guard let context = CGContext(data: memory.baseAddress, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 64, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        context.interpolationQuality = .medium
        context.draw(picture, in: CGRect(x: 0, y: 0, width: 16, height: 16))
        return true
    }
    return drawn ? bytes.map(Int.init) : []
}

/// The effect runs in Core Animation, so the app draws nothing per frame.
private struct GeneratedBanner: UIViewRepresentable {
    let mood: Mood, color: UIColor, playing: Bool
    func makeUIView(context: Context) -> GeneratedBannerView { GeneratedBannerView() }
    func updateUIView(_ view: GeneratedBannerView, context: Context) { view.show(mood, color, playing: playing) }
}

private final class GeneratedBannerView: UIView {
    private let light = CALayer(), rings = CALayer(), stroke = CAShapeLayer()
    private let warm = CAGradientLayer(), tint = CAGradientLayer()
    private var mood = Mood(), color = UIColor.gray, playing = false
    private var built: (Mood, CGSize)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        for glow in [warm, tint] {
            glow.type = .radial
            glow.startPoint = CGPoint(x: 0.5, y: 0.5)
            glow.endPoint = CGPoint(x: 1, y: 1)
            light.addSublayer(glow)
        }
        stroke.fillColor = nil
        stroke.strokeColor = UIColor.white.withAlphaComponent(1 / 3).cgColor
        rings.addSublayer(stroke)
        layer.addSublayer(light)
        layer.addSublayer(rings)
    }
    required init?(coder: NSCoder) { nil }

    func show(_ mood: Mood, _ color: UIColor, playing: Bool) {
        self.mood = mood
        self.color = color
        self.playing = playing
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }
        if built == nil || built! != (mood, bounds.size) {
            built = (mood, bounds.size)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            build()
            CATransaction.commit()
        }
        let run = playing && mood.effect != "still"
        for item in [light, rings] where (item.speed == 1) != run {
            if run {
                let stopped = item.timeOffset
                item.speed = 1
                item.timeOffset = 0
                item.beginTime = 0
                item.beginTime = item.convertTime(CACurrentMediaTime(), from: nil) - stopped
            } else {
                let now = item.convertTime(CACurrentMediaTime(), from: nil)
                item.speed = 0
                item.timeOffset = now
            }
        }
    }

    private func build() {
        let size = bounds.size
        let intensity = Float(min(1, max(0, mood.intensity / 100)))
        for item in [light, rings] {
            item.removeAllAnimations()
            item.bounds = bounds
            item.position = CGPoint(x: bounds.midX, y: bounds.midY)
            item.transform = CATransform3DIdentity
        }
        // CSS `radial-gradient(ellipse at x y, colour, transparent stop)` on a box of 170 %, up to its farthest corner.
        let root = CGFloat(2).squareRoot()
        func place(_ glow: CAGradientLayer, _ x: CGFloat, _ y: CGFloat, _ stop: CGFloat, _ color: UIColor) {
            let area = CGSize(width: size.width * 1.7, height: size.height * 1.7)
            let reach = root * stop * 2
            glow.bounds = CGRect(x: 0, y: 0, width: max(x, 1 - x) * area.width * reach, height: max(y, 1 - y) * area.height * reach)
            glow.position = CGPoint(x: x * area.width - size.width * 0.35, y: y * area.height - size.height * 0.35)
            glow.colors = [color.cgColor, color.withAlphaComponent(0).cgColor]
        }
        place(warm, 0.42, 0.94, 0.39, UIColor(red: 228 / 255, green: 204 / 255, blue: 180 / 255, alpha: 2 / 3))
        place(tint, 0.65, 0.48, 0.53, color)

        let scale = max(size.width / 800, size.height / 250)
        var turn = CGAffineTransform(translationX: (size.width - 800 * scale) / 2, y: (size.height - 250 * scale) / 2)
            .scaledBy(x: scale, y: scale).translatedBy(x: 580, y: 140).rotated(by: -24 * .pi / 180)
        let path = CGMutablePath()
        for i in 1...19 {
            let n = CGFloat(i), rx = 55 + n * 14, ry = 43 + n * 6
            path.addPath(CGPath(ellipseIn: CGRect(x: n * 3 - rx, y: -ry, width: rx * 2, height: ry * 2), transform: &turn))
        }
        stroke.frame = rings.bounds
        stroke.path = path
        stroke.lineWidth = 1.2 * scale

        let soft = mood.effect == "waves" || mood.effect == "drift"
        light.opacity = mood.effect == "pulse" ? intensity * 0.24 : intensity
        rings.opacity = soft ? 0.25 + intensity * 0.75 : 1
        let x = Double(light.position.x), y = Double(light.position.y), width = Double(size.width), height = Double(size.height)
        let degree = Double.pi / 180
        switch mood.effect {
        case "aurora":
            animate(light, ["transform.scale": (1.2, 1.35), "transform.rotation.z": (-18 * degree, 15 * degree),
                            "position.x": (x - width * 0.408, x + width * 0.221), "position.y": (y + height * 0.102, y - height * 0.153)])
        case "pulse":
            animate(light, ["transform.scale": (0.61, 1.22), "opacity": (Double(intensity) * 0.24, Double(intensity))])
        case "waves":
            animate(rings, ["transform.scale": (1.22, 1.26), "transform.rotation.z": (-22 * degree, 23 * degree)])
        case "drift":
            animate(rings, ["transform.scale": (1.12, 1.1), "position.x": (x - width * 0.3248, x + width * 0.055)])
        default: break
        }
    }

    private func animate(_ target: CALayer, _ values: [String: (Double, Double)]) {
        for (key, range) in values {
            let move = CABasicAnimation(keyPath: key)
            move.fromValue = range.0
            move.toValue = range.1
            move.duration = 5 / max(0.1, mood.speed)
            move.autoreverses = true
            move.repeatCount = .infinity
            move.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            // It survives the background, where nothing is drawn.
            move.isRemovedOnCompletion = false
            target.add(move, forKey: key)
        }
    }
}
#endif
