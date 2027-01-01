import SwiftUI
import AppKit
import Observation

/// Status item in AppKit. SwiftUI's `MenuBarExtra(isInserted:)` writes its visibility back into the preference,
/// which rebuilds the whole scene graph and the visibility again: the main thread never got out of it at launch.
@MainActor
final class MenuBarController: NSObject, NSPopoverDelegate {
    private let mac: MacServices
    private let defaults: UserDefaults
    private var item: NSStatusItem?
    /// Reused: AppKit keeps the glass window of every popover it shows, about 7 MB each.
    private lazy var popover: NSPopover = {
        let popover = NSPopover()
        popover.behavior = .transient
        popover.delegate = self
        return popover
    }()
    private var preference: NSObjectProtocol?
    private var generation = 0
    var isInserted: Bool { item != nil }
    private(set) var isOpen = false

    init(services: MacServices, defaults: UserDefaults? = nil) {
        mac = services
        self.defaults = defaults ?? services.services.preferencesDefaults
    }

    func start() {
        guard preference == nil else { return }
        preference = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification,
                                                            object: defaults, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.apply() }
        }
        apply()
    }

    func stop() {
        if let preference { NotificationCenter.default.removeObserver(preference) }
        preference = nil
        remove()
    }

    private var iconKey: [String] = []

    private func apply() {
        guard preference != nil else { return }
        let wanted = defaults.object(forKey: MacPreferenceKeys.menuBar) as? Bool ?? true
        guard wanted != isInserted else {
            if wanted, iconKey != currentIconKey() { showIcon() }
            return
        }
        if wanted { insert() } else { remove() }
    }

    /// What the drawing depends on. An imported logo always keeps the same path.
    private func currentIconKey() -> [String] {
        let theme = mac.services.themeStore
        let path = defaults.string(forKey: AppearancePreferences.customLogoPathKey) ?? ""
        let modified = path.isEmpty ? nil : (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
        return [defaults.string(forKey: "openfy.logo") ?? "auto", path, "\(modified?.timeIntervalSince1970 ?? 0)",
                theme.style.rawValue, theme.mode.rawValue, ThemeStore.serializeThemeColors(theme.colors)]
    }

    private func showIcon() {
        iconKey = currentIconKey()
        if let icon = chosenIcon() {
            icon.size = NSSize(width: 18, height: 18)
            item?.button?.image = icon
        } else {
            item?.button?.image = NSImage(systemSymbolName: "play.circle.fill", accessibilityDescription: nil)
        }
    }

    private func insert() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.item = item
        showIcon()
        item.button?.imagePosition = .imageLeading
        item.button?.target = self
        item.button?.action = #selector(toggle)
        generation += 1
        observe(generation)
    }

    /// The chosen logo. Not `NSApp.applicationIconImage`: it asks a system service for the icon, and the main thread
    /// waits for as long as that takes, forever if the service is stuck.
    private func chosenIcon() -> NSImage? {
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let scheme: ColorScheme = dark ? .dark : .light
        let theme = mac.services.themeStore
        return AppearancePreferences.macLogoImage(
            logo: defaults.string(forKey: "openfy.logo") ?? "auto",
            customPath: defaults.string(forKey: AppearancePreferences.customLogoPathKey) ?? "",
            colors: theme.palette(for: scheme), themeStore: theme, colorScheme: scheme
        )
    }

    private func remove() {
        generation += 1
        if isOpen { popover.close() }
        if let item { NSStatusBar.system.removeStatusItem(item) }
        item = nil
    }

    private func observe(_ epoch: Int) {
        guard epoch == generation, let button = item?.button else { return }
        let title = withObservationTracking {
            mac.link.target == nil ? mac.services.playback.current?.title : mac.intent.state.track?.title
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.observe(epoch) }
        }
        let text = title.map { String($0.prefix(32)) } ?? "Openfy"
        guard button.title != text else { return }
        button.title = text
        button.setAccessibilityLabel(title.map { "Openfy, " + $0 } ?? "Openfy")
    }

    @objc func toggle() {
        if isOpen { popover.close(); return }
        guard let button = item?.button else { return }
        // Without this it takes the appearance of the menu bar, which follows the wallpaper and not the theme.
        popover.appearance = NSApp.effectiveAppearance
        popover.contentViewController = NSHostingController(rootView: MenuBarPlayer(mac: mac))
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        isOpen = popover.isShown
        guard isOpen else { popover.contentViewController = nil; return }
        popover.contentViewController?.view.window?.makeKey()
    }

    // The player only exists while it is on screen.
    func popoverDidClose(_ notification: Notification) {
        popover.contentViewController = nil
        isOpen = false
    }
}

struct MenuBarPlayer: View {
    let mac: MacServices
    var body: some View {
        ThemeHostView(themeStore: mac.services.themeStore) {
            DesktopPlayer(mac: mac, mode: .menu)
        }
        .defaultAppStorage(mac.services.preferencesDefaults)
        .windowPhase()
    }
}

struct DesktopPlayer: View {
    enum Mode { case menu, compact, artwork }
    let mac: MacServices
    let mode: Mode
    var resize: () -> Void = {}
    var close: () -> Void = {}
    @AppStorage(MacPreferenceKeys.miniOnTop) private var pinned = false
    @Environment(\.openfyColors) private var colors
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @State private var volumeOpen = false

    var body: some View {
        let state = mac.intent.state
        let shape = RoundedRectangle(cornerRadius: colors.radii.card, style: .continuous)
        VStack(spacing: 0) {
            if mac.link.target == nil && mac.link.suggestion != nil {
                ContinueBanner(link: mac.link, compact: true).padding(6).frame(height: 60)
            }
            switch mode {
            case .menu: menu(state)
            case .compact: compact(state)
            case .artwork: artwork(state)
            }
        }
        .frame(width: mode == .menu ? 324 : 320)
        .foregroundStyle(colors.text)
        .openfyShellChrome(shape, interactive: true)
        .clipShape(shape)
        .contextMenu {
            Button("Mostrar ventana principal") { mac.windows?.showMain() }
            if mode != .menu { Button("Cerrar") { close() } }
        }
    }

    private func menu(_ state: RemoteState) -> some View {
        VStack(spacing: 12) {
            HStack {
                cover(state, size: 52)
                metadata(state)
                favorite(state)
            }
            DesktopProgress(mac: mac, state: state, times: true)
            HStack {
                DevicePickerButton()
                Spacer()
                transport(state, size: 36)
                Spacer()
                icon("arrow.up.left.and.arrow.down.right", "Minirreproductor") { mac.windows?.toggleMiniPlayer() }
            }
            if state.volume != nil { VolumeControl() }
            Divider()
            HStack {
                Button { mac.windows?.showMain() } label: { Text("Abrir Openfy").frame(maxWidth: .infinity) }
                Button("Salir") { NSApp.terminate(nil) }
            }.controlSize(.large)
        }.padding(14).frame(minHeight: 356)
    }

    private func compact(_ state: RemoteState) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 5) {
                cover(state, size: 52)
                metadata(state)
                favorite(state)
                play(state, size: 32)
                icon("forward.end.fill", "Siguiente canción") { mac.intent.perform(.next) }.disabled(state.track == nil)
            }
            HStack(spacing: 0) {
                DevicePickerButton()
                DesktopProgress(mac: mac, state: state, times: false)
                pin
                icon("arrow.up.left.and.arrow.down.right", "Mostrar portada", resize)
                icon("xmark", "Cerrar", close)
            }
        }.padding(.horizontal, 12).frame(height: 96)
    }

    private func artwork(_ state: RemoteState) -> some View {
        ZStack {
            cover(state, size: 320)
            LinearGradient(colors: [colors.surface.opacity(0.75), colors.surface.opacity(0), colors.surface],
                           startPoint: .top, endPoint: .bottom)
            VStack(spacing: 0) {
                HStack {
                    icon("xmark.circle.fill", "Cerrar", close)
                    Spacer()
                    pin
                    icon("arrow.down.right.and.arrow.up.left", "Vista compacta", resize)
                }.background(opaque ? colors.surface : colors.surface.opacity(0.8), in: Capsule())
                Spacer()
                VStack(spacing: 0) {
                    HStack { metadata(state); favorite(state) }
                    DesktopProgress(mac: mac, state: state, times: false)
                    HStack {
                        DevicePickerButton()
                        Spacer()
                        transport(state, size: 42)
                        Spacer()
                        if state.volume != nil {
                            icon("speaker.wave.2", "Volumen") { volumeOpen.toggle() }
                                .popover(isPresented: $volumeOpen) { VolumeControl().padding().frame(width: 220) }
                        }
                    }
                }.padding(8).background(opaque ? colors.surface : colors.surface.opacity(0.88),
                                        in: RoundedRectangle(cornerRadius: colors.radii.card))
            }.padding(10)
        }.frame(width: 320, height: 320)
    }

    private func metadata(_ state: RemoteState) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if let track = state.track {
                Text(verbatim: track.title).appFont(.headline).help(Text(verbatim: track.title))
                Text(verbatim: track.artist).appFont(.caption).foregroundStyle(colors.secondaryForeground)
            } else { Text("Sin reproducción") }
            if let peer = mac.link.target {
                Text(verbatim: String(format: AppearancePreferences.localized("Controlando %@", locale: locale), peer.name))
                    .appFont(.caption).foregroundStyle(colors.accentText)
            }
        }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func cover(_ state: RemoteState, size: CGFloat) -> some View {
        ArtworkView(source: state.track?.artwork, resolution: .sized(size), cornerRadius: colors.radii.card)
            .frame(width: size, height: size).accessibilityHidden(true)
    }

    private func transport(_ state: RemoteState, size: CGFloat) -> some View {
        HStack(spacing: 8) {
            icon("backward.end.fill", "Canción anterior") { mac.intent.perform(.previous) }
            play(state, size: size)
            icon("forward.end.fill", "Siguiente canción") { mac.intent.perform(.next) }
        }.disabled(state.track == nil)
    }

    private func play(_ state: RemoteState, size: CGFloat) -> some View {
        let playing = state.status == .playing
        let title: LocalizedStringKey = playing ? "Pausar" : "Reproducir"
        return Button { mac.intent.perform(.toggle) } label: {
            Image(systemName: playing ? "pause.fill" : "play.fill")
                .frame(width: size, height: size).foregroundStyle(colors.surface).background(colors.text, in: Circle())
        }.buttonStyle(.plain).accessibilityLabel(Text(title)).help(Text(title)).disabled(state.track == nil)
    }

    private var pin: some View {
        icon(pinned ? "pin.fill" : "pin", pinned ? "Dejar de fijar" : "Siempre visible") { pinned.toggle() }
            .foregroundStyle(pinned ? colors.accentText : colors.text)
    }

    private func favorite(_ state: RemoteState) -> some View {
        icon(state.favorite ? "heart.fill" : "heart", state.favorite ? "Quitar de favoritos" : "Añadir a favoritos") {
            mac.intent.perform(.favorite(!state.favorite))
        }.foregroundStyle(state.favorite ? colors.accent : colors.text).disabled(state.track == nil)
    }

    private func icon(_ name: String, _ title: LocalizedStringKey, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: name).frame(width: 28, height: 28).contentShape(Rectangle()) }
            .buttonStyle(.plain).accessibilityLabel(Text(title)).help(Text(title))
    }
}

private struct DesktopProgress: View {
    let mac: MacServices
    let state: RemoteState
    let times: Bool
    @Environment(\.scenePhase) private var phase
    @Environment(\.openfyColors) private var colors
    @State private var drag: Double?

    var body: some View {
        let live = phase == .active && state.status == .playing && mac.link.target != nil
        TimelineView(.animation(minimumInterval: 1, paused: !live)) { _ in
            bar(phase == .active ? mac.intent.position : 0)
        }
    }

    private func bar(_ position: Double) -> some View {
        let duration = state.duration.isFinite ? max(0, state.duration) : 0
        let current = min(duration, max(0, drag ?? (position.isFinite ? position : 0)))
        return VStack(spacing: 0) {
            GeometryReader { proxy in
                let width = max(proxy.size.width, 1)
                ZStack(alignment: .leading) {
                    Capsule().fill(colors.text.opacity(0.2))
                    Capsule().fill(colors.accent).frame(width: width * CGFloat(duration > 0 ? current / duration : 0))
                }.frame(height: 4).frame(height: 28).contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                        drag = min(1, max(0, Double(value.location.x / width))) * duration
                    }.onEnded { _ in
                        if let drag { mac.intent.perform(.seek(drag)) }
                        drag = nil
                    })
            }.frame(height: 28)
            if times {
                HStack { Text(verbatim: time(current)); Spacer(); Text(verbatim: time(duration)) }
                    .appFont(.caption).monospacedDigit()
            }
        }.focusable()
            .onMoveCommand { direction in
                guard direction == .left || direction == .right else { return }
                mac.intent.perform(.seek(min(duration, max(0, current + (direction == .right ? 10 : -10)))))
            }
            .accessibilityElement(children: .ignore).accessibilityLabel("Posición")
            .accessibilityValue(Text(verbatim: time(current)))
            .accessibilityAdjustableAction { direction in
                mac.intent.perform(.seek(min(duration, max(0, current + (direction == .increment ? 10 : -10)))))
            }.disabled(duration == 0).onChange(of: state.track?.id) { drag = nil }
    }

    private func time(_ value: Double) -> String {
        let seconds = Int(min(value, 31_536_000))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}
