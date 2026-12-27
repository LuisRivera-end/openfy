import Foundation
import NIOCore
import NIOHTTP1
import NIOSSL
import NIOTransportServices
import NIOWebSocket

/// The lock protects admission and withdrawal across all child event loops. No I/O under the lock.
final class LinkConnections: @unchecked Sendable {
    private struct Client {
        let channel: Channel
        var device: String?
        var socket: LinkChannelServer?
        var stream = false
    }
    private let lock = NSLock()
    private var clients: [ObjectIdentifier: Client] = [:]
    private var revoked = Set<String>()
    private var closing = false
    private var revision: UInt64 = 0
    private let streamChanged: @Sendable (String) -> Void
    var count: Int { lock.withLock { clients.count } }

    init(streamChanged: @escaping @Sendable (String) -> Void = { _ in }) {
        self.streamChanged = streamChanged
    }

    func admit(_ channel: Channel) -> Bool {
        let key = ObjectIdentifier(channel)
        let accepted = lock.withLock {
            guard !closing, clients.count < LinkLimits.connections else { return false }
            clients[key] = Client(channel: channel)
            return true
        }
        if accepted {
            channel.closeFuture.whenComplete { [weak self] _ in
                self?.remove(key)
            }
        }
        return accepted
    }

    private func remove(_ key: ObjectIdentifier) {
        let removed = lock.withLock { clients.removeValue(forKey: key) }
        if removed?.stream == true, let id = removed?.device { streamChanged(id) }
    }

    func bind(_ channel: Channel, to id: String, socket: LinkChannelServer? = nil) throws {
        let key = ObjectIdentifier(channel)
        let prior: LinkChannelServer? = try lock.withLock {
            guard !closing, clients[key] != nil, !revoked.contains(id) else { throw RouteError.unauthorized }
            let owned = clients.filter { $0.key != key && $0.value.device == id }
            let old = socket == nil ? nil : owned.values.compactMap(\.socket).first
            guard owned.count < LinkLimits.perDevice || old != nil else { throw RouteError.tooMany }
            if let old { clients[ObjectIdentifier(old.channel)]?.device = nil }
            clients[key] = Client(channel: channel, device: id, socket: socket)
            return old
        }
        prior?.close()
    }

    func activateStream(_ channel: Channel) {
        let id = lock.withLock {
            let key = ObjectIdentifier(channel)
            clients[key]?.stream = true
            return clients[key]?.device
        }
        if let id { streamChanged(id) }
    }

    func hasStream(_ id: String) -> Bool {
        lock.withLock { clients.values.contains { $0.device == id && $0.stream } }
    }

    private var workers = 0
    var taskCount: Int { lock.withLock { workers } }
    func task(_ operation: @escaping @Sendable () async -> Void) -> Task<Void, Never> {
        lock.withLock { workers += 1 }
        return Task { [self] in
            defer { lock.withLock { workers -= 1 } }
            await operation()
        }
    }

    func current(_ socket: LinkChannelServer) -> Bool {
        lock.withLock {
            guard !closing, let client = clients[ObjectIdentifier(socket.channel)] else { return false }
            return client.device == socket.device.id && client.socket === socket && !revoked.contains(socket.device.id)
        }
    }

    func revoke(_ id: String) {
        let active = lock.withLock {
            revoked.insert(id)
            return clients.values.filter { $0.device == id }
        }
        for client in active { client.channel.close(promise: nil) }
    }

    func changed(except origin: String? = nil, only target: String? = nil) {
        let (number, targets) = lock.withLock {
            revision &+= 1
            return (revision, clients.values.filter {
                $0.device != nil && $0.device != origin && (target == nil || target == $0.device)
            })
        }
        for client in targets {
            if client.stream {
                Self.stream(SyncRoutes.event(number), on: client.channel)
            } else { client.socket?.enqueue(.init(type: .libraryChanged)) }
        }
    }

    static func stream(_ text: String, on channel: Channel) {
        channel.eventLoop.execute {
            guard channel.isActive, channel.isWritable else { channel.close(promise: nil); return }
            let body = HTTPServerResponsePart.body(.byteBuffer(ByteBuffer(string: text)))
            channel.writeAndFlush(body).whenFailure { _ in channel.close(promise: nil) }
        }
    }

    func shutdown() async {
        let active = lock.withLock {
            closing = true
            return Array(clients.values)
        }
        for client in active {
            if let socket = client.socket { socket.close() }
            else { client.channel.close(promise: nil) }
        }
        for client in active { try? await client.channel.closeFuture.get() }
        // A cancelled GRDB operation may still be unwinding. Keep its event loop alive.
        while taskCount != 0 {
            if Task.isCancelled { await Task.yield() }
            else { try? await Task.sleep(for: .milliseconds(10)) }
        }
    }
}

actor LinkServer {
    let routes: SyncRoutes
    private var listener: Channel?
    private var group: NIOTSEventLoopGroup?
    private var stopped = false

    init(routes: SyncRoutes) { self.routes = routes }

    func listen(identity: LinkIdentity, preferred: Int = SyncProtocol.preferredPort) async throws -> Int {
        guard group == nil, !stopped else { throw LinkFailure.unavailable }
        let tls = try identity.context()
        let loops = NIOTSEventLoopGroup(loopCount: 2)
        group = loops
        let routes = self.routes
        func bind(_ port: Int) -> EventLoopFuture<Channel> {
            NIOTSListenerBootstrap(group: loops)
                .serverChannelOption(NIOTSChannelOptions.enablePeerToPeer, value: true)
                .bindTimeout(.seconds(2))
                .childChannelInitializer { channel in
                    guard routes.events.admit(channel) else { return channel.eventLoop.makeFailedFuture(LinkFailure.limit) }
                    do {
                        let pipeline = channel.pipeline.syncOperations
                        try pipeline.addHandler(NIOSSLServerHandler(context: tls))
                        let barrier = HeaderBarrier()
                        try pipeline.addHandler(barrier)
                        let http = LinkHTTP(routes: routes, barrier: barrier)
                        let upgrader = NIOWebSocketServerUpgrader(maxFrameSize: LinkLimits.message,
                            shouldUpgrade: { channel, head in http.authorizeUpgrade(channel, head) },
                            upgradePipelineHandler: { channel, _ in http.upgrade(channel) })
                        try pipeline.configureHTTPServerPipeline(withPipeliningAssistance: false,
                            withServerUpgrade: (upgraders: [upgrader], completionHandler: { _ in }))
                        try pipeline.addHandler(http)
                        return channel.eventLoop.makeSucceededVoidFuture()
                    } catch { return channel.eventLoop.makeFailedFuture(error) }
                }.bind(host: "0.0.0.0", port: port)
        }
        do {
            let channel: Channel
            do { channel = try await bind(preferred).get() }
            catch {
                guard !stopped, preferred != 0 else { throw error }
                channel = try await bind(0).get()
            }
            guard !stopped, !Task.isCancelled, let port = channel.localAddress?.port, port > 0 else {
                channel.close(promise: nil)
                throw LinkFailure.unavailable
            }
            listener = channel
            return port
        } catch { await stop(); throw error }
    }

    func stop() async {
        guard !stopped else { return }
        stopped = true
        listener?.close(promise: nil)
        await routes.events.shutdown()
        if let listener { try? await listener.closeFuture.get() }
        self.listener = nil
        if let group { try? await group.shutdownGracefully() }
        group = nil
    }
}

/// One HTTP request per TLS connection. Hold only the first read behind the head until authorization.
/// On upgrade the same barrier becomes transparent to the WebSocket decoder.
private final class HeaderBarrier: ChannelInboundHandler, @unchecked Sendable {
    typealias InboundIn = ByteBuffer
    typealias InboundOut = ByteBuffer
    private var bytes = 0
    private var tail: UInt32 = 0
    private var found = false
    private var open = false
    private var held: [ByteBuffer] = []
    private var heldBytes = 0
    private weak var context: ChannelHandlerContext?

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        if open { context.fireChannelRead(data); return }
        var buffer = unwrapInboundIn(data)
        if !found {
            var consumed = 0
            for byte in buffer.readableBytesView {
                bytes += 1
                guard bytes <= LinkLimits.headers else { context.close(promise: nil); return }
                consumed += 1
                tail = (tail << 8) | UInt32(byte)
                if tail == 0x0d0a0d0a { found = true; break }
            }
            guard found else { context.fireChannelRead(data); return }
            self.context = context
            _ = context.channel.setOption(ChannelOptions.autoRead, value: false)
            if let head = buffer.readSlice(length: consumed) { context.fireChannelRead(wrapInboundOut(head)) }
        }
        if buffer.readableBytes > 0 {
            if open { context.fireChannelRead(wrapInboundOut(buffer)); return }
            heldBytes += buffer.readableBytes
            guard heldBytes <= LinkLimits.message else { context.close(promise: nil); return }
            held.append(buffer)
        }
    }

    func resume() {
        guard let context, !open else { return }
        open = true
        for item in held { context.fireChannelRead(wrapInboundOut(item)) }
        held.removeAll()
        context.fireChannelReadComplete()
        _ = context.channel.setOption(ChannelOptions.autoRead, value: true)
    }
}

/// Mutable handler state belongs exclusively to the child's event loop.
private final class LinkHTTP: ChannelInboundHandler, RemovableChannelHandler, @unchecked Sendable {
    typealias InboundIn = HTTPServerRequestPart
    private let routes: SyncRoutes
    private let barrier: HeaderBarrier
    private var timeout: Scheduled<Void>?
    private var pulse: RepeatedTask?
    private var work: Task<Void, Never>?
    private var route: LinkRoute?
    private var device: SyncDevice?
    private var head: HTTPRequestHead?
    private var size = 0
    private var body = Data()
    private var authorized = false
    private var ended = false
    private var dispatched = false
    private var socket: LinkChannelServer?
    private var denied: RouteError?

    init(routes: SyncRoutes, barrier: HeaderBarrier) {
        self.routes = routes
        self.barrier = barrier
    }

    func handlerAdded(context: ChannelHandlerContext) {
        let channel = context.channel
        timeout = channel.eventLoop.scheduleTask(in: .seconds(Int64(LinkLimits.readSeconds))) { [weak self] in
            guard let self, self.head != nil, !self.dispatched else { channel.close(promise: nil); return }
            self.dispatched = true
            self.work?.cancel()
            Self.reject(.init(408, "Tiempo de lectura agotado."), channel: channel)
        }
    }

    func handlerRemoved(context: ChannelHandlerContext) {
        timeout?.cancel()
        pulse?.cancel()
        work?.cancel()
    }

    func errorCaught(context: ChannelHandlerContext, error: Error) {
        // A refused upgrade is replayed as HTTP by NIO. Preserve the original HTTP error.
        if denied != nil, error is NIOWebSocketUpgradeError { return }
        context.close(promise: nil)
    }

    func authorizeUpgrade(_ channel: Channel, _ head: HTTPRequestHead) -> EventLoopFuture<HTTPHeaders?> {
        let promise = channel.eventLoop.makePromise(of: HTTPHeaders?.self)
        do {
            let route = try LinkRoute(method: head.method.rawValue, path: head.uri)
            guard route == .channel, try route.length(head.headers) == 0 else { throw RouteError.missing }
            work = routes.events.task { [weak self, routes] in
                do {
                    let device = try await routes.authenticate(head.headers)
                    try Task.checkCancellation()
                    let socket = LinkChannelServer(channel: channel, device: device, routes: routes)
                    try routes.events.bind(channel, to: device.id, socket: socket)
                    channel.eventLoop.execute { [weak self] in
                        self?.socket = socket
                        promise.succeed(HTTPHeaders())
                    }
                } catch {
                    channel.eventLoop.execute { [weak self] in
                        self?.denied = RouteError.map(error)
                        promise.succeed(nil)
                    }
                }
            }
        } catch { denied = RouteError.map(error); promise.succeed(nil) }
        return promise.futureResult
    }

    func upgrade(_ channel: Channel) -> EventLoopFuture<Void> {
        guard let socket else { return channel.eventLoop.makeFailedFuture(LinkFailure.invalid) }
        return channel.pipeline.removeHandler(self).flatMap { [barrier] in
            channel.pipeline.addHandler(socket).map { barrier.resume() }
        }
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        let channel = context.channel
        guard !dispatched, !ended else { channel.close(promise: nil); return }
        switch unwrapInboundIn(data) {
        case .head(let head):
            do {
                if let denied { throw denied }
                let path = String(head.uri.prefix { $0 != "?" })
                let route = try LinkRoute(method: head.method.rawValue, path: path)
                guard route != .channel else { throw RouteError.invalid }
                if route.pairing, head.headers.first(name: "X-Openfy-OS")?.lowercased() == "mac" {
                    throw RouteError.invalid
                }
                size = try route.length(head.headers)
                self.route = route
                self.head = head
                work = routes.events.task { [weak self, routes] in
                    do {
                        let peer: SyncDevice?
                        if route.pairing { peer = nil }
                        else { peer = try await routes.authenticate(head.headers) }
                        try Task.checkCancellation()
                        if let peer { try routes.events.bind(channel, to: peer.id) }
                        if case .put(let hash) = route, let peer {
                            try await routes.files.validatePut(hash: hash, device: peer.id, headers: head.headers)
                        }
                        channel.eventLoop.execute { [weak self] in
                            guard let self, channel.isActive, !self.dispatched else { return }
                            self.device = peer
                            self.authorized = true
                            self.barrier.resume()
                            self.dispatch(channel)
                        }
                    } catch {
                        let reason = RouteError.map(error)
                        channel.eventLoop.execute { [weak self] in
                            guard let self, channel.isActive, !self.dispatched else { return }
                            self.dispatched = true
                            Self.reject(reason, channel: channel)
                        }
                    }
                }
            } catch {
                dispatched = true
                Self.reject(RouteError.map(error), channel: channel)
            }
        case .body(let buffer):
            guard authorized, buffer.readableBytes <= size - body.count else {
                dispatched = true
                Self.reject(.oversized, channel: channel)
                return
            }
            body.append(contentsOf: buffer.readableBytesView)
        case .end:
            ended = true
            dispatch(channel)
        }
    }

    private func dispatch(_ channel: Channel) {
        guard authorized, ended, !dispatched, let route, let head else { return }
        dispatched = true
        timeout?.cancel()
        guard size == body.count else { Self.reject(.invalid, channel: channel); return }
        if route == .events {
            let headers = HTTPHeaders([("Content-Type", "text/event-stream; charset=utf-8"),
                ("Cache-Control", "no-cache, no-store"), ("Connection", "keep-alive"), ("X-Accel-Buffering", "no")])
            let response = HTTPResponseHead(version: .http1_1, status: .ok, headers: headers)
            channel.writeAndFlush(HTTPServerResponsePart.head(response)).whenFailure { _ in channel.close(promise: nil) }
            // URLSession may hold the response until the first body byte: do not make it wait for the 25 s ping.
            LinkConnections.stream(": ping\n\n", on: channel)
            routes.events.activateStream(channel)
            pulse = channel.eventLoop.scheduleRepeatedTask(initialDelay: .seconds(25), delay: .seconds(25)) { _ in
                LinkConnections.stream(": ping\n\n", on: channel)
            }
            return
        }
        timeout = channel.eventLoop.scheduleTask(in: .seconds(route == .finish ? 62 : 30)) {
            channel.close(promise: nil)
        }
        work = routes.events.task { [routes, device, body] in
            do {
                switch route {
                case .put, .head, .get:
                    guard let device else { throw RouteError.unauthorized }
                    try await routes.files.serve(route, device: device.id, head: head, body: body, channel: channel)
                default:
                    let reply = try await routes.json(route, data: body, device: device)
                    guard !Task.isCancelled, channel.isActive else { return }
                    Self.respond(channel, status: 200, bytes: reply)
                }
            } catch {
                if !Task.isCancelled, channel.isActive {
                    Self.reject(RouteError.map(error, pairing: route.pairing), channel: channel)
                }
            }
        }
        body = Data()
    }

    private static func reject(_ error: RouteError, channel: Channel) {
        let bytes = (try? JSONEncoder().encode(["message": error.message])) ?? Data()
        respond(channel, status: error.status, bytes: bytes)
    }

    private static func respond(_ channel: Channel, status: Int, bytes: Data) {
        let headers = HTTPHeaders([("Content-Type", "application/json"), ("Cache-Control", "no-store"), ("X-Openfy-OS", "mac"),
                                   ("Content-Length", String(bytes.count)), ("Connection", "close")])
        let head = HTTPResponseHead(version: .http1_1, status: .init(statusCode: status), headers: headers)
        channel.write(HTTPServerResponsePart.head(head), promise: nil)
        channel.write(HTTPServerResponsePart.body(.byteBuffer(ByteBuffer(bytes: bytes))), promise: nil)
        channel.writeAndFlush(HTTPServerResponsePart.end(nil)).whenComplete { _ in channel.close(promise: nil) }
    }
}
