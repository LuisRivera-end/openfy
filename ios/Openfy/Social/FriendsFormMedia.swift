import ImageIO
import SwiftUI

/// Compressed pictures of a photo or a banner. Only the one on screen is decoded.
struct FormPicture: Equatable, Sendable {
    let parts: [Data], fps: Double, still: Bool
    private let id = UUID()
    /// Never compares the bytes, which can be a megabyte.
    static func == (a: FormPicture, b: FormPicture) -> Bool { a.id == b.id }
    static func key(_ kind: String, _ owner: String, _ id: String) -> String { kind + "/" + owner + "/" + id }
}

/// Pictures and files of the form. The session of the iPhone and the model of the Mac implement it.
@MainActor
protocol FormHost: AnyObject {
    var formPictures: [String: FormPicture] { get }
    func wantFormPicture(_ kind: String, _ owner: String, _ id: String)
    /// File that the open form is cropping.
    var picked: FriendsMedia? { get }
    func savePicked(_ route: String, _ crop: FriendsCrop)
}

/// A step over the form. The session closes it, because a change may still be on its way.
struct FormSheetPage: View {
    let sheet: FormSheet, route: String, ink: FormInk, host: any FormHost
    let input: FormInput

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(verbatim: sheet.title).formFont(19, bold: true).foregroundStyle(ink.text).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if !sheet.locked {
                    Button { input("@dismiss", nil, nil) } label: {
                        Image(systemName: "xmark").foregroundStyle(ink.muted).frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel(Text(verbatim: "Cerrar"))
                    #if os(macOS)
                    .keyboardShortcut(.cancelAction)
                    #endif
                }
            }
            .padding(.leading, 20).padding(.trailing, 8).padding(.top, 12)
            ScrollView {
                FormList(nodes: sheet.nodes, route: route, ink: ink, host: host, input: input).padding(20)
            }
            .id(sheet.key)
        }
        .background(ink.surface)
        .accessibilityIdentifier("friends.form.sheet." + sheet.key)
        #if os(macOS)
        .frame(width: 480).frame(minHeight: 320, idealHeight: 520, maxHeight: 640)
        #endif
    }
}

struct FormPortrait: View {
    let node: FormNode, ink: FormInk, host: any FormHost
    let input: FormInput

    var body: some View {
        switch node.only {
        case "banner": cover
        case "avatar": face(240).frame(maxWidth: .infinity)
        default:
            cover
                .overlay(alignment: .topTrailing) { camera("Cambiar banner", "banner", 38).padding(6) }
                .padding(.bottom, 42)
                .overlay(alignment: .bottomLeading) {
                    face(92).overlay(alignment: .bottomTrailing) { camera("Cambiar foto de perfil", "avatar", 32).offset(x: 12, y: 10) }
                        .padding(.leading, 16)
                }
                .accessibilityElement(children: .contain)
        }
    }

    private var tint: Color { Color(openfyHex: node.color ?? "#30343b") }

    private var cover: some View {
        ZStack {
            LinearGradient(colors: [tint, Color(openfyHex: "#11171f")], startPoint: .topLeading, endPoint: .bottomTrailing)
            if let id = node.banner { picture("banner", id) }
        }
        .aspectRatio(3, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: ink.radius(16), style: .continuous))
    }

    private func face(_ size: CGFloat) -> some View {
        ZStack {
            tint
            Text(verbatim: node.name.trimmingCharacters(in: .whitespaces).first.map { String($0).uppercased() } ?? "♪")
                .font(.system(size: size * 0.4, weight: .bold)).foregroundStyle(.white)
            if let id = node.avatar { picture("avatar", id) }
        }
        .frame(width: size, height: size).clipShape(Circle()).accessibilityHidden(true)
    }

    private func picture(_ kind: String, _ id: String) -> some View {
        let found = host.formPictures[FormPicture.key(kind, node.owner, id)]
        return Group { if let found { FormFrames(picture: found) } else { Color.clear } }
            .task(id: kind + node.owner + id + String(found == nil)) { if found == nil { host.wantFormPicture(kind, node.owner, id) } }
            .accessibilityHidden(true)
    }

    private func camera(_ label: String, _ value: String, _ size: CGFloat) -> some View {
        Button { input(node.key, value, nil) } label: {
            Image(systemName: "camera.fill").font(.system(size: size * 0.4)).foregroundStyle(.white)
                .frame(width: size, height: size).background(Circle().fill(Color(openfyHex: "#0e1016").opacity(0.78)))
                .overlay(Circle().strokeBorder(.white.opacity(0.2), lineWidth: 1))
                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: label)).accessibilityIdentifier("friends.form." + node.key + "." + value)
    }
}

private struct FormFrames: View {
    let picture: FormPicture
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var shown: CGImage?
    private struct Turn: Equatable { let picture: FormPicture, moves: Bool }

    var body: some View {
        GeometryReader { area in
            if let shown {
                Image(decorative: shown, scale: 1).resizable().scaledToFill().frame(width: area.size.width, height: area.size.height).clipped()
            }
        }
        .task(id: Turn(picture: picture, moves: !reduced && !picture.still && picture.parts.count > 1)) {
            var index = 0
            repeat {
                let data = picture.parts[index]
                let next = await Task.detached(priority: .userInitiated) { () -> CGImage? in
                    guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
                    return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
                }.value
                guard !Task.isCancelled, let next else { return }
                shown = next
                index = (index + 1) % picture.parts.count
                try? await Task.sleep(for: .seconds(1 / max(1, picture.fps)))
            } while !Task.isCancelled && !reduced && !picture.still && picture.parts.count > 1
        }
    }
}

struct FormRow: View {
    let node: FormNode, ink: FormInk
    let action: () -> Void
    @State private var attempt = 0
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        if node.fixed { line.accessibilityElement(children: .combine) }
        else { Button(action: action) { line.contentShape(Rectangle()) }.buttonStyle(.plain) }
    }

    private var line: some View {
        HStack(spacing: 12) {
            ZStack {
                ink.lift
                if let symbol = node.symbol { Image(systemName: symbol).foregroundStyle(ink.muted) }
                if node.art.indices.contains(attempt), let url = URL(string: node.art[attempt]), url.scheme == "https" {
                    AsyncImage(url: url) { phase in
                        if let image = phase.image { image.resizable().scaledToFill() }
                        else if phase.error != nil { Color.clear.onAppear { attempt += 1 } }
                    }
                    .id(attempt)
                }
            }
            .frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: ink.radius(8), style: .continuous)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: node.label).formFont(15, bold: true).foregroundStyle(ink.text).lineLimit(2).multilineTextAlignment(.leading)
                if let detail = node.detail, !detail.isEmpty { Text(verbatim: detail).formFont(13).foregroundStyle(ink.muted).lineLimit(1) }
            }
            Spacer(minLength: 4)
            if let end = node.end == "next" ? "chevron.right" : node.end.flatMap(FormNode.symbol) {
                Image(systemName: end).foregroundStyle(ink.muted).accessibilityHidden(true)
            }
        }
        .frame(minHeight: 52).opacity(enabled ? 1 : 0.45)
        .onChange(of: node.art) { _, _ in attempt = 0 }
    }
}

struct FormSlider: View {
    let node: FormNode, ink: FormInk
    let input: FormInput
    @State private var value = 0.0
    @State private var held = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: node.label).formFont(15).foregroundStyle(ink.text).accessibilityHidden(true)
            Slider(value: Binding(get: { value }, set: { next in
                let step = node.min + ((next - node.min) / node.step).rounded() * node.step
                guard step != value else { return }
                value = step
                input(node.key, step, nil)
            }), in: node.min...Swift.max(node.min + node.step, node.max ?? 100)) { held = $0 }
                .tint(ink.accent).accessibilityLabel(Text(verbatim: node.label))
        }
        .onChange(of: node.number, initial: true) { _, next in if !held { value = next } }
    }
}

struct FormColor: View {
    let node: FormNode, ink: FormInk
    let input: FormInput

    var body: some View {
        ColorPicker(selection: Binding(get: { Color(openfyHex: node.written ?? "#30343b") }, set: { color in
            let next = color.resolve(in: EnvironmentValues())
            func byte(_ part: Float) -> Int { Int((min(max(part, 0), 1) * 255).rounded()) }
            input(node.key, String(format: "#%02x%02x%02x", byte(next.red), byte(next.green), byte(next.blue)), nil)
        }), supportsOpacity: false) { Text(verbatim: node.label).formFont(15).foregroundStyle(ink.text) }
            .frame(minHeight: 44)
    }
}

/// A window of thirty seconds over the song. Dragging moves only its start.
struct FormClip: View {
    let node: FormNode, ink: FormInk
    let input: FormInput
    @State private var value = 0.0
    @State private var origin: Double?
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let limit = node.max ?? 0
        let part = min(1, node.length / max(1, node.duration))
        let shape = RoundedRectangle(cornerRadius: ink.radius(12), style: .continuous)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(verbatim: node.shown).formFont(16, bold: true).foregroundStyle(ink.text).monospacedDigit()
                Spacer()
                Text(verbatim: node.elapsed.map { time(value + $0) } ?? time(node.length) + " de " + time(node.duration))
                    .formFont(13).foregroundStyle(ink.muted).monospacedDigit()
            }
            GeometryReader { area in
                let wide = area.size.width * part, span = area.size.width - wide
                ZStack(alignment: .leading) {
                    shape.fill(ink.lift)
                    ZStack(alignment: .leading) {
                        shape.fill(ink.accent)
                        Rectangle().fill(.white.opacity(0.4)).frame(width: wide * min(1, max(0, (node.elapsed ?? 0) / max(1, node.length))))
                    }
                    .frame(width: wide).clipShape(shape).offset(x: limit > 0 ? span * value / limit : 0)
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                    guard enabled, span > 0 else { return }
                    let start: Double
                    if let origin { start = origin } else {
                        // Outside the window, it first goes to where it was touched.
                        let left = span * value / max(1, limit), at = drag.startLocation.x
                        start = at >= left && at <= left + wide ? value : min(limit, max(0, (at - wide / 2) / span * limit))
                        origin = start
                    }
                    send(start + drag.translation.width / span * limit, held: true, force: false)
                }.onEnded { _ in
                    guard origin != nil else { return }
                    origin = nil
                    send(value, held: false, force: true)
                })
            }
            .frame(height: 52)
            .accessibilityElement()
            .accessibilityLabel(Text(verbatim: node.label)).accessibilityValue(Text(verbatim: node.shown))
            .accessibilityAdjustableAction { send(value + ($0 == .increment ? 1 : -1), held: false, force: false) }
            #if os(macOS)
            .focusable()
            .onMoveCommand { direction in
                if direction == .left { send(value - 1, held: false, force: false) }
                if direction == .right { send(value + 1, held: false, force: false) }
            }
            #endif
        }
        .onChange(of: node.number, initial: true) { _, next in if origin == nil { value = next } }
    }

    private func send(_ next: Double, held: Bool, force: Bool) {
        let start = min(node.max ?? 0, max(0, next)).rounded()
        guard enabled, force || start != value else { return }
        value = start
        input(node.key, ["start": start, "held": held] as [String: Any], nil)
    }

    private func time(_ seconds: Double) -> String { String(format: "%d:%02d", Int(seconds) / 60, Int(seconds) % 60) }
}

struct FormCrop: View {
    let node: FormNode, route: String, ink: FormInk, host: any FormHost
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var crop = FriendsCrop()
    @State private var shown: CGImage?
    @State private var playing = true
    @State private var dragged = CGSize.zero
    @State private var pinched: Double?
    @State private var area = CGSize(width: 3, height: 1)

    var body: some View {
        if let media = host.picked { content(media) }
    }

    private func content(_ media: FriendsMedia) -> some View {
        let banner = node.media == "banner", moving = banner && media.animated
        return VStack(spacing: 12) {
            canvas(media, banner)
            HStack(spacing: 10) {
                Slider(value: Binding(get: { crop.zoom }, set: { move(media, $0) }), in: 1...FriendsCrop.maxZoom)
                    .tint(ink.accent).accessibilityLabel(Text(verbatim: "Acercamiento"))
                Text(verbatim: "\(Int((crop.zoom * 100).rounded()))%").formFont(13).foregroundStyle(ink.muted).monospacedDigit()
                if moving {
                    Button { playing.toggle() } label: {
                        Image(systemName: playing ? "pause.fill" : "play.fill").foregroundStyle(ink.text).frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(verbatim: playing ? "Pausar vista previa" : "Reproducir vista previa"))
                }
            }
            Text(verbatim: "Arrastra para mover. Usa dos dedos o el control para acercar.").formFont(13).foregroundStyle(ink.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
            FormButton(label: node.label, symbol: "checkmark", tone: "primary", ink: ink) { playing = false; host.savePicked(route, crop) }
                .accessibilityIdentifier("friends.form.crop.save")
            FormButton(label: "Restablecer", symbol: nil, tone: "link", ink: ink) { crop = FriendsCrop() }
        }
        .onAppear { playing = moving && !reduced }
        .task(id: moving && playing) {
            guard moving, playing else { return }
            var at = 0.0
            while !Task.isCancelled {
                guard let next = try? await media.frame(at) else { return }
                shown = next
                at = at + 0.1 >= media.seconds ? 0 : at + 0.1
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    private func canvas(_ media: FriendsMedia, _ banner: Bool) -> some View {
        let shape = banner ? AnyShape(RoundedRectangle(cornerRadius: ink.radius(12), style: .continuous)) : AnyShape(Circle())
        return GeometryReader { view in
            let box = crop.place(media.size, in: view.size)
            Image(decorative: shown ?? media.still, scale: 1).resizable().interpolation(.medium)
                .frame(width: box.width, height: box.height).offset(x: box.minX, y: box.minY)
                .frame(width: view.size.width, height: view.size.height, alignment: .topLeading)
                .onChange(of: view.size, initial: true) { _, size in area = size }
        }
        .aspectRatio(banner ? 3 : 1, contentMode: .fit)
        .frame(maxWidth: banner ? .infinity : 300)
        .background(.black).clipShape(shape).contentShape(shape)
        .gesture(DragGesture(minimumDistance: 1).onChanged { drag in
            let by = CGPoint(x: drag.translation.width - dragged.width, y: drag.translation.height - dragged.height)
            dragged = drag.translation
            move(media, crop.zoom, from: .zero, to: by)
        }.onEnded { _ in dragged = .zero })
        .simultaneousGesture(MagnifyGesture().onChanged { pinch in
            let base = pinched ?? crop.zoom
            pinched = base
            move(media, base * pinch.magnification, from: pinch.startLocation)
        }.onEnded { _ in pinched = nil })
        .accessibilityElement()
        .accessibilityLabel(Text(verbatim: "Área de recorte"))
        .accessibilityAction(named: Text(verbatim: "Mover arriba")) { move(media, crop.zoom, from: .zero, to: CGPoint(x: 0, y: -24)) }
        .accessibilityAction(named: Text(verbatim: "Mover abajo")) { move(media, crop.zoom, from: .zero, to: CGPoint(x: 0, y: 24)) }
        .accessibilityAction(named: Text(verbatim: "Mover a la izquierda")) { move(media, crop.zoom, from: .zero, to: CGPoint(x: -24, y: 0)) }
        .accessibilityAction(named: Text(verbatim: "Mover a la derecha")) { move(media, crop.zoom, from: .zero, to: CGPoint(x: 24, y: 0)) }
        #if os(macOS)
        .focusable()
        .onMoveCommand { direction in
            let by: CGPoint = switch direction {
            case .up: CGPoint(x: 0, y: -6)
            case .down: CGPoint(x: 0, y: 6)
            case .left: CGPoint(x: -6, y: 0)
            case .right: CGPoint(x: 6, y: 0)
            @unknown default: .zero
            }
            move(media, crop.zoom, from: .zero, to: by)
        }
        #endif
    }

    private func move(_ media: FriendsMedia, _ zoom: Double, from: CGPoint? = nil, to: CGPoint? = nil) {
        guard !node.disabled else { return }
        crop = crop.move(media.size, in: area, zoom: zoom, from: from ?? CGPoint(x: area.width / 2, y: area.height / 2), to: to)
    }
}
