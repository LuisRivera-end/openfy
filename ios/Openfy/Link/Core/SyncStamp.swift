import Foundation
import CryptoKit

enum SyncOrder: String, Codable, Sendable { case newer, older, equal, concurrent }

struct SyncStamp: Codable, Hashable, Sendable {
    var clock: [String: Int64]
    var editedAt: Int64
    var by: String

    var valid: Bool {
        (1...32).contains(clock.count) && clock[by] != nil && (0...8_640_000_000_000_000).contains(editedAt)
            && clock.allSatisfy { key, count in
                key.range(of: "^[A-Za-z0-9_-]{1,64}$", options: .regularExpression) != nil
                    && (1...9_007_199_254_740_991).contains(count)
            }
    }

    func compare(_ other: SyncStamp) -> SyncOrder {
        var greater = false, less = false
        for key in Set(clock.keys).union(other.clock.keys) {
            let a = clock[key] ?? 0, b = other.clock[key] ?? 0
            greater = greater || a > b
            less = less || a < b
        }
        if greater { return less ? .concurrent : .newer }
        return less ? .older : .equal
    }

    func wins(_ other: SyncStamp) -> Bool {
        editedAt > other.editedAt || (editedAt == other.editedAt && by > other.by)
    }

    func merged(_ other: SyncStamp) -> SyncStamp { merged(other, revoked: []) }

    func merged(_ other: SyncStamp, revoked: Set<String>) -> SyncStamp {
        var winner = wins(other) ? self : other
        winner.clock = clock.merging(other.clock, uniquingKeysWith: max)
        if winner.clock.count > 32 {
            let author = winner.by
            func rank(_ key: String) -> Int { key == author ? 0 : revoked.contains(key) ? 2 : 1 }
            let keys = winner.clock.keys.sorted { (rank($0), $0) < (rank($1), $1) }
            for key in keys.dropFirst(32) { winner.clock.removeValue(forKey: key) }
        }
        return winner
    }

    func advanced(by id: String, now: Int64, revoked: Set<String>) throws -> SyncStamp {
        var next = SyncStamp(clock: clock, editedAt: now, by: id)
        guard (clock[id] ?? 0) < 9_007_199_254_740_991 else { throw SyncHubError.invalidRequest }
        next.clock[id, default: 0] += 1
        return next.merged(next, revoked: revoked)
    }

    func conflictID(entity: String, other: SyncStamp) throws -> String {
        guard var namespace = UUID(uuidString: entity)?.uuid else { throw SyncHubError.invalidRequest }
        var input = withUnsafeBytes(of: &namespace) { Data($0) }
        let name = [self, other].map { stamp in
            stamp.clock.keys.sorted().map { "\($0)=\(stamp.clock[$0] ?? 0)" }.joined(separator: ",")
        }.sorted().joined(separator: "|")
        input.append(contentsOf: name.utf8)
        var bytes = Array(Insecure.SHA1.hash(data: input).prefix(16))
        bytes[6] = (bytes[6] & 0x0f) | 0x50
        bytes[8] = (bytes[8] & 0x3f) | 0x80
        return NSUUID(uuidBytes: bytes).uuidString.lowercased()
    }
}
