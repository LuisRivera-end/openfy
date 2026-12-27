import Foundation

/// Incremental parser for `text/event-stream` lines matching `SyncEvents.kt`.
struct SseEventParser: Sendable {
    private var eventName: String?
    private var dataLines: [String] = []

    /// Feeds one line (without trailing `\r` or `\n`). Returns a dispatched event when a blank line closes a frame.
    mutating func feed(line: String) -> (eventName: String?, data: String)? {
        if line.isEmpty {
            defer {
                eventName = nil
                dataLines.removeAll(keepingCapacity: true)
            }
            guard !dataLines.isEmpty else { return nil }
            return (eventName, dataLines.joined(separator: "\n"))
        }

        if line.hasPrefix(":") {
            // Keep-alive comment (e.g. ": ping").
            return nil
        }

        if line.hasPrefix("event:") {
            eventName = String(line.dropFirst(6)).trimmingCharacters(in: .whitespaces)
        } else if line.hasPrefix("data:") {
            let raw = line.dropFirst(5)
            let trimmed = raw.first == " " ? raw.dropFirst() : raw
            dataLines.append(String(trimmed))
        }
        return nil
    }
}

/// Streams `GET /api/sync/v1/events` over a pinned TLS connection with exponential backoff reconnection.
final class SyncEvents: Sendable {
    // The server sends ": ping" every 25 s; silence beyond 60 s indicates a half-open socket.
    static let readTimeoutSeconds: TimeInterval = 60
    static let initialBackoffSeconds: TimeInterval = 1
    static let maxBackoffSeconds: TimeInterval = 60

    typealias SessionFactory = @Sendable (String, TimeInterval, TimeInterval) -> PinnedSession

    private let sessionFactory: SessionFactory

    init(sessionFactory: SessionFactory? = nil) {
        self.sessionFactory = sessionFactory ?? { pin, requestTimeout, resourceTimeout in
            PinnedSession(
                expectedPin: pin,
                requestTimeout: requestTimeout,
                resourceTimeout: resourceTimeout
            )
        }
    }

    static func parseSyncAvailable(eventName: String?, data: String) -> (isSyncAvailable: Bool, revision: Int64?) {
        let decoded = data.data(using: .utf8).flatMap { try? JSONDecoder().decode(SyncAvailablePayload.self, from: $0) }
        if eventName == "syncAvailable" {
            return (true, decoded?.revision)
        }
        if decoded?.type == "syncAvailable" {
            return (true, decoded?.revision)
        }
        return (false, nil)
    }

    static func isSyncAvailableEvent(eventName: String?, data: String) -> Bool {
        parseSyncAvailable(eventName: eventName, data: data).isSyncAvailable
    }

    /// Opens a persistent SSE stream for the linked PC. Stops on cancellation, HTTP 401, or pin mismatch.
    func stream(host: String, port: Int, pin: String, token: String) -> AsyncStream<SyncEvent> {
        subscription(host: host, port: port, pin: pin, token: token).stream
    }

    /// The coordinator can explicitly stop the producer even if the consumer exits between two events.
    func subscription(host: String, port: Int, pin: String, token: String)
        -> (stream: AsyncStream<SyncEvent>, producer: Task<Void, Never>) {
        let (stream, continuation) = AsyncStream<SyncEvent>.makeStream(bufferingPolicy: .bufferingNewest(8))
        let task = Task {
            defer { continuation.finish() }
            await self.runLoop(host: host, port: port, pin: pin, token: token, continuation: continuation)
        }
        continuation.onTermination = { _ in task.cancel() }
        return (stream, task)
    }

    private func runLoop(
        host: String,
        port: Int,
        pin: String,
        token: String,
        continuation: AsyncStream<SyncEvent>.Continuation
    ) async {
        guard LanSyncValidation.isValidIPv4(host),
              LanSyncValidation.isValidPort(port),
              LanSyncValidation.isValidSpkiPin(pin),
              let url = URL(string: "https://\(host):\(port)\(SyncProtocol.eventsPath)")
        else {
            continuation.yield(.connected(false))
            return
        }

        var backoffSeconds = Self.initialBackoffSeconds

        while !Task.isCancelled {
            // resourceTimeout = 0 keeps the SSE stream open indefinitely; requestTimeout enforces 60 s idle cutoff.
            let pinned = sessionFactory(pin, Self.readTimeoutSeconds, 0)
            var shouldStop = false

            do {
                var request = URLRequest(url: url)
                request.httpMethod = "GET"
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")

                let (bytes, response) = try await pinned.session.bytes(for: request)
                guard let http = response as? HTTPURLResponse else {
                    throw URLError(.badServerResponse)
                }

                if http.statusCode == 401 {
                    continuation.yield(.connected(false))
                    continuation.yield(.unauthorized)
                    shouldStop = true
                } else if !(200..<300).contains(http.statusCode) {
                    throw URLError(.badServerResponse)
                } else {
                    backoffSeconds = Self.initialBackoffSeconds
                    continuation.yield(.connected(true))

                    // Read raw bytes instead of `bytes.lines` because Apple's AsyncLineSequence skips empty lines.
                    var parser = SseEventParser()
                    var lineBuffer: [UInt8] = []
                    lineBuffer.reserveCapacity(256)

                    var frameBytes = 0
                    for try await byte in bytes {
                        frameBytes += 1
                        guard frameBytes <= LinkLimits.headers else { throw URLError(.dataLengthExceedsMaximum) }
                        if Task.isCancelled { break }
                        if byte == 0x0A { // '\n'
                            if lineBuffer.last == 0x0D { // strip '\r'
                                lineBuffer.removeLast()
                            }
                            let line = String(decoding: lineBuffer, as: UTF8.self)
                            lineBuffer.removeAll(keepingCapacity: true)

                            if line.isEmpty { frameBytes = 0 }
                            if let frame = parser.feed(line: line) {
                                let parsed = Self.parseSyncAvailable(eventName: frame.eventName, data: frame.data)
                                if parsed.isSyncAvailable {
                                    continuation.yield(.syncAvailable(revision: parsed.revision))
                                }
                            }
                        } else {
                            lineBuffer.append(byte)
                        }
                    }

                    continuation.yield(.connected(false))
                }
            } catch is CancellationError {
                pinned.invalidate()
                continuation.yield(.connected(false))
                return
            } catch {
                continuation.yield(.connected(false))
                if pinned.delegate.didDetectPinMismatch {
                    pinned.invalidate()
                    continuation.yield(.pinMismatch)
                    return
                }
            }

            pinned.invalidate()
            if shouldStop || Task.isCancelled { return }

            let delayNs = UInt64(backoffSeconds * 1_000_000_000)
            do {
                try await Task.sleep(nanoseconds: delayNs)
            } catch {
                return
            }
            backoffSeconds = min(backoffSeconds * 2, Self.maxBackoffSeconds)
        }
    }
}
