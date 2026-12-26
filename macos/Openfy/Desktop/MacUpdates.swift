import Foundation
import AppKit
import CryptoKit
import Observation

struct MacRelease: Codable, Equatable, Sendable {
    let version: String
    let buildVersion: String
    let bundleIdentifier: String
    let channel: UpdateChannel
    let minOSVersion: String
    let size: Int
    let sha256: String
    let downloadURL: URL

    static let image = "Openfy-macos.dmg"
    static let manifest = "openfy-macos-update.json"
    var tag: String { "v\(version)-build.\(buildVersion)" }

    func valid(for installed: UpdateChannel.Installed, os: OperatingSystemVersion) -> Bool {
        guard channel == .beta, installed.channel == .beta, bundleIdentifier == "app.openfy.macos",
              UpdateChannel.offers(installed: installed, candidate: .init(tag: tag, draft: false, prerelease: true)),
              downloadURL.absoluteString == IOSRelease.asset(Self.image, tag: tag).absoluteString,
              (1...512_000_000).contains(size), sha256.wholeMatch(of: #/[0-9a-f]{64}/#) != nil,
              minOSVersion.wholeMatch(of: #/[0-9]{1,3}(\.[0-9]{1,3}){0,2}/#) != nil else { return false }
        let components = minOSVersion.split(separator: ".").compactMap { Int($0) } + [0, 0]
        return ![os.majorVersion, os.minorVersion, os.patchVersion].lexicographicallyPrecedes(components.prefix(3))
    }

    func verify(_ file: URL) throws {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        guard size > 0, try handle.seekToEnd() == UInt64(size) else { throw UpdateFailure.invalid }
        try handle.seek(toOffset: 0)
        var hash = SHA256()
        while let chunk = try handle.read(upToCount: 1_048_576), !chunk.isEmpty {
            try Task.checkCancellation()
            hash.update(data: chunk)
        }
        guard MacFeed.hex(hash.finalize()) == sha256 else { throw UpdateFailure.invalid }
    }
}

private final class MacRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard let url = request.url, MacFeed.allowed(url) else { completionHandler(nil); return }
        var next = request
        next.setValue(task.originalRequest?.value(forHTTPHeaderField: "Range"), forHTTPHeaderField: "Range")
        completionHandler(next)
    }
}

enum MacFeed {
    static func allowed(_ url: URL) -> Bool {
        GitHubUpdates.allowed(url) && url.host != "api.github.com" && url.fragment == nil
    }

    static func hex(_ digest: SHA256.Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 300
        config.httpShouldSetCookies = false
        config.httpAdditionalHeaders = ["User-Agent": "Openfy-macOS"]
        return URLSession(configuration: config, delegate: MacRedirects(), delegateQueue: nil)
    }

    static func latest() async throws -> MacRelease? {
        let client = session()
        defer { client.invalidateAndCancel() }
        return try await latest(installed: UpdateChannel.current, os: ProcessInfo.processInfo.operatingSystemVersion) { url, limit in
            // Only discovery uses the fixed GitHub API endpoint. Assets and redirects never accept API URLs.
            guard allowed(url) || (GitHubUpdates.allowed(url) && url.host == "api.github.com"
                && url.path == "/repos/\(IOSRelease.repository)/releases") else { throw UpdateFailure.invalid }
            let (file, response) = try await client.download(from: url)
            defer { try? FileManager.default.removeItem(at: file) }
            try GitHubUpdates.validate(response)
            guard let count = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                  (1...limit).contains(count) else { throw UpdateFailure.invalid }
            return try Data(contentsOf: file)
        }
    }

    static func latest(installed: UpdateChannel.Installed, os: OperatingSystemVersion,
                       read: (URL, Int) async throws -> Data) async throws -> MacRelease? {
        guard installed.channel == .beta else { return nil }
        var best: MacRelease?
        var invalid = false
        for page in 1...3 {
            try Task.checkCancellation()
            guard let url = URL(string: "https://api.github.com/repos/\(IOSRelease.repository)/releases?per_page=30&page=\(page)")
            else { throw UpdateFailure.invalid }
            let raw = try await read(url, 4_194_304)
            let releases = try JSONDecoder().decode([GitHubUpdates.Release].self, from: raw)
            for release in releases.prefix(30) {
                let tag = release.tag_name
                guard release.prerelease,
                      UpdateChannel.offers(installed: installed, candidate: .init(tag: tag, draft: release.draft, prerelease: true)),
                      release.assets.contains(where: { $0.name == MacRelease.image }) else { continue }
                if let best, tag.compare(best.tag, options: .numeric) != .orderedDescending { continue }
                try Task.checkCancellation()
                guard let dmg = release.asset(MacRelease.image), let manifest = release.asset(MacRelease.manifest),
                      manifest.size <= 65_536 else { invalid = true; continue }
                let data = try await read(IOSRelease.asset(MacRelease.manifest, tag: tag), manifest.size)
                guard data.count == manifest.size,
                      manifest.digest == nil || manifest.digest == "sha256:" + hex(SHA256.hash(data: data)),
                      let entry = try? JSONDecoder().decode(MacRelease.self, from: data),
                      entry.tag == tag, entry.size == dmg.size,
                      dmg.digest == nil || dmg.digest == "sha256:" + entry.sha256 else { invalid = true; continue }
                if entry.valid(for: installed, os: os) { best = entry }
                else if !entry.valid(for: installed, os: .init(majorVersion: 999, minorVersion: 999, patchVersion: 999)) {
                    invalid = true
                }
            }
            if releases.count < 30 { break }
        }
        if best == nil && invalid { throw UpdateFailure.invalid }
        return best
    }

    static func expectedBytes(status: Int, range: String?, offset: UInt64, end: UInt64, size: UInt64) throws -> UInt64 {
        guard offset <= end, end < size else { throw UpdateFailure.invalid }
        switch status {
        case 200: return size
        case 206:
            guard range == "bytes \(offset)-\(end)/\(size)" else { throw UpdateFailure.invalid }
            return end - offset + 1
        case 416: throw UpdateFailure.invalid
        default: throw UpdateFailure.unavailable
        }
    }

    static func download(_ release: MacRelease, progress: @Sendable (Double) async -> Void) async throws -> URL {
        guard release.valid(for: UpdateChannel.current, os: ProcessInfo.processInfo.operatingSystemVersion),
              allowed(release.downloadURL) else { throw UpdateFailure.invalid }
        let fm = FileManager.default
        let root = try fm.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("app.openfy.macos/Updates", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let part = root.appendingPathComponent(release.sha256 + ".part")
        for old in try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            where old.pathExtension == "part" && old != part { try? fm.removeItem(at: old) }
        let fd = Darwin.open(part.path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw CocoaError(.fileWriteUnknown) }
        let output = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? output.close() }
        var offset = try output.seekToEnd()
        let size = UInt64(release.size)
        let client = session()
        defer { client.invalidateAndCancel() }
        do {
            while offset < size {
                try Task.checkCancellation()
                let end = min(offset + 8_388_608, size) - 1
                var request = URLRequest(url: release.downloadURL)
                request.setValue("bytes=\(offset)-\(end)", forHTTPHeaderField: "Range")
                let (temp, response) = try await client.download(for: request)
                defer { try? fm.removeItem(at: temp) }
                guard let http = response as? HTTPURLResponse, let final = http.url, allowed(final) else { throw UpdateFailure.invalid }
                let expected = try expectedBytes(status: http.statusCode, range: http.value(forHTTPHeaderField: "Content-Range"),
                                                 offset: offset, end: end, size: size)
                let input = try FileHandle(forReadingFrom: temp)
                defer { try? input.close() }
                guard try input.seekToEnd() == expected else { throw UpdateFailure.invalid }
                if http.statusCode == 200 {
                    try output.truncate(atOffset: 0)
                    try output.seek(toOffset: 0)
                    offset = 0
                }
                try input.seek(toOffset: 0)
                while let chunk = try input.read(upToCount: 1_048_576), !chunk.isEmpty {
                    try Task.checkCancellation()
                    try output.write(contentsOf: chunk)
                }
                let written = try output.offset()
                guard written == offset + expected else { throw UpdateFailure.invalid }
                offset = written
                await progress(Double(offset) / Double(size))
            }
            try output.synchronize()
            try release.verify(part)
        } catch UpdateFailure.invalid {
            try? fm.removeItem(at: part)
            throw UpdateFailure.invalid
        } catch let failure as CocoaError where failure.code == .fileWriteOutOfSpace {
            try? fm.removeItem(at: part)
            throw failure
        }
        try Task.checkCancellation()
        let folder = try fm.url(for: .downloadsDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        var target = folder.appendingPathComponent(MacRelease.image)
        if fm.fileExists(atPath: target.path) {
            target = folder.appendingPathComponent("Openfy-macos-\(release.tag)-\(UUID().uuidString).dmg")
        }
        try Task.checkCancellation()
        try fm.moveItem(at: part, to: target)
        return target
    }
}

@MainActor @Observable
final class MacUpdates {
    static let shared = MacUpdates()
    static let automaticKey = "openfy.updates.automatic"
    private let checkedKey = "openfy.updates.checked.mac.beta"
    private let attemptKey = "openfy.updates.attempt.mac.beta"
    private let cacheKey = "openfy.updates.latest.mac.beta"
    let installed = UpdateChannel.current
    private(set) var release: MacRelease?
    private(set) var checked: Date?
    private(set) var checking = false
    private(set) var progress: Double?
    private(set) var error: String?
    @ObservationIgnored private var schedule: Task<Void, Never>?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var changes: NSObjectProtocol?
    @ObservationIgnored private var defaults = UserDefaults.standard
    @ObservationIgnored private var enabled = true
    @ObservationIgnored private var generation = UUID()

    func start(services: MacServices) {
        guard changes == nil, !ScreenshotFixtures.active, NSClassFromString("XCTestCase") == nil else { return }
        defaults = services.services.preferencesDefaults
        checked = defaults.object(forKey: checkedKey) as? Date
        if let data = defaults.data(forKey: cacheKey), data.count <= 65_536,
           let saved = try? JSONDecoder().decode(MacRelease.self, from: data),
           saved.valid(for: installed, os: ProcessInfo.processInfo.operatingSystemVersion) { release = saved }
        enabled = defaults.object(forKey: Self.automaticKey) as? Bool ?? true
        changes = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: defaults,
                                                         queue: .main) { [weak self, weak services] _ in
            Task { @MainActor in
                guard let self, let services, self.changes != nil else { return }
                let value = self.defaults.object(forKey: Self.automaticKey) as? Bool ?? true
                guard self.enabled != value else { return }
                self.enabled = value
                self.plan(services)
            }
        }
        plan(services)
    }

    static func delay(now: Date, checked: Date?, attempted: Date?) -> TimeInterval {
        func remaining(_ date: Date?, _ interval: TimeInterval) -> TimeInterval {
            guard let date, date <= now else { return 0 }
            return max(0, interval - now.timeIntervalSince(date))
        }
        return max(remaining(checked, 86400), remaining(attempted, 3600))
    }

    private func plan(_ services: MacServices) {
        schedule?.cancel()
        schedule = nil
        guard enabled else { return }
        schedule = Task { [weak self, weak services] in
            var delay: TimeInterval = 5
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                guard let self, let services, self.enabled, !Task.isCancelled else { return }
                delay = Self.delay(now: Date(), checked: self.checked, attempted: self.defaults.object(forKey: self.attemptKey) as? Date)
                if delay > 0 { continue }
                if services.local.state.status == .loading || services.intent.state.status == .loading || self.work != nil { delay = 30; continue }
                self.check()
                delay = 3600
            }
        }
    }

    func check() {
        guard work == nil, !ScreenshotFixtures.active else { return }
        let token = generation
        checking = true
        error = nil
        defaults.set(Date(), forKey: attemptKey)
        work = Task { [weak self] in
            defer { if self?.generation == token { self?.checking = false; self?.work = nil } }
            do {
                let result = try await MacFeed.latest()
                guard let self, self.generation == token, !Task.isCancelled else { return }
                self.release = result
                self.checked = Date()
                self.defaults.set(self.checked, forKey: self.checkedKey)
                self.defaults.set(result.flatMap { try? JSONEncoder().encode($0) }, forKey: self.cacheKey)
            } catch {
                guard let self, self.generation == token, !Task.isCancelled else { return }
                switch error {
                case UpdateFailure.invalid: self.error = "No se pudo verificar la actualización."
                case UpdateFailure.throttled: self.error = "GitHub ha limitado las consultas. Inténtalo más tarde."
                default: self.error = "No se pudo consultar GitHub. Revisa tu conexión."
                }
            }
        }
    }

    func download() {
        guard let release, work == nil else { return }
        let token = generation
        progress = 0
        error = nil
        work = Task { [weak self] in
            defer { if self?.generation == token { self?.progress = nil; self?.work = nil } }
            do {
                let file = try await MacFeed.download(release) { [weak self] value in
                    await self?.report(value, token: token)
                }
                guard let self, token == self.generation, !Task.isCancelled else { return }
                if !NSWorkspace.shared.open(file) { self.error = "Abre el DMG verificado en Descargas." }
            } catch {
                guard let self, token == self.generation, !Task.isCancelled else { return }
                self.error = "No se pudo descargar o verificar el DMG. Vuelve a intentarlo."
            }
        }
    }

    private func report(_ value: Double, token: UUID) {
        if token == generation { progress = value }
    }

    func pause() {
        if progress != nil { work?.cancel() }
    }

    func stop() {
        generation = UUID()
        if let changes { NotificationCenter.default.removeObserver(changes); self.changes = nil }
        schedule?.cancel()
        schedule = nil
        work?.cancel()
        work = nil
        checking = false
        progress = nil
    }
}
