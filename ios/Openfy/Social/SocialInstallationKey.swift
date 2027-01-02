import CryptoKit
import Foundation
import Security

/// Device-only wrapping key for this installation. Independent from sync credentials and
/// from the recovery code for the optional end-to-end encrypted catalog.
@MainActor
enum SocialInstallationKey {
    private static let store = KeychainTokenStore(service: "app.openfy.ios.social", account: "installation-v1")

    static func load() throws -> String {
        #if OPENFY_SOCIAL_LOOPBACK && targetEnvironment(simulator)
        // The unsigned simulator test bundle can lack a Keychain access group. This is
        // a test-only substitute for that precise failure, never a device fallback.
        do { return try readOrCreate(store) }
        catch KeychainTokenStoreError.unexpectedStatus(let status) where status == errSecMissingEntitlement {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("openfy-social-simulator.key")
            if FileManager.default.fileExists(atPath: url.path) {
                return try checked(String(contentsOf: url, encoding: .utf8))
            }
            let material = generate()
            try Data(material.utf8).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return material
        }
        #else
        return try readOrCreate(store)
        #endif
    }

    static func readOrCreate(_ vault: any SyncTokenStore) throws -> String {
        if let stored = try vault.load() { return try checked(stored) }
        let created = generate()
        try vault.save(created)
        guard let actual = try vault.load(), actual == created else { throw KeychainTokenStoreError.invalidData }
        return actual
    }

    private static func checked(_ encoded: String) throws -> String {
        guard let data = Data(base64Encoded: encoded), data.count == 32 else { throw KeychainTokenStoreError.invalidData }
        return encoded
    }

    private static func generate() -> String {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0).base64EncodedString() }
    }
}
