import Foundation
import OpenfyQuickJS

enum DecipherError: LocalizedError, Equatable {
    case timeout
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .timeout: "Decipher timed out"
        case let .failed(message): message
        }
    }
}

/// `__decipher` host: YouTube player snippets run in a fresh QuickJS-ng runtime per call, with no
/// host functions, network or files, stopped by an interrupt handler after 1 s (twin of the
/// QuickJS sandbox in YouTubeRuntime.kt, 1 s evaluation + 1.5 s hard limit).
enum DecipherSandbox {
    static let evaluationTimeout: TimeInterval = 1.0
    static let hardLimit: TimeInterval = 1.5

    /// `globalThis[key]=value;` for each env entry, then the snippet wrapped in a function whose
    /// result is JSON-encoded, exactly as Android builds it.
    static func script(source: String, env: String) throws -> String {
        guard let data = env.data(using: .utf8),
              let object = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) as? [String: Any]
        else { throw DecipherError.failed("Invalid decipher environment") }
        var declarations: [String] = []
        for key in object.keys.sorted() {
            let encodedKey = try encodeFragment(key)
            let encodedValue = try encodeFragment(object[key] ?? NSNull())
            declarations.append("globalThis[\(encodedKey)]=\(encodedValue);")
        }
        return declarations.joined(separator: "\n") + "\nJSON.stringify((function(){\n\(source)\n})())"
    }

    static func evaluate(source: String, env: String) async throws -> String {
        let program = try script(source: source, env: env)
        return try await withCheckedThrowingContinuation { continuation in
            let gate = ResumeOnce(continuation)
            let thread = Thread {
                let result = run(program, timeout: evaluationTimeout)
                gate.resume(with: result)
            }
            // QuickJS sets a 1 MB stack limit; secondary threads default to 512 KB.
            thread.stackSize = 4 << 20
            thread.name = "openfy-decipher"
            thread.start()
            DispatchQueue.global().asyncAfter(deadline: .now() + hardLimit) {
                gate.resume(with: .failure(DecipherError.timeout))
            }
        }
    }

    /// Synchronous evaluation; must run on a thread with at least 4 MB of stack.
    static func run(_ program: String, timeout: TimeInterval) -> Result<String, Error> {
        var status: Int32 = 0
        let output: UnsafeMutablePointer<CChar>? = program.withCString { pointer in
            openfy_qjs_evaluate(pointer, strlen(pointer), Int64(timeout * 1000), &status)
        }
        guard let output else { return .failure(DecipherError.failed("Decipher runtime unavailable")) }
        defer { openfy_qjs_free(output) }
        let text = String(cString: output)
        switch status {
        case Int32(OPENFY_QJS_OK.rawValue): return .success(text)
        case Int32(OPENFY_QJS_TIMEOUT.rawValue): return .failure(DecipherError.timeout)
        default: return .failure(DecipherError.failed(text))
        }
    }

    private static func encodeFragment(_ value: Any) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self)
    }
}

/// Resumes a checked continuation exactly once from any thread; later calls are ignored. A result
/// that arrives before `attach` is delivered as soon as the continuation is attached.
final class ResumeOnce<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?
    private var early: Result<T, Error>?
    private var finished = false

    init() {}

    init(_ continuation: CheckedContinuation<T, Error>) {
        self.continuation = continuation
    }

    var isFinished: Bool { lock.withLock { finished } }

    func attach(_ continuation: CheckedContinuation<T, Error>) {
        lock.lock()
        if let early {
            self.early = nil
            lock.unlock()
            continuation.resume(with: early)
            return
        }
        self.continuation = continuation
        lock.unlock()
    }

    /// Returns true when this call settled the result.
    @discardableResult
    func resume(with result: Result<T, Error>) -> Bool {
        lock.lock()
        guard !finished else {
            lock.unlock()
            return false
        }
        finished = true
        let pending = continuation
        continuation = nil
        if pending == nil { early = result }
        lock.unlock()
        pending?.resume(with: result)
        return true
    }
}
