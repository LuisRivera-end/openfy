import SwiftUI

/// Playlist detail screen with header, play action, rename/delete menu, reorder, and delete.
struct PlaylistDetailView: View {
    let playlistId: String

    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var playback: PlaybackController
    @EnvironmentObject private var recents: RecentContextStore
    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.dismiss) private var dismiss

    @State private var entries: [PlaylistEntry] = []
    @State private var showRenameAlert = false
    @State private var renameText = ""
    @State private var showDeleteConfirmation = false
    @State private var errorMessage: String?

    private var playlist: PlaylistRecord? {
        library.playlists.first(where: { $0.id == playlistId })
    }

    private var songs: [SongRecord] {
        entries.map(\.song)
    }

    private var artwork: String? {
        songs.compactMap(\.artwork).first(where: { !$0.isEmpty })
    }

    private var playlistName: String {
        playlist?.name ?? "Lista"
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
                            isPlaying: playback.isPlaying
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
        .task(id: playlistId) {
            reloadEntries()
        }
        .onChange(of: playlist) { _, _ in
            reloadEntries()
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
                            Label("Renombrar", systemImage: "pencil")
                        }

                        Button(role: .destructive) {
                            showDeleteConfirmation = true
                        } label: {
                            Label("Eliminar lista", systemImage: "trash")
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
        .alert("Renombrar lista", isPresented: $showRenameAlert) {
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
            Button("Eliminar lista", role: .destructive) {
                deletePlaylist()
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Tus canciones seguirán en tu biblioteca.")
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
        VStack(spacing: Theme.Spacing.md) {
            ArtworkView(
                source: artwork,
                resolution: .large,
                cornerRadius: colors.radii.card
            )
            .frame(maxWidth: 200)
            .padding(.top, Theme.Spacing.sm)

            VStack(spacing: Theme.Spacing.xxs) {
                Text(playlistName)
                    .font(Theme.Typography.screenTitle)
                    .foregroundStyle(colors.text)
                    .multilineTextAlignment(.center)

                Text(songCountText(songs.count))
                    .font(Theme.Typography.rowSubtitle)
                    .foregroundStyle(colors.textMuted)
            }
            .padding(.horizontal, Theme.Spacing.md)

            Button {
                recordRecentContext()
                playback.play(songs.compactMap(\.track), startAt: 0)
            } label: {
                Label("Reproducir", systemImage: "play.fill")
            }
            .buttonStyle(AccentPillButtonStyle())
            .disabled(songs.isEmpty)
            .accessibilityLabel("Reproducir")
            .accessibilityHint("Reproduce todas las canciones de la lista")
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
        playback.play(tracks, startAt: startIndex)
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
