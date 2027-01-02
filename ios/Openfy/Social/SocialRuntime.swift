import CryptoKit
import Foundation
import JavaScriptCore
import Security

/// One message of the session. The dictionary only holds JSON values and nobody changes it after it is created.
struct SocialPacket: @unchecked Sendable {
    let body: [String: Any]

    subscript(_ name: String) -> Any? { body[name] }
    func text(_ name: String) -> String { body.text(name) }
    func flag(_ name: String) -> Bool { body.flag(name) }
    var action: String { text("action") }
}

/// The shared Friends session in its own JavaScriptCore context. No page, no browser process.
///
/// JavaScript never waits inside the engine: every host function returns at once and each network event, timer or
/// native message wakes the owned thread for one short turn. With nothing to do the thread sleeps.
/// Twin of SocialRuntime.kt. Never log messages or addresses.
final class SocialRuntime: @unchecked Sendable {
    private let script: @Sendable () throws -> String
    private let allowLocal: Bool
    private let receive: @Sendable (SocialPacket) -> Void
    private let failed: @Sendable () -> Void
    private let thread = JSHostThread()
    private let network = SocialNetwork()

    private let lock = NSLock()
    private var inbox: [String] = []
    private var queued = false
    private var closed = false

    // Confined to `thread`.
    private var context: JSContext?
    private var timer: Timer?
    private var broken = false

    /// `receive` runs on the engine thread, so large messages are decoded away from the interface.
    init(script: @escaping @Sendable () throws -> String = { try SocialRuntime.bundled() }, allowLocal: Bool,
         receive: @escaping @Sendable (SocialPacket) -> Void, failed: @escaping @Sendable () -> Void) {
        self.script = script
        self.allowLocal = allowLocal
        self.receive = receive
        self.failed = failed
        network.emit = { [weak self] event in self?.enqueue(event) }
        thread.start()
    }

    deinit {
        network.close()
        thread.stop()
    }

    static func bundled() throws -> String {
        guard let url = Bundle.main.url(forResource: "session", withExtension: "js", subdirectory: "social") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try String(contentsOf: url, encoding: .utf8)
    }

    /// Queues a message for the session. Safe from any thread.
    func send(_ action: String, _ fields: [String: Any] = [:]) {
        var message = fields
        message["action"] = action
        enqueue(["kind": "message", "message": message])
    }

    func close() {
        let first = lock.withLock { () -> Bool in
            let first = !closed
            closed = true
            inbox.removeAll()
            return first
        }
        guard first else { return }
        network.close()
        thread.perform { [self] in
            timer?.invalidate()
            timer = nil
            context = nil
            thread.stop()
        }
    }

    private func enqueue(_ event: [String: Any]) {
        guard JSONSerialization.isValidJSONObject(event),
              let data = try? JSONSerialization.data(withJSONObject: event, options: [.withoutEscapingSlashes]) else { return }
        let text = String(decoding: data, as: UTF8.self)
        let accepted = lock.withLock { () -> Bool in
            guard !closed else { return false }
            inbox.append(text)
            return true
        }
        if accepted { wake() }
    }

    private func wake() {
        let first = lock.withLock { () -> Bool in
            guard !closed, !queued else { return false }
            queued = true
            return true
        }
        if first { thread.perform { [weak self] in self?.turn() } }
    }

    private func turn() {
        let open = lock.withLock { () -> Bool in
            queued = false
            return !closed
        }
        guard open, !broken else { return }
        do {
            // A rejected promise belongs to the operation that created it. It never stops the session.
            _ = try machine().objectForKeyedSubscript("__wake")?.call(withArguments: [])
        } catch {
            broken = true
            failed()
        }
    }

    private func machine() throws -> JSContext {
        if let context { return context }
        let source = try script()
        guard let next = JSContext(virtualMachine: JSVirtualMachine()) else { throw CocoaError(.featureUnsupported) }
        next.name = "Openfy friends"
        var broke = false
        next.exceptionHandler = { _, _ in broke = true }
        install(in: next)
        next.evaluateScript(source, withSourceURL: URL(string: "openfy://social/session.js"))
        guard !broke, next.objectForKeyedSubscript("__wake")?.isObject == true else { throw CocoaError(.coderInvalidValue) }
        next.exceptionHandler = { _, _ in }
        context = next
        return next
    }

    private func schedule(_ milliseconds: Double) {
        timer?.invalidate()
        timer = nil
        guard milliseconds >= 0, milliseconds.isFinite else { return }
        let delay = milliseconds / 1000
        let next = Timer(timeInterval: delay, repeats: false) { [weak self] _ in self?.wake() }
        // Long deadlines can share a wake-up with other work of the phone.
        next.tolerance = delay < 1 ? 0 : min(5, delay * 0.1)
        RunLoop.current.add(next, forMode: .default)
        timer = next
    }

    private func install(in context: JSContext) {
        let next: @convention(block) () -> String = { [weak self] in
            guard let self else { return "" }
            return self.lock.withLock { self.inbox.isEmpty ? "" : self.inbox.removeFirst() }
        }
        let send: @convention(block) (String) -> Void = { [weak self] text in
            guard let self, self.lock.withLock({ !self.closed }),
                  let body = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else { return }
            self.receive(SocialPacket(body: body))
        }
        let timer: @convention(block) (Double) -> Void = { [weak self] delay in self?.schedule(delay) }
        let base64: @convention(block) (String, Bool) -> String = { HostEncoding.latin1Base64($0, encode: $1) }
        let encode: @convention(block) (String) -> JSValue? = { Self.array(Data($0.utf8)) }
        let decode: @convention(block) (JSValue) -> String = { String(decoding: Self.bytes($0), as: UTF8.self) }
        let random: @convention(block) (Int) -> JSValue? = { count in
            var bytes = [UInt8](repeating: 0, count: min(65_536, max(0, count)))
            guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
                // Never continue with predictable bytes.
                if let current = JSContext.current() { current.exception = JSValue(newErrorFromMessage: "Random", in: current) }
                return nil
            }
            return Self.array(Data(bytes))
        }
        let digest: @convention(block) (JSValue) -> JSValue? = { Self.array(Data(SHA256.hash(data: Self.bytes($0)))) }
        let cipher: @convention(block) (Bool, JSValue, JSValue, JSValue, JSValue) -> JSValue? = { encrypt, key, iv, aad, data in
            let output = try? Self.cipher(encrypt, key: Self.bytes(key), iv: Self.bytes(iv), aad: Self.bytes(aad), data: Self.bytes(data))
            return output.flatMap(Self.array) ?? JSValue(nullIn: JSContext.current())
        }
        let fetch: @convention(block) (Int, String, String, String) -> Void = { [weak self] id, address, headers, body in
            guard let self else { return }
            let fields = (try? JSONSerialization.jsonObject(with: Data(headers.utf8))) as? [String: String] ?? [:]
            self.network.post(id, to: Self.address(address, socket: false, allowLocal: self.allowLocal), headers: fields, body: Data(body.utf8))
        }
        let abort: @convention(block) (Int) -> Void = { [weak self] id in self?.network.cancel(id) }
        let socket: @convention(block) (Int, String) -> Void = { [weak self] id, address in
            guard let self else { return }
            self.network.connect(id, to: Self.address(address, socket: true, allowLocal: self.allowLocal))
        }
        let socketSend: @convention(block) (Int, String) -> Void = { [weak self] id, text in self?.network.send(id, text) }
        let socketClose: @convention(block) (Int) -> Void = { [weak self] id in self?.network.finish(id) }

        // Blocks are bridged explicitly: JavaScriptCore turns Objective-C blocks into JS functions.
        let functions: [(String, AnyObject)] = [
            ("__next", unsafeBitCast(next, to: AnyObject.self)),
            ("__send", unsafeBitCast(send, to: AnyObject.self)),
            ("__timer", unsafeBitCast(timer, to: AnyObject.self)),
            ("__base64", unsafeBitCast(base64, to: AnyObject.self)),
            ("__encode", unsafeBitCast(encode, to: AnyObject.self)),
            ("__decode", unsafeBitCast(decode, to: AnyObject.self)),
            ("__random", unsafeBitCast(random, to: AnyObject.self)),
            ("__digest", unsafeBitCast(digest, to: AnyObject.self)),
            ("__cipher", unsafeBitCast(cipher, to: AnyObject.self)),
            ("__fetch", unsafeBitCast(fetch, to: AnyObject.self)),
            ("__abort", unsafeBitCast(abort, to: AnyObject.self)),
            ("__socket", unsafeBitCast(socket, to: AnyObject.self)),
            ("__socketSend", unsafeBitCast(socketSend, to: AnyObject.self)),
            ("__socketClose", unsafeBitCast(socketClose, to: AnyObject.self)),
        ]
        for (name, function) in functions { context.setObject(function, forKeyedSubscript: name as NSString) }
    }

    /// Copies a typed array. platform.js always passes one that starts at the first byte of its buffer.
    private static func bytes(_ value: JSValue) -> Data {
        guard let context = value.context?.jsGlobalContextRef, let ref = value.jsValueRef,
              JSValueGetTypedArrayType(context, ref, nil) != kJSTypedArrayTypeNone,
              let object = JSValueToObject(context, ref, nil) else { return Data() }
        let count = JSObjectGetTypedArrayByteLength(context, object, nil)
        guard count > 0, let base = JSObjectGetTypedArrayBytesPtr(context, object, nil) else { return Data() }
        return Data(bytes: base, count: count)
    }

    private static func array(_ data: Data) -> JSValue? {
        guard let context = JSContext.current() else { return nil }
        let count = data.count
        let memory = UnsafeMutableRawPointer.allocate(byteCount: max(1, count), alignment: 16)
        if count > 0 { data.copyBytes(to: memory.assumingMemoryBound(to: UInt8.self), count: count) }
        // JavaScript owns the copy and returns it here when it is collected.
        guard let object = JSObjectMakeTypedArrayWithBytesNoCopy(context.jsGlobalContextRef, kJSTypedArrayTypeUint8Array,
                                                                memory, count, { memory, _ in memory?.deallocate() }, nil, nil) else { return nil }
        return JSValue(jsValueRef: object, in: context)
    }

    static func cipher(_ encrypt: Bool, key: Data, iv: Data, aad: Data, data: Data) throws -> Data {
        let secret = SymmetricKey(data: key)
        let nonce = try AES.GCM.Nonce(data: iv)
        if encrypt {
            let box = try AES.GCM.seal(data, using: secret, nonce: nonce, authenticating: aad)
            return box.ciphertext + box.tag
        }
        guard data.count >= 16 else { throw CryptoKitError.incorrectParameterSize }
        let box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: data.dropLast(16), tag: data.suffix(16))
        return try AES.GCM.open(box, using: secret, authenticating: aad)
    }

    static func address(_ value: String, socket: Bool, allowLocal: Bool) -> URL? {
        guard let url = URL(string: value), let host = url.host, !host.isEmpty, url.user == nil, url.password == nil else { return nil }
        let scheme = url.scheme?.lowercased()
        if scheme == (socket ? "wss" : "https") { return url }
        return allowLocal && host == "127.0.0.1" && scheme == (socket ? "ws" : "http") ? url : nil
    }
}

/// No redirects, cookies, cache or stored credentials. Delegate calls arrive in order on one queue.
private final class SocialNetwork: NSObject, URLSessionDataDelegate, URLSessionWebSocketDelegate, @unchecked Sendable {
    static let maxResponse = 16 << 20

    private final class Entry {
        let id: Int
        let task: URLSessionTask
        var body = Data()
        init(_ id: Int, _ task: URLSessionTask) { self.id = id; self.task = task }
    }

    /// Set once, before the first request.
    var emit: @Sendable ([String: Any]) -> Void = { _ in }
    private let lock = NSLock()
    private var entries: [Int: Entry] = [:]
    private var closed = false
    private var opened: [URLSession] = []
    private let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .utility
        return queue
    }()
    // Created inside `lock` by the first request. URLSession keeps its delegate until `close`.
    private lazy var requests = session(idle: 60)
    // The session checks the life of its channel. An idle socket must not expire on its own.
    private lazy var channel = session(idle: 86_400)

    private func session(idle: TimeInterval) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = idle
        let session = URLSession(configuration: config, delegate: self, delegateQueue: queue)
        opened.append(session)
        return session
    }

    func post(_ id: Int, to url: URL?, headers: [String: String], body: Data) {
        guard let url else { emit(["kind": "http", "id": id, "failed": true]); return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("Openfy/iOS", forHTTPHeaderField: "User-Agent")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        begin(id) { requests.dataTask(with: request) }
    }

    func connect(_ id: Int, to url: URL?) {
        guard let url else { emit(["kind": "close", "id": id, "code": 1006]); return }
        var request = URLRequest(url: url)
        request.timeoutInterval = 86_400
        request.setValue("Openfy/iOS", forHTTPHeaderField: "User-Agent")
        begin(id) {
            let task = channel.webSocketTask(with: request)
            task.maximumMessageSize = Self.maxResponse
            return task
        }
    }

    private func begin(_ id: Int, _ make: () -> URLSessionTask) {
        let task = lock.withLock { () -> URLSessionTask? in
            guard !closed else { return nil }
            let task = make()
            entries[id] = Entry(id, task)
            return task
        }
        guard let task else { return }
        task.resume()
        if let socket = task as? URLSessionWebSocketTask { listen(socket, id) }
    }

    private func listen(_ task: URLSessionWebSocketTask, _ id: Int) {
        task.receive { [weak self] result in
            // A failure also reaches the delegate, which reports the end once.
            guard let self, case .success(let message) = result, self.entry(task) != nil else { return }
            if case .string(let text) = message { self.emit(["kind": "text", "id": id, "data": text]) }
            self.listen(task, id)
        }
    }

    func send(_ id: Int, _ text: String) {
        let task = lock.withLock { entries[id]?.task as? URLSessionWebSocketTask }
        task?.send(.string(text)) { _ in }
    }

    func cancel(_ id: Int) { lock.withLock { entries.removeValue(forKey: id) }?.task.cancel() }

    func finish(_ id: Int) {
        let entry = lock.withLock { entries.removeValue(forKey: id) }
        (entry?.task as? URLSessionWebSocketTask)?.cancel(with: .normalClosure, reason: nil)
    }

    func close() {
        let sessions = lock.withLock { () -> [URLSession] in
            closed = true
            entries.removeAll()
            defer { opened.removeAll() }
            return opened
        }
        for session in sessions { session.invalidateAndCancel() }
    }

    private func entry(_ task: URLSessionTask) -> Entry? {
        lock.withLock { entries.values.first { $0.task === task } }
    }
    private func take(_ task: URLSessionTask) -> Entry? {
        lock.withLock { () -> Entry? in
            guard let found = entries.values.first(where: { $0.task === task }) else { return nil }
            return entries.removeValue(forKey: found.id)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        completionHandler(response.expectedContentLength > Int64(Self.maxResponse) ? .cancel : .allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let entry = entry(dataTask) else { return }
        entry.body.append(data)
        if entry.body.count > Self.maxResponse { dataTask.cancel() }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let entry = take(task) else { return }
        if task is URLSessionWebSocketTask { emit(["kind": "close", "id": entry.id, "code": 1006]); return }
        guard error == nil, entry.body.count <= Self.maxResponse, let response = task.response as? HTTPURLResponse,
              !(300..<400).contains(response.statusCode) else {
            emit(["kind": "http", "id": entry.id, "failed": true])
            return
        }
        emit(["kind": "http", "id": entry.id, "status": response.statusCode, "body": String(decoding: entry.body, as: UTF8.self)])
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?) {
        if let entry = entry(webSocketTask) { emit(["kind": "open", "id": entry.id]) }
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask,
                    didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        if let entry = take(webSocketTask) { emit(["kind": "close", "id": entry.id, "code": closeCode.rawValue]) }
    }
}
