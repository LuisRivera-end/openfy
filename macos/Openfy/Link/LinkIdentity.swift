import Foundation
import CryptoKit
import Security
import Darwin
import X509
import NIOSSL

enum LinkTime {
    static var now: Int64 { Int64(Date().timeIntervalSince1970 * 1000) }
    static var uptime: Int64 { Int64(DispatchTime.now().uptimeNanoseconds / 1_000_000) }
}

struct LinkIdentity: Codable, Sendable {
    let serviceId: String
    let pin: String
    let certPem: String
    let keyPem: String

    static func generate() throws -> Self {
        let key = P256.Signing.PrivateKey()
        let name = try DistinguishedName { CommonName("Openfy") }
        // Twenty random bytes, positive as RFC 5280 asks. The library's own generator cannot run under Thread Sanitizer.
        let serial = [UInt8.random(in: 1...127)] + (1..<20).map { _ in UInt8.random(in: 0...255) }
        let certificate = try Certificate(
            version: .v3, serialNumber: .init(bytes: serial), publicKey: .init(key.publicKey),
            notValidBefore: Date().addingTimeInterval(-86400),
            notValidAfter: Date().addingTimeInterval(20 * 365.25 * 86400),
            issuer: name, subject: name, signatureAlgorithm: .ecdsaWithSHA256,
            extensions: Certificate.Extensions { Critical(BasicConstraints.notCertificateAuthority) },
            issuerPrivateKey: .init(key))
        return Self(serviceId: UUID().uuidString.lowercased(), pin: SpkiPin.compute(spkiDer: key.publicKey.derRepresentation),
                    certPem: try certificate.serializeAsPEM().pemString, keyPem: key.pemRepresentation)
    }

    func context() throws -> NIOSSLContext {
        let leaf = try NIOSSLCertificate(bytes: Array(certPem.utf8), format: .pem)
        let key = try P256.Signing.PrivateKey(pemRepresentation: keyPem)
        guard UUID(uuidString: serviceId) != nil,
              let sec = SecCertificateCreateWithData(nil, Data(try leaf.toDERBytes()) as CFData),
              SpkiPin.compute(certificate: sec) == pin,
              SpkiPin.compute(spkiDer: key.publicKey.derRepresentation) == pin else { throw LinkFailure.invalid }
        let secret = try NIOSSLPrivateKey(bytes: Array(keyPem.utf8), format: .pem)
        var configuration = TLSConfiguration.makeServerConfiguration(
            certificateChain: [.certificate(leaf)], privateKey: .privateKey(secret))
        configuration.minimumTLSVersion = .tlsv12
        configuration.shutdownTimeout = .milliseconds(500)
        configuration.applicationProtocols = ["http/1.1"]
        return try NIOSSLContext(configuration: configuration)
    }

    static func load(root: URL) throws -> Self {
        let file = root.appendingPathComponent("sync-identity.json")
        let fd = open(file.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        if fd >= 0 {
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            defer { try? handle.close() }
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_uid == geteuid(), info.st_nlink == 1,
                  info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG), (1...65536).contains(info.st_size),
                  fchmod(fd, 0o600) == 0, let data = try handle.read(upToCount: 65536)
            else { throw LinkFailure.invalid }
            return try JSONDecoder().decode(Self.self, from: data)
        }
        guard errno == ENOENT else { throw CocoaError(.fileReadNoPermission) }
        let identity = try generate()
        let temp = root.appendingPathComponent(UUID().uuidString + ".tmp")
        let out = open(temp.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard out >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        let handle = FileHandle(fileDescriptor: out, closeOnDealloc: true)
        defer { try? handle.close(); _ = unlink(temp.path) }
        try handle.write(contentsOf: JSONEncoder().encode(identity))
        try handle.synchronize()
        guard renamex_np(temp.path, file.path, UInt32(RENAME_EXCL)) == 0 else { throw CocoaError(.fileWriteUnknown) }
        return identity
    }
}
