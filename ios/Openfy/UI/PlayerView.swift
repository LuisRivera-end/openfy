import SwiftUI

/// Full-screen player sheet with large artwork, scrubber, transport controls, and error state.
struct PlayerView: View {
    @EnvironmentObject private var playback: PlaybackController
    @EnvironmentObject private var library: LibraryRepository
    @Environment(\.openfyColors) private var colors
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var isScrubbing = false
    @State private var scrubPosition: Double = 0
    @State private var favoriteFeedbackCount = 0
    @State private var actionErrorMessage: String?
    @State private var isLyricsPresented = false

    private var errorMessage: String? {
        if case let .failed(message) = playback.status {
            return message
        }
        return nil
    }

    private var safeDuration: Double {
        max(playback.duration, 0)
    }

    private var displayedPosition: Double {
        let raw = isScrubbing ? scrubPosition : playback.position
        return min(max(raw, 0), max(safeDuration, raw))
    }

    private var remainingTimeText: String {
        guard safeDuration > 0 else { return "0:00" }
        let remaining = max(safeDuration - displayedPosition, 0)
        return "-\(Theme.TimeFormat.mmss(remaining))"
    }

    private var sliderBinding: Binding<Double> {
        Binding(
            get: {
                let upper = max(safeDuration, 1)
                let current = isScrubbing ? scrubPosition : playback.position
                return min(max(current, 0), upper)
            },
            set: { newValue in
                scrubPosition = newValue
            }
        )
    }

    var body: some View {
        GeometryReader { proxy in
            ScrollView(showsIndicators: false) {
                if let track = playback.current {
                    VStack(spacing: Theme.Spacing.lg) {
                        topBar(album: track.album)

                        Spacer(minLength: Theme.Spacing.xs)

                        ArtworkView(
                            source: track.artwork,
                            resolution: .large,
                            cornerRadius: colors.radii.player
                        )
                        .frame(maxWidth: 320)
                        .padding(.horizontal, Theme.Spacing.sm)

                        HStack(alignment: .center, spacing: Theme.Spacing.sm) {
                            VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                                Text(track.title)
                                    .font(Theme.Typography.playerTitle)
                                    .foregroundStyle(colors.text)
                                    .multilineTextAlignment(.leading)

                                if !track.artistLine.isEmpty {
                                    Text(track.artistLine)
                                        .font(Theme.Typography.playerArtist)
                                        .foregroundStyle(colors.textMuted)
                                        .multilineTextAlignment(.leading)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)

                            Button {
                                isLyricsPresented = true
                            } label: {
                                Image(systemName: "quote.bubble")
                                    .font(.title2)
                                    .foregroundStyle(colors.textMuted)
                                    .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Ver letra")

                            let isFavorite = library.favoriteIds.contains(track.songId)
                            Button {
                                toggleFavorite(for: track)
                            } label: {
                                Image(systemName: isFavorite ? "heart.fill" : "heart")
                                    .font(.title2)
                                    .foregroundStyle(isFavorite ? colors.accent : colors.textMuted)
                                    .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(isFavorite ? "Quitar de favoritas" : "Añadir a favoritas")
                            .sensoryFeedback(.selection, trigger: favoriteFeedbackCount)
                        }

                        if let errorMessage {
                            errorBanner(message: errorMessage)
                        }

                        scrubberSection

                        transportControls

                        Spacer(minLength: Theme.Spacing.md)
                    }
                    .padding(.horizontal, Theme.Spacing.lg)
                    .padding(.top, Theme.Spacing.sm)
                    .padding(.bottom, Theme.Spacing.lg)
                    .frame(minHeight: proxy.size.height)
                }
            }
        }
        .background(OpenfyScreenBackground())
        .sheet(isPresented: $isLyricsPresented) {
            LyricsView()
        }
        .onChange(of: playback.current?.songId) { _, _ in
            isScrubbing = false
        }
        .alert(
            "No se pudo guardar",
            isPresented: Binding(
                get: { actionErrorMessage != nil },
                set: { if !$0 { actionErrorMessage = nil } }
            )
        ) {
            Button("Aceptar", role: .cancel) {}
        } message: {
            Text(actionErrorMessage ?? "")
        }
    }

    private func toggleFavorite(for track: Track) {
        do {
            if library.song(id: track.songId) != nil || track.isLocal {
                try library.toggleFavorite(id: track.songId)
            } else {
                let song = YouTubeSong(
                    videoId: track.videoId,
                    title: track.title,
                    artists: track.artists,
                    album: track.album,
                    artwork: track.artwork,
                    duration: track.duration
                )
                try library.toggleFavorite(song)
            }
            favoriteFeedbackCount += 1
        } catch {
            actionErrorMessage = libraryErrorMessage(error)
        }
    }

    private func topBar(album: String?) -> some View {
        HStack {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(colors.text)
                    .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Cerrar")

            Spacer()

            Text(album.flatMap { $0.isEmpty ? nil : $0 } ?? "Reproduciendo")
                .font(Theme.Typography.caption.weight(.semibold))
                .foregroundStyle(colors.textMuted)
                .lineLimit(1)

            Spacer()

            Color.clear
                .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                .accessibilityHidden(true)
        }
    }

    private func errorBanner(message: String) -> some View {
        HStack(spacing: Theme.Spacing.xs) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.subheadline)
                .accessibilityHidden(true)
            Text(message)
                .font(Theme.Typography.caption)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .foregroundStyle(colors.danger)
        .padding(Theme.Spacing.sm)
        .openfySurface(.surface, cornerRadius: colors.radii.card)
        .overlay(
            RoundedRectangle(cornerRadius: colors.radii.card, style: .continuous)
                .strokeBorder(colors.danger.opacity(0.45), lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
    }

    private var scrubberSection: some View {
        VStack(spacing: Theme.Spacing.xxs) {
            Slider(value: sliderBinding, in: 0...max(safeDuration, 1)) { editing in
                if editing {
                    scrubPosition = playback.position
                    isScrubbing = true
                } else {
                    isScrubbing = false
                    playback.seek(to: scrubPosition)
                }
            }
            .disabled(safeDuration <= 0)
            .tint(colors.accent)
            .accessibilityLabel("Posición de reproducción")
            .accessibilityValue(
                "\(Theme.TimeFormat.mmss(displayedPosition)) de \(Theme.TimeFormat.mmss(safeDuration))"
            )

            HStack {
                Text(Theme.TimeFormat.mmss(displayedPosition))
                Spacer()
                Text(remainingTimeText)
            }
            .font(Theme.Typography.duration)
            .foregroundStyle(colors.textMuted)
            .accessibilityHidden(true)
        }
    }

    private var shuffleAccessibilityValue: String {
        switch playback.shuffleMode {
        case .off: return "Desactivado"
        case .shuffle: return "Activado"
        case .smart: return "Inteligente"
        }
    }

    private var shuffleButton: some View {
        let mode = playback.shuffleMode
        let isActive = mode != .off
        return Button {
            playback.cycleShuffleMode()
        } label: {
            VStack(spacing: 3) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: "shuffle")
                        .font(.title3.weight(isActive ? .semibold : .regular))
                        .foregroundStyle(isActive ? colors.accentText : colors.textMuted)

                    if mode == .smart {
                        Image(systemName: "sparkles")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(colors.accentText)
                            .offset(x: 7, y: -6)
                            .accessibilityHidden(true)
                    }
                }

                Circle()
                    .fill(isActive ? colors.accentText : .clear)
                    .frame(width: 4, height: 4)
                    .accessibilityHidden(true)
            }
            .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Aleatorio")
        .accessibilityValue(shuffleAccessibilityValue)
        .accessibilityHint("Cambia entre desactivado, activado e inteligente")
        .sensoryFeedback(.selection, trigger: playback.shuffleMode)
    }

    private var transportControls: some View {
        HStack(spacing: Theme.Spacing.md) {
            shuffleButton

            Spacer(minLength: 0)

            Button {
                playback.previous()
            } label: {
                Image(systemName: "backward.fill")
                    .font(.title2)
                    .foregroundStyle(colors.text)
                    .frame(width: 52, height: 52)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Anterior")

            Button {
                playback.togglePlayPause()
            } label: {
                ZStack {
                    if playback.status == .loading {
                        ProgressView()
                            .tint(colors.onAccent)
                    } else {
                        Image(systemName: playback.status == .playing ? "pause.fill" : "play.fill")
                            .font(.title2.weight(.bold))
                            .foregroundStyle(colors.onAccent)
                            .offset(x: playback.status == .playing ? 0 : 2)
                    }
                }
                .frame(width: 68, height: 68)
                .openfySurface(.pebble)
                .contentShape(Circle())
            }
            .buttonStyle(PlayPauseCircleButtonStyle(reduceMotion: reduceMotion))
            .accessibilityLabel(playback.isPlaying ? "Pausar" : "Reproducir")
            .accessibilityValue(playback.status == .loading ? "Cargando" : "")

            Button {
                playback.next()
            } label: {
                Image(systemName: "forward.fill")
                    .font(.title2)
                    .foregroundStyle(
                        playback.hasNext
                            ? colors.text
                            : colors.textMuted.opacity(0.35)
                    )
                    .frame(width: 52, height: 52)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!playback.hasNext)
            .accessibilityLabel("Siguiente")

            Spacer(minLength: 0)

            Color.clear
                .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                .accessibilityHidden(true)
        }
        .padding(.top, Theme.Spacing.xs)
    }
}

private struct PlayPauseCircleButtonStyle: ButtonStyle {
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.94 : 1)
            .opacity(configuration.isPressed ? 0.9 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
