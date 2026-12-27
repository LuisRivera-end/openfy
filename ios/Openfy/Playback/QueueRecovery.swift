import Foundation

enum PlaybackFailureKind: String, Sendable {
    /// One song cannot be played, YouTube asks this device to identify itself, network, or anything else.
    case restriction, access, transport, other

    /// Twin of `classifyPlaybackFailure` in `shared/utils/queue-recovery.ts`. `status` is nil without an HTTP answer.
    init(code: String?, status: Int?, availability: String?, accessReason: String?) {
        if code == "INVALID_ID" || code == "UNSUPPORTED_FORMAT" {
            self = .restriction
            return
        }
        // The iPhone envelope renames UNAVAILABLE when YouTube asks for a login.
        if ["UNAVAILABLE", "LOGIN_REQUIRED", "HUMAN_CHECK"].contains(code),
           let availability, ["LOGIN_REQUIRED", "UNPLAYABLE", "AGE_CHECK_REQUIRED"].contains(availability) {
            if accessReason == "HUMAN_CHECK" || accessReason == "SIGN_IN" {
                self = .access
            } else if availability != "LOGIN_REQUIRED" || ["AGE_CHECK", "PRIVATE", "MEMBERS_ONLY"].contains(accessReason) {
                self = .restriction
            } else {
                self = .access
            }
            return
        }
        if code == "AUDIO_UNAVAILABLE" { self = .transport; return }
        guard let status else { self = .transport; return }
        self = status == 408 || (500...599).contains(status) ? .transport : .other
    }

    /// nil when the error says nothing new (cancellation or a failure already classified).
    init?(_ error: Error) {
        switch error {
        case let ProviderError.provider(code, _, status, availability, accessReason):
            self.init(code: code, status: status, availability: availability, accessReason: accessReason)
        case ProviderError.timeout:
            self = .transport
        case let network as URLError:
            guard network.code != .cancelled else { return nil }
            self = .transport
        case AudioStreamError.resolveFailed, is CancellationError:
            return nil
        // A signed URL rejected again after its renewal: STREAM_REJECTED on the server.
        case AudioStreamError.badStatus(403), AudioStreamError.badStatus(410), AudioStreamError.truncated:
            self = .transport
        case let AudioStreamError.badStatus(status):
            self.init(code: nil, status: status, availability: nil, accessReason: nil)
        default:
            self = .other
        }
    }
}

enum RecoveryAction: String, Sendable { case skip, limit, end, offline, retry, networkStopped }

struct RecoveryNotice: Equatable, Sendable {
    let mediaId: String
    let action: RecoveryAction
    var number = 0
}

/// State for one playback queue, already in playback order.
/// Twin of `QueueRecovery.kt`, pinned by `queue-recovery-contract.json`.
struct QueueRecovery {
    static let skipDelayMs = 750
    static let retryDelaysMs = [1000, 2000]
    static let confirmMs = 3000
    static let maxRestrictions = 3

    private var failed: Set<String> = []
    private var consecutive = 0
    private var retries = 0
    var needsConfirmation: Bool { consecutive > 0 || retries > 0 }

    mutating func newQueue() {
        failed.removeAll()
        confirmed()
    }

    mutating func changedItem() { retries = 0 }

    mutating func confirmed() {
        consecutive = 0
        retries = 0
    }

    mutating func transport(_ id: String, online: Bool) -> RecoveryNotice {
        guard online else { return RecoveryNotice(mediaId: id, action: .offline) }
        guard retries < Self.retryDelaysMs.count else { return RecoveryNotice(mediaId: id, action: .networkStopped) }
        retries += 1
        return RecoveryNotice(mediaId: id, action: .retry, number: retries)
    }

    mutating func restricted(_ id: String, hasNext: Bool) -> RecoveryNotice {
        failed.insert(id)
        consecutive += 1
        let action: RecoveryAction = consecutive >= Self.maxRestrictions ? .limit : hasNext ? .skip : .end
        return RecoveryNotice(mediaId: id, action: action, number: consecutive)
    }

    /// Never wraps, even with repeat-all, and never overrides repeat-one.
    func nextIndex(_ index: Int, ids: [String], repeatOne: Bool) -> Int? {
        guard !repeatOne, ids.indices.contains(index) else { return nil }
        return ids.indices.first { $0 > index && ids[$0] != ids[index] && !failed.contains(ids[$0]) }
    }
}

extension RecoveryNotice {
    var delayMs: Int? {
        switch action {
        case .skip: QueueRecovery.skipDelayMs
        case .retry: QueueRecovery.retryDelaysMs[number - 1]
        default: nil
        }
    }

    var message: String {
        switch action {
        case .skip: String(localized: "Canción no disponible. Pasando a la siguiente…")
        case .end: String(localized: "Canción no disponible. Elige otra canción o vuelve a intentarlo.")
        case .limit: String(localized: "Tres canciones seguidas no están disponibles. Tu cola se conserva.")
        case .networkStopped: String(localized: "No se pudo conectar después de dos reintentos.")
        case .offline: String(localized: "Sin conexión. Cuando vuelva internet podrás reintentar.")
        case .retry: String(localized: "Reconectando… Intento \(number) de 2")
        }
    }
}
