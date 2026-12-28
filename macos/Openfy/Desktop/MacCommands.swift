import SwiftUI
import AppKit

@MainActor
struct MacCommands: Commands {
    let coordinator: MacWindowCoordinator
    private let mac = MacServices.shared
    @Environment(\.openWindow) private var openWindow
    @AppStorage("openfy.language") private var language = "system"

    private func label(_ key: String) -> Text {
        Text(verbatim: AppearancePreferences.localized(key, locale: AppearancePreferences.locale(language, system: .current)))
    }

    /// The menus exist before any window, so this is the way to open the first one.
    private func registerMainWindow() {
        let openWindow = openWindow
        coordinator.openMain = { openWindow(id: "main") }
    }

    var body: some Commands {
        let _ = registerMainWindow()
        CommandGroup(replacing: .appSettings) {
            Button { mac.windows?.openSettings(nil) } label: { label("Ajustes…") }.keyboardShortcut(",")
            Button { mac.windows?.openSettings(.updates); MacUpdates.shared.check() } label: { label("Buscar actualizaciones") }
                .disabled(MacUpdates.shared.checking || MacUpdates.shared.progress != nil)
        }
        CommandGroup(replacing: .newItem) {
            Button { Self.createPlaylist() } label: { label("Crear playlist") }
            Button { MacAudioImport.choose() } label: { label("Importar archivos de audio") }
        }
        CommandGroup(after: .toolbar) {
            action("Buscar", "search")
            action("Atrás", "back").disabled(!mac.navigation.canGoBack)
            action("Adelante", "forward").disabled(!mac.navigation.canGoForward)
            Divider()
            Button { mac.windows?.showMain(); mac.navigation.expanded.toggle() } label: { label("Reproductor ampliado") }
                .disabled(mac.intent.state.track == nil)
            marked("Cola de reproducción", "queue", mac.navigation.panel == .queue)
            marked("Letras", "lyrics", mac.navigation.panel == .lyrics)
        }
        CommandMenu(LocalizedStringKey(AppearancePreferences.localized("Reproducción", locale: AppearancePreferences.locale(language, system: .current)))) {
            transport
            Divider()
            action(mac.local.isBigPictureOpen ? "Cerrar Big Picture" : "Abrir Big Picture", "big-picture")
                .disabled(mac.intent.state.track == nil && !mac.local.isBigPictureOpen)
            action("Minirreproductor", "mini-player")
            transfers
        }
        CommandGroup(before: .windowList) {
            Button { mac.windows?.showMain() } label: { label("Mostrar ventana principal") }
        }
        CommandGroup(replacing: .help) {
            Button { mac.windows?.openSettings(.shortcuts) } label: { label("Atajos de teclado") }
            Button { mac.windows?.openSettings(.contact) } label: { label("Contacto") }
            Button { shareLogs() } label: { label("Compartir logs") }
        }
    }

    // Only the local event router binds physical keys. Global menu equivalents would steal text editing.
    private func action(_ key: String, _ command: String) -> some View {
        Button { ShortcutRouter.shared.perform(command) } label: { label(key) }
    }

    private func marked(_ key: String, _ command: String, _ selected: Bool) -> some View {
        Toggle(isOn: Binding(get: { selected }, set: { _ in ShortcutRouter.shared.perform(command) })) {
            label(key)
        }.disabled(mac.intent.state.track == nil)
    }

    @ViewBuilder private var transport: some View {
        let state = mac.intent.state
        Group {
            action(state.status == .playing ? "Pausar" : "Reproducir", "toggle-playback")
            action("Siguiente canción", "next")
            action("Canción anterior", "previous")
            action("Avanzar 10 s", "seek-forward").disabled(state.duration <= 0)
            action("Retroceder 10 s", "seek-backward").disabled(state.duration <= 0)
            Divider()
            marked(state.shuffle == .smart ? "Aleatorio inteligente" : "Aleatorio", "shuffle", state.shuffle != .off)
            marked(state.repeatMode == .one ? "Repetir una canción" : "Repetir toda la cola", "repeat", state.repeatMode != .off)
            marked("Favorita", "favorite", state.favorite)
        }.disabled(state.track == nil)
        if state.volume != nil {
            Divider()
            Group {
                action("Subir volumen", "volume-up")
                action("Bajar volumen", "volume-down")
                marked(state.muted ? "Reactivar el sonido" : "Silenciar", "mute", state.muted)
            }.disabled(state.track == nil)
        }
    }

    @ViewBuilder private var transfers: some View {
        if let peer = mac.link.target {
            Button { transfer(peer, here: true) } label: { label("Continuar aquí") }
                .disabled(!peer.canControl || mac.intent.state.track == nil)
        } else {
            ForEach(mac.link.peers) { peer in
                if peer.canControl {
                    Button { transfer(peer, here: false) } label: {
                        Text(verbatim: String(format: DesktopText.localized("Continuar en %@"), peer.name))
                    }.disabled(mac.intent.state.track == nil)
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
