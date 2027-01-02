#if os(iOS)
import AVFoundation
import Combine

/// Plays one fragment of a profile song apart from the main queue, which pauses and comes back untouched.
@MainActor
final class ProfileClip {
    private let playback: PlaybackController
    // A second provider only exists while somebody listens to a fragment or searches from a form.
    private lazy var loader = YouTubeResourceLoader(catalog: catalog)
    private(set) lazy var catalog = Catalog(runtime: ProviderRuntime())
    private var player: AVPlayer?
    private var token = ""
    private var resume: (() -> Void)?
    private var complete: ((Bool) -> Void)?
    private var progress: ((Int, Double) -> Void)?
    private var observers = Set<AnyCancellable>()
    private var clock: Any?
    private var timeout: Task<Void, Never>?
    private var revision = 0

    init(playback: PlaybackController) { self.playback = playback }

    /// `done` receives true when the fragment could not be played. It runs exactly once.
    func play(_ key: String, video: String, start: Int, progress: ((Int, Double) -> Void)? = nil, done: @escaping (Bool) -> Void) throws {
        guard SocialWire.token(key) != nil, SocialWire.video(video), SocialWire.validCue(start),
              let url = YouTubeResourceLoader.checkedURL(for: video) else { throw CocoaError(.fileReadCorruptFile) }
        stop()
        let asset: AVURLAsset
        if let file = playback.downloadedPreviewURL(video) {
            asset = AVURLAsset(url: file)
        } else {
            asset = AVURLAsset(url: url)
            asset.resourceLoader.setDelegate(loader, queue: loader.queue)
        }
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 5
        player = AVPlayer(playerItem: item)
        token = key
        complete = done
        self.progress = progress
        resume = playback.pauseForRecognition()
        for event in [AVPlayerItem.didPlayToEndTimeNotification, AVPlayerItem.failedToPlayToEndTimeNotification] {
            let failed = event == AVPlayerItem.failedToPlayToEndTimeNotification
            NotificationCenter.default.publisher(for: event, object: item).receive(on: RunLoop.main).sink { [weak self] _ in
                self?.stop(key, failed: failed)
            }.store(in: &observers)
        }
        item.publisher(for: \.status).receive(on: RunLoop.main).sink { [weak self] status in
            if status == .failed { self?.stop(key, failed: true) }
        }.store(in: &observers)
        try? AVAudioSession.sharedInstance().setActive(true)
        scrub(key, start)
    }

    /// Without `start` the fragment waits while the person moves the block. Releasing it plays again.
    func scrub(_ key: String, _ start: Int?) {
        guard key == token, let player, let item = player.currentItem, start.map(SocialWire.validCue) ?? true else { return }
        revision += 1
        let current = revision
        endClock()
        player.pause()
        item.cancelPendingSeeks()
        timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(50))
            if !Task.isCancelled { self?.stop(key, failed: true) }
        }
        guard let start else { return }
        item.forwardPlaybackEndTime = CMTime(seconds: Double(start + SocialWire.clipSeconds), preferredTimescale: 600)
        player.seek(to: CMTime(seconds: Double(start), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] ok in
            Task { @MainActor in
                guard let self, self.revision == current, let player = self.player else { return }
                guard ok else { self.stop(key, failed: true); return }
                player.play()
                // The clock of the player stops with the sound. Nothing polls while it loads.
                guard self.progress != nil else { return }
                let step = CMTime(value: CMTimeValue(SocialWire.progressMs), timescale: 1000)
                self.clock = player.addPeriodicTimeObserver(forInterval: step, queue: .main) { [weak self] time in
                    MainActor.assumeIsolated {
                        guard let self, self.revision == current, self.player?.timeControlStatus == .playing else { return }
                        let elapsed = time.seconds - Double(start)
                        if elapsed.isFinite, elapsed >= 0 { self.progress?(start, elapsed) }
                    }
                }
            }
        }
    }

    private func endClock() {
        timeout?.cancel()
        timeout = nil
        if let clock { player?.removeTimeObserver(clock) }
        clock = nil
    }

    func stop(restore: Bool = true) { stop(token, restore: restore) }

    func stop(_ key: String, failed: Bool = false, restore: Bool = true) {
        guard key == token, let player else { return }
        endClock()
        self.player = nil
        revision += 1
        observers.removeAll()
        player.pause()
        player.replaceCurrentItem(with: nil)
        let (resume, complete) = (self.resume, self.complete)
        self.resume = nil
        self.complete = nil
        progress = nil
        complete?(failed)
        if restore { resume?() }
    }
}
#endif
