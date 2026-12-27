import Foundation

/// Protocol constants pinned by tests/fixtures/lan-sync-contract.json.
enum SyncProtocol {
    static let version = 1
    static let serviceType = "_openfy._tcp"
    static let preferredPort = 37421
    static let pairPath = "/api/sync/v1/pair"
    static let exchangePath = "/api/sync/v1/exchange"
    static let eventsPath = "/api/sync/v1/events"
    static let maxSessionsPerExchange = 100
    static let maxOperationsPerExchange = 100
}

/// Short pairing code formatting and validation (8 chars, Crockford-like alphabet without 0/1/I/L/O).
enum PairingCode {
    static let alphabet = "23456789ABCDEFGHJKMNPQRSTUVWXYZ"
    static let length = 8

    private static let alphabetBytes: Set<UInt8> = Set(alphabet.utf8)

    static func normalize(_ input: String) -> String {
        var result = String()
        result.reserveCapacity(length)
        for scalar in input.unicodeScalars {
            if CharacterSet.whitespacesAndNewlines.contains(scalar) || scalar == "-" {
                continue
            }
            result.unicodeScalars.append(scalar)
        }
        return result.uppercased()
    }

    static func isValid(_ input: String) -> Bool {
        let normalized = normalize(input)
        guard normalized.utf8.count == length else { return false }
        return normalized.utf8.allSatisfy { alphabetBytes.contains($0) }
    }

    static func format(_ input: String) -> String {
        let normalized = normalize(input)
        guard normalized.count == length else { return normalized }
        let split = normalized.index(normalized.startIndex, offsetBy: 4)
        return "\(normalized[..<split])-\(normalized[split...])"
    }
}

/// Strict validators matching PairingPayload.kt and shared/utils/lan-sync.ts.
enum LanSyncValidation {
    private static let hexBytes: Set<UInt8> = Set("0123456789abcdefABCDEF".utf8)
    private static let base64Bytes: Set<UInt8> = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/".utf8)
    private static let base64PadQuartetBytes: Set<UInt8> = Set("AEIMQUYcgkosw048".utf8)

    static func isValidIPv4(_ ip: String) -> Bool {
        let parts = ip.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        for part in parts {
            guard !part.isEmpty, part.utf8.count <= 3 else { return false }
            guard part.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }) else { return false }
            guard let value = Int(part), (0...255).contains(value), String(value) == part else {
                return false
            }
        }
        return true
    }

    static func isValidPort(_ port: Int) -> Bool {
        (1...65535).contains(port)
    }

    static func isValidUuid(_ id: String) -> Bool {
        let bytes = Array(id.utf8)
        guard bytes.count == 36 else { return false }
        for (index, byte) in bytes.enumerated() {
            if index == 8 || index == 13 || index == 18 || index == 23 {
                if byte != 45 { return false } // '-'
            } else if !hexBytes.contains(byte) {
                return false
            }
        }
        return true
    }

    static func isValidSpkiPin(_ pin: String) -> Bool {
        let bytes = Array(pin.utf8)
        guard bytes.count == 44 else { return false }
        for index in 0..<42 {
            if !base64Bytes.contains(bytes[index]) { return false }
        }
        guard base64PadQuartetBytes.contains(bytes[42]) else { return false }
        return bytes[43] == 61 // '='
    }
}

/// Parsed QR payload `{"v":1,"id":uuid,"name","ips":[IPv4],"port","pin","code"}`.
struct PairingPayload: Equatable, Hashable, Sendable {
    let v: Int
    let id: String
    let name: String
    let ips: [String]
    let port: Int
    let pin: String
    let code: String

    static func parse(_ text: String) -> PairingPayload? {
        guard let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data, options: []),
              let root = object as? [String: Any]
        else {
            return nil
        }

        guard let version = strictInt(root["v"]), version == SyncProtocol.version else { return nil }
        guard let id = root["id"] as? String, LanSyncValidation.isValidUuid(id) else { return nil }
        guard let name = root["name"] as? String else { return nil }

        guard let rawIps = root["ips"] as? [Any], !rawIps.isEmpty else { return nil }
        var ips: [String] = []
        ips.reserveCapacity(rawIps.count)
        for element in rawIps {
            guard let ip = element as? String, LanSyncValidation.isValidIPv4(ip) else { return nil }
            ips.append(ip)
        }

        guard let port = strictInt(root["port"]), LanSyncValidation.isValidPort(port) else { return nil }
        guard let pin = root["pin"] as? String, LanSyncValidation.isValidSpkiPin(pin) else { return nil }
        guard let rawCode = root["code"] as? String, PairingCode.isValid(rawCode) else { return nil }

        return PairingPayload(
            v: version,
            id: id,
            name: name,
            ips: ips,
            port: port,
            pin: pin,
            code: PairingCode.normalize(rawCode)
        )
    }

    private static func strictInt(_ raw: Any?) -> Int? {
        guard let number = raw as? NSNumber else { return nil }
        // Reject JSON booleans bridged to NSNumber.
        if CFGetTypeID(number) == CFBooleanGetTypeID() { return nil }
        let doubleValue = number.doubleValue
        guard doubleValue.isFinite, doubleValue.rounded(.towardZero) == doubleValue else { return nil }
        guard doubleValue >= Double(Int.min), doubleValue <= Double(Int.max) else { return nil }
        return Int(doubleValue)
    }
}

/// Parsed manual LAN address `IPv4[:port]` (default port 37421).
struct ManualSyncAddress: Equatable, Hashable, Sendable {
    let host: String
    let port: Int

    static func parse(_ input: String) -> ManualSyncAddress? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let parts = trimmed.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 1 || parts.count == 2 else { return nil }

        let host = String(parts[0])
        guard LanSyncValidation.isValidIPv4(host) else { return nil }

        let port: Int
        if parts.count == 1 {
            port = SyncProtocol.preferredPort
        } else {
            let portPart = parts[1]
            guard !portPart.isEmpty, portPart.utf8.count <= 5,
                  portPart.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }),
                  let parsedPort = Int(portPart),
                  LanSyncValidation.isValidPort(parsedPort)
            else {
                return nil
            }
            port = parsedPort
        }

        return ManualSyncAddress(host: host, port: port)
    }
}

/// Sync preferences exchanged between phone and PC (last write wins by preferencesUpdatedAt).
struct SyncPreferences: Codable, Equatable, Hashable, Sendable {
    var syncLibrary: Bool
    var syncTelemetry: Bool
    var telemetryConfirmedAt: Int64
    var preferencesUpdatedAt: Int64

    init(
        syncLibrary: Bool = true,
        syncTelemetry: Bool = false,
        telemetryConfirmedAt: Int64 = 0,
        preferencesUpdatedAt: Int64 = 0
    ) {
        self.syncLibrary = syncLibrary
        self.syncTelemetry = syncTelemetry
        self.telemetryConfirmedAt = telemetryConfirmedAt
        self.preferencesUpdatedAt = preferencesUpdatedAt
    }

    static func merge(stored: SyncPreferences, incoming: SyncPreferences) -> SyncPreferences {
        incoming.preferencesUpdatedAt > stored.preferencesUpdatedAt ? incoming : stored
    }

    /// Monotonic client-side preference timestamp even if the wall clock stepped backward.
    static func nextTimestamp(now: Int64, storedPreferencesUpdatedAt: Int64) -> Int64 {
        max(now, storedPreferencesUpdatedAt + 1)
    }
}
