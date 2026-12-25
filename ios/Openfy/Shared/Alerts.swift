import Foundation
import GRDB

/// Explains a failure without technical detail. Twin of `alerts.ts`, `Alerts.cs` and `Alerts.kt`, pinned by
/// `tests/fixtures/alerts-contract.json`. Texts live in `Localizable.strings` as `alerts.*`.
enum AlertSeverity: String, Sendable { case error, warning, success, info }
enum AlertAction: String, Sendable { case retry, refresh, none }

enum AlertReason: String, CaseIterable, Sendable {
    case offline, timeout, pcUnavailable, unavailable, restricted, signIn, humanCheck, rateLimited, server
    case noSpace, permission, invalidFile, damagedCopy, conflict, expired, inUse, unknown

    var severity: AlertSeverity {
        switch self {
        case .unavailable, .restricted, .server, .noSpace, .permission, .invalidFile, .damagedCopy, .unknown: .error
        default: .warning
        }
    }

    var action: AlertAction {
        switch self {
        case .timeout, .pcUnavailable, .server, .inUse, .unknown: .retry
        case .expired: .refresh
        default: .none
        }
    }
}

/// Technical detail of a failure. It is only classified, never shown.
struct AlertFailure: Equatable, Sendable {
    var cause: String?
    var code: String?
    var status: Int?
    var availability: String?
    var accessReason: String?
}

enum Alerts {
    static let operations = ["action", "play", "load", "search", "suggestions", "lyrics", "download", "storage", "import", "favorite",
                             "saveAlbum", "addToPlaylist", "createPlaylist", "updatePlaylist", "deletePlaylist", "deleteSong", "sync", "update"]

    static func classify(_ failure: AlertFailure) -> AlertReason {
        switch failure.cause {
        case "offline": return .offline
        case "timeout": return .timeout
        case "pcUnavailable": return .pcUnavailable
        case "noSpace": return .noSpace
        case "permission": return .permission
        case "invalidFile": return .invalidFile
        case "damagedCopy": return .damagedCopy
        case "unavailable": return .unavailable
        default: break
        }
        switch failure.code {
        case "NO_SPACE": return .noSpace
        case "INVALID_ID", "UNSUPPORTED_FORMAT", "NOT_FOUND": return .unavailable
        case "SEARCH_EXPIRED", "INVALID_CURSOR": return .expired
        case "ASSET_IN_USE": return .inUse
        case "AUDIO_UNAVAILABLE", "STREAM_REJECTED", "PROVIDER_UNAVAILABLE": return .server
        case "UNAVAILABLE", "LOGIN_REQUIRED", "HUMAN_CHECK":
            if failure.accessReason == "HUMAN_CHECK" || failure.code == "HUMAN_CHECK" { return .humanCheck }
            if failure.accessReason == "SIGN_IN" { return .signIn }
            if let reason = failure.accessReason, ["AGE_CHECK", "PRIVATE", "MEMBERS_ONLY"].contains(reason) { return .restricted }
            if failure.availability == "AGE_CHECK_REQUIRED" { return .restricted }
            if failure.availability == "LOGIN_REQUIRED" || failure.code == "LOGIN_REQUIRED" { return .signIn }
            return .unavailable
        default: break
        }
        switch failure.status {
        case 401, 403: return .permission
        case 404: return .unavailable
        case 408, 504: return .timeout
        case 409: return .conflict
        case 410: return .expired
        case 413, 415: return .invalidFile
        case 429: return .rateLimited
        case 507: return .noSpace
        case let status? where (500...599).contains(status): return .server
        default: return .unknown
        }
    }

    /// Milliseconds on screen; nil stays until it is used, dismissed or replaced.
    static func duration(_ severity: AlertSeverity, hasAction: Bool) -> Int? {
        if hasAction { return nil }
        return severity == .success || severity == .info ? 4000 : 8000
    }

    /// Whether a song that stopped with an error offers Retry. `recovery` is the step of `QueueRecovery`, if any.
    static func playbackRetry(recovery: RecoveryAction?, online: Bool) -> Bool {
        recovery != .skip && recovery != .retry && (recovery != .offline || online)
    }

    /// Reads what an error knows.
    static func failure(_ error: Error, online: Bool = NetworkReachability.shared.isOnline) -> AlertFailure {
        let interrupted = AlertFailure(cause: online ? "timeout" : "offline")
        let unreachable = online ? AlertFailure(code: "PROVIDER_UNAVAILABLE") : AlertFailure(cause: "offline")
        switch error {
        case ProviderError.timeout:
            return interrupted
        case let ProviderError.provider(code, _, status, availability, accessReason):
            return AlertFailure(code: code, status: status, availability: availability, accessReason: accessReason)
        case is ProviderHTTPError, is DecipherError:
            return AlertFailure(code: "PROVIDER_UNAVAILABLE")
        case let audio as AudioStreamError:
            switch audio {
            case .verificationRequired: return AlertFailure(code: "HUMAN_CHECK")
            case .loginRequired: return AlertFailure(code: "LOGIN_REQUIRED")
            case .rateLimited: return AlertFailure(status: 429)
            case .restricted: return AlertFailure(cause: "unavailable")
            // YouTube rejecting or expiring an audio address says nothing about the user's permissions.
            case .badStatus(401), .badStatus(403), .badStatus(410): return AlertFailure(code: "STREAM_REJECTED")
            case let .badStatus(status): return AlertFailure(status: status)
            default: return AlertFailure(code: "AUDIO_UNAVAILABLE")
            }
        case let sync as SyncClientError:
            switch sync {
            case .conflict: return AlertFailure(status: 409)
            case .unauthorized, .pinMismatch, .notLinked: return AlertFailure(cause: "permission")
            case let .serverError(statusCode, _): return AlertFailure(status: statusCode)
            default: return AlertFailure(cause: "pcUnavailable")
            }
        case let library as LibraryError:
            switch library {
            case .notFound: return AlertFailure(cause: "unavailable")
            case .unsupportedFile: return AlertFailure(cause: "invalidFile")
            default: return AlertFailure()
            }
        case let network as URLError:
            switch network.code {
            case .timedOut: return interrupted
            case .notConnectedToInternet, .dataNotAllowed: return AlertFailure(cause: "offline")
            default: return unreachable
            }
        case let database as DatabaseError where database.resultCode == .SQLITE_FULL:
            return AlertFailure(cause: "noSpace")
        default:
            return systemFailure(error as NSError)
        }
    }

    private static func systemFailure(_ error: NSError) -> AlertFailure {
        if error.domain == NSCocoaErrorDomain {
            switch error.code {
            case NSFileWriteOutOfSpaceError: return AlertFailure(cause: "noSpace")
            case NSFileReadNoPermissionError, NSFileWriteNoPermissionError: return AlertFailure(cause: "permission")
            case NSFileNoSuchFileError, NSFileReadNoSuchFileError: return AlertFailure(cause: "unavailable")
            case NSFileReadCorruptFileError: return AlertFailure(cause: "invalidFile")
            default: break
            }
        }
        if error.domain == NSPOSIXErrorDomain, error.code == Int(ENOSPC) { return AlertFailure(cause: "noSpace") }
        if let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError { return systemFailure(underlying) }
        return AlertFailure()
    }

    // MARK: - Texts

    /// Language chosen in Ajustes, for code that builds texts outside a view.
    static var locale: Locale {
        AppearancePreferences.locale(UserDefaults.standard.string(forKey: "openfy.language") ?? "system", system: .autoupdatingCurrent)
    }

    static func text(_ reason: AlertReason, locale: Locale = Alerts.locale) -> String {
        AppearancePreferences.localized("alerts.reasons.\(reason.rawValue)", locale: locale)
    }

    /// "No se pudo reproducir la canción. YouTube pide iniciar sesión…"
    static func text(_ operation: String, _ reason: AlertReason, locale: Locale = Alerts.locale) -> String {
        "\(AppearancePreferences.localized("alerts.operations.\(operation)", locale: locale)). \(text(reason, locale: locale))"
    }
}
