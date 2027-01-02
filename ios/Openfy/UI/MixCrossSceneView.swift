import CoreMedia
import SwiftUI

enum MixAnchor { case art, stage, buttons }

struct MixAnchorKey: PreferenceKey {
    static let defaultValue: [MixAnchor: Anchor<CGRect>] = [:]

    static func reduce(value: inout [MixAnchor: Anchor<CGRect>], nextValue: () -> [MixAnchor: Anchor<CGRect>]) {
        value.merge(nextValue()) { _, new in new }
    }
}

extension View {
    // transformAnchorPreference merges into what descendants reported: the stage contains the art,
    // and anchorPreference would replace the art anchor with the stage's own.
    func mixAnchor(_ key: MixAnchor) -> some View {
        transformAnchorPreference(key: MixAnchorKey.self, value: .bounds) { value, anchor in value[key] = anchor }
    }

    func mixHidden(_ hidden: Bool) -> some View {
        opacity(hidden ? 0 : 1).allowsHitTesting(!hidden).accessibilityHidden(hidden)
    }

    #if os(macOS)
    /// A slow Mac may not have drawn the last steps of the cover when the mix ends. Only then it fades over the player's
    /// own cover instead of jumping to it. Once it arrived it must go at once: two translucent covers look darker than one.
    func mixSceneExit(_ scene: MixSceneSnapshot?, arrival: MixArrival, reduceMotion: Bool) -> some View {
        animation(reduceMotion || arrival.reached ? nil : .easeOut(duration: 0.2), value: scene?.hostStart)
    }
    #endif

    fileprivate func placed(in box: MixScene.Box, alignment: Alignment = .center) -> some View {
        frame(width: box.width, height: box.height, alignment: alignment)
            .position(x: box.x + box.width / 2, y: box.y + box.height / 2)
    }
}

private extension MixScene.Box {
    init(_ rect: CGRect) {
        self.init(rect.minX, rect.minY, rect.width, rect.height)
    }
}

#if os(macOS)
/// Whether the last frame drawn by the scene had the new cover in the player's place. The timeline writes it on every
/// frame, so it must not publish.
final class MixArrival {
    private(set) var reached = false

    fileprivate func drew(_ elapsed: Double, of duration: Double) { reached = MixScene.grow(elapsed, duration) > 0.98 }
}
#endif

/// Only the timeline samples this clock. It never publishes updates to the player tree.
private final class MixVisualClock {
    private var lastHost: Double?
    private var elapsed: Double?

    func sample(_ snapshot: MixSceneSnapshot) -> Double {
        let now = CMClockGetTime(CMClockGetHostTimeClock()).seconds
        let estimate = now - snapshot.hostStart
        let delta = now - (lastHost ?? now)
        // Reopening the player or resuming the app can skip the whole entrance.
        #if os(macOS)
        // `stepClock` advances 0.05 s per frame at most. With slower frames it falls behind, and the scene would end
        // before the cover reaches its place.
        let longestFrame = 0.1
        #else
        let longestFrame = 0.25
        #endif
        if (lastHost == nil && estimate > 0.1) || delta > longestFrame { elapsed = estimate }
        let t = MixScene.stepClock(elapsed, estimate, snapshot.duration, delta)
        lastHost = now
        elapsed = t
        return t
    }
}

struct MixCrossSceneView: View {
    let snapshot: MixSceneSnapshot
    let slot: CGRect
    let stage: CGRect
    let portrait: Bool
    let arrangement: MixScene.Arrangement
    let frozen: Double?
    #if os(macOS)
    let arrival: MixArrival
    #endif

    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var clock = MixVisualClock()
    @State private var outTint: String?
    @State private var inTint: String?

    var body: some View {
        let description = MixScene.mixDescribe(snapshot.input)
        let layout = MixScene.arrange(arrangement, portrait, MixScene.Box(stage), stage.width)
        #if os(macOS)
        let timelinePaused = frozen != nil || scenePhase != .active
        #else
        let timelinePaused = frozen != nil || scenePhase == .background
        #endif
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: timelinePaused)) { _ in
            let elapsed = frozen.map { $0 * snapshot.duration } ?? clock.sample(snapshot)
            #if os(macOS)
            let _ = arrival.drew(elapsed, of: snapshot.duration)
            #endif
            ZStack(alignment: .topLeading) {
                if reduceMotion {
                    cover(snapshot.outgoing, MixScene.Box(slot), 1)
                    cover(snapshot.incoming, MixScene.Box(slot), elapsed / snapshot.duration)
                } else {
                    scene(elapsed, layout, description)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .clipped()
        }
        .onAppear { MixStallTrace.shared.event("scene.appear") }
        .onDisappear { MixStallTrace.shared.event("scene.disappear") }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(announcement(description)))
        .accessibilityIdentifier("openfy.mix.scene")
        .task(id: snapshot.outgoing.artwork) {
            if !reduceMotion { outTint = await ClayTint.extractHex(fromArtwork: snapshot.outgoing.artwork) }
        }
        .task(id: snapshot.incoming.artwork) {
            if !reduceMotion { inTint = await ClayTint.extractHex(fromArtwork: snapshot.incoming.artwork) }
        }
    }

    @ViewBuilder
    private func scene(_ elapsed: Double, _ layout: MixScene.Layout, _ description: MixScene.Description) -> some View {
        let state = MixScene.frameFor(arrangement, portrait, elapsed, snapshot.duration,
                                      MixScene.Box(slot), MixScene.Box(stage), stage.width)
        let front = MixScene.incomingInFront(arrangement, state.outgoingGain, state.incomingGain)
        cover(snapshot.outgoing, state.outgoing, state.outgoingOpacity)
            .zIndex(front ? 1 : 2)
        cover(snapshot.incoming, state.incoming, state.incomingOpacity)
            .zIndex(front ? 2 : 1)
        Group {
            caption(snapshot.outgoing, layout.leftCaption, layout.leftCaptionAlign,
                    role: layout.showRoles ? "player.mix.roleOut" : nil)
            caption(snapshot.incoming, layout.rightCaption, layout.rightCaptionAlign,
                    role: layout.showRoles ? "player.mix.roleIn" : nil)
            crossfader(description, elapsed, state.fader, layout.bridge)
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.55), radius: 3, y: 1)
        .opacity(state.captions)
        .zIndex(3)
    }

    private func cover(_ track: Track, _ box: MixScene.Box, _ opacity: Double) -> some View {
        // The corners of the player's cover, which takes its place at the end.
        ArtworkView(source: track.artwork, resolution: .large, cornerRadius: colors.radii.player)
            .shadow(color: .black.opacity(0.22), radius: 12, y: 5)
            #if os(macOS)
            // The fade of the exit must take the cover and its shadow as one image.
            .compositingGroup()
            #endif
            .placed(in: box)
            .opacity(opacity)
    }

    private func caption(_ track: Track, _ box: MixScene.Box, _ align: MixScene.CaptionAlign,
                         role: LocalizedStringKey?) -> some View {
        let text: TextAlignment = align == .center ? .center : (align == .start ? .leading : .trailing)
        let edge: HorizontalAlignment = align == .center ? .center : (align == .start ? .leading : .trailing)
        return VStack(alignment: edge, spacing: role == nil ? 0 : 3) {
            if let role {
                Text(role).appFont(.caption2.weight(.semibold)).opacity(0.8)
            }
            Text(track.title)
                .appFont(.subheadline.weight(.bold))
                .lineLimit(role == nil ? 1 : 2)
                .truncationMode(.tail)
                .layoutPriority(1)
            Text(track.artistLine).appFont(.caption).lineLimit(1).opacity(0.85)
        }
        .multilineTextAlignment(text)
        .minimumScaleFactor(0.75)
        .placed(in: box, alignment: Alignment(horizontal: edge, vertical: .center))
    }

    private func crossfader(_ desc: MixScene.Description, _ elapsed: Double, _ progress: Double,
                            _ box: MixScene.Box) -> some View {
        let compact = box.height < 108
        return VStack(spacing: compact ? 1 : 4) {
            Text(desc.label == "automix" ? String(localized: "player.mix.labelAutomix")
                                         : String(localized: "player.mix.labelCrossfade"))
                .appFont(.caption.weight(.bold)).tracking(1.4).opacity(0.9)
            GeometryReader { proxy in
                let width = proxy.size.width
                let start = outTint.map { Color(openfyHex: $0) } ?? .pink
                let end = inTint.map { Color(openfyHex: $0) } ?? .cyan
                ZStack {
                    Capsule()
                        .fill(LinearGradient(colors: [start, end], startPoint: .leading, endPoint: .trailing))
                        .overlay(Capsule().fill(.white.opacity(0.32)))
                        .frame(height: 4)
                    HStack {
                        Rectangle().frame(width: 2, height: 12)
                        Spacer()
                        Rectangle().frame(width: 2, height: 12)
                    }.opacity(0.8)
                    Capsule().fill(.white)
                        .overlay(Capsule().stroke(.black.opacity(0.2), lineWidth: 1))
                        .frame(width: 10, height: compact ? 16 : 22)
                        .shadow(color: .black.opacity(0.45), radius: 4, y: 2)
                        .position(x: 5 + max(0, width - 10) * progress, y: proxy.size.height / 2)
                }
                .frame(width: width, height: proxy.size.height)
            }
            .frame(height: compact ? 16 : 22)
            #if os(macOS)
            Text(figure(desc, seconds: snapshot.duration - elapsed))
                .appFont(compact ? .title3.weight(.bold) : .title.weight(.bold)).monospacedDigit()
            Text(note(desc)).appFont(.caption.weight(.medium)).opacity(0.9)
            #else
            if desc.label != "automix" {
                Text(figure(desc, seconds: snapshot.duration - elapsed))
                    .appFont(compact ? .title3.weight(.bold) : .title.weight(.bold)).monospacedDigit()
                Text(note(desc)).appFont(.caption.weight(.medium)).opacity(0.9)
            }
            #endif
        }
        .lineLimit(1)
        .minimumScaleFactor(0.65)
        .padding(.horizontal, portrait ? 5 : 12)
        .placed(in: box)
    }

    private func figure(_ desc: MixScene.Description, seconds: Double, accessible: Bool = false) -> String {
        if let from = desc.figure.from, let to = desc.figure.to {
            let a = String(format: "%.0f", from), b = String(format: "%.0f", to)
            return a == b ? String(format: String(localized: "player.mix.bpm"), a)
                          : String(format: String(localized: "player.mix.bpmChange"), a, b)
        }
        let format = accessible ? String(localized: "player.mix.a11ySeconds") : String(localized: "player.mix.seconds")
        return String(format: format, MixScene.mixSeconds(seconds))
    }

    private func note(_ desc: MixScene.Description) -> String {
        switch desc.note.kind {
        case "key": return String(format: String(localized: "player.mix.key"), desc.note.key ?? "")
        case "keyChange":
            return String(format: String(localized: "player.mix.keyChange"), desc.note.from ?? "", desc.note.to ?? "")
        case "tempoSync": return String(localized: "player.mix.tempoSync")
        case "automix": return String(localized: "player.mix.noteAutomix")
        default: return String(localized: "player.mix.noteCrossfade")
        }
    }

    private func announcement(_ desc: MixScene.Description) -> String {
        let mode = desc.label == "automix" ? String(localized: "player.mix.modeAutomix")
                                           : String(localized: "player.mix.modeCrossfade")
        let base = String(format: String(localized: "player.mix.a11y"), mode,
                      figure(desc, seconds: snapshot.duration, accessible: true), note(desc))
        return base + ", " + String(format: String(localized: "player.mix.a11yTracks"), snapshot.outgoing.title, snapshot.incoming.title)
    }
}

/// Render below the controls, independently of the artwork stage and its anchors.
struct MixCrossBackground: View {
    let snapshot: MixSceneSnapshot
    let frozen: Double?

    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scenePhase
    @State private var clock = MixVisualClock()

    var body: some View {
        #if os(macOS)
        let timelinePaused = frozen != nil || scenePhase != .active
        #else
        let timelinePaused = frozen != nil || scenePhase == .background
        #endif
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: timelinePaused)) { _ in
            let elapsed = frozen.map { $0 * snapshot.duration } ?? clock.sample(snapshot)
            beams(elapsed, MixScene.beamIntensity(elapsed, snapshot.duration))
        }
        .allowsHitTesting(false)
    }

    private struct Beam {
        let anchor, angle, swing, drift, period, offset: Double
    }

    private static let lights = [
        Beam(anchor: 0.14, angle: -14, swing: 3, drift: 0.04, period: 14, offset: 0),
        Beam(anchor: 0.38, angle: 10, swing: 3, drift: -0.04, period: 17, offset: 1.4),
        Beam(anchor: 0.64, angle: -12, swing: 2.8, drift: 0.035, period: 15, offset: 2.9),
        Beam(anchor: 0.86, angle: 16, swing: 3.2, drift: -0.035, period: 19, offset: 4.3)
    ]

    private func beams(_ elapsed: Double, _ intensity: Double) -> some View {
        let light = scheme == .light
        return Canvas { context, size in
            let bounds = Path(CGRect(origin: .zero, size: size))
            if light { context.fill(bounds, with: .color(.black.opacity(0.62 * intensity))) }
            context.fill(bounds, with: .color(.black.opacity(MixScene.veilOpacity * intensity)))
            let glow = Color.white.opacity(MixScene.beamAlpha * intensity)
            let gradient = Gradient(colors: [.clear, glow, .clear])
            let half = size.width * 0.22
            let span = hypot(size.width, size.height)
            let rect = CGRect(x: -half, y: -span, width: half * 2, height: span * 2)
            for beam in Self.lights {
                let wave = sin(elapsed * (2 * Double.pi / beam.period) + beam.offset)
                var layer = context
                layer.translateBy(x: size.width * (beam.anchor + wave * beam.drift), y: size.height / 2)
                layer.rotate(by: .degrees(beam.angle + wave * beam.swing))
                layer.fill(Path(rect), with: .linearGradient(gradient, startPoint: CGPoint(x: -half, y: 0),
                                                             endPoint: CGPoint(x: half, y: 0)))
            }
        }
    }
}
