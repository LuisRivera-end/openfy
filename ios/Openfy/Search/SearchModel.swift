import Combine
import Foundation

/// Returns true when the error represents an offline or network connectivity failure.
func isNetworkCatalogError(_ error: Error) -> Bool {
    if error is URLError { return true }
    if case ProviderError.timeout = error { return true }
    if case let ProviderError.provider(code, message, _, _, _) = error {
        let normalizedCode = (code ?? "").lowercased()
        let normalizedMessage = message.lowercased()
        if normalizedCode.contains("network") || normalizedCode.contains("offline") {
            return true
        }
        if normalizedMessage.contains("offline")
            || normalizedMessage.contains("internet")
            || normalizedMessage.contains("sin conexión")
            || normalizedMessage.contains("no hay conexión")
            || normalizedMessage.contains("network")
            || normalizedMessage.contains("could not connect")
            || normalizedMessage.contains("failed to fetch")
            || normalizedMessage.contains("timed out")
        {
            return true
        }
    }
    return false
}

func isExpiredCursorError(_ error: Error) -> Bool {
    guard case let ProviderError.provider(code, message, _, _, _) = error else { return false }
    return code == "SEARCH_EXPIRED" || message.localizedCaseInsensitiveContains("caduc")
}

/// Message shown for any catalog failure. The provider's own text is never shown.
func catalogMessage(_ error: Error, locale: Locale = Alerts.locale) -> String {
    let reason = Alerts.classify(Alerts.failure(error))
    DiagnosticsLog.warn("Catalog", "\(reason.rawValue): \(error)")
    // The bundle reports some connection failures only through its code or message.
    if reason == .unknown, isNetworkCatalogError(error) { return Alerts.text(.offline, locale: locale) }
    return Alerts.text(reason, locale: locale)
}

/// Top result highlight selected for the "Todo" search tab ("Resultado más relevante").
enum TopSearchResult: Equatable, Sendable {
    case artist(YouTubeArtist)
    case song(YouTubeSong)
    case album(YouTubeAlbum)

    var title: String {
        switch self {
        case let .artist(artist): artist.name
        case let .song(song): song.title
        case let .album(album): album.title
        }
    }

    var subtitle: String {
        switch self {
        case .artist:
            return "Artista"
        case let .song(song):
            let artistLine = song.artists.joined(separator: ", ")
            return artistLine.isEmpty ? "Canción" : "Canción · \(artistLine)"
        case let .album(album):
            let artistLine = album.artistLine
            return artistLine.isEmpty ? "Álbum" : "Álbum · \(artistLine)"
        }
    }

    var artwork: String? {
        switch self {
        case let .artist(artist): artist.artwork
        case let .song(song): song.artwork
        case let .album(album): album.artwork
        }
    }

    var isCircularArtwork: Bool {
        if case .artist = self { return true }
        return false
    }
}

/// Pure catalog search rules shared by SearchModel, DetailModel, and unit tests.
enum SearchCatalogLogic {
    /// Normalizes text for accent- and case-insensitive comparison using Spanish locale rules.
    static func normalize(_ text: String) -> String {
        text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "es"))
    }

    /// Removes duplicate songs by `videoId`, preserving first occurrence order.
    static func deduplicateSongs(_ songs: [YouTubeSong]) -> [YouTubeSong] {
        var seen = Set<String>()
        return songs.filter { seen.insert($0.videoId).inserted }
    }

    /// Removes duplicate artists by `id`, preserving first occurrence order.
    static func deduplicateArtists(_ artists: [YouTubeArtist]) -> [YouTubeArtist] {
        var seen = Set<String>()
        return artists.filter { seen.insert($0.id).inserted }
    }

    /// Removes duplicate albums by `id`, preserving first occurrence order.
    static func deduplicateAlbums(_ albums: [YouTubeAlbum]) -> [YouTubeAlbum] {
        var seen = Set<String>()
        return albums.filter { seen.insert($0.id).inserted }
    }

    /// Selects "Resultado más relevante" using Android's exact rule:
    /// 1. Exact accent/case-insensitive match with priority: artist > song > album.
    /// 2. Otherwise, first available result with priority: song > artist > album.
    static func selectTopResult(
        query: String,
        artists: [YouTubeArtist],
        songs: [YouTubeSong],
        albums: [YouTubeAlbum]
    ) -> TopSearchResult? {
        let target = normalize(query)
        if !target.isEmpty {
            if let exactArtist = artists.first(where: { normalize($0.name) == target }) {
                return .artist(exactArtist)
            }
            if let exactSong = songs.first(where: { normalize($0.title) == target }) {
                return .song(exactSong)
            }
            if let exactAlbum = albums.first(where: { normalize($0.title) == target }) {
                return .album(exactAlbum)
            }
        }
        if let firstSong = songs.first {
            return .song(firstSong)
        }
        if let firstArtist = artists.first {
            return .artist(firstArtist)
        }
        if let firstAlbum = albums.first {
            return .album(firstAlbum)
        }
        return nil
    }

    /// Disambiguates album metadata when multiple albums share similar titles or long names.
    static func albumSubtitle(_ album: YouTubeAlbum) -> String {
        let parts = [album.artistLine, album.year.map(String.init)]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? "Álbum" : parts.joined(separator: " · ")
    }

    /// Secondary disambiguating label for a song when duplicate titles appear in a list.
    static func disambiguatedSongSubtitle(_ song: YouTubeSong, duplicateTitles: Set<String>) -> String {
        let artistLine = song.artists.joined(separator: ", ")
        let normalizedTitle = normalize(song.title)
        if duplicateTitles.contains(normalizedTitle), let album = song.album, !album.isEmpty {
            return artistLine.isEmpty ? album : "\(artistLine) · \(album)"
        }
        return artistLine
    }
}

/// Search screen state: live debounced search, suggestions, recent history, "Todo" overview,
/// and cursor-paginated category tabs.
@MainActor
final class SearchModel: ObservableObject {
    enum Kind: String, CaseIterable, Identifiable {
        case all, songs, artists, albums

        var id: String { rawValue }

        var title: String {
            switch self {
            case .all: "Todo"
            case .songs: "Canciones"
            case .artists: "Artistas"
            case .albums: "Álbumes"
            }
        }
    }

    enum SectionState: Equatable {
        case idle
        case loading
        case loaded
        case failed(String, isOffline: Bool)

        var isLoading: Bool {
            if case .loading = self { return true }
            return false
        }

        var isLoaded: Bool {
            if case .loaded = self { return true }
            return false
        }

        var isFailed: Bool {
            if case .failed = self { return true }
            return false
        }

        var isOfflineError: Bool {
            if case let .failed(_, isOffline) = self { return isOffline }
            return false
        }

        var errorMessage: String? {
            if case let .failed(message, _) = self { return message }
            return nil
        }
    }

    static let minimumQueryLength = 2
    static let debounceNanoseconds: UInt64 = 300_000_000

    @Published var query = "" {
        didSet {
            if query != oldValue {
                handleQueryChange()
            }
        }
    }

    /// Changing the category loads that category for the active query if it was not loaded yet.
    @Published var kind: Kind = .all {
        didSet {
            if kind != oldValue {
                loadKindIfNeeded()
            }
        }
    }

    @Published private(set) var submittedQuery = ""
    // Publish a whole query at once so the top result never ranks mixed or partial pages.
    private struct Results {
        let query: String
        var songs: [YouTubeSong] = []
        var artists: [YouTubeArtist] = []
        var albums: [YouTubeAlbum] = []
    }

    @Published private var displayed = Results(query: "")
    private var incoming = Results(query: "")
    var songs: [YouTubeSong] { displayed.songs }
    var artists: [YouTubeArtist] { displayed.artists }
    var albums: [YouTubeAlbum] { displayed.albums }

    @Published private(set) var songsState: SectionState = .idle
    @Published private(set) var artistsState: SectionState = .idle
    @Published private(set) var albumsState: SectionState = .idle

    @Published private(set) var isLoadingMore = false
    @Published private(set) var paginationError: String?

    @Published private(set) var suggestions: [String] = []
    @Published private(set) var isLoadingSuggestions = false

    let recentSearches: RecentSearchesStore

    private let catalog: Catalog

    func matchRecognition(_ track: RecognizedTrack) async throws -> SpotifyMatchResponse {
        var values: [String: Any] = ["title": track.title, "artists": [track.artist]]
        values["album"] = track.album
        values["isrc"] = track.isrc
        values["durationMs"] = track.durationMs
        return try await catalog.runtime.call("recognizeMatch", params: values, as: SpotifyMatchResponse.self)
    }
    private var cursors: [Kind: String] = [:]
    private var cursorExpired = false
    private var loaded: Set<Kind> = []
    private var debounceTask: Task<Void, Never>?
    private var suggestionsTask: Task<Void, Never>?
    private var songsTask: Task<Void, Never>?
    private var artistsTask: Task<Void, Never>?
    private var albumsTask: Task<Void, Never>?
    private var recentCancellable: AnyCancellable?
    private var suppressNextQueryChange = false

    init(catalog: Catalog, recentSearches: RecentSearchesStore? = nil) {
        self.catalog = catalog
        let store = recentSearches ?? RecentSearchesStore()
        self.recentSearches = store
        self.recentCancellable = store.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
    }

    var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Suggestions filtered to exclude an exact match with the current text.
    var visibleSuggestions: [String] {
        SearchSuggestions.visible(query: query, suggestions: suggestions)
    }

    /// Top result for the "Todo" view ("Resultado más relevante").
    var topResult: TopSearchResult? {
        SearchCatalogLogic.selectTopResult(
            query: displayed.query,
            artists: artists,
            songs: songs,
            albums: albums
        )
    }

    /// True while any section is loading in the "Todo" overview.
    var isAnySectionLoading: Bool {
        songsState.isLoading || artistsState.isLoading || albumsState.isLoading
    }

    /// A single-section retry keeps the other sections, including empty ones, in place.
    @Published private(set) var isRefreshingPreview = false

    func previewState(_ state: SectionState) -> SectionState {
        isAnySectionLoading && !isRefreshingPreview ? .loaded : state
    }

    /// True when all three sections have loaded in "Todo" with zero matches.
    var allSectionsEmpty: Bool {
        songsState.isLoaded
            && artistsState.isLoaded
            && albumsState.isLoaded
            && songs.isEmpty
            && artists.isEmpty
            && albums.isEmpty
    }

    /// True when all three sections failed in "Todo" (e.g. offline or network outage).
    var allSectionsFailed: Bool {
        songsState.isFailed && artistsState.isFailed && albumsState.isFailed
    }

    /// True when all three sections failed due to a network or offline error.
    var allSectionsOffline: Bool {
        allSectionsFailed && (songsState.isOfflineError || artistsState.isOfflineError || albumsState.isOfflineError)
    }

    /// Unified error message when every section in "Todo" failed.
    var allSectionsErrorMessage: String? {
        guard allSectionsFailed else { return nil }
        return songsState.errorMessage ?? artistsState.errorMessage ?? albumsState.errorMessage
    }

    var isLoading: Bool {
        switch kind {
        case .all: return isAnySectionLoading
        case .songs: return songsState.isLoading || isLoadingMore
        case .artists: return artistsState.isLoading || isLoadingMore
        case .albums: return albumsState.isLoading || isLoadingMore
        }
    }

    var errorMessage: String? {
        switch kind {
        case .all: return nil
        case .songs: return songsState.errorMessage ?? paginationError
        case .artists: return artistsState.errorMessage ?? paginationError
        case .albums: return albumsState.errorMessage ?? paginationError
        }
    }

    var isEmptyResult: Bool {
        switch kind {
        case .all:
            return allSectionsEmpty
        case .songs:
            return loaded.contains(.songs) && !songsState.isLoading && songsState.errorMessage == nil && songs.isEmpty
        case .artists:
            return loaded.contains(.artists) && !artistsState.isLoading && artistsState.errorMessage == nil && artists.isEmpty
        case .albums:
            return loaded.contains(.albums) && !albumsState.isLoading && albumsState.errorMessage == nil && albums.isEmpty
        }
    }

    var canLoadMore: Bool {
        guard kind != .all else { return false }
        return trimmedQuery == submittedQuery && cursors[kind] != nil && !isLoading && !isAnySectionLoading
    }

    var hasReachedEnd: Bool {
        guard kind != .all else { return false }
        return loaded.contains(kind) && cursors[kind] == nil && !isLoading && errorMessage == nil
    }

    /// Explicitly submits the current query (keyboard Search button), records history, and searches now.
    func submit() {
        let trimmed = trimmedQuery
        guard !trimmed.isEmpty else { return }
        debounceTask?.cancel()
        suggestionsTask?.cancel()
        isLoadingSuggestions = false
        suggestions = []
        recentSearches.record(trimmed)
        executeSearch(for: trimmed)
    }

    /// Applies a tapped suggestion or recent search term, records history, and launches search immediately.
    func applyTerm(_ term: String) {
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        debounceTask?.cancel()
        suggestionsTask?.cancel()
        isLoadingSuggestions = false
        suggestions = []
        if query != trimmed {
            suppressNextQueryChange = true
            query = trimmed
        }
        recentSearches.record(trimmed)
        executeSearch(for: trimmed)
    }

    /// Puts a suggestion in the field to keep typing. It behaves like typed text: no submit, no history.
    func editTerm(_ term: String) {
        query = String(term.prefix(200))
    }

    /// Records the active submitted query in recent searches when the user opens a result.
    func recordCurrentSearchIfNeeded() {
        guard !displayed.query.isEmpty else { return }
        recentSearches.record(displayed.query)
    }

    func loadMore() {
        guard canLoadMore else { return }
        loadSection(kind, append: true)
    }

    func retry() {
        if kind == .all {
            if case .failed = songsState { loadSection(.songs, append: false) }
            if case .failed = artistsState { loadSection(.artists, append: false) }
            if case .failed = albumsState { loadSection(.albums, append: false) }
            return
        }
        // An expired continuation cannot be resumed: refresh the search instead of repeating the error.
        loadSection(kind, append: loaded.contains(kind) && !cursorExpired)
    }

    func retrySection(_ section: Kind) {
        guard section != .all, !submittedQuery.isEmpty, submittedQuery == trimmedQuery,
              !isAnySectionLoading else { return }
        isRefreshingPreview = true
        loadSection(section, append: false)
    }

    /// Switches to a specific category tab (used by "Ver todas" / "Ver todos").
    func openCategory(_ target: Kind) {
        kind = target
    }

    /// Resolves playable songs when the user taps Play on the "Resultado más relevante" card.
    /// For artists, plays their popular songs; for albums, plays the album tracks.
    /// Never falls back to unrelated general search songs if loading fails or returns empty.
    func loadTracksForTopResult(_ result: TopSearchResult) async throws -> [YouTubeSong] {
        switch result {
        case let .song(song):
            if let index = songs.firstIndex(where: { $0.videoId == song.videoId }) {
                return Array(songs[index...])
            }
            return [song]
        case let .artist(artist):
            let profile = try await catalog.artist(artist.id)
            return SearchCatalogLogic.deduplicateSongs(profile.topSongs)
        case let .album(album):
            let detail = try await catalog.album(album.id)
            return SearchCatalogLogic.deduplicateSongs(detail.songs.map { song in
                YouTubeSong(
                    videoId: song.videoId,
                    title: song.title,
                    artists: song.artists,
                    album: song.album ?? detail.title,
                    artwork: song.artwork ?? detail.artwork,
                    duration: song.duration,
                    artistRefs: song.artistRefs ?? (detail.artists.isEmpty ? nil : detail.artists),
                    albumId: song.albumId ?? detail.id,
                    videoType: song.videoType,
                    trackNumber: song.trackNumber
                )
            })
        }
    }

    // MARK: - Private search pipeline

    private func handleQueryChange() {
        if suppressNextQueryChange {
            suppressNextQueryChange = false
            return
        }

        let trimmed = trimmedQuery
        debounceTask?.cancel()
        suggestionsTask?.cancel()

        suggestions = []
        isLoadingSuggestions = false
        if trimmed.count < Self.minimumQueryLength {
            resetResults()
            return
        }
        if trimmed != submittedQuery {
            cancelResultTasks()
            isLoadingMore = false
        }

        debounceTask = Task { [weak self] in
            do {
                try await Task.sleep(nanoseconds: Self.debounceNanoseconds)
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            self.fetchSuggestions(for: trimmed)
            self.executeSearch(for: trimmed)
        }
    }

    private func fetchSuggestions(for term: String) {
        suggestionsTask?.cancel()
        #if os(macOS)
        if ScreenshotFixtures.active, ProcessInfo.processInfo.arguments.contains("-openfyTour") {
            suggestions = ["marea serena", "marea alta en vivo", "marea del norte"]
            return
        }
        #endif
        isLoadingSuggestions = true
        suggestionsTask = Task { [catalog] in
            do {
                let results = try await catalog.searchSuggestions(term)
                guard !Task.isCancelled else { return }
                self.suggestions = results
                self.isLoadingSuggestions = false
            } catch {
                guard !Task.isCancelled else { return }
                self.isLoadingSuggestions = false
            }
        }
    }

    private func executeSearch(for term: String) {
        if submittedQuery == term && !isAnySectionLoading && hasLoadedRequiredSections(for: kind) {
            return
        }
        cancelResultTasks()
        submittedQuery = term
        incoming = Results(query: term)
        cursors = [:]
        loaded = []
        songsState = .idle
        artistsState = .idle
        albumsState = .idle
        isLoadingMore = false
        paginationError = nil

        switch kind {
        case .all:
            loadSection(.songs, append: false)
            loadSection(.artists, append: false)
            loadSection(.albums, append: false)
        case .songs, .artists, .albums:
            loadSection(kind, append: false)
        }
    }

    private func hasLoadedRequiredSections(for target: Kind) -> Bool {
        switch target {
        case .all:
            return loaded.contains(.songs) && loaded.contains(.artists) && loaded.contains(.albums)
        case .songs, .artists, .albums:
            return loaded.contains(target)
        }
    }

    private func loadKindIfNeeded() {
        guard !submittedQuery.isEmpty, submittedQuery == trimmedQuery else { return }
        switch kind {
        case .all:
            if !loaded.contains(.songs) && !songsState.isLoading { loadSection(.songs, append: false) }
            if !loaded.contains(.artists) && !artistsState.isLoading { loadSection(.artists, append: false) }
            if !loaded.contains(.albums) && !albumsState.isLoading { loadSection(.albums, append: false) }
        case .songs:
            if !loaded.contains(.songs) && !songsState.isLoading { loadSection(.songs, append: false) }
        case .artists:
            if !loaded.contains(.artists) && !artistsState.isLoading { loadSection(.artists, append: false) }
        case .albums:
            if !loaded.contains(.albums) && !albumsState.isLoading { loadSection(.albums, append: false) }
        }
    }

    private func loadSection(_ section: Kind, append: Bool) {
        guard section != .all else { return }
        let activeQuery = submittedQuery
        guard !activeQuery.isEmpty, activeQuery == trimmedQuery else { return }
        let cursor = append ? cursors[section] : nil

        cursorExpired = false
        paginationError = nil
        if append {
            isLoadingMore = true
        } else {
            setState(.loading, for: section)
        }

        let task = Task { [catalog] in
            defer {
                if !Task.isCancelled, self.submittedQuery == activeQuery, !self.isAnySectionLoading {
                    self.displayed = self.incoming
                    self.isRefreshingPreview = false
                }
            }
            do {
                switch section {
                case .songs:
                    let page = try await catalog.searchSongs(activeQuery, cursor: cursor)
                    try Task.checkCancellation()
                    guard self.submittedQuery == activeQuery else { return }
                    let merged = append ? self.songs + page.songs : page.songs
                    self.incoming.songs = SearchCatalogLogic.deduplicateSongs(merged)
                    self.cursors[.songs] = page.nextCursor
                    self.loaded.insert(.songs)
                    self.songsState = .loaded
                case .artists:
                    let page = try await catalog.searchArtists(activeQuery, cursor: cursor)
                    try Task.checkCancellation()
                    guard self.submittedQuery == activeQuery else { return }
                    let merged = append ? self.artists + page.artists : page.artists
                    self.incoming.artists = SearchCatalogLogic.deduplicateArtists(merged)
                    self.cursors[.artists] = page.nextCursor
                    self.loaded.insert(.artists)
                    self.artistsState = .loaded
                case .albums:
                    let page = try await catalog.searchAlbums(activeQuery, cursor: cursor)
                    try Task.checkCancellation()
                    guard self.submittedQuery == activeQuery else { return }
                    let merged = append ? self.albums + page.albums : page.albums
                    self.incoming.albums = SearchCatalogLogic.deduplicateAlbums(merged)
                    self.cursors[.albums] = page.nextCursor
                    self.loaded.insert(.albums)
                    self.albumsState = .loaded
                case .all:
                    break
                }
                if append {
                    self.isLoadingMore = false
                }
            } catch {
                guard !Task.isCancelled, self.submittedQuery == activeQuery else { return }
                let message = catalogMessage(error)
                let isOffline = isNetworkCatalogError(error)
                if append {
                    self.cursorExpired = isExpiredCursorError(error)
                    self.paginationError = message
                    self.isLoadingMore = false
                } else {
                    self.setState(.failed(message, isOffline: isOffline), for: section)
                }
            }
        }

        switch section {
        case .songs:
            songsTask?.cancel()
            songsTask = task
        case .artists:
            artistsTask?.cancel()
            artistsTask = task
        case .albums:
            albumsTask?.cancel()
            albumsTask = task
        case .all:
            break
        }
    }

    private func setState(_ state: SectionState, for section: Kind) {
        switch section {
        case .songs: songsState = state
        case .artists: artistsState = state
        case .albums: albumsState = state
        case .all: break
        }
    }

    private func cancelResultTasks() {
        isRefreshingPreview = false
        songsTask?.cancel()
        artistsTask?.cancel()
        albumsTask?.cancel()
        songsTask = nil
        artistsTask = nil
        albumsTask = nil
    }

    private func resetResults() {
        cancelResultTasks()
        submittedQuery = ""
        incoming = Results(query: "")
        displayed = incoming
        cursors = [:]
        loaded = []
        songsState = .idle
        artistsState = .idle
        albumsState = .idle
        isLoadingMore = false
        paginationError = nil
    }
}
