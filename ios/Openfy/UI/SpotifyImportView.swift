import SwiftUI
import UniformTypeIdentifiers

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
    private static let allowedFileTypes: [UTType] = [.zip, .json]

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

    init(onOpenSearch: (() -> Void)? = nil) {
        self.onOpenSearch = onOpenSearch
    }

    private var controlsDisabled: Bool {
        importer.isRunning || importer.isBusy || importer.phase == .loading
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

                if importer.isBusy || importer.phase == .loading {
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
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(
            colors.navBarBackgroundStyle(reduceTransparency: reduceTransparency),
            for: .navigationBar
        )
        .task {
            await importer.restoreIfNeeded()
        }
        .onChange(of: scenePhase) { _, newPhase in
            importer.handleScenePhase(newPhase)
        }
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
                .font(Theme.Typography.sectionTitle)
                .foregroundStyle(colors.text)

            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                instructionStep(number: 1, text: "Abre la página de privacidad de Spotify.")
                instructionStep(number: 2, text: "En «Descargar tus datos», solicita «Datos de la cuenta».")
                instructionStep(number: 3, text: "Cuando llegue el correo, descarga el ZIP y elígelo aquí.")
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
                            .font(Theme.Typography.rowTitle)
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
                        Text("Elegir archivo de Spotify")
                            .font(Theme.Typography.rowTitle)
                    }
                    .foregroundStyle(controlsDisabled ? colors.textMuted : colors.text)
                    .frame(maxWidth: .infinity, minHeight: Theme.Size.minTouchTarget)
                    .padding(.horizontal, Theme.Spacing.md)
                    .openfySurface(.control)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(controlsDisabled)
                .accessibilityHint("Selecciona un archivo ZIP o JSON descargado de Spotify")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.Spacing.md)
        .openfySurface(.surface)
    }

    private func instructionStep(number: Int, text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.xs) {
            Text("\(number).")
                .font(Theme.Typography.rowSubtitle.weight(.semibold).monospacedDigit())
                .foregroundStyle(colors.textMuted)
                .accessibilityHidden(true)

            Text(text)
                .font(Theme.Typography.rowSubtitle)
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
                .font(Theme.Typography.rowSubtitle)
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
                .font(Theme.Typography.rowSubtitle)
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
                .font(Theme.Typography.rowTitle)
                .foregroundStyle(colors.text)

            if library.tracks.isEmpty && library.playlists.isEmpty {
                Text("El archivo no contiene canciones ni playlists para importar.")
                    .font(Theme.Typography.rowSubtitle)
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
                            .font(Theme.Typography.rowTitle)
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
                .font(Theme.Typography.sectionTitle)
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
                .font(Theme.Typography.rowSubtitle.monospacedDigit())
                .foregroundStyle(colors.textMuted)

            Button(role: .destructive) {
                showDiscardConfirmation = true
            } label: {
                Text("Cancelar importación")
                    .font(Theme.Typography.rowTitle)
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
                .font(Theme.Typography.rowTitle)
                .foregroundStyle(colors.text)
                .fixedSize(horizontal: false, vertical: true)

            Text("\(clamped) de \(total) canciones procesadas")
                .font(Theme.Typography.rowSubtitle.monospacedDigit())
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
                        .font(Theme.Typography.rowTitle)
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
                .font(Theme.Typography.rowSubtitle)
                .foregroundStyle(colors.textMuted)

            resultTabBar

            if importer.omittedCount > 0 {
                Text("Omitidas: \(importer.omittedCount)")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(colors.textMuted)
            }

            let indices = indicesForSelectedTab
            if indices.isEmpty {
                Text(selectedTab.emptyMessage)
                    .font(Theme.Typography.rowSubtitle)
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
                    .font(Theme.Typography.rowSubtitle)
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
                .font(Theme.Typography.rowSubtitle.weight(isSelected ? .semibold : .medium))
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
                .font(Theme.Typography.rowTitle)
                .foregroundStyle(colors.text)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 2)
                .fixedSize(horizontal: false, vertical: true)

            if result.status == .review {
                if let album = track.album, !album.isEmpty {
                    Text(album)
                        .font(Theme.Typography.caption)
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
                        .font(Theme.Typography.rowSubtitle.weight(.medium))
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
                        .font(Theme.Typography.rowSubtitle.weight(.medium))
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
                    .font(Theme.Typography.rowTitle)
                    .foregroundStyle(colors.text)
                    .multilineTextAlignment(.leading)

                if !details.isEmpty {
                    Text(details)
                        .font(Theme.Typography.caption)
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
