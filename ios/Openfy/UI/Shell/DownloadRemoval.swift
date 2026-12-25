import SwiftUI

private struct RequestDownloadRemovalKey: EnvironmentKey {
    static let defaultValue: (String) -> Void = { _ in }
}

extension EnvironmentValues {
    /// Asks the nearest presenter to confirm before deleting the download of a song id.
    var requestDownloadRemoval: (String) -> Void {
        get { self[RequestDownloadRemovalKey.self] }
        set { self[RequestDownloadRemovalKey.self] = newValue }
    }
}

enum DownloadRemoval {
    /// An unfinished transfer is cancelled. Only a finished file is deleted.
    static func title(for state: DownloadState?) -> String {
        switch state {
        case .queued, .downloading, .paused, .verifying, .error: return "Cancelar descarga"
        default: return "Eliminar descarga"
        }
    }
}

private struct DownloadRemovalAlert: ViewModifier {
    @Binding var songId: String?
    @EnvironmentObject private var downloads: DownloadManager

    private var isPresented: Binding<Bool> {
        Binding(get: { songId != nil }, set: { if !$0 { songId = nil } })
    }

    func body(content: Content) -> some View {
        content
            .environment(\.requestDownloadRemoval, { songId = $0 })
            .alert("¿Eliminar la descarga?", isPresented: isPresented, presenting: songId) { id in
                Button("Cancelar", role: .cancel) {}
                Button("Eliminar", role: .destructive) {
                    downloads.remove(id)
                    Haptics.light()
                }
            } message: { _ in
                Text("La canción seguirá en tu biblioteca y playlists.")
            }
    }
}

private struct DownloadRemovalScope: ViewModifier {
    @State private var songId: String?

    func body(content: Content) -> some View {
        content.modifier(DownloadRemovalAlert(songId: $songId))
    }
}

extension View {
    /// Every full-screen cover or sheet with song menus needs its own host:
    /// UIKit cannot present an alert from a view that is already presenting.
    func confirmsDownloadRemoval() -> some View {
        modifier(DownloadRemovalScope())
    }

    func confirmsDownloadRemoval(_ songId: Binding<String?>) -> some View {
        modifier(DownloadRemovalAlert(songId: songId))
    }
}
