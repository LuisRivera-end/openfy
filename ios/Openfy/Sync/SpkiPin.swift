import CryptoKit
import Foundation
import Security

/// Computes `base64(sha256(DER SubjectPublicKeyInfo))` pins matching Node's `crypto.X509Certificate`
/// and Android's `X509Certificate.publicKey.encoded`.
enum SpkiPin {
    // AlgorithmIdentifier SEQUENCE for id-ecPublicKey (1.2.840.10045.2.1) + prime256v1 (1.2.840.10045.3.1.7).
    private static let ecP256AlgorithmId: [UInt8] = [
        0x30, 0x13,
        0x06, 0x07, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x02, 0x01,
        0x06, 0x08, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x03, 0x01, 0x07,
    ]

    // AlgorithmIdentifier SEQUENCE for id-ecPublicKey + secp384r1 (1.3.132.0.34).
    private static let ecP384AlgorithmId: [UInt8] = [
        0x30, 0x10,
        0x06, 0x07, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x02, 0x01,
        0x06, 0x05, 0x2B, 0x81, 0x04, 0x00, 0x22,
    ]

    // AlgorithmIdentifier SEQUENCE for id-ecPublicKey + secp521r1 (1.3.132.0.35).
    private static let ecP521AlgorithmId: [UInt8] = [
        0x30, 0x10,
        0x06, 0x07, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x02, 0x01,
        0x06, 0x05, 0x2B, 0x81, 0x04, 0x00, 0x23,
    ]

    // AlgorithmIdentifier SEQUENCE for rsaEncryption (1.2.840.113549.1.1.1) + NULL.
    private static let rsaAlgorithmId: [UInt8] = [
        0x30, 0x0D,
        0x06, 0x09, 0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x01,
        0x05, 0x00,
    ]

    static func compute(spkiDer: Data) -> String {
        let digest = SHA256.hash(data: spkiDer)
        return Data(digest).base64EncodedString()
    }

    static func compute(serverTrust: SecTrust) -> String? {
        guard let chain = SecTrustCopyCertificateChain(serverTrust) as? [SecCertificate],
              let leaf = chain.first
        else {
            return nil
        }
        return compute(certificate: leaf)
    }

    static func compute(certificate: SecCertificate) -> String? {
        guard let publicKey = SecCertificateCopyKey(certificate),
              let der = spkiDer(from: publicKey)
        else {
            return nil
        }
        return compute(spkiDer: der)
    }

    static func spkiDer(from publicKey: SecKey) -> Data? {
        guard let attributes = SecKeyCopyAttributes(publicKey) as? [String: Any],
              let keyType = attributes[kSecAttrKeyType as String] as? String
        else {
            return nil
        }

        var error: Unmanaged<CFError>?
        guard let rawKey = SecKeyCopyExternalRepresentation(publicKey, &error) as Data? else {
            return nil
        }

        let ecPrimeType = kSecAttrKeyTypeECSECPrimeRandom as String
        let ecLegacyType = kSecAttrKeyTypeEC as String
        let rsaType = kSecAttrKeyTypeRSA as String

        if keyType == ecPrimeType || keyType == ecLegacyType {
            let keyBits = (attributes[kSecAttrKeySizeInBits as String] as? NSNumber)?.intValue
            switch keyBits {
            case 256:
                return spkiDer(ecRawPoint: rawKey, algorithmId: ecP256AlgorithmId)
            case 384:
                return spkiDer(ecRawPoint: rawKey, algorithmId: ecP384AlgorithmId)
            case 521:
                return spkiDer(ecRawPoint: rawKey, algorithmId: ecP521AlgorithmId)
            default:
                return nil
            }
        }

        if keyType == rsaType {
            return spkiDer(rsaPkcs1Der: rawKey)
        }

        return nil
    }

    /// Wraps a raw uncompressed EC P-256 point (`0x04 || X || Y`, 65 bytes) into SubjectPublicKeyInfo DER.
    static func spkiDer(ecP256RawPoint: Data) -> Data? {
        guard ecP256RawPoint.count == 65, ecP256RawPoint.first == 0x04 else { return nil }
        return spkiDer(ecRawPoint: ecP256RawPoint, algorithmId: ecP256AlgorithmId)
    }

    /// Wraps a PKCS#1 RSAPublicKey DER (`SEQUENCE { n, e }`) into SubjectPublicKeyInfo DER.
    static func spkiDer(rsaPkcs1Der: Data) -> Data? {
        guard !rsaPkcs1Der.isEmpty, rsaPkcs1Der.first == 0x30 else { return nil }
        return wrapSpki(algorithmId: rsaAlgorithmId, subjectPublicKeyBits: rsaPkcs1Der)
    }

    private static func spkiDer(ecRawPoint: Data, algorithmId: [UInt8]) -> Data? {
        guard !ecRawPoint.isEmpty, ecRawPoint.first == 0x04 else { return nil }
        return wrapSpki(algorithmId: algorithmId, subjectPublicKeyBits: ecRawPoint)
    }

    private static func wrapSpki(algorithmId: [UInt8], subjectPublicKeyBits: Data) -> Data {
        var bitString = Data()
        bitString.append(0x03) // BIT STRING
        bitString.append(derLength(1 + subjectPublicKeyBits.count))
        bitString.append(0x00) // 0 unused bits
        bitString.append(subjectPublicKeyBits)

        var content = Data(capacity: algorithmId.count + bitString.count)
        content.append(contentsOf: algorithmId)
        content.append(bitString)

        var spki = Data(capacity: 4 + content.count)
        spki.append(0x30) // SEQUENCE
        spki.append(derLength(content.count))
        spki.append(content)
        return spki
    }

    private static func derLength(_ length: Int) -> Data {
        if length < 0x80 {
            return Data([UInt8(length)])
        }
        var bytes: [UInt8] = []
        var remaining = length
        while remaining > 0 {
            bytes.insert(UInt8(remaining & 0xFF), at: 0)
            remaining >>= 8
        }
        return Data([0x80 | UInt8(bytes.count)] + bytes)
    }
}
