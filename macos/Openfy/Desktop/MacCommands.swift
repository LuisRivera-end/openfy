import SwiftUI
import AppKit

private struct MacCommandLabels: Equatable {
    let settings: String
    let checkUpdates: String
    let createPlaylist: String
    let importAudio: String
    let search: String
    let back: String
    let forward: String
    let friends: String
    let expandedPlayer: String
    let queue: String
    let lyrics: String
    let playbackMenu: String
    let openBigPicture: String
    let closeBigPicture: String
    let miniPlayer: String
    let showMainWindow: String
    let shortcuts: String
    let contact: String
    let shareLogs: String
    let pause: String
    let play: String
    let nextTrack: String
    let previousTrack: String
    let seekForward: String
    let seekBackward: String
    let smartShuffle: String
    let shuffle: String
    let repeatOne: String
    let repeatAll: String
    let favorite: String
    let volumeUp: String
    let volumeDown: String
    let unmute: String
    let mute: String
    let continueHere: String
    let continueOnFormat: String

    @MainActor private static var cache: [String: MacCommandLabels] = [:]

    @MainActor
    static func cached(for locale: Locale) -> MacCommandLabels {
        let key = locale.identifier
        if let hit = cache[key] { return hit }
        if cache.count >= 8 { cache.removeAll(keepingCapacity: true) }
        let value = MacCommandLabels(locale: locale)
        cache[key] = value
        return value
    }

    private init(locale: Locale) {
        func l(_ key: String) -> String { AppearancePreferences.localized(key, locale: locale) }
        settings = l("Ajustes…")
        checkUpdates = l("Buscar actualizaciones")
        createPlaylist = l("Crear playlist")
        importAudio = l("Importar archivos de audio")
        search = l("Buscar")
        back = l("Atrás")
        forward = l("Adelante")
        friends = l("Amigos")
        expandedPlayer = l("Reproductor ampliado")
        queue = l("Cola de reproducción")
        lyrics = l("Letras")
        playbackMenu = l("Reproducción")
        openBigPicture = l("Abrir Big Picture")
        closeBigPicture = l("Cerrar Big Picture")
        miniPlayer = l("Minirreproductor")
        showMainWindow = l("Mostrar ventana principal")
        shortcuts = l("Atajos de teclado")
        contact = l("Contacto")
        shareLogs = l("Compartir logs")
        pause = l("Pausar")
        play = l("Reproducir")
        nextTrack = l("Siguiente canción")
        previousTrack = l("Canción anterior")
        seekForward = l("Avanzar 10 s")
        seekBackward = l("Retroceder 10 s")
        smartShuffle = l("Aleatorio inteligente")
        shuffle = l("Aleatorio")
        repeatOne = l("Repetir una canción")
        repeatAll = l("Repetir toda la cola")
        favorite = l("Favorita")
        volumeUp = l("Subir volumen")
        volumeDown = l("Bajar volumen")
        unmute = l("Reactivar el sonido")
        mute = l("Silenciar")
        continueHere = l("Continuar aquí")
        continueOnFormat = l("Continuar en %@")
    }
}

@MainActor
struct MacCommands: Commands {
    let coordinator: MacWindowCoordinator
    private let mac = MacServices.shared
    @Environment(\.openWindow) private var openWindow
    @AppStorage("openfy.language") private var language = "system"

    /// The menus exist before any window, so this is the way to open the first one.
    private func registerMainWindow() {
        let openWindow = openWindow
        coordinator.openMain = { openWindow(id: "main") }
    }

    var body: some Commands {
        let _ = registerMainWindow()
        let locale = AppearancePreferences.locale(language, system: .current)
        let labels = MacCommandLabels.cached(for: locale)

        CommandGroup(replacing: .appSettings) {
            Button { mac.windows?.openSettings(nil) } label: { Text(verbatim: labels.settings) }.keyboardShortcut(",")
            MacUpdatesCommandItem(mac: mac, title: labels.checkUpdates)
        }
        CommandGroup(replacing: .newItem) {
            Button { Self.createPlaylist() } label: { Text(verbatim: labels.createPlaylist) }
            Button { MacAudioImport.choose() } label: { Text(verbatim: labels.importAudio) }
        }
        CommandGroup(after: .toolbar) {
            MacNavigationCommands(mac: mac, labels: labels)
        }
        CommandMenu(LocalizedStringKey(labels.playbackMenu)) {
            MacTransportCommands(mac: mac, labels: labels)
            Divider()
            MacBigPictureCommand(mac: mac, labels: labels)
            Button { ShortcutRouter.shared.perform("mini-player") } label: { Text(verbatim: labels.miniPlayer) }
            MacTransferCommands(mac: mac, labels: labels)
        }
        CommandGroup(before: .windowList) {
            Button { mac.windows?.showMain() } label: { Text(verbatim: labels.showMainWindow) }
        }
        CommandGroup(replacing: .help) {
            Button { mac.windows?.openSettings(.shortcuts) } label: { Text(verbatim: labels.shortcuts) }
            Button { mac.windows?.openSettings(.contact) } label: { Text(verbatim: labels.contact) }
            Button { shareLogs() } label: { Text(verbatim: labels.shareLogs) }
        }
    }

    private func shareLogs() {
        mac.windows?.showMain()
        Task {
            do {
                let url = try await DiagnosticsLog.report(downloads: Array(mac.services.library.downloads.values))
                PlatformActions.share([url])
            } catch { DesktopText.alert("No se pudo completar") }
        }
    }

    static func createPlaylist() {
        let mac = MacServices.shared
        mac.windows?.showMain()
        let alert = NSAlert()
        alert.messageText = DesktopText.localized("Crear playlist")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 28))
        field.placeholderString = DesktopText.localized("Nombre de la playlist")
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: DesktopText.localized("Crear"))
        alert.addButton(withTitle: DesktopText.localized("Cancelar"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { DesktopText.alert("Escribe un nombre para la playlist."); return }
        do {
            let created = try mac.services.library.createPlaylist(name: name)
            mac.navigation.select(.playlist(created.id))
        } catch { DesktopText.alert("No se pudo completar", detail: libraryErrorMessage(error)) }
    }
}

/// Keeps `MacCommands.body` isolated from update polling state.
private struct MacUpdatesCommandItem: View {
    let mac: MacServices
    let title: String

    var body: some View {
        Button {
            mac.windows?.openSettings(.updates)
            MacUpdates.shared.check()
        } label: {
            Text(verbatim: title)
        }
        .disabled(MacUpdates.shared.checking || MacUpdates.shared.progress != nil)
    }
}

/// Observes navigation state and `hasCurrent` (not per-track playback state) so song switches
/// and mixes never rebuild the View/Toolbar command group.
private struct MacNavigationCommands: View {
    let mac: MacServices
    let labels: MacCommandLabels

    private var hasTrack: Bool {
        mac.link.target == nil ? mac.services.playback.hasCurrent : (mac.intent.state.track != nil)
    }

    var body: some View {
        let enabled = hasTrack
        Button { ShortcutRouter.shared.perform("search") } label: { Text(verbatim: labels.search) }
        Button { ShortcutRouter.shared.perform("back") } label: { Text(verbatim: labels.back) }
            .disabled(!mac.navigation.canGoBack && !mac.navigation.expanded)
        Button { ShortcutRouter.shared.perform("forward") } label: { Text(verbatim: labels.forward) }
            .disabled(!mac.navigation.canGoForward || mac.navigation.expanded)
        Button {
            mac.windows?.showMain()
            mac.navigation.expanded = false
            mac.social.toggle()
        } label: {
            Text(verbatim: labels.friends)
        }
        Divider()
        Button {
            mac.windows?.showMain()
            mac.navigation.expanded.toggle()
        } label: {
            Text(verbatim: labels.expandedPlayer)
        }
        .disabled(!enabled)
        Toggle(isOn: Binding(get: { mac.navigation.panel == .queue }, set: { _ in ShortcutRouter.shared.perform("queue") })) {
            Text(verbatim: labels.queue)
        }
        .disabled(!enabled)
        Toggle(isOn: Binding(get: { mac.navigation.panel == .lyrics }, set: { _ in ShortcutRouter.shared.perform("lyrics") })) {
            Text(verbatim: labels.lyrics)
        }
        .disabled(!enabled)
    }
}

/// Splits local transport items by individual observable fields so track changes and mixes
/// never rebuild the entire Playback menu.
private struct MacTransportCommands: View {
    let mac: MacServices
    let labels: MacCommandLabels

    var body: some View {
        if mac.link.target == nil {
            MacLocalTransportCommands(
                playback: mac.services.playback,
                library: mac.services.library,
                labels: labels
            )
        } else {
            MacRemoteTransportCommands(mac: mac, labels: labels)
        }
    }
}

private struct MacLocalTransportCommands: View {
    let playback: PlaybackController
    let library: LibraryRepository
    let labels: MacCommandLabels

    var body: some View {
        let hasTrack = playback.hasCurrent
        Group {
            MacLocalPlayPauseCommand(playback: playback, labels: labels)
            Button { ShortcutRouter.shared.perform("next") } label: { Text(verbatim: labels.nextTrack) }
            Button { ShortcutRouter.shared.perform("previous") } label: { Text(verbatim: labels.previousTrack) }
            MacLocalSeekCommands(playback: playback, labels: labels)
            Divider()
            MacLocalShuffleCommand(playback: playback, labels: labels, hasTrack: hasTrack)
            MacLocalRepeatCommand(playback: playback, labels: labels, hasTrack: hasTrack)
            MacLocalFavoriteCommand(playback: playback, library: library, title: labels.favorite, hasTrack: hasTrack)
        }
        .disabled(!hasTrack)
        Divider()
        Group {
            Button { ShortcutRouter.shared.perform("volume-up") } label: { Text(verbatim: labels.volumeUp) }
            Button { ShortcutRouter.shared.perform("volume-down") } label: { Text(verbatim: labels.volumeDown) }
            MacLocalMuteCommand(playback: playback, labels: labels, hasTrack: hasTrack)
        }
        .disabled(!hasTrack)
    }
}

private struct MacLocalPlayPauseCommand: View {
    let playback: PlaybackController
    let labels: MacCommandLabels

    var body: some View {
        Button { ShortcutRouter.shared.perform("toggle-playback") } label: {
            Text(verbatim: playback.status == .playing ? labels.pause : labels.play)
        }
    }
}

private struct MacLocalSeekCommands: View {
    let playback: PlaybackController
    let labels: MacCommandLabels

    var body: some View {
        let disabled = playback.duration <= 0
        Button { ShortcutRouter.shared.perform("seek-forward") } label: { Text(verbatim: labels.seekForward) }
            .disabled(disabled)
        Button { ShortcutRouter.shared.perform("seek-backward") } label: { Text(verbatim: labels.seekBackward) }
            .disabled(disabled)
    }
}

private struct MacLocalShuffleCommand: View {
    let playback: PlaybackController
    let labels: MacCommandLabels
    let hasTrack: Bool

    var body: some View {
        let mode = playback.shuffleMode
        Toggle(isOn: Binding(get: { mode != .off }, set: { _ in ShortcutRouter.shared.perform("shuffle") })) {
            Text(verbatim: mode == .smart ? labels.smartShuffle : labels.shuffle)
        }
        .disabled(!hasTrack)
    }
}

private struct MacLocalRepeatCommand: View {
    let playback: PlaybackController
    let labels: MacCommandLabels
    let hasTrack: Bool

    var body: some View {
        let mode = playback.repeatMode
        Toggle(isOn: Binding(get: { mode != .off }, set: { _ in ShortcutRouter.shared.perform("repeat") })) {
            Text(verbatim: mode == .one ? labels.repeatOne : labels.repeatAll)
        }
        .disabled(!hasTrack)
    }
}

private struct MacLocalFavoriteCommand: View {
    let playback: PlaybackController
    @ObservedObject var library: LibraryRepository
    let title: String
    let hasTrack: Bool

    var body: some View {
        let isFav = playback.current.map { library.favoriteIds.contains($0.songId) } ?? false
        Toggle(isOn: Binding(get: { isFav }, set: { _ in ShortcutRouter.shared.perform("favorite") })) {
            Text(verbatim: title)
        }
        .disabled(!hasTrack)
    }
}

private struct MacLocalMuteCommand: View {
    @ObservedObject var playback: PlaybackController
    let labels: MacCommandLabels
    let hasTrack: Bool

    var body: some View {
        let muted = playback.isMuted
        Toggle(isOn: Binding(get: { muted }, set: { _ in ShortcutRouter.shared.perform("mute") })) {
            Text(verbatim: muted ? labels.unmute : labels.mute)
        }
        .disabled(!hasTrack)
    }
}

private struct MacRemoteTransportCommands: View {
    let mac: MacServices
    let labels: MacCommandLabels

    var body: some View {
        let state = mac.intent.state
        let hasTrack = state.track != nil
        Group {
            action(state.status == .playing ? labels.pause : labels.play, "toggle-playback")
            action(labels.nextTrack, "next")
            action(labels.previousTrack, "previous")
            action(labels.seekForward, "seek-forward").disabled(state.duration <= 0)
            action(labels.seekBackward, "seek-backward").disabled(state.duration <= 0)
            Divider()
            marked(state.shuffle == .smart ? labels.smartShuffle : labels.shuffle, "shuffle", state.shuffle != .off, hasTrack: hasTrack)
            marked(state.repeatMode == .one ? labels.repeatOne : labels.repeatAll, "repeat", state.repeatMode != .off, hasTrack: hasTrack)
            marked(labels.favorite, "favorite", state.favorite, hasTrack: hasTrack)
        }
        .disabled(!hasTrack)
        if state.volume != nil {
            Divider()
            Group {
                action(labels.volumeUp, "volume-up")
                action(labels.volumeDown, "volume-down")
                marked(state.muted ? labels.unmute : labels.mute, "mute", state.muted, hasTrack: hasTrack)
            }
            .disabled(!hasTrack)
        }
    }

    // Only the local event router binds physical keys. Global menu equivalents would steal text editing.
    private func action(_ title: String, _ command: String) -> some View {
        Button { ShortcutRouter.shared.perform(command) } label: { Text(verbatim: title) }
    }

    private func marked(_ title: String, _ command: String, _ selected: Bool, hasTrack: Bool) -> some View {
        Toggle(isOn: Binding(get: { selected }, set: { _ in ShortcutRouter.shared.perform(command) })) {
            Text(verbatim: title)
        }
        .disabled(!hasTrack)
    }
}

private struct MacBigPictureCommand: View {
    let mac: MacServices
    let labels: MacCommandLabels

    private var hasTrack: Bool {
        mac.link.target == nil ? mac.services.playback.hasCurrent : (mac.intent.state.track != nil)
    }

    var body: some View {
        let isOpen = mac.local.isBigPictureOpen
        Button { ShortcutRouter.shared.perform("big-picture") } label: {
            Text(verbatim: isOpen ? labels.closeBigPicture : labels.openBigPicture)
        }
        .disabled(!hasTrack && !isOpen)
    }
}

private struct MacTransferCommands: View {
    let mac: MacServices
    let labels: MacCommandLabels

    private var hasTrack: Bool {
        mac.link.target == nil ? mac.services.playback.hasCurrent : (mac.intent.state.track != nil)
    }

    var body: some View {
        if let peer = mac.link.target {
            Button { transfer(peer, here: true) } label: { Text(verbatim: labels.continueHere) }
                .disabled(!peer.canControl || !hasTrack)
        } else {
            ForEach(mac.link.peers) { peer in
                if peer.canControl {
                    Button { transfer(peer, here: false) } label: {
                        Text(verbatim: String(format: labels.continueOnFormat, peer.name))
                    }
                    .disabled(!hasTrack)
                }
            }
        }
    }

    private func transfer(_ peer: LinkPeer, here: Bool) {
        Task {
            do {
                if here { try await mac.link.continueHere(from: peer) }
                else { try await mac.link.play(on: peer) }
            } catch { DesktopText.alert("errors.handoffFailed") }
        }
    }
}
