import SwiftUI

/// Swipe actions need individual List cells, including on pages with a custom header.
struct SongList<Rows: View>: View {
    var bottomInset: CGFloat = Theme.Spacing.xl
    @ViewBuilder let rows: () -> Rows

    var body: some View {
        List {
            rows()
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
        }
        .listStyle(.plain)
        .environment(\.defaultMinListRowHeight, 0)
        .scrollContentBackground(.hidden)
        .contentMargins(.bottom, bottomInset, for: .scrollContent)
    }
}

/// Reads the playing state in its own body, so a song change redraws this control and not the list around it.
struct PlayingScope<Content: View>: View {
    private let isPlaying: () -> Bool
    private let content: (Bool) -> Content

    init(_ isPlaying: @escaping () -> Bool, @ViewBuilder content: @escaping (Bool) -> Content) {
        self.isPlaying = isPlaying
        self.content = content
    }

    var body: some View { content(isPlaying()) }
}

struct SongSwipeActions: ViewModifier {
    @Environment(\.openfyColors) private var colors

    let canEnqueue: Bool
    let isFavorite: Bool
    let onEnqueue: () -> Void
    let onToggleFavorite: () -> Void

    func body(content: Content) -> some View {
        content
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button(action: onToggleFavorite) {
                    Label(isFavorite ? "Quitar de favoritas" : "Añadir a favoritas",
                          systemImage: isFavorite ? "heart.slash" : "heart")
                }
                .tint(colors.accent)
            }
            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                if canEnqueue {
                    Button(action: onEnqueue) {
                        Label("Añadir a la cola", systemImage: "text.badge.plus")
                    }
                    .tint(colors.accent)
                }
            }
    }
}

struct TrackSwipeActions: ViewModifier {
    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var playback: PlaybackController

    let track: Track

    func body(content: Content) -> some View {
        let favorite = library.favoriteIds.contains(track.songId)
        content.modifier(SongSwipeActions(
            canEnqueue: true, isFavorite: favorite,
            onEnqueue: { playback.userAddToQueue([track]) },
            onToggleFavorite: {
                Self.performSetFavorite(!favorite, track: track, library: library)
            }
        ))
    }

    @MainActor
    private static func performSetFavorite(_ desired: Bool, track: Track, library: LibraryRepository) {
        do {
            try library.setRemoteFavorite(desired, for: track)
        } catch {
            NoticeCenter.shared.fail("favorite", Alerts.failure(error)) { [weak library] in
                guard let library else { return }
                Self.performSetFavorite(desired, track: track, library: library)
            }
        }
    }
}
