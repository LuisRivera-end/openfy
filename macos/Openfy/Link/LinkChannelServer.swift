import Foundation
import NIOCore
import NIOWebSocket

/// The channel event loop owns the frame decoder, liveness deadline and bounded writer.
/// A single consumer delivers commands in order and assembles snapshots away from the main actor.
final class LinkChannelServer: ChannelInboundHandler, @unchecked Sendable {
    typealias InboundIn = WebSocketFrame
    let channel: Channel
    let device: SyncDevice
    private let routes: SyncRoutes
    private var beat = LinkTime.uptime
    private var outstanding: Int64?
    private var ping = LinkTime.uptime
    private var gate = LinkGate()
    private var fragment: Data?
    private var watchdog: RepeatedTask?
    private var delayed: Scheduled<Void>?
    private var forcedClose: Scheduled<Void>?
    private var consumer: Task<Void, Never>?
    private let pipe = AsyncStream<LinkEnvelope>.makeStream(bufferingPolicy: .bufferingOldest(32))
    private var writes: [LinkEnvelope] = []
    private var installed = false
    private var sending = false
    private var closed = false
    private var sent: [Int64] = []

    init(channel: Channel, device: SyncDevice, routes: SyncRoutes) {
        self.channel = channel
        self.device = device
        self.routes = routes
    }

    func handlerAdded(context: ChannelHandlerContext) {
        guard !closed else { channel.close(promise: nil); return }
        installed = true
        beat = LinkTime.uptime
        watchdog = channel.eventLoop.scheduleRepeatedTask(initialDelay: .seconds(1), delay: .seconds(1)) { [weak self] _ in
            guard let self else { return }
            let now = LinkTime.uptime
            if now - self.beat >= 25_000 { self.finish(); return }
            if now - self.ping >= 10_000 { self.sendPing() }
        }
        routes.events.beginConsumer()
        consumer = Task { [self, routes, stream = pipe.stream] in
            defer { routes.events.endConsumer() }
            if !Task.isCancelled { await routes.connected(self) }
            var assembly = HandoffAssembly()
            var firstPart: Int64?
            for await message in stream {
                guard !Task.isCancelled else { break }
                do {
                    if let start = firstPart, LinkTime.uptime - start >= 8000 {
                        firstPart = nil
                        assembly.reset()
                    }
                    var snapshot: LinkSnapshot?
                    if message.type == .handoffPart {
                        if firstPart == nil { firstPart = LinkTime.uptime }
                        _ = try assembly.accept(message)
                        continue
                    }
                    if message.type == .handoffOffer {
                        snapshot = try assembly.accept(message)
                        firstPart = nil
                    } else if message.type == .handoffCancel {
                        assembly.reset()
                        firstPart = nil
                    }
                    await routes.received(self, message, snapshot)
                } catch { self.close(); break }
            }
            await routes.disconnected(self)
        }
        sendPing()
    }

    func handlerRemoved(context: ChannelHandlerContext) {
        closed = true
        delayed?.cancel()
        watchdog?.cancel()
        forcedClose?.cancel()
        consumer?.cancel()
        pipe.continuation.finish()
        writes.removeAll()
        fragment = nil
        consumer = nil
    }

    func errorCaught(context: ChannelHandlerContext, error: Error) { finish() }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        guard !closed else { return }
        let frame = unwrapInboundIn(data)
        guard frame.maskKey != nil, !frame.rsv1, !frame.rsv2, !frame.rsv3 else { finish(); return }
        let data = frame.unmaskedData
        switch frame.opcode {
        case .connectionClose: finish(); return
        case .ping:
            guard channel.isWritable else { finish(); return }
            channel.writeAndFlush(WebSocketFrame(fin: true, opcode: .pong, data: data), promise: nil)
            return
        case .pong: return
        case .binary, .text:
            guard fragment == nil else { finish(); return }
            fragment = Data()
        case .continuation:
            guard fragment != nil else { finish(); return }
        default: finish(); return
        }
        guard data.readableBytes <= LinkLimits.message - (fragment?.count ?? 0) else { finish(); return }
        fragment?.append(contentsOf: data.readableBytesView)
        guard frame.fin, let bytes = fragment else { return }
        fragment = nil
        do {
            guard let message = try gate.receive(bytes, nowMs: LinkTime.uptime) else { return }
            if message.type == .pong {
                guard message.body.sentAtMs == outstanding else { return }
                outstanding = nil
            }
            if message.type == .ping || message.type == .pong { beat = LinkTime.uptime }
            if message.type == .ping {
                push(.init(type: .pong, body: .init(sentAtMs: message.body.sentAtMs, remoteAtMs: LinkTime.now)))
                return
            }
            guard case .enqueued = pipe.continuation.yield(message) else { finish(); return }
        } catch { finish() }
    }

    private func sendPing() {
        ping = LinkTime.uptime
        outstanding = LinkTime.now
        push(.init(type: .ping, body: .init(sentAtMs: outstanding)))
    }

    func enqueue(_ message: LinkEnvelope) {
        channel.eventLoop.execute { [weak self] in self?.push(message) }
    }

    private func push(_ message: LinkEnvelope) {
        guard installed, !closed else { return }
        if message.type == .state { writes.removeAll { $0.type == .state } }
        if writes.count >= LinkLimits.maxParts + 16 {
            if let index = writes.firstIndex(where: { $0.type == .state }) { writes.remove(at: index) }
            else if message.type == .state { return }
            else { finish(); return }
        }
        writes.append(message)
        drain()
    }

    private func drain() {
        guard !sending, !closed, delayed == nil, !writes.isEmpty else { return }
        let now = LinkTime.uptime
        sent.removeAll { now - $0 >= 1050 }
        if sent.count >= LinkLimits.perSecond, let first = sent.first {
            delayed = channel.eventLoop.scheduleTask(in: .milliseconds(first + 1050 - now)) { [weak self] in
                self?.delayed = nil
                self?.drain()
            }
            return
        }
        let message = writes.removeFirst()
        guard let data = try? message.encoded() else { finish(); return }
        sent.append(now)
        sending = true
        let frame = WebSocketFrame(fin: true, opcode: .text, data: ByteBuffer(bytes: data))
        channel.writeAndFlush(frame).whenComplete { [weak self] result in
            guard let self else { return }
            self.sending = false
            if case .failure = result { self.finish() } else { self.drain() }
        }
    }

    func close() { channel.eventLoop.execute { [weak self] in self?.finish() } }

    private func finish() {
        guard !closed else { return }
        closed = true
        pipe.continuation.finish()
        consumer?.cancel()
        watchdog?.cancel()
        delayed?.cancel()
        guard installed, channel.isActive else { channel.close(promise: nil); return }
        var data = channel.allocator.buffer(capacity: 2)
        data.writeInteger(UInt16(1001))
        forcedClose = channel.eventLoop.scheduleTask(in: .milliseconds(300)) { [channel] in channel.close(promise: nil) }
        channel.writeAndFlush(WebSocketFrame(fin: true, opcode: .connectionClose, data: data))
            .whenComplete { [channel] _ in channel.close(promise: nil) }
    }
}
