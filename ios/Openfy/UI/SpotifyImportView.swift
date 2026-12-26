import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import ZIPFoundation
#endif

/// Spotify data export import screen with instructions, file picker, resumable progress,
/// and Importadas / Por revisar / No encontradas result tabs. Twin of Android's `SpotifyImportScreen.kt`.
struct SpotifyImportView: View {
    enum ResultTab: Int, CaseIterable, Identifiable {
        case imported = 0
        case review = 1
        case missing = 2

        var id: Int { rawValue }

        var title: String {
            switch self {
            case .imported: return "Importadas"
            case .review: return "Por revisar"
            case .missing: return "No encontradas"
            }
        }

        var emptyMessage: String {
            switch self {
            case .imported: return "Aún no hay canciones importadas."
            case .review: return "No hay coincidencias por revisar."
            case .missing: return "No quedan canciones sin encontrar."
            }
        }
    }

    private static let spotifyPrivacyURL = URL(string: "https://www.spotify.com/account/privacy/")!
    #if os(macOS)
    private static let allowedFileTypes: [UTType] = [.zip, .json, .folder]
    #else
    private static let allowedFileTypes: [UTType] = [.zip, .json]
    #endif

    let onOpenSearch: (() -> Void)?

    @EnvironmentObject private var importer: SpotifyImporter
    @EnvironmentObject private var search: SearchModel
    @Environment(\.openfyColors) private var colors
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var selectedTab: ResultTab = .imported
    @State private var isPickerPresented = false
    @State private var showDiscardConfirmation = false
    @State private var pickerErrorMessage: String?
    #if os(macOS)
    @State private var isReadingFolder = false
    @State private var folderLoadTask: Task<Void, Never>?
    #endif

    init(onOpenSearch: (() -> Void)? = nil) {
        self.onOpenSearch = onOpenSearch
    }

    private var controlsDisabled: Bool {
        #if os(macOS)
        return importer.isRunning || importer.isBusy || isReadingFolder || importer.phase == .loading
        #else
        return importer.isRunning || importer.isBusy || importer.phase == .loading
        #endif
    }

    private var showsLoading: Bool {
        #if os(macOS)
        return importer.isBusy || importer.phase == .loading || isReadingFolder
        #else
        return importer.isBusy || importer.phase == .loading
        #endif
    }

    private var activeErrorMessage: String? {
        importer.errorMessage ?? pickerErrorMessage
    }

    private var discardDialogTitle: String {
        switch importer.phase {
        case .running:
            return "Cancelar importación"
        case .paused:
            return "Descartar importación"
        case .completed:
            return "Borrar resultado"
        default:
            return "Descartar importación"
        }
    }

    private var discardDialogMessage: String {
        switch importer.phase {
        case .running, .paused:
            return "Se detendrá el progreso actual y se borrará el punto de control. Las canciones que ya se agregaron a tu biblioteca permanecerán guardadas."
        default:
            return "Se borrará el resumen de esta importación. Las canciones y listas creadas seguirán en tu biblioteca."
        }
    }

    private var discardConfirmButtonTitle: String {
        switch importer.phase {
        case .running:
            return "Cancelar importación"
        case .paused:
            return "Descartar"
        default:
            return "Borrar resultado"
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                instructionsCard

                if showsLoading {
                    loadingBanner
                }

                if let error = activeErrorMessage {
                    errorBanner(error)
                }

                phaseSection
            }
            .padding(.horizontal, Theme.Spacing.md)
            .padding(.top, Theme.Spacing.sm)
            .padding(.bottom, Theme.Spacing.xl)
        }
        .background(OpenfyScreenBackground())
        .navigationTitle("Importar desde Spotify")
        .background(NavigationTitleFont().frame(width: 0, height: 0))
        .platformTitleMode(.inline)
        #if os(iOS)
        .toolbarBackground(
            colors.navBarBackgroundStyle(reduceTransparency: reduceTransparency),
            for: .navigationBar
        )
        #endif
        .task {
            await importer.restoreIfNeeded()
        }
        #if !os(macOS)
        .onChange(of: scenePhase) { _, newPhase in
            importer.handleScenePhase(newPhase)
        }
        #endif
        #if os(macOS)
        .onDisappear {
            folderLoadTask?.cancel()
            folderLoadTask = nil
        }
        #endif
        .onChange(of: activeErrorMessage) { _, newMessage in
            if let newMessage, !newMessage.isEmpty {
                AccessibilityNotification.Announcement(newMessage).post()
            }
        }
        .fileImporter(
            isPresented: $isPickerPresented,
            allowedContentTypes: Self.allowedFileTypes,
            allowsMultipleSelection: false
        ) { result in
            handleFileSelection(result)
        }
        .confirmationDialog(
            discardDialogTitle,
            isPresented: $showDiscardConfirmation,
            titleVisibility: .visible
        ) {
            Button(discardConfirmButtonTitle, role: .destructive) {
                Task {
                    await importer.cancelAndDiscard()
                    selectedTab = .imported
                }
            }
            Button("Seguir", role: .cancel) {}
        } message: {
            Text(discardDialogMessage)
        }
    }

    // MARK: - Instructions

    private var instructionsCard: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            Text("Cómo obtener tus datos")
                .appFont(.sectionTitle)
                .foregroundStyle(colors.text)

            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                instructionStep(number: 1, text: "Abre la página de privacidad de Spotify.")
                instructionStep(number: 2, text: "En «Descargar tus datos», solicita «Datos de la cuenta».")
                #if os(macOS)
                instructionStep(number: 3, text: "Cuando llegue el correo, descarga el ZIP o su carpeta y elígelo aquí.")
                #else
                instructionStep(number: 3, text: "Cuando llegue el correo, descarga el ZIP y elígelo aquí.")
                #endif
            }

            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Button {
                    pickerErrorMessage = nil
                    openURL(Self.spotifyPrivacyURL)
                } label: {
                    HStack(spacing: Theme.Spacing.xs) {
                        Image(systemName: "arrow.up.right.square")
                            .font(.body)
                            .accessibilityHidden(true)
                        Text("Abrir privacidad de Spotify")
                            .appFont(.rowTitle)
                    }
                    .foregroundStyle(colors.accent)
                    .frame(minHeight: Theme.Size.minTouchTarget, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Abre spotify.com en el navegador")

                Button {
                    pickerErrorMessage = nil
                    isPickerPresented = true
                } label: {
                    HStack(spacing: Theme.Spacing.xs) {
                        Image(systemName: "doc.badge.plus")
                            .font(.body)
                            .accessibilityHidden(true)
                        #if os(macOS)
                        Text("Elegir archivo o carpeta de Spotify")
                            .appFont(.rowTitle)
                        #else
                        Text("Elegir archivo de Spotify")
                            .appFont(.rowTitle)
                        #endif
                    }
                    .foregroundStyle(controlsDisabled ? colors.textMuted : colors.text)
                    .frame(maxWidth: .infinity, minHeight: Theme.Size.minTouchTarget)
                    .padding(.horizontal, Theme.Spacing.md)
                    .openfySurface(.control)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(controlsDisabled)
                #if os(macOS)
                .accessibilityHint("Selecciona un archivo ZIP, JSON o una carpeta descargada de Spotify")
                #else
                .accessibilityHint("Selecciona un archivo ZIP o JSON descargado de Spotify")
                #endif
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.Spacing.md)
        .openfySurface(.surface)
    }

    private func instructionStep(number: Int, text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.xs) {
            Text("\(number).")
                .appFont(.rowSubtitle.weight(.semibold).monospacedDigit())
                .foregroundStyle(colors.textMuted)
                .accessibilityHidden(true)

            Text(text)
                .appFont(.rowSubtitle)
                .foregroundStyle(colors.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Paso \(number). \(text)")
    }

    // MARK: - Banners

    private var loadingBanner: some View {
        HStack(spacing: Theme.Spacing.sm) {
            ProgressView()
                .tint(colors.accent)
            Text(importer.phase == .loading ? "Comprobando importación anterior…" : "Leyendo archivo…")
                .appFont(.rowSubtitle)
                .foregroundStyle(colors.textMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.Spacing.md)
        .openfySurface(.surface)
        .accessibilityElement(children: .combine)
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: Theme.Spacing.xs) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.body)
                .foregroundStyle(colors.danger)
                .accessibilityHidden(true)

            Text(message)
                .appFont(.rowSubtitle)
                .foregroundStyle(colors.danger)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.Spacing.md)
        .openfySurface(.surface)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Phase content

    @ViewBuilder
    private var phaseSection: some View {
        switch importer.phase {
        case .idle, .loading:
            EmptyView()

        case let .preview(library):
            previewCard(library)

        case let .running(processed, total, waitingRetry):
            progressCard(processed: processed, total: total, waitingRetry: waitingRetry)

        case let .paused(processed, total):
            pausedCard(processed: processed, total: total)

        case .completed:
            if let plan = importer.plan {
                completedSection(plan: plan)
            }
        }
    }

    private func previewCard(_ library: SpotifyLibrary) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            Text(library.summary)
                .appFont(.rowTitle)
                .foregroundStyle(colors.text)

            if library.tracks.isEmpty && library.playlists.isEmpty {
                Text("El archivo no contiene canciones ni playlists para importar.")
                    .appFont(.rowSubtitle)
                    .foregroundStyle(colors.textMuted)
            } else {
                HStack(spacing: Theme.Spacing.sm) {
                    Button("Importar") {
                        selectedTab = .imported
                        Task {
                            await importer.startImport()
                        }
                    }
                    .buttonStyle(AccentPillButtonStyle())
                    .disabled(controlsDisabled)

                    Button {
                        importer.dismissPreview()
                    } label: {
                        Text("Cancelar")
                            .appFont(.rowTitle)
                            .foregroundStyle(colors.textMuted)
                            .padding(.horizontal, Theme.Spacing.md)
                            .frame(minHeight: Theme.Size.minTouchTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(controlsDisabled)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.Spacing.md)
        .openfySurface(.surface)
    }

    private func progressCard(processed: Int, total: Int, waitingRetry: Bool) -> some View {
        let clamped = min(max(processed, 0), total)
        return VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            Text(waitingRetry ? "Esperando para reintentar" : "Importando canciones")
                .appFont(.sectionTitle)
                .foregroundStyle(colors.text)

            if total > 0 {
                ProgressView(value: Double(clamped), total: Double(total))
                    .tint(colors.accent)
                    .accessibilityLabel("Progreso de la importación")
                    .accessibilityValue("\(clamped) de \(total)")
            } else {
                ProgressView()
                    .tint(colors.accent)
                    .accessibilityLabel("Progreso de la importación")
                    .accessibilityValue("\(clamped) de \(total)")
            }

            Text("\(clamped) de \(total) canciones procesadas")
                .appFont(.rowSubtitle.monospacedDigit())
                .foregroundStyle(colors.textMuted)

            Button(role: .destructive) {
                showDiscardConfirmation = true
            } label: {
                Text("Cancelar importación")
                    .appFont(.rowTitle)
                    .foregroundStyle(colors.danger)
                    .frame(minHeight: Theme.Size.minTouchTarget, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.Spacing.md)
        .openfySurface(.surface)
    }

    private func pausedCard(processed: Int, total: Int) -> some View {
        let clamped = min(max(processed, 0), total)
        return VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            Text("La importación está en pausa. Se conservaron las coincidencias.")
                .appFont(.rowTitle)
                .foregroundStyle(colors.text)
                .fixedSize(horizontal: false, vertical: true)

            Text("\(clamped) de \(total) canciones procesadas")
                .appFont(.rowSubtitle.monospacedDigit())
                .foregroundStyle(colors.textMuted)

            HStack(spacing: Theme.Spacing.sm) {
                Button("Reanudar") {
                    importer.resume()
                }
                .buttonStyle(AccentPillButtonStyle())
                .disabled(controlsDisabled)

                Button(role: .destructive) {
                    showDiscardConfirmation = true
                } label: {
                    Text("Descartar")
                        .appFont(.rowTitle)
                        .foregroundStyle(colors.danger)
                        .padding(.horizontal, Theme.Spacing.md)
                        .frame(minHeight: Theme.Size.minTouchTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(controlsDisabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.Spacing.md)
        .openfySurface(.surface)
    }

    // MARK: - Completed report

    private func completedSection(plan: SpotifyImportPlan) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            Text(plan.library.summary)
                .appFont(.rowSubtitle)
                .foregroundStyle(colors.textMuted)

            resultTabBar

            if importer.omittedCount > 0 {
                Text("Omitidas: \(importer.omittedCount)")
                    .appFont(.caption)
                    .foregroundStyle(colors.textMuted)
            }

            let indices = indicesForSelectedTab
            if indices.isEmpty {
                Text(selectedTab.emptyMessage)
                    .appFont(.rowSubtitle)
                    .foregroundStyle(colors.textMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, Theme.Spacing.md)
            } else {
                LazyVStack(spacing: Theme.Spacing.sm) {
                    ForEach(indices, id: \.self) { index in
                        if plan.library.tracks.indices.contains(index),
                           let result = importer.results[index] {
                            resultRow(
                                trackIndex: index,
                                track: plan.library.tracks[index],
                                result: result
                            )
                        }
                    }
                }
            }

            Button(role: .destructive) {
                showDiscardConfirmation = true
            } label: {
                Text("Borrar resultado")
                    .appFont(.rowSubtitle)
                    .foregroundStyle(colors.textMuted)
                    .frame(minHeight: Theme.Size.minTouchTarget, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(controlsDisabled)
            .padding(.top, Theme.Spacing.xs)
        }
    }

    private var indicesForSelectedTab: [Int] {
        switch selectedTab {
        case .imported: return importer.matchedIndices
        case .review: return importer.reviewIndices
        case .missing: return importer.missingIndices
        }
    }

    private func count(for tab: ResultTab) -> Int {
        switch tab {
        case .imported: return importer.matchedIndices.count
        case .review: return importer.reviewIndices.count
        case .missing: return importer.missingIndices.count
        }
    }

    private var resultTabBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Theme.Spacing.xs) {
                ForEach(ResultTab.allCases) { tab in
                    let isSelected = selectedTab == tab
                    let tabCount = count(for: tab)
                    let label = "\(tab.title) · \(tabCount)"
                    Button {
                        selectedTab = tab
                    } label: {
                        tabChipLabel(title: label, isSelected: isSelected)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(tab.title), \(tabCount)")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .padding(.vertical, Theme.Spacing.xxs)
        }
    }

    @ViewBuilder
    private func tabChipLabel(title: String, isSelected: Bool) -> some View {
        let isClay = colors.style == .clay
        let isMinimal = colors.style == .minimal
        let chipRadius: CGFloat = isMinimal ? 4 : colors.radii.control

        let textColor: Color = {
            if !isSelected { return colors.text }
            if isClay { return colors.accent }
            if isMinimal { return colors.text }
            return colors.onAccent
        }()

        let labelContent = HStack(spacing: Theme.Spacing.xxs) {
            if isSelected && isClay {
                Image(systemName: "checkmark")
                    .font(.caption.weight(.bold))
                    .accessibilityHidden(true)
            } else if isSelected && isMinimal {
                Rectangle()
                    .fill(colors.text)
                    .frame(width: 5, height: 5)
                    .accessibilityHidden(true)
            }
            Text(title)
                .appFont(.rowSubtitle.weight(isSelected ? .semibold : .medium))
                .fixedSize(horizontal: true, vertical: false)
        }
        .foregroundStyle(textColor)
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.vertical, Theme.Spacing.xs)
        .frame(minHeight: Theme.Size.minTouchTarget)

        if isSelected && isClay {
            labelContent
                .openfySurface(.well, cornerRadius: chipRadius)
                .contentShape(RoundedRectangle(cornerRadius: chipRadius, style: .continuous))
        } else if isSelected && isMinimal {
            labelContent
                .background(RoundedRectangle(cornerRadius: chipRadius, style: .continuous).fill(colors.surface))
                .overlay(
                    RoundedRectangle(cornerRadius: chipRadius, style: .continuous)
                        .strokeBorder(colors.text, lineWidth: 1.5)
                )
                .contentShape(RoundedRectangle(cornerRadius: chipRadius, style: .continuous))
        } else if isSelected {
            labelContent
                .background(Capsule().fill(colors.accent))
                .contentShape(Capsule())
        } else {
            labelContent
                .openfySurface(.control, cornerRadius: chipRadius)
                .contentShape(RoundedRectangle(cornerRadius: chipRadius, style: .continuous))
        }
    }

    private func resultRow(
        trackIndex: Int,
        track: SpotifyTrack,
        result: SpotifyTrackResult
    ) -> some View {
        let heading = [track.title, track.artists.joined(separator: ", ")]
            .filter { !$0.isEmpty }
            .joined(separator: " – ")

        return VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            Text(heading)
                .appFont(.rowTitle)
                .foregroundStyle(colors.text)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 2)
                .fixedSize(horizontal: false, vertical: true)

            if result.status == .review {
                if let album = track.album, !album.isEmpty {
                    Text(album)
                        .appFont(.caption)
                        .foregroundStyle(colors.textMuted)
                        .lineLimit(2)
                }

                VStack(spacing: Theme.Spacing.xs) {
                    ForEach(result.candidates) { candidate in
                        candidateButton(candidate) {
                            Task {
                                await importer.resolveReview(trackIndex: trackIndex, candidate: candidate)
                            }
                        }
                    }
                }
                .padding(.top, Theme.Spacing.xxs)

                Button {
                    Task {
                        await importer.resolveReview(trackIndex: trackIndex, candidate: nil)
                    }
                } label: {
                    Text("Omitir")
                        .appFont(.rowSubtitle.weight(.medium))
                        .foregroundStyle(colors.textMuted)
                        .frame(minHeight: Theme.Size.minTouchTarget, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(controlsDisabled)
                .accessibilityLabel("Omitir \(track.title)")
            } else if result.status == .missing {
                Button {
                    triggerManualSearch(for: track)
                } label: {
                    Text("Buscar manualmente")
                        .appFont(.rowSubtitle.weight(.medium))
                        .foregroundStyle(colors.accent)
                        .frame(minHeight: Theme.Size.minTouchTarget, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(controlsDisabled)
                .accessibilityLabel("Buscar manualmente \(track.title)")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.Spacing.sm)
        .openfySurface(.surface)
    }

    private func candidateButton(_ candidate: YouTubeSong, action: @escaping () -> Void) -> some View {
        let artists = candidate.artists.joined(separator: ", ")
        let duration: String? = candidate.duration.flatMap { value in
            value.isFinite && value > 0 ? Theme.TimeFormat.mmss(value) : nil
        }
        let details = [
            artists.isEmpty ? nil : artists,
            candidate.album,
            duration,
        ]
        .compactMap { $0 }
        .filter { !$0.isEmpty }
        .joined(separator: " · ")

        return Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                Text(candidate.title.isEmpty ? "Canción de YouTube Music" : candidate.title)
                    .appFont(.rowTitle)
                    .foregroundStyle(colors.text)
                    .multilineTextAlignment(.leading)

                if !details.isEmpty {
                    Text(details)
                        .appFont(.caption)
                        .foregroundStyle(colors.textMuted)
                        .multilineTextAlignment(.leading)
                }
            }
            .frame(maxWidth: .infinity, minHeight: Theme.Size.minTouchTarget, alignment: .leading)
            .padding(.horizontal, Theme.Spacing.sm)
            .padding(.vertical, Theme.Spacing.xs)
            .openfySurface(.control)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(controlsDisabled)
        .accessibilityHint("Selecciona esta coincidencia para importarla")
    }

    // MARK: - Actions

    private func handleFileSelection(_ result: Result<[URL], Error>) {
        switch result {
        case let .success(urls):
            guard let url = urls.first else { return }
            pickerErrorMessage = nil
            #if os(macOS)
            let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if isDirectory {
                loadFolder(url)
                return
            }
            #endif
            Task {
                await importer.loadFile(url: url)
            }
        case let .failure(error):
            if (error as NSError).code == NSUserCancelledError {
                return
            }
            pickerErrorMessage = SpotifyExportError.unreadable.errorDescription
        }
    }

    #if os(macOS)
    private func loadFolder(_ folderURL: URL) {
        guard !controlsDisabled else { return }
        isReadingFolder = true
        pickerErrorMessage = nil
        folderLoadTask?.cancel()
        folderLoadTask = Task { @MainActor in
            defer {
                isReadingFolder = false
                folderLoadTask = nil
            }
            do {
                let archiveURL = try await Task.detached(priority: .userInitiated) {
                    try Self.packageSpotifyFolder(folderURL)
                }.value
                defer { try? FileManager.default.removeItem(at: archiveURL) }
                guard !Task.isCancelled else { return }
                await importer.loadFile(url: archiveURL)
            } catch let error as SpotifyExportError {
                pickerErrorMessage = error.errorDescription
            } catch is CancellationError {
            } catch {
                pickerErrorMessage = SpotifyExportError.unreadable.errorDescription
            }
        }
    }

    /// Packages `YourLibrary.json` and `Playlist*.json` inside a user-selected Spotify export folder
    /// into a bounded temporary ZIP so `SpotifyExport.read(url:)` applies identical parsing rules.
    nonisolated static func packageSpotifyFolder(_ folderURL: URL) throws -> URL {
        let accessed = folderURL.startAccessingSecurityScopedResource()
        defer { if accessed { folderURL.stopAccessingSecurityScopedResource() } }

        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        guard let enumerator = FileManager.default.enumerator(
            at: folderURL,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else {
            throw SpotifyExportError.unreadable
        }

        let playlistPattern = try NSRegularExpression(pattern: "^Playlist\\d*\\.json$", options: [.caseInsensitive])
        let archive = try Archive(accessMode: .create)
        var entryCount = 0
        var totalBytes: Int64 = 0
        var matchedFiles = 0

        for case let fileURL as URL in enumerator {
            try Task.checkCancellation()
            entryCount += 1
            if entryCount > SpotifyExport.entryCountLimit {
                throw SpotifyExportError.tooLarge
            }
            guard let values = try? fileURL.resourceValues(forKeys: Set(keys)),
                  values.isSymbolicLink != true,
                  values.isRegularFile == true else { continue }

            let name = fileURL.lastPathComponent
            let isLibrary = name.caseInsensitiveCompare("YourLibrary.json") == .orderedSame
            let range = NSRange(name.startIndex..<name.endIndex, in: name)
            let isPlaylist = playlistPattern.firstMatch(in: name, options: [], range: range) != nil
            guard isLibrary || isPlaylist else { continue }

            let size = Int64(values.fileSize ?? 0)
            if size > SpotifyExport.entryLimit || totalBytes + size > SpotifyExport.archiveLimit {
                throw SpotifyExportError.tooLarge
            }
            let data = try Data(contentsOf: fileURL)
            if Int64(data.count) > SpotifyExport.entryLimit || totalBytes + Int64(data.count) > SpotifyExport.archiveLimit {
                throw SpotifyExportError.tooLarge
            }
            totalBytes += Int64(data.count)
            matchedFiles += 1
            // Put each matched file in a numbered subfolder so basename() preserves YourLibrary.json / Playlist*.json.
            let entryPath = "\(matchedFiles)/\(name)"
            try archive.addEntry(
                with: entryPath,
                type: .file,
                uncompressedSize: Int64(data.count),
                compressionMethod: .deflate,
                bufferSize: 32 * 1024,
                provider: { position, count in
                    let start = Int(position)
                    return data.subdata(in: start..<(start + count))
                }
            )
        }

        guard matchedFiles > 0 else {
            throw SpotifyExportError.unsupported
        }
        guard let zipData = archive.data else {
            throw SpotifyExportError.unreadable
        }
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("openfy-spotify-\(UUID().uuidString).zip")
        try zipData.write(to: tempURL, options: .atomic)
        return tempURL
    }
    #endif

    private func triggerManualSearch(for track: SpotifyTrack) {
        let query = ([track.title] + track.artists)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        search.kind = .songs
        search.query = query
        search.submit()
        if let onOpenSearch {
            onOpenSearch()
        } else {
            dismiss()
        }
    }
}
