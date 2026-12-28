import Foundation
import GRDB
#if os(macOS)
import AVFoundation
#endif
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Isolated data for simulator screenshots; never enabled in a normal launch.
@MainActor
final class ScreenshotFixtures {
    static let wideArtistId = "screenshot-wide-artist"
    static let wideArtistName = "Los Internacionales Caminantes del Pacífico Norte y Orquesta Sinfónica"
    static let wideBannerURL = "https://openfy-fixture.invalid/artist-wide-banner.png"
    static let wideAvatarURL = "https://openfy-fixture.invalid/artist-avatar.png"
    static let wideAlbumCoverURL = "https://openfy-fixture.invalid/artist-album.png"
    private static let albumId = "fixture-album-1"
    private static let albumTitle = "Horizontes del Norte"

    private static var cachedFixtureCatalog: Catalog?

    static var active: Bool {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "-openfyScreenshots"), index + 1 < args.count else { return false }
        return args[index + 1] == "YES"
    }

    #if os(macOS)
    /// Value that follows a launch argument, or nil.
    static func argument(_ key: String) -> String? {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: key), index + 1 < args.count else { return nil }
        return args[index + 1]
    }

    /// `-openfyLibrarySize`: a generated library of local songs instead of the curated screenshot one.
    static var librarySize: Int? {
        guard active, let size = argument("-openfyLibrarySize").flatMap(Int.init), (0...20_000).contains(size)
        else { return nil }
        return size
    }

    /// `-openfyTrackSeconds`: length of the generated tones. Short tracks drive the accelerated session.
    static var trackSeconds: Int {
        min(300, max(3, argument("-openfyTrackSeconds").flatMap(Int.init) ?? 30))
    }
    #endif

    static let mixScene: (layout: MixScene.Arrangement, progress: Double)? = {
        let args = ProcessInfo.processInfo.arguments
        guard active, let i = args.firstIndex(of: "-openfyMixScene"), i + 1 < args.count else { return nil }
        let parts = args[i + 1].split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let layout = MixScene.Arrangement(rawValue: String(parts[0])),
              let progress = Double(parts[1]), (0...1).contains(progress) else { return nil }
        return (layout, progress)
    }()

    static var detailTarget: DetailModel.Target? {
        guard active else { return nil }
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-openfyScreenshotAlbum") {
            return .album(id: albumId, title: albumTitle)
        }
        guard arguments.contains("-openfyScreenshotArtist") else { return nil }
        return .artist(id: wideArtistId, name: wideArtistName)
    }

    /// Use the real detail model and provider bridge with an isolated offline catalog.
    static func makeFixtureDetail(for target: DetailModel.Target) -> DetailModel? {
        switch target {
        case let .artist(id, _) where id == wideArtistId: break
        case let .album(id, _) where id == albumId: break
        default: return nil
        }
        ScreenshotFixtureImages.registerIfNeeded()
        return DetailModel(target: target, catalog: fixtureCatalog())
    }

    /// Synthetic artist profile with a wide 1600x480 banner photo, long name, biography,
    /// popular tracks, albums, singles, and related artists (zero real user data or network calls).
    private static func makeWideArtistProfile() -> YouTubeArtistProfile {
        let artistRef = YouTubeArtistRef(id: wideArtistId, name: wideArtistName)
        let topSongs: [YouTubeSong] = [
            YouTubeSong(
                videoId: "fixtureW001",
                title: "Sinfonía del Pacífico al Anochecer (Versión Extendida en Vivo)",
                artists: [wideArtistName],
                album: albumTitle,
                artwork: wideAlbumCoverURL,
                duration: 248,
                artistRefs: [artistRef],
                albumId: albumId
            ),
            YouTubeSong(
                videoId: "fixtureW002",
                title: "Brisa Costera",
                artists: [wideArtistName],
                album: albumTitle,
                artwork: wideAlbumCoverURL,
                duration: 204,
                artistRefs: [artistRef],
                albumId: albumId
            ),
            YouTubeSong(
                videoId: "fixtureW003",
                title: "Camino de Faro y Sal",
                artists: [wideArtistName],
                album: "Crónicas de Marea Alta",
                artwork: wideAlbumCoverURL,
                duration: 221,
                artistRefs: [artistRef],
                albumId: "fixture-album-2"
            ),
            YouTubeSong(
                videoId: "fixtureW004",
                title: "Vientos de Octubre",
                artists: [wideArtistName],
                album: "Crónicas de Marea Alta",
                artwork: wideAlbumCoverURL,
                duration: 193,
                artistRefs: [artistRef],
                albumId: "fixture-album-2"
            ),
            YouTubeSong(
                videoId: "fixtureW005",
                title: "Estación del Puerto",
                artists: [wideArtistName],
                album: "Sesiones del Muelle",
                artwork: wideAlbumCoverURL,
                duration: 235,
                artistRefs: [artistRef],
                albumId: "fixture-single-1"
            ),
        ]

        let albums: [YouTubeAlbum] = [
            YouTubeAlbum(
                id: albumId,
                title: "Horizontes del Norte (Edición Completa)",
                artists: [artistRef],
                artwork: wideAlbumCoverURL,
                year: 2026
            ),
            YouTubeAlbum(
                id: "fixture-album-2",
                title: "Crónicas de Marea Alta",
                artists: [artistRef],
                artwork: wideAlbumCoverURL,
                year: 2024
            ),
        ]

        let singles: [YouTubeAlbum] = [
            YouTubeAlbum(
                id: "fixture-single-1",
                title: "Sesiones del Muelle",
                artists: [artistRef],
                artwork: wideAlbumCoverURL,
                year: 2025
            ),
            YouTubeAlbum(
                id: "fixture-single-2",
                title: "Amanecer Instrumental",
                artists: [artistRef],
                artwork: wideAlbumCoverURL,
                year: 2023
            ),
        ]

        let similar: [YouTubeArtist] = [
            YouTubeArtist(id: "fixture-sim-1", name: "Ensamble Marítimo", artwork: wideAvatarURL),
            YouTubeArtist(id: "fixture-sim-2", name: "Trío de la Bahía", artwork: wideAvatarURL),
            YouTubeArtist(id: "fixture-sim-3", name: "Orquesta Austral", artwork: wideAvatarURL),
        ]

        return YouTubeArtistProfile(
            id: wideArtistId,
            name: wideArtistName,
            artwork: wideAvatarURL,
            banner: wideBannerURL,
            description: "Agrupación ficticia de prueba aislada diseñada para validar el encuadre de fotografías panorámicas, títulos largos y botones de acción en la página de artista sin depender de red ni datos reales.",
            topSongs: topSongs,
            albums: albums,
            singles: singles,
            similar: similar,
            expandable: YouTubeArtistExpandable(songs: false, albums: false, singles: false, videos: false)
        )
    }

    static func fixtureCatalog() -> Catalog {
        if let cachedFixtureCatalog {
            return cachedFixtureCatalog
        }
        let profile = makeWideArtistProfile()
        let searchVideos = [
            YouTubeSong(videoId: "4NRXx6U8ABQ", title: "Blinding Lights", artists: ["The Weeknd"],
                        artwork: wideBannerURL, duration: 210, videoType: "OMV", views: "12 M de vistas"),
            YouTubeSong(videoId: "34Na4j8AVgA", title: "Starboy", artists: ["The Weeknd", "Daft Punk"],
                        artwork: wideAlbumCoverURL, duration: 230, videoType: "OMV"),
            YouTubeSong(videoId: "XXYlFuWEuKI", title: "Save Your Tears", artists: ["The Weeknd"],
                        artwork: wideAvatarURL, duration: 215, videoType: "OMV"),
            YouTubeSong(videoId: "fixtureV004", title: "Out of Time", artists: ["The Weeknd"],
                        artwork: wideBannerURL, duration: 214, videoType: "OMV"),
        ]
        let searchJSON = String(decoding: (try? JSONEncoder().encode(searchVideos)) ?? Data("[]".utf8), as: UTF8.self)
        let testAlbumHeader = ProcessInfo.processInfo.arguments.contains("-openfyAlbumHeaderTest")
        let credits = testAlbumHeader ? [
            YouTubeArtistRef(id: wideArtistId, name: "Caminantes"),
            YouTubeArtistRef(id: "fixture-guest", name: "Valeria del Mar"),
            YouTubeArtistRef(id: "fixture-ensemble", name: wideArtistName),
        ] : [
            YouTubeArtistRef(id: wideArtistId, name: wideArtistName),
            YouTubeArtistRef(id: "fixture-guest", name: "Valeria del Mar"),
            YouTubeArtistRef(id: "fixture-orchestra", name: "Orquesta de la Sierra Madre Occidental"),
        ]
        let album = YouTubeAlbumDetail(
            id: albumId, title: albumTitle, artists: credits,
            artwork: wideAlbumCoverURL, year: 2026,
            songs: testAlbumHeader ? profile.topSongs : profile.topSongs.filter { $0.albumId == albumId },
            description: "Una grabación en vivo entre el mar y la sierra. Las canciones reúnen voces de la costa del Pacífico, arreglos de cuerdas y las historias de quienes vuelven a casa después de una larga temporada lejos del puerto."
        )
        let albumJSON = String(decoding: (try? JSONEncoder().encode(album)) ?? Data("{}".utf8), as: UTF8.self)
        let encoded = (try? JSONEncoder().encode(profile)) ?? Data("{}".utf8)
        let profileJSON = String(decoding: encoded, as: UTF8.self)
        let runtime = ProviderRuntime(
            sources: {
                ProviderSources(
                    polyfills: "",
                    iosPolyfills: "",
                    bundle: """
                    const clips = \(searchJSON);
                    const profile = \(profileJSON);
                    var openfy = {
                      searchSuggestions: async function() { return []; },
                      search: async function(p) {
                        return { songs: clips, artists: [], albums: [], nextCursor: null };
                      },
                      searchVideos: async function(p) {
                        if (p.query !== "The Weeknd") return { videos: [], nextCursor: null };
                        return p.cursor === "more"
                          ? { videos: clips.slice(3), nextCursor: null }
                          : { videos: clips.slice(0, 3), nextCursor: "more" };
                      },
                      artistVideos: async function(p) {
                        const videos = p.id === profile.id ? profile.topSongs.map(song => ({
                          ...song, videoType: "OMV", views: "2,4 M de vistas"
                        })) : [];
                        return { videos, nextCursor: null };
                      },
                      album: async function() { return \(albumJSON); },
                      artist: async function() { return profile; },
                      artistSongs: async function() { return { songs: [], nextCursor: null }; },
                      artistReleases: async function() { return { albums: [], nextCursor: null }; }
                    };
                    """
                )
            }
        )
        let catalog = Catalog(runtime: runtime)
        cachedFixtureCatalog = catalog
        return catalog
    }

    let defaults: UserDefaults
    let filesRoot: URL
    let sessionStore: PlaybackSessionStore

    init() {
        ScreenshotFixtureImages.registerIfNeeded()
        let suite = "app.openfy.screenshots.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)!
        sessionStore = PlaybackSessionStore(defaults: defaults)
        filesRoot = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        try? FileManager.default.createDirectory(at: filesRoot, withIntermediateDirectories: true)
        let args = ProcessInfo.processInfo.arguments
        func argument(_ key: String, fallback: String) -> String {
            guard let i = args.firstIndex(of: key), i + 1 < args.count else { return fallback }
            return args[i + 1]
        }
        let theme = ThemeStore(defaults: defaults)
        defaults.set("classic", forKey: "openfy.bigPictureStyle")
        // A deterministic still image avoids live Apple Music lookups in screenshot runs.
        defaults.set(false, forKey: "openfy.animatedArtwork")
        theme.select(style: ThemeStyle(rawValue: argument("-openfyTheme", fallback: "glass")) ?? .glass)
        theme.select(mode: ThemeMode(rawValue: argument("-openfyMode", fallback: "light")) ?? .light)
        #if os(macOS)
        if let language = Self.argument("-openfyLanguage") { defaults.set(language, forKey: "openfy.language") }
        #endif
        let recent = RecentSearchesStore(defaults: defaults)
        ["The Weeknd", "Bad Bunny", "Junior H"].forEach { recent.record($0) }
    }

    func seed(library: LibraryRepository, database: LibraryDatabase) {
        #if os(macOS)
        if let size = Self.librarySize {
            seedGenerated(size, library: library, database: database)
            return
        }
        #endif
        let catalog: [(String, String, String)] = [
            ("Blinding Lights", "The Weeknd", "4NRXx6U8ABQ"),
            ("Tit\u{00ED} Me Pregunt\u{00F3}", "Bad Bunny", "Cr8K88UcO0s"),
            ("Ojitos Lindos", "Bad Bunny", "Dwij-bHkwL0"),
            ("Classy 101", "Feid", "K9KfHkH3P2M"),
            ("Flowers", "Miley Cyrus", "G7KNmW9a75Y"),
            ("As It Was", "Harry Styles", "H5v3kku4y6Q"),
            ("Starboy", "The Weeknd", "34Na4j8AVgA"),
            ("La Bachata", "Manuel Turizo", "wlS6Ix7mA0w"),
            ("Despech\u{00E1}", "ROSAL\u{00CD}A", "5g2hT4GmAGU"),
            ("Vampire", "Olivia Rodrigo", "RlPNh_PBZb4"),
            ("Flower In A Hurricane [From GTAVI: Original Score]", "Tangerine Dream", "dQw4w9WgXcQ"),
            ("Save Your Tears", "The Weeknd", "XXYlFuWEuKI"),
            ("Levitating", "Dua Lipa", "TUVcZfQe-Kw"),
            ("Watermelon Sugar", "Harry Styles", "E07s5ZYygMg"),
            ("Haw\u{00E1}i", "Maluma", "pK060iUFWXg"),
            ("Provenza", "Karol G", "ca48oMV59LU"),
            ("La Canci\u{00F3}n", "J Balvin", "uC6x8XU0X0U"),
            ("Ella Baila Sola", "Eslabon Armado", "lZiaYpD9ZrI"),
            ("Luna", "Feid", "jRv_3Z0iU0Y"),
            ("Un x100to", "Grupo Frontera", "IHW9s5miC9M"),
            ("Todo de Ti", "Rauw Alejandro", "CFPLIaMpGrY"),
            ("D\u{00E1}kiti", "Bad Bunny", "TmKh7lAwnBI"),
            ("La Curiosidad", "Jay Wheeler", "g8YkArD1fJM"),
            ("Bichota", "Karol G", "QaXhVryxVBk"),
            ("Tusa", "Karol G", "tbneQDc2H3I"),
            ("Mon Amour", "zzoilo", "_gYjh863j4g"),
            ("Heat Waves", "Glass Animals", "mRD0-GxqHVo"),
            ("Stay", "The Kid LAROI", "kTJczUoc26U"),
            ("Golden", "Harry Styles", "P3cffdsEXXw"),
            ("Houdini", "Dua Lipa", "suAR1PYFNYA")
        ]
        do {
            var tracks: [Track] = []
            var ids: [String] = []
            let collections = ProcessInfo.processInfo.arguments.contains("-openfyScreenshotCollections")
            let longTitle = ProcessInfo.processInfo.arguments.contains("-openfyScreenshotLongTitle")
            let recap = ProcessInfo.processInfo.arguments.contains("-openfyScreenshotRecap")
            let playerDetail = ProcessInfo.processInfo.arguments.contains("-openfyScreenshotPlayerDetail")
            let localCovers = playerDetail || longTitle || recap || collections || ProcessInfo.processInfo.arguments.contains("-openfyScreenshotFavorites")
            if localCovers { ScreenshotFixtureImages.registerIfNeeded() }
            for (index, item) in catalog.enumerated() {
                let artwork = localCovers || item.2 == "dQw4w9WgXcQ"
                    ? (index.isMultiple(of: 2) ? Self.wideAlbumCoverURL : Self.wideAvatarURL)
                    : "https://i.ytimg.com/vi/\(item.2)/hqdefault.jpg"
                let credits = playerDetail && index == 0 ? [
                    YouTubeArtistRef(id: Self.wideArtistId, name: "Caminantes"),
                    YouTubeArtistRef(id: "fixture-guest", name: "Valeria"),
                ] : nil
                let song = YouTubeSong(
                    videoId: item.2, title: item.0, artists: credits?.map(\.name) ?? [item.1],
                    album: credits != nil ? Self.albumTitle : ((collections || recap) ? item.0 : "Favoritas"),
                    artwork: artwork, duration: 210 + Double(index),
                    artistRefs: credits, albumId: credits != nil ? Self.albumId : nil
                )
                let record = try library.saveRemote(song)
                if index % 3 == 0 { try library.toggleFavorite(id: record.id) }
                ids.append(record.id)
                tracks.append(Track(song: song))
            }
            if collections {
                // Seed the in-memory snapshot after reconciliation without starting any transfers.
                let downloads = [
                    DownloadRecord(id: ids[0], state: DownloadState.downloading.rawValue, bytes: 420_000, total: 1_000_000),
                    DownloadRecord(id: ids[1], state: DownloadState.queued.rawValue),
                    DownloadRecord(id: ids[2], state: DownloadState.paused.rawValue, bytes: 730_000, total: 1_000_000),
                    DownloadRecord(id: ids[3], state: DownloadState.error.rawValue, error: "Sin conexión"),
                    DownloadRecord(id: ids[4], state: DownloadState.ready.rawValue, bytes: 1_000_000, total: 1_000_000),
                ]
                try library.setDownloads(downloads)
                // Storage usage reads file sizes. Keep synthetic bytes separate from playable audio.
                let storage = filesRoot.appendingPathComponent("downloads", isDirectory: true)
                try FileManager.default.createDirectory(at: storage, withIntermediateDirectories: true)
                let bytes = downloads.reduce(0) { $0 + Int($1.bytes) }
                try Data(count: bytes).write(to: storage.appendingPathComponent("fixture.storage"))
            }
            _ = try library.createPlaylist(id: "screenshot-gym", name: "GYM", songIds: Array(ids.prefix(12)))
            _ = try library.createPlaylist(id: "screenshot-manejar", name: "Para manejar", songIds: Array(ids.suffix(12)))
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = "yyyy-MM-dd"
            let lyrics = try Self.fixtureLyrics()
            let now = Int64(Date().timeIntervalSince1970 * 1000)
            let selectedIndex = longTitle ? 10 : 0
            let lyricsID = tracks[selectedIndex].songId
            try database.writer.write { db in
                try db.execute(sql: """
                    INSERT INTO lyrics (id, status, plainText, lines, source, fetchedAt, expiresAt, format)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                    """, arguments: [
                        lyricsID, LyricsStatus.synced.rawValue, lyrics.plain, lyrics.lines,
                        LyricsSource.embedded.rawValue, now, now + 86_400_000, LyricsResult.format
                    ])
                if recap {
                    // Seed the last closed annual season in Mexico City, plus one older
                    // listen so discoveries are eligible even on a fresh simulator.
                    let calendar = Recap.calendar
                    let now = Date()
                    let year = calendar.component(.year, from: now) - (calendar.component(.month, from: now) == 12 ? 0 : 1)
                    let genres = ["Pop", "Electrónica", "Reguetón", "Bachata", "Rock"]
                    for index in 0...12 {
                        let songID = ids[index]
                        let date = calendar.date(from: DateComponents(
                            year: index == 12 ? year - 1 : year, month: 11, day: index + 1, hour: 9 + index % 5
                        ))!
                        let day = ListeningClock.dayString(for: date)
                        let plays = 14 - index
                        let row = ListeningRecord(id: "recap-\(index)", songId: songID, day: day,
                                                  listenedMs: Int64(plays * 204_000), plays: plays,
                                                  lastPlayedAt: Int64(date.timeIntervalSince1970 * 1000))
                        try row.insert(db)
                        // YouTubeSong has no genres field, so attach fixture genres to
                        // the persisted metadata without changing the transport type.
                        try db.execute(sql: """
                            UPDATE songs SET metadata = json_set(metadata, '$.genres', json_array(?))
                            WHERE id = ?
                            """, arguments: [genres[index % genres.count], songID])
                    }
                }
                for day in 0..<30 {
                    let date = Date().addingTimeInterval(Double(-day * 86400))
                    let songId = ids[day % ids.count]
                    try db.execute(sql: "INSERT INTO listening (id, songId, day, listenedMs, plays, lastPlayedAt) VALUES (?, ?, ?, ?, ?, ?)", arguments: ["fixture-\(day)", songId, formatter.string(from: date), 180000, 1 + day % 5, Int64(date.timeIntervalSince1970 * 1000)])
                }
            }
            sessionStore.save(PlaybackSession(queue: Array(tracks.prefix(11)), index: selectedIndex, position: 42))
        } catch {
            fatalError("Could not seed screenshot fixtures: \(error)")
        }
    }
}

// MARK: - Synthetic Lyrics

private extension ScreenshotFixtures {
    /// Original fixture text with real per-word timing. The restored session is paused
    /// at 42 seconds, halfway through the central line in either Big Picture style.
    static func fixtureLyrics(start first: Double = 28, line length: Double = 4) throws -> (plain: String, lines: String) {
        let phrases = [
            "Caen gotas en el mar", "Queda luz en la avenida", "Van los trenes hacia el sur",
            "Baila la ciudad", "Sigue el pulso de la noche", "Vuelve a amanecer", "Ya se escucha el mar"
        ]
        let lines: [LyricsLine] = phrases.enumerated().map { index, phrase in
            let start = first + Double(index) * length
            let tokens = phrase.split(separator: " ")
            let step = length / Double(tokens.count)
            let words: [LyricsWord] = tokens.enumerated().map { offset, token in
                let time = start + Double(offset) * step
                let text = String(token) + (offset + 1 == tokens.count ? "" : " ")
                return LyricsWord(time: time, text: text, end: time + step)
            }
            return LyricsLine(time: start, text: phrase, words: words, end: start + length)
        }
        return (phrases.joined(separator: "\n"), String(decoding: try JSONEncoder().encode(lines), as: UTF8.self))
    }
}

#if os(macOS)
// MARK: - Generated Mac Libraries

extension ScreenshotFixtures {
    /// A short tone with a click every half second, so the mix analysis finds a steady beat.
    static func writeTone(to url: URL, seconds: Int, frequency: Double) throws {
        let rate = 44_100.0
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate,
            AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 96_000,
        ]
        // The file is finalized when `file` is released at the end of this function.
        let file = try AVAudioFile(forWriting: url, settings: settings)
        let format = file.processingFormat
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4_096),
              let channels = buffer.floatChannelData else { throw CocoaError(.fileWriteUnknown) }
        let total = Int(rate) * seconds
        var frame = 0
        while frame < total {
            let count = min(4_096, total - frame)
            buffer.frameLength = AVAudioFrameCount(count)
            for offset in 0..<count {
                let time = Double(frame + offset) / rate
                let beat = (time * 2).truncatingRemainder(dividingBy: 1)
                let value = Float((0.12 + 0.3 * exp(-10 * beat)) * sin(2 * Double.pi * frequency * time))
                for channel in 0..<Int(format.channelCount) { channels[channel][offset] = value }
            }
            try file.write(from: buffer)
            frame += count
        }
    }

    /// Local songs only: nothing here needs the network. Paths are absolute so artwork
    /// and audio resolve inside the temporary folder, never in the real library.
    fileprivate func seedGenerated(_ size: Int, library: LibraryRepository, database: LibraryDatabase) {
        guard size > 0 else { return }
        do {
            let audio = filesRoot.appendingPathComponent("originals", isDirectory: true)
            let covers = filesRoot.appendingPathComponent("artwork", isDirectory: true)
            try FileManager.default.createDirectory(at: audio, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: covers, withIntermediateDirectories: true)
            let seconds = Self.trackSeconds
            let tones = try (0..<6).map { index -> String in
                let url = audio.appendingPathComponent("tone-\(index).m4a")
                try Self.writeTone(to: url, seconds: seconds, frequency: 220 + Double(index) * 55)
                return url.path
            }
            let images = try (0..<24).map { index -> String in
                let url = covers.appendingPathComponent("cover-\(index).png")
                try ScreenshotFixtureImages.cover(index).write(to: url)
                return url.path
            }
            let nouns = ["Marea", "Faro", "Sierra", "Puerto", "Camino", "Viento", "Luna", "Bahía", "Lluvia", "Ciudad"]
            let adjectives = ["serena", "del norte", "en vivo", "de sal", "azul", "lejana", "de octubre"]
            let genres = ["Pop", "Electrónica", "Reguetón", "Bachata", "Rock"]
            let now = Int64(Date().timeIntervalSince1970 * 1000)
            let records = (0..<size).map { index -> SongRecord in
                let artist = "\(nouns[index % 40 % nouns.count]) Ensamble \(index % 40 + 1)"
                return SongRecord(
                    id: String(format: "fixture-local-%05d", index),
                    title: "\(nouns[index % nouns.count]) \(adjectives[index % adjectives.count]) \(index + 1)",
                    artist: artist,
                    album: "Álbum \(index % 200 + 1)",
                    duration: Int64(seconds) * 1000,
                    artwork: images[index % 200 % images.count],
                    source: "local",
                    path: tones[index % tones.count],
                    hash: String(format: "%064x", index + 1),
                    metadata: "{\"genres\":[\"\(genres[index % genres.count])\"]}",
                    favorite: index % 7 == 0,
                    saved: true,
                    offlineReady: true,
                    addedAt: now - Int64(index) * 60_000
                )
            }
            // These tones are shorter than the start of the default lyrics.
            let lyrics = try Self.fixtureLyrics(start: 2, line: 3.5)
            try database.writer.write { db in
                for record in records { try record.insert(db) }
                if let first = records.first {
                    try db.execute(sql: """
                        INSERT INTO lyrics (id, status, plainText, lines, source, fetchedAt, expiresAt, format)
                        VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                        """, arguments: [
                            first.id, LyricsStatus.synced.rawValue, lyrics.plain, lyrics.lines,
                            LyricsSource.embedded.rawValue, now, now + 86_400_000, LyricsResult.format
                        ])
                }
                // The last closed annual season (for Recap) plus one older listen, then 30 recent days.
                let calendar = Recap.calendar
                let today = Date()
                let year = calendar.component(.year, from: today) - (calendar.component(.month, from: today) == 12 ? 0 : 1)
                for index in 0..<min(13, records.count) {
                    guard let date = calendar.date(from: DateComponents(
                        year: index == 12 ? year - 1 : year, month: 11, day: index + 1, hour: 9 + index % 5
                    )) else { continue }
                    let plays = 14 - index
                    try ListeningRecord(id: "recap-\(index)", songId: records[index].id,
                                        day: ListeningClock.dayString(for: date),
                                        listenedMs: Int64(plays * 204_000), plays: plays,
                                        lastPlayedAt: Int64(date.timeIntervalSince1970 * 1000)).insert(db)
                }
                for day in 0..<30 {
                    let date = today.addingTimeInterval(Double(-day * 86_400))
                    try ListeningRecord(id: "fixture-\(day)", songId: records[day % records.count].id,
                                        day: ListeningClock.dayString(for: date), listenedMs: 180_000,
                                        plays: 1 + day % 5,
                                        lastPlayedAt: Int64(date.timeIntervalSince1970 * 1000)).insert(db)
                }
            }
            let ids = records.map(\.id)
            _ = try library.createPlaylist(id: "screenshot-gym", name: "GYM", songIds: Array(ids.prefix(12)))
            _ = try library.createPlaylist(id: "screenshot-manejar", name: "Para manejar",
                                           songIds: Array(ids.suffix(2_000)))
            let queue = records.prefix(500).map { record in
                Track(videoId: "", title: record.title, artists: [record.artist], album: record.album,
                      artwork: record.artwork, duration: Double(seconds), songId: record.id, source: "local")
            }
            sessionStore.save(PlaybackSession(queue: queue, index: 0, position: 0))
        } catch {
            fatalError("Could not seed generated fixtures: \(error)")
        }
    }
}
#endif

// MARK: - Synthetic Offline Images for Detail and Favorites Walkthroughs

private enum ScreenshotFixtureImages {
    static let host = "openfy-fixture.invalid"

    private static let wideBannerPath = "/artist-wide-banner.png"
    private static let avatarPath = "/artist-avatar.png"
    private static let albumPath = "/artist-album.png"

    static let payloads: [String: Data] = [
        wideBannerPath: renderPNG(
            size: CGSize(width: 1600, height: 480),
            startColor: PlatformColor(red: 0.10, green: 0.24, blue: 0.36, alpha: 1.0),
            endColor: PlatformColor(red: 0.38, green: 0.18, blue: 0.44, alpha: 1.0),
            accentColor: PlatformColor(red: 0.90, green: 0.68, blue: 0.36, alpha: 0.42)
        ),
        avatarPath: renderPNG(
            size: CGSize(width: 512, height: 512),
            startColor: PlatformColor(red: 0.16, green: 0.30, blue: 0.42, alpha: 1.0),
            endColor: PlatformColor(red: 0.28, green: 0.16, blue: 0.38, alpha: 1.0),
            accentColor: PlatformColor(red: 0.72, green: 0.85, blue: 0.95, alpha: 0.35)
        ),
        albumPath: renderPNG(
            size: CGSize(width: 512, height: 512),
            startColor: PlatformColor(red: 0.18, green: 0.20, blue: 0.32, alpha: 1.0),
            endColor: PlatformColor(red: 0.42, green: 0.24, blue: 0.28, alpha: 1.0),
            accentColor: PlatformColor(red: 0.96, green: 0.76, blue: 0.46, alpha: 0.35)
        ),
    ]

    @MainActor
    private static var isRegistered = false

    @MainActor
    static func registerIfNeeded() {
        guard !isRegistered else { return }
        isRegistered = true
        URLProtocol.registerClass(ScreenshotArtworkURLProtocol.self)

        for (path, data) in payloads {
            guard let url = URL(string: "https://\(host)\(path)"),
                  let response = HTTPURLResponse(
                    url: url,
                    statusCode: 200,
                    httpVersion: "HTTP/1.1",
                    headerFields: [
                        "Content-Type": "image/png",
                        "Content-Length": "\(data.count)",
                        "Cache-Control": "public, max-age=86400",
                    ]
                  ) else {
                continue
            }
            let cached = CachedURLResponse(response: response, data: data)
            URLCache.shared.storeCachedResponse(cached, for: URLRequest(url: url))
            if let image = PlatformImage(data: data) {
                ArtworkImageCache.shared.insert(image, forKey: url.absoluteString)
            }
        }
    }

    static func pngData(forPath path: String) -> Data? {
        payloads[path]
    }

    #if os(macOS)
    static func cover(_ index: Int) -> Data {
        let hue = CGFloat(index) / 24
        func color(_ shift: CGFloat, _ brightness: CGFloat, _ alpha: CGFloat = 1) -> PlatformColor {
            PlatformColor(hue: (hue + shift).truncatingRemainder(dividingBy: 1), saturation: 0.62,
                          brightness: brightness, alpha: alpha)
        }
        return renderPNG(size: CGSize(width: 512, height: 512), startColor: color(0, 0.32),
                         endColor: color(0.14, 0.62), accentColor: color(0.45, 0.92, 0.4))
    }
    #endif

    private static func renderPNG(
        size: CGSize,
        startColor: PlatformColor,
        endColor: PlatformColor,
        accentColor: PlatformColor
    ) -> Data {
        #if os(macOS)
        guard let cgContext = CGContext(data: nil, width: Int(size.width), height: Int(size.height),
                                        bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return Data() }
        cgContext.translateBy(x: 0, y: size.height)
        cgContext.scaleBy(x: 1, y: -1)
        draw(cgContext)
        guard let image = cgContext.makeImage() else { return Data() }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) ?? Data()
        #else
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).pngData { draw($0.cgContext) }
        #endif

        func draw(_ cgContext: CGContext) {
            let rect = CGRect(origin: .zero, size: size)
            let colors = [startColor.cgColor, endColor.cgColor] as CFArray
            if let gradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: colors,
                locations: [0.0, 1.0]
            ) {
                cgContext.drawLinearGradient(
                    gradient,
                    start: CGPoint(x: 0, y: 0),
                    end: CGPoint(x: size.width, y: size.height),
                    options: []
                )
            } else {
                cgContext.setFillColor(startColor.cgColor)
                cgContext.fill(rect)
            }

            cgContext.setFillColor(accentColor.cgColor)
            let bandHeight = size.height * 0.45
            let bandRect = CGRect(
                x: size.width * 0.12,
                y: size.height * 0.22,
                width: size.width * 0.76,
                height: bandHeight
            )
            let radius = bandHeight * 0.45
            cgContext.addPath(CGPath(roundedRect: bandRect, cornerWidth: radius, cornerHeight: radius, transform: nil))
            cgContext.fillPath()
        }
    }
}

private final class ScreenshotArtworkURLProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host?.lowercased() == ScreenshotFixtureImages.host
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let url = request.url,
              let data = ScreenshotFixtureImages.pngData(forPath: url.path),
              let response = HTTPURLResponse(
                url: url,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: [
                    "Content-Type": "image/png",
                    "Content-Length": "\(data.count)",
                    "Cache-Control": "public, max-age=86400",
                ]
              ) else {
            client?.urlProtocol(self, didFailWithError: URLError(.fileDoesNotExist))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .allowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
