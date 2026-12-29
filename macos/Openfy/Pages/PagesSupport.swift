import SwiftUI

// MARK: - Visibility-Aware Frame Tinting

extension View {
    /// Reports a frame-wide tinted surface to `MainWindow` only while this stack page is visible.
    /// Attaching `macDetailSurface` on a conditional background `Color.clear` keeps the page's own
    /// view identity, scroll position, and `@State` intact when other routes are pushed on top.
    func macVisibleDetailSurface(
        isVisible: Bool,
        kind: MacDetailSurface.Kind,
        colors: OpenfyColors,
        bottomColor: Color? = nil,
        sidebarBleedColor: Color? = nil,
        toolbarOverlay: Bool = false,
        toolbarWashOpacity: Double = 0
    ) -> some View {
        background {
            if isVisible {
                Color.clear
                    .macDetailSurface(
                        kind: kind,
                        colors: colors,
                        bottomColor: bottomColor,
                        sidebarBleedColor: sidebarBleedColor,
                        toolbarOverlay: toolbarOverlay,
                        toolbarWashOpacity: toolbarWashOpacity
                    )
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
}

/// Evaluates whether a collection is currently playing without exposing `PlaybackController` ticks to parents.
struct MacPlayingScope<Content: View>: View {
    let songIds: Set<String>
    @ViewBuilder let content: (Bool) -> Content

    @EnvironmentObject private var playback: PlaybackController

    private var isActive: Bool {
        guard playback.status == .playing, let id = playback.current?.songId else { return false }
        return songIds.contains(id)
    }

    var body: some View {
        content(isActive)
    }
}

/// Evaluates whether the currently playing song is a favorite without copying or diffing a
/// multi-thousand-entry `Set<String>` through the view graph on every Favorites redraw.
struct MacFavoritesPlayingScope<Content: View>: View {
    @ViewBuilder let content: (Bool) -> Content

    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var playback: PlaybackController

    private var isActive: Bool {
        guard playback.status == .playing, let id = playback.current?.songId else { return false }
        return library.favoriteIds.contains(id)
    }

    var body: some View {
        content(isActive)
    }
}

// MARK: - Desktop Horizontal Carousel with < > Scroll Arrows

/// Horizontal shelf with left/right desktop scroll arrows, keyboard-accessible controls,
/// and extra vertical clearance for Clay card shadows.
struct MacHorizontalRail<Item: Identifiable, HeaderTrailing: View, Card: View>: View {
    let title: String
    let items: [Item]
    let spacing: CGFloat
    let stepCount: Int
    @ViewBuilder let headerTrailing: () -> HeaderTrailing
    @ViewBuilder let card: (Item) -> Card

    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale
    @State private var anchorIndex = 0

    init(
        title: String,
        items: [Item],
        spacing: CGFloat = 14,
        stepCount: Int = 3,
        @ViewBuilder headerTrailing: @escaping () -> HeaderTrailing,
        @ViewBuilder card: @escaping (Item) -> Card
    ) {
        self.title = title
        self.items = items
        self.spacing = spacing
        self.stepCount = stepCount
        self.headerTrailing = headerTrailing
        self.card = card
    }

    private var canScrollBackward: Bool { anchorIndex > 0 }
    private var canScrollForward: Bool { anchorIndex + 1 < items.count }

    var body: some View {
        ScrollViewReader { proxy in
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Text(verbatim: title)
                        .openfyFont(.titleLarge)
                        .foregroundStyle(colors.text)
                        .accessibilityAddTraits(.isHeader)

                    Spacer(minLength: 8)

                    headerTrailing()

                    if items.count > 1 {
                        railArrowButtons(proxy: proxy)
                    }
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: spacing) {
                        ForEach(items) { item in
                            card(item)
                                .id(item.id)
                        }
                    }
                    .padding(.vertical, colors.style == .clay ? 6 : 2)
                }
            }
            .onChange(of: items.count) { _, newCount in
                if anchorIndex >= newCount {
                    anchorIndex = max(0, newCount - 1)
                }
            }
        }
    }

    private func railArrowButtons(proxy: ScrollViewProxy) -> some View {
        HStack(spacing: 6) {
            MacRailArrowButton(
                systemImage: "chevron.left",
                label: "Desplazar a la izquierda",
                isEnabled: canScrollBackward
            ) {
                let next = max(0, anchorIndex - stepCount)
                scroll(to: next, proxy: proxy)
            }

            MacRailArrowButton(
                systemImage: "chevron.right",
                label: "Desplazar a la derecha",
                isEnabled: canScrollForward
            ) {
                let next = min(max(0, items.count - 1), anchorIndex + stepCount)
                scroll(to: next, proxy: proxy)
            }
        }
    }

    private func scroll(to index: Int, proxy: ScrollViewProxy) {
        guard items.indices.contains(index) else { return }
        anchorIndex = index
        let targetId = items[index].id
        if reduceMotion {
            proxy.scrollTo(targetId, anchor: .leading)
        } else {
            withAnimation(.easeOut(duration: 0.22)) {
                proxy.scrollTo(targetId, anchor: .leading)
            }
        }
    }
}

extension MacHorizontalRail where HeaderTrailing == EmptyView {
    init(
        title: String,
        items: [Item],
        spacing: CGFloat = 14,
        stepCount: Int = 3,
        @ViewBuilder card: @escaping (Item) -> Card
    ) {
        self.init(title: title, items: items, spacing: spacing, stepCount: stepCount, headerTrailing: { EmptyView() }, card: card)
    }
}

private struct MacRailArrowButton: View {
    let systemImage: String
    let label: LocalizedStringKey
    let isEnabled: Bool
    let action: () -> Void

    @Environment(\.openfyColors) private var colors

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(isEnabled ? colors.text : colors.textMuted.opacity(0.45))
                .frame(width: ShellMetrics.minClickTarget, height: ShellMetrics.minClickTarget)
                .openfySurface(.control, cornerRadius: ShellMetrics.minClickTarget / 2)
                .contentShape(Circle())
        }
        .buttonStyle(OpenfyPressButtonStyle())
        .disabled(!isEnabled)
        .help(label)
        .accessibilityLabel(label)
    }
}

// MARK: - Inline Collection Filter Strip (Search + Solo descargadas + Filtros + Count)

/// Unified desktop filter bar placed above collection tables (Library, Favorites, Playlist, Album, Local, History).
struct MacCollectionFilterBar<PopoverContent: View>: View {
    @Binding var searchText: String
    let placeholder: String
    @Binding var onlyDownloaded: Bool
    let activeFilterCount: Int
    let countText: String
    let showsFilterButton: Bool
    @Binding var isFilterPopoverPresented: Bool
    @ViewBuilder let filterPopoverContent: () -> PopoverContent

    @Environment(\.openfyColors) private var colors
    @Environment(\.locale) private var locale

    init(
        searchText: Binding<String>,
        placeholder: String = "Buscar en esta colección",
        onlyDownloaded: Binding<Bool>,
        activeFilterCount: Int = 0,
        countText: String,
        showsFilterButton: Bool = true,
        isFilterPopoverPresented: Binding<Bool>,
        @ViewBuilder filterPopoverContent: @escaping () -> PopoverContent
    ) {
        self._searchText = searchText
        self.placeholder = placeholder
        self._onlyDownloaded = onlyDownloaded
        self.activeFilterCount = activeFilterCount
        self.countText = countText
        self.showsFilterButton = showsFilterButton
        self._isFilterPopoverPresented = isFilterPopoverPresented
        self.filterPopoverContent = filterPopoverContent
    }

    var body: some View {
        let strings = MacCollectionFilterStrings.forLocale(locale)
        HStack(spacing: 10) {
            MacCollectionSearchField(
                searchText: $searchText,
                placeholder: placeholder,
                colors: colors
            )
            .frame(minWidth: 180, maxWidth: 300)

            MacTogglePill(
                title: "Solo descargadas",
                systemImage: "arrow.down.to.line",
                isActive: $onlyDownloaded
            )

            if showsFilterButton {
                Button {
                    isFilterPopoverPresented.toggle()
                } label: {
                    filterButtonLabel(strings: strings)
                }
                .buttonStyle(OpenfyPressButtonStyle())
                .accessibilityLabel(
                    activeFilterCount > 0
                        ? Text(verbatim: String(format: strings.filtersActiveAccessibilityFormat, activeFilterCount))
                        : Text("Filtros y orden")
                )
                .popover(isPresented: $isFilterPopoverPresented, arrowEdge: .bottom) {
                    filterPopoverContent()
                        .environment(\.openfyColors, colors)
                }
            }

            Spacer(minLength: 8)

            if !countText.isEmpty {
                Text(verbatim: countText)
                    .appFont(.footnote.monospacedDigit())
                    .foregroundStyle(colors.secondaryForeground)
                    .lineLimit(1)
            }
        }
    }

    private func filterButtonLabel(strings: MacCollectionFilterStrings) -> some View {
        let isActive = activeFilterCount > 0
        let labelText = isActive
            ? String(format: strings.filtersCountFormat, activeFilterCount)
            : strings.filters
        let radius: CGFloat = colors.style == .minimal ? 8 : 999
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)

        return HStack(spacing: 6) {
            Image(systemName: "line.3.horizontal.decrease")
                .font(.system(size: 12, weight: .semibold))
                .accessibilityHidden(true)
            Text(verbatim: labelText)
                .appFont(.caption.weight(.semibold))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
        .foregroundStyle(isActive ? (colors.style == .clay ? colors.accentText : colors.accent) : colors.text)
        .padding(.horizontal, 12)
        .frame(height: 32)
        .background {
            if isActive {
                if colors.style == .clay {
                    Color.clear.openfySurface(.well, cornerRadius: radius)
                } else {
                    shape.fill(colors.accent.opacity(0.16))
                        .overlay(shape.strokeBorder(colors.accent.opacity(0.55), lineWidth: 1))
                }
            } else {
                Color.clear.openfySurface(.control, cornerRadius: radius)
            }
        }
        .contentShape(shape)
    }
}

/// Isolates `@FocusState` to the search input so AppKit key-window focus changes when showing or
/// activating `MainWindow` never re-evaluate the entire `MacCollectionFilterBar`.
private struct MacCollectionSearchField: View {
    @Binding var searchText: String
    let placeholder: String
    let colors: OpenfyColors

    @FocusState private var isFocused: Bool

    var body: some View {
        let radius: CGFloat = colors.style == .minimal ? 8 : 999
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let prompt = Text(LocalizedStringKey(placeholder)).foregroundStyle(colors.secondaryForeground)

        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(colors.secondaryForeground)
                .accessibilityHidden(true)

            TextField("", text: $searchText, prompt: prompt)
                .textFieldStyle(.plain)
                .autocorrectionDisabled(true)
                .appFont(Theme.Typography(size: 12.5, relativeTo: .body))
                .foregroundStyle(colors.text)
                .focused($isFocused)
                .accessibilityLabel(Text(LocalizedStringKey(placeholder)))

            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(colors.secondaryForeground)
                        .frame(width: 22, height: 22)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Borrar búsqueda"))
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 32)
        .openfySurface(colors.style == .clay ? .well : .control, cornerRadius: radius)
        .overlay {
            if isFocused {
                shape.strokeBorder(colors.focus, lineWidth: 1.5)
            }
        }
    }
}

@MainActor
private struct MacCollectionFilterStrings {
    let filters: String
    let filtersCountFormat: String
    let filtersActiveAccessibilityFormat: String

    private static var cache: [String: MacCollectionFilterStrings] = [:]

    static func forLocale(_ locale: Locale) -> MacCollectionFilterStrings {
        let key = locale.identifier
        if let cached = cache[key] { return cached }
        if cache.count >= 8 { cache.removeAll(keepingCapacity: true) }
        let built = MacCollectionFilterStrings(
            filters: AppearancePreferences.localized("Filtros", locale: locale),
            filtersCountFormat: AppearancePreferences.localized("Filtros (%lld)", locale: locale),
            filtersActiveAccessibilityFormat: AppearancePreferences.localized("Filtros y orden, %lld activos", locale: locale)
        )
        cache[key] = built
        return built
    }
}

/// Reusable desktop toggle pill (used for "Solo descargadas" and "Solo favoritas").
struct MacTogglePill: View {
    let title: LocalizedStringKey
    let systemImage: String
    @Binding var isActive: Bool

    @Environment(\.openfyColors) private var colors

    var body: some View {
        let radius: CGFloat = colors.style == .minimal ? 8 : 999
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return Button {
            isActive.toggle()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.system(size: 11.5, weight: .semibold))
                    .accessibilityHidden(true)
                Text(title)
                    .appFont(.caption.weight(.semibold))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .foregroundStyle(isActive ? (colors.style == .clay ? colors.accentText : colors.accent) : colors.text)
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background {
                if isActive {
                    if colors.style == .clay {
                        Color.clear.openfySurface(.well, cornerRadius: radius)
                    } else {
                        shape.fill(colors.accent.opacity(0.16))
                            .overlay(shape.strokeBorder(colors.accent.opacity(0.55), lineWidth: 1))
                    }
                } else {
                    Color.clear.openfySurface(.control, cornerRadius: radius)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(OpenfyPressButtonStyle())
        .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton)
        .accessibilityLabel(title)
    }
}

// MARK: - Desktop Action Pills

struct MacActionPill: View {
    enum Style {
        case primary
        case secondary
        case destructive
    }

    let title: LocalizedStringKey
    let systemImage: String?
    let style: Style
    let action: () -> Void

    @Environment(\.openfyColors) private var colors
    @Environment(\.isEnabled) private var isEnabled

    init(
        _ title: LocalizedStringKey,
        systemImage: String? = nil,
        style: Style = .secondary,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.style = style
        self.action = action
    }

    var body: some View {
        let radius: CGFloat = colors.style == .minimal ? 8 : 999
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)

        Button(action: action) {
            HStack(spacing: 6) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 12, weight: .semibold))
                        .accessibilityHidden(true)
                }
                Text(title)
                    .appFont(.footnote.weight(.semibold))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .foregroundStyle(foreground)
            .padding(.horizontal, 15)
            .frame(minHeight: 34)
            .background { background(shape: shape, radius: radius) }
            .contentShape(shape)
        }
        .buttonStyle(OpenfyPressButtonStyle())
        .opacity(isEnabled ? 1 : 0.45)
        .accessibilityLabel(title)
    }

    private var foreground: Color {
        switch style {
        case .primary: return colors.onAccent
        case .secondary: return colors.text
        case .destructive: return colors.danger
        }
    }

    @ViewBuilder
    private func background(shape: RoundedRectangle, radius: CGFloat) -> some View {
        switch style {
        case .primary:
            shape.fill(colors.accent)
        case .secondary:
            Color.clear.openfySurface(.control, cornerRadius: radius)
        case .destructive:
            shape.fill(colors.danger.opacity(0.14))
                .overlay(shape.strokeBorder(colors.danger.opacity(0.40), lineWidth: 1))
        }
    }
}

// MARK: - Music Videos Results (macOS Counterpart to Excluded MusicVideoResults)

/// Displays paginated music videos in Search ("Vídeos" / "Todo" preview) and Artist detail pages.
struct MacMusicVideoResults: View {
    enum Mode {
        case searchGrid(query: String)
        case searchPreview(query: String, onSeeAll: () -> Void)
        case artistShelf(artistId: String)
    }

    let mode: Mode
    var onOpen: () -> Void = {}

    @EnvironmentObject private var video: MusicVideoPlayer
    @EnvironmentObject private var playback: PlaybackController
    @Environment(\.openfyColors) private var colors
    @Environment(\.macPageVisible) private var isPageVisible
    @Environment(\.locale) private var locale

    @State private var clips: [YouTubeSong] = []
    @State private var cursor: String?
    @State private var request = 0
    @State private var completedRequest: Int?
    @State private var loading = true
    @State private var error: String?

    private var taskKey: String {
        switch mode {
        case let .searchGrid(query): return "search-grid:\(query):\(request):\(isPageVisible)"
        case let .searchPreview(query, _): return "search-preview:\(query):\(request):\(isPageVisible)"
        case let .artistShelf(artistId): return "artist:\(artistId):\(request):\(isPageVisible)"
        }
    }

    var body: some View {
        Group {
            switch mode {
            case .searchGrid:
                searchGridBody
            case let .searchPreview(_, onSeeAll):
                searchPreviewBody(onSeeAll: onSeeAll)
            case .artistShelf:
                artistShelfBody
            }
        }
        .task(id: taskKey) {
            guard isPageVisible else { return }
            await loadPage()
        }
        .task(id: isPageVisible ? video.access : nil) {
            guard isPageVisible else { return }
            await video.warmSession()
        }
    }

    private var searchGridBody: some View {
        VStack(alignment: .leading, spacing: 16) {
            if !clips.isEmpty {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 220, maximum: 280), spacing: 16, alignment: .top)],
                    spacing: 20
                ) {
                    ForEach(clips) { song in
                        videoCard(song, artistShelf: false, width: nil)
                    }
                }
            }
            if clips.isEmpty && !loading && error == nil {
                Text("No se encontraron vídeos.")
                    .openfyFont(.bodyMedium)
                    .foregroundStyle(colors.secondaryForeground)
            }
            footer
        }
    }

    @ViewBuilder
    private func searchPreviewBody(onSeeAll: @escaping () -> Void) -> some View {
        let preview = Array(clips.prefix(4))
        if !preview.isEmpty {
            MacHorizontalRail(
                title: AppearancePreferences.localized("Vídeos", locale: locale),
                items: preview,
                spacing: 16,
                stepCount: 2
            ) {
                Button("Ver todos", action: onSeeAll)
                    .buttonStyle(.plain)
                    .openfyFont(.labelLarge)
                    .foregroundStyle(colors.accentText)
            } card: { song in
                videoCard(song, artistShelf: false, width: 224)
            }
        }
    }

    @ViewBuilder
    private var artistShelfBody: some View {
        if loading || !clips.isEmpty || error != nil {
            VStack(alignment: .leading, spacing: 12) {
                if !clips.isEmpty {
                    MacHorizontalRail(
                        title: AppearancePreferences.localized("Vídeos musicales", locale: locale),
                        items: clips,
                        spacing: 16,
                        stepCount: 3
                    ) {
                        if cursor != nil && !loading {
                            Button("Cargar más vídeos") {
                                request += 1
                            }
                            .buttonStyle(.plain)
                            .openfyFont(.labelLarge)
                            .foregroundStyle(colors.accentText)
                        }
                    } card: { song in
                        videoCard(song, artistShelf: true, width: 224)
                    }
                } else {
                    Text("Vídeos musicales")
                        .openfyFont(.titleLarge)
                        .foregroundStyle(colors.text)
                        .accessibilityAddTraits(.isHeader)
                    footer
                }
            }
        }
    }

    @ViewBuilder
    private var footer: some View {
        if loading {
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                    .tint(colors.accent)
                Text("Cargando vídeos")
                    .openfyFont(.bodySmall)
                    .foregroundStyle(colors.secondaryForeground)
            }
        } else if let error {
            HStack(spacing: 10) {
                Text(verbatim: error)
                    .openfyFont(.bodySmall)
                    .foregroundStyle(colors.secondaryForeground)
                MacActionPill("Reintentar") {
                    request += 1
                }
            }
        } else if cursor != nil {
            MacActionPill("Cargar más vídeos") {
                request += 1
            }
        }
    }

    private func videoCard(_ song: YouTubeSong, artistShelf: Bool, width: CGFloat?) -> some View {
        let meta = VideoCardMetadata(song, artistShelf: artistShelf)
        let current = playback.isCurrent(songId: SongRecord.youtubeId(song.videoId))
        let radius: CGFloat = colors.style == .clay ? 14 : (colors.style == .minimal ? 6 : 11)
        let playPrompt = String(
            format: AppearancePreferences.localized("Reproducir vídeo de %@", locale: locale),
            song.title
        )
        let label = [playPrompt, meta.subtitle, meta.duration ?? ""]
            .filter { !$0.isEmpty }
            .joined(separator: ", ")

        return Button {
            onOpen()
            video.open(song, in: clips, playback: playback)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                ArtworkView(
                    source: song.artwork,
                    resolution: .large,
                    cornerRadius: radius,
                    aspectRatio: 16.0 / 9.0
                )
                .overlay(alignment: .bottomTrailing) {
                    if let duration = meta.duration {
                        Text(verbatim: duration)
                            .openfyFont(.labelSmall, monospacedDigits: true)
                            .fontWeight(.semibold)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .padding(6)
                    }
                }
                .overlay(alignment: .topLeading) {
                    if current {
                        Image(systemName: "play.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(colors.onAccent)
                            .frame(width: 28, height: 28)
                            .background(colors.accent, in: Circle())
                            .padding(8)
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: song.title)
                        .appFont(Theme.Typography(size: 13, relativeTo: .footnote, emphasis: .semibold))
                        .foregroundStyle(current ? colors.accentText : colors.text)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    if !meta.subtitle.isEmpty {
                        Text(verbatim: meta.subtitle)
                            .appFont(Theme.Typography(size: 11.5, relativeTo: .caption))
                            .foregroundStyle(colors.secondaryForeground)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(width: width, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(OpenfyPressButtonStyle())
        .accessibilityLabel(Text(verbatim: label))
        .accessibilityValue(current ? Text("Sonando ahora") : Text(verbatim: ""))
        .disabled(video.access == .constrained)
    }

    @MainActor
    private func loadPage() async {
        guard request != completedRequest else { return }
        loading = true
        error = nil
        do {
            let page: VideoPage
            switch mode {
            case let .searchGrid(query), let .searchPreview(query, _):
                if cursor == nil { try await Task.sleep(for: .milliseconds(250)) }
                page = try await video.catalog.searchVideos(query, cursor: cursor)
            case let .artistShelf(artistId):
                page = try await video.catalog.artistVideos(artistId, cursor: cursor)
            }
            try Task.checkCancellation()
            var seen = Set(clips.map(\.videoId))
            clips += page.videos.filter {
                ListeningEntryCodec.isValidYouTubeVideoId($0.videoId) && seen.insert($0.videoId).inserted
            }
            cursor = page.nextCursor == cursor ? nil : page.nextCursor
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            self.error = catalogMessage(error)
        }
        completedRequest = request
        loading = false
    }
}

// MARK: - Formatting Helpers

enum MacPageFormat {
    static func greeting(at date: Date = Date(), locale: Locale = .current) -> String {
        let hour = Calendar.current.component(.hour, from: date)
        let key: String
        switch hour {
        case 5..<12: key = "Buenos días"
        case 12..<20: key = "Buenas tardes"
        default: key = "Buenas noches"
        }
        return AppearancePreferences.localized(key, locale: locale)
    }

    static func minutesDecimal(_ listenedMs: Int64) -> String {
        guard listenedMs > 0 else { return "0.0" }
        let mins = Double(listenedMs) / 60_000.0
        return String(format: "%.1f", mins)
    }

    /// Formats seconds as `m:ss` (or `h:mm:ss` when >= 1 hour) without Foundation format parsing.
    static func durationMMSS(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let total = Int(seconds.rounded(.down))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        let secText = secs < 10 ? "0\(secs)" : "\(secs)"
        if hours > 0 {
            let minText = minutes < 10 ? "0\(minutes)" : "\(minutes)"
            return "\(hours):\(minText):\(secText)"
        }
        return "\(minutes):\(secText)"
    }

    /// Formats integers with es-MX comma grouping without `NumberFormatter` / ICU overhead.
    static func groupedInteger(_ value: Int) -> String {
        if value >= 0 && value < 1_000 {
            return String(value)
        }
        let raw = String(value)
        let isNegative = raw.hasPrefix("-")
        let digits = isNegative ? raw.dropFirst() : raw[...]
        guard digits.count > 3 else { return raw }
        var out = isNegative ? "-" : ""
        out.reserveCapacity(raw.count + (digits.count - 1) / 3)
        var remaining = digits.count
        for ch in digits {
            out.append(ch)
            remaining -= 1
            if remaining > 0 && remaining % 3 == 0 {
                out.append(",")
            }
        }
        return out
    }

    static func localFileExtensionBadge(for path: String?) -> String? {
        guard let path, !path.isEmpty else { return nil }
        let ext = URL(fileURLWithPath: path).pathExtension.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return ext.isEmpty ? nil : ext
    }

    static func songCount(_ count: Int, locale: Locale) -> String {
        if count == 1 {
            return AppearancePreferences.localized("1 canción", locale: locale)
        }
        return String(format: AppearancePreferences.localized("%lld canciones", locale: locale), count)
    }

    static func albumCount(_ count: Int, locale: Locale) -> String {
        if count == 1 {
            return AppearancePreferences.localized("1 álbum", locale: locale)
        }
        return String(format: AppearancePreferences.localized("%lld álbumes", locale: locale), count)
    }

    static func artistCount(_ count: Int, locale: Locale) -> String {
        if count == 1 {
            return AppearancePreferences.localized("1 artista", locale: locale)
        }
        return String(format: AppearancePreferences.localized("%lld artistas", locale: locale), count)
    }

    static func playlistCount(_ count: Int, locale: Locale) -> String {
        if count == 1 {
            return AppearancePreferences.localized("1 playlist", locale: locale)
        }
        return String(format: AppearancePreferences.localized("%lld playlists", locale: locale), count)
    }

    static func filteredCount(_ filtered: Int, of totalDescription: String, locale: Locale) -> String {
        String(format: AppearancePreferences.localized("%lld de %@", locale: locale), filtered, totalDescription)
    }
}

/// Bounded main-actor cache for decoded playlist entry IDs and 2x2 mosaic covers so SwiftUI `body`
/// passes on Home, Sidebar, Library, and Playlist pages never re-decode playlist JSON repeatedly.
@MainActor
enum MacPlaylistCache {
    private static let maxEntries = 128
    private static var entriesByPlaylist: [String: (raw: String, ids: [String])] = [:]
    private static var coversSongRevision: UInt64 = 0
    private static var coversByPlaylist: [String: (raw: String, covers: [String])] = [:]

    static func cachedEntryCount(for playlist: PlaylistRecord) -> Int? {
        guard let cached = entriesByPlaylist[playlist.id], cached.raw == playlist.entries else {
            return nil
        }
        return cached.ids.count
    }

    static func cachedMosaicCovers(
        for playlist: PlaylistRecord,
        songRevision: UInt64
    ) -> [String]? {
        guard coversSongRevision == songRevision,
              let cached = coversByPlaylist[playlist.id],
              cached.raw == playlist.entries else {
            return nil
        }
        return cached.covers
    }

    static func entryIds(for playlist: PlaylistRecord) -> [String] {
        if let cached = entriesByPlaylist[playlist.id], cached.raw == playlist.entries {
            return cached.ids
        }
        let decoded = CollectionRules.entries(playlist.entries)
        if entriesByPlaylist.count >= maxEntries {
            entriesByPlaylist.removeAll(keepingCapacity: true)
        }
        entriesByPlaylist[playlist.id] = (playlist.entries, decoded)
        return decoded
    }

    static func mosaicCovers(
        for playlist: PlaylistRecord,
        songsById: [String: SongRecord],
        songRevision: UInt64
    ) -> [String] {
        if coversSongRevision != songRevision {
            coversByPlaylist.removeAll(keepingCapacity: true)
            coversSongRevision = songRevision
        }
        if let cached = coversByPlaylist[playlist.id], cached.raw == playlist.entries {
            return cached.covers
        }
        var seen = Set<String>()
        var covers: [String] = []
        for entryId in entryIds(for: playlist) {
            if let art = songsById[entryId]?.artwork, !art.isEmpty, seen.insert(art).inserted {
                covers.append(art)
                if covers.count == 4 { break }
            }
        }
        if coversByPlaylist.count >= maxEntries {
            coversByPlaylist.removeAll(keepingCapacity: true)
        }
        coversByPlaylist[playlist.id] = (playlist.entries, covers)
        return covers
    }

    static func reset() {
        entriesByPlaylist.removeAll()
        coversByPlaylist.removeAll()
        coversSongRevision = 0
    }
}

/// Defers `Menu` content construction until the menu opens so collection headers never
/// allocate `[Track]` arrays across hundreds or thousands of rows during every view redraw.
struct MacOnDemandMenu<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View { content() }
}

/// Bounded main-actor cache for `OpenfyColors.resolvedFavoritesTintedDark()` so `MainWindow` and
/// `FavoritesPage` share the exact same `OpenfyColors` reference (`===`) from the first frame.
@MainActor
enum FavoritesThemeColors {
    private struct Key: Hashable {
        let style: ThemeStyle
        let seed: String
    }

    private static var cache: [Key: OpenfyColors] = [:]

    static func resolve(from colors: OpenfyColors) -> OpenfyColors {
        guard colors.isDark else { return colors }
        let key = Key(style: colors.style, seed: colors.seed)
        if let cached = cache[key] { return cached }
        if cache.count >= 16 { cache.removeAll(keepingCapacity: true) }
        let resolved = colors.resolvedFavoritesTintedDark()
        cache[key] = resolved
        return resolved
    }

    static func reset() {
        cache.removeAll()
    }
}

/// Single-entry main-actor cache for Favorites total duration so reopening `FavoritesPage`
/// reuses the computed sum instead of summing thousands of `SongRecord` durations in frame 0.
@MainActor
enum FavoritesDurationCache {
    private struct Key: Equatable {
        let count: Int
        let songRevision: UInt64
        let firstId: String?
        let lastId: String?
        let firstDuration: Int64?
    }

    private static var cachedKey: Key?
    private static var cachedSeconds: Double = 0

    static func totalSeconds(for favorites: [SongRecord], songRevision: UInt64) -> Double {
        let key = Key(
            count: favorites.count,
            songRevision: songRevision,
            firstId: favorites.first?.id,
            lastId: favorites.last?.id,
            firstDuration: favorites.first?.duration
        )
        if cachedKey == key {
            return cachedSeconds
        }
        var total: Double = 0
        for song in favorites {
            total += Double(max(0, song.duration)) / 1000.0
        }
        cachedKey = key
        cachedSeconds = total
        return total
    }

    static func reset() {
        cachedKey = nil
        cachedSeconds = 0
    }
}

/// Single-entry cache for `RecapRepository.annual` shared across `Sidebar`, `HomePage`, and `MostPlayedPage`
/// so opening Most Played or Home reuses the already computed annual summary without a duplicate SQLite read.
@MainActor
enum MacRecapCache {
    private struct Key: Equatable {
        let listeningRevision: Int
        let songRevision: UInt64
        let day: String
    }

    private static weak var cachedLibrary: LibraryRepository?
    private static var cachedKey: Key?
    private static var cachedValue: RecapAnnual?

    static func cachedAnnual(for library: LibraryRepository, now: Date = Date()) -> RecapAnnual? {
        let key = Key(
            listeningRevision: library.listeningRevision,
            songRevision: library.songRevision,
            day: ListeningClock.dayString(for: now)
        )
        return cachedLibrary === library && cachedKey == key ? cachedValue : nil
    }

    static func annual(library: LibraryRepository, now: Date = Date()) async throws -> RecapAnnual {
        let key = Key(
            listeningRevision: library.listeningRevision,
            songRevision: library.songRevision,
            day: ListeningClock.dayString(for: now)
        )
        if cachedLibrary === library, cachedKey == key, let cachedValue {
            return cachedValue
        }
        let result = try await RecapRepository.annual(library: library, now: now)
        cachedLibrary = library
        cachedKey = key
        cachedValue = result
        return result
    }

    static func reset() {
        cachedKey = nil
        cachedValue = nil
    }
}

/// Advances a page's mount stage one step per frame so heavy subtrees (header, filters, table, native menus)
/// never land in the same frame while keeping the view mounted across navigation stack pushes.
private struct MacStagedMount: ViewModifier {
    @Binding var stage: Int
    let target: Int
    let intervalMs: Int

    func body(content: Content) -> some View {
        content.task {
            while stage < target {
                do { try await Task.sleep(for: .milliseconds(intervalMs)) } catch { return }
                stage += 1
            }
        }
    }
}

extension View {
    func macStagedMount(_ stage: Binding<Int>, upTo target: Int, intervalMs: Int = 16) -> some View {
        modifier(MacStagedMount(stage: stage, target: target, intervalMs: intervalMs))
    }
}

/// Shown where a page, a settings section or a player panel is about to be built, so its place is never empty.
struct StagedLoadingIndicator: View {
    let tint: Color

    var body: some View {
        OpenfySpinner(tint: tint, small: true)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityLabel("Cargando…")
    }
}

/// Holds the place and look of a pop-up button until the real one is built a few frames later.
struct StagedPickerPlaceholder: View {
    let title: LocalizedStringKey

    @Environment(\.openfyColors) private var colors

    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 13)).lineLimit(1)
            Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold))
        }
        .foregroundStyle(colors.text)
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .frame(height: 24)
        .background(colors.text.opacity(0.10), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .frame(maxWidth: .infinity)
        .accessibilityHidden(true)
    }
}

/// The system indicator is painted for the appearance of the window, and the player is dark over a light window too:
/// this one follows the colors it is drawn on.
struct OpenfySpinner: View {
    var tint: Color?
    var small = false

    @Environment(\.openfyColors) private var colors

    var body: some View {
        ProgressView()
            .controlSize(small ? .small : .regular)
            .tint(tint ?? colors.overlay)
            .environment(\.colorScheme, colors.isDark ? .dark : .light)
    }
}
