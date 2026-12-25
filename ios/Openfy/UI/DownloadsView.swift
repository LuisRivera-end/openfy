import SwiftUI

struct DownloadListSnapshot: Sendable {
    struct Entry: Identifiable, Sendable {
        let record: DownloadRecord
        let song: SongRecord

        var id: String { record.id }
    }

    let entries: [Entry]
    let readySongs: [SongRecord]
    let states: Set<DownloadState>

    init(records: [String: DownloadRecord] = [:], songs: [String: SongRecord] = [:]) {
        let sorted = records.values.compactMap { record -> Entry? in
            guard record.downloadState != .removed, let song = songs[record.id] else { return nil }
            return Entry(record: record, song: song)
        }.sorted { lhs, rhs in
            let left = Self.rank(lhs.record.downloadState)
            let right = Self.rank(rhs.record.downloadState)
            if left != right { return left < right }
            let order = lhs.song.title.localizedCaseInsensitiveCompare(rhs.song.title)
            return order == .orderedSame ? lhs.id < rhs.id : order == .orderedAscending
        }
        entries = sorted
        readySongs = sorted.compactMap { $0.record.downloadState == .ready ? $0.song : nil }
        states = Set(records.values.map(\.downloadState))
    }

    private static func rank(_ state: DownloadState) -> Int {
        switch state {
        case .downloading, .verifying: return 0
        case .queued: return 1
        case .paused: return 2
        case .error: return 3
        case .ready: return 4
        case .removing, .removed: return 5
        }
    }
}

/// Refresh on demand at most once every two seconds during a burst of transfers.
struct DownloadStorageUsage: ViewModifier {
    @Binding var bytes: Int64
    var active: Bool = true
    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var downloads: DownloadManager
    @State private var lastScan: ContinuousClock.Instant?

    func body(content: Content) -> some View {
        content.task(id: active ? library.downloadRevision : nil) {
            guard active else { return }
            if let lastScan {
                try? await Task.sleep(until: lastScan.advanced(by: .seconds(2)), clock: .continuous)
            }
            guard !Task.isCancelled else { return }
            lastScan = .now
            let measured = await downloads.usedBytes()
            if !Task.isCancelled { bytes = measured }
        }
    }
}

/// Offline downloads screen showing storage usage, active/completed downloads, and per-item controls.
struct DownloadsView: View {
    var onOpenSearch: (() -> Void)? = nil
    var isActive = true
    private typealias Entry = DownloadListSnapshot.Entry
    @State private var snapshot = DownloadListSnapshot()
    @State private var hasLoaded = false

    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var downloads: DownloadManager
    @EnvironmentObject private var playback: PlaybackController
    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var usedBytes: Int64 = 0

    @State private var updateError: String?
    @State private var menuEntry: Entry?

    private var maintainedPlaylists: [PlaylistRecord] {
        library.playlists.filter(\.keepDownloaded)
    }

    private var hasCollections: Bool {
        library.keepFavoritesDownloaded || !maintainedPlaylists.isEmpty
    }

    private var readySongs: [SongRecord] { snapshot.readySongs }

    private var usedSpaceText: String {
        ByteCountFormatter.string(fromByteCount: usedBytes, countStyle: .file)
    }

    private var listVersion: [UInt64] {
        isActive ? [library.downloadRevision, library.songRevision] : []
    }

    var body: some View {
        let _ = MixStallTrace.shared.redraw("downloads")
        Group {
            if !hasLoaded {
                Color.clear
            } else if snapshot.entries.isEmpty && !hasCollections {
                emptyState
            } else {
                downloadsList
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(OpenfyScreenBackground())
        .navigationTitle("Descargas")
        .background(NavigationTitleFont().frame(width: 0, height: 0))
        .navigationBarTitleDisplayMode(.large)
        .openfyNavigationBarBackground(colors: colors, reduceTransparency: reduceTransparency)
        .alert("No se pudo actualizar la lista", isPresented: Binding(
            get: { updateError != nil },
            set: { if !$0 { updateError = nil } }
        )) {
            Button("Aceptar", role: .cancel) {}
        } message: {
            Text(updateError ?? "")
        }
        .sheet(item: $menuEntry) { entry in
            OpenfySheetMenu(
                header: OpenfySheetMenuHeader(title: entry.song.title),
                items: library.downloads[entry.id].map { downloadMenuItems(for: $0) } ?? []
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.hidden)
        }
        .modifier(DownloadStorageUsage(bytes: $usedBytes, active: isActive))
        .task(id: listVersion) {
            guard isActive else { return }
            let records = library.downloads
            let songs = library.songsById
            let next = await Task.detached(priority: .userInitiated) {
                DownloadListSnapshot(records: records, songs: songs)
            }.value
            guard !Task.isCancelled else { return }
            snapshot = next
            hasLoaded = true
        }
    }

    private var emptyState: some View {
        VStack(spacing: Theme.Spacing.sm) {
            Image(systemName: "arrow.down.circle")
                .font(.largeTitle)
                .foregroundStyle(colors.textMuted)
                .accessibilityHidden(true)

            Text("Aún no hay descargas")
                .appFont(.sectionTitle)
                .foregroundStyle(colors.text)
                .multilineTextAlignment(.center)

            Text("Descarga canciones desde su menú para escucharlas sin conexión.")
                .appFont(.rowSubtitle)
                .foregroundStyle(colors.secondaryForeground)
                .multilineTextAlignment(.center)

            if let onOpenSearch {
                Button {
                    onOpenSearch()
                } label: {
                    Label("Buscar música", systemImage: "magnifyingglass")
                }
                .buttonStyle(AccentPillButtonStyle())
                .padding(.top, Theme.Spacing.xs)
            }
        }
        .padding(Theme.Spacing.xl)
    }

    private var downloadsList: some View {
        List {
            Section {
                downloadsHeader
                    .padding(.vertical, Theme.Spacing.xs)
                    .listRowBackground(colors.surface)
                    .listRowSeparatorTint(colors.line)
            }

            queueControls
            if hasCollections {
                Section("Se mantienen descargadas") {
                    if library.keepFavoritesDownloaded {
                        maintainedRow("Favoritas") { library.setKeepFavoritesDownloaded(false) }
                    }
                    ForEach(maintainedPlaylists) { playlist in
                        maintainedRow(playlist.name) {
                            do { try library.setPlaylistKeepDownloaded(id: playlist.id, keepDownloaded: false) }
                            catch { updateError = libraryErrorMessage(error) }
                        }
                    }
                }
            }

            Section {
                ForEach(snapshot.entries) { entry in
                    VStack(alignment: .leading, spacing: 0) {
                        SongRowView(
                            record: entry.song,
                            isCurrent: playback.current?.songId == entry.song.id,
                            isPlaying: playback.isPlaying(songId: entry.song.id),
                            swipeActions: .none
                        ) {
                            playReady(startingAt: entry)
                        }

                        HStack {
                            if entry.record.downloadState != .ready {
                                downloadStatusBanner(for: entry.record)
                            }
                            Spacer(minLength: 0)
                            Button {
                                menuEntry = entry
                            } label: {
                                Image(systemName: "arrow.down.circle")
                                    .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(colors.text)
                            .accessibilityLabel("Opciones de descarga de \(entry.song.title)")
                        }
                    }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .listRowSeparatorTint(colors.line)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) {
                            downloads.remove(entry.record.id)
                        } label: {
                            Label("Quitar", systemImage: "trash")
                        }
                    }
                    .swipeActions(edge: .leading, allowsFullSwipe: true) {
                        leadingSwipeAction(for: entry.record)
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .contentMargins(.bottom, Theme.Spacing.xl, for: .scrollContent)
    }

    @ViewBuilder
    private var queueControls: some View {
        let states = snapshot.states
        if states.contains(.queued) || states.contains(.downloading) {
            queueAction("Pausar todo", icon: "pause.circle") { downloads.pauseAll() }
        }
        if states.contains(.paused) {
            queueAction("Reanudar todo", icon: "play.circle") { downloads.resumeAll() }
        }
        if states.contains(.error) {
            queueAction("Reintentar fallidas", icon: "arrow.clockwise") { downloads.retryFailed() }
        }
    }

    private func queueAction(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .frame(maxWidth: .infinity, minHeight: Theme.Size.minTouchTarget, alignment: .leading)
                .contentShape(Rectangle())
        }
        .foregroundStyle(colors.accentText)
        .listRowBackground(colors.surface)
        .accessibilityLabel(title)
    }

    private func maintainedRow(_ title: String, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
            Text(title).appFont(.rowTitle).foregroundStyle(colors.text)
            Button(action: action) {
                Text("Dejar de actualizar")
                    .frame(minHeight: Theme.Size.minTouchTarget)
            }
            .buttonStyle(.plain)
            .foregroundStyle(colors.accentText)
            .accessibilityLabel("Dejar de actualizar \(title)")
        }
        .listRowBackground(colors.surface)
    }

    @ViewBuilder
    private var downloadsHeader: some View {
        let summary = VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
            Text("\(songCountText(readySongs.count)) · \(usedSpaceText)")
                .appFont(.rowTitle)
                .foregroundStyle(colors.text)
        }
        .accessibilityElement(children: .combine)

        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                summary
                if !readySongs.isEmpty {
                    playAllButton
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Theme.Spacing.sm) {
                    summary
                        .fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: Theme.Spacing.xs)
                    if !readySongs.isEmpty {
                        playAllButton
                    }
                }
                VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    summary
                    if !readySongs.isEmpty {
                        playAllButton
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var playAllButton: some View {
        Button {
            playback.play(readySongs.compactMap(\.track), startAt: 0)
        } label: {
            HStack(spacing: Theme.Spacing.xs) {
                Image(systemName: "play.fill")
                    .accessibilityHidden(true)
                Text("Reproducir")
            }
            .fixedSize(horizontal: true, vertical: true)
        }
        .buttonStyle(AccentPillButtonStyle())
        .layoutPriority(1)
        .accessibilityLabel("Reproducir descargas")
    }

    private func downloadMenuItems(for record: DownloadRecord) -> [OpenfySheetMenuItem] {
        var items: [OpenfySheetMenuItem] = []
        switch record.downloadState {
        case .queued, .downloading:
            items.append(OpenfySheetMenuItem(title: "Pausar", systemImage: "pause.circle") {
                downloads.pause(record.id)
            })
        case .paused:
            items.append(OpenfySheetMenuItem(title: "Reanudar", systemImage: "play.circle") {
                downloads.resume(record.id)
            })
        case .error:
            items.append(OpenfySheetMenuItem(title: "Reintentar", systemImage: "arrow.clockwise") {
                downloads.retry(record.id)
            })
        case .ready, .verifying, .removing, .removed:
            break
        }
        items.append(OpenfySheetMenuItem(
            title: "Quitar descarga", systemImage: "trash", role: .destructive,
            isDisabled: record.downloadState == .removing || record.downloadState == .removed
        ) {
            downloads.remove(record.id)
        })
        return items
    }

    @ViewBuilder
    private func leadingSwipeAction(for record: DownloadRecord) -> some View {
        switch record.downloadState {
        case .queued, .downloading:
            Button {
                downloads.pause(record.id)
            } label: {
                Label("Pausar", systemImage: "pause.circle")
            }
            .tint(colors.textMuted)

        case .paused:
            Button {
                downloads.resume(record.id)
            } label: {
                Label("Reanudar", systemImage: "play.circle")
            }
            .tint(colors.accent)

        case .error:
            Button {
                downloads.retry(record.id)
            } label: {
                Label("Reintentar", systemImage: "arrow.clockwise")
            }
            .tint(colors.accent)

        case .ready, .verifying, .removing, .removed:
            EmptyView()
        }
    }

    private func downloadStatusBanner(for record: DownloadRecord) -> some View {
        let state = record.downloadState
        let fraction = progressFraction(for: record)
        let statusText = statusDescription(for: record, fraction: fraction)

        return VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
            Text(statusText)
                .appFont(.caption)
                .foregroundStyle(state == .error ? colors.danger : colors.textMuted)
                .lineLimit(2)

            if state == .downloading || state == .paused {
                if let fraction {
                    ProgressView(value: fraction)
                        .tint(colors.accent)
                } else if state == .downloading {
                    ProgressView()
                        .tint(colors.accent)
                }
            } else if state == .verifying {
                ProgressView()
                    .tint(colors.accent)
            }
        }
        .padding(.leading, Theme.Spacing.md + Theme.Size.rowArtwork + Theme.Spacing.sm)
        .padding(.trailing, Theme.Spacing.md)
        .padding(.bottom, Theme.Spacing.xs)
        .accessibilityElement(children: .combine)
    }

    private func progressFraction(for record: DownloadRecord) -> Double? {
        if let live = downloads.progress[record.id], live.isFinite {
            return min(max(live, 0), 1)
        }
        if record.total > 0 {
            return min(max(Double(record.bytes) / Double(record.total), 0), 1)
        }
        return nil
    }

    private func statusDescription(for record: DownloadRecord, fraction: Double?) -> String {
        switch record.downloadState {
        case .queued:
            return "En cola"
        case .downloading:
            if let fraction {
                return "Descargando \(Int((fraction * 100).rounded())) %"
            }
            return "Descargando…"
        case .paused:
            if let fraction {
                return "En pausa · \(Int((fraction * 100).rounded())) %"
            }
            return "En pausa"
        case .verifying:
            return "Verificando audio…"
        case .error:
            if let message = record.error, !message.isEmpty {
                return message
            }
            return "Error al descargar"
        case .removing:
            return "Eliminando descarga…"
        case .ready, .removed:
            return ""
        }
    }

    private func playReady(startingAt entry: Entry) {
        guard entry.record.downloadState == .ready else {
            if let track = entry.song.track {
                playback.play([track], startAt: 0)
            } else {
                menuEntry = entry
            }
            return
        }
        let tracks = readySongs.compactMap(\.track)
        guard let index = tracks.firstIndex(where: { $0.songId == entry.song.id }) else { return }
        playback.play(tracks, startAt: index)
    }
}
