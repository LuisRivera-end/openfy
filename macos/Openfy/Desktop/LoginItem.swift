import AppKit
import Carbon
import ServiceManagement

enum LoginItem {
    enum State: String {
        case active = "Activo"
        case disabled = "Desactivado"
        case approval = "Pendiente de aprobación"
        case unavailable = "No disponible"
    }

    @MainActor static func state(_ service: any LoginItemControlling) -> State {
        switch service.status {
        case .enabled: return .active
        case .notRegistered: return .disabled
        case .requiresApproval: return .approval
        default: return .unavailable
        }
    }

    @MainActor static func statusText(_ service: (any LoginItemControlling)? = nil,
                                      locale: Locale) -> String {
        AppearancePreferences.localized(state(service ?? SystemLoginItemController()).rawValue, locale: locale)
    }

    static func silent(login: Bool, menuBar: Bool) -> Bool { login && menuBar }

    /// Capture during applicationWillFinishLaunching, before the open event is consumed.
    @MainActor static func silentLaunch(defaults: UserDefaults = .standard) -> Bool {
        let event = NSAppleEventManager.shared().currentAppleEvent
        let login = event?.eventID == kAEOpenApplication
            && event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        return silent(login: login, menuBar: defaults.object(forKey: MacPreferenceKeys.menuBar) as? Bool ?? true)
    }
}
