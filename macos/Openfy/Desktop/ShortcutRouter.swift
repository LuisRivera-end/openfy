import AppKit

@MainActor
final class ShortcutRouter {
    static let shared = ShortcutRouter()
    static var guide: [ShortcutGuideEntry] { ShortcutsPage.defaultMacGuide }

    private static let keys: [UInt16: String] = [
        0: "A", 3: "F", 8: "C", 11: "B", 15: "R", 31: "O", 30: "]", 33: "[",
        37: "L", 40: "K", 45: "N", 46: "M", 49: "Space", 53: "Escape",
        123: "ArrowLeft", 124: "ArrowRight", 125: "ArrowDown", 126: "ArrowUp"
    ]

    static func command(_ key: String, flags: NSEvent.ModifierFlags = [],
                        editable: Bool = false, control: Bool = false) -> String? {
        if editable && !["MouseBack", "MouseForward", "BrowserBack", "BrowserForward"].contains(key) { return nil }
        if control && key == "Space" { return nil }
        switch (key, flags.intersection([.command, .control, .option, .shift])) {
        case ("Space", []): return "toggle-playback"
        case ("K", []): return "toggle-playback"
        case ("ArrowRight", [.command]): return "next"
        case ("ArrowLeft", [.command]): return "previous"
        case ("ArrowRight", [.shift]): return "seek-forward"
        case ("ArrowLeft", [.shift]): return "seek-backward"
        case ("ArrowUp", [.command]): return "volume-up"
        case ("ArrowDown", [.command]): return "volume-down"
        case ("M", []): return "mute"
        case ("A", []): return "shuffle"
        case ("R", []): return "repeat"
        case ("F", []): return "favorite"
        case ("B", []): return "big-picture"
        case ("F", [.command, .control]): return "big-picture"
        case ("C", []): return "queue"
        case ("L", []): return "lyrics"
        case ("K", [.command]): return "search"
        case ("F", [.command]): return "search"
        case ("[", [.command]): return "back"
        case ("BrowserBack", []): return "back"
        case ("MouseBack", []): return "back"
        case ("]", [.command]): return "forward"
        case ("BrowserForward", []): return "forward"
        case ("MouseForward", []): return "forward"
        case ("Escape", []): return "close"
        case ("M", [.command, .option]): return "mini-player"
        case ("N", [.command]): return "new-playlist"
        case ("O", [.command]): return "import"
        default: return nil
        }
    }

    // The focused SwiftUI element can be a virtual accessibility child of the hosting view.
    private static func focusedRole(in window: NSWindow) -> String? {
        guard let view = window.contentView else { return nil }
        guard view.responds(to: NSSelectorFromString("accessibilityFocusedUIElement")),
              let focused = view.value(forKey: "accessibilityFocusedUIElement") as? NSObject,
              focused.responds(to: NSSelectorFromString("accessibilityRole")),
              let name = focused.value(forKey: "accessibilityRole") as? String else { return nil }
        return name
    }

    func handle(_ event: NSEvent) -> Bool {
        guard let window = event.window, window.attachedSheet == nil, NSApp.modalWindow == nil else { return false }
        let key: String
        switch event.type {
        case .keyDown:
            guard let name = Self.keys[event.keyCode] else { return false }
            key = name
        case .otherMouseUp:
            guard event.buttonNumber == 3 || event.buttonNumber == 4 else { return false }
            key = event.buttonNumber == 3 ? "MouseBack" : "MouseForward"
        default: return false
        }
        let responder = window.firstResponder
        let role = Self.focusedRole(in: window) ?? ""
        let editing = responder is NSTextView || responder is NSTextField
            || ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"].contains(role)
            // The forms of Amigos answer their own keys and send back the shortcuts they do not use.
            || SocialWebView.owns(responder) && (!event.modifierFlags.contains(.command) || key.hasPrefix("Arrow"))
        let focused = responder is NSControl || ["AXButton", "AXCheckBox", "AXRadioButton", "AXSlider",
            "AXPopUpButton", "AXLink", "AXMenuButton", "AXTabGroup", "AXSwitch", "AXDisclosureTriangle"].contains(role)
        guard let action = Self.command(key, flags: event.modifierFlags, editable: editing, control: focused) else { return false }
        if event.type == .keyDown && event.isARepeat && !["seek-forward","seek-backward","volume-up","volume-down"].contains(action) {
            return true
        }
        // The shell owns Escape ordering (suggestions before panels).
        if action == "close" && !MacServices.shared.local.isBigPictureOpen { return false }
        return perform(action)
    }

    @discardableResult
    func perform(_ action: String) -> Bool {
        let mac = MacServices.shared
        let nav = mac.navigation
        let state = mac.intent.state
        switch action {
        case "back":
            // The expanded player covers the page: going back is leaving it.
            if nav.expanded { nav.expanded = false; return true }
            guard nav.canGoBack else { return false }
            nav.back()
        case "forward":
            guard !nav.expanded, nav.canGoForward else { return false }
            nav.forward()
        case "search":
            mac.windows?.showMain()
            nav.expanded = false
            nav.focusSearch()
        case "new-playlist": MacCommands.createPlaylist()
        case "import": MacAudioImport.choose()
        case "mini-player": mac.windows?.toggleMiniPlayer()
        case "close":
            if mac.local.isBigPictureOpen { mac.windows?.closeBigPicture() }
            else { return nav.handleEscape() }
        case "big-picture":
            if mac.local.isBigPictureOpen { mac.windows?.closeBigPicture() }
            else if state.track != nil { mac.windows?.openBigPicture() }
            else { return false }
        case "queue", "lyrics":
            guard state.track != nil else { return false }
            mac.windows?.showMain()
            nav.togglePanel(action == "queue" ? .queue : .lyrics)
        default:
            guard state.track != nil else { return false }
            let command: RemoteCommand
            switch action {
            case "toggle-playback": command = .toggle
            case "next": command = .next
            case "previous": command = .previous
            case "seek-forward", "seek-backward":
                guard state.duration > 0, state.duration.isFinite else { return false }
                let target = mac.intent.position + (action == "seek-forward" ? 10 : -10)
                command = .seek(min(state.duration, max(0, target)))
            case "shuffle": command = .shuffle(MixAnalysis.nextShuffleMode(state.shuffle))
            case "repeat": command = .repeatMode(state.repeatMode.next)
            case "favorite": command = .favorite(!state.favorite)
            case "mute":
                guard state.volume != nil else { return false }
                command = .mute(!state.muted)
            case "volume-up", "volume-down":
                guard let volume = state.volume else { return false }
                command = .volume(min(1, max(0, volume + (action == "volume-up" ? 0.1 : -0.1))))
            default: return false
            }
            mac.intent.perform(command)
        }
        return true
    }
}
