import SwiftUI

/// Formats a Spanish song count ("1 canción" / "N canciones").
func songCountText(_ count: Int) -> String {
    count == 1 ? "1 canción" : "\(count) canciones"
}

/// User-facing Spanish error message for library and download actions.
func libraryErrorMessage(_ error: Error) -> String {
    if let localized = error as? LocalizedError,
       let description = localized.errorDescription,
       !description.isEmpty {
        return description
    }
    return "No se pudo completar la acción. Vuelve a intentarlo."
}

/// Unified song target for menus, sheets, and rows across remote catalog and local library.
enum SongActionTarget: Hashable, Identifiable {
    case youtube(YouTubeSong)
    case record(SongRecord)

    var id: String { songId }

    var songId: String {
        switch self {
        case let .youtube(song):
            return SongRecord.youtubeId(song.videoId)
        case let .record(record):
            return record.id
        }
    }

    var videoId: String? {
        switch self {
        case let .youtube(song):
            return song.videoId
        case let .record(record):
            return record.videoId
        }
    }

    var title: String {
        switch self {
        case let .youtube(song):
            return song.title
        case let .record(record):
            return record.title
        }
    }

    var artistLine: String {
        switch self {
        case let .youtube(song):
            return song.artists.joined(separator: ", ")
        case let .record(record):
            let joined = record.artists.joined(separator: ", ")
            return joined.isEmpty ? record.artist : joined
        }
    }

    var artwork: String? {
        switch self {
        case let .youtube(song):
            return song.artwork
        case let .record(record):
            return record.artwork
        }
    }

    /// Duration in seconds (SongRecord stores milliseconds).
    var durationSeconds: Double? {
        switch self {
        case let .youtube(song):
            return song.duration
        case let .record(record):
            return record.duration > 0 ? Double(record.duration) / 1000.0 : nil
        }
    }

    var isLocal: Bool {
        switch self {
        case .youtube:
            return false
        case let .record(record):
            return record.isLocal
        }
    }

    var canDownload: Bool {
        !isLocal && videoId != nil
    }

    var artistTarget: DetailModel.Target? {
        switch self {
        case let .youtube(song):
            guard let ref = song.artistRefs?.first(where: { ref in
                guard let id = ref.id?.trimmingCharacters(in: .whitespacesAndNewlines) else { return false }
                return !id.isEmpty
            }), let id = ref.id?.trimmingCharacters(in: .whitespacesAndNewlines) else {
                return nil
            }
            let refName = ref.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let fallback = song.artists.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let name = refName.isEmpty ? (fallback.isEmpty ? "Artista" : fallback) : refName
            return .artist(id: id, name: name)
        case let .record(record):
            guard record.source == "youtube",
                  let id = record.artistId?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !id.isEmpty else {
                return nil
            }
            let primary = record.artists.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let fallback = record.artist.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = primary.isEmpty ? (fallback.isEmpty ? "Artista" : fallback) : primary
            return .artist(id: id, name: name)
        }
    }

    var albumTarget: DetailModel.Target? {
        switch self {
        case let .youtube(song):
            guard let id = song.albumId?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !id.isEmpty else {
                return nil
            }
            let title = (song.album ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return .album(id: id, title: title.isEmpty ? "Álbum" : title)
        case let .record(record):
            guard record.source == "youtube",
                  let id = record.albumId?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !id.isEmpty else {
                return nil
            }
            let title = (record.album ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return .album(id: id, title: title.isEmpty ? "Álbum" : title)
        }
    }
}

/// Use the stored entry index, even when a playlist is filtered or sorted.
struct PlaylistActionContext {
    let id: String
    let index: Int
    let count: Int
}

/// Reusable menu items for a song (used inside both `Menu` and `.contextMenu`).
struct SongActionsMenuContent: View {
    let target: SongActionTarget
    let onAddToPlaylist: () -> Void
    let onError: (String) -> Void
    var playlist: PlaylistActionContext? = nil
    var canNavigate = true
    @EnvironmentObject private var playback: PlaybackController

    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var downloads: DownloadManager

    private var isFavorite: Bool {
        library.favoriteIds.contains(target.songId)
    }

    private var downloadState: DownloadState? {
        library.downloads[target.songId]?.downloadState
    }

    var body: some View {
        Button {
            toggleFavorite()
        } label: {
            Label(
                isFavorite ? "Quitar de favoritas" : "Añadir a favoritas",
                systemImage: isFavorite ? "heart.slash" : "heart"
            )
        }

        if let track = playableTrack {
            Button("Reproducir a continuación", systemImage: "text.insert") {
                playback.playNext([track])
            }
            Button("Añadir a la cola", systemImage: "text.append") {
                playback.addToQueue([track])
            }
        }
        if target.canDownload { downloadButtons }
        if canNavigate, let album = target.albumTarget {
            NavigationLink(value: album) { Label("Ir al álbum", systemImage: "opticaldisc") }
        }
        if canNavigate, let artist = target.artistTarget {
            NavigationLink(value: artist) { Label("Ir al artista", systemImage: "person.circle") }
        }
        Button("Añadir a playlist", systemImage: "text.badge.plus", action: onAddToPlaylist)
        if !target.isLocal, let id = target.videoId, ListeningEntryCodec.isValidYouTubeVideoId(id),
           let url = URL(string: "https://music.youtube.com/watch?v=\(id)") {
            ShareLink(item: url) { Label("Compartir", systemImage: "square.and.arrow.up") }
        }
        if let context = playlist {
            Divider()
            Button("Quitar de esta playlist", systemImage: "minus.circle", role: .destructive) {
                changePlaylist(context, delta: nil)
            }
            if context.index > 0 {
                Button("Subir en la playlist", systemImage: "arrow.up") { changePlaylist(context, delta: -1) }
            }
            if context.index + 1 < context.count {
                Button("Bajar en la playlist", systemImage: "arrow.down") { changePlaylist(context, delta: 1) }
            }
        }
    }

    private var playableTrack: Track? {
        switch target {
        case .youtube(let song): return Track(song: song)
        case .record(let record): return record.track
        }
    }

    private func changePlaylist(_ context: PlaylistActionContext, delta: Int?) {
        guard library.playlistEntries(id: context.id).contains(where: {
            $0.index == context.index && $0.song.id == target.songId
        }) else {
            onError("La playlist ha cambiado. Vuelve a intentarlo.")
            return
        }
        do {
            if let delta {
                try library.movePlaylistEntry(id: context.id, from: context.index, to: context.index + delta)
            } else {
                try library.removeFromPlaylist(id: context.id, at: context.index)
            }
        } catch { onError(libraryErrorMessage(error)) }
    }

    @ViewBuilder
    private var downloadButtons: some View {
        switch downloadState {
        case nil, .removed, .removing:
            Button {
                enqueueDownload()
            } label: {
                Label("Descargar", systemImage: "arrow.down.circle")
            }

        case .queued, .downloading:
            Button {
                downloads.pause(target.songId)
            } label: {
                Label("Pausar descarga", systemImage: "pause.circle")
            }

            Button(role: .destructive) {
                downloads.remove(target.songId)
            } label: {
                Label("Eliminar descarga", systemImage: "trash")
            }

        case .paused:
            Button {
                downloads.resume(target.songId)
            } label: {
                Label("Reanudar descarga", systemImage: "play.circle")
            }

            Button(role: .destructive) {
                downloads.remove(target.songId)
            } label: {
                Label("Eliminar descarga", systemImage: "trash")
            }

        case .verifying:
            Button(role: .destructive) {
                downloads.remove(target.songId)
            } label: {
                Label("Eliminar descarga", systemImage: "trash")
            }

        case .error:
            Button {
                downloads.retry(target.songId)
            } label: {
                Label("Reintentar descarga", systemImage: "arrow.clockwise")
            }

            Button(role: .destructive) {
                downloads.remove(target.songId)
            } label: {
                Label("Eliminar descarga", systemImage: "trash")
            }

        case .ready:
            Button(role: .destructive) {
                downloads.remove(target.songId)
            } label: {
                Label("Eliminar descarga", systemImage: "trash")
            }
        }
    }

    private func toggleFavorite() {
        do {
            switch target {
            case let .youtube(song):
                try library.toggleFavorite(song)
            case let .record(record):
                try library.toggleFavorite(id: record.id)
            }
        } catch {
            onError(libraryErrorMessage(error))
        }
    }

    private func enqueueDownload() {
        switch target {
        case let .youtube(song):
            downloads.enqueue(song)
        case let .record(record):
            downloads.enqueue(songId: record.id)
        }
    }
}

/// Compact "Más" button (`ellipsis`) opening `SongActionsMenuContent` with a 44 pt touch target.
struct SongMoreButton: View {
    let target: SongActionTarget
    let onAddToPlaylist: () -> Void
    let onError: (String) -> Void
    var playlist: PlaylistActionContext? = nil

    @Environment(\.openfyColors) private var colors

    var body: some View {
        Menu {
            SongActionsMenuContent(
                target: target,
                onAddToPlaylist: onAddToPlaylist,
                onError: onError,
                playlist: playlist
            )
        } label: {
            Image(systemName: "ellipsis")
                .font(.body)
                .foregroundStyle(colors.textMuted)
                .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Más opciones de \(target.title)")
    }
}

/// Status badges shown on song rows for favorite and download state, with VoiceOver labels.
struct SongStatusIndicators: View {
    let songId: String
    let canDownload: Bool

    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var downloads: DownloadManager
    @Environment(\.openfyColors) private var colors

    private var isFavorite: Bool {
        library.favoriteIds.contains(songId)
    }

    private var downloadRecord: DownloadRecord? {
        library.downloads[songId]
    }

    private var downloadProgress: Double? {
        downloads.progress[songId]
    }

    var body: some View {
        HStack(spacing: Theme.Spacing.xxs) {
            if isFavorite {
                Image(systemName: "heart.fill")
                    .font(.caption)
                    .foregroundStyle(colors.accent)
                    .accessibilityLabel("Favorita")
            }

            if canDownload, let state = downloadRecord?.downloadState {
                downloadIndicator(for: state)
            }
        }
    }

    @ViewBuilder
    private func downloadIndicator(for state: DownloadState) -> some View {
        switch state {
        case .ready:
            Image(systemName: "arrow.down.circle.fill")
                .font(.caption)
                .foregroundStyle(colors.accent)
                .accessibilityLabel("Descargada")

        case .downloading:
            if let fraction = downloadProgress, fraction > 0, fraction < 1 {
                ZStack {
                    Circle()
                        .stroke(colors.line, lineWidth: 2)
                    Circle()
                        .trim(from: 0, to: CGFloat(fraction))
                        .stroke(colors.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .frame(width: 14, height: 14)
                .accessibilityLabel("Descargando \(Int((fraction * 100).rounded())) por ciento")
            } else {
                ProgressView()
                    .controlSize(.mini)
                    .tint(colors.accent)
                    .accessibilityLabel("Descargando")
            }

        case .queued, .verifying:
            ProgressView()
                .controlSize(.mini)
                .tint(colors.textMuted)
                .accessibilityLabel(state == .verifying ? "Verificando descarga" : "Descarga en cola")

        case .paused:
            Image(systemName: "pause.circle")
                .font(.caption)
                .foregroundStyle(colors.textMuted)
                .accessibilityLabel("Descarga en pausa")

        case .error:
            Image(systemName: "exclamationmark.circle")
                .font(.caption)
                .foregroundStyle(colors.danger)
                .accessibilityLabel("Error al descargar")

        case .removing, .removed:
            EmptyView()
        }
    }
}

/// Sheet for adding a song to an existing playlist or creating a new one on the spot.
struct AddToPlaylistSheet: View {
    let target: SongActionTarget

    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var themeStore: ThemeStore
    @Environment(\.openfyColors) private var colors
    @Environment(\.dismiss) private var dismiss

    @State private var showNewPlaylistAlert = false
    @State private var newPlaylistName = ""
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        newPlaylistName = ""
                        showNewPlaylistAlert = true
                    } label: {
                        Label("Nueva lista", systemImage: "plus.circle.fill")
                            .font(Theme.Typography.rowTitle)
                            .foregroundStyle(colors.accentText)
                    }
                    .listRowBackground(colors.surface)
                }

                if !library.playlists.isEmpty {
                    Section("Tus listas") {
                        ForEach(library.playlists) { playlist in
                            Button {
                                add(to: playlist.id)
                            } label: {
                                HStack(spacing: Theme.Spacing.sm) {
                                    ArtworkView(
                                        source: playlistArtwork(playlist),
                                        resolution: .sized(Theme.Size.rowArtwork),
                                        cornerRadius: colors.radii.art
                                    )
                                    .frame(width: Theme.Size.rowArtwork, height: Theme.Size.rowArtwork)

                                    VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                                        Text(playlist.name)
                                            .font(Theme.Typography.rowTitle)
                                            .foregroundStyle(colors.text)
                                            .lineLimit(1)

                                        Text(songCountText(playlist.entryIds.count))
                                            .font(Theme.Typography.rowSubtitle)
                                            .foregroundStyle(colors.textMuted)
                                            .lineLimit(1)
                                    }

                                    Spacer(minLength: Theme.Spacing.xs)
                                }
                                .frame(minHeight: Theme.Size.minTouchTarget)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(colors.surface)
                            .accessibilityElement(children: .combine)
                            .accessibilityHint("Añade \(target.title) a esta lista")
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(colors.bg.ignoresSafeArea())
            .navigationTitle("Añadir a una lista")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") {
                        dismiss()
                    }
                }
            }
            .alert("Nueva lista", isPresented: $showNewPlaylistAlert) {
                TextField("Por ejemplo, Gym", text: $newPlaylistName)
                Button("Crear") {
                    createAndAdd()
                }
                Button("Cancelar", role: .cancel) {}
            } message: {
                Text("Escribe un nombre para tu nueva lista.")
            }
            .alert(
                "No se pudo guardar",
                isPresented: Binding(
                    get: { errorMessage != nil },
                    set: { if !$0 { errorMessage = nil } }
                )
            ) {
                Button("Aceptar", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
        .preferredColorScheme(themeStore.preferredColorScheme)
        .tint(colors.accentText)
    }

    private func playlistArtwork(_ playlist: PlaylistRecord) -> String? {
        for entryId in playlist.entryIds {
            if let artwork = library.songsById[entryId]?.artwork, !artwork.isEmpty {
                return artwork
            }
        }
        return nil
    }

    private func add(to playlistId: String) {
        do {
            switch target {
            case let .youtube(song):
                try library.addToPlaylist(id: playlistId, song: song)
            case let .record(record):
                try library.addToPlaylist(id: playlistId, songId: record.id)
            }
            dismiss()
        } catch {
            errorMessage = libraryErrorMessage(error)
        }
    }

    private func createAndAdd() {
        let trimmed = newPlaylistName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = "Escribe un nombre para la lista."
            return
        }
        do {
            let playlist = try library.createPlaylist(name: trimmed)
            switch target {
            case let .youtube(song):
                try library.addToPlaylist(id: playlist.id, song: song)
            case let .record(record):
                try library.addToPlaylist(id: playlist.id, songId: record.id)
            }
            dismiss()
        } catch {
            errorMessage = libraryErrorMessage(error)
        }
    }
}
