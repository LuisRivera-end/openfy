import AVFoundation
import Network
import SwiftUI

@MainActor
final class MotionNetwork: ObservableObject {
    static let shared = MotionNetwork()
    @Published private(set) var allowed = false
    #if os(macOS)
    private var monitor: NWPathMonitor?
    private var clients = Set<UUID>()
    private init() {}

    func observe(_ id: UUID, active: Bool) {
        if !active {
            clients.remove(id)
            if clients.isEmpty {
                monitor?.cancel()
                monitor = nil
                if allowed { allowed = false }
            }
            return
        }
        clients.insert(id)
        guard monitor == nil else { return }
        let pathMonitor = NWPathMonitor()
        monitor = pathMonitor
        pathMonitor.pathUpdateHandler = { [weak self, weak pathMonitor] path in
            // A desktop Mac is often wired: cable counts like Wi-Fi, a phone hotspot does not.
            let fixed = path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet)
            let unmetered = path.status == .satisfied && fixed && !path.isConstrained && !path.isExpensive
            Task { @MainActor [weak self, weak pathMonitor] in
                guard let self, let pathMonitor, self.monitor === pathMonitor else { return }
                self.allowed = unmetered
            }
        }
        pathMonitor.start(queue: DispatchQueue(label: "app.openfy.motion-network", qos: .utility))
    }
    #else
    private let monitor = NWPathMonitor()

    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let wifi = path.status == .satisfied && path.usesInterfaceType(.wifi)
                && !path.isConstrained && !path.isExpensive
            Task { @MainActor in self?.allowed = wifi }
        }
        monitor.start(queue: DispatchQueue(label: "app.openfy.motion-network", qos: .utility))
    }
    #endif
}

/// The parent owns the static image and clipping. This layer stays transparent until the first frame.
struct MotionArtworkOverlay: View {
    let artist: String
    let album: String?
    var artistAlbums: [String] = []
    var isPlaying: Bool = true
    var isDownloaded: Bool = false

    @EnvironmentObject private var library: LibraryRepository
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scene
    @AppStorage("openfy.animatedArtwork") private var enabled = true
    @ObservedObject private var network = MotionNetwork.shared
    @State private var loaded: (request: MotionRequest, url: URL)?
    #if os(macOS)
    @State private var client = UUID()
    #endif
    @State private var visible = false

    private struct Load: Equatable {
        let request: MotionRequest
        let wifi, downloaded, active: Bool
    }

    var body: some View {
        let request = MotionRequest(artist: artist, album: album, artistAlbums: artistAlbums)
        let load = Load(request: request, wifi: network.allowed, downloaded: isDownloaded,
                        active: visible && enabled && !reduceMotion && scene == .active)
        Color.clear
            .overlay {
                if load.active, let loaded, loaded.request == request {
                    LoopingVideoView(url: loaded.url, playing: isPlaying)
                        .id(loaded.url)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            #if os(macOS)
            .onChange(of: load.active, initial: true) { _, active in network.observe(client, active: active) }
            #endif
            .onAppear { visible = true }
            .onDisappear {
                #if os(macOS)
                network.observe(client, active: false)
                #endif
                visible = false
                loaded = nil
            }
            .task(id: load) {
                guard load.active else { loaded = nil; return }
                if loaded?.request != request { loaded = nil }
                let url = await MotionArtStore.shared.resolve(
                    request, wifi: load.wifi, isDownloaded: load.downloaded, songs: library.songs
                )
                guard !Task.isCancelled, let url else { return }
                loaded = (request, url)
            }
    }
}

private struct LoopingVideoView: PlatformViewRepresentable {
    #if os(macOS)
    typealias NSViewType = MotionLayerView
    #else
    typealias UIViewType = MotionLayerView
    #endif

    let url: URL
    let playing: Bool

    func makePlatformView(context: Context) -> MotionLayerView {
        let view = MotionLayerView()
        view.prepare(url)
        return view
    }

    func updatePlatformView(_ view: MotionLayerView, context: Context) {
        view.playing = playing
    }

    static func dismantlePlatformView(_ view: MotionLayerView, coordinator: ()) {
        view.stop()
    }
}

private final class MotionLayerView: PlatformView {
    #if os(macOS)
    private let video = AVPlayerLayer()
    private var alpha: CGFloat {
        get { alphaValue }
        set { alphaValue = newValue }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        syncPlayback()
    }
    #else
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    private var video: AVPlayerLayer { (layer as? AVPlayerLayer) ?? AVPlayerLayer() }
    #endif
    private let player = AVQueuePlayer()
    private var looper: AVPlayerLooper?
    private var observation: NSKeyValueObservation?
    private var preparation: Task<Void, Never>?
    var playing = false { didSet { syncPlayback() } }

    #if os(iOS)
    override func didMoveToWindow() {
        super.didMoveToWindow()
        syncPlayback()
    }
    #endif

    private func syncPlayback() {
        if window != nil && playing && looper != nil { player.play() } else { player.pause() }
    }

    func prepare(_ url: URL) {
        alpha = 0
        #if os(macOS)
        player.preventsDisplaySleepDuringVideoPlayback = false
        layer = video
        wantsLayer = true
        #else
        isOpaque = false
        isUserInteractionEnabled = false
        #endif
        video.videoGravity = .resizeAspectFill
        player.isMuted = true
        player.volume = 0
        player.allowsExternalPlayback = false
        #if os(iOS)
        player.audiovisualBackgroundPlaybackPolicy = .pauses
        #endif
        preparation = Task { [weak self] in
            let asset = AVURLAsset(url: url)
            do {
                let duration = try await asset.load(.duration)
                let tracks = try await asset.loadTracks(withMediaType: .video)
                guard !tracks.isEmpty, duration.seconds.isFinite, duration.seconds > 0 else {
                    throw MotionFailure.invalid
                }
                guard !Task.isCancelled, let self else { return }
                self.video.player = self.player
                self.observation = self.video.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] _, _ in
                    Task { @MainActor in
                        guard let self else { return }
                        self.alpha = self.video.isReadyForDisplay ? 1 : 0
                    }
                }
                self.looper = AVPlayerLooper(player: self.player, templateItem: AVPlayerItem(asset: asset))
                self.syncPlayback()
            } catch {
                if !Task.isCancelled { await MotionArtStore.shared.discard(url) }
            }
        }
    }

    func stop() {
        preparation?.cancel()
        observation?.invalidate()
        #if os(macOS)
        preparation = nil
        observation = nil
        #endif
        looper?.disableLooping()
        looper = nil
        player.pause()
        player.removeAllItems()
        video.player = nil
        alpha = 0
    }
}
