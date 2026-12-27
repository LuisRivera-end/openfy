import Foundation
import MetricKit

/// Keeps the last crash or hang that iOS reports after reopening the app. It stays on the phone until the user sends a report.
final class CrashDiagnostics: NSObject, MXMetricManagerSubscriber {
    static let shared = CrashDiagnostics()
    private static let maxStackBytes = 48 * 1024
    private static let file = (try? LibraryDatabase.filesRoot())?.appendingPathComponent("diagnostics/last-crash.txt")

    func start() {
        MXMetricManager.shared.add(self)
        #if os(macOS)
        MacDiagnostics.start()
        #endif
    }

    static func last() -> String { file.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "" }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        for payload in payloads {
            let date = payload.timeStampEnd.formatted(.iso8601)
            if let crash = payload.crashDiagnostics?.last {
                Self.save("""
                \(date) crash · Openfy \(crash.applicationVersion) (\(crash.metaData.applicationBuildVersion)) · \(crash.metaData.osVersion)
                exception=\(crash.exceptionType?.stringValue ?? "-") code=\(crash.exceptionCode?.stringValue ?? "-") signal=\(crash.signal?.stringValue ?? "-")
                reason=\(crash.terminationReason ?? "-")
                """, stack: crash.callStackTree)
            } else if let hang = payload.hangDiagnostics?.last {
                Self.save("\(date) hang · Openfy \(hang.applicationVersion) · \(hang.hangDuration.formatted())", stack: hang.callStackTree)
            }
        }
    }

    private static func save(_ header: String, stack: MXCallStackTree) {
        guard let file else { return }
        let frames = String(decoding: stack.jsonRepresentation().prefix(maxStackBytes), as: UTF8.self)
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data("\(header)\n\(frames)\n".utf8).write(to: file, options: .atomic)
    }
}
