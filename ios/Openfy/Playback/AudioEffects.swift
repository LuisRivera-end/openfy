import AVFoundation
import Combine
import GRDB

@MainActor
final class AudioEffects {
    static let shared = AudioEffects()
    var database: LibraryDatabase? {
        didSet { observeLocalFiles() }
    }
    private var observation: (any DatabaseCancellable)?
    private var scan: Task<Void, Never>?

    // One shared engine for the process. Window dismissal must not interrupt playback.
    func close() {
        database = nil
        changes?.cancel()
        changes = nil
        for deck in decks {
            deck.preparation?.cancel()
            deck.removal?.cancel()
            deck.item?.audioMix = nil
            deck.tap = nil
        }
        decks.removeAll()
        streams.removeAll()
    }

    private func observeLocalFiles() {
        observation?.cancel()
        observation = nil
        scan?.cancel()
        scan = nil
        guard let database else { return }
        let pendingFile = ValueObservation.tracking { db in
            try Loudness.PendingFile.fetchOne(db, sql: """
                SELECT id, CASE WHEN source = 'local' THEN path ELSE '' END AS path
                FROM songs WHERE loudnessLufs IS NULL AND loudnessScanned = 0 AND (
                    (source = 'local' AND path IS NOT NULL AND path != '') OR
                    (source = 'youtube' AND id IN (SELECT id FROM downloads WHERE state = 'ready'))
                ) ORDER BY rowid LIMIT 1
                """)
        }
        observation = pendingFile.removeDuplicates().start(
            in: database.writer, scheduling: .async(onQueue: .main), onError: { _ in },
            onChange: { [weak self] file in
                MainActor.assumeIsolated {
                    guard let self, self.database === database else { return }
                    self.scan?.cancel()
                    guard let file else { return }
                    self.scan = Task.detached(priority: .background) {
                        await file.scan(database: database)
                    }
                }
            })
    }

    /// Library scans wait here while music plays, often for hours with the screen off. Wake seldom and let iOS group it.
    func waitForIdle(lowPower: Bool = false) async throws {
        while rendering || lowPower && ProcessInfo.processInfo.isLowPowerModeEnabled {
            try await Task.sleep(for: .seconds(15), tolerance: .seconds(10))
        }
        try Task.checkCancellation()
    }

    var rendering: Bool {
        decks.contains { deck in
            guard let timebase = deck.item?.timebase else { return false }
            return CMTimebaseGetRate(timebase) != 0
        }
    }

    func measured(_ value: Loudness, songId: String) {
        for deck in decks where deck.track.songId == songId {
            deck.measurement = value
            update(deck)
        }
    }

    private final class Deck {
        weak var item: AVPlayerItem?
        let track: Track
        var measurement: Loudness?
        var tap: AudioEffectsTap?
        var bassDb: Float?
        /// Transitions are on: the tap measures the ending and swaps the bass.
        let mixes: Bool
        var preparation: Task<Void, Never>?
        var attemptedMixTap = false
        var removal: Task<Void, Never>?

        init(_ item: AVPlayerItem, _ track: Track, mixes: Bool) {
            self.mixes = mixes
            self.item = item
            self.track = track
        }
    }

    private let settings = EqualizerSettings.shared
    private var decks: [Deck] = []
    private var changes: AnyCancellable?
    private var pending = false
    private var streams: [String: Loudness] = [:]

    private init() {
        // Published properties announce before mutation. Read the whole edit on the next turn.
        changes = settings.objectWillChange.sink { [weak self] _ in
            guard let self, !self.pending else { return }
            self.pending = true
            Task { @MainActor in
                self.pending = false
                self.decks.removeAll { $0.item == nil }
                for deck in self.decks { self.update(deck) }
            }
        }
    }

    func cache(_ db: Double?, for videoId: String) {
        guard let db, db.isFinite else { return }
        if streams.count >= 128, let first = streams.keys.first { streams[first] = nil }
        let measurement = Loudness.youtube(db)
        streams[videoId] = measurement
        for deck in decks where !deck.track.isLocal && deck.track.videoId == videoId {
            deck.measurement = measurement
            update(deck)
        }
    }

    func attach(to item: AVPlayerItem, track: Track, mixes: Bool) {
        detach(item)
        let deck = Deck(item, track, mixes: mixes)
        decks.append(deck)
        if !track.isLocal { deck.measurement = streams[track.videoId] }
        update(deck)
    }

    func detach(_ item: AVPlayerItem?) {
        guard let item else { return }
        decks.removeAll { deck in
            guard deck.item == nil || deck.item === item else { return false }
            deck.preparation?.cancel()
            deck.removal?.cancel()
            deck.item?.audioMix = nil
            deck.tap = nil
            return true
        }
    }

    func preparation(for item: AVPlayerItem) -> Task<Void, Never>? {
        decks.first { $0.item === item }?.preparation
    }

    func supportsBassSwap(_ item: AVPlayerItem?) -> Bool {
        guard let item else { return false }
        return decks.contains { $0.item === item && $0.mixes && $0.tap != nil }
    }

    /// Levels of the song before its gains; nil while the item has no tap.
    func levels(of item: AVPlayerItem?) -> LevelMeter? {
        guard let item else { return nil }
        return decks.first { $0.item === item }?.tap?.levels
    }

    // Only publish DSP parameters. Never change the item's audio mix during a swap.
    func setBass(_ db: Float?, on item: AVPlayerItem?) {
        guard let item, let deck = decks.first(where: { $0.item === item }), deck.mixes,
              deck.bassDb != db else { return }
        deck.bassDb = db
        deck.tap?.publish(parameters(deck))
    }

    private var analyzingScenes = false

    func setSceneAnalysis(_ enabled: Bool) {
        guard analyzingScenes != enabled else { return }
        analyzingScenes = enabled
        for deck in decks { update(deck) }
    }

    func sceneBands(of item: AVPlayerItem?, at time: Double) -> WordPulse {
        guard analyzingScenes, let item else { return .zero }
        return decks.first { $0.item === item }?.tap?.spectrum.sample(at: time) ?? .zero
    }

    private var needsProcessor: Bool { active || analyzingScenes }
    private var active: Bool { settings.enabled || settings.normalizeVolume }

    private func parameters(_ deck: Deck) -> SIMD16<Float> {
        var values = SIMD16<Float>.zero
        if settings.enabled {
            for i in 0..<10 { values[i] = Float(settings.gains[i]) }
            values[10] = Float(settings.preamp)
        }
        if settings.normalizeVolume { values[11] = Float(deck.measurement?.gain() ?? 0) }
        values[12] = active ? 1 : 0
        values[13] = deck.bassDb ?? 0
        values[14] = analyzingScenes ? 1 : 0
        return values
    }

    private func update(_ deck: Deck) {
        guard let item = deck.item else { return }
        if let tap = deck.tap {
            tap.publish(parameters(deck))
            if needsProcessor || deck.mixes {
                deck.removal?.cancel()
                deck.removal = nil
            } else if deck.removal == nil {
                // Allow the last buffer to ramp to dry before dropping the mix.
                deck.removal = Task { @MainActor [weak deck] in
                    try? await Task.sleep(nanoseconds: 80_000_000)
                    guard !Task.isCancelled, let deck, !self.needsProcessor, !deck.mixes else { return }
                    deck.item?.audioMix = nil
                    deck.tap = nil
                    deck.removal = nil
                }
            }
            return
        }
        // If preparation failed, don't retry on a playing item when metadata arrives.
        guard needsProcessor || deck.mixes, deck.preparation == nil, !deck.attemptedMixTap else { return }
        deck.attemptedMixTap = deck.mixes
        let asset = item.asset
        deck.preparation = Task { @MainActor [weak deck] in
            guard let deck else { return }
            defer { deck.preparation = nil }
            if deck.measurement == nil, let database = self.database {
                let stored = try? await Loudness.local(songId: deck.track.songId, database: database)
                if deck.measurement == nil { deck.measurement = stored }
            }
            guard self.needsProcessor || deck.mixes, deck.item != nil,
                  let tracks = try? await asset.loadTracks(withMediaType: .audio),
                  let audio = tracks.first, self.needsProcessor || deck.mixes, let item = deck.item,
                  self.decks.contains(where: { $0 === deck }) else { return }
            let tap = AudioEffectsTap(initial: self.parameters(deck))
            guard let processor = tap.makeProcessor() else { return }
            deck.tap = tap
            let input = AVMutableAudioMixInputParameters(track: audio)
            input.audioTapProcessor = processor
            let mix = AVMutableAudioMix()
            mix.inputParameters = [input]
            item.audioMix = mix
        }
    }
}
