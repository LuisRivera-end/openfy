import SwiftUI

/// Interactive progress scrubber that renders a gentle traveling sine wave while playing
/// and smoothly flattens to a straight capsule when paused, scrubbing, or under Reduce Motion.
struct WavyProgress: View {
    let position: Double
    let duration: Double
    let isPlaying: Bool
    var compact: Bool = false
    var showTimestamps: Bool = true
    let onSeek: (Double) -> Void

    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.scenePhase) private var scenePhase
    #if os(macOS)
    @Environment(\.locale) private var locale
    @State private var isHovering = false
    @FocusState private var isFocused: Bool
    #endif

    @State private var dragFraction: CGFloat?
    @State private var waveRunning = false
    @State private var tracker = WavyPhaseTracker()

    private var isDragging: Bool { dragFraction != nil }

    private var waveActive: Bool {
        isPlaying && !isDragging && duration > 0 && !reduceMotion && scenePhase == .active
    }

    private var shownFraction: CGFloat {
        if let dragFraction {
            return min(1, max(0, dragFraction))
        }
        guard duration > 0, position.isFinite else { return 0 }
        return CGFloat(min(1, max(0, position / duration)))
    }

    private var shownTime: Double {
        guard duration > 0 else { return 0 }
        return Double(shownFraction) * duration
    }

    var body: some View {
        VStack(spacing: compact ? 0 : 2) {
            GeometryReader { bounds in
                let width = max(1, bounds.size.width)
                let fraction = shownFraction
                let isRTL = layoutDirection == .rightToLeft
                let markerX = isRTL ? width * (1 - fraction) : width * fraction

                ZStack(alignment: .leading) {
                    TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !waveRunning)) { context in
                        #if os(macOS)
                        // The elapsed time is part of the drawing. As a separate text, a busy window could show it
                        // several frames before the wave.
                        Canvas { canvas, size in
                            let state = tracker.sample(
                                at: context.date.timeIntervalSinceReferenceDate,
                                waveActive: waveActive,
                                reduceMotion: reduceMotion
                            )
                            drawTrack(
                                in: &canvas,
                                size: CGSize(width: size.width, height: 44),
                                fraction: fraction,
                                amplitude: state.amplitude,
                                phase: state.phase,
                                isRTL: isRTL
                            )
                            if let time = canvas.resolveSymbol(id: 0) {
                                canvas.draw(time, at: CGPoint(x: isRTL ? size.width : 0, y: Self.timestampTop(compact: compact)),
                                            anchor: isRTL ? .topTrailing : .topLeading)
                            }
                        } symbols: {
                            if showTimestamps { elapsedTime.tag(0) }
                        }
                        #else
                        Canvas { canvas, size in
                            let state = tracker.sample(
                                at: context.date.timeIntervalSinceReferenceDate,
                                waveActive: waveActive,
                                reduceMotion: reduceMotion
                            )
                            drawTrack(
                                in: &canvas,
                                size: size,
                                fraction: fraction,
                                amplitude: state.amplitude,
                                phase: state.phase,
                                isRTL: isRTL
                            )
                        }
                        #endif
                    }
                    #if os(macOS)
                    .frame(width: width, height: 72)
                    .frame(width: width, height: 44, alignment: .top)
                    .allowsHitTesting(false)
                    #endif

                    #if os(macOS)
                    if (isDragging || isHovering || isFocused) && duration > 0 {
                        Circle()
                            .fill(colors.overlay)
                            .frame(width: isDragging ? 13 : 11, height: isDragging ? 13 : 11)
                            .shadow(color: colors.scrim.opacity(0.35), radius: 3, y: 1)
                            .position(x: min(max(6, markerX), width - 6), y: bounds.size.height / 2)
                            .transition(reduceMotion ? .identity : .scale.combined(with: .opacity))
                    }
                    #else
                    if isDragging && duration > 0 {
                        Circle()
                            .fill(colors.overlay)
                            .frame(width: 12, height: 12)
                            .position(x: min(max(6, markerX), width - 6), y: bounds.size.height / 2)
                            .transition(reduceMotion ? .identity : .scale.combined(with: .opacity))
                    }
                    #endif
                }
                .overlay(alignment: .topLeading) {
                    if isDragging && duration > 0 && !reduceMotion {
                        let pillWidth: CGFloat = 52
                        let clampedX = min(max(0, markerX - pillWidth / 2), max(0, width - pillWidth))
                        Text(Theme.TimeFormat.mmss(shownTime))
                            .openfyFont(.labelSmall, monospacedDigits: true)
                            .foregroundStyle(colors.scrim)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(colors.overlay, in: Capsule())
                            .offset(x: clampedX, y: -14)
                            .allowsHitTesting(false)
                            .transition(.opacity.combined(with: .scale(scale: 0.88)))
                    }
                }
                .frame(width: width, height: 44)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { drag in
                            guard duration > 0 else { return }
                            let raw = min(1, max(0, drag.location.x / width))
                            let next = isRTL ? 1 - raw : raw
                            dragFraction = next
                        }
                        .onEnded { drag in
                            guard duration > 0 else {
                                dragFraction = nil
                                return
                            }
                            let raw = min(1, max(0, drag.location.x / width))
                            let finalFraction = isRTL ? 1 - raw : raw
                            dragFraction = nil
                            onSeek(Double(finalFraction) * duration)
                        }
                )
            }
            .frame(height: 44)
            #if os(macOS)
            .overlay {
                if isFocused {
                    RoundedRectangle(cornerRadius: colors.radii.control, style: .continuous)
                        .strokeBorder(colors.focus, lineWidth: 2)
                        .padding(.vertical, 8)
                }
            }
            .onHover { isHovering = $0 }
            .focusable()
            .focusEffectDisabled()
            .focused($isFocused)
            .onKeyPress(.leftArrow) {
                seekBy(layoutDirection == .rightToLeft ? 10 : -10)
            }
            .onKeyPress(.rightArrow) {
                seekBy(layoutDirection == .rightToLeft ? -10 : 10)
            }
            .onKeyPress(.home) {
                guard duration > 0 else { return .ignored }
                onSeek(0)
                return .handled
            }
            .onKeyPress(.end) {
                guard duration > 0 else { return .ignored }
                onSeek(duration)
                return .handled
            }
            #endif
            .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.84), value: isDragging)

            if showTimestamps {
                HStack {
                    #if os(macOS)
                    // Only keeps its place: the canvas draws it.
                    Text(Theme.TimeFormat.mmss(shownTime)).hidden()
                    #else
                    Text(Theme.TimeFormat.mmss(shownTime))
                    #endif
                    Spacer(minLength: 8)
                    Text(Theme.TimeFormat.mmss(duration))
                }
                .openfyFont(.labelSmall, monospacedDigits: true)
                .foregroundStyle(colors.text.opacity(0.76))
                .padding(.top, -6)
            }
        }
        .onAppear {
            waveRunning = waveActive
            if !waveActive {
                tracker.snapFlat()
            }
        }
        .task(id: waveActive) {
            if waveActive {
                waveRunning = true
            } else if reduceMotion || scenePhase != .active || !tracker.hasAmplitude {
                tracker.snapFlat()
                waveRunning = false
            } else {
                // Keep ticking briefly so the wave eases smoothly back to a flat bar.
                waveRunning = true
                do {
                    try await Task.sleep(for: .milliseconds(260))
                } catch {
                    return
                }
                tracker.snapFlat()
                waveRunning = false
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Posición de reproducción")
        #if os(macOS)
        .accessibilityValue(Self.accessibleProgressValue(position: shownTime, duration: duration, locale: locale))
        #else
        .accessibilityValue("\(Theme.TimeFormat.mmss(shownTime)) de \(Theme.TimeFormat.mmss(duration))")
        #endif
        .accessibilityAdjustableAction { direction in
            guard duration > 0 else { return }
            let delta: Double = direction == .increment ? 10 : -10
            let target = min(duration, max(0, shownTime + delta))
            onSeek(target)
        }
    }

    #if os(macOS)
    private func seekBy(_ delta: Double) -> KeyPress.Result {
        guard duration > 0 else { return .ignored }
        let target = min(duration, max(0, shownTime + delta))
        onSeek(target)
        return .handled
    }

    static func accessibleDuration(_ seconds: Double, locale: Locale = Locale(identifier: "es")) -> String {
        let total = seconds.isFinite && seconds > 0 ? Int(seconds.rounded(.down)) : 0
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        let english = locale.language.languageCode?.identifier == "en"
        var parts: [String] = []
        if hours > 0 {
            parts.append(english ? (hours == 1 ? "1 hour" : "\(hours) hours")
                                 : (hours == 1 ? "1 hora" : "\(hours) horas"))
        }
        if minutes > 0 || (hours > 0 && secs > 0) {
            parts.append(english ? (minutes == 1 ? "1 minute" : "\(minutes) minutes")
                                 : (minutes == 1 ? "1 minuto" : "\(minutes) minutos"))
        }
        if secs > 0 || parts.isEmpty {
            parts.append(english ? (secs == 1 ? "1 second" : "\(secs) seconds")
                                 : (secs == 1 ? "1 segundo" : "\(secs) segundos"))
        }
        if parts.count == 1 { return parts[0] }
        if parts.count == 2 { return english ? "\(parts[0]) and \(parts[1])" : "\(parts[0]) y \(parts[1])" }
        return english ? "\(parts[0]), \(parts[1]), and \(parts[2])" : "\(parts[0]), \(parts[1]) y \(parts[2])"
    }

    static func accessibleProgressValue(position: Double, duration: Double, locale: Locale = Locale(identifier: "es")) -> String {
        let english = locale.language.languageCode?.identifier == "en"
        let current = accessibleDuration(position, locale: locale)
        let total = accessibleDuration(duration, locale: locale)
        return english ? "\(current) of \(total)" : "\(current) de \(total)"
    }
    #endif

    #if os(macOS)
    private var elapsedTime: some View {
        Text(Theme.TimeFormat.mmss(shownTime))
            .openfyFont(.labelSmall, monospacedDigits: true)
            .foregroundStyle(colors.text.opacity(0.76))
    }

    /// Where the row of times starts under the 44 points of the bar.
    private static func timestampTop(compact: Bool) -> CGFloat { 44 + (compact ? 0 : 2) - 6 }
    #endif

    private func drawTrack(
        in context: inout GraphicsContext,
        size: CGSize,
        fraction: CGFloat,
        amplitude: CGFloat,
        phase: CGFloat,
        isRTL: Bool
    ) {
        let thickness: CGFloat = isDragging ? 7.5 : 3.5
        let centerY = size.height / 2
        let top = centerY - thickness / 2
        let corner = CGSize(width: thickness / 2, height: thickness / 2)

        let trackRect = CGRect(x: 0, y: top, width: size.width, height: thickness)
        context.fill(
            Path(roundedRect: trackRect, cornerSize: corner),
            with: .color(colors.textMuted.opacity(0.55))
        )

        let marker = size.width * min(1, max(0, fraction))
        guard marker > 0 else { return }

        if amplitude > 0.02 && marker > 6 {
            let ampPx = 2.2 * amplitude
            let wavelength: CGFloat = 22
            let step: CGFloat = 2
            let startX: CGFloat = isRTL ? size.width : 0
            let direction: CGFloat = isRTL ? -1 : 1

            var path = Path()
            let startTaper = min(1, max(0, marker / 8))
            path.move(to: CGPoint(x: startX, y: centerY + ampPx * startTaper * sin(phase)))

            var distance: CGFloat = 0
            while distance < marker {
                distance = min(marker, distance + step)
                let x = startX + direction * distance
                let endTaper = min(1, max(0, (marker - distance) / 8))
                let angle = phase + (distance / wavelength) * (2 * .pi)
                let y = centerY + ampPx * endTaper * sin(angle)
                path.addLine(to: CGPoint(x: x, y: y))
            }

            context.stroke(
                path,
                with: .color(colors.overlay),
                style: StrokeStyle(lineWidth: thickness, lineCap: .round, lineJoin: .round)
            )
        } else {
            let fromX: CGFloat = isRTL ? size.width - marker : 0
            let filledRect = CGRect(x: fromX, y: top, width: marker, height: thickness)
            context.fill(
                Path(roundedRect: filledRect, cornerSize: corner),
                with: .color(colors.overlay)
            )
        }
    }
}

/// Non-publishing phase & amplitude clock sampled only by `WavyProgress`'s Canvas.
private final class WavyPhaseTracker {
    private var lastTimestamp: TimeInterval?
    private var phase: CGFloat = 0
    private var amplitude: CGFloat = 0

    var hasAmplitude: Bool { amplitude > 0.005 }

    func snapFlat() {
        amplitude = 0
        lastTimestamp = nil
    }

    func sample(at timestamp: TimeInterval, waveActive: Bool, reduceMotion: Bool) -> (amplitude: CGFloat, phase: CGFloat) {
        if reduceMotion {
            amplitude = 0
            lastTimestamp = nil
            return (0, phase)
        }

        let dt: CGFloat
        if let last = lastTimestamp {
            dt = CGFloat(min(0.1, max(0, timestamp - last)))
        } else {
            dt = 0
        }
        lastTimestamp = timestamp

        let target: CGFloat = waveActive ? 1 : 0
        let rate: CGFloat = 4.6
        if amplitude < target {
            amplitude = min(target, amplitude + dt * rate)
        } else if amplitude > target {
            amplitude = max(target, amplitude - dt * rate)
        }

        if waveActive || amplitude > 0.01 {
            phase += dt * 4.5
            if phase > 200 * .pi {
                phase.formTruncatingRemainder(dividingBy: 2 * .pi)
            }
        }

        return (amplitude, phase)
    }
}
