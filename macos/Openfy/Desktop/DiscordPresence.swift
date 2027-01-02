import AVFoundation
import Foundation
import Observation
import Darwin

struct DiscordActivity: Equatable {
    let details: String
    let state: String
    let image: String
    let largeText: String
    let start: Date?
    let end: Date?

    static func text(_ raw: String) -> String {
        let value = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard value.utf16.count > 128 else { return value }
        var result = ""
        for character in value {
            if result.utf16.count + String(character).utf16.count > 127 { break }
            result.append(character)
        }
        return result + "…"
    }

    static func artwork(_ raw: String?) -> String? {
        guard let raw, raw.utf16.count <= 256, let url = URL(string: raw), url.scheme?.lowercased() == "https",
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              let host = url.host?.lowercased(), host.contains("."), !host.hasSuffix("."),
              host.wholeMatch(of: #/[a-z0-9.-]+/#) != nil, inet_addr(host) == INADDR_NONE,
              host.contains(where: \.isLetter),
              ![".local", ".lan", ".localhost"].contains(where: { host.hasSuffix($0) }),
              url.absoluteString.utf16.count <= 256 else { return nil }
        return url.absoluteString
    }
}

struct DiscordSample: Equatable, Sendable {
    enum Status: Sendable { case idle, loading, playing, buffering, paused, failed, ended }
    var generation: UInt64
    var sequence: UInt64
    var track: Track?
    var status: Status
    var position: Double
    var duration: Double
    var captured: Date
    var saved: SongRecord? = nil
    var paused = "En pausa"
    var waiting = "Cargando…"
    var untitled = "Canción sin título"

    func activity(at now: Date, logo: Bool = false) -> DiscordActivity? {
        guard let track, [.playing, .buffering, .paused].contains(status) else { return nil }
        let stalled = status == .buffering && now.timeIntervalSince(captured) >= 2
        let prefix = status == .paused ? paused : stalled ? waiting : ""
        let album = DiscordActivity.text(track.album ?? "")
        let description = [prefix, track.artistLine, track.album ?? ""].filter {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }.joined(separator: " · ")
        let title = DiscordActivity.text(track.title)
        var start: Date?
        if prefix.isEmpty, duration > 0, duration < 31536000, position.isFinite {
            start = captured.addingTimeInterval(-max(0, min(position, duration)))
        }
        var image: String?
        if !logo && track.source == "youtube" {
            image = DiscordActivity.artwork(track.artwork)
            if image == nil, let saved { image = DiscordActivity.artwork(LibraryRepository.youtubeSong(from: saved)?.artwork) }
        }
        return DiscordActivity(details: title.isEmpty ? untitled : title, state: DiscordActivity.text(description),
                               image: image ?? "openfy", largeText: album.isEmpty ? "Openfy" : album,
                               start: start, end: start?.addingTimeInterval(duration))
    }
}

final class DiscordSession {
    let make: () -> any DiscordTransport
    private var socket: (any DiscordTransport)?
    private var latest: DiscordSample?
    private var cached: DiscordActivity?
    private var refresh = Date.distantFuture
    private var sent: DiscordActivity?
    private var logo = false
    private var heard: String?
    private var enabled = false
    private var due = Date.distantPast
    private var retry = Date.distantPast
    private(set) var closed = false

    init(make: @escaping () -> any DiscordTransport = { DiscordSocket() }) { self.make = make }

    func update(_ sample: DiscordSample, enabled active: Bool, now: Date) {
        guard !closed else { return }
        if let latest, (sample.generation, sample.sequence) < (latest.generation, latest.sequence) { return }
        if sample.track?.id != latest?.track?.id || sample.track?.artwork != latest?.track?.artwork { logo = false }
        if sample.track?.id != heard || sample.status == .idle { heard = nil }
        if sample.status == .playing { heard = sample.track?.id }
        if latest != sample {
            latest = sample
            cached = active ? sample.activity(at: now, logo: logo) : nil
            refresh = sample.status == .buffering ? sample.captured.addingTimeInterval(2) : .distantFuture
            due = cached == nil ? now : now.addingTimeInterval(0.25)
        }
        if enabled != active {
            enabled = active
            cached = active ? sample.activity(at: now, logo: logo) : nil
            due = now
            retry = .distantPast
        }
    }

    func tick(_ now: Date, superseded: () -> Bool = { false }) {
        guard !closed, enabled else { disconnect(); return }
        guard now >= retry else { return }
        do {
            if now >= refresh {
                cached = latest?.activity(at: now, logo: logo)
                refresh = .distantFuture
            }
            let value = heard == nil ? nil : cached
            if socket == nil {
                guard value != nil else { return }
                let next = make()
                socket = next
                try next.connect()
                due = now
            }
            guard let socket, !superseded() else { return }
            if (now >= due || sent == nil) && value != sent { try socket.publish(value); sent = value }
            var fd = pollfd(fd: socket.descriptor, events: Int16(POLLIN), revents: 0)
            if socket.descriptor < 0 || poll(&fd, 1, 0) > 0 { try socket.receive() }
        } catch DiscordError.rejected where sent?.image != "openfy" && sent != nil {
            guard !superseded() else { return }
            logo = true
            due = now
            do {
                let fallback = heard == nil ? nil : latest?.activity(at: now, logo: true)
                cached = fallback
                try socket?.publish(fallback)
                sent = fallback
            } catch { failed(now) }
        } catch { failed(now) }
    }

    func deadline(_ now: Date) -> Date {
        guard enabled else { return .distantFuture }
        if retry > now { return retry }
        var next = socket == nil ? Date.distantFuture : now.addingTimeInterval(2)
        if due > now { next = min(next, due) }
        if let latest, latest.status == .buffering {
            let grace = latest.captured.addingTimeInterval(2)
            if grace > now { next = min(next, grace) }
        }
        return next
    }

    private func failed(_ now: Date) { disconnect(); retry = now.addingTimeInterval(15) }
    private func disconnect() {
        if sent != nil { try? socket?.publish(nil) }
        socket?.close()
        socket = nil
        sent = nil
    }
    func close() { closed = true; disconnect() }
}

/// One mailbox and a dedicated thread. Never do IPC or wait for the worker from the audio path.
private final class DiscordWorker: @unchecked Sendable {
    private let condition = NSCondition()
    private var pending: (DiscordSample, Bool)?
    private var stopped = false

    func start() {
        let thread = Thread { [self] in
            let session = DiscordSession()
            defer { session.close() }
            while true {
                condition.lock()
                if stopped { condition.unlock(); return }
                let input = pending
                pending = nil
                condition.unlock()
                autoreleasepool {
                    if let input { session.update(input.0, enabled: input.1, now: Date()) }
                    session.tick(Date()) {
                        condition.lock()
                        defer { condition.unlock() }
                        return stopped || pending != nil
                    }
                }
                condition.lock()
                if !stopped && pending == nil {
                    let deadline = session.deadline(Date())
                    if deadline == .distantFuture { condition.wait() }
                    else { _ = condition.wait(until: deadline) }
                }
                condition.unlock()
            }
        }
        thread.name = "Openfy.Discord"
        thread.qualityOfService = .utility
        thread.start()
    }

    func submit(_ sample: DiscordSample, enabled: Bool) {
        condition.lock()
        if !stopped { pending = (sample, enabled); condition.signal() }
        condition.unlock()
    }

    func close() {
        condition.lock()
        stopped = true
        pending = nil
        condition.signal()
        condition.unlock()
    }
}

// Changing the tracked lifetime consumes the outstanding one-shot observation even if playback stays idle.
@MainActor @Observable private final class PresenceLifetime {
    var generation: UInt64 = 0
}

@MainActor
final class DiscordPresence {
    static let shared = DiscordPresence()
    private var worker: DiscordWorker?
    private weak var mac: MacServices?
    private var observers: [NSObjectProtocol] = []
    private var observation: NSKeyValueObservation?
    private weak var deck: AVPlayer?
    private var sequence: UInt64 = 0
    private let lifetime = PresenceLifetime()
    private var enabled = true
    private var last: DiscordSample?
    private var selection = SocialSelection()
    private var lease: Task<Void, Never>?

    func start(services: MacServices) {
        guard worker == nil, !ScreenshotFixtures.active, NSClassFromString("XCTestCase") == nil else { return }
        mac = services
        let worker = DiscordWorker()
        self.worker = worker
        worker.start()
        let defaults = services.services.preferencesDefaults
        enabled = defaults.object(forKey: MacPreferenceKeys.discord) as? Bool ?? true
        observers.append(NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification,
                                                                 object: defaults, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, let mac = self.mac else { return }
                let value = mac.services.preferencesDefaults.object(forKey: MacPreferenceKeys.discord) as? Bool ?? true
                if self.enabled != value { self.enabled = value; self.capture() }
            }
        })
        observers.append(NotificationCenter.default.addObserver(forName: AVPlayerItem.timeJumpedNotification,
                                                                 object: nil, queue: .main) { [weak self] note in
            let item = note.object as? AVPlayerItem
            Task { @MainActor in
                if let item, item === self?.deck?.currentItem { self?.capture() }
            }
        })
        observe()
    }

    private func observe() {
        guard let mac else { return }
        let epoch = lifetime.generation
        withObservationTracking {
            _ = lifetime.generation
            _ = mac.local.state
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.lifetime.generation == epoch else { return }
                self.observe()
            }
        }
        let active = mac.services.playback.activeDeck
        if active !== deck {
            observation?.invalidate()
            deck = active
            observation = active.observe(\.timeControlStatus, options: [.new]) { [weak self] _, _ in
                Task { @MainActor in self?.capture() }
            }
        }
        capture()
    }

    private func capture() {
        guard let mac, let worker else { return }
        let player = mac.services.playback
        let track = player.current
        let status: DiscordSample.Status
        switch player.status {
        case .idle: status = .idle
        case .loading: status = .loading
        case .failed: status = .failed
        case .paused: status = .paused
        case .playing:
            if player.activeDeck.timeControlStatus == .playing { status = .playing }
            else { status = .buffering }
        }
        sequence &+= 1
        let now = Date()
        let waiting = status == .buffering && last?.status == .buffering && last?.track?.id == track?.id
        var sample = DiscordSample(generation: lifetime.generation, sequence: sequence, track: track, status: status,
                                   position: player.songPosition, duration: player.duration,
                                   captured: waiting ? last?.captured ?? now : now)
        if let track, track.source == "youtube" { sample.saved = mac.services.library.songsById[track.id] }
        sample.paused = DesktopText.localized("En pausa")
        sample.waiting = DesktopText.localized("Cargando…")
        sample.untitled = DesktopText.localized("Canción sin título")
        last = sample
        let index = player.index
        selection.select(track?.songId, entry: player.queueEntryKeys.indices.contains(index) ? player.queueEntryKeys[index] : "")
        let social = mac.social.status
        let allowed = SocialSelection.discordAllowed(preference: enabled, status: social, now: now.timeIntervalSince1970 * 1000,
                                                     source: track?.source)
        worker.submit(sample, enabled: allowed && !selection.withheld)
        expire(social, now: now)
    }

    /// A private session hides what plays at once, and the song stays hidden when the session ends.
    func privacyChanged() {
        guard let mac else { return }
        selection.privacy(mac.social.status.signed && mac.social.status.hidden, epoch: mac.social.status.epoch)
        capture()
    }

    /// The permission to share lasts about a minute. If nobody renews it, the activity leaves Discord.
    private func expire(_ status: SocialStatus, now: Date) {
        lease?.cancel()
        lease = nil
        let left = status.expires / 1000 - now.timeIntervalSince1970
        guard enabled, status.signed, !status.hidden, status.enabled, left > 0 else { return }
        lease = Task { [weak self] in
            try? await Task.sleep(for: .seconds(min(left, 65) + 0.1))
            guard !Task.isCancelled else { return }
            self?.capture()
        }
    }

    func stop() {
        lifetime.generation &+= 1
        lease?.cancel()
        lease = nil
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers.removeAll()
        observation?.invalidate()
        observation = nil
        worker?.close()
        worker = nil
        deck = nil
        mac = nil
        last = nil
    }
}
