import AVFoundation
import SwiftUI

@MainActor
final class RecognitionModel: ObservableObject {
    enum State: Equatable {
        case permission, listening, matching, missing
        case identified(YouTubeSong), review([YouTubeSong]), error(String), denied
    }

    @Published var state: State = .permission
    @Published private(set) var recognized: RecognizedTrack?
    private var task: Task<Void, Never>?
    private var resume: (() -> Void)?
    private var microphone: RecognitionMicrophone?
    private weak var recordingPlayer: PlaybackController?

    func start(player: PlaybackController, search: SearchModel) {
        stop()
        recognized = nil
        state = .permission
        #if DEBUG
        if ScreenshotFixtures.active, UserDefaults.standard.string(forKey: "openfyRecognize") == "found" {
            state = .identified(YouTubeSong(videoId: "4NRXx6U8ABQ", title: "Horizonte", artists: ["Luna del Sur"],
                                            artwork: ScreenshotFixtures.wideAlbumCoverURL))
            return
        }
        #endif
        task = Task { [weak self] in
            guard let self else { return }
            let allowed = await AVAudioApplication.requestRecordPermission()
            guard !Task.isCancelled else { return }
            guard allowed else { state = .denied; return }
            if let restore = player.pauseForRecognition() { resume = restore }
            do {
                let track = try await listen(player: player)
                try Task.checkCancellation()
                guard let track else { state = .missing; return }
                recognized = track
                state = .matching
                let match = try await search.matchRecognition(track)
                try Task.checkCancellation()
                state = Self.result(match)
            } catch {
                guard !Task.isCancelled else { return }
                switch error {
                case RecognitionError.microphone: state = .error("No se pudo usar el micrófono.")
                case RecognitionError.limit: state = .error("Se alcanzó el límite de consultas. Inténtalo más tarde.")
                default: state = .error(recognized == nil
                    ? "No se pudo conectar con el servicio de reconocimiento."
                    : "No se pudo buscar la canción en YouTube Music.")
                }
            }
        }
    }

    static func result(_ match: SpotifyMatchResponse) -> State {
        if match.status == .matched, let song = match.song { return .identified(song) }
        if match.status == .review, !match.candidates.isEmpty { return .review(Array(match.candidates.prefix(3))) }
        return .missing
    }

    private func listen(player: PlaybackController) async throws -> RecognizedTrack? {
        let mic = RecognitionMicrophone()
        microphone = mic
        defer { if microphone === mic { stopCapture() } }
        let samples: AsyncThrowingStream<[Int16], Error>
        do {
            try player.beginRecognition()
            recordingPlayer = player
            samples = try mic.start()
        } catch { throw RecognitionError.microphone }
        state = .listening
        var received = false
        for try await snapshot in samples {
            try Task.checkCancellation()
            received = true
            if snapshot.count >= 192_000 { stopCapture(); state = .matching }
            if let found = try await RecognitionClient.identify(snapshot) { return found }
        }
        if !received { throw RecognitionError.microphone }
        return nil
    }

    private func stopCapture() {
        microphone?.stop()
        microphone = nil
        recordingPlayer?.endRecognition()
        recordingPlayer = nil
    }

    private func stop() {
        task?.cancel()
        task = nil
        stopCapture()
    }

    func interrupt() {
        guard state == .listening || state == .matching else { return }
        stop()
        resume = nil
        state = .error("Se interrumpió el reconocimiento.")
    }

    func close(playReplacement: Bool = false) {
        stop()
        let restore = resume
        resume = nil
        if !playReplacement { restore?() }
    }
}
