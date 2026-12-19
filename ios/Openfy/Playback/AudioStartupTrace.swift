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
    // Only offsets, counts, timings and fixed outcomes. A read can outlive the report snapshot.
    private struct Block {
        let read: Int
        let range: Range<Int64>
        let start: Int
        var end: Int?
        var outcome = "pendiente"
        var delivered: Int?
        var sentBytes = 0
    }

    private struct Renewal {
        let block: Int
        let start: Int
        var end: Int?
        var success = false
        var recovered: Int?
    }

    private var reads = 0
    private var blocks: [Block] = []
    private var renewals: [Renewal] = []
    private var deliveries: [(time: Int, bytes: Int)] = []
    private var lastError: Int?

    func beginRead() -> Int {
        lock.withLock { reads += 1; return reads }
    }

    func beginBlock(_ range: Range<Int64>, read: Int, at time: Int? = nil) -> Int {
        lock.withLock {
            let now = time ?? elapsed
            if range.count > 2 && marks[.request] == nil { marks[.request] = now }
            blocks.append(Block(read: read, range: range, start: now))
            return blocks.count - 1
        }
    }

    func endBlock(_ id: Int, error: Error? = nil, at time: Int? = nil) {
        lock.withLock {
            blocks[id].end = time ?? elapsed
            if let error {
                if case let AudioStreamError.badStatus(code) = error {
                    lastError = code
                    blocks[id].outcome = "HTTP\(code)"
                } else if error is CancellationError || (error as? URLError)?.code == .cancelled {
                    blocks[id].outcome = "cancelado"
                } else {
                    blocks[id].outcome = "fallo"
                }
            } else {
                blocks[id].outcome = "OK"
            }
        }
    }

    func beginRenewal(read: Int, offset: Int64, at time: Int? = nil) -> Int? {
        lock.withLock {
            guard let id = blocks.lastIndex(where: { $0.read == read && $0.range.lowerBound == offset }) else { return nil }
            renewals.append(Renewal(block: id, start: time ?? elapsed))
            return renewals.count - 1
        }
    }

    func endRenewal(_ id: Int, success: Bool, at time: Int? = nil) {
        lock.withLock {
            renewals[id].end = time ?? elapsed
            renewals[id].success = success
        }
    }

    func delivered(_ id: Int, bytes: Int, at time: Int? = nil) {
        lock.withLock {
            let now = time ?? elapsed
            let block = blocks[id]
            blocks[id].delivered = now
            blocks[id].sentBytes = bytes
            deliveries.append((now, bytes))
            if let index = renewals.lastIndex(where: { renewal in
                let rejected = blocks[renewal.block]
                return renewal.success && renewal.recovered == nil && rejected.read == block.read && rejected.range == block.range
            }) {
                renewals[index].recovered = now
            }
        }
    }

    private var segments: [(file: String, time: Int, bytes: Int)] = []

    func sentSegment(_ file: String, bytes: Int) {
        lock.withLock { segments.append((file, elapsed, bytes)) }
    }

    private func details() -> [String] {
        var rows: [String] = []
        if let ready = marks[.ready] {
            let upstream = deliveries.filter { $0.time <= ready }.reduce(0) { $0 + $1.bytes }
            let served = segments.filter { $0.time <= ready }.reduce(0) { $0 + $1.bytes }
            rows.append("Entregados hasta AVListo=\(segments.isEmpty ? upstream : served)B")
            if !segments.isEmpty {
                rows.append("Proveedor hasta AVListo=\(upstream)B")
                rows.append("Envíos HLS (archivo/ms/bytes) " + segments.map { "\($0.file)/\($0.time)/\($0.bytes)" }.joined(separator: " "))
            }
        }
        for (i, block) in blocks.enumerated() {
            let end = block.end.map(String.init) ?? "—"
            let duration = block.end.map { String($0 - block.start) } ?? "—"
            let sent = block.delivered.map(String.init) ?? "—"
            rows.append("#\(i + 1) L\(block.read) \(block.range.lowerBound)+\(block.range.count)B \(block.start)→\(end) (\(duration)ms) \(block.outcome) entrega=\(sent) bytes=\(block.sentBytes)")
        }
        for renewal in renewals {
            let block = blocks[renewal.block]
            let duration = renewal.end.map { String($0 - renewal.start) } ?? "—"
            let end = renewal.end.map(String.init) ?? "—"
            let state = renewal.end == nil ? "pendiente" : (renewal.success ? "OK" : "fallo")
            let recovered = renewal.recovered.flatMap { delivered in block.end.map { String(delivered - $0) } } ?? "—"
            rows.append("Renovación #\(renewal.block + 1) \(block.outcome) \(renewal.start)→\(end) (\(duration)ms) \(state) recuperación=\(recovered)ms")
        }
        return rows
    }

    func cached(_ range: Range<Int64>, read: Int) -> Int {
        lock.withLock {
            let now = elapsed
            blocks.append(Block(read: read, range: range, start: now, end: now, outcome: "memoria"))
            return blocks.count - 1
        }
    }

    var elapsed: Int { Int((ProcessInfo.processInfo.systemUptime - start) * 1000) }

    func mark(_ event: Event, at time: Int? = nil) {
        lock.withLock { if marks[event] == nil { marks[event] = time ?? elapsed } }
    }

    func recordEngine(_ milliseconds: Int) { lock.withLock { engine = milliseconds } }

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
            lines.append("renovaciones=\(renewals.count)")
            if let lastError { lines.append("HTTP=\(lastError)") }
            return ([lines.joined(separator: " ")] + details()).joined(separator: "\n")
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
