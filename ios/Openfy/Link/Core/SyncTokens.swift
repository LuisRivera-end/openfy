import Foundation
import CryptoKit
#if os(macOS)
import Darwin

/// Never write the raw service id into a path. Install a complete, owner-only file atomically.
struct MacSyncTokenStore: SyncTokenStore {
    let root: URL
    let serviceId: String

    private var file: URL {
        let key = SHA256.hash(data: Data(serviceId.utf8)).map { String(format: "%02x", $0) }.joined()
        return root.appendingPathComponent("sync-token-" + key)
    }

    func load() throws -> String? {
        let fd = open(file.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else {
            if errno == ENOENT { return nil }
            throw CocoaError(.fileReadNoPermission)
        }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG), info.st_uid == geteuid(),
              info.st_mode & 0o777 == 0o600, (1...4096).contains(info.st_size),
              let data = try handle.readToEnd(), let token = String(data: data, encoding: .utf8) else {
            throw KeychainTokenStoreError.invalidData
        }
        return token
    }

    func save(_ token: String) throws {
        let temporary = root.appendingPathComponent(UUID().uuidString + ".tmp")
        let fd = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        defer { try? FileManager.default.removeItem(at: temporary) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        guard fchmod(fd, 0o600) == 0 else { throw CocoaError(.fileWriteNoPermission) }
        try handle.write(contentsOf: Data(token.utf8))
        try handle.synchronize()
        guard rename(temporary.path, file.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
    }

    func delete() throws {
        guard unlink(file.path) == 0 || errno == ENOENT else { throw CocoaError(.fileWriteNoPermission) }
    }
}
#endif

struct SyncTokens: Sendable {
    let root: URL
    let legacy: (any SyncTokenStore)?
    let factory: (@Sendable (String) -> any SyncTokenStore)?

    func account(_ service: String) -> any SyncTokenStore {
        if let factory { return factory(service) }
        if let legacy { return legacy }
        #if os(macOS)
        return MacSyncTokenStore(root: root, serviceId: service)
        #else
        return KeychainTokenStore(account: "service:" + service)
        #endif
    }

    var oldAccount: (any SyncTokenStore)? {
        if let legacy { return factory == nil ? nil : legacy }
        #if os(macOS)
        return nil
        #else
        return factory == nil ? KeychainTokenStore() : nil
        #endif
    }
}
