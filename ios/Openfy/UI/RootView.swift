import SwiftUI

/// Root navigation shell hosting SearchView, detail drill-down, persistent mini player, and full player sheet.
struct RootView: View {
    let makeDetail: @MainActor (DetailModel.Target) -> DetailModel

    @EnvironmentObject private var playback: PlaybackController
    @State private var isPlayerPresented = false

    init(makeDetail: @escaping @MainActor (DetailModel.Target) -> DetailModel) {
        self.makeDetail = makeDetail
    }

    var body: some View {
        NavigationStack {
            SearchView()
                .navigationDestination(for: DetailModel.Target.self) { target in
                    DetailView(model: makeDetail(target))
                }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if playback.current != nil {
                MiniPlayerView {
                    isPlayerPresented = true
                }
            }
        }
        .sheet(isPresented: $isPlayerPresented) {
            PlayerView()
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .presentationBackground(Theme.Colors.background)
        }
        .onChange(of: playback.current == nil) { _, isEmpty in
            if isEmpty {
                isPlayerPresented = false
            }
        }
        .preferredColorScheme(.dark)
        .tint(Theme.Colors.accent)
    }
}
