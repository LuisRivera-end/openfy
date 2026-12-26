import AppIntents
import Foundation

extension Notification.Name {
    static let openfyLinkShowSearch = Notification.Name("Openfy.Link.ShowSearch")
}

extension PhoneLinkDriver {
    func makeIntent(link: LinkModel) -> PlaybackIntent {
        let intent = PlaybackIntent(link: link, localState: { [local] in local.state },
                                    localPosition: { [local] in local.position },
                                    localAction: { [local] in local.perform($0) })
        PhoneIntents.bind(self, link: link)
        return intent
    }
}

/// Only app actions follow the selected device. MPRemoteCommandCenter and CarPlay retain their local player.
@MainActor
enum PhoneIntents {
    private static weak var driver: PhoneLinkDriver?
    private static weak var model: LinkModel?

    static func bind(_ owner: PhoneLinkDriver, link: LinkModel) {
        driver = owner
        model = link
    }

    static func unbind(_ owner: PhoneLinkDriver) {
        if driver === owner {
            driver = nil
            model = nil
        }
    }

    enum Failure: Error, LocalizedError {
        case inactive, missing, choose, failed
        var errorDescription: String? {
            switch self {
            case .inactive: return String(localized: "Abre Openfy y vuelve a intentarlo.")
            case .missing: return String(localized: "No hay una Mac disponible.")
            case .choose: return String(localized: "Elige una Mac en Openfy.")
            case .failed: return String(localized: "No se pudo continuar en tu Mac.")
            }
        }
    }

    static func destination(_ link: LinkModel) throws -> LinkPeer {
        if let selected = link.target {
            guard selected.system == .mac, selected.canControl else { throw Failure.missing }
            return selected
        }
        let available = link.peers.filter { $0.system == .mac && $0.canControl }
        guard let first = available.first else { throw Failure.missing }
        guard available.count == 1 else { throw Failure.choose }
        return first
    }

    private static func context() async throws -> (PhoneLinkDriver, LinkModel) {
        for _ in 0..<30 {
            if let driver, let model { return (driver, model) }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw Failure.inactive
    }

    static func control(_ command: RemoteCommand) async throws {
        let (owner, link) = try await context()
        let result: CommandResult
        if link.target == nil { result = owner.local.perform(command) }
        else { result = await link.send(command) }
        guard result == .accepted else { throw Failure.failed }
    }

    static func search(_ query: String) async throws {
        let (owner, _) = try await context()
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Failure.failed }
        owner.services.search.applyTerm(query)
        NotificationCenter.default.post(name: .openfyLinkShowSearch, object: nil)
    }

    static func continueOnMac() async throws {
        let (owner, link) = try await context()
        for _ in 0..<50 {
            if link.peers.contains(where: { $0.system == .mac && $0.canControl }) { break }
            try await Task.sleep(for: .milliseconds(100))
            guard driver === owner else { throw Failure.inactive }
        }
        let mac = try destination(link)
        do { try await link.play(on: mac) } catch { throw Failure.failed }
    }
}

struct PhonePlayIntent: AppIntent {
    static var title: LocalizedStringResource = "Reproducir"
    static var openAppWhenRun: Bool { true }

    @MainActor
    func perform() async throws -> some IntentResult {
        try await PhoneIntents.control(.play)
        return .result()
    }
}

struct PhonePauseIntent: AppIntent {
    static var title: LocalizedStringResource = "Pausar"
    static var openAppWhenRun: Bool { true }

    @MainActor
    func perform() async throws -> some IntentResult {
        try await PhoneIntents.control(.pause)
        return .result()
    }
}

struct PhoneNextIntent: AppIntent {
    static var title: LocalizedStringResource = "Siguiente canción"
    static var openAppWhenRun: Bool { true }

    @MainActor
    func perform() async throws -> some IntentResult {
        try await PhoneIntents.control(.next)
        return .result()
    }
}

struct PhonePreviousIntent: AppIntent {
    static var title: LocalizedStringResource = "Canción anterior"
    static var openAppWhenRun: Bool { true }

    @MainActor
    func perform() async throws -> some IntentResult {
        try await PhoneIntents.control(.previous)
        return .result()
    }
}

struct PhoneSearchIntent: AppIntent {
    static var title: LocalizedStringResource = "Buscar en Openfy"
    static var openAppWhenRun: Bool { true }
    @Parameter(title: "Búsqueda") var query: String

    @MainActor
    func perform() async throws -> some IntentResult {
        try await PhoneIntents.search(query)
        return .result()
    }
}

struct PhoneContinueOnMacIntent: AppIntent {
    static var title: LocalizedStringResource = "Continuar en mi Mac"
    static var openAppWhenRun: Bool { true }

    @MainActor
    func perform() async throws -> some IntentResult {
        try await PhoneIntents.continueOnMac()
        return .result()
    }
}
