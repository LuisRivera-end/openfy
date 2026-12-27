import SwiftUI

/// Values that exist in the collection being filtered, with the web's exact-match rule.
/// Search text still matches by "contains".
struct SongFilterOptions: Equatable, Sendable {
    /// Stored in Spanish in every language, like the other clients. Only its label is localized.
    static let noGenre = "Sin género"

    struct Song: Sendable {
        let artist: String
        let album: String?
        let record: SongRecord?

        init(record: SongRecord) {
            artist = record.artist
            album = record.album
            self.record = record
        }

        init(song: YouTubeSong, record: SongRecord?) {
            artist = record?.artist ?? song.artists.joined(separator: ", ")
            album = song.album
            self.record = record
        }
    }

    var artists: [String] = []
    var albums: [String] = []
    var genres: [String] = []

    init() {}

    init(songs: [Song], locale: Locale) {
        artists = Self.distinct(songs.map(\.artist), locale: locale)
        albums = Self.distinct(songs.compactMap(\.album), locale: locale)
        genres = Self.distinct(songs.flatMap { Self.genres(of: $0.record) }, locale: locale)
    }

    static func genres(of record: SongRecord?) -> [String] {
        let genres = record.map { LibraryQuery.genres(for: $0) } ?? []
        return genres.isEmpty ? [noGenre] : genres
    }

    /// An empty filter matches everything. Otherwise the whole value must match, ignoring case and accents.
    static func matches(_ filter: String, _ value: String?) -> Bool {
        let wanted = CollectionFilterEngine.normalize(filter)
        guard !wanted.isEmpty else { return true }
        return CollectionFilterEngine.normalize(value ?? "") == wanted
    }

    static func matchesGenre(_ filter: String, record: SongRecord?) -> Bool {
        guard !CollectionFilterEngine.normalize(filter).isEmpty else { return true }
        return genres(of: record).contains { matches(filter, $0) }
    }

    /// Options shown by a picker: the search narrows them, and a saved value that no longer
    /// exists in the collection stays visible so it can be cleared.
    static func visible(_ values: [String], selection: String, search: String) -> [String] {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard term.isEmpty else { return values.filter { $0.containsFolded(term) } }
        guard !CollectionFilterEngine.normalize(selection).isEmpty,
              !values.contains(where: { matches(selection, $0) }) else { return values }
        return [selection] + values
    }

    private static func distinct(_ values: [String], locale: Locale) -> [String] {
        let unique = Set(values).filter { !CollectionFilterEngine.normalize($0).isEmpty }
        return unique.sorted { lhs, rhs in
            let order = lhs.compare(
                rhs, options: [.caseInsensitive, .diacriticInsensitive], range: nil, locale: locale
            )
            return order == .orderedSame ? lhs < rhs : order == .orderedAscending
        }
    }
}

/// Decodes the metadata of every song, so it runs outside the main actor.
private struct LoadFilterOptions: ViewModifier {
    let songs: [SongFilterOptions.Song]
    @Binding var options: SongFilterOptions
    @Environment(\.locale) private var locale

    func body(content: Content) -> some View {
        content.task {
            let source = songs
            let language = locale
            options = await Task.detached(priority: .userInitiated) {
                SongFilterOptions(songs: source, locale: language)
            }.value
        }
    }
}

extension View {
    func loadsFilterOptions(from songs: [SongFilterOptions.Song], into options: Binding<SongFilterOptions>) -> some View {
        modifier(LoadFilterOptions(songs: songs, options: options))
    }
}

/// Row that shows the chosen value and opens the list of values.
struct FilterOptionRow: View {
    let title: String
    let allTitle: String
    let values: [String]
    @Binding var selection: String
    /// `Form` draws its own chevron.
    var showsChevron = false

    @Environment(\.openfyColors) private var colors

    var body: some View {
        NavigationLink {
            FilterOptionList(title: title, allTitle: allTitle, values: values, selection: $selection)
        } label: {
            HStack(spacing: Theme.Spacing.sm) {
                Text(LocalizedStringKey(title))
                    .foregroundStyle(colors.text)
                Spacer(minLength: Theme.Spacing.xs)
                FilterOptionLabel(value: selection, allTitle: allTitle)
                    .foregroundStyle(colors.secondaryForeground)
                    .lineLimit(1)
                if showsChevron {
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(colors.secondaryForeground)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

private struct FilterOptionLabel: View {
    let value: String
    let allTitle: String

    var body: some View {
        if value.isEmpty {
            Text(LocalizedStringKey(allTitle))
        } else if value == SongFilterOptions.noGenre {
            Text("Sin género")
        } else {
            Text(verbatim: value)
        }
    }
}

private struct FilterOptionList: View {
    private static let searchableCount = 12

    let title: String
    let allTitle: String
    let values: [String]
    @Binding var selection: String

    @Environment(\.openfyColors) private var colors
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    private var isSearching: Bool {
        !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        let visible = SongFilterOptions.visible(values, selection: selection, search: search)
        List {
            if !isSearching {
                row("")
            }
            ForEach(visible, id: \.self) { value in
                row(value)
            }
            if isSearching && visible.isEmpty {
                Text("Sin coincidencias")
                    .foregroundStyle(colors.secondaryForeground)
                    .listRowBackground(colors.surface)
            }
        }
        .scrollContentBackground(.hidden)
        .background(OpenfyScreenBackground())
        .navigationTitle(LocalizedStringKey(title))
        .platformTitleMode(.inline)
        .modifier(FilterOptionSearch(text: $search, isEnabled: values.count > Self.searchableCount))
    }

    private func row(_ value: String) -> some View {
        let isSelected = value.isEmpty ? selection.isEmpty
            : !selection.isEmpty && SongFilterOptions.matches(selection, value)
        return Button {
            selection = value
            dismiss()
        } label: {
            HStack(spacing: Theme.Spacing.sm) {
                FilterOptionLabel(value: value, allTitle: allTitle)
                    .openfyFont(.bodyLarge)
                    .foregroundStyle(isSelected ? colors.accentText : colors.text)
                Spacer(minLength: Theme.Spacing.xs)
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(colors.accent)
                        .accessibilityHidden(true)
                }
            }
            .frame(minHeight: Theme.Size.minTouchTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(colors.surface)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct FilterOptionSearch: ViewModifier {
    @Binding var text: String
    let isEnabled: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if isEnabled {
            #if os(macOS)
            content.searchable(text: $text, prompt: "Buscar")
            #else
            content.searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Buscar")
            #endif
        } else {
            content
        }
    }
}
