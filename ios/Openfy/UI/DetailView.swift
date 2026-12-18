import SwiftUI

/// Thin detail dispatcher preserving the existing `DetailView(model:)` signature
/// while delegating artist and album pages to `UI/Detail/ArtistPage.swift` and `UI/Detail/AlbumPage.swift`.
struct DetailView: View {
    @StateObject private var model: DetailModel

    @MainActor
    init(model: @autoclosure @escaping @MainActor () -> DetailModel) {
        _model = StateObject(wrappedValue: model())
    }

    var body: some View {
        switch model.target {
        case .artist:
            ArtistDetailPage(model: model)
        case .album:
            AlbumDetailPage(model: model)
        }
    }
}
