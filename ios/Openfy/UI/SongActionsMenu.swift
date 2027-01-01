import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

private struct SongDetailKey: EnvironmentKey {
    static let defaultValue: (DetailModel.Target) -> Void = { _ in }
}

extension EnvironmentValues {
    var openfyOpenSongDetail: (DetailModel.Target) -> Void {
        get { self[SongDetailKey.self] }
        set { self[SongDetailKey.self] = newValue }
    }
}

enum SongDownloadAction: Equatable {
    case enqueue, pause, resume, retry, remove

    static func available(for state: DownloadState?) -> [Self] {
        switch state {
        case nil, .removed, .removing: return [.enqueue]
        case .queued, .downloading: return [.pause, .remove]
        case .paused: return [.resume, .remove]
        case .verifying, .ready: return [.remove]
        case .error: return [.retry, .remove]
        }
    }
}

/// Formats a Spanish song count ("1 canción" / "N canciones").
func songCountText(_ count: Int) -> String {
    count == 1 ? "1 canción" : "\(count) canciones"
}

/// User-facing message for library and download actions. Only errors written for the user keep their own text.
func libraryErrorMessage(_ error: Error) -> String {
    switch error {
    case LibraryError.invalidName, LibraryError.unsupportedFile, is DownloadManagerError, is SyncClientError, is EqualizerSettings.NameError:
        if let description = (error as? LocalizedError)?.errorDescription { return description }
    default:
        break
    }
    let reason = Alerts.classify(Alerts.failure(error))
    DiagnosticsLog.warn("Library", "\(reason.rawValue): \(error)")
    return Alerts.text(reason)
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

    func resolvedDownloadState(_ current: DownloadState?) -> DownloadState? {
        guard canDownload else { return nil }
        if let current { return current }
        if case let .record(record) = self, record.offlineReady { return .ready }
        return nil
    }

    var artistTarget: DetailModel.Target? {
        artistTargets.first
    }

    var artistTargets: [DetailModel.Target] {
        switch self {
        case let .youtube(song):
            var seen = Set<String>()
            var result: [DetailModel.Target] = []
            for ref in song.artistRefs ?? [] {
                guard let id = ref.id?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !id.isEmpty,
                      seen.insert(id).inserted else {
                    continue
                }
                let refName = ref.name.trimmingCharacters(in: .whitespacesAndNewlines)
                let fallback = song.artists.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let name = refName.isEmpty ? (fallback.isEmpty ? "Artista" : fallback) : refName
                result.append(.artist(id: id, name: name))
            }
            return result
        case let .record(record):
            guard record.source == "youtube" else { return [] }
            struct MetadataArtistRefs: Decodable {
                let artistRefs: [YouTubeArtistRef]?
            }
            if let data = record.metadata.data(using: .utf8),
               let decoded = try? JSONDecoder().decode(MetadataArtistRefs.self, from: data),
               let refs = decoded.artistRefs {
                var seen = Set<String>()
                var result: [DetailModel.Target] = []
                for ref in refs {
                    guard let id = ref.id?.trimmingCharacters(in: .whitespacesAndNewlines),
                          !id.isEmpty,
                          seen.insert(id).inserted else {
                        continue
                    }
                    let name = ref.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    result.append(.artist(id: id, name: name.isEmpty ? "Artista" : name))
                }
                if !result.isEmpty { return result }
            }
            guard let id = record.artistId?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !id.isEmpty else {
                return []
            }
            let primary = record.artists.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let fallback = record.artist.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = primary.isEmpty ? (fallback.isEmpty ? "Artista" : fallback) : primary
            return [.artist(id: id, name: name)]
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
    var present: ((OpenfySheetMenuItem) -> Void)? = nil
    var onShare: (URL) -> Void = { _ in }
    var onDeleteLocal: (() -> Void)? = nil
    @Environment(\.openfyOpenSongDetail) private var openDetail
    @Environment(\.requestDownloadRemoval) private var requestDownloadRemoval
    @EnvironmentObject private var playback: PlaybackController

    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var downloads: DownloadManager

    private var isFavorite: Bool {
        library.favoriteIds.contains(target.songId)
    }

    private var downloadState: DownloadState? {
        target.resolvedDownloadState(library.downloadRow(target.songId)?.downloadState)
    }

    private var shareURL: URL? {
        guard !target.isLocal, let id = target.videoId, ListeningEntryCodec.isValidYouTubeVideoId(id) else {
            return nil
        }
        return URL(string: "https://music.youtube.com/watch?v=\(id)")
    }

    var body: some View {
        if let present {
            OpenfySheetMenu(
                header: OpenfySheetMenuHeader(
                    title: target.title, subtitle: target.artistLine, artwork: .remote(target.artwork)
                ),
                items: items.map { item in
                    OpenfySheetMenuItem(
                        id: item.id, title: item.title, systemImage: item.systemImage,
                        role: item.role, hasSubmenu: item.hasSubmenu
                    ) {
                        present(item)
                    }
                }
            )
        } else {
            ForEach(items) { item in
                #if os(macOS)
                if item.id == "share", let url = shareURL {
                    Button { PlatformActions.share([url]) } label: {
                        Label(item.title, systemImage: item.systemImage)
                    }
                } else if item.id == "artist", target.artistTargets.count > 1 {
                    Menu {
                        ForEach(target.artistTargets, id: \.self) { artistTarget in
                            if case let .artist(_, artistName) = artistTarget {
                                Button(artistName) { openDetail(artistTarget) }
                            }
                        }
                    } label: {
                        Label(item.title, systemImage: item.systemImage)
                    }
                } else {
                    Button(role: item.role == .destructive ? .destructive : nil, action: item.action) {
                        Label(item.title, systemImage: item.systemImage)
                    }
                }
                #else
                if item.id == "share", let url = shareURL {
                    ShareLink(item: url) { Label(item.title, systemImage: item.systemImage) }
                } else if item.id == "album", let album = target.albumTarget {
                    NavigationLink(value: album) { Label(item.title, systemImage: item.systemImage) }
                } else if item.id == "artist", let artist = target.artistTarget {
                    NavigationLink(value: artist) { Label(item.title, systemImage: item.systemImage) }
                } else {
                    Button(role: item.role == .destructive ? .destructive : nil, action: item.action) {
                        Label(item.title, systemImage: item.systemImage)
                    }
                }
                #endif
            }
        }
    }

    private var items: [OpenfySheetMenuItem] {
        var result = [OpenfySheetMenuItem(
            id: "favorite", title: isFavorite ? "Quitar de favoritas" : "Añadir a favoritas",
            systemImage: isFavorite ? "heart.slash" : "heart",
            role: isFavorite ? .accent : .standard, action: toggleFavorite
        )]
        if let track = playableTrack {
            result.append(.init(title: "Reproducir a continuación", systemImage: "text.insert") {
                playback.userPlayNext([track])
            })
            result.append(.init(title: "Añadir a la cola", systemImage: "text.append") {
                playback.userAddToQueue([track])
            })
        }
        if target.canDownload {
            for action in SongDownloadAction.available(for: downloadState) {
                result.append(downloadItem(action))
            }
        }
        if target.isLocal, let onDeleteLocal {
            result.append(.init(id: "delete-local", title: "Eliminar de la biblioteca", systemImage: "trash", role: .destructive, action: onDeleteLocal))
        }
        if canNavigate, let album = target.albumTarget {
            result.append(.init(id: "album", title: "Ir al álbum", systemImage: "opticaldisc") {
                openDetail(album)
            })
        }
        if canNavigate, let artist = target.artistTarget {
            result.append(.init(id: "artist", title: "Ir al artista", systemImage: "person.circle") {
                openDetail(artist)
            })
        }
        result.append(.init(title: "Añadir a playlist", systemImage: "text.badge.plus",
                            hasSubmenu: true, action: onAddToPlaylist))
        if let url = shareURL {
            result.append(.init(id: "share", title: "Compartir", systemImage: "square.and.arrow.up") {
                onShare(url)
            })
        }
        if let context = playlist {
            result.append(.init(title: "Quitar de esta playlist", systemImage: "minus.circle", role: .destructive) {
                changePlaylist(context, delta: nil)
            })
            if context.index > 0 {
                result.append(.init(title: "Subir en la playlist", systemImage: "arrow.up") {
                    changePlaylist(context, delta: -1)
                })
            }
            if context.index + 1 < context.count {
                result.append(.init(title: "Bajar en la playlist", systemImage: "arrow.down") {
                    changePlaylist(context, delta: 1)
                })
            }
        }
        return result
    }

    private func downloadItem(_ action: SongDownloadAction) -> OpenfySheetMenuItem {
        switch action {
        case .enqueue:
            return .init(title: "Descargar", systemImage: "arrow.down.circle", action: enqueueDownload)
        case .pause:
            return .init(title: "Pausar descarga", systemImage: "pause.circle") { downloads.pause(target.songId) }
        case .resume:
            return .init(title: "Reanudar descarga", systemImage: "play.circle") { downloads.resume(target.songId) }
        case .retry:
            return .init(title: "Reintentar descarga", systemImage: "arrow.clockwise") { downloads.retry(target.songId) }
        case .remove:
            return .init(title: DownloadRemoval.title(for: downloadState), systemImage: "trash", role: .destructive) {
                requestDownloadRemoval(target.songId)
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
        Self.performChangePlaylist(context, songId: target.songId, delta: delta, library: library)
    }

    @MainActor
    private static func performChangePlaylist(
        _ context: PlaylistActionContext,
        songId: String,
        delta: Int?,
        library: LibraryRepository
    ) {
        guard library.playlistEntries(id: context.id).contains(where: {
            $0.index == context.index && $0.song.id == songId
        }) else {
            NoticeCenter.shared.fail("updatePlaylist", AlertFailure(status: 409), retry: nil)
            return
        }
        do {
            if let delta {
                try library.movePlaylistEntry(id: context.id, from: context.index, to: context.index + delta)
            } else {
                try library.removeFromPlaylist(id: context.id, at: context.index)
                NoticeCenter.shared.show(.removedFromPlaylist)
            }
        } catch {
            NoticeCenter.shared.fail("updatePlaylist", Alerts.failure(error)) { [weak library] in
                guard let library else { return }
                Self.performChangePlaylist(context, songId: songId, delta: delta, library: library)
            }
        }
    }

    private func toggleFavorite() {
        Self.performToggleFavorite(target: target, library: library)
    }

    @MainActor
    private static func performToggleFavorite(target: SongActionTarget, library: LibraryRepository) {
        do {
            switch target {
            case let .youtube(song):
                try library.toggleFavorite(song)
            case let .record(record):
                try library.toggleFavorite(id: record.id)
            }
        } catch {
            NoticeCenter.shared.fail("favorite", Alerts.failure(error)) { [weak library] in
                guard let library else { return }
                Self.performToggleFavorite(target: target, library: library)
            }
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
    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var playback: PlaybackController

    @State private var showActions = false
    @State private var pendingAction: OpenfySheetMenuItem?
    @State private var sharedSong: SharedSong?
    @State private var confirmDeleteLocal = false

    var body: some View {
        #if os(macOS)
        Menu {
            SongActionsMenuContent(
                target: target,
                onAddToPlaylist: onAddToPlaylist,
                onError: onError,
                playlist: playlist,
                onDeleteLocal: target.isLocal ? { confirmDeleteLocal = true } : nil
            )
        } label: {
            Image(systemName: "ellipsis")
                .font(.body)
                .foregroundStyle(colors.textMuted)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .frame(width: 28, height: 28)
        .accessibilityLabel("Más opciones de \(target.title)")
        .alert("Eliminar «\(target.title)»", isPresented: $confirmDeleteLocal) {
            Button("Cancelar", role: .cancel) {}
            Button("Eliminar", role: .destructive) {
                Self.performDeleteLocalSong(id: target.songId, playback: playback, library: library)
            }
        } message: {
            Text("Se eliminará esta canción importada de tu biblioteca y de las playlists donde aparezca.")
        }
        #else
        Button { showActions = true } label: {
            Image(systemName: "ellipsis")
                .font(.body)
                .foregroundStyle(colors.textMuted)
                .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Más opciones de \(target.title)")
        .sheet(isPresented: $showActions, onDismiss: performSelection) {
            SongActionsMenuContent(
                target: target,
                onAddToPlaylist: onAddToPlaylist,
                onError: onError,
                playlist: playlist,
                present: { pendingAction = $0 },
                onShare: { sharedSong = SharedSong(url: $0) },
                onDeleteLocal: target.isLocal ? { confirmDeleteLocal = true } : nil
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.hidden)
        }
        .sheet(item: $sharedSong) { song in SongShareView(url: song.url) }
        .alert("Eliminar «\(target.title)»", isPresented: $confirmDeleteLocal) {
            Button("Cancelar", role: .cancel) {}
            Button("Eliminar", role: .destructive) {
                Self.performDeleteLocalSong(id: target.songId, playback: playback, library: library)
            }
        } message: {
            Text("Se eliminará esta canción importada de tu biblioteca y de las playlists donde aparezca.")
        }
        #endif
    }

    // Avoid pushing a destination or presenting a second sheet during the dismissal animation.
    private func performSelection() {
        let selected = pendingAction
        pendingAction = nil
        selected?.action()
    }

    @MainActor
    private static func performDeleteLocalSong(
        id: String,
        playback: PlaybackController,
        library: LibraryRepository
    ) {
        do {
            playback.removeLocalSong(id: id)
            _ = try library.deleteLocalSong(id: id)
        } catch {
            NoticeCenter.shared.fail("deleteSong", Alerts.failure(error)) { [weak playback, weak library] in
                guard let playback, let library else { return }
                Self.performDeleteLocalSong(id: id, playback: playback, library: library)
            }
        }
    }

    private struct SharedSong: Identifiable {
        let url: URL
        var id: URL { url }
    }
}

#if os(iOS)
private struct SongShareView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
#endif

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
        library.downloadRow(songId)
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

        case .queued:
            Image(systemName: "clock")
                .font(.caption)
                .foregroundStyle(colors.textMuted)
                .accessibilityLabel("Descarga en cola")
        case .verifying:
            ProgressView()
                .controlSize(.mini)
                .tint(colors.textMuted)
                .accessibilityLabel("Verificando descarga")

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

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        newPlaylistName = ""
                        showNewPlaylistAlert = true
                    } label: {
                        Label("Nueva playlist", systemImage: "plus.circle.fill")
                            .appFont(.rowTitle)
                            .foregroundStyle(colors.accentText)
                    }
                    .listRowBackground(colors.surface)
                }

                if !library.playlists.isEmpty {
                    Section("Tus playlists") {
                        ForEach(library.playlists) { playlist in
                            Button {
                                add(to: playlist)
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
                                            .appFont(.rowTitle)
                                            .foregroundStyle(colors.text)
                                            .lineLimit(1)

                                        Text(songCountText(playlist.entryIds.count))
                                            .appFont(.rowSubtitle)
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
                            .accessibilityHint("Añade \(target.title) a esta playlist")
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(colors.bg.ignoresSafeArea())
            .navigationTitle("Añadir a una playlist")
            .background(NavigationTitleFont().frame(width: 0, height: 0))
            .platformTitleMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") {
                        dismiss()
                    }
                }
            }
            .alert("Nueva playlist", isPresented: $showNewPlaylistAlert) {
                TextField("Por ejemplo, Gym", text: $newPlaylistName)
                Button("Crear") {
                    createAndAdd()
                }
                .disabled(newPlaylistName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("Cancelar", role: .cancel) {}
            } message: {
                Text("Escribe un nombre para tu nueva playlist.")
            }
        }
        #if os(macOS)
        .frame(minWidth: 360, minHeight: 400)
        .overlay(alignment: .bottom) {
            ActionFailureCard()
                .padding(.bottom, Theme.Spacing.md)
        }
        #else
        .preferredColorScheme(themeStore.preferredColorScheme)
        .noticeOverlay(edge: .bottom, inset: Theme.Spacing.md)
        #endif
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

    private func add(to playlist: PlaylistRecord) {
        Self.performAdd(to: playlist, target: target, library: library, onAdded: dismiss)
    }

    private func createAndAdd() {
        let trimmed = newPlaylistName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        Self.performCreateAndAdd(name: trimmed, target: target, library: library, onAdded: dismiss)
    }

    @MainActor
    private static func performAdd(
        to playlist: PlaylistRecord,
        target: SongActionTarget,
        library: LibraryRepository,
        onAdded: DismissAction
    ) {
        do {
            switch target {
            case let .youtube(song):
                try library.addToPlaylist(id: playlist.id, song: song)
            case let .record(record):
                try library.addToPlaylist(id: playlist.id, songId: record.id)
            }
            NoticeCenter.shared.show(.addedToPlaylist(playlist.name))
            onAdded()
        } catch {
            NoticeCenter.shared.fail("addToPlaylist", Alerts.failure(error)) { [weak library] in
                guard let library else { return }
                Self.performAdd(to: playlist, target: target, library: library, onAdded: onAdded)
            }
        }
    }

    @MainActor
    private static func performCreateAndAdd(
        name: String,
        target: SongActionTarget,
        library: LibraryRepository,
        onAdded: DismissAction
    ) {
        let playlist: PlaylistRecord
        do {
            playlist = try library.createPlaylist(name: name)
        } catch {
            let isInvalid = (error as? LibraryError) == .invalidName
            NoticeCenter.shared.fail(
                "createPlaylist",
                Alerts.failure(error),
                retry: isInvalid ? nil : { [weak library] in
                    guard let library else { return }
                    Self.performCreateAndAdd(name: name, target: target, library: library, onAdded: onAdded)
                }
            )
            return
        }
        // The playlist is already saved; any failure adding the song retries only the add step.
        Self.performAdd(to: playlist, target: target, library: library, onAdded: onAdded)
    }
}
