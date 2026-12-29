import SwiftUI

/// Pure volume and mute math shared by `VolumeControl` and `MacPlayerTests`.
enum VolumeControlLogic {
    static let defaultRememberedVolume: Float = 0.5
    static let keyboardStep: Float = 0.05

    static func isAvailable(state: RemoteState) -> Bool {
        state.volume != nil
    }

    static func normalized(_ value: Float) -> Float {
        guard value.isFinite else { return 0 }
        return min(1, max(0, value))
    }

    static func effectiveVolume(state: RemoteState) -> Float {
        guard let volume = state.volume else { return 0 }
        return state.muted ? 0 : normalized(volume)
    }

    static func iconName(volume: Float, isMuted: Bool) -> String {
        let level = isMuted ? 0 : normalized(volume)
        if level <= 0.001 { return "speaker.slash.fill" }
        if level < 0.34 { return "speaker.wave.1.fill" }
        if level < 0.67 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }

    static func step(_ current: Float, delta: Float) -> Float {
        normalized(normalized(current) + delta)
    }

    static func toggleMute(
        volume: Float,
        isMuted: Bool,
        remembered: Float
    ) -> (volume: Float, muted: Bool, remembered: Float) {
        let clamped = normalized(volume)
        let fallback = normalized(remembered) > 0.001 ? normalized(remembered) : defaultRememberedVolume
        if isMuted || clamped <= 0.001 {
            let restored = clamped > 0.001 ? clamped : fallback
            return (restored, false, restored)
        }
        return (clamped, true, clamped)
    }

    static func percentageLabel(volume: Float, isMuted: Bool, locale: Locale = Locale(identifier: "es")) -> String {
        let level = isMuted ? 0 : normalized(volume)
        if isMuted || level <= 0.001 {
            return PlayerText.localized("Silenciado", locale: locale)
        }
        let percent = Int((level * 100).rounded())
        let english = locale.language.languageCode?.identifier == "en"
        return english ? "\(percent)%" : "\(percent) %"
    }
}

/// App-level volume and mute control routed through `PlaybackIntent`.
/// Disappears automatically when the active target does not expose remote volume (such as iPhone).
struct VolumeControl: View {
    private let intent: PlaybackIntent
    private let link: LinkModel?
    private let playback: PlaybackController?
    private let sliderWidth: CGFloat

    init() {
        let mac = MacServices.shared
        self.intent = mac.intent
        self.link = mac.link
        self.playback = mac.services.playback
        self.sliderWidth = 88
    }

    init(intent: PlaybackIntent, sliderWidth: CGFloat = 88) {
        self.intent = intent
        self.link = nil
        self.playback = nil
        self.sliderWidth = sliderWidth
    }

    init(intent: PlaybackIntent, link: LinkModel, playback: PlaybackController, sliderWidth: CGFloat = 88) {
        self.intent = intent
        self.link = link
        self.playback = playback
        self.sliderWidth = sliderWidth
    }

    var body: some View {
        if let link, let playback, link.target == nil {
            LocalVolumeControl(intent: intent, playback: playback, sliderWidth: sliderWidth)
        } else {
            RemoteVolumeControl(intent: intent, sliderWidth: sliderWidth)
        }
    }
}

/// Observes only `PlaybackController`'s `@Published` `volume` and `isMuted`, so local track switches
/// and mixes never invalidate this control.
private struct LocalVolumeControl: View {
    let intent: PlaybackIntent
    @ObservedObject var playback: PlaybackController
    let sliderWidth: CGFloat

    var body: some View {
        VolumeControlBody(
            rawVolume: playback.volume,
            isTargetMuted: playback.isMuted,
            sliderWidth: sliderWidth,
            intent: intent
        )
    }
}

private struct RemoteVolumeControl: View {
    let intent: PlaybackIntent
    let sliderWidth: CGFloat

    var body: some View {
        let state = intent.state
        if VolumeControlLogic.isAvailable(state: state), let rawVolume = state.volume {
            VolumeControlBody(
                rawVolume: rawVolume,
                isTargetMuted: state.muted,
                sliderWidth: sliderWidth,
                intent: intent
            )
        }
    }
}

private struct VolumeControlBody: View {
    let rawVolume: Float
    let isTargetMuted: Bool
    let sliderWidth: CGFloat
    let intent: PlaybackIntent

    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.locale) private var locale

    @State private var rememberedVolume: Float = VolumeControlLogic.defaultRememberedVolume
    @State private var dragLevel: Float?
    @State private var isHovering = false
    @FocusState private var isSliderFocused: Bool

    var body: some View {
        let clamped = VolumeControlLogic.normalized(rawVolume)
        let effective = isTargetMuted ? 0 : clamped
        let shown = dragLevel ?? effective
        let isMuted = isTargetMuted || shown <= 0.001

        HStack(spacing: 6) {
            muteButton(volume: clamped, isMuted: isMuted)
            slider(shown: shown, isMuted: isMuted)
        }
        .onChange(of: rawVolume) { _, updated in
            let clean = VolumeControlLogic.normalized(updated)
            if clean > 0.001 {
                rememberedVolume = clean
            }
        }
        .onAppear {
            if clamped > 0.001 {
                rememberedVolume = clamped
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("openfy.player.volume")
    }

    private func muteButton(volume: Float, isMuted: Bool) -> some View {
        let symbol = VolumeControlLogic.iconName(volume: volume, isMuted: isMuted)
        let label = PlayerText.localized(isMuted ? "Activar sonido" : "Silenciar", locale: locale)
        return Button {
            let next = VolumeControlLogic.toggleMute(
                volume: volume,
                isMuted: isMuted,
                remembered: rememberedVolume
            )
            rememberedVolume = next.remembered
            if !next.muted, abs(next.volume - volume) > 0.001 {
                intent.perform(.volume(next.volume))
            }
            intent.perform(.mute(next.muted))
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(isMuted ? colors.text.opacity(0.58) : colors.text.opacity(0.88))
                .frame(width: 28, height: 28)
                .contentShape(Circle())
        }
        .buttonStyle(OpenfyPressButtonStyle())
        .help(label)
        .accessibilityLabel(Text(verbatim: label))
        .accessibilityValue(Text(verbatim: VolumeControlLogic.percentageLabel(volume: volume, isMuted: isMuted, locale: locale)))
        .accessibilityIdentifier("openfy.player.volume.mute")
    }

    private func slider(shown: Float, isMuted: Bool) -> some View {
        let isRTL = layoutDirection == .rightToLeft
        let fraction = CGFloat(VolumeControlLogic.normalized(shown))
        let showThumb = dragLevel != nil || isHovering || isSliderFocused

        return GeometryReader { proxy in
            let width = max(1, proxy.size.width)
            let thumbX = isRTL ? width * (1 - fraction) : width * fraction
            let fillWidth = width * fraction

            ZStack(alignment: isRTL ? .trailing : .leading) {
                Capsule()
                    .fill(colors.overlay.opacity(0.24))
                    .frame(height: dragLevel != nil || isHovering ? 5 : 4)

                Capsule()
                    .fill(colors.overlay)
                    .frame(width: max(0, fillWidth), height: dragLevel != nil || isHovering ? 5 : 4)

                if showThumb {
                    Circle()
                        .fill(colors.overlay)
                        .frame(width: dragLevel != nil ? 12 : 10, height: dragLevel != nil ? 12 : 10)
                        .shadow(color: colors.scrim.opacity(0.35), radius: 2, y: 1)
                        .position(x: min(max(6, thumbX), width - 6), y: proxy.size.height / 2)
                }
            }
            .frame(width: width, height: proxy.size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        let raw = Float(min(1, max(0, gesture.location.x / width)))
                        let next = isRTL ? 1 - raw : raw
                        dragLevel = next
                        applyVolume(next)
                    }
                    .onEnded { gesture in
                        let raw = Float(min(1, max(0, gesture.location.x / width)))
                        let next = isRTL ? 1 - raw : raw
                        dragLevel = nil
                        applyVolume(next)
                    }
            )
        }
        .frame(width: sliderWidth, height: 28)
        .overlay {
            if isSliderFocused {
                RoundedRectangle(cornerRadius: colors.radii.control, style: .continuous)
                    .strokeBorder(colors.focus, lineWidth: 2)
                    .padding(.vertical, 3)
            }
        }
        .onHover { isHovering = $0 }
        .focusable()
        .focusEffectDisabled()
        .focused($isSliderFocused)
        .onKeyPress(.leftArrow) {
            adjustBy(isRTL ? VolumeControlLogic.keyboardStep : -VolumeControlLogic.keyboardStep, from: shown)
        }
        .onKeyPress(.rightArrow) {
            adjustBy(isRTL ? -VolumeControlLogic.keyboardStep : VolumeControlLogic.keyboardStep, from: shown)
        }
        .onKeyPress(.upArrow) {
            adjustBy(VolumeControlLogic.keyboardStep, from: shown)
        }
        .onKeyPress(.downArrow) {
            adjustBy(-VolumeControlLogic.keyboardStep, from: shown)
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: showThumb)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Volumen")
        .accessibilityValue(Text(verbatim: VolumeControlLogic.percentageLabel(volume: shown, isMuted: isMuted, locale: locale)))
        .accessibilityAdjustableAction { direction in
            let delta = direction == .increment ? VolumeControlLogic.keyboardStep : -VolumeControlLogic.keyboardStep
            let next = VolumeControlLogic.step(shown, delta: delta)
            applyVolume(next)
        }
        .accessibilityIdentifier("openfy.player.volume.slider")
    }

    private func adjustBy(_ delta: Float, from current: Float) -> KeyPress.Result {
        let next = VolumeControlLogic.step(current, delta: delta)
        applyVolume(next)
        return .handled
    }

    private func applyVolume(_ level: Float) {
        let clamped = VolumeControlLogic.normalized(level)
        if clamped <= 0.001 {
            intent.perform(.mute(true))
        } else {
            rememberedVolume = clamped
            if isTargetMuted {
                intent.perform(.mute(false))
            }
            intent.perform(.volume(clamped))
        }
    }
}
