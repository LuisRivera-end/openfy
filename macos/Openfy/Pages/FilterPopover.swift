import SwiftUI

/// Pure active-filter counter shared between `FilterPopover`, `LibraryPage`, and collection pages.
enum MacFilterBadgeCount {
    static func count(for filters: LibraryFilters) -> Int {
        var total = 0
        if !filters.artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { total += 1 }
        if !filters.album.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { total += 1 }
        if !filters.genre.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { total += 1 }
        if filters.source != .all { total += 1 }
        if filters.onlyDownloaded { total += 1 }
        if filters.onlyFavorites { total += 1 }
        return total
    }

    static func count(for state: CollectionFilterState) -> Int {
        var total = 0
        if !state.artist.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { total += 1 }
        if !state.album.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { total += 1 }
        if !state.genre.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { total += 1 }
        if state.source != .all { total += 1 }
        if state.onlyDownloaded { total += 1 }
        if state.onlyFavorites { total += 1 }
        if state.sort != .original || state.descending { total += 1 }
        return total
    }
}

/// Desktop popover replacing iOS's `LibraryFilterSheet.swift`.
/// Supports artist/album/genre selection (with inline search when > 12 options),
/// source picker, downloaded/favorites toggles, sort order, descending toggle,
/// Reset, and Apply.
struct LibraryFilterPopover: View {
    @Binding var filters: LibraryFilters
    let collectionSort: Binding<CollectionSortOrder>?
    let songs: [SongFilterOptions.Song]

    @Environment(\.openfyColors) private var colors
    @Environment(\.dismiss) private var dismiss

    @State private var draft: LibraryFilters
    @State private var draftCollectionSort: CollectionSortOrder
    @State private var options = SongFilterOptions()
    @State private var activePicker: ValuePickerKind?

    private enum ValuePickerKind: Identifiable {
        case artist, album, genre
        var id: Self { self }
    }

    init(
        filters: Binding<LibraryFilters>,
        collectionSort: Binding<CollectionSortOrder>? = nil,
        songs: [SongFilterOptions.Song]
    ) {
        self._filters = filters
        self.collectionSort = collectionSort
        self.songs = songs
        self._draft = State(initialValue: filters.wrappedValue)
        self._draftCollectionSort = State(initialValue: collectionSort?.wrappedValue ?? .alphabetical)
    }

    var body: some View {
        Group {
            if let picker = activePicker {
                valuePickerView(for: picker)
            } else {
                mainForm
            }
        }
        .frame(width: 316)
        .background(colors.surface)
        .loadsFilterOptions(from: songs, into: $options)
    }

    private var mainForm: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button("Restablecer") {
                    let reset = LibraryFilters.default
                    draft = reset
                    collectionSort?.wrappedValue = .alphabetical
                    filters = reset
                    reset.save()
                    dismiss()
                }
                .buttonStyle(.plain)
                .appFont(.footnote.weight(.medium))
                .foregroundStyle(colors.secondaryForeground)

                Spacer()

                Text("Filtros y orden")
                    .appFont(.footnote.weight(.bold))
                    .foregroundStyle(colors.text)

                Spacer()

                Button("Aplicar") {
                    collectionSort?.wrappedValue = draftCollectionSort
                    filters = draft
                    draft.save()
                    dismiss()
                }
                .buttonStyle(.plain)
                .appFont(.footnote.weight(.semibold))
                .foregroundStyle(colors.accentText)
            }

            OpenfyDivider()

            VStack(spacing: 4) {
                MacFilterDisclosureRow(
                    title: "Artista",
                    value: draft.artist,
                    allTitle: "Todos los artistas"
                ) { activePicker = .artist }

                MacFilterDisclosureRow(
                    title: "Álbum",
                    value: draft.album,
                    allTitle: "Todos los álbumes"
                ) { activePicker = .album }

                MacFilterDisclosureRow(
                    title: "Género",
                    value: draft.genre,
                    allTitle: "Todos los géneros"
                ) { activePicker = .genre }
            }

            FontAwareSegments(selection: $draft.source, values: LibrarySourceFilter.allCases) { $0.title }
                .accessibilityLabel("Origen")

            VStack(spacing: 8) {
                Toggle("Solo descargadas", isOn: $draft.onlyDownloaded)
                    .toggleStyle(.switch)
                    .tint(colors.accent)
                    .appFont(.footnote)
                    .foregroundStyle(colors.text)

                Toggle("Solo favoritas", isOn: $draft.onlyFavorites)
                    .toggleStyle(.switch)
                    .tint(colors.accent)
                    .appFont(.footnote)
                    .foregroundStyle(colors.text)
            }

            OpenfyDivider()

            if collectionSort != nil {
                HStack {
                    Text("Orden")
                        .appFont(.footnote.weight(.medium))
                        .foregroundStyle(colors.secondaryForeground)
                    Spacer()
                    Picker("Orden", selection: $draftCollectionSort) {
                        ForEach(CollectionSortOrder.allCases) { order in
                            Text(LocalizedStringKey(order.title)).tag(order)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 165)
                }
            } else {
                HStack {
                    Text("Orden")
                        .appFont(.footnote.weight(.medium))
                        .foregroundStyle(colors.secondaryForeground)
                    Spacer()
                    Picker("Orden", selection: $draft.sortOrder) {
                        ForEach(LibrarySortOrder.allCases) { order in
                            Text(LocalizedStringKey(order.title)).tag(order)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 165)
                }

                Toggle("Orden descendente", isOn: $draft.descending)
                    .toggleStyle(.switch)
                    .tint(colors.accent)
                    .appFont(.footnote)
                    .foregroundStyle(colors.text)
            }
        }
        .padding(14)
    }

    @ViewBuilder
    private func valuePickerView(for kind: ValuePickerKind) -> some View {
        switch kind {
        case .artist:
            MacFilterValuePickerList(
                title: "Artista",
                allTitle: "Todos los artistas",
                values: options.artists,
                selection: $draft.artist,
                onBack: { activePicker = nil }
            )
        case .album:
            MacFilterValuePickerList(
                title: "Álbum",
                allTitle: "Todos los álbumes",
                values: options.albums,
                selection: $draft.album,
                onBack: { activePicker = nil }
            )
        case .genre:
            MacFilterValuePickerList(
                title: "Género",
                allTitle: "Todos los géneros",
                values: options.genres,
                selection: $draft.genre,
                onBack: { activePicker = nil }
            )
        }
    }
}

/// Desktop popover equivalent of `CollectionFilterSheet` for Favorites, Playlist, Album, Local Collection, and History.
struct CollectionFilterPopover: View {
    @Binding var state: CollectionFilterState
    var forPlaylist = false
    let songs: [SongFilterOptions.Song]

    @Environment(\.openfyColors) private var colors
    @Environment(\.dismiss) private var dismiss

    @State private var options = SongFilterOptions()
    @State private var activePicker: ValuePickerKind?

    private enum ValuePickerKind: Identifiable {
        case artist, album, genre
        var id: Self { self }
    }

    var body: some View {
        Group {
            if let picker = activePicker {
                valuePickerView(for: picker)
            } else {
                mainContent
            }
        }
        .frame(width: 316)
        .background(colors.surface)
        .loadsFilterOptions(from: songs, into: $options)
    }

    private var mainContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button("Restablecer") {
                    let query = state.query
                    state.reset()
                    state.query = query
                }
                .buttonStyle(.plain)
                .appFont(.footnote.weight(.medium))
                .foregroundStyle(state.hasActiveFilters ? colors.secondaryForeground : colors.textMuted.opacity(0.45))
                .disabled(!state.hasActiveFilters)

                Spacer()

                Text("Filtros y orden")
                    .appFont(.footnote.weight(.bold))
                    .foregroundStyle(colors.text)

                Spacer()

                Button("Listo") {
                    dismiss()
                }
                .buttonStyle(.plain)
                .appFont(.footnote.weight(.semibold))
                .foregroundStyle(colors.accentText)
            }

            OpenfyDivider()

            HStack {
                Text("Ordenar por")
                    .appFont(.footnote.weight(.medium))
                    .foregroundStyle(colors.secondaryForeground)
                Spacer()
                Picker("Ordenar por", selection: $state.sort) {
                    ForEach(CollectionTrackSort.allCases) { option in
                        Text(LocalizedStringKey(option.title(forPlaylist: forPlaylist))).tag(option)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 180)
            }

            Toggle("Orden descendente", isOn: $state.descending)
                .toggleStyle(.switch)
                .tint(colors.accent)
                .appFont(.footnote)
                .foregroundStyle(colors.text)

            OpenfyDivider()

            VStack(spacing: 4) {
                MacFilterDisclosureRow(
                    title: "Artista",
                    value: state.artist,
                    allTitle: "Todos los artistas"
                ) { activePicker = .artist }

                MacFilterDisclosureRow(
                    title: "Álbum",
                    value: state.album,
                    allTitle: "Todos los álbumes"
                ) { activePicker = .album }

                MacFilterDisclosureRow(
                    title: "Género",
                    value: state.genre,
                    allTitle: "Todos los géneros"
                ) { activePicker = .genre }
            }

            FontAwareSegments(selection: $state.source, values: LibrarySourceFilter.allCases) { $0.title }
                .accessibilityLabel("Origen")

            VStack(spacing: 8) {
                Toggle("Solo descargadas", isOn: $state.onlyDownloaded)
                    .toggleStyle(.switch)
                    .tint(colors.accent)
                    .appFont(.footnote)
                    .foregroundStyle(colors.text)

                Toggle("Solo favoritas", isOn: $state.onlyFavorites)
                    .toggleStyle(.switch)
                    .tint(colors.accent)
                    .appFont(.footnote)
                    .foregroundStyle(colors.text)
            }
        }
        .padding(14)
    }

    @ViewBuilder
    private func valuePickerView(for kind: ValuePickerKind) -> some View {
        switch kind {
        case .artist:
            MacFilterValuePickerList(
                title: "Artista",
                allTitle: "Todos los artistas",
                values: options.artists,
                selection: $state.artist,
                onBack: { activePicker = nil }
            )
        case .album:
            MacFilterValuePickerList(
                title: "Álbum",
                allTitle: "Todos los álbumes",
                values: options.albums,
                selection: $state.album,
                onBack: { activePicker = nil }
            )
        case .genre:
            MacFilterValuePickerList(
                title: "Género",
                allTitle: "Todos los géneros",
                values: options.genres,
                selection: $state.genre,
                onBack: { activePicker = nil }
            )
        }
    }
}

// MARK: - Subviews

private struct MacFilterDisclosureRow: View {
    let title: String
    let value: String
    let allTitle: String
    let action: () -> Void

    @Environment(\.openfyColors) private var colors
    @Environment(\.locale) private var locale

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(LocalizedStringKey(title))
                    .appFont(.footnote.weight(.medium))
                    .foregroundStyle(colors.text)
                Spacer(minLength: 8)
                Group {
                    if value.isEmpty {
                        Text(LocalizedStringKey(allTitle))
                    } else if value == SongFilterOptions.noGenre {
                        Text(LocalizedStringKey(SongFilterOptions.noGenre))
                    } else {
                        Text(verbatim: value)
                    }
                }
                .appFont(.footnote)
                .foregroundStyle(value.isEmpty ? colors.secondaryForeground : colors.accentText)
                .lineLimit(1)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(colors.secondaryForeground)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 8)
            .frame(minHeight: ShellMetrics.minClickTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(verbatim: "\(localizedTitle): \(localizedDisplayValue)"))
    }

    private var localizedTitle: String {
        AppearancePreferences.localized(title, locale: locale)
    }

    private var localizedDisplayValue: String {
        if value.isEmpty { return AppearancePreferences.localized(allTitle, locale: locale) }
        if value == SongFilterOptions.noGenre {
            return AppearancePreferences.localized(SongFilterOptions.noGenre, locale: locale)
        }
        return value
    }
}

/// Searchable value list for Artist, Album, and Genre filter options (shows search field when > 12 items, F019).
private struct MacFilterValuePickerList: View {
    private static let searchableThreshold = 12

    let title: String
    let allTitle: String
    let values: [String]
    @Binding var selection: String
    let onBack: () -> Void

    @Environment(\.openfyColors) private var colors
    @State private var search = ""

    private var isSearching: Bool {
        !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        let visible = SongFilterOptions.visible(values, selection: selection, search: search)

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Button(action: onBack) {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 11, weight: .semibold))
                        Text("Volver")
                            .appFont(.footnote.weight(.medium))
                    }
                    .foregroundStyle(colors.accentText)
                    .frame(minHeight: ShellMetrics.minClickTarget)
                }
                .buttonStyle(.plain)

                Spacer()

                Text(LocalizedStringKey(title))
                    .appFont(.footnote.weight(.bold))
                    .foregroundStyle(colors.text)

                Spacer()
                Color.clear.frame(width: 48, height: 1)
            }

            if values.count > Self.searchableThreshold {
                TextField("Buscar", text: $search)
                    .textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled(true)
                    .accessibilityLabel("Buscar")
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if !isSearching {
                        optionRow("")
                    }
                    ForEach(visible, id: \.self) { value in
                        optionRow(value)
                    }
                    if isSearching && visible.isEmpty {
                        Text("Sin coincidencias")
                            .appFont(.footnote)
                            .foregroundStyle(colors.secondaryForeground)
                            .padding(.vertical, 12)
                            .frame(maxWidth: .infinity, alignment: .center)
                    }
                }
            }
            .frame(maxHeight: 240)
        }
        .padding(14)
    }

    private func optionRow(_ value: String) -> some View {
        let isSelected = value.isEmpty
            ? selection.isEmpty
            : !selection.isEmpty && SongFilterOptions.matches(selection, value)

        return Button {
            selection = value
            onBack()
        } label: {
            HStack(spacing: 8) {
                Group {
                    if value.isEmpty {
                        Text(LocalizedStringKey(allTitle))
                    } else if value == SongFilterOptions.noGenre {
                        Text(LocalizedStringKey(SongFilterOptions.noGenre))
                    } else {
                        Text(verbatim: value)
                    }
                }
                .appFont(.footnote.weight(isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? colors.accentText : colors.text)
                .lineLimit(1)
                Spacer(minLength: 4)
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(colors.accent)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: ShellMetrics.minClickTarget, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
