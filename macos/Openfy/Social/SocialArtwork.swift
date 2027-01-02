import AppKit
import SwiftUI

/// Plays the frames of a banner at its own pace. Each one is decoded outside the main thread just before it is shown.
struct SocialBannerView: NSViewRepresentable {
    let banner: SocialBanner
    let playing: Bool

    func makeNSView(context: Context) -> Surface { Surface() }
    func updateNSView(_ view: Surface, context: Context) { view.show(banner, playing: playing) }
    static func dismantleNSView(_ view: Surface, coordinator: ()) { view.stop() }

    @MainActor
    final class Surface: NSView {
        private var banner: SocialBanner?
        private var task: Task<Void, Never>?
        private var index = 0

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            layer?.contentsGravity = .resizeAspectFill
            layer?.masksToBounds = true
        }

        @available(*, unavailable) required init?(coder: NSCoder) { nil }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func show(_ next: SocialBanner, playing: Bool) {
            if banner != next {
                stop()
                banner = next
                index = 0
                paint(next.first)
            }
            if !playing || !next.moves { stop() } else if task == nil { play(next) }
        }

        func stop() {
            task?.cancel()
            task = nil
        }

        private func paint(_ image: CGImage) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer?.contents = image
            CATransaction.commit()
        }

        private func play(_ banner: SocialBanner) {
            task = Task { [weak self] in
                while !Task.isCancelled {
                    guard let position = self?.index else { return }
                    let next = (position + 1) % banner.frames.count
                    async let pause: Void? = try? await Task.sleep(for: .seconds(1 / banner.fps))
                    let image = await Task.detached(priority: .utility) { SocialImages.image(banner.frames[next], pixels: 1600) }.value
                    _ = await pause
                    guard !Task.isCancelled, let self else { return }
                    self.index = next
                    if let image { self.paint(image) }
                }
            }
        }
    }
}

/// The drawing of a profile without a banner. Core Animation moves it, so the app does no work for each frame.
struct SocialOrbit: NSViewRepresentable {
    let mood: SocialMood?
    let moving: Bool

    func makeNSView(context: Context) -> Surface { Surface() }
    func updateNSView(_ view: Surface, context: Context) { view.show(mood, moving: moving) }

    @MainActor
    final class Surface: NSView {
        private let orbit = CAShapeLayer()
        private var effect = ""

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            layer?.masksToBounds = true
            let path = CGMutablePath()
            for ring in 0..<19 {
                let width = CGFloat(110 + 28 * ring), height = CGFloat(86 + 12 * ring), offset = CGFloat(6 * ring)
                path.addEllipse(in: CGRect(x: 450 - width / 2 + offset, y: 235 - height / 2, width: width, height: height))
            }
            orbit.path = path
            orbit.bounds = CGRect(x: 0, y: 0, width: 900, height: 470)
            orbit.fillColor = nil
            orbit.strokeColor = CGColor(gray: 1, alpha: 0.447)
            orbit.lineWidth = 1.4
            orbit.setAffineTransform(CGAffineTransform(rotationAngle: 24 * .pi / 180))
            layer?.addSublayer(orbit)
        }

        @available(*, unavailable) required init?(coder: NSCoder) { nil }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            orbit.position = CGPoint(x: bounds.width * 0.66, y: bounds.height * 0.5)
            orbit.contentsScale = window?.backingScaleFactor ?? 2
            CATransaction.commit()
        }

        func show(_ mood: SocialMood?, moving: Bool) {
            orbit.opacity = Float(min(max(mood?.intensity ?? 60, 0), 100) / 100)
            let name = mood?.effect ?? "orbit", speed = min(max(mood?.speed ?? 1, 0.25), 3)
            let next = moving && name != "still" ? "\(name)/\(speed)" : ""
            guard next != effect else { return }
            effect = next
            orbit.removeAllAnimations()
            guard !next.isEmpty else { return }
            let animation: CABasicAnimation
            switch name {
            case "pulse": animation = CABasicAnimation(keyPath: "transform.scale.x"); animation.byValue = 0.25
            case "drift": animation = CABasicAnimation(keyPath: "position.x"); animation.byValue = -200
            case "waves": animation = CABasicAnimation(keyPath: "position.y"); animation.byValue = -32
            default: animation = CABasicAnimation(keyPath: "transform.rotation.z"); animation.byValue = -18 * Double.pi / 180
            }
            animation.duration = 5 / speed
            animation.autoreverses = true
            animation.repeatCount = .infinity
            animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            orbit.add(animation, forKey: "mood")
        }
    }
}
