import AppKit

@MainActor
enum DesktopText {
    static func localized(_ key: String) -> String {
        let language = MacServices.shared.services.preferencesDefaults.string(forKey: "openfy.language") ?? "system"
        return AppearancePreferences.localized(key, locale: AppearancePreferences.locale(language, system: .current))
    }

    static func alert(_ key: String, detail: String = "") {
        let alert = NSAlert()
        alert.messageText = localized(key)
        alert.informativeText = detail
        alert.addButton(withTitle: localized("Aceptar"))
        let window = NSApp.keyWindow ?? NSApp.windows.first { $0.isVisible && $0.canBecomeMain && $0.attachedSheet == nil }
        if let window { alert.beginSheetModal(for: window); return }
        // Never inside the caller's task: nothing else on the main actor would run until it is answered.
        RunLoop.main.perform { MainActor.assumeIsolated { _ = alert.runModal() } }
    }
}

@MainActor
final class DockMenu: NSObject {
    static let shared = DockMenu()

    func menu() -> NSMenu {
        let state = MacServices.shared.intent.state
        let menu = NSMenu()
        menu.autoenablesItems = false
        if let track = state.track {
            let title = [track.title, track.artist].filter { !$0.isEmpty }.joined(separator: " — ")
            menu.addItem(withTitle: title, action: nil, keyEquivalent: "").isEnabled = false
            menu.addItem(.separator())
        }
        func add(_ key: String, _ command: String, always: Bool = false) {
            let item = menu.addItem(withTitle: DesktopText.localized(key), action: #selector(run(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = command
            item.isEnabled = always || state.track != nil
            if command == "favorite" { item.state = state.favorite ? .on : .off }
        }
        add(state.status == .playing ? "Pausar" : "Reproducir", "toggle-playback")
        add("Siguiente canción", "next")
        add("Canción anterior", "previous")
        add("Favorita", "favorite")
        menu.addItem(.separator())
        add("Importar archivos de audio", "import", always: true)
        add("Mostrar ventana principal", "main", always: true)
        return menu
    }

    @objc private func run(_ item: NSMenuItem) {
        guard let command = item.representedObject as? String else { return }
        if command == "main" { MacServices.shared.windows?.showMain() }
        else { ShortcutRouter.shared.perform(command) }
    }
}
