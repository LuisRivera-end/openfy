import Observation
import SwiftUI

/// Coordinates the toolbar's global search suggestions and recent searches dropdown
/// across `Toolbar` (input + keyboard navigation) and `MainWindow` (top overlay + dismissal).
@MainActor
@Observable
final class ShellSearchDropdownState {
    var isOpen = false
    var highlightedIndex: Int?

    /// AppKit focuses the first text field of a new window by itself. The search is only for whoever asks for it:
    /// a click, the keyboard or a command.
    static func acceptsFocus(requested: Bool, event: NSEvent.EventType?) -> Bool {
        if requested { return true }
        switch event {
        case .leftMouseDown, .leftMouseUp, .keyDown, .keyUp: return true
        default: return false
        }
    }

    enum Entry: Hashable {
        case suggestion(String)
        case recent(String)

        var term: String {
            switch self {
            case let .suggestion(term), let .recent(term): return term
            }
        }
    }

    /// The Search page already lists the recent searches while nothing is typed.
    static func repeatsPage(section: SidebarItem, query: String) -> Bool {
        section == .search && query.isEmpty
    }

    func entries(for search: SearchModel, section: SidebarItem) -> [Entry] {
        guard !Self.repeatsPage(section: section, query: search.trimmedQuery) else { return [] }
        let suggestionEntries = Array(search.visibleSuggestions.prefix(SearchSuggestions.maxVisible))
            .map(Entry.suggestion)
        let recentEntries = Array(search.recentSearches.items.prefix(5))
            .map(Entry.recent)
        return suggestionEntries + recentEntries
    }

    func moveSelection(delta: Int, total: Int) {
        guard total > 0 else {
            highlightedIndex = nil
            return
        }
        isOpen = true
        if let current = highlightedIndex {
            let next = (current + delta + total) % total
            highlightedIndex = next
        } else {
            highlightedIndex = delta > 0 ? 0 : total - 1
        }
    }

    func resetHighlight() {
        highlightedIndex = nil
    }

    func close() {
        isOpen = false
        highlightedIndex = nil
    }
}

/// Integrated macOS toolbar: Back/Forward history navigation, persistent global search field
/// ("¿Qué quieres escuchar?") backed directly by `SearchModel`, "+ Importar música", and "Ajustes".
struct Toolbar: View {
    let navigation: MacNavigation
    let social: SocialModel
    let search: SearchModel
    let dropdown: ShellSearchDropdownState
    let windows: (any MacWindows)?
    let detailSurface: MacDetailSurface?
    let isNarrow: Bool
    let isImporting: Bool
    let onImportFiles: () -> Void

    @Environment(\.locale) private var locale

    private var horizontalPadding: CGFloat {
        isNarrow ? ShellMetrics.toolbarPaddingCompact : ShellMetrics.toolbarPaddingWide
    }

    private var isOverlay: Bool {
        detailSurface?.toolbarOverlay == true
    }

    private var washOpacity: Double {
        detailSurface?.toolbarWashOpacity ?? 0
    }

    var body: some View {
        // Fixed toolbar height and full detail width: avoid measuring `NSTextField` and buttons during `minSize()`.
        SizedFillingLayout(fallback: CGSize(
            width: ShellMetrics.windowMinWidth - ShellMetrics.sidebarMinWidth,
            height: ShellMetrics.toolbarHeight
        )) {
            HStack(spacing: isNarrow ? 8 : 12) {
                navigationArrows
                ToolbarSearchField(
                    navigation: navigation,
                    search: search,
                    dropdown: dropdown,
                    isNarrow: isNarrow
                )
                Spacer(minLength: 4)
                trailingActions
            }
            .padding(.horizontal, horizontalPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(height: ShellMetrics.toolbarHeight)
        .background {
            ToolbarBackgroundView(isOverlay: isOverlay, washOpacity: washOpacity)
        }
        .overlay(alignment: .bottom) {
            if !isOverlay {
                OpenfyDivider()
            } else if washOpacity > 0.05 {
                OpenfyDivider().opacity(washOpacity)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(MacShellIdentifiers.toolbar)
    }

    // MARK: - Back & Forward

    private var navigationArrows: some View {
        HStack(spacing: 4) {
            ToolbarIconButton(
                systemImage: "chevron.left",
                label: AppearancePreferences.localized("Atrás", locale: locale),
                isEnabled: navigation.canGoBack,
                identifier: MacShellIdentifiers.backButton
            ) {
                navigation.back()
            }

            ToolbarIconButton(
                systemImage: "chevron.right",
                label: AppearancePreferences.localized("Adelante", locale: locale),
                isEnabled: navigation.canGoForward,
                identifier: MacShellIdentifiers.forwardButton
            ) {
                navigation.forward()
            }
        }
    }

    // MARK: - Trailing Actions

    private var trailingActions: some View {
        HStack(spacing: 8) {
            ToolbarIconButton(
                systemImage: "person.2",
                label: AppearancePreferences.localized("Amigos", locale: locale),
                isEnabled: true,
                bordered: true,
                identifier: MacShellIdentifiers.socialButton
            ) {
                social.toggle()
            }
            ToolbarImportButton(isImporting: isImporting, onImportFiles: onImportFiles)
            settingsButton
        }
    }

    private var settingsButton: some View {
        ToolbarIconButton(
            systemImage: "gearshape",
            label: AppearancePreferences.localized("Ajustes", locale: locale),
            isEnabled: true,
            bordered: true,
            identifier: MacShellIdentifiers.settingsButton
        ) {
            windows?.openSettings(nil)
        }
    }
}

private struct ToolbarBackgroundView: View {
    let isOverlay: Bool
    let washOpacity: Double

    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if isOverlay {
            ZStack {
                LinearGradient(
                    colors: [colors.scrim.opacity(0.45), .clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                if washOpacity > 0 {
                    Group {
                        if reduceTransparency || colors.style == .minimal || colors.style == .clay {
                            colors.bg
                        } else {
                            ZStack {
                                Rectangle().fill(.ultraThinMaterial)
                                colors.bg.opacity(0.72)
                            }
                        }
                    }
                    .opacity(washOpacity)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: ShellMetrics.toolbarWashDuration), value: washOpacity)
            .ignoresSafeArea(.container, edges: .top)
        } else {
            Color.clear
        }
    }
}

private struct ToolbarSearchField: View {
    let navigation: MacNavigation
    @ObservedObject var search: SearchModel
    let dropdown: ShellSearchDropdownState
    let isNarrow: Bool

    @Environment(\.openfyColors) private var colors
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.displayScale) private var displayScale
    @FocusState private var isSearchFocused: Bool
    @State private var searchRequested = false

    private var searchWidth: CGFloat {
        isNarrow ? ShellMetrics.searchFieldWidthCompact : ShellMetrics.searchFieldWidthWide
    }

    var body: some View {
        let radius: CGFloat = colors.style == .minimal ? 8 : 999
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let prompt: Text = Text("¿Qué quieres escuchar?").foregroundStyle(colors.secondaryForeground)

        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(isSearchFocused ? colors.text : colors.secondaryForeground)
                .accessibilityHidden(true)

            TextField("", text: $search.query, prompt: prompt)
            .textFieldStyle(.plain)
            // AppKit draws the prompt for its own appearance, and a tinted page can be the opposite of the theme.
            .environment(\.colorScheme, colors.isDark ? .dark : .light)
            .autocorrectionDisabled(true)
            .appFont(Theme.Typography(size: isNarrow ? 12 : 12.5, relativeTo: .body))
            .foregroundStyle(colors.text)
            .focused($isSearchFocused)
            .onSubmit {
                submitHighlightedOrQuery()
            }
            .onKeyPress(.downArrow) {
                let entries = dropdown.entries(for: search, section: navigation.section)
                guard !entries.isEmpty else { return .ignored }
                dropdown.moveSelection(delta: 1, total: entries.count)
                return .handled
            }
            .onKeyPress(.upArrow) {
                let entries = dropdown.entries(for: search, section: navigation.section)
                guard !entries.isEmpty else { return .ignored }
                dropdown.moveSelection(delta: -1, total: entries.count)
                return .handled
            }
            .onKeyPress(.escape) {
                if dropdown.isOpen {
                    dropdown.close()
                    return .handled
                }
                if isSearchFocused {
                    isSearchFocused = false
                    return .handled
                }
                return .ignored
            }
            .accessibilityLabel(Text("¿Qué quieres escuchar?"))
            .accessibilityIdentifier(MacShellIdentifiers.searchField)

            if !search.query.isEmpty {
                Button {
                    search.query = ""
                    dropdown.resetHighlight()
                    isSearchFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(colors.secondaryForeground)
                        .frame(width: 24, height: 24)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(AppearancePreferences.localized("Borrar búsqueda", locale: locale))
                .accessibilityLabel(Text("Borrar búsqueda"))
                .accessibilityIdentifier(MacShellIdentifiers.searchClear)
            } else if !isSearchFocused {
                Text(verbatim: "⌘K")
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(colors.secondaryForeground)
                    .padding(.horizontal, 5)
                    .frame(height: 18)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(colors.raised)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(colors.line, lineWidth: 1.0 / max(displayScale, 1.0))
                    )
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 11)
        .frame(width: searchWidth, height: ShellMetrics.searchFieldHeight)
        .background { searchFieldSurface(shape: shape) }
        .overlay {
            if isSearchFocused {
                shape.strokeBorder(colors.focus, lineWidth: 1.5)
            }
        }
        .contentShape(shape)
        .onTapGesture {
            isSearchFocused = true
        }
        .onChange(of: navigation.searchFocus) { _, _ in
            searchRequested = !isSearchFocused
            isSearchFocused = true
            let hasItems = !dropdown.entries(for: search, section: navigation.section).isEmpty
            dropdown.isOpen = hasItems
            dropdown.resetHighlight()
        }
        .onChange(of: isSearchFocused) { _, focused in
            if focused {
                let requested = searchRequested
                searchRequested = false
                guard ShellSearchDropdownState.acceptsFocus(requested: requested, event: NSApp.currentEvent?.type) else {
                    isSearchFocused = false
                    return
                }
                dropdown.isOpen = !dropdown.entries(for: search, section: navigation.section).isEmpty
            } else {
                dropdown.close()
            }
        }
        .onChange(of: search.query) { _, _ in
            dropdown.resetHighlight()
            if isSearchFocused {
                dropdown.isOpen = !dropdown.entries(for: search, section: navigation.section).isEmpty
            }
        }
        .onChange(of: search.suggestions) { _, _ in
            if isSearchFocused && !dropdown.entries(for: search, section: navigation.section).isEmpty {
                dropdown.isOpen = true
            }
        }
    }

    @ViewBuilder
    private func searchFieldSurface(shape: RoundedRectangle) -> some View {
        switch colors.style {
        case .clay:
            Color.clear
                .openfySurface(.well, cornerRadius: 999)
        case .minimal:
            let hairline = 1.0 / max(displayScale, 1.0)
            shape.fill(colors.surface)
                .overlay(shape.strokeBorder(colors.line, lineWidth: hairline))
        case .classic, .glass:
            if reduceTransparency {
                shape.fill(colors.raised)
                    .overlay(shape.strokeBorder(colors.line, lineWidth: 1))
            } else {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    shape.fill(colors.raised.opacity(colors.isDark ? 0.68 : 0.72))
                }
                .overlay(shape.strokeBorder(colors.line, lineWidth: 1))
            }
        }
    }

    private func submitHighlightedOrQuery() {
        let entries = dropdown.entries(for: search, section: navigation.section)
        if dropdown.isOpen,
           let index = dropdown.highlightedIndex,
           entries.indices.contains(index) {
            search.applyTerm(entries[index].term)
            navigation.expanded = false
            navigation.section = .search
            dropdown.close()
            isSearchFocused = false
            return
        }
        let trimmed = search.trimmedQuery
        guard !trimmed.isEmpty else { return }
        search.submit()
        navigation.expanded = false
        navigation.section = .search
        dropdown.close()
        isSearchFocused = false
    }
}

private struct ToolbarImportButton: View {
    let isImporting: Bool
    let onImportFiles: () -> Void

    @Environment(\.openfyColors) private var colors
    @Environment(\.locale) private var locale

    var body: some View {
        let pillShape = Capsule()
        Button(action: onImportFiles) {
            HStack(spacing: 6) {
                if isImporting {
                    ProgressView()
                        .controlSize(.small)
                        .tint(colors.accent)
                } else {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .semibold))
                        .accessibilityHidden(true)
                }
                Text("Importar música")
                    .appFont(.caption.weight(.semibold))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .foregroundStyle(colors.text)
            .padding(.horizontal, 11)
            .frame(height: ShellMetrics.importButtonHeight)
            .openfySurface(.control, cornerRadius: colors.style == .minimal ? 8 : 999)
            .contentShape(pillShape)
        }
        .buttonStyle(OpenfyPressButtonStyle())
        .disabled(isImporting)
        .help(AppearancePreferences.localized("Importar música", locale: locale))
        .accessibilityLabel(Text("Importar música"))
        .accessibilityIdentifier(MacShellIdentifiers.importButton)
    }
}

// MARK: - Search Suggestions & Recents Dropdown

/// Floating frosted dropdown anchored beneath the toolbar's global search field.
struct SearchSuggestionsDropdown: View {
    @ObservedObject var search: SearchModel
    let dropdown: ShellSearchDropdownState
    let navigation: MacNavigation
    let isNarrow: Bool

    @Environment(\.openfyColors) private var colors
    @Environment(\.locale) private var locale

    private var width: CGFloat {
        isNarrow ? ShellMetrics.searchDropdownWidthCompact : ShellMetrics.searchDropdownWidthWide
    }

    private var suggestions: [String] {
        Array(search.visibleSuggestions.prefix(SearchSuggestions.maxVisible))
    }

    private var recents: [String] {
        Array(search.recentSearches.items.prefix(5))
    }

    var body: some View {
        if dropdown.isOpen && (!suggestions.isEmpty || !recents.isEmpty) {
            let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
            VStack(alignment: .leading, spacing: 6) {
                if !suggestions.isEmpty {
                    suggestionsBlock
                }

                if !suggestions.isEmpty && !recents.isEmpty {
                    OpenfyDivider()
                        .padding(.horizontal, 6)
                }

                if !recents.isEmpty {
                    recentsBlock
                }
            }
            .padding(10)
            .frame(width: width, alignment: .leading)
            .openfyShellChrome(shape, interactive: true)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(MacShellIdentifiers.searchDropdown)
        }
    }

    private var suggestionsBlock: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text("Sugerencias")
                    .appFont(.caption.weight(.semibold))
                    .foregroundStyle(colors.secondaryForeground)
                Spacer(minLength: 8)
                Text(verbatim: "↑↓ · Intro · Esc")
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(colors.secondaryForeground)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 2)

            ForEach(Array(suggestions.enumerated()), id: \.element) { index, suggestion in
                let isHighlighted = dropdown.highlightedIndex == index
                HStack(spacing: 4) {
                    Button {
                        apply(suggestion)
                    } label: {
                        HStack(spacing: 9) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(colors.secondaryForeground)
                                .frame(width: 16)
                                .accessibilityHidden(true)

                            Text(suggestion)
                                .appFont(Theme.Typography(
                                    size: 12.5,
                                    relativeTo: .body,
                                    emphasis: isHighlighted ? .semibold : .regular
                                ))
                                .foregroundStyle(isHighlighted ? colors.text : colors.secondaryForeground)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.leading, 8)
                        .frame(minHeight: ShellMetrics.minClickTarget)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(
                        format: AppearancePreferences.localized("Buscar %@", locale: locale),
                        suggestion
                    ))

                    Button {
                        search.editTerm(suggestion)
                        navigation.focusSearch()
                    } label: {
                        Image(systemName: "arrow.up.left")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(colors.secondaryForeground)
                            .frame(width: ShellMetrics.minClickTarget, height: ShellMetrics.minClickTarget)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help(String(
                        format: AppearancePreferences.localized("Editar «%@»", locale: locale),
                        suggestion
                    ))
                    .accessibilityLabel(String(
                        format: AppearancePreferences.localized("Editar «%@»", locale: locale),
                        suggestion
                    ))
                }
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(isHighlighted ? colors.raised : .clear)
                )
                .onHover { hovering in
                    if hovering { dropdown.highlightedIndex = index }
                }
            }
        }
    }

    private var recentsBlock: some View {
        let baseIndex = suggestions.count
        return VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text("Búsquedas recientes")
                    .appFont(.caption.weight(.semibold))
                    .foregroundStyle(colors.secondaryForeground)
                Spacer(minLength: 8)
                Button("Borrar") {
                    search.recentSearches.clear()
                    if suggestions.isEmpty { dropdown.close() }
                }
                .buttonStyle(.plain)
                .appFont(.caption.weight(.semibold))
                .foregroundStyle(colors.accentText)
                .accessibilityLabel(Text("Borrar búsquedas recientes"))
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 2)

            ForEach(Array(recents.enumerated()), id: \.element) { offset, term in
                let index = baseIndex + offset
                let isHighlighted = dropdown.highlightedIndex == index
                HStack(spacing: 4) {
                    Button {
                        apply(term)
                    } label: {
                        HStack(spacing: 9) {
                            Image(systemName: "clock")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(colors.secondaryForeground)
                                .frame(width: 16)
                                .accessibilityHidden(true)

                            Text(term)
                                .appFont(Theme.Typography(
                                    size: 12.5,
                                    relativeTo: .body,
                                    emphasis: isHighlighted ? .semibold : .regular
                                ))
                                .foregroundStyle(isHighlighted ? colors.text : colors.secondaryForeground)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.leading, 8)
                        .frame(minHeight: ShellMetrics.minClickTarget)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(
                        format: AppearancePreferences.localized("Buscar %@", locale: locale),
                        term
                    ))

                    Button {
                        search.recentSearches.remove(term)
                        if suggestions.isEmpty && search.recentSearches.items.isEmpty {
                            dropdown.close()
                        }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(colors.secondaryForeground)
                            .frame(width: ShellMetrics.minClickTarget, height: ShellMetrics.minClickTarget)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(
                        format: AppearancePreferences.localized("Eliminar %@ de búsquedas recientes", locale: locale),
                        term
                    ))
                }
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(isHighlighted ? colors.raised : .clear)
                )
                .onHover { hovering in
                    if hovering { dropdown.highlightedIndex = index }
                }
            }
        }
    }

    private func apply(_ term: String) {
        search.applyTerm(term)
        navigation.expanded = false
        navigation.section = .search
        dropdown.close()
    }
}

// MARK: - Toolbar Circular Icon Button

private struct ToolbarIconButton: View {
    let systemImage: String
    let label: String
    let isEnabled: Bool
    var bordered = false
    let identifier: String
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            ToolbarIconButtonLabel(
                systemImage: systemImage,
                isEnabled: isEnabled,
                bordered: bordered,
                isHovered: isHovered
            )
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.35)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
        .onHover { hovering in
            if reduceMotion {
                isHovered = hovering
            } else {
                withAnimation(.easeOut(duration: ShellMetrics.selectionDuration)) {
                    isHovered = hovering
                }
            }
        }
    }
}

private struct ToolbarIconButtonLabel: View {
    let systemImage: String
    let isEnabled: Bool
    let bordered: Bool
    let isHovered: Bool

    @Environment(\.openfyColors) private var colors

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(colors.text)
            .frame(width: ShellMetrics.toolbarIconSize, height: ShellMetrics.toolbarIconSize)
            .background { buttonBackground }
            .contentShape(Circle())
    }

    @ViewBuilder
    private var buttonBackground: some View {
        if bordered {
            Color.clear
                .openfySurface(.control, cornerRadius: ShellMetrics.toolbarIconSize / 2)
        } else if isHovered && isEnabled {
            Circle().fill(colors.overlay.opacity(0.10))
        }
    }
}
