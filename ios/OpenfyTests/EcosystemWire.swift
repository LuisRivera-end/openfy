import Foundation
import XCTest

/// The Mac app and the iPhone simulator, each inside its own test, linked through the real network of one machine.
/// The phone test directs; the Mac test obeys orders left as files in a shared folder. Only CI sets the variable
/// (job «Mac y simulador» of macos.yml), so both tests are skipped everywhere else.
enum EcosystemWire {
    struct Order: Codable {
        let name: String
        var value: String?
    }

    struct Reply: Codable {
        var error: String?
        /// Something that this run could not check. It goes to the report.
        var note: String?
        var mac = MacState()
    }

    struct MacState: Codable {
        var code: String?
        var host: String?
        var port: Int?
        var serviceId: String?
        var devices = 0
        var online = false
        var favorites: [String] = []
        /// Name of each playlist and how many songs it has.
        var playlists: [String: Int] = [:]
        /// Songs whose file is on the Mac.
        var files: [String] = []
        var style = ""
        var firstBand = 0.0
        var status = ""
        var title: String?
        var position = 0.0
        var queue = 0
        var volume: Float?
        /// What the Mac knows about the phone.
        var remoteStatus: String?
        var remoteTitle: String?
        var failure: String?
    }

    static func folder() throws -> URL {
        guard let path = ProcessInfo.processInfo.environment["OPENFY_ECOSYSTEM"], !path.isEmpty else {
            throw XCTSkip("Solo se ejecuta con la Mac y el simulador a la vez")
        }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    static func write(_ value: some Encodable, to url: URL) throws {
        try JSONEncoder().encode(value).write(to: url, options: .atomic)
    }

    static func read<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    struct Timeout: LocalizedError {
        let what: String
        var errorDescription: String? { "No ocurrió a tiempo: \(what)" }
    }

    @MainActor
    static func wait(_ what: String, seconds: Int = 20, _ condition: () async throws -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(seconds))
        while ContinuousClock.now < deadline {
            if try await condition() { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw Timeout(what: what)
    }
}
