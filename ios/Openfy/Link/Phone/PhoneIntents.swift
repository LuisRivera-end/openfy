import AppIntents
import Foundation

extension PhoneLinkDriver {
    func makeIntent(link: LinkModel) -> PlaybackIntent {
        let intent = PlaybackIntent(link: link, localState: { [local] in local.state },
                                    localPosition: { [local] in local.position },
                                    localAction: { [weak self] in self?.performLocal($0) })
        PhoneIntents.bind(self, link: link)
        return intent
    }
}

/// Only app actions follow the selected device. MPRemoteCommandCenter and CarPlay retain their local player.
@MainActor
enum PhoneIntents {
    private static weak var driver: PhoneLinkDriver?
    private static weak var model: LinkModel?

    static func bind(_ owner: PhoneLinkDriver, link: LinkModel) {
        driver = owner
        model = link
    }

    static func unbind(_ owner: PhoneLinkDriver) {
        if driver === owner {
            driver = nil
            model = nil
        }
    }

    enum Failure: Error, LocalizedError {
        case inactive, missing, choose, failed, empty, control, search, noResults, changed
        var errorDescription: String? {
            switch self {
            case .empty: return String(localized: "No hay ninguna canción en la cola.")
            case .control: return String(localized: "No se pudo controlar la reproducción.")
            case .search: return String(localized: "No se pudo buscar música. Revisa tu conexión.")
            case .noResults: return String(localized: "No encontramos música para esa búsqueda.")
            case .changed: return String(localized: "Cambió el equipo seleccionado. Vuelve a intentarlo.")
            case .inactive: return String(localized: "Abre Openfy y vuelve a intentarlo.")
            case .missing: return String(localized: "No hay una Mac disponible.")
            case .choose: return String(localized: "Elige una Mac en Openfy.")
            case .failed: return String(localized: "No se pudo continuar en tu Mac.")
            }
        }
    }

    static func destination(_ link: LinkModel) throws -> LinkPeer {
        if let selected = link.target {
            guard selected.system == .mac, selected.canControl else { throw Failure.missing }
            return selected
        }
        let available = link.peers.filter { $0.system == .mac && $0.canControl }
        guard let first = available.first else { throw Failure.missing }
        guard available.count == 1 else { throw Failure.choose }
        return first
    }

    private static func context() async throws -> (PhoneLinkDriver, LinkModel) {
        for _ in 0..<30 {
            if let driver, let model { return (driver, model) }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw Failure.inactive
    }

    static func control(_ command: RemoteCommand) async throws {
        let (owner, link) = try await context()
        let hasTrack = link.target == nil ? owner.local.state.track != nil : link.remote?.track != nil
        guard hasTrack else { throw Failure.empty }
        try await perform(command, owner: owner, link: link)
    }

    private static func perform(_ command: RemoteCommand, owner: PhoneLinkDriver, link: LinkModel) async throws {
        let result: CommandResult
        if link.target == nil { result = owner.local.perform(command) }
        else { result = await link.send(command) }
        guard result == .accepted else { throw Failure.control }
    }

    static func selection(query: String, songs: [YouTubeSong], artists: [YouTubeArtist],
                          albums: [YouTubeAlbum]) throws -> TopSearchResult {
        guard let best = SearchCatalogLogic.selectTopResult(query: query, artists: artists, songs: songs, albums: albums)
        else { throw Failure.noResults }
        return best
    }

    static func search(_ text: String) async throws {
        let (owner, link) = try await context()
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { throw Failure.noResults }
        let target = link.selection
        let catalog = owner.services.catalog
        async let songs = try? catalog.searchSongs(query)
        async let artists = try? catalog.searchArtists(query)
        async let albums = try? catalog.searchAlbums(query)
        let (s, a, b) = await (songs, artists, albums)
        guard s != nil || a != nil || b != nil else { throw Failure.search }
        let matches = SearchCatalogLogic.deduplicateSongs(s?.songs ?? [])
        let best = try selection(query: query, songs: matches, artists: a?.artists ?? [], albums: b?.albums ?? [])
        let result: [YouTubeSong]
        if case .song(let song) = best, let index = matches.firstIndex(where: { $0.videoId == song.videoId }) {
            result = Array(matches[index...])
        } else {
            do { result = try await owner.services.search.loadTracksForTopResult(best) }
            catch { throw Failure.search }
        }
        try Task.checkCancellation()
        guard driver === owner, target == link.selection else { throw Failure.changed }
        guard !result.isEmpty else { throw Failure.noResults }
        let tracks = result.prefix(link.target == nil ? result.count : LinkLimits.tracks).map { Track(song: $0) }
        try await perform(.playTracks(tracks, startAt: 0), owner: owner, link: link)
    }

    static func continueOnMac() async throws {
        let (owner, link) = try await context()
        for _ in 0..<50 {
            if link.peers.contains(where: { $0.system == .mac && $0.canControl }) { break }
            try await Task.sleep(for: .milliseconds(100))
            guard driver === owner else { throw Failure.inactive }
        }
        guard owner.local.state.track != nil else { throw Failure.empty }
        let mac = try destination(link)
        do { try await link.play(on: mac) } catch { throw Failure.failed }
    }
}

struct PhonePlayIntent: AppIntent {
    static var title: LocalizedStringResource = "Reproducir"
    static var openAppWhenRun: Bool { true }

    @MainActor
    func perform() async throws -> some IntentResult {
        try await PhoneIntents.control(.play)
        return .result()
    }
}

struct PhonePauseIntent: AppIntent {
    static var title: LocalizedStringResource = "Pausar"
    static var openAppWhenRun: Bool { true }

    @MainActor
    func perform() async throws -> some IntentResult {
        try await PhoneIntents.control(.pause)
        return .result()
    }
}

struct PhoneNextIntent: AppIntent {
    static var title: LocalizedStringResource = "Siguiente canción"
    static var openAppWhenRun: Bool { true }

    @MainActor
    func perform() async throws -> some IntentResult {
        try await PhoneIntents.control(.next)
        return .result()
    }
}

struct PhonePreviousIntent: AppIntent {
    static var title: LocalizedStringResource = "Canción anterior"
    static var openAppWhenRun: Bool { true }

    @MainActor
    func perform() async throws -> some IntentResult {
        try await PhoneIntents.control(.previous)
        return .result()
    }
}

struct PhoneSearchIntent: AppIntent {
    static var title: LocalizedStringResource = "Buscar y reproducir"
    static var openAppWhenRun: Bool { true }
    @Parameter(title: "Búsqueda") var query: String

    @MainActor
    func perform() async throws -> some IntentResult {
        try await PhoneIntents.search(query)
        return .result()
    }
}

struct PhoneContinueOnMacIntent: AppIntent {
    static var title: LocalizedStringResource = "Continuar en mi Mac"
    static var openAppWhenRun: Bool { true }

    @MainActor
    func perform() async throws -> some IntentResult {
        try await PhoneIntents.continueOnMac()
        return .result()
    }
}
