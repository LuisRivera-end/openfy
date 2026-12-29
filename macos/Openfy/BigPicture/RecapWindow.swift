import AppKit
import GRDB
import Observation
import SwiftUI

@MainActor
final class RecapWindow {
    private let host: PlaybackWindowHost
    init(host: PlaybackWindowHost) { self.host = host }
    private weak var services: MacServices?

    init(services: MacServices) {
        host = PlaybackWindowHost()
        self.services = services
    }

    func open(_ periodId: String) {
        guard let services = services?.services, !host.bringForward() else { return }
        let session = RecapPresentation()
        let content = playbackContent(services) {
            RecapRoot(periodId: periodId, services: services, session: session)
        }
        present(session, content: content)
    }

    func present(_ session: RecapPresentation, content: NSView) {
        guard !host.bringForward() else { return }
        session.dismiss = { [weak host] in host?.close() }
        host.present(title: "Openfy Recap", fullScreen: false, content: content,
                     handle: { [weak host] event in
            guard let host, event.type == .keyDown,
                  event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
                  let command = RecapPresentation.command(event.keyCode) else { return false }
            if command == .close && (host.inFullScreen || !session.ready) {
                if !event.isARepeat { host.escape() }
            } else if session.controller.handlesKeys(in: host.window) {
                // The shared director handles the slider, dialog, Tab order and shortcuts.
                return false
            } else if session.ready && !event.isARepeat {
                session.controller.sendCommand(command)
            }
            return true
        }, cleanup: { [weak host] in session.close(terminating: host?.terminating == true) })
        if let window = host.window { session.attach(window) }
    }

    func close() { host.close() }
}

@MainActor @Observable
final class RecapPresentation {
    let controller = RecapWebController()
    private(set) var ready = false
    /// The first card is on screen. Until then the page is blank, then lays itself out.
    private(set) var presented = false
    private(set) var closed = false
    private(set) var summary: RecapSummary?
    private(set) var failure: String?
    private(set) var slide = 0
    private(set) var total = 1
    @ObservationIgnored private var presenting: Task<Void, Never>?
    @ObservationIgnored private var paused = false
    @ObservationIgnored private var heldByWindow = false
    @ObservationIgnored private var exporter: RecapExporter?
    @ObservationIgnored private var audio: RecapAudioPlayer?
    @ObservationIgnored private var seenDefaults: UserDefaults?
    @ObservationIgnored var dismiss: () -> Void = {}
    static let insets = RecapSafeAreaInsets(top: 0, bottom: 0, left: 0, right: 0)

    static func held(visible: Bool, voiceOver: Bool, checking: Bool) -> Bool {
        !visible || voiceOver || checking
    }

    static func command(_ code: UInt16) -> RecapCommand? {
        switch code {
        case 123: return .prev
        case 124: return .next
        case 49: return .togglePause
        case 53: return .close
        default: return nil
        }
    }

    func attach(_ window: NSWindow) {
        let exporter = RecapExporter(controller: controller, window: window)
        self.exporter = exporter
        controller.onDestination = { [weak exporter] in exporter?.select($0) }
    }

    private nonisolated static func history(_ database: LibraryDatabase) throws -> RecapRepository.History {
        try database.writer.read { try RecapRepository.readHistory($0) }
    }

    private nonisolated static func read(_ id: String, database: LibraryDatabase) async throws -> RecapSummary? {
        let now = Date()
        guard let period = Recap.period(id), period.available(on: now) else { return nil }
        try Task.checkCancellation()
        let data = try history(database)
        try Task.checkCancellation()
        let result = Recap.build(data.sessions, period: period, metadata: data.metadata, now: now)
        return result.totals.qualifies ? result : nil
    }

    func load(_ id: String, services: AppServices) async {
        guard !closed, summary == nil else { return }
        failure = nil
        do {
            let result = try await Self.read(id, database: services.database)
            guard !Task.isCancelled, !closed else { return }
            guard let result else {
                failure = "Todavía no hay un resumen disponible para este período."
                return
            }
            let defaults = services.preferencesDefaults
            seenDefaults = defaults
            if !ScreenshotFixtures.active {
                audio = RecapAudioPlayer(library: services.library, downloads: services.downloads,
                                         initialMuted: defaults.bool(forKey: RecapSeenStore.mutedStorageKey),
                                         disabled: false, mainPlayback: services.playback)
            }
            summary = result
        } catch {
            if !Task.isCancelled && !closed { fail("No se pudo cargar tu resumen.") }
        }
    }

    func enrich(catalog: Catalog) async {
        guard ready, !ScreenshotFixtures.active, var copy = summary, NetworkReachability.shared.isOnline else { return }
        for index in copy.top.artists.indices {
            guard !Task.isCancelled, !closed, ready else { return }
            let artist = copy.top.artists[index]
            guard artist.artwork == nil else { continue }
            let photo = await portrait(id: artist.id, name: artist.name, catalog: catalog)
            guard !Task.isCancelled, !closed, ready else { return }
            guard let photo else { continue }
            copy.top.artists[index].artwork = photo
            controller.send(.updateSummary(copy))
        }
    }

    private func portrait(id: String?, name: String, catalog: Catalog) async -> String? {
        if let id {
            let profile = try? await catalog.artist(id)
            if let artwork = profile?.artwork { return artwork }
        }
        guard !Task.isCancelled else { return nil }
        let results = try? await catalog.searchArtists(name)
        let match = results?.artists.first(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame })
        return match?.artwork
    }

    private func allowed(_ key: String) -> Bool {
        guard let summary else { return false }
        return (summary.top.tracks + summary.discoveries.topNew).contains { $0.key == key }
            || summary.highlight?.track.key == key
            || summary.soundtrack?.contains { $0.key == key } == true
            || (summary.top.artists + summary.top.albums).contains { $0.trackKey == key }
    }

    private func song(_ key: String, in library: LibraryRepository) -> SongRecord? {
        guard let summary else { return nil }
        let tracks = summary.top.tracks + summary.discoveries.topNew + [summary.highlight?.track].compactMap { $0 }
        if let item = tracks.first(where: { $0.key == key })?.item { return item }
        if let item = library.songsById[key] { return item }
        guard key.hasPrefix("portable:") else { return nil }
        let hash = String(key.dropFirst("portable:".count)).lowercased()
        return library.songs.first { $0.isLocal && $0.hash?.lowercased() == hash }
    }

    func clip(key: String, cue: Int, ms: Int, library: LibraryRepository) async throws -> Data {
        guard !closed, allowed(key), let audio else { throw URLError(.noPermissionsToReadFile) }
        return try await audio.exportClip(key: key, song: song(key, in: library), cue: cue, durationMs: ms)
    }

    func mainPlaybackChanged(_ playing: Bool) { audio?.onMainPlayerStateChanged(playing) }
    func volumeChanged() { audio?.syncOutputVolume() }
    func visibilityChanged(_ visible: Bool) {
        heldByWindow = !visible
        if !visible { hold() }
    }

    func hold() { audio?.pause() }

    func receive(_ message: RecapPlayerToHostMessage, services: AppServices,
                 held: Bool, reduced: Bool, locale: RecapLocale, voiceOver: Bool) {
        guard !closed, failure == nil, let summary else { return }
        let defaults = services.preferencesDefaults
        let sound = !ScreenshotFixtures.active
        switch message {
        case .ready:
            guard !ready else { return }
            ready = true
            // The shared bridge's iOS route stages AAC clips for the native AVFoundation muxer.
            let capabilities = RecapCapabilities(share: true, motionArt: false, audio: sound, keyboardHints: true)
            let payload = RecapInitPayload(summary: summary, locale: locale, platform: .ios,
                                           reducedMotion: reduced, safeArea: Self.insets,
                                           initialSlideIndex: slide, initialPaused: held, audioStarted: sound,
                                           audioMuted: defaults.bool(forKey: RecapSeenStore.mutedStorageKey),
                                           capabilities: capabilities)
            controller.send(.initPlayer(payload))
        case let .slideChanged(index, count, id, key, dwell, announcement, cue, position):
            present()
            total = max(1, count)
            slide = min(total - 1, max(0, index))
            if voiceOver && !heldByWindow && !announcement.isEmpty { PlatformFeedback.announce(announcement) }
            if id == "summary" || slide == total - 1 { markSeen() }
            let track = key.flatMap { allowed($0) ? $0 : nil }
            audio?.play(trackKey: track, song: track.flatMap { song($0, in: services.library) },
                        durationSeconds: dwell > 0 ? dwell / 1000 : nil, cue: cue, positionMs: position)
            if held || paused || heldByWindow { hold() }
        case .seen(let id):
            if id == summary.periodId { markSeen() }
        case .playbackPaused(let next):
            paused = next
            if next || held || heldByWindow { hold() } else { audio?.resume() }
        case .toggleMute:
            let muted = !defaults.bool(forKey: RecapSeenStore.mutedStorageKey)
            defaults.set(muted, forKey: RecapSeenStore.mutedStorageKey)
            audio?.setMuted(muted)
            controller.send(.audioState(started: sound, muted: muted, playing: sound && !held && !paused && !muted))
        case let .requestMotionArt(id, key):
            controller.send(.motionResolved(slideId: id, trackKey: key, url: nil))
        case let .shareChunk(id, name, offset, last, data):
            exporter?.receive(id, name: name, offset: offset, last: last, encoded: data)
        case let .sharePng(id, _, _, _, _, data):
            let png = data.hasPrefix("data:image/png;base64,") ? String(data.dropFirst(22)) : data
            exporter?.receive(id, name: "Openfy-\(summary.periodId).png", offset: 0, last: true,
                              encoded: png, legacy: true)
        case .close: dismiss()
        case .error:
            if !ready { fail("No se pudo cargar tu resumen.") }
        }
    }

    private func present() {
        guard !presented, presenting == nil else { return }
        presenting = Task { [weak self, controller] in
            await controller.waitForPaint()
            guard !Task.isCancelled else { return }
            self?.presented = true
        }
    }

    private func markSeen() {
        guard let id = summary?.periodId, let defaults = seenDefaults else { return }
        let key = RecapSeenStore.storageKey
        let stored = defaults.string(forKey: key) ?? ""
        let next = RecapSeenStore.markingSeen(id, stored: stored)
        if next != stored { defaults.set(next, forKey: key) }
    }

    func fail(_ message: String) {
        guard !closed, failure == nil else { return }
        failure = message
        releasePlayer()
    }

    private func releasePlayer() {
        ready = false
        presenting?.cancel()
        presenting = nil
        presented = false
        exporter?.close()
        exporter = nil
        controller.close()
        audio?.stopAndRelease()
        audio = nil
    }

    func close(terminating: Bool = false) {
        guard !closed else { return }
        if terminating { audio?.prepareForTermination() }
        if ready { markSeen() }
        closed = true
        dismiss = {}
        releasePlayer()
        summary = nil
    }
}

private struct RecapRoot: View {
    let periodId: String
    let services: AppServices
    let session: RecapPresentation
    @EnvironmentObject private var playback: PlaybackController
    @Environment(\.scenePhase) private var phase
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.openfyColors) private var colors
    @AppStorage("openfy.interfaceAnimations") private var animations = true
    private var held: Bool { RecapPresentation.held(visible: phase == .active, voiceOver: voiceOver, checking: ScreenshotFixtures.active) }

    var body: some View {
        ZStack {
            colors.scrim.ignoresSafeArea()
            if let failure = session.failure {
                VStack {
                    Text(LocalizedStringKey(failure))
                    Button("Cerrar", action: session.dismiss).tint(colors.onScrim)
                }
                .foregroundStyle(colors.onScrim)
                .environment(\.colorScheme, .dark)
            } else if !session.closed {
                if session.summary != nil { story.accessibilityHidden(!session.presented) }
                if !session.presented {
                    colors.scrim.ignoresSafeArea()
                    VStack(spacing: Theme.Spacing.md) {
                        if phase == .active {
                            ProgressView { Text("Preparando tu resumen…").foregroundStyle(colors.onScrim) }
                                .tint(colors.onScrim)
                        }
                        Button("Cerrar", action: session.dismiss).tint(colors.onScrim)
                    }
                    .foregroundStyle(colors.onScrim)
                    // The backdrop is dark in every theme, and the system indicator and button follow the window.
                    .environment(\.colorScheme, .dark)
                }
            }
        }
        .task { await session.load(periodId, services: services) }
        .task(id: session.ready) { await session.enrich(catalog: services.musicVideo.catalog) }
        .onChange(of: phase, initial: true) { _, next in session.visibilityChanged(next == .active) }
        .onChange(of: held) { _, paused in if paused { session.hold() } }
        .onChange(of: playback.isPlaying) { _, playing in session.mainPlaybackChanged(playing) }
        .onChange(of: playback.outputVolume) { _, _ in session.volumeChanged() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("openfy.recap.story")
    }

    private var story: some View {
        RecapWebView(controller: session.controller, safeAreaInsets: RecapPresentation.insets,
                     isPaused: held, checkMode: ScreenshotFixtures.active,
                     allowFixtureArtwork: ScreenshotFixtures.active,
                     exportAudio: { key, cue, ms in
            try await session.clip(key: key, cue: cue, ms: ms, library: services.library)
        }, onMessage: { message in
            if case .ready = message {
                session.controller.configureWindow(locale: locale, radii: colors.radii)
            }
            session.receive(message, services: services, held: held, reduced: reduced || !animations || ScreenshotFixtures.active,
                            locale: locale.language.languageCode?.identifier == "en" ? .enUS : .esMX, voiceOver: voiceOver)
        }, onFailure: { session.fail($0) })
        .accessibilityElement(children: .contain)
        .accessibilityValue("Tarjeta \(session.slide + 1) de \(session.total)")
        .accessibilityAction(named: "Tarjeta anterior") { session.controller.sendCommand(.prev) }
        .accessibilityAction(named: "Siguiente tarjeta") { session.controller.sendCommand(.next) }
    }
}
