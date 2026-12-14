import SwiftUI

/// Playlist detail screen with cover art header, play/shuffle/download actions,
/// keep-downloaded toggle, rename/delete menu, drag-to-reorder, and row actions.
struct PlaylistDetailView: View {
    let playlistId: String

    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var playback: PlaybackController
    @EnvironmentObject private var downloads: DownloadManager
    @EnvironmentObject private var recents: RecentContextStore
    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.dismiss) private var dismiss

    @State private var entries: [PlaylistEntry] = []
    @State private var showRenameAlert = false
    @State private var renameText = ""
    @State private var showDeleteConfirmation = false
    @State private var showDownloadConfirmation = false
    @State private var enableKeepDownloadedOnConfirm = false
    @State private var errorMessage: String?

    private var playlist: PlaylistRecord? {
        library.playlists.first(where: { $0.id == playlistId })
    }

    private var songs: [SongRecord] {
        entries.map(\.song)
    }

    /// Resolves playlist cover synchronously from entries or `songsById` so it never renders empty.
    private var artwork: String? {
        if let fromEntries = songs.compactMap(\.artwork).first(where: { !$0.isEmpty }) {
            return fromEntries
        }
        if let entryIds = playlist?.entryIds {
            for entryId in entryIds {
                if let candidate = library.songsById[entryId]?.artwork, !candidate.isEmpty {
                    return candidate
                }
            }
        }
        return nil
    }

    private var playlistName: String {
        playlist?.name ?? "Lista"
    }

    private var downloadableSongs: [SongRecord] {
        songs.filter { song in
            guard !song.isLocal, song.videoId != nil else { return false }
            let state = library.downloads[song.id]?.downloadState
            return state != .ready && state != .downloading && state != .queued && state != .verifying
        }
    }

    private var isKeepDownloaded: Bool {
        playlist?.keepDownloaded ?? false
    }

    var body: some View {
        List {
            Section {
                header
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }

            if entries.isEmpty {
                Section {
                    VStack(spacing: Theme.Spacing.sm) {
                        Text("Esta lista está esperando su primera canción.")
                            .font(Theme.Typography.sectionTitle)
                            .foregroundStyle(colors.text)
                            .multilineTextAlignment(.center)

                        Text("Abre las opciones de una canción y añádela a esta lista.")
                            .font(Theme.Typography.rowSubtitle)
                            .foregroundStyle(colors.textMuted)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(Theme.Spacing.xl)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
            } else {
                Section {
                    ForEach(entries) { entry in
                        SongRowView(
                            record: entry.song,
                            isCurrent: playback.current?.songId == entry.song.id,
                            isPlaying: playback.isPlaying,
                            playlistContext: PlaylistActionContext(
                                id: playlistId,
                                index: entry.index,
                                count: playlist?.entryIds.count ?? entries.count
                            ),
                            swipeActions: .playlist(onRemove: {
                                removeEntry(entry)
                            })
                        ) {
                            play(startingAt: entry)
                        }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                        .listRowSeparatorTint(colors.line)
                    }
                    .onMove(perform: moveSongs)
                    .onDelete(perform: deleteSongs)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(OpenfyScreenBackground())
        .navigationTitle(playlistName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(
            colors.navBarBackgroundStyle(reduceTransparency: reduceTransparency),
            for: .navigationBar
        )
        .safeAreaPadding(.bottom, Theme.Spacing.lg)
        .task(id: playlistId) {
            wireKeepDownloadedEnqueuer()
            reloadEntries()
        }
        .onChange(of: playlist) { _, _ in
            reloadEntries()
            syncKeepDownloadedIfActive()
        }
        .onChange(of: library.songsById) { _, _ in
            reloadEntries()
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if !songs.isEmpty {
                    EditButton()
                }

                if playlist != nil {
                    Menu {
                        Button {
                            renameText = playlistName
                            showRenameAlert = true
                        } label: {
                            Label("Cambiar nombre", systemImage: "pencil")
                        }

                        Button(role: .destructive) {
                            showDeleteConfirmation = true
                        } label: {
                            Label("Eliminar", systemImage: "trash")
                        }

                        Button {
                            toggleKeepDownloaded()
                        } label: {
                            if isKeepDownloaded {
                                Label("Mantener descargada", systemImage: "checkmark")
                            } else {
                                Label("Mantener descargada", systemImage: "arrow.down.circle")
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .frame(minWidth: Theme.Size.minTouchTarget, minHeight: Theme.Size.minTouchTarget)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Opciones de la lista")
                }
            }
        }
        .alert("Cambiar nombre", isPresented: $showRenameAlert) {
            TextField("Nombre", text: $renameText)
            Button("Guardar") {
                renamePlaylist()
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Escribe el nuevo nombre de la lista.")
        }
        .confirmationDialog(
            "¿Eliminar «\(playlistName)»?",
            isPresented: $showDeleteConfirmation,
            titleVisibility: .visible
        ) {
            Button("Eliminar", role: .destructive) {
                deletePlaylist()
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Tus canciones seguirán en tu biblioteca.")
        }
        .confirmationDialog(
            "Descargar \(songCountText(downloadableSongs.count))",
            isPresented: $showDownloadConfirmation,
            titleVisibility: .visible
        ) {
            Button("Descargar") {
                if enableKeepDownloadedOnConfirm {
                    enableKeepDownloadedOnConfirm = false
                    enableKeepDownloadedAndEnqueue()
                } else {
                    enqueueDownloadableSongs()
                }
            }
            Button("Cancelar", role: .cancel) {
                enableKeepDownloadedOnConfirm = false
            }
        }
        .alert(
            "No se pudo completar",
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

    private var header: some View {
        let tracks = songs.compactMap(\.track)
        return VStack(spacing: Theme.Spacing.md) {
            ArtworkView(
                source: artwork,
                resolution: .large,
                cornerRadius: colors.radii.card
            )
            .frame(width: 176, height: 176)
            .padding(.top, Theme.Spacing.sm)

            VStack(spacing: Theme.Spacing.xxs) {
                Text(playlistName)
                    .font(Theme.Typography.screenTitle)
                    .foregroundStyle(colors.text)
                    .multilineTextAlignment(.center)

                Text("Playlist · \(songCountText(songs.count))")
                    .font(Theme.Typography.rowSubtitle)
                    .foregroundStyle(colors.textMuted)
            }
            .padding(.horizontal, Theme.Spacing.md)

            HStack(spacing: Theme.Spacing.xs) {
                Button {
                    recordRecentContext()
                    playback.play(tracks, startAt: 0, context: playlistName)
                } label: {
                    Label("Reproducir", systemImage: "play.fill")
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .fixedSize(horizontal: !dynamicTypeSize.isAccessibilitySize, vertical: false)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(AccentPillButtonStyle())
                .disabled(tracks.isEmpty)
                .accessibilityLabel("Reproducir")
                .accessibilityHint("Reproduce todas las canciones de la lista")

                Button {
                    recordRecentContext()
                    playback.playShuffled(tracks, context: playlistName)
                } label: {
                    Label("Aleatorio", systemImage: "shuffle")
                        .font(Theme.Typography.buttonLabel)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .foregroundStyle(colors.accentText)
                        .frame(maxWidth: .infinity, minHeight: Theme.Size.minTouchTarget)
                        .padding(.horizontal, Theme.Spacing.sm)
                        .modifier(SecondaryActionPillBackground())
                }
                .buttonStyle(.plain)
                .disabled(tracks.isEmpty)
                .accessibilityLabel("Aleatorio")

                if !downloadableSongs.isEmpty {
                    Button {
                        requestDownloadAll()
                    } label: {
                        Image(systemName: "arrow.down.circle")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(colors.accentText)
                            .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                            .modifier(SecondaryActionCircleBackground())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Descargar")
                    .accessibilityHint("Descarga las canciones de esta lista")
                }
            }
            .padding(.horizontal, Theme.Spacing.md)
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, Theme.Spacing.md)
    }

    private func reloadEntries() {
        entries = library.playlistEntries(id: playlistId)
    }

    /// Remembers this playlist for Home's quick access and recents.
    private func recordRecentContext() {
        guard let playlist else { return }
        recents.record(RecentContext(kind: .playlist, id: playlist.id, title: playlist.name, artwork: artwork))
    }

    private func play(startingAt entry: PlaylistEntry) {
        guard entry.song.track != nil else { return }
        let tracks = entries.compactMap(\.song.track)
        let startIndex = entries
            .prefix(while: { $0.id != entry.id })
            .compactMap(\.song.track)
            .count
        guard tracks.indices.contains(startIndex) else { return }
        recordRecentContext()
        playback.play(tracks, startAt: startIndex, context: playlistName)
    }

    private func requestDownloadAll() {
        let pending = downloadableSongs
        guard !pending.isEmpty else { return }
        if pending.count > 10 {
            enableKeepDownloadedOnConfirm = false
            showDownloadConfirmation = true
        } else {
            enqueueDownloadableSongs()
        }
    }

    private func enqueueDownloadableSongs() {
        for song in downloadableSongs {
            downloads.enqueue(songId: song.id)
        }
    }

    private func toggleKeepDownloaded() {
        let nextValue = !isKeepDownloaded
        if nextValue {
            if downloadableSongs.count > 10 {
                enableKeepDownloadedOnConfirm = true
                showDownloadConfirmation = true
            } else {
                enableKeepDownloadedAndEnqueue()
            }
            return
        }
        do {
            try library.setPlaylistKeepDownloaded(id: playlistId, keepDownloaded: false)
        } catch {
            errorMessage = libraryErrorMessage(error)
        }
    }

    private func enableKeepDownloadedAndEnqueue() {
        do {
            try library.setPlaylistKeepDownloaded(id: playlistId, keepDownloaded: true)
            enqueueDownloadableSongs()
        } catch {
            errorMessage = libraryErrorMessage(error)
        }
    }

    private func wireKeepDownloadedEnqueuer() {
        guard library.keepDownloadedEnqueuer == nil else { return }
        let manager = downloads
        library.keepDownloadedEnqueuer = { [weak manager] songIds in
            for songId in songIds {
                manager?.enqueue(songId: songId)
            }
        }
    }

    private func syncKeepDownloadedIfActive() {
        guard isKeepDownloaded else { return }
        for songId in library.pendingKeepDownloadedSongIds(playlistId: playlistId) {
            downloads.enqueue(songId: songId)
        }
    }

    private func removeEntry(_ entry: PlaylistEntry) {
        do {
            try library.removeFromPlaylist(id: playlistId, at: entry.index)
            reloadEntries()
        } catch {
            errorMessage = libraryErrorMessage(error)
        }
    }

    private func moveSongs(from source: IndexSet, to destination: Int) {
        guard let fromVisible = source.first, entries.indices.contains(fromVisible) else { return }
        let toVisible = destination > fromVisible ? destination - 1 : destination
        guard entries.indices.contains(toVisible), fromVisible != toVisible else { return }
        let fromRaw = entries[fromVisible].index
        let toRaw = entries[toVisible].index
        guard fromRaw != toRaw else { return }
        do {
            try library.movePlaylistEntry(id: playlistId, from: fromRaw, to: toRaw)
            reloadEntries()
        } catch {
            errorMessage = libraryErrorMessage(error)
        }
    }

    private func deleteSongs(at offsets: IndexSet) {
        let rawIndices = offsets
            .compactMap { entries.indices.contains($0) ? entries[$0].index : nil }
            .sorted(by: >)
        do {
            for rawIndex in rawIndices {
                try library.removeFromPlaylist(id: playlistId, at: rawIndex)
            }
            reloadEntries()
        } catch {
            errorMessage = libraryErrorMessage(error)
        }
    }

    private func renamePlaylist() {
        let trimmed = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = "Escribe un nombre para la lista."
            return
        }
        do {
            try library.renamePlaylist(id: playlistId, name: trimmed)
        } catch {
            errorMessage = libraryErrorMessage(error)
        }
    }

    private func deletePlaylist() {
        do {
            try library.deletePlaylist(id: playlistId)
            dismiss()
        } catch {
            errorMessage = libraryErrorMessage(error)
        }
    }
}

private struct SecondaryActionCircleBackground: ViewModifier {
    @Environment(\.openfyColors) private var colors

    func body(content: Content) -> some View {
        if colors.usesSystemGlass {
            content
                .openfyGlass(Circle(), interactive: true)
                .contentShape(Circle())
        } else {
            let cornerRadius: CGFloat = colors.style == .minimal ? 4 : 999
            content
                .openfySurface(.control, cornerRadius: cornerRadius)
                .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
    }
}
