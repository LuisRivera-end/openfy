import Foundation
#if os(macOS)
import AppKit
import os
#else
import UIKit
#endif

/// Small persistent log of playback and download events that survives a crash and can be shared from
/// Ajustes. Twin of Android's `DiagnosticsLog`: signed URLs, queries and tokens are removed before writing.
enum DiagnosticsLog {
    static let maxFileBytes = 256 * 1024
    static let trimTargetBytes = 160 * 1024
    static let maxMessageCharacters = 800
    private static let queue = DispatchQueue(label: "app.openfy.diagnostics", qos: .utility)
    private static let file = (try? LibraryDatabase.filesRoot())?.appendingPathComponent("diagnostics/events.log")

    static func redact(_ raw: String) -> String {
        var text = raw
        for (pattern, replacement) in [
            (#"https?://[^\s\])'"]*googlevideo\.com[^\s\])'"]*"#, "https://<redacted-googlevideo>"),
            (#"(https?://[^\s\])'"?]+)\?[^\s\])'"]*"#, "$1?<redacted>"),
            (#"Bearer\s+[A-Za-z0-9._~+/=-]+"#, "Bearer <redacted>"),
            (#"(sig|signature|\bs|token|key)=[^&\s\])'"]+"#, "$1=<redacted>"),
        ] {
            text = text.replacingOccurrences(of: pattern, with: replacement, options: [.regularExpression, .caseInsensitive])
        }
        return String(text.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ")
            .prefix(maxMessageCharacters))
    }

    static func info(_ tag: String, _ message: String) { record("I", tag, message) }
    static func warn(_ tag: String, _ message: String) { record("W", tag, message) }

    #if os(macOS)
    // Errors from the provider may contain a complete request or response. Persist only typed counters.
    static func safeEvent(_ message: String) -> String {
        let fields = message.prefix(2048).split(whereSeparator: \.isWhitespace).filter {
            $0.wholeMatch(of: #/(?:online|attempt|elapsedMs|durationMs|status|code|bytes|count|ready|playing)=(?:true|false|[0-9]{1,16})/#) != nil
        }
        return fields.isEmpty ? "event" : fields.joined(separator: " ")
    }
    // Older installations may still have unstructured log lines. Never export their free text.
    static func safeHistory(_ raw: String) -> String {
        raw.split(separator: "\n").compactMap { line -> String? in
            guard let match = line.wholeMatch(of: #/([0-9TZ:.-]{15,35} [IW]\/(?:Downloads|Motion|MixTrace|Playback|Mixup|Catalog|Contact|App): )(.+)/#)
            else { return nil }
            return String(match.1) + safeEvent(String(match.2))
        }.joined(separator: "\n")
    }

    private static let pending = OSAllocatedUnfairLock(initialState: 0)
    #endif

    private static func record(_ level: String, _ tag: String, _ message: String) {
        #if os(macOS)
        let accepted = pending.withLock { count in
            guard count < 128 else { return false }
            count += 1
            return true
        }
        guard accepted else { return }
        let category = ["Downloads", "Motion", "MixTrace", "Playback", "Mixup", "Catalog", "Contact"].contains(tag) ? tag : "App"
        let input = String(message.prefix(2048))
        let date = Date()
        queue.async {
            defer { pending.withLock { $0 -= 1 } }
            if let file { append("\(date.formatted(.iso8601)) \(level)/\(category): \(safeEvent(input))\n", to: file) }
        }
        #else
        let line = "\(Date().formatted(.iso8601)) \(level)/\(tag): \(redact(message))\n"
        queue.async { if let file { append(line, to: file) } }
        #endif
    }

    /// A logging failure never reaches playback.
    static func append(_ line: String, to file: URL) {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        var data = (try? Data(contentsOf: file)) ?? Data()
        if data.count > maxFileBytes {
            let tail = data.suffix(trimTargetBytes)
            data = Data(tail.drop { $0 != UInt8(ascii: "\n") }.dropFirst())
            try? data.write(to: file, options: .atomic)
        }
        if let handle = try? FileHandle(forWritingTo: file) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(line.utf8))
        } else {
            try? Data(line.utf8).write(to: file, options: .atomic)
        }
    }

    /// Recorded events, after the pending writes.
    static func events() async -> String {
        await withCheckedContinuation { continuation in
            #if os(macOS)
            queue.async { continuation.resume(returning: safeHistory(file.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "")) }
            #else
            queue.async { continuation.resume(returning: file.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "") }
            #endif
        }
    }

    /// Writes the report to a temporary file ready to share.
    @MainActor
    static func report(downloads: [DownloadRecord]) async throws -> URL {
        let info = Bundle.main.infoDictionary
        #if os(macOS)
        let states = Dictionary(grouping: downloads, by: \.downloadState).map { "\($0.key.rawValue)=\($0.value.count)" }.sorted()
        let total = downloads.reduce(Int64(0)) { sum, item in
            let result = sum.addingReportingOverflow(max(0, item.bytes))
            return result.overflow ? Int64.max : result.partialValue
        }
        let device = ProcessInfo.processInfo.operatingSystemVersionString
        let platform = "macOS"
        #else
        let states = Dictionary(grouping: downloads, by: \.state).map { "\($0.key)=\($0.value.count)" }.sorted()
        let total = downloads.reduce(Int64(0)) { $0 + $1.bytes }
        let device = "\(UIDevice.current.model) · iOS \(UIDevice.current.systemVersion)"
        let platform = "iOS"
        #endif
        let header = """
        === Openfy \(platform) Diagnostics ===
        Generated (UTC): \(Date().formatted(.iso8601))
        App: \(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))
        Device: \(device)
        Online: \(NetworkReachability.shared.isOnline) · Low power: \(ProcessInfo.processInfo.isLowPowerModeEnabled)
        Downloads: \(states.joined(separator: ", ")) · bytes=\(total)

        --- Recent events ---

        """
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = formatter.string(from: Date())
        return try await withCheckedThrowingContinuation { continuation in
            queue.async {
                continuation.resume(with: Result {
                    #if os(macOS)
                    let events = safeHistory(file.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "")
                    let output = FileManager.default.temporaryDirectory.appendingPathComponent("openfy-macos-logs-\(stamp).txt")
                    #else
                    let events = file.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
                    let output = FileManager.default.temporaryDirectory.appendingPathComponent("openfy-ios-logs-\(stamp).txt")
                    #endif
                    try Data((header + events).utf8).write(to: output, options: .atomic)
                    return output
                })
            }
        }
    }
}
