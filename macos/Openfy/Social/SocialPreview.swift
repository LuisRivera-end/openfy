import AVFoundation
import Combine
import Observation

/// The 30-second fragment of a profile song. It pauses the main queue and gives it back when it ends, unless the user
/// has touched the player in between.
@MainActor
@Observable
final class SocialPreview {
    /// Who asked for the fragment: a form's token, `page` or `card`.
    private(set) var key: String?
    @ObservationIgnored private weak var playback: PlaybackController?
    @ObservationIgnored private lazy var loader = YouTubeResourceLoader(catalog: Catalog(runtime: ProviderRuntime()))
    @ObservationIgnored private var player: AVPlayer?
    @ObservationIgnored private var resume: (() -> Void)?
    @ObservationIgnored private var observers = Set<AnyCancellable>()
    @ObservationIgnored private var clock: Task<Void, Never>?
    @ObservationIgnored private var revision = 0
    @ObservationIgnored private var finished: ((Bool) -> Void)?
    @ObservationIgnored private var progress: ((Int, Double) -> Void)?

    init(playback: PlaybackController) { self.playback = playback }

    /// `finished` receives true if the fragment could not be played.
    func listen(key: String, video: String, start: Int, progress: ((Int, Double) -> Void)? = nil,
                finished: ((Bool) -> Void)? = nil) throws {
        guard let playback, SocialWire.video(video), SocialWire.validCue(start),
              let url = YouTubeResourceLoader.checkedURL(for: video) else { throw CocoaError(.fileReadCorruptFile) }
        end()
        let asset: AVURLAsset
        if let file = playback.downloadedPreviewURL(video) {
            asset = AVURLAsset(url: file)
        } else {
            asset = AVURLAsset(url: url)
            asset.resourceLoader.setDelegate(loader, queue: loader.queue)
        }
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 5
        let player = AVPlayer(playerItem: item)
        player.volume = playback.volume
        self.player = player
        self.key = key
        self.progress = progress
        self.finished = finished
        resume = playback.pauseForRecognition()
        let center = NotificationCenter.default
        for event in [AVPlayerItem.didPlayToEndTimeNotification, AVPlayerItem.failedToPlayToEndTimeNotification] {
            center.publisher(for: event, object: item).receive(on: RunLoop.main).sink { [weak self, weak player] _ in
                guard let self, let player, self.player === player else { return }
                self.end(failed: event == AVPlayerItem.failedToPlayToEndTimeNotification)
            }.store(in: &observers)
        }
        item.publisher(for: \.status).receive(on: RunLoop.main).sink { [weak self, weak player] status in
            guard let self, let player, self.player === player, status == .failed else { return }
            self.end(failed: true)
        }.store(in: &observers)
        move(start)
    }

    /// Nil while the block is being dragged: the fragment waits for the place where it is dropped.
    func move(_ start: Int?) {
        guard let player, let item = player.currentItem else { return }
        revision += 1
        let revision = revision
        clock?.cancel()
        player.pause()
        item.cancelPendingSeeks()
        let reports = progress != nil
        clock = Task { [weak self, weak player] in
            // 50 s covers the fragment and a slow start.
            let step = reports ? SocialWire.progressMs : 1000
            for _ in 0..<(50_000 / step) {
                try? await Task.sleep(for: .milliseconds(step))
                guard !Task.isCancelled, let self, let player, self.revision == revision else { return }
                guard reports, let start, player.timeControlStatus == .playing else { continue }
                let elapsed = player.currentTime().seconds - Double(start)
                if elapsed.isFinite, elapsed >= 0 { self.progress?(start, elapsed) }
            }
            self?.end(failed: true)
        }
        guard let start else { return }
        item.forwardPlaybackEndTime = CMTime(seconds: Double(start + SocialWire.clipSeconds), preferredTimescale: 600)
        player.seek(to: CMTime(seconds: Double(start), preferredTimescale: 600), toleranceBefore: .zero,
                    toleranceAfter: .zero) { [weak self] done in
            Task { @MainActor in
                guard let self, self.revision == revision, let player = self.player else { return }
                if done { player.play() } else { self.end(failed: true) }
            }
        }
    }

    func end(_ only: String? = nil, restore: Bool = true, failed: Bool = false) {
        guard let player, only == nil || only == key else { return }
        self.player = nil
        key = nil
        revision += 1
        observers.removeAll()
        clock?.cancel()
        clock = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
        let (resume, finished) = (resume, finished)
        self.resume = nil
        self.finished = nil
        progress = nil
        finished?(failed)
        if restore { resume?() }
    }
}
