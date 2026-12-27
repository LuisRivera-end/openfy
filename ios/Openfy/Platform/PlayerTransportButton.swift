import SwiftUI

struct PlayerTransportButton: View {
    let size: CGFloat
    let isPlaying: Bool
    let isLoading: Bool
    let action: () -> Void

    @Environment(\.openfyColors) private var playerColors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if playerColors.style == .clay {
                PlayCircleButton(
                    isPlaying: isPlaying,
                    size: size,
                    useClayPebble: true,
                    action: action
                )
            } else {
                Button {
                    action()
                } label: {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: size * 0.42, weight: .bold))
                        .foregroundStyle(playerColors.scrim)
                        .offset(x: isPlaying ? 0 : 1.5)
                        .frame(width: size, height: size)
                        .background(Circle().fill(playerColors.overlay))
                        .contentShape(Circle())
                }
                .buttonStyle(OpenfyPressButtonStyle())
                .accessibilityLabel(isPlaying ? "Pausar" : "Reproducir")
            }
        }
        // The ring can extend beyond the button without affecting transport layout or taps.
        .background {
            if isLoading && !reduceMotion {
                PlayerLoadingRing(color: playerColors.overlay, diameter: size + 8)
                    .allowsHitTesting(false)
            }
        }
        .accessibilityValue(isLoading ? "Cargando" : "")
    }
}

private struct PlayerLoadingRing: View {
    let color: Color
    let diameter: CGFloat

    @State private var spinning = false

    var body: some View {
        Circle()
            .trim(from: 0, to: 0.28)
            .stroke(color.opacity(0.85), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
            .frame(width: diameter, height: diameter)
            .rotationEffect(.degrees(spinning ? 360 : 0))
            .onAppear {
                withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) {
                    spinning = true
                }
            }
            .accessibilityHidden(true)
    }
}
