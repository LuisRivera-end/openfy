import SwiftUI
import UIKit

/// Remote album detail page with always-dark artwork tinting, large cover art,
/// centered title, separately linked artists, expandable description,
/// unified collection action bar with persistent "Mantener descargado", in-collection
/// search/filter, and native swipe actions.
struct AlbumDetailPage: View {
    @ObservedObject var model: DetailModel

    @EnvironmentObject private var playback: PlaybackController
    @EnvironmentObject private var recents: RecentContextStore
    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var downloads: DownloadManager
    @ObservedObject private var keptAlbums = AlbumKeepDownloadedStore.shared
    @Environment(\.openfyColors) private var colors
    @Environment(\.openfyDockHeight) private var dockHeight
    @Environment(\.openfyOpenSongDetail) private var openDetail
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var dominantTintHex: String?
    @State private var titleScrolledAway = false
    @State private var leavingAlbum = false
    @State private var filterState = CollectionFilterState()
    @State private var filterStats: [String: SongListeningStats] = [:]
    @State private var showFilterSheet = false
    @State private var showOptionsSheet = false
    @State private var showDescriptionSheet = false
    @State private var showDownloadConfirmation = false
    @State private var enableKeepDownloadedOnConfirm = false
    @State private var showKeepDownloadedDialog = false
    @State private var errorMessage: String?

    private var albumId: String {
        if case let .album(id, _) = model.target { return id }
        return ""
    }

    private var activeColors: OpenfyColors {
        colors.resolvedAlbumTintedDark(dominantHex: dominantTintHex)
    }

    private var isKeepDownloaded: Bool {
        keptAlbums.isKeptDownloaded(albumId: albumId)
    }

    private var isSaved: Bool {
        library.savedAlbum(id: albumId) != nil
    }

    private var saveLabel: String {
        isSaved ? "Quitar de tu biblioteca" : "Guardar en tu biblioteca"
    }

    /// Keeps the whole album in the library, without downloading it or adding loose songs.
    private func toggleSaved() {
        do {
            try library.toggleSavedAlbum(YouTubeAlbumDetail(
                id: albumId, title: model.title, artists: model.albumArtists, artwork: model.artwork,
                year: model.albumYear, songs: model.songs, description: nil
            ))
        } catch {
            errorMessage = libraryErrorMessage(error)
        }
    }

    private var filteredSongs: [YouTubeSong] {
        CollectionFilterEngine.apply(
            songs: model.songs,
            state: filterState,
            downloads: library.downloads,
            songsById: library.songsById,
            stats: filterStats
        )
    }

    private var filterableSongs: [SongFilterOptions.Song] {
        model.songs.map { song in
            SongFilterOptions.Song(song: song, record: library.songsById[SongRecord.youtubeId(song.videoId)])
        }
    }

    private var originalTrackNumbersByVideoId: [String: Int] {
        var result: [String: Int] = [:]
        result.reserveCapacity(model.songs.count)
        for (index, song) in model.songs.enumerated() {
            result[song.videoId] = DetailModel.trackNumber(for: song, at: index)
        }
        return result
    }

    private var downloadableAlbumSongs: [YouTubeSong] {
        model.songs.filter { song in
            let id = SongRecord.youtubeId(song.videoId)
            let isReady = library.songsById[id]?.offlineReady == true
                || library.downloads[id]?.downloadState == .ready
            return !isReady
        }
    }

    private var downloadState: CollectionDownloadState {
        CollectionDownloadProgress.state(
            songIds: model.songs.map { SongRecord.youtubeId($0.videoId) },
            downloads: library.downloads,
            progress: downloads.progress,
            songsById: library.songsById,
            isKeptDownloaded: isKeepDownloaded
        )
    }

    private var motionArtistName: String {
        (model.albumArtists.first?.name ?? model.songs.first?.artists.first ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isAlbumDownloadedForMotion: Bool {
        isKeepDownloaded || downloadState == .downloaded
    }

    private var isAlbumPlaying: Bool {
        guard playback.isPlaying, let currentId = playback.current?.songId else { return false }
        return model.songs.contains(where: { SongRecord.youtubeId($0.videoId) == currentId })
    }

    private var shareURL: URL? {
        let trimmed = albumId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            return nil
        }
        return URL(string: "https://music.youtube.com/browse/\(encoded)")
    }

    private var albumTrackSummary: String {
        var parts: [String] = []
        if !model.songs.isEmpty {
            parts.append(songCountText(model.songs.count))
        }
        let duration = model.formattedTotalDuration
        if !duration.isEmpty {
            parts.append(duration)
        }
        return parts.joined(separator: "   ")
    }

    var body: some View {
        let _ = MixStallTrace.shared.redraw("album")
        let active = activeColors

        GeometryReader { proxy in
            let viewportWidth = max(1, proxy.size.width)

            SongList(bottomInset: Theme.Spacing.xl + dockHeight) {
                albumHeader(colors: active, viewportWidth: viewportWidth)
                    .padding(.bottom, OpenfyLayout.itemGap)

                if model.isLoading && !model.hasLoaded {
                    DetailLoadingSkeleton(kind: .album)
                } else if let error = model.errorMessage, !model.hasLoaded {
                    DetailErrorState(message: error) {
                        Task { await model.load() }
                    }
                } else {
                    albumTracksContent(colors: active, viewportWidth: viewportWidth)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .clipped()
        }
        .background(active.bg.ignoresSafeArea())
        .detailSurface(active)
        .navigationTitle("")
        .background(AlbumNavigationObserver(leaving: $leavingAlbum).frame(width: 0, height: 0))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text(model.title)
                    .appFont(.headline)
                    .foregroundStyle(active.text)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .opacity(titleScrolledAway && !leavingAlbum ? 1 : 0)
                    .accessibilityHidden(!titleScrolledAway || leavingAlbum)
                    .accessibilityIdentifier("openfy.album.compactTitle")
            }
            DetailOptionsToolbar(
                label: "Opciones del álbum",
                identifier: "openfy.album.options",
                tint: active.text,
                isLoading: !model.hasLoaded && model.errorMessage == nil,
                isPresented: $showOptionsSheet
            )
        }
        .modifier(DetailNavigationBarChrome(
            colors: active,
            isTransparentHero: false,
            isAlwaysDark: true,
            reduceTransparency: reduceTransparency
        ))
        .remembersFilters($filterState, stats: $filterStats, key: "album:\(albumId)")
        .sheet(isPresented: $showFilterSheet) {
            CollectionFilterSheet(state: $filterState, songs: filterableSongs)
                .environment(\.openfyColors, active)
                .environment(\.colorScheme, .dark)
        }
        .sheet(isPresented: $showDescriptionSheet) {
            if let description = model.descriptionText {
                DetailDescriptionSheet(
                    heading: "Acerca de este álbum",
                    subjectTitle: model.title,
                    artwork: model.artwork,
                    isCircularArtwork: false,
                    text: description,
                    attribution: "Texto de YouTube Music"
                )
                .environment(\.openfyColors, active)
                .environment(\.colorScheme, .dark)
            }
        }
        .openfySheetMenu(
            isPresented: $showOptionsSheet,
            header: OpenfySheetMenuHeader(
                title: model.title,
                subtitle: model.albumArtists.map(\.name).joined(separator: ", "),
                artwork: .remote(model.artwork),
                isCircularArtwork: false
            ),
            items: albumMenuItems
        )
        .environment(\.openfyColors, active)
        .environment(\.colorScheme, .dark)
        .confirmationDialog(
            "¿Descargar \(songCountText(downloadableAlbumSongs.count))?",
            isPresented: $showDownloadConfirmation,
            titleVisibility: .visible
        ) {
            Button("Descargar") {
                if enableKeepDownloadedOnConfirm {
                    enableKeepDownloadedOnConfirm = false
                    applyKeepDownloaded(true)
                } else {
                    enqueueAlbumDownloads()
                }
            }
            Button("Cancelar", role: .cancel) {
                enableKeepDownloadedOnConfirm = false
            }
        }
        .confirmationDialog(
            "Descarga del álbum",
            isPresented: $showKeepDownloadedDialog,
            titleVisibility: .visible
        ) {
            if isKeepDownloaded {
                Button("Dejar de mantener descargado") {
                    applyKeepDownloaded(false)
                }
            } else {
                Button("Mantener descargado") {
                    requestToggleKeepDownloaded()
                }
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text(
                isKeepDownloaded
                    ? "Las canciones ya descargadas seguirán disponibles en tu iPhone."
                    : "Mantendrá este álbum disponible sin conexión aunque cambien sus pistas."
            )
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
        .task {
            if !model.hasLoaded && !model.isLoading {
                await model.load()
            }
            syncKeepDownloadedIfNeeded()
        }
        .onChange(of: model.songs) { _, _ in
            syncKeepDownloadedIfNeeded()
        }
        .task(id: model.artwork ?? "none") {
            if let cached = AlbumTint.cachedDominantHex(for: model.artwork) {
                dominantTintHex = cached
                return
            }
            let extracted = await AlbumTint.extractDominantHex(fromArtwork: model.artwork)
            guard !Task.isCancelled else { return }
            if reduceMotion {
                dominantTintHex = extracted
            } else {
                withAnimation(.easeInOut(duration: 0.25)) {
                    dominantTintHex = extracted
                }
            }
        }
    }

    // MARK: - Album Header

    private func albumHeader(colors active: OpenfyColors, viewportWidth: CGFloat) -> some View {
        let coverSize = min(216, max(160, min(viewportWidth * 0.56, viewportWidth - OpenfyLayout.gutter * 2)))
        let isPlaceholder = !model.hasLoaded && model.errorMessage == nil
        let secondaryStyle: IconCircleStyle = active.style == .clay || active.style == .minimal ? .normal : .glass

        return VStack(alignment: .leading, spacing: 16) {
            // MARK: - Album Cover (Phase 6 motion art insertion point)
            HStack {
                Spacer(minLength: 0)
                Group {
                    if isPlaceholder && model.artwork == nil {
                        RoundedRectangle(cornerRadius: active.radii.card, style: .continuous)
                            .fill(active.raised)
                            .frame(width: coverSize, height: coverSize)
                    } else {
                        let albumTitle = model.title.trimmingCharacters(in: .whitespacesAndNewlines)
                        ArtworkView(
                            source: model.artwork,
                            resolution: .large,
                            cornerRadius: active.radii.card,
                            isCircular: false
                        )
                        .overlay {
                            if !motionArtistName.isEmpty && !albumTitle.isEmpty {
                                MotionArtworkOverlay(
                                    artist: motionArtistName,
                                    album: albumTitle,
                                    isPlaying: true,
                                    isDownloaded: isAlbumDownloadedForMotion
                                )
                                .clipShape(RoundedRectangle(cornerRadius: active.radii.card, style: .continuous))
                            }
                        }
                        .frame(width: coverSize, height: coverSize)
                    }
                }
                .shadow(
                    color: active.style == .minimal
                        ? .clear
                        : (active.clay?.dropContact ?? active.scrim.opacity(0.32)),
                    radius: active.style == .minimal ? 0 : 14,
                    x: 0,
                    y: active.style == .minimal ? 0 : 8
                )
                Spacer(minLength: 0)
            }
            .padding(.top, 12)

            VStack(spacing: 6) {
                Text(model.title)
                    .accessibilityIdentifier(model.hasLoaded ? "openfy.album.loadedTitle" : "openfy.album.pendingTitle")
                    .openfyFont(.headlineMedium)
                    .foregroundStyle(active.text)
                    .multilineTextAlignment(.center)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 4 : 3)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .onGeometryChange(for: Bool.self) { proxy in
                        proxy.frame(in: .scrollView).maxY <= 0
                    } action: { hidden in
                        titleScrolledAway = hidden
                    }

                if !model.albumArtists.isEmpty {
                    albumArtistsFlow(colors: active)
                } else if isPlaceholder {
                    Text("Artista del álbum")
                        .openfyFont(.bodyLarge)
                        .foregroundStyle(active.secondaryForeground)
                        .redacted(reason: .placeholder)
                }

                if let year = model.albumYear {
                    Text(String(year))
                        .openfyFont(.bodyMedium, monospacedDigits: true)
                        .foregroundStyle(active.secondaryForeground)
                } else if isPlaceholder {
                    Text("2026")
                        .openfyFont(.bodyMedium, monospacedDigits: true)
                        .foregroundStyle(active.secondaryForeground)
                        .redacted(reason: .placeholder)
                }

                if let description = model.descriptionText {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(description)
                            .openfyFont(.bodyMedium)
                            .foregroundStyle(active.secondaryForeground)
                            .lineLimit(3)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)

                        Button("Más") {
                            showDescriptionSheet = true
                        }
                        .buttonStyle(.plain)
                        .openfyFont(.labelLarge)
                        .foregroundStyle(active.style == .clay || active.style == .minimal ? active.accentText : active.text)
                        .frame(minHeight: OpenfyLayout.minTouchTarget, alignment: .leading)
                        .contentShape(Rectangle())
                        .accessibilityLabel("Más información sobre \(model.title)")
                    }
                    .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, OpenfyLayout.gutter)

            HStack(spacing: 16) {
                IconCircleButton(
                    systemImage: "shuffle",
                    accessibilityLabel: "Aleatorio",
                    style: secondaryStyle,
                    size: 44
                ) {
                    playShuffled()
                }
                .disabled(filteredSongs.isEmpty || isPlaceholder)

                PlayingScope({ isAlbumPlaying }) { isPlaying in
                    PlayCircleButton(
                        isPlaying: isPlaying,
                        size: 56,
                        accessibilityLabel: isPlaying ? "Pausar" : "Reproducir"
                    ) {
                        if isPlaying { playback.pause() } else { playVisible(startingAt: 0) }
                    }
                }
                .disabled(filteredSongs.isEmpty || isPlaceholder)

                CollectionDownloadButton(
                    state: downloadState,
                    style: secondaryStyle
                ) {
                    handleAlbumDownloadButtonTap()
                }
                .disabled(model.songs.isEmpty || isPlaceholder)

                IconCircleButton(
                    systemImage: isSaved ? "bookmark.fill" : "bookmark",
                    accessibilityLabel: saveLabel,
                    style: secondaryStyle,
                    size: 44
                ) {
                    toggleSaved()
                }
                .disabled(model.songs.isEmpty || isPlaceholder)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, OpenfyLayout.gutter)
            .allowsHitTesting(!isPlaceholder)
            .opacity(isPlaceholder ? 0.65 : 1)

            if model.hasLoaded && !albumTrackSummary.isEmpty {
                Text(albumTrackSummary)
                    .frame(maxWidth: .infinity)
                    .multilineTextAlignment(.center)
                    .openfyFont(.bodyMedium, monospacedDigits: true)
                    .foregroundStyle(active.secondaryForeground)
                    .padding(.horizontal, OpenfyLayout.gutter)
            }

            if model.hasLoaded && !model.songs.isEmpty {
                CollectionSearchField(
                    text: $filterState.query,
                    hasActiveFilters: filterState.hasActiveFilters,
                    filteredCount: filterState.isFilteringOrSearching ? filteredSongs.count : nil,
                    onFilter: { showFilterSheet = true }
                )
                .padding(.horizontal, OpenfyLayout.gutter)
            }
        }
        .frame(width: viewportWidth, alignment: .leading)
    }

    private func albumArtistsFlow(colors active: OpenfyColors) -> some View {
        WrappingFlowLayout(horizontalSpacing: Theme.Spacing.sm, verticalSpacing: Theme.Spacing.xxs) {
            ForEach(Array(model.albumArtists.enumerated()), id: \.offset) { _, artist in
                if let artistId = artist.id, !artistId.isEmpty {
                    Button {
                        openDetail(.artist(id: artistId, name: artist.name))
                    } label: {
                        HStack(spacing: 2) {
                            Text(artist.name)
                                .openfyFont(.titleSmall)
                                .foregroundStyle(active.text)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(active.secondaryForeground)
                                .accessibilityHidden(true)
                        }
                        .frame(minWidth: OpenfyLayout.minTouchTarget, minHeight: OpenfyLayout.minTouchTarget)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Artista: \(artist.name)")
                    .accessibilityHint("Abre el perfil del artista")
                } else {
                    Text(artist.name)
                        .openfyFont(.titleSmall)
                        .foregroundStyle(active.secondaryForeground)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .center)
    }

    // MARK: - Tracks List

    @ViewBuilder
    private func albumTracksContent(colors active: OpenfyColors, viewportWidth: CGFloat) -> some View {
        let visible = filteredSongs
        let numbers = originalTrackNumbersByVideoId

        if model.songs.isEmpty {
            Text("Aún no hay canciones")
                .openfyFont(.bodyMedium)
                .foregroundStyle(active.secondaryForeground)
                .frame(width: viewportWidth, alignment: .center)
                .padding(.vertical, Theme.Spacing.xl)
        } else if visible.isEmpty {
            DetailEmptyMatchesState {
                filterState.reset()
            }
            .frame(width: viewportWidth)
        } else {
            ForEach(Array(visible.enumerated()), id: \.element.videoId) { index, song in
                let trackNumber = numbers[song.videoId] ?? DetailModel.trackNumber(for: song, at: index)

                VStack(spacing: 0) {
                    SongRowView(
                        song: song,
                        leading: .number(trackNumber),
                        onSelect: {
                            playVisible(startingAt: index)
                        }
                    )

                    if index < visible.count - 1 {
                        OpenfyDivider(leadingInset: Theme.Spacing.md + 28 + Theme.Spacing.sm)
                    }
                }
            }
        }
    }

    // MARK: - Options Sheet Menu Items

    private var albumMenuItems: [OpenfySheetMenuItem] {
        var items: [OpenfySheetMenuItem] = []

        if !model.songs.isEmpty {
            items.append(OpenfySheetMenuItem(
                id: "album.playNext",
                title: "Reproducir a continuación",
                systemImage: "text.insert"
            ) {
                recordRecentContext()
                playback.userPlayNext(filteredSongs.map(Track.init(song:)))
            })

            items.append(OpenfySheetMenuItem(
                id: "album.addToQueue",
                title: "Añadir a la cola",
                systemImage: "text.append"
            ) {
                recordRecentContext()
                playback.userAddToQueue(filteredSongs.map(Track.init(song:)))
            })

            items.append(OpenfySheetMenuItem(
                id: "album.keepDownloaded",
                title: "Mantener descargado",
                subtitle: isKeepDownloaded ? "Sincronizado sin conexión" : nil,
                systemImage: isKeepDownloaded ? "arrow.down.circle.fill" : "arrow.down.circle",
                role: isKeepDownloaded ? .accent : .standard,
                isChecked: isKeepDownloaded
            ) {
                requestToggleKeepDownloaded()
            })

            items.append(OpenfySheetMenuItem(
                id: "album.saveToLibrary",
                title: saveLabel,
                systemImage: isSaved ? "bookmark.fill" : "bookmark"
            ) {
                toggleSaved()
            })
        }

        if let url = shareURL {
            items.append(OpenfySheetMenuItem(
                id: "album.share",
                title: "Compartir",
                systemImage: "square.and.arrow.up"
            ) {
                DetailSharePresenter.present(url: url)
            })
        }

        if model.descriptionText != nil {
            items.append(OpenfySheetMenuItem(
                id: "album.about",
                title: "Acerca de este álbum",
                systemImage: "info.circle"
            ) {
                showDescriptionSheet = true
            })
        }

        return items
    }

    // MARK: - Playback & Download Actions

    private var recentContext: RecentContext? {
        guard case let .album(id, _) = model.target else { return nil }
        return RecentContext(
            kind: .album,
            id: id,
            title: model.title,
            subtitle: model.subtitle,
            artwork: model.artwork
        )
    }

    private func recordRecentContext() {
        if let recentContext { recents.record(recentContext) }
    }

    private func playVisible(startingAt index: Int) {
        let visible = filteredSongs
        guard visible.indices.contains(index) else { return }
        recordRecentContext()
        playback.play(visible.map(Track.init(song:)), startAt: index, context: model.title, origin: recentContext)
    }

    private func playShuffled() {
        let visible = filteredSongs
        guard !visible.isEmpty else { return }
        recordRecentContext()
        playback.playShuffled(visible.map(Track.init(song:)), context: model.title, origin: recentContext)
    }

    private func handleAlbumDownloadButtonTap() {
        switch downloadState {
        case .downloaded, .keptDownloaded:
            showKeepDownloadedDialog = true
        case .queued, .downloading:
            showKeepDownloadedDialog = true
        case .idle:
            let pending = downloadableAlbumSongs
            guard !pending.isEmpty else {
                showKeepDownloadedDialog = true
                return
            }
            if pending.count > 10 {
                enableKeepDownloadedOnConfirm = false
                showDownloadConfirmation = true
            } else {
                enqueueAlbumDownloads()
            }
        }
    }

    private func enqueueAlbumDownloads() {
        for song in downloadableAlbumSongs {
            downloads.enqueue(song)
        }
    }

    private func requestToggleKeepDownloaded() {
        let next = !isKeepDownloaded
        if next && downloadableAlbumSongs.count > 10 {
            enableKeepDownloadedOnConfirm = true
            showDownloadConfirmation = true
            return
        }
        applyKeepDownloaded(next)
    }

    private func applyKeepDownloaded(_ enabled: Bool) {
        _ = keptAlbums.setKeepDownloaded(
            albumId: albumId,
            title: model.title,
            artwork: model.artwork,
            songs: model.songs,
            enabled: enabled,
            library: library,
            downloads: downloads
        )
    }

    private func syncKeepDownloadedIfNeeded() {
        guard model.hasLoaded, !model.songs.isEmpty else { return }
        _ = keptAlbums.syncIfKept(
            albumId: albumId,
            title: model.title,
            artwork: model.artwork,
            songs: model.songs,
            library: library,
            downloads: downloads
        )
    }
}

/// During an interactive pop UIKit slides the title past the trailing toolbar item.
/// Hide it at the start, and restore it on cancellation or when returning from an artist.
private struct AlbumNavigationObserver: UIViewControllerRepresentable {
    @Binding var leaving: Bool

    func makeUIViewController(context: Context) -> Controller {
        let controller = Controller()
        controller.setLeaving = { leaving = $0 }
        return controller
    }

    func updateUIViewController(_ controller: Controller, context: Context) {}

    final class Controller: UIViewController {
        var setLeaving: ((Bool) -> Void)?

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            guard transitionCoordinator?.isInteractive == true else { return }
            setLeaving?(true)
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            setLeaving?(false)
        }
    }
}
