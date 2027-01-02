import CryptoKit
import Darwin
import Foundation

/// The protected records of Amigos: session, saved catalog and pictures. Each one is a file sealed with a key that only
/// this user can read. The Keychain would ask for permission after every update of an app without a certificate.
final class SocialStore: @unchecked Sendable {
    static let mediaLimit = 70
    private let folder: URL
    private let lock = NSLock()
    private var key: SymmetricKey?

    init(root: URL) { folder = root.appendingPathComponent("social", isDirectory: true) }

    /// `value` is any JSON value. Reading returns nil for a record that does not exist or cannot be opened.
    func access(_ operation: String, name: String, value: Any? = nil) throws -> Any? {
        guard (1...2048).contains(name.utf16.count) else { throw CocoaError(.fileReadInvalidFileName) }
        lock.lock()
        defer { lock.unlock() }
        switch operation {
        case "read": return try read(name)
        case "write":
            guard let value else { throw CocoaError(.fileWriteUnknown) }
            try write(name, value)
        case "delete": try remove(file(name))
        case "purge":
            guard name == "media:" else { throw CocoaError(.fileReadInvalidFileName) }
            for file in try pictures() { try remove(file) }
        default: throw CocoaError(.featureUnsupported)
        }
        return nil
    }

    private func file(_ name: String) -> URL {
        let digest = SHA256.hash(data: Data(name.utf8)).map { String(format: "%02x", $0) }.joined()
        return folder.appendingPathComponent((name.hasPrefix("media:") ? "image-" : "record-") + digest)
    }

    private func read(_ name: String) throws -> Any? {
        let file = file(name)
        guard let sealed = try? Data(contentsOf: file) else { return nil }
        let key = try secret()
        guard let box = try? AES.GCM.SealedBox(combined: sealed),
              let plain = try? AES.GCM.open(box, using: key, authenticating: Data(name.utf8)),
              let row = try? JSONSerialization.jsonObject(with: plain) as? [String: Any],
              row["name"] as? String == name else {
            try? remove(file)
            return nil
        }
        return row["value"]
    }

    private func write(_ name: String, _ value: Any) throws {
        let plain = try JSONSerialization.data(withJSONObject: ["name": name, "value": value])
        let key = try secret()
        guard let sealed = try AES.GCM.seal(plain, using: key, authenticating: Data(name.utf8)).combined else {
            throw CocoaError(.fileWriteUnknown)
        }
        let target = file(name)
        try sealed.write(to: target, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
        guard name.hasPrefix("media:") else { return }
        let saved = try pictures()
        guard saved.count > Self.mediaLimit else { return }
        let dated = saved.map { ($0, (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) }
        for (old, _) in dated.sorted(by: { $0.1 < $1.1 }).prefix(saved.count - Self.mediaLimit) { try remove(old) }
    }

    private func pictures() throws -> [URL] {
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])
            .filter { $0.lastPathComponent.hasPrefix("image-") }
    }

    private func remove(_ file: URL) throws {
        do { try FileManager.default.removeItem(at: file) }
        catch CocoaError.fileNoSuchFile { /* Already gone. */ }
    }

    private func secret() throws -> SymmetricKey {
        if let key { return key }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let path = folder.appendingPathComponent("key").path
        // A key that exists but cannot be read is an error, never a reason to replace it.
        if let saved = try load(path) { key = saved; return saved }
        let created = SymmetricKey(size: .bits256)
        let bytes = created.withUnsafeBytes { Data($0) }
        let temporary = path + "." + UUID().uuidString
        defer { unlink(temporary) }
        let descriptor = open(temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        try handle.write(contentsOf: bytes)
        try handle.synchronize()
        if renamex_np(temporary, path, UInt32(RENAME_EXCL)) != 0 {
            guard errno == EEXIST, let other = try load(path) else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
            key = other
            return other
        }
        key = created
        return created
    }

    private func load(_ path: String) throws -> SymmetricKey? {
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        if descriptor < 0 {
            if errno == ENOENT { return nil }
            throw POSIXError(.init(rawValue: errno) ?? .EIO)
        }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == geteuid(), info.st_size == 32,
              let bytes = try handle.readToEnd(), bytes.count == 32 else { throw CocoaError(.fileReadCorruptFile) }
        if info.st_mode & 0o077 != 0 { fchmod(descriptor, 0o600) }
        return SymmetricKey(data: bytes)
    }
}
