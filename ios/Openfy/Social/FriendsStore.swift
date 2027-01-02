import CryptoKit
import Foundation

/// Protected records of Friends. File names never use a name supplied by the session, and each record is bound to its
/// logical name, so one file cannot stand in for another. Twin of FriendsStore.kt. Confined to `queue`, except `init`.
final class FriendsStore: @unchecked Sendable {
    typealias KeySource = @Sendable () throws -> (key: String, created: Bool)
    static let maxImages = 70

    let queue = DispatchQueue(label: "app.openfy.friends-store", qos: .utility)
    private let folder: URL
    private let source: KeySource
    private var opened: SymmetricKey?

    init(folder: URL = FriendsStore.defaultFolder, source: @escaping KeySource = { try SocialInstallationKey.open() }) {
        self.folder = folder
        self.source = source
    }

    static var defaultFolder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("friends", isDirectory: true)
    }

    private var marker: URL { folder.appendingPathComponent("imported") }

    /// True once the records of the former page were moved here, or there were none that can be opened.
    func isImported() throws -> Bool {
        _ = try key()
        return FileManager.default.fileExists(atPath: marker.path)
    }

    /// The former page encrypted its records with this same key and needs it once to read them.
    func installationKey() throws -> String { try source().key }

    func markImported() throws { try write(Data("1".utf8), to: marker) }

    /// The session opens the account with these records only. Anything else from the old page is ignored.
    static func canImport(_ name: String) -> Bool {
        name == "active-session" || name == "library-owner" || ["account:", "unlock:", "pending:"].contains { name.hasPrefix($0) }
    }

    @discardableResult
    func access(_ operation: String, name: String, value: Any? = nil) throws -> Any? {
        guard (1...2048).contains(name.utf16.count) else { throw CocoaError(.fileReadInvalidFileName) }
        let image = name.hasPrefix("media:")
        let digest = SHA256.hash(data: Data(name.utf8)).map { String(format: "%02x", $0) }.joined()
        let file = folder.appendingPathComponent((image ? "image-" : "record-") + digest)
        let aad = Data(name.utf8)
        switch operation {
        case "read":
            let key = try self.key()
            let data: Data
            do { data = try Data(contentsOf: file) } catch CocoaError.fileReadNoSuchFile { return nil }
            let plain = try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: key, authenticating: aad)
            return try JSONSerialization.jsonObject(with: plain, options: [.fragmentsAllowed])
        case "write":
            let plain = try JSONSerialization.data(withJSONObject: value ?? NSNull(), options: [.fragmentsAllowed])
            guard let sealed = try AES.GCM.seal(plain, using: key(), authenticating: aad).combined else {
                throw CocoaError(.fileWriteUnknown)
            }
            try write(sealed, to: file)
            if image { trim(keeping: file) }
        case "delete": try remove(file)
        case "purge":
            guard name == "media:" else { throw CocoaError(.fileWriteInvalidFileName) }
            for image in files("image-") { try remove(image) }
        default: throw CocoaError(.featureUnsupported)
        }
        return nil
    }

    /// Without its key nothing stored can be opened. A restored backup arrives like that, so start over instead of failing forever.
    private func key() throws -> SymmetricKey {
        if let opened { return opened }
        let (encoded, created) = try source()
        guard let data = Data(base64Encoded: encoded), data.count == 32 else { throw KeychainTokenStoreError.invalidData }
        if created {
            for file in files("record-") + files("image-") { try? remove(file) }
            // The former page used this same key, so its records are lost too.
            try markImported()
        }
        let key = SymmetricKey(data: data)
        opened = key
        return key
    }

    private func write(_ data: Data, to file: URL) throws {
        if !FileManager.default.fileExists(atPath: folder.path) {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var target = folder
            try? target.setResourceValues(values)
        }
        try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private func remove(_ file: URL) throws {
        do { try FileManager.default.removeItem(at: file) } catch CocoaError.fileNoSuchFile {}
    }

    private func files(_ prefix: String) -> [URL] {
        let all = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])
        return (all ?? []).filter { $0.lastPathComponent.hasPrefix(prefix) }
    }

    private func trim(keeping file: URL) {
        let others = files("image-").filter { $0.lastPathComponent != file.lastPathComponent }
        guard others.count >= Self.maxImages else { return }
        let dated = others.map { url in
            (url, (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast)
        }
        for (url, _) in dated.sorted(by: { $0.1 > $1.1 }).dropFirst(Self.maxImages - 1) { try? remove(url) }
    }
}
