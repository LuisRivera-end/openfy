import CryptoKit
import Foundation
import JavaScriptCore
import Security

enum ProviderError: LocalizedError, Equatable {
    /// The provider exceeded its deadline: a failure the caller can retry, never a cancellation.
    case timeout(method: String)
    /// Structured provider failure preserving the JS `MusicProviderError` code and HTTP status.
    /// `availability` and `accessReason` say why YouTube refused a song.
    case provider(code: String?, message: String, statusCode: Int?, availability: String? = nil, accessReason: String? = nil)
    case methodNotAllowed(String)
    case bundleMissing(String)
    case evaluation(String)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .timeout: "El catálogo tardó demasiado en responder. Reintenta."
        case let .provider(_, message, _, _, _): message
        case let .methodNotAllowed(method): "Provider method not allowed: \(method)"
        case let .bundleMissing(name): "Missing provider resource: \(name)"
        case let .evaluation(message): message
        case .invalidResponse: "Invalid provider response"
        }
    }
}

struct ProviderSources: Sendable {
    let polyfills: String
    let iosPolyfills: String
    let bundle: String

    /// Scripts copied by `scripts/build-ios-provider.mjs` into the app's `provider/` folder.
    static func bundled(in bundle: Bundle = .main) throws -> ProviderSources {
        func read(_ name: String) throws -> String {
            guard let url = bundle.url(forResource: name, withExtension: "js", subdirectory: "provider") else {
                throw ProviderError.bundleMissing("\(name).js")
            }
            return try String(contentsOf: url, encoding: .utf8)
        }
        return ProviderSources(polyfills: try read("polyfills"), iosPolyfills: try read("ios-polyfills"), bundle: try read("openfy-provider"))
    }
}

/// Runs `android/provider-js` (bundled by scripts/build-ios-provider.mjs) in JavaScriptCore.
/// Twin of YouTubeRuntime.kt: one VM on one owned thread with an 8 MB stack, calls serialized,
/// the same allow-listed methods and host functions, 60 s per call (15 s for resolveMusicVideo),
/// and the VM is discarded after a timeout or cancellation because interrupted SDK promises and
/// cursors cannot be reused.
final class ProviderRuntime: @unchecked Sendable {
    static let allowedMethods: Set<String> = [
        "probe", "probeAudio", "search", "searchSuggestions", "resolve", "artist", "album",
        "artistSongs", "artistReleases", "lyrics", "recommendations", "spotifyMatch", "recognizeMatch",
        "searchVideos", "artistVideos", "resolveMusicVideo", "resolveVideo", "prepareVideo",
    ]
    static let musicVideoTimeout: TimeInterval = 15

    typealias Decipher = @Sendable (_ source: String, _ env: String) async throws -> String
    typealias HTTP = @Sendable (_ serialized: String) async throws -> String

    private let sources: () throws -> ProviderSources
    private let callTimeout: TimeInterval
    private let http: HTTP
    private let decipher: Decipher
    private let thread = JSHostThread()
    private let gate = AsyncGate()

    // Confined to `thread`.
    private var context: JSContext?
    private var generation = 0
    private var pending: ((String) -> Void)?
    private var lastException: String?

    init(sources: @escaping () throws -> ProviderSources = { try ProviderSources.bundled() },
         callTimeout: TimeInterval = 60,
         http: @escaping HTTP = { try await ProviderHTTP.shared.perform($0) },
         decipher: @escaping Decipher = { try await DecipherSandbox.evaluate(source: $0, env: $1) }) {
        self.sources = sources
        self.callTimeout = callTimeout
        self.http = http
        self.decipher = decipher
        thread.start()
    }

    deinit {
        thread.stop()
    }

    func defaultTimeout(for method: String) -> TimeInterval {
        method == "resolveMusicVideo" ? min(callTimeout, Self.musicVideoTimeout) : callTimeout
    }

    /// Evaluates the bundle ahead of the first call so the first song starts sooner. No network.
    func warm() async throws {
        try await gate.run {
            try await self.onThread { _ = try self.machine() }
        }
    }

    /// Discards the VM; the next call creates a fresh one.
    func close() async {
        await gate.run {
            try? await self.onThread { self.discard() }
        }
    }

    /// Calls `openfy[method](params)` and returns the JSON of its value.
    func call(_ method: String, params: [String: Any] = [:], timeout: TimeInterval? = nil) async throws -> Data {
        guard Self.allowedMethods.contains(method) else { throw ProviderError.methodNotAllowed(method) }
        guard JSONSerialization.isValidJSONObject(params) else { throw ProviderError.invalidResponse }
        let paramsJSON = String(decoding: try JSONSerialization.data(withJSONObject: params, options: [.withoutEscapingSlashes]), as: UTF8.self)
        let limit = timeout ?? defaultTimeout(for: method)
        // A call cancelled before it starts never touches (or discards) the VM.
        try Task.checkCancellation()
        let envelope = try await gate.run {
            try Task.checkCancellation()
            return try await self.evaluate(method: method, paramsJSON: paramsJSON, limit: limit)
        }
        return try Self.unwrap(envelope)
    }

    func call<T: Decodable>(_ method: String, params: [String: Any] = [:], timeout: TimeInterval? = nil, as type: T.Type) async throws -> T {
        let data = try await call(method, params: params, timeout: timeout)
        return try JSONDecoder().decode(T.self, from: data)
    }

    // MARK: - Envelope

    static func unwrap(_ envelope: String) throws -> Data {
        guard let data = envelope.data(using: .utf8),
              let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { throw ProviderError.invalidResponse }
        if (object["ok"] as? Bool) == false {
            throw ProviderError.provider(code: object["code"] as? String,
                                         message: (object["message"] as? String) ?? "Provider error",
                                         statusCode: (object["statusCode"] as? NSNumber)?.intValue,
                                         availability: object["availability"] as? String,
                                         accessReason: object["accessReason"] as? String)
        }
        guard let value = object["value"] else { throw ProviderError.invalidResponse }
        return try JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .withoutEscapingSlashes])
    }

    // MARK: - Evaluation

    private func evaluate(method: String, paramsJSON: String, limit: TimeInterval) async throws -> String {
        let methodJSON = String(decoding: try JSONSerialization.data(withJSONObject: method, options: [.fragmentsAllowed]), as: UTF8.self)
        let script = """
        (async () => {
          try {
            __result(JSON.stringify({ ok: true, value: await openfy[\(methodJSON)](\(paramsJSON)) }));
          } catch (e) {
            __result(JSON.stringify({
              ok: false,
              code: e?.details?.providerStatus === 'LOGIN_REQUIRED' ?
                (e.details.accessReason === 'HUMAN_CHECK' ?
                  'HUMAN_CHECK' : 'LOGIN_REQUIRED') : (typeof e?.code === 'string' ? e.code : null),
              statusCode: e && typeof e === 'object' && typeof e.statusCode === 'number' ? e.statusCode : null,
              availability: typeof e?.details?.providerStatus === 'string' ? e.details.providerStatus : null,
              accessReason: typeof e?.details?.accessReason === 'string' ? e.details.accessReason : null,
              message: e && typeof e === 'object' && e.message != null ? String(e.message) : String(e ?? 'Provider error')
            }));
          }
        })();
        """
        let gate = ResumeOnce<String>()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
                gate.attach(continuation)
                guard !gate.isFinished else { return }
                thread.perform { [self] in
                    guard !gate.isFinished else { return }
                    do {
                        let context = try machine()
                        pending = { gate.resume(with: .success($0)) }
                        lastException = nil
                        context.evaluateScript(script)
                        if let exception = lastException {
                            pending = nil
                            gate.resume(with: .failure(ProviderError.evaluation(exception)))
                        }
                    } catch {
                        gate.resume(with: .failure(error))
                    }
                }
                // Settle and discard in one JS-thread block: a later call (queued once the gate opens)
                // can never run on the VM that is about to be discarded.
                DispatchQueue.global().asyncAfter(deadline: .now() + limit) { [weak self] in
                    guard let self else {
                        gate.resume(with: .failure(ProviderError.timeout(method: method)))
                        return
                    }
                    self.thread.perform {
                        if gate.resume(with: .failure(ProviderError.timeout(method: method))) { self.discard() }
                    }
                }
            }
        } onCancel: { [weak self] in
            guard let self else {
                gate.resume(with: .failure(CancellationError()))
                return
            }
            self.thread.perform {
                if gate.resume(with: .failure(CancellationError())) { self.discard() }
            }
        }
    }

    private func onThread<T>(_ body: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            thread.perform {
                continuation.resume(with: Result { try body() })
            }
        }
    }

    /// Must run on `thread`.
    private func discard() {
        generation += 1
        pending = nil
        context = nil
    }

    /// Must run on `thread`.
    private func machine() throws -> JSContext {
        if let context { return context }
        let scripts = try sources()
        guard let next = JSContext(virtualMachine: JSVirtualMachine()) else { throw ProviderError.evaluation("JavaScriptCore unavailable") }
        next.name = "Openfy provider"
        next.exceptionHandler = { [weak self] _, exception in
            self?.lastException = exception?.toString() ?? "JavaScript exception"
        }
        installHostFunctions(in: next)
        for (name, source) in [("polyfills.js", scripts.polyfills), ("ios-polyfills.js", scripts.iosPolyfills), ("openfy-provider.js", scripts.bundle)] {
            lastException = nil
            next.evaluateScript(source, withSourceURL: URL(string: "openfy://provider/\(name)"))
            if let exception = lastException {
                lastException = nil
                throw ProviderError.evaluation("\(name): \(exception)")
            }
        }
        context = next
        return next
    }

    /// Must run on `thread`.
    private func installHostFunctions(in context: JSContext) {
        let result: @convention(block) (String) -> Void = { [weak self] value in
            guard let self, let pending = self.pending else { return }
            self.pending = nil
            pending(value)
        }
        let uuid: @convention(block) () -> String = { UUID().uuidString.lowercased() }
        let random: @convention(block) (Int) -> String = { count in
            guard (0...65536).contains(count) else {
                JSContext.current()?.exception = JSValue(newErrorFromMessage: "Invalid random length", in: JSContext.current())
                return "[]"
            }
            var bytes = [UInt8](repeating: 0, count: count)
            if count > 0 { _ = SecRandomCopyBytes(kSecRandomDefault, count, &bytes) }
            return "[" + bytes.map(String.init).joined(separator: ",") + "]"
        }
        let sha1: @convention(block) (String) -> String = { value in
            Insecure.SHA1.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
        }
        let base64: @convention(block) (String, JSValue) -> String = { value, encode in
            HostEncoding.latin1Base64(value, encode: encode.isBoolean && encode.toBool())
        }
        let utf8: @convention(block) (String, JSValue) -> String = { value, encode in
            HostEncoding.utf8Base64(value, encode: encode.isBoolean && encode.toBool())
        }
        let bytes64: @convention(block) (JSValue) -> String = { value in
            let numbers = (value.toArray() ?? []).map { UInt8(truncatingIfNeeded: ($0 as? NSNumber)?.intValue ?? 0) }
            return Data(numbers).base64EncodedString()
        }
        let httpHost: @convention(block) (String) -> JSValue = { [weak self] serialized in
            self?.promise { try await $0.http(serialized) } ?? JSValue(undefinedIn: JSContext.current())
        }
        let decipherHost: @convention(block) (String, String) -> JSValue = { [weak self] source, env in
            self?.promise { try await $0.decipher(source, env) } ?? JSValue(undefinedIn: JSContext.current())
        }
        let setTimer: @convention(block) (Int, Double) -> Void = { [weak self] id, milliseconds in
            guard let self else { return }
            let generation = self.generation
            let delay = max(0, milliseconds.isFinite ? milliseconds : 0) / 1000
            DispatchQueue.global().asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.thread.perform {
                    guard let self, generation == self.generation, let context = self.context else { return }
                    context.objectForKeyedSubscript("__fireTimer")?.call(withArguments: [id])
                }
            }
        }
        // ios-polyfills.js drops cleared ids before __fireTimer runs them.
        let clearTimer: @convention(block) (Int) -> Void = { _ in }

        // Blocks are bridged explicitly: JavaScriptCore turns Objective-C blocks into JS functions.
        let functions: [(String, AnyObject)] = [
            ("__result", unsafeBitCast(result, to: AnyObject.self)),
            ("__uuid", unsafeBitCast(uuid, to: AnyObject.self)),
            ("__random", unsafeBitCast(random, to: AnyObject.self)),
            ("__sha1", unsafeBitCast(sha1, to: AnyObject.self)),
            ("__base64", unsafeBitCast(base64, to: AnyObject.self)),
            ("__utf8", unsafeBitCast(utf8, to: AnyObject.self)),
            ("__bytes64", unsafeBitCast(bytes64, to: AnyObject.self)),
            ("__http", unsafeBitCast(httpHost, to: AnyObject.self)),
            ("__decipher", unsafeBitCast(decipherHost, to: AnyObject.self)),
            ("__setTimeout", unsafeBitCast(setTimer, to: AnyObject.self)),
            ("__clearTimeout", unsafeBitCast(clearTimer, to: AnyObject.self)),
        ]
        for (name, function) in functions {
            context.setObject(function, forKeyedSubscript: name as NSString)
        }
    }

    /// Must run on `thread`. Returns a JS promise settled on `thread` with `work`'s result, unless
    /// the VM was discarded meanwhile.
    private func promise(_ work: @escaping @Sendable (ProviderRuntime) async throws -> String) -> JSValue {
        guard let context = JSContext.current() else { return JSValue(undefinedIn: JSContext.current()) }
        let generation = self.generation
        let promise = JSValue(newPromiseIn: context) { [weak self] resolve, reject in
            guard let self else { return }
            Task.detached { [weak self] in
                guard let self else { return }
                let outcome: Result<String, Error>
                do { outcome = .success(try await work(self)) } catch { outcome = .failure(error) }
                self.thread.perform { [weak self] in
                    guard let self, generation == self.generation, let context = self.context else { return }
                    switch outcome {
                    case let .success(value):
                        resolve?.call(withArguments: [value])
                    case let .failure(error):
                        reject?.call(withArguments: [JSValue(newErrorFromMessage: error.localizedDescription, in: context) as Any])
                    }
                }
            }
        }
        return promise ?? JSValue(undefinedIn: context)
    }
}

/// Byte/string conversions with the exact semantics of the Android host functions.
enum HostEncoding {
    /// `__base64(value, true)`: each UTF-16 unit is one ISO-8859-1 byte (btoa); `false` decodes (atob).
    static func latin1Base64(_ value: String, encode: Bool) -> String {
        if encode {
            return Data(value.unicodeScalars.map { UInt8(truncatingIfNeeded: $0.value) }).base64EncodedString()
        }
        guard let data = Data(base64Encoded: value, options: [.ignoreUnknownCharacters]) else { return "" }
        return String(String.UnicodeScalarView(data.map { Unicode.Scalar($0) }))
    }

    /// `__utf8(value, true)`: base64 of the UTF-8 bytes; `false` decodes base64 to a UTF-8 string.
    static func utf8Base64(_ value: String, encode: Bool) -> String {
        if encode { return Data(value.utf8).base64EncodedString() }
        guard let data = Data(base64Encoded: value, options: [.ignoreUnknownCharacters]) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }
}

/// A thread with its own run loop that owns every JavaScriptCore call.
final class JSHostThread: Thread, @unchecked Sendable {
    private var runLoop: CFRunLoop?
    private let lock = NSLock()
    private var startup: [() -> Void] = []

    override init() {
        super.init()
        stackSize = 8 << 20
        name = "openfy-jsc"
        qualityOfService = .userInitiated
    }

    override func main() {
        RunLoop.current.add(Port(), forMode: .default)
        lock.lock()
        runLoop = CFRunLoopGetCurrent()
        for block in startup { schedule(block) }
        startup.removeAll()
        lock.unlock()
        while !isCancelled {
            _ = autoreleasepool { RunLoop.current.run(mode: .default, before: .distantFuture) }
        }
    }

    func perform(_ block: @escaping () -> Void) {
        lock.lock()
        defer { lock.unlock() }
        if runLoop == nil { startup.append(block) } else { schedule(block) }
    }

    private func schedule(_ block: @escaping () -> Void) {
        guard let runLoop else { return }
        CFRunLoopPerformBlock(runLoop, CFRunLoopMode.defaultMode.rawValue) {
            autoreleasepool { block() }
        }
        CFRunLoopWakeUp(runLoop)
    }

    func stop() {
        cancel()
        perform { CFRunLoopStop(CFRunLoopGetCurrent()) }
    }
}

/// Serializes async work in FIFO order (the Kotlin runtime's Mutex).
actor AsyncGate {
    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func run<T: Sendable>(_ operation: @Sendable () async throws -> T) async rethrows -> T {
        await acquire()
        defer { release() }
        return try await operation()
    }

    private func acquire() async {
        if !busy {
            busy = true
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    private func release() {
        if waiters.isEmpty {
            busy = false
        } else {
            waiters.removeFirst().resume()
        }
    }
}
