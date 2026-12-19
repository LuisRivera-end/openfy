import Foundation

/// Only fixed categories leave the HTTP client. Never retain request URLs or headers.
enum ProviderStage: String, CaseIterable, Sendable {
    case setup = "sesión"
    case script = "script"
    case metadata = "metadatos"

    init(path: String) {
        if path.hasSuffix("/base.js") || path.hasSuffix("/iframe_api") { self = .script }
        else if path.hasSuffix("/player") { self = .metadata }
        else { self = .setup }
    }
}

/// One provider instance per diagnostic run. A new counter set is used for each selection.
final class ProviderDurations: @unchecked Sendable {
    private let lock = NSLock()
    private var totals: [ProviderStage: Int] = [:]
    func add(_ stage: ProviderStage, milliseconds: Int) {
        lock.withLock { totals[stage, default: 0] += milliseconds }
    }
    func drain() -> String {
        lock.withLock {
            defer { totals.removeAll(keepingCapacity: true) }
            return ProviderStage.allCases.map { "\($0.rawValue)=\(totals[$0, default: 0])" }.joined(separator: " ")
        }
    }
}

/// Selection-relative milestones and request durations for Settings only.
final class AudioStartupTrace: @unchecked Sendable {
    enum Event: String, CaseIterable {
        case resolve = "solicitud"
        case resolved = "resuelto"
        case request = "peticiónAudio"
        case data = "datos"
        case ready = "AVListo"
        case playing = "AVActivo"
    }

    private let start = ProcessInfo.processInfo.systemUptime
    private let lock = NSLock()
    private var marks: [Event: Int] = [:]
    private var engine: Int?
    private var network: String?
    private var firstBytes: Int?
    private var renewals = 0
    private var lastError: Int?
    var elapsed: Int { Int((ProcessInfo.processInfo.systemUptime - start) * 1000) }

    func mark(_ event: Event, at time: Int? = nil) {
        lock.withLock { if marks[event] == nil { marks[event] = time ?? elapsed } }
    }

    func recordEngine(_ milliseconds: Int) { lock.withLock { engine = milliseconds } }
    func renewed() { lock.withLock { renewals += 1 } }
    func failed(status: Int) { lock.withLock { lastError = status } }

    func received(bytes: Int, metrics: String?) {
        // AVFoundation may first ask for just two bytes to sniff the format.
        guard bytes > 2 else { return }
        lock.withLock {
            guard firstBytes == nil else { return }
            marks[.data] = elapsed
            firstBytes = bytes
            network = metrics
        }
    }

    func summary() -> String {
        lock.withLock {
            let events = Event.allCases.map { "\($0.rawValue)=\(marks[$0].map(String.init) ?? "—")" }
            var lines = [events.joined(separator: " ")]
            if let engine { lines.append("motor=\(engine)") }
            if let network { lines.append(network) }
            if let firstBytes { lines.append("primerBloque=\(firstBytes)B") }
            lines.append("renovaciones=\(renewals)")
            if let lastError { lines.append("HTTP=\(lastError)") }
            return lines.joined(separator: " ")
        }
    }
}

/// DNS and TLS may be absent on reused connections. The transfer can overlap AVPlayer setup.
final class AudioRequestMetrics: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var values: String?
    var summary: String? { lock.withLock { values } }

    static func ms(_ from: Date?, _ to: Date?) -> String {
        guard let from, let to, to >= from else { return "—" }
        return String(Int((to.timeIntervalSince(from) * 1000).rounded()))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        guard let t = metrics.transactionMetrics.last else { return }
        let fields = [
            "DNS=" + Self.ms(t.domainLookupStartDate, t.domainLookupEndDate),
            "conexión=" + Self.ms(t.connectStartDate, t.connectEndDate),
            "TLS=" + Self.ms(t.secureConnectionStartDate, t.secureConnectionEndDate),
            "respuesta=" + Self.ms(t.requestStartDate, t.responseStartDate),
            "descarga=" + Self.ms(t.responseStartDate, t.responseEndDate),
            "reutilizada=" + (t.isReusedConnection ? "sí" : "no"),
        ]
        lock.withLock { values = fields.joined(separator: " ") }
    }
}
