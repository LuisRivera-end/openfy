import Foundation

/// Message shown for any catalog failure; provider messages are already Spanish.
func catalogMessage(_ error: Error) -> String {
    if let provider = error as? ProviderError, let message = provider.errorDescription { return message }
    if error is URLError { return "No hay conexión con YouTube Music. Revisa tu red y reintenta." }
    return "No se pudo consultar YouTube Music. Vuelve a intentarlo."
}

/// Search screen state: one query, three result kinds, cursor pagination per kind.
@MainActor
final class SearchModel: ObservableObject {
    enum Kind: String, CaseIterable, Identifiable {
        case songs, artists, albums
        var id: String { rawValue }
        var title: String {
            switch self {
            case .songs: "Canciones"
            case .artists: "Artistas"
            case .albums: "Álbumes"
            }
        }
    }

    @Published var query = ""
    /// Changing the kind loads that kind for the submitted query if it was not loaded yet.
    @Published var kind: Kind = .songs {
        didSet { if kind != oldValue { loadKindIfNeeded() } }
    }
    @Published private(set) var submittedQuery = ""
    @Published private(set) var songs: [YouTubeSong] = []
    @Published private(set) var artists: [YouTubeArtist] = []
    @Published private(set) var albums: [YouTubeAlbum] = []
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?

    private let catalog: Catalog
    private var cursors: [Kind: String] = [:]
    private var loaded: Set<Kind> = []
    private var task: Task<Void, Never>?

    init(catalog: Catalog) {
        self.catalog = catalog
    }

    var isEmptyResult: Bool {
        guard loaded.contains(kind), !isLoading, errorMessage == nil else { return false }
        switch kind {
        case .songs: return songs.isEmpty
        case .artists: return artists.isEmpty
        case .albums: return albums.isEmpty
        }
    }

    var canLoadMore: Bool { cursors[kind] != nil && !isLoading }

    /// Starts a new search for `query` (trimmed); clears every kind.
    func submit() {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        task?.cancel()
        submittedQuery = trimmed
        songs = []
        artists = []
        albums = []
        cursors = [:]
        loaded = []
        load(kind, append: false)
    }

    func loadMore() {
        guard canLoadMore else { return }
        load(kind, append: true)
    }

    func retry() {
        load(kind, append: loaded.contains(kind))
    }

    private func loadKindIfNeeded() {
        guard !submittedQuery.isEmpty, !loaded.contains(kind) else { return }
        task?.cancel()
        load(kind, append: false)
    }

    private func load(_ kind: Kind, append: Bool) {
        let query = submittedQuery
        guard !query.isEmpty else { return }
        let cursor = append ? cursors[kind] : nil
        isLoading = true
        errorMessage = nil
        task = Task { [catalog] in
            do {
                switch kind {
                case .songs:
                    let page = try await catalog.searchSongs(query, cursor: cursor)
                    try Task.checkCancellation()
                    songs = append ? songs + page.songs.filter { song in !songs.contains { $0.videoId == song.videoId } } : page.songs
                    cursors[kind] = page.nextCursor
                case .artists:
                    let page = try await catalog.searchArtists(query, cursor: cursor)
                    try Task.checkCancellation()
                    artists = append ? artists + page.artists.filter { artist in !artists.contains { $0.id == artist.id } } : page.artists
                    cursors[kind] = page.nextCursor
                case .albums:
                    let page = try await catalog.searchAlbums(query, cursor: cursor)
                    try Task.checkCancellation()
                    albums = append ? albums + page.albums.filter { album in !albums.contains { $0.id == album.id } } : page.albums
                    cursors[kind] = page.nextCursor
                }
                loaded.insert(kind)
                isLoading = false
            } catch is CancellationError {
                // A newer search replaced this one.
            } catch {
                guard !Task.isCancelled else { return }
                errorMessage = catalogMessage(error)
                isLoading = false
            }
        }
    }
}

/// Album or artist page: header plus the songs that can be queued.
@MainActor
final class DetailModel: ObservableObject {
    enum Target: Hashable {
        case album(id: String, title: String)
        case artist(id: String, name: String)
    }

    let target: Target
    @Published private(set) var title: String
    @Published private(set) var subtitle = ""
    @Published private(set) var artwork: String?
    @Published private(set) var songs: [YouTubeSong] = []
    /// Artist pages only: albums and singles.
    @Published private(set) var albums: [YouTubeAlbum] = []
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?

    private let catalog: Catalog

    init(target: Target, catalog: Catalog) {
        self.target = target
        self.catalog = catalog
        switch target {
        case let .album(_, title): self.title = title
        case let .artist(_, name): self.title = name
        }
    }

    func load() async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            switch target {
            case let .album(id, _):
                let album = try await catalog.album(id)
                title = album.title
                subtitle = [album.artists.map(\.name).joined(separator: ", "), album.year.map(String.init)].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
                artwork = album.artwork
                // Album tracks inherit the album cover when the provider omits it.
                songs = album.songs.map { song in
                    song.artwork == nil
                        ? YouTubeSong(videoId: song.videoId, title: song.title, artists: song.artists, album: song.album ?? album.title,
                                      artwork: album.artwork, duration: song.duration, artistRefs: song.artistRefs, albumId: song.albumId ?? album.id,
                                      videoType: song.videoType)
                        : song
                }
            case let .artist(id, _):
                let artist = try await catalog.artist(id)
                title = artist.name
                subtitle = "Artista"
                artwork = artist.artwork
                songs = artist.topSongs
                albums = artist.albums + artist.singles
            }
        } catch {
            errorMessage = catalogMessage(error)
        }
    }
}
