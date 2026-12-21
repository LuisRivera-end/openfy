import SwiftUI

/// The video stays mounted while the user scrolls into the queue. Only the grid
/// is lazy, so scrolling back never restarts the stream or the first-frame timer.
struct MusicVideoScroll<Content: View>: View {
    let size: CGSize
    var insets = EdgeInsets()
    let toggle: Int
    @Binding var revealed: Bool
    @ViewBuilder let content: () -> Content

    @EnvironmentObject private var playback: PlaybackController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Namespace private var viewport

    private struct Visibility: PreferenceKey {
        static var defaultValue: Bool { false }
        static func reduce(value: inout Bool, nextValue: () -> Bool) { value = nextValue() }
    }

    var body: some View {
        ScrollViewReader { reader in
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    content()
                        .frame(width: size.width)
                        .frame(minHeight: size.height)
                        .id("stage")
                        .background {
                            GeometryReader { proxy in
                                let offset = -proxy.frame(in: .named(viewport)).minY
                                Color.clear.preference(key: Visibility.self, value:
                                    MusicVideoSync.queueRevealed(offset: offset, height: size.height))
                            }
                        }
                    Color.white.opacity(0.1).frame(height: 1).id("queue")
                    queue { scroll(reader, toQueue: false) }
                }
            }
            .coordinateSpace(name: viewport)
            .onPreferenceChange(Visibility.self) { revealed = $0 }
            .onChange(of: toggle) { _, _ in scroll(reader, toQueue: !revealed) }
            .onDisappear { revealed = false }
        }
    }

    private func scroll(_ reader: ScrollViewProxy, toQueue: Bool) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) {
            let anchor = UnitPoint(x: 0.5, y: 1 - MusicVideoSync.revealFraction)
            reader.scrollTo(toQueue ? "queue" : "stage", anchor: toQueue ? anchor : .top)
        }
    }

    private func queue(close: @escaping () -> Void) -> some View {
        let items = playback.upcoming
        let count = typeSize.isAccessibilitySize ? 1 : MusicVideoSync.columns(width: size.width)
        let columns = Array(repeating: GridItem(.flexible(), spacing: 16, alignment: .top), count: count)
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("A continuación").openfyFont(.titleSmall).fontWeight(.semibold)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button(action: close) {
                    Image(systemName: "xmark").frame(width: 44, height: 44).contentShape(Circle())
                }
                .accessibilityLabel("Cerrar cola")
                .accessibilityIdentifier("openfy.video.queue.close")
            }
            if items.isEmpty {
                Text("No hay más canciones en la cola").openfyFont(.bodyMedium)
            }
            LazyVGrid(columns: columns, spacing: 20) {
                ForEach(items) { item in
                    MusicVideoQueueCard(item: item, first: item.id == items.first?.id,
                                        last: item.id == items.last?.id, close: close)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.leading, insets.leading)
        .padding(.trailing, insets.trailing)
        .padding(.top, 8)
        .padding(.bottom, insets.bottom + 20)
        .frame(maxWidth: .infinity, minHeight: size.height * MusicVideoSync.revealFraction, alignment: .topLeading)
        .foregroundStyle(.white)
        .background(Color(white: 0.065))
        .buttonStyle(.plain)
    }
}

private struct MusicVideoQueueCard: View {
    let item: QueueItem
    let first: Bool
    let last: Bool
    let close: () -> Void
    @EnvironmentObject private var playback: PlaybackController
    @EnvironmentObject private var video: MusicVideoPlayer
    @Environment(\.scenePhase) private var phase

    var body: some View {
        let track = item.track
        let card = video.queueCard(track)
        VStack(spacing: 6) {
            Button(action: play) {
                ZStack {
                    if let id = card.videoId {
                        ArtworkView(source: "https://i.ytimg.com/vi/\(id)/hqdefault.jpg",
                                    resolution: .sized(320), cornerRadius: 10, aspectRatio: 16.0 / 9)
                    } else {
                        Color.white.opacity(0.07).aspectRatio(16.0 / 9, contentMode: .fit)
                            .overlay {
                                ArtworkView(source: track.artwork, resolution: .sized(200), cornerRadius: 8)
                                    .padding(.vertical, 10)
                            }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(alignment: .topLeading) {
                    if card.kind == .audio {
                        Label("Solo audio", systemImage: "music.note")
                            .openfyFont(.labelSmall).padding(6).background(.black.opacity(0.75), in: Capsule())
                            .padding(8)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if let duration = track.duration, duration.isFinite, duration > 0 {
                        Text(Theme.TimeFormat.mmss(duration)).openfyFont(.labelSmall, monospacedDigits: true)
                            .padding(5).background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 5))
                            .padding(8)
                    }
                }
            }
            .accessibilityLabel(Text(track.title))
            .accessibilityValue(card.kind == .audio ? Text("Solo audio") : Text(track.artistLine))
            HStack {
                Button(action: play) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(track.title).openfyFont(.titleSmall).fontWeight(.semibold).lineLimit(2)
                        Text(track.artistLine).openfyFont(.bodySmall).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .multilineTextAlignment(.leading)
                    .contentShape(Rectangle())
                }
                .accessibilityHidden(true)
                Menu {
                    Button("Subir", systemImage: "arrow.up") { move(down: false) }.disabled(first)
                    Button("Bajar", systemImage: "arrow.down") { move(down: true) }.disabled(last)
                    Button("Quitar de la cola", systemImage: "minus.circle", role: .destructive) {
                        playback.removeUpcoming(id: item.id)
                    }
                } label: {
                    Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(Circle())
                }
                .accessibilityLabel("Opciones de la canción")
            }
        }
        .task(id: phase) {
            guard phase == .active else { return }
            await video.resolveVisible(track)
        }
    }

    private func play() {
        playback.jump(toEntry: item.id)
        close()
    }

    private func move(down: Bool) {
        guard let offset = playback.upcoming.firstIndex(where: { $0.id == item.id }) else { return }
        playback.moveUpcoming(fromOffsets: IndexSet(integer: offset), toOffset: offset + (down ? 2 : -1))
    }
}
