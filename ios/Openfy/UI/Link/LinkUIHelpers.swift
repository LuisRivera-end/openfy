#if os(iOS)
import Foundation
import SwiftUI

/// Stable accessibility identifiers for Openfy Link views on iOS.
enum PhoneLinkIdentifiers {
    static let continueBanner = "openfy.link.continueBanner"
    static let continueAction = "openfy.link.continueAction"
    static let continueDismiss = "openfy.link.continueDismiss"
    static let devicePickerButton = "openfy.link.devicePicker.button"
    static let devicePickerSheet = "openfy.link.devicePicker.sheet"
    static let devicePickerLocal = "openfy.link.devicePicker.local"
    static let devicePickerContinueHere = "openfy.link.devicePicker.continueHere"
    static let devicePickerAirPlay = "openfy.link.devicePicker.airPlay"
    static let pairingCompareOverlay = "openfy.link.pairing.compare"
    static let pairingCompareCode = "openfy.link.pairing.code"
    static let pairingCompareAccept = "openfy.link.pairing.accept"
    static let pairingCompareReject = "openfy.link.pairing.reject"
    static let firstCopySheet = "openfy.link.firstCopy.sheet"
    static let firstCopyStart = "openfy.link.firstCopy.start"
    static let firstCopyResume = "openfy.link.firstCopy.resume"
    static let firstCopyCancel = "openfy.link.firstCopy.cancel"
    static let remoteBanner = "openfy.link.remote.banner"
    static let remoteVolumeSlider = "openfy.link.remote.volumeSlider"
    static let remoteVolumeMute = "openfy.link.remote.volumeMute"
    static let remoteBigPicture = "openfy.link.remote.bigPicture"
    static let devicesRoot = "openfy.settings.devices"
    static let devicesAddButton = "openfy.settings.devices.add"
}

/// Pure selection, sorting, formatting, and capability rules for Openfy Link on iPhone.
enum PhoneDevicePickerLogic {
    static func sortedPeers(_ peers: [LinkPeer]) -> [LinkPeer] {
        peers.sorted { lhs, rhs in
            let lRank = statusRank(lhs.status)
            let rRank = statusRank(rhs.status)
            if lRank != rRank { return lRank < rRank }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    private static func statusRank(_ status: LinkPeer.Status) -> Int {
        switch status {
        case .online: return 0
        case .connecting: return 1
        case .suspended: return 2
        case .offline: return 3
        }
    }

    static func iconName(for system: LinkPeer.System) -> String {
        switch system {
        case .mac: return "laptopcomputer"
        case .iphone: return "iphone"
        case .pc: return "desktopcomputer"
        case .android: return "iphone"
        }
    }

    static func statusText(
        for peer: LinkPeer,
        isTarget: Bool,
        remoteTrackTitle: String?,
        locale: Locale
    ) -> String {
        switch peer.status {
        case .online:
            if isTarget, let title = remoteTrackTitle, !title.isEmpty {
                return formatted("Sonando · %@", locale: locale, title)
            }
            return AppearancePreferences.localized(
                peer.canControl ? "Conectado" : "Solo sincronización",
                locale: locale
            )
        case .connecting:
            return AppearancePreferences.localized("Conectando…", locale: locale)
        case .suspended:
            return AppearancePreferences.localized("En pausa en segundo plano", locale: locale)
        case .offline:
            return AppearancePreferences.localized("Sin conexión", locale: locale)
        }
    }

    static func playingOnLabel(for peer: LinkPeer, locale: Locale) -> String {
        formatted("En %@", locale: locale, peer.name)
    }

    static func formatVerificationCode(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let digits = trimmed.filter(\.isNumber)
        if digits.count == 6 && digits.count == trimmed.filter({ !$0.isWhitespace }).count {
            let mid = digits.index(digits.startIndex, offsetBy: 3)
            return "\(digits[..<mid]) \(digits[mid...])"
        }
        return trimmed
    }

    static func spokenVerificationCode(_ raw: String) -> String {
        raw.filter { !$0.isWhitespace && $0 != "-" }
            .map(String.init)
            .joined(separator: " ")
    }

    static func importPartTitle(_ part: ImportPart, locale: Locale) -> String {
        let key: String
        switch part {
        case .favorites: key = "Favoritas"
        case .playlists: key = "Playlists"
        case .albums: key = "Álbumes"
        case .history: key = "Historial"
        case .downloads: key = "Descargas"
        case .localFiles: key = "Archivos propios"
        case .theme: key = "Tema"
        case .equalizer: key = "Ecualizador"
        }
        return AppearancePreferences.localized(key, locale: locale)
    }

    static func importPartIcon(_ part: ImportPart) -> String {
        switch part {
        case .favorites: return "heart"
        case .playlists: return "music.note.list"
        case .albums: return "opticaldisc"
        case .history: return "clock.arrow.circlepath"
        case .downloads: return "arrow.down.circle"
        case .localFiles: return "folder"
        case .theme: return "paintpalette"
        case .equalizer: return "slider.vertical.3"
        }
    }

    static func transferFraction(_ transfer: TransferProgress) -> Double {
        if transfer.totalBytes > 0 {
            return min(1, max(0, Double(transfer.bytes) / Double(transfer.totalBytes)))
        }
        if transfer.total > 0 {
            return min(1, max(0, Double(transfer.completed) / Double(transfer.total)))
        }
        return 0
    }

    static func transferDetail(_ transfer: TransferProgress, locale: Locale) -> String {
        let format = AppearancePreferences.localized("%@ de %@", locale: locale)
        var segments: [String] = []
        if transfer.total > 0 {
            segments.append(String(format: format, "\(transfer.completed)", "\(transfer.total)"))
        }
        if transfer.totalBytes > 0 {
            let done = ByteCountFormatter.string(fromByteCount: transfer.bytes, countStyle: .file)
            let total = ByteCountFormatter.string(fromByteCount: transfer.totalBytes, countStyle: .file)
            segments.append(String(format: format, done, total))
        }
        return segments.joined(separator: " · ")
    }

    static func estimateSummary(songs: Int, bytes: Int64, locale: Locale) -> String {
        let songLabel: String
        if songs == 1 {
            songLabel = AppearancePreferences.localized("1 canción", locale: locale)
        } else {
            songLabel = String(format: AppearancePreferences.localized("%lld canciones", locale: locale), Int64(songs))
        }
        if bytes > 0 {
            let size = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
            return "\(songLabel) · \(size)"
        }
        return songLabel
    }

    static func failureKey(for failure: LinkFailure) -> String {
        switch failure {
        case .unavailable: return "errors.linkUnavailable"
        case .rejected: return "errors.linkRejected"
        case .suspended: return "errors.linkSuspended"
        case .fileOnOtherDevice: return "errors.fileOnOtherDevice"
        case .noSpace: return "errors.linkNoSpace"
        case .staleQueue: return "alerts.reasons.conflict"
        case .limit: return "alerts.reasons.rateLimited"
        case .invalid: return "alerts.reasons.unknown"
        }
    }

    static func failureMessage(for error: Error, locale: Locale) -> String {
        if let linkFailure = error as? LinkFailure {
            return AppearancePreferences.localized(failureKey(for: linkFailure), locale: locale)
        }
        return AppearancePreferences.localized("errors.handoffFailed", locale: locale)
    }

    static func supports(_ capability: String, peer: LinkPeer) -> Bool {
        peer.capabilities.contains(capability)
    }

    static func hasLinkedMac(_ peers: [LinkPeer]) -> Bool {
        peers.contains { $0.system == .mac }
    }

    static func remoteMoveCommand(keys: [String], fromOffsets: IndexSet, toOffset: Int) -> RemoteCommand? {
        guard let from = fromOffsets.first, keys.indices.contains(from) else { return nil }
        guard toOffset != from && toOffset != from + 1 else { return nil }
        let clamped = min(max(0, toOffset), keys.count)
        let id = keys[from]
        let before: String? = clamped < keys.count ? keys[clamped] : nil
        guard before != id else { return nil }
        return .queueMove(id: id, before: before)
    }

    static func remoteMoveCommand(keys: [String], id: String, down: Bool) -> RemoteCommand? {
        guard let index = keys.firstIndex(of: id) else { return nil }
        if down {
            guard index + 1 < keys.count else { return nil }
            let target: String? = index + 2 < keys.count ? keys[index + 2] : nil
            guard target != id else { return nil }
            return .queueMove(id: id, before: target)
        } else {
            guard index > 0 else { return nil }
            let target = keys[index - 1]
            guard target != id else { return nil }
            return .queueMove(id: id, before: target)
        }
    }

    static func formatted(_ key: String, locale: Locale, _ arg: String) -> String {
        String(format: AppearancePreferences.localized(key, locale: locale), arg)
    }
}
#endif
