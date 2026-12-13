import AVFoundation
import Combine

@MainActor
final class AudioEffects {
    static let shared = AudioEffects()
    var database: LibraryDatabase?

    private final class Deck {
        weak var item: AVPlayerItem?
        let track: Track
        var measurement: Loudness?
        var tap: AudioEffectsTap?
        var loading = false
        var removal: Task<Void, Never>?

        init(_ item: AVPlayerItem, _ track: Track) {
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
        if streams.count >= 128, let first = streams.keys.first { streams[first] = nil }
        let measurement = db.map(Loudness.youtube)
        streams[videoId] = measurement
        for deck in decks where !deck.track.isLocal && deck.track.videoId == videoId {
            deck.measurement = measurement
            update(deck)
        }
    }

    func attach(to item: AVPlayerItem, track: Track) {
        decks.removeAll { $0.item == nil || $0.item === item }
        let deck = Deck(item, track)
        decks.append(deck)
        if !track.isLocal { deck.measurement = streams[track.videoId] }
        update(deck)
    }

    private var active: Bool { settings.enabled || settings.normalizeVolume }

    private func update(_ deck: Deck) {
        guard let item = deck.item else { return }
        if let tap = deck.tap {
            var values = SIMD16<Float>.zero
            if settings.enabled {
                for i in 0..<10 { values[i] = Float(settings.gains[i]) }
                values[10] = Float(settings.preamp)
            }
            if settings.normalizeVolume { values[11] = Float(deck.measurement?.gain() ?? 0) }
            values[12] = active ? 1 : 0
            tap.publish(values)
            if active {
                deck.removal?.cancel()
                deck.removal = nil
            } else if deck.removal == nil {
                // Allow the last buffer to ramp to dry before dropping the mix.
                deck.removal = Task { @MainActor [weak deck] in
                    try? await Task.sleep(nanoseconds: 80_000_000)
                    guard !Task.isCancelled, let deck, !self.active else { return }
                    deck.item?.audioMix = nil
                    deck.tap = nil
                    deck.removal = nil
                }
            }
            return
        }
        guard active, !deck.loading else { return }
        deck.loading = true
        let asset = item.asset
        Task { @MainActor [weak deck] in
            guard let deck else { return }
            defer { deck.loading = false }
            if deck.track.isLocal, let database = self.database {
                deck.measurement = try? await Loudness.local(songId: deck.track.songId, database: database)
            }
            guard self.active, deck.item != nil,
                  let tracks = try? await asset.loadTracks(withMediaType: .audio),
                  let audio = tracks.first, self.active, let item = deck.item,
                  self.decks.contains(where: { $0 === deck }) else { return }
            let tap = AudioEffectsTap()
            guard let processor = tap.makeProcessor() else { return }
            deck.tap = tap
            self.update(deck)
            let input = AVMutableAudioMixInputParameters(track: audio)
            input.audioTapProcessor = processor
            let mix = AVMutableAudioMix()
            mix.inputParameters = [input]
            item.audioMix = mix
        }
    }
}
