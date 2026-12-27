import Foundation

/// Decides which releases a build is offered. Twin of `shared/utils/update-channel.ts`,
/// pinned by `tests/fixtures/update-channel-contract.json`.
enum UpdateChannel: String, Codable, Sendable {
    case stable, beta

    struct Installed: Codable, Equatable, Sendable {
        var version: String
        var build: Int64
        var channel: UpdateChannel
    }

    struct Candidate: Codable, Equatable, Sendable {
        var tag: String
        var draft: Bool
        var prerelease: Bool
    }

    static func offers(installed: Installed, candidate: Candidate) -> Bool {
        guard !candidate.draft, !candidate.prerelease || installed.channel == .beta,
              let match = candidate.tag.wholeMatch(of: #/v([0-9]{1,9})\.([0-9]{1,9})\.([0-9]{1,9})-build\.([0-9]{1,15})/#),
              let build = Int64(match.4) else { return false }
        let mine = installed.version.split(separator: ".").compactMap { Int64($0) }
        guard mine.count == 3 else { return false }
        let theirs = [match.1, match.2, match.3].compactMap { Int64($0) }
        return (mine + [installed.build]).lexicographicallyPrecedes(theirs + [build])
    }

    static var current: Installed {
        let info = Bundle.main.infoDictionary
        return Installed(version: info?["CFBundleShortVersionString"] as? String ?? "0.0.0",
                         build: Int64(info?["CFBundleVersion"] as? String ?? "") ?? 0,
                         channel: UpdateChannel(rawValue: info?["OpenfyChannel"] as? String ?? "") ?? .stable)
    }
}
