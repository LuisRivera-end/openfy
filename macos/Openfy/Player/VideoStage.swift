import AppKit
import AVFoundation
import Combine
import SwiftUI

/// A presentation borrows the one renderer. Moving its layer never changes the
/// audio item, seeks, or re-enters MusicVideoRenderer.run for the same request.
@MainActor
final class VideoStageOwner: NSObject {
    static let shared = VideoStageOwner()

    struct Request: Equatable {
        let id: String
        let cellular: Bool
        let presentation: UUID
    }

    private weak var expanded: VideoSurfaceView?
    private weak var full: VideoSurfaceView?
    private var request: Request?
    private var run: Task<Void, Never>?
    private var retirement: Task<Void, Never>?
    private var transfer: (fills: Bool, until: ContinuousClock.Instant)?
    private(set) var renderer: MusicVideoRenderer?

    // AppKit can uncover the destination several run-loop turns after it
    // removes the source. Allow only an explicit Space transfer this grace.
    func prepareMove(toFullScreen fills: Bool) {
        transfer = nil
        guard renderer != nil, (fills ? full : expanded) == nil else { return }
        transfer = (fills, .now.advanced(by: .seconds(2)))
    }

    func attach(_ view: VideoSurfaceView, fills: Bool, request next: Request,
                video: MusicVideoPlayer, playback: PlaybackController) {
        retirement?.cancel()
        retirement = nil
        if transfer?.fills == fills || next != request { transfer = nil }
        if expanded === view { expanded = nil }
        if full === view { full = nil }
        if fills {
            full?.unbind()
            full = view
        } else {
            expanded?.unbind()
            expanded = view
        }
        if renderer == nil {
            NotificationCenter.default.addObserver(self, selector: #selector(terminate),
                                                   name: NSApplication.willTerminateNotification, object: nil)
        }
        let stage = renderer ?? MusicVideoRenderer()
        renderer = stage
        mount(stage.layer)
        guard request != next else { return }
        request = next
        run?.cancel()
        stage.stop()
        run = Task { @MainActor [weak stage, weak video, weak playback] in
            guard !Task.isCancelled, let stage, let video, let playback else { return }
            await stage.run(id: next.id, cellular: next.cellular, video: video, playback: playback)
        }
    }

    private func mount(_ layer: AVPlayerLayer) {
        let destination = full ?? expanded
        if destination?.picture === layer, layer.superlayer === destination?.layer { return }
        expanded?.unbind()
        full?.unbind()
        layer.removeFromSuperlayer()
        destination?.layer?.insertSublayer(layer, at: 0)
        if let renderer { destination?.bind(renderer) }
        destination?.needsLayout = true
    }

    func detach(_ view: VideoSurfaceView) {
        guard expanded === view || full === view else { return }
        if expanded === view { expanded = nil }
        if full === view { full = nil }
        view.unbind()
        guard let renderer else { return }
        mount(renderer.layer)
        guard full == nil, expanded == nil else { return }
        // SwiftUI may dismantle the old surface before installing its replacement
        // in the same transaction. The layer is already off screen.
        let deadline = transfer?.until
        retirement = Task { @MainActor [weak self] in
            if let deadline {
                do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
            } else {
                await Task.yield()
            }
            guard !Task.isCancelled, let self, self.full == nil, self.expanded == nil else { return }
            self.stop()
        }
    }

    func waitForRetirement() async { await retirement?.value }

    @objc private func terminate(_ notification: Notification) { stop() }

    func stop() {
        NotificationCenter.default.removeObserver(self)
        retirement?.cancel()
        retirement = nil
        run?.cancel()
        run = nil
        request = nil
        transfer = nil
        expanded?.unbind()
        full?.unbind()
        expanded = nil
        full = nil
        renderer?.layer.removeFromSuperlayer()
        renderer?.stop()
        renderer = nil
    }
}

final class VideoSurfaceView: NSView {
    private(set) weak var picture: AVPlayerLayer?
    private var observation: AnyCancellable?
    private let spinner = NSProgressIndicator(frame: .zero)

    func bind(_ renderer: MusicVideoRenderer) {
        unbind()
        picture = renderer.layer
        spinner.style = .spinning
        spinner.isDisplayedWhenStopped = false
        spinner.setAccessibilityLabel(String(localized: "Cargando vídeo"))
        spinner.sizeToFit()
        addSubview(spinner)
        observation = renderer.$state.removeDuplicates().sink { [weak self] state in
            guard let self else { return }
            if state == .displaying { self.spinner.stopAnimation(nil) }
            else { self.spinner.startAnimation(nil) }
        }
    }

    func unbind() {
        observation?.cancel()
        observation = nil
        spinner.stopAnimation(nil)
        spinner.removeFromSuperview()
        picture = nil
    }

    override func layout() {
        super.layout()
        guard let picture, picture.superlayer === layer else { return }
        spinner.setFrameOrigin(NSPoint(x: bounds.midX - spinner.frame.width / 2, y: bounds.midY - spinner.frame.height / 2))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        picture.frame = bounds
        CATransaction.commit()
    }
}

private struct VideoSurface: NSViewRepresentable {
    let request: VideoStageOwner.Request
    let fills: Bool
    let video: MusicVideoPlayer
    let playback: PlaybackController

    func makeNSView(context: Context) -> VideoSurfaceView {
        let view = VideoSurfaceView(frame: .zero)
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ view: VideoSurfaceView, context: Context) {
        VideoStageOwner.shared.attach(view, fills: fills, request: request, video: video, playback: playback)
    }

    static func dismantleNSView(_ view: VideoSurfaceView, coordinator: ()) {
        VideoStageOwner.shared.detach(view)
    }
}

/// C2a supplies notices, retry, captions and transport over this surface.
struct VideoStage: View {
    private let fills: Bool
    @EnvironmentObject private var video: MusicVideoPlayer
    @EnvironmentObject private var playback: PlaybackController
    @Environment(\.scenePhase) private var phase
    @Environment(\.openfyColors) private var colors

    init(fills: Bool = false) { self.fills = fills }

    static func draws(active: Bool, enabled: Bool, local: Bool) -> Bool { active && enabled && local }

    var body: some View {
        ZStack {
            colors.scrim
            if Self.draws(active: phase == .active, enabled: video.isEnabled, local: MacServices.shared.link.target == nil),
               case .stream(let cellular) = video.access, video.stage != .failed {
                if let id = video.clipID, playback.audibleTrack?.videoId == id {
                    let request = VideoStageOwner.Request(id: id, cellular: cellular, presentation: video.presentationID)
                    VideoSurface(request: request, fills: fills, video: video, playback: playback)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Vídeo de \(playback.current?.title ?? "")")
                        .accessibilityIdentifier("openfy.video.playing")
                    VideoSynchronization()
                } else {
                    ProgressView().tint(colors.overlay).accessibilityLabel("Cargando vídeo")
                }
            }
        }
        .clipped()
    }
}

private struct VideoSynchronization: View {
    @EnvironmentObject private var playback: PlaybackController

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onChange(of: playback.position) { old, next in
                if playback.status == .paused || abs(next - old) > 1 {
                    VideoStageOwner.shared.renderer?.synchronize(playback)
                }
            }
            .onChange(of: playback.status) { _, _ in VideoStageOwner.shared.renderer?.synchronize(playback) }
    }
}
