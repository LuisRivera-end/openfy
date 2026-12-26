import AppIntents
import Foundation

enum MacIntentFailure: String, LocalizedError {
    case empty = "No hay ninguna canción en la cola."
    case unavailable = "No se pudo controlar la reproducción."
    case search = "No se pudo buscar música. Revisa tu conexión."
    case missing = "No encontramos música para esa búsqueda."
    case peer = "Conecta el otro equipo y abre Openfy."
    case multiple = "Indica el nombre de un equipo conectado."
    case changed = "Cambió el equipo seleccionado. Vuelve a intentarlo."

    var errorDescription: String? {
        let language = UserDefaults.standard.string(forKey: "openfy.language") ?? "system"
        return AppearancePreferences.localized(rawValue, locale: AppearancePreferences.locale(language, system: .current))
    }
}

@MainActor
enum MacIntentActions {
    static func perform(_ command: RemoteCommand, mac: MacServices) async throws {
        switch command {
        case .playTracks: break
        default:
            guard mac.intent.state.track != nil else { throw MacIntentFailure.empty }
        }
        if mac.link.target != nil {
            try await send(command, link: mac.link)
        } else {
            mac.intent.perform(command)
        }
    }

    static func send(_ command: RemoteCommand, link: LinkModel) async throws {
        guard await link.send(command) == .accepted else { throw MacIntentFailure.unavailable }
    }

    static func selection(query: String, songs: [YouTubeSong], artists: [YouTubeArtist],
                          albums: [YouTubeAlbum]) throws -> TopSearchResult {
        guard let result = SearchCatalogLogic.selectTopResult(query: query, artists: artists, songs: songs, albums: albums)
        else { throw MacIntentFailure.missing }
        return result
    }

    static func destination(_ name: String?, peers: [LinkPeer]) throws -> LinkPeer {
        let query = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let choices = peers.filter { $0.canControl && (query.isEmpty || $0.name.localizedCaseInsensitiveCompare(query) == .orderedSame) }
        guard let peer = choices.first else { throw MacIntentFailure.peer }
        guard choices.count == 1 else { throw MacIntentFailure.multiple }
        return peer
    }

    static func handoff(_ name: String?, mac: MacServices) async throws {
        let peer = try destination(name, peers: mac.link.peers)
        guard mac.local.state.track != nil else { throw MacIntentFailure.empty }
        do { try await mac.link.play(on: peer) } catch { throw MacIntentFailure.peer }
    }

    static func search(_ text: String, mac: MacServices) async throws {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { throw MacIntentFailure.missing }
        let catalog = mac.services.catalog
        let target = mac.link.selection
        async let songs = try? catalog.searchSongs(query)
        async let artists = try? catalog.searchArtists(query)
        async let albums = try? catalog.searchAlbums(query)
        let (s, a, b) = await (songs, artists, albums)
        guard s != nil || a != nil || b != nil else { throw MacIntentFailure.search }
        let tracks = SearchCatalogLogic.deduplicateSongs(s?.songs ?? [])
        let best = try selection(query: query, songs: tracks, artists: a?.artists ?? [], albums: b?.albums ?? [])
        let result: [YouTubeSong]
        if case let .song(song) = best, let index = tracks.firstIndex(where: { $0.videoId == song.videoId }) {
            result = Array(tracks[index...])
        } else {
            do { result = try await mac.services.search.loadTracksForTopResult(best) }
            catch { throw MacIntentFailure.search }
        }
        try Task.checkCancellation()
        guard target == mac.link.selection else { throw MacIntentFailure.changed }
        guard !result.isEmpty else { throw MacIntentFailure.missing }
        let queue: [Track]
        if mac.link.target != nil {
            do { queue = try result.prefix(LinkLimits.tracks).map { try Track(song: $0).forLink() } }
            catch { throw MacIntentFailure.unavailable }
        } else {
            queue = result.map { Track(song: $0) }
        }
        try await perform(.playTracks(queue, startAt: 0), mac: mac)
    }
}

struct MacPlayIntent: AppIntent {
    static var title: LocalizedStringResource = "Reproducir"
    static var openAppWhenRun: Bool { true }

    @MainActor func perform() async throws -> some IntentResult {
        try await MacIntentActions.perform(.play, mac: .shared)
        return .result()
    }
}

struct MacPauseIntent: AppIntent {
    static var title: LocalizedStringResource = "Pausar"
    static var openAppWhenRun: Bool { true }

    @MainActor func perform() async throws -> some IntentResult {
        try await MacIntentActions.perform(.pause, mac: .shared)
        return .result()
    }
}

struct MacNextIntent: AppIntent {
    static var title: LocalizedStringResource = "Siguiente canción"
    static var openAppWhenRun: Bool { true }

    @MainActor func perform() async throws -> some IntentResult {
        try await MacIntentActions.perform(.next, mac: .shared)
        return .result()
    }
}

struct MacPreviousIntent: AppIntent {
    static var title: LocalizedStringResource = "Canción anterior"
    static var openAppWhenRun: Bool { true }

    @MainActor func perform() async throws -> some IntentResult {
        try await MacIntentActions.perform(.previous, mac: .shared)
        return .result()
    }
}

struct MacSearchIntent: AppIntent {
    static var title: LocalizedStringResource = "Buscar y reproducir"
    static var openAppWhenRun: Bool { true }
    @Parameter(title: "Búsqueda") var query: String

    @MainActor func perform() async throws -> some IntentResult {
        try await MacIntentActions.search(query, mac: .shared)
        return .result()
    }
}

struct MacContinueIntent: AppIntent {
    static var title: LocalizedStringResource = "Continuar en otro equipo"
    static var openAppWhenRun: Bool { true }
    @Parameter(title: "Equipo") var device: String?

    @MainActor func perform() async throws -> some IntentResult {
        try await MacIntentActions.handoff(device, mac: .shared)
        return .result()
    }
}
