import CryptoKit
import Foundation
import JavaScriptCore

/// A JSON message that crosses threads. It is never changed after it is created.
struct SocialPacket: @unchecked Sendable {
    let body: [String: Any]
    /// Decoded on the engine's thread, so a long list never costs the window a frame.
    var view: SocialView?
    var action: String { body["action"] as? String ?? "" }
}

/// Runs the shared Amigos session in JavaScriptCore, outside the main thread. The engine has no clock or network of its
/// own: the thread sleeps until an event arrives.
final class SocialRuntime: @unchecked Sendable {
    private let thread = JSHostThread()
    private let script: URL
    private let store: SocialStore
    private let network: SocialNetwork
    private let receive: @MainActor @Sendable (SocialPacket) -> Void
    // Only the thread touches these.
    private var context: JSContext?
    private var events: [String] = []
    private var timer: Timer?
    private var stopped = false

    init(script: URL, store: SocialStore, allowsLocal: Bool = false,
         receive: @escaping @MainActor @Sendable (SocialPacket) -> Void) {
        self.script = script
        self.store = store
        self.receive = receive
        network = SocialNetwork(allowsLocal: allowsLocal)
        network.deliver = { [weak self] event in self?.enqueue(event) }
        thread.start()
        thread.perform { [weak self] in self?.load() }
    }

    func send(_ packet: SocialPacket) {
        thread.perform { [weak self] in self?.push(["kind": "message", "message": packet.body]) }
    }

    func stop() {
        network.stop()
        thread.perform { [self] in
            stopped = true
            timer?.invalidate()
            timer = nil
            events.removeAll()
            context = nil
        }
        thread.stop()
    }

    private func enqueue(_ event: SocialPacket) {
        thread.perform { [weak self] in self?.push(event.body) }
    }

    private func push(_ event: [String: Any]) {
        guard !stopped, context != nil, JSONSerialization.isValidJSONObject(event),
              let data = try? JSONSerialization.data(withJSONObject: event) else { return }
        events.append(String(decoding: data, as: UTF8.self))
        wake()
    }

    private func wake() { _ = context?.objectForKeyedSubscript("__wake")?.call(withArguments: []) }

    private func load() {
        guard !stopped, let source = try? String(contentsOf: script, encoding: .utf8),
              let context = JSContext(virtualMachine: JSVirtualMachine()) else { return fail() }
        install(context)
        var broken = false
        context.exceptionHandler = { _, _ in broken = true }
        context.evaluateScript(source, withSourceURL: script)
        context.exceptionHandler = { _, _ in }
        guard !broken, context.objectForKeyedSubscript("__wake")?.isObject == true else { return fail() }
        self.context = context
    }

    private func fail() { emit(SocialPacket(body: ["action": "failed"])) }

    private func emit(_ packet: SocialPacket) {
        let receive = receive
        DispatchQueue.main.async { MainActor.assumeIsolated { receive(packet) } }
    }

    private func install(_ context: JSContext) {
        func define(_ name: String, _ block: Any) { context.setObject(block, forKeyedSubscript: name as NSString) }
        let base64: @convention(block) (String, Bool) -> String = { HostEncoding.latin1Base64($0, encode: $1) }
        let encode: @convention(block) (String) -> JSValue? = { Self.array(Data($0.utf8)) }
        let decode: @convention(block) (JSValue) -> String = { String(decoding: Self.bytes($0), as: UTF8.self) }
        let random: @convention(block) (Int) -> JSValue? = { count in
            var generator = SystemRandomNumberGenerator()
            return Self.array(Data((0..<min(max(0, count), 65_536)).map { _ in UInt8.random(in: 0...255, using: &generator) }))
        }
        let digest: @convention(block) (JSValue) -> JSValue? = { Self.array(Data(SHA256.hash(data: Self.bytes($0)))) }
        let cipher: @convention(block) (Bool, JSValue, JSValue, JSValue, JSValue) -> JSValue? = { encrypt, key, iv, context, data in
            let output = try? Self.cipher(encrypt: encrypt, key: Self.bytes(key), iv: Self.bytes(iv),
                                          context: Self.bytes(context), data: Self.bytes(data))
            guard let output else { return JSValue(undefinedIn: JSContext.current()) }
            return Self.array(output)
        }
        let clock: @convention(block) (Double) -> Void = { [weak self] in self?.arm($0) }
        let fetch: @convention(block) (Int, String, String, String) -> Void = { [weak self] in
            self?.network.fetch($0, address: $1, headers: $2, body: $3)
        }
        let abort: @convention(block) (Int) -> Void = { [weak self] in self?.network.abort($0) }
        let socket: @convention(block) (Int, String) -> Void = { [weak self] in self?.network.connect($0, address: $1) }
        let socketSend: @convention(block) (Int, String) -> Void = { [weak self] in self?.network.send($0, text: $1) }
        let socketClose: @convention(block) (Int) -> Void = { [weak self] in self?.network.close($0) }
        let next: @convention(block) () -> String = { [weak self] in
            guard let self, !self.events.isEmpty else { return "" }
            return self.events.removeFirst()
        }
        let send: @convention(block) (String) -> Void = { [weak self] in self?.handle($0) }
        define("__base64", base64)
        define("__encode", encode)
        define("__decode", decode)
        define("__random", random)
        define("__digest", digest)
        define("__cipher", cipher)
        define("__timer", clock)
        define("__fetch", fetch)
        define("__abort", abort)
        define("__socket", socket)
        define("__socketSend", socketSend)
        define("__socketClose", socketClose)
        define("__next", next)
        define("__send", send)
    }

    private func arm(_ milliseconds: Double) {
        timer?.invalidate()
        timer = nil
        guard milliseconds >= 0, milliseconds.isFinite else { return }
        let next = Timer(timeInterval: milliseconds / 1000, repeats: false) { [weak self] _ in self?.wake() }
        // Long waits can be joined with other work of the system.
        next.tolerance = milliseconds >= 5000 ? milliseconds / 10_000 : 0
        RunLoop.current.add(next, forMode: .default)
        timer = next
    }

    private func handle(_ text: String) {
        let data = Data(text.utf8)
        guard let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let action = body["action"] as? String else { return }
        switch action {
        case "record":
            // Protected records never leave this thread.
            let id = body["id"] as? String ?? ""
            var answer: [String: Any] = ["action": "reply", "id": id]
            do {
                let value = try store.access(body["op"] as? String ?? "", name: body["name"] as? String ?? "", value: body["value"])
                answer["data"] = value ?? NSNull()
            } catch { answer["error"] = SocialRules.genericError }
            let packet = SocialPacket(body: answer)
            thread.perform { [weak self] in self?.push(["kind": "message", "message": packet.body]) }
        case "view":
            guard let view = try? JSONDecoder().decode(SocialView.self, from: data) else { return fail() }
            emit(SocialPacket(body: ["action": action], view: view))
        default: emit(SocialPacket(body: body))
        }
    }

    // MARK: - Bytes

    private static func bytes(_ value: JSValue) -> Data {
        guard let context = value.context?.jsGlobalContextRef, let reference = value.jsValueRef, value.isObject,
              let object = JSValueToObject(context, reference, nil) else { return Data() }
        let count = JSObjectGetTypedArrayByteLength(context, object, nil)
        guard count > 0, let pointer = JSObjectGetTypedArrayBytesPtr(context, object, nil) else { return Data() }
        return Data(bytes: pointer, count: count)
    }

    private static func array(_ data: Data) -> JSValue? {
        guard let context = JSContext.current(), let memory = malloc(max(1, data.count)) else { return nil }
        data.withUnsafeBytes { source in
            if let base = source.baseAddress { memcpy(memory, base, data.count) }
        }
        let object = JSObjectMakeTypedArrayWithBytesNoCopy(context.jsGlobalContextRef, kJSTypedArrayTypeInt8Array, memory,
                                                           data.count, { memory, _ in free(memory) }, nil, nil)
        guard let object else { return nil }
        return JSValue(jsValueRef: object, in: context)
    }

    static func cipher(encrypt: Bool, key: Data, iv: Data, context: Data, data: Data) throws -> Data {
        let secret = SymmetricKey(data: key)
        let nonce = try AES.GCM.Nonce(data: iv)
        if encrypt {
            let box = try AES.GCM.seal(data, using: secret, nonce: nonce, authenticating: context)
            return box.ciphertext + box.tag
        }
        guard data.count >= 16 else { throw CocoaError(.fileReadCorruptFile) }
        let box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: data.dropLast(16), tag: data.suffix(16))
        return try AES.GCM.open(box, using: secret, authenticating: context)
    }
}

/// Requests and the event channel of the session. Nothing is stored, redirected or logged.
final class SocialNetwork: NSObject, URLSessionDataDelegate, URLSessionWebSocketDelegate, @unchecked Sendable {
    static let maxResponse = 16 << 20
    var deliver: (SocialPacket) -> Void = { _ in }
    private let allowsLocal: Bool
    private let lock = NSLock()
    private var session: URLSession!
    private var calls: [Int: URLSessionDataTask] = [:]
    private var bodies: [Int: Data] = [:]
    private var sockets: [Int: URLSessionWebSocketTask] = [:]
    /// From the task to the number the engine gave to the request.
    private var names: [Int: Int] = [:]

    init(allowsLocal: Bool) {
        self.allowsLocal = allowsLocal
        super.init()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 60
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpAdditionalHeaders = ["User-Agent": "Openfy/Mac"]
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    static func address(_ raw: String, allowsLocal: Bool) -> URL? {
        guard let url = URL(string: raw), let scheme = url.scheme?.lowercased(), let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil else { return nil }
        let secure = scheme == "https" || scheme == "wss"
        let local = allowsLocal && host == "127.0.0.1" && (scheme == "http" || scheme == "ws")
        return secure || local ? url : nil
    }

    func fetch(_ id: Int, address: String, headers: String, body: String) {
        guard let url = Self.address(address, allowsLocal: allowsLocal) else { return failed(id) }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = Data(body.utf8)
        for (name, value) in (try? JSONDecoder().decode([String: String].self, from: Data(headers.utf8))) ?? [:] {
            request.setValue(value, forHTTPHeaderField: name)
        }
        let task = session.dataTask(with: request)
        locked { calls[id] = task; names[task.taskIdentifier] = id; bodies[id] = Data() }
        task.resume()
    }

    func abort(_ id: Int) {
        let task = locked { () -> URLSessionDataTask? in bodies[id] = nil; return calls.removeValue(forKey: id) }
        task?.cancel()
    }

    private func failed(_ id: Int) { deliver(SocialPacket(body: ["kind": "http", "id": id, "failed": true])) }

    func connect(_ id: Int, address: String) {
        guard let url = Self.address(address, allowsLocal: allowsLocal) else { return closed(id, 1006) }
        let task = session.webSocketTask(with: url)
        task.maximumMessageSize = Self.maxResponse
        locked { sockets[id] = task; names[task.taskIdentifier] = id }
        task.resume()
        listen(id, task)
    }

    private func listen(_ id: Int, _ task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            guard let self, self.locked({ self.sockets[id] === task }) else { return }
            switch result {
            case .success(.string(let text)):
                self.deliver(SocialPacket(body: ["kind": "text", "id": id, "data": text]))
                self.listen(id, task)
            case .success: self.listen(id, task)
            case .failure:
                let code = task.closeCode.rawValue
                self.ended(id, code == 0 ? 1006 : code)
            }
        }
    }

    func send(_ id: Int, text: String) { locked { sockets[id] }?.send(.string(text)) { _ in } }

    func close(_ id: Int) { locked { sockets.removeValue(forKey: id) }?.cancel(with: .normalClosure, reason: nil) }

    private func ended(_ id: Int, _ code: Int) {
        guard locked({ sockets.removeValue(forKey: id) }) != nil else { return }
        closed(id, code)
    }

    private func closed(_ id: Int, _ code: Int) { deliver(SocialPacket(body: ["kind": "close", "id": id, "code": code])) }

    func stop() {
        locked { calls.removeAll(); bodies.removeAll(); sockets.removeAll() }
        session.invalidateAndCancel()
    }

    // MARK: - URLSession

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let full = locked { () -> Bool in
            guard let id = names[dataTask.taskIdentifier], bodies[id] != nil else { return false }
            bodies[id]?.append(data)
            return (bodies[id]?.count ?? 0) > Self.maxResponse
        }
        if full { dataTask.cancel() }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        guard let id = locked({ names.removeValue(forKey: task.taskIdentifier) }) else { return }
        if task is URLSessionWebSocketTask { return ended(id, 1006) }
        let body = locked { () -> Data? in
            guard calls.removeValue(forKey: id) != nil else { return nil }
            return bodies.removeValue(forKey: id)
        }
        // The engine already knows about a request it cancelled.
        guard let body else { return }
        guard error == nil, let status = (task.response as? HTTPURLResponse)?.statusCode, !(300..<400).contains(status),
              body.count <= Self.maxResponse else { return failed(id) }
        deliver(SocialPacket(body: ["kind": "http", "id": id, "status": status, "body": String(decoding: body, as: UTF8.self)]))
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?) {
        guard let id = locked({ names[webSocketTask.taskIdentifier] }) else { return }
        deliver(SocialPacket(body: ["kind": "open", "id": id]))
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask,
                    didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        guard let id = locked({ names[webSocketTask.taskIdentifier] }) else { return }
        ended(id, closeCode.rawValue)
    }
}
