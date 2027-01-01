import Foundation
import Network
import Security

enum PhoneTime {
    static var uptime: Int64 { Int64(DispatchTime.now().uptimeNanoseconds / 1_000_000) }
    static var now: Int64 { Int64(Date().timeIntervalSince1970 * 1000) }
}

/// Core v1 reads the entry key from command.id. Include the explicit entry field for peers
/// that distinguish it on the wire. Never accept contradictory identifiers.
enum PhoneWire {
    static func encode(_ message: LinkEnvelope) throws -> Data {
        if message.type == .queue, var entries = message.body.entries, var index = message.body.index {
            guard entries.count <= LinkLimits.queue, entries.isEmpty ? index == 0 : entries.indices.contains(index)
            else { throw LinkFailure.invalid }
            var window = message
            while entries.count > 1 {
                if let bytes = try? window.encoded() { return bytes }
                let size = entries.count / 2
                let first = max(0, min(index - size / 2, entries.count - size))
                entries = Array(entries[first..<(first + size)])
                index -= first
                window = .init(id: message.id, type: .queue, body: .init(entries: entries, index: index,
                                                                      revision: message.body.revision))
            }
            return try window.encoded()
        }
        let bytes = try message.encoded()
        guard message.type == .command, let command = message.body.command else { return bytes }
        switch command {
        case .jump, .queueMove, .queueRemove: return try normalize(bytes, outgoing: true)
        default: return bytes
        }
    }

    static func incoming(_ data: Data) throws -> Data {
        guard data.count <= LinkLimits.message else { throw LinkFailure.limit }
        guard data.range(of: Data("entry".utf8)) != nil || data.contains(92) else { return data }
        return try normalize(data, outgoing: false)
    }

    private static func normalize(_ data: Data, outgoing: Bool) throws -> Data {
        guard var envelope = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              envelope["type"] as? String == "command", var body = envelope["body"] as? [String: Any],
              var command = body["command"] as? [String: Any], let kind = command["kind"] as? String,
              ["jump","queue.move","queue.remove"].contains(kind) else { return data }
        if outgoing { command["entry"] = command["id"] }
        else {
            guard command["entry"] != nil else { return data }
            guard let entry = command["entry"] as? String, !entry.isEmpty,
                  command["id"] == nil || command["id"] as? String == entry else { throw LinkFailure.invalid }
            if command["id"] != nil { return data }
            command["id"] = entry
        }
        body["command"] = command
        envelope["body"] = body
        let bytes = try JSONSerialization.data(withJSONObject: envelope, options: [.withoutEscapingSlashes])
        guard bytes.count <= LinkLimits.message else { throw LinkFailure.limit }
        return bytes
    }
}

/// One WebSocket per attempt. A serial queue owns the socket, gate, pending writes and watchdog.
final class LinkChannelClient: LinkTransport, @unchecked Sendable {
    static func retry(_ failures: Int) -> Int { [1, 2, 5, 15, 30][min(4, max(0, failures))] }

    let incoming: AsyncStream<LinkEnvelope>
    private let input: AsyncStream<LinkEnvelope>.Continuation
    private let queue = DispatchQueue(label: "app.openfy.link.websocket", qos: .userInitiated)
    private let link: SyncLink
    private var socket: NWConnection?
    private var gate = LinkGate()
    private var watchdog: DispatchSourceTimer?
    private var lastBeat = PhoneTime.uptime
    private var helloDue: Int64?
    private var writeStarted: Int64?
    private var ready = false
    private var closed = false
    private var scheduled = false
    private var sent: [Int64] = []

    private struct Write {
        let data: Data
        let state: Bool
        let completion: CheckedContinuation<Void, Error>
    }
    private var writes: [Write] = []
    private var active: Write?

    init(_ link: SyncLink) {
        self.link = link
        let pipe = AsyncStream<LinkEnvelope>.makeStream(bufferingPolicy: .bufferingOldest(32))
        incoming = pipe.stream
        input = pipe.continuation
        input.onTermination = { [weak self] _ in self?.cancel() }
    }

    func start(peerToPeer: Bool) {
        queue.async { [weak self] in self?.connect(peerToPeer) }
    }

    private func connect(_ peerToPeer: Bool) {
        guard !closed, socket == nil, link.kind == .mac, PairURL.isPrivate(link.host),
              LanSyncValidation.isValidPort(link.port), LanSyncValidation.isValidSpkiPin(link.pin),
              link.token.utf8.count == 43, link.token.range(of: "^[A-Za-z0-9_-]{43}$", options: .regularExpression) != nil,
              let url = URL(string: "wss://\(link.host):\(link.port)/api/link/v1/channel")
        else { finish(); return }
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
        sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { [pin = link.pin] _, trust, complete in
            let server = sec_trust_copy_ref(trust).takeRetainedValue()
            guard let actual = SpkiPin.compute(serverTrust: server) else { complete(false); return }
            complete(LinkPairing.equal(Data(pin.utf8), Data(actual.utf8)))
        }, queue)
        let options = NWProtocolWebSocket.Options()
        options.autoReplyPing = true
        options.maximumMessageSize = LinkLimits.message
        options.setAdditionalHeaders([(name: "Authorization", value: "Bearer " + link.token)])
        let parameters = NWParameters(tls: tls)
        parameters.includePeerToPeer = peerToPeer
        parameters.defaultProtocolStack.applicationProtocols.insert(options, at: 0)
        let connection = NWConnection(to: .url(url), using: parameters)
        socket = connection
        connection.stateUpdateHandler = { [weak self] state in
            guard let self, !self.closed else { return }
            switch state {
            case .ready:
                self.lastBeat = PhoneTime.uptime
                self.helloDue = self.lastBeat + 15_000
                self.ready = true
                self.receive()
                self.drain()
            case .failed, .cancelled, .waiting: self.finish()
            default: break
            }
        }
        lastBeat = PhoneTime.uptime
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 1, repeating: 1)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            let now = PhoneTime.uptime
            if now - self.lastBeat >= (self.ready ? 25_000 : 5_000)
                || now >= (self.helloDue ?? Int64.max)
                || now - (self.writeStarted ?? now) >= 15_000 { self.finish() }
        }
        watchdog = timer
        timer.resume()
        connection.start(queue: queue)
    }

    private func receive() {
        socket?.receiveMessage { [weak self] data, context, complete, error in
            guard let self, !self.closed else { return }
            guard error == nil, complete,
                  let metadata = context?.protocolMetadata(definition: NWProtocolWebSocket.definition)
                    as? NWProtocolWebSocket.Metadata else { self.finish(); return }
            switch metadata.opcode {
            case .ping, .pong: break
            case .text, .binary:
                guard let data else { self.finish(); return }
                do {
                    if let message = try self.gate.receive(PhoneWire.incoming(data), nowMs: PhoneTime.uptime) {
                        if message.type == .hello { self.helloDue = nil }
                        if message.type == .ping || message.type == .pong { self.lastBeat = PhoneTime.uptime }
                        guard case .enqueued = self.input.yield(message) else { self.finish(); return }
                    }
                } catch { self.finish(); return }
            default: self.finish(); return
            }
            self.receive()
        }
    }

    func send(_ envelope: LinkEnvelope) async throws {
        try Task.checkCancellation()
        let data = try PhoneWire.encode(envelope)
        try await withCheckedThrowingContinuation { (reply: CheckedContinuation<Void, Error>) in
            queue.async { [self] in
                guard !closed else { reply.resume(throwing: LinkFailure.unavailable); return }
                let state = envelope.type == .state
                if state, let index = writes.firstIndex(where: \.state) {
                    writes.remove(at: index).completion.resume()
                }
                guard writes.count < 32 else {
                    reply.resume(throwing: LinkFailure.limit)
                    if !state { finish() }
                    return
                }
                writes.append(Write(data: data, state: state, completion: reply))
                drain()
            }
        }
    }

    private func drain() {
        guard !scheduled, ready, !closed, active == nil, !writes.isEmpty, let socket else { return }
        let now = PhoneTime.uptime
        sent.removeAll { now - $0 >= 1050 }
        if sent.count >= LinkLimits.sentPerSecond, let first = sent.first {
            scheduled = true
            queue.asyncAfter(deadline: .now() + .milliseconds(Int(first + 1050 - now))) { [weak self] in
                self?.scheduled = false
                self?.drain()
            }
            return
        }
        sent.append(now)
        let write = writes.removeFirst()
        active = write
        writeStarted = now
        let context = NWConnection.ContentContext(identifier: "link", metadata: [NWProtocolWebSocket.Metadata(opcode: .text)])
        socket.send(content: write.data, contentContext: context, isComplete: true, completion: .contentProcessed { [weak self] error in
            guard let self, let current = self.active else { return }
            self.active = nil
            self.writeStarted = nil
            if error != nil {
                current.completion.resume(throwing: LinkFailure.unavailable)
                self.finish()
            } else {
                current.completion.resume()
                self.drain()
            }
        })
    }

    func cancel() { queue.async { [self] in finish() } }

    func close() async {
        await withCheckedContinuation { continuation in
            queue.async { [self] in finish(); continuation.resume() }
        }
    }

    private func finish() {
        guard !closed else { return }
        closed = true
        watchdog?.cancel()
        watchdog = nil
        socket?.stateUpdateHandler = nil
        socket?.cancel()
        socket = nil
        active?.completion.resume(throwing: LinkFailure.unavailable)
        active = nil
        for write in writes { write.completion.resume(throwing: LinkFailure.unavailable) }
        writes.removeAll()
        input.finish()
    }

    deinit { finish() }
}
