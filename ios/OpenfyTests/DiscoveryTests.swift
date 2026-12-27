import XCTest
@testable import Openfy

final class DiscoveryTests: XCTestCase {
    func testDiscoveryTitleNormalization() {
        XCTAssertEqual(
            Discovery.discoveryTitle("Canción de Otoño (Official Video) [Remastered 2024]"),
            "cancion de otono"
        )
        XCTAssertEqual(
            Discovery.discoveryTitle("Noche Azul feat. Invitado Especial"),
            "noche azul"
        )
        XCTAssertEqual(
            Discovery.discoveryTitle("Noche Azul ft. Otro Artista"),
            "noche azul"
        )
        XCTAssertEqual(
            Discovery.discoveryTitle("Brisa - Official Audio - Sped Up 2025"),
            "brisa"
        )
        XCTAssertEqual(
            Discovery.discoveryTitle("Sol (Deluxe Edition) Visualizer Letra"),
            "sol"
        )
    }

    func testDiscoveryArtistNormalization() {
        XCTAssertEqual(Discovery.discoveryArtist("Café Tacvba - Topic"), "cafe tacvba")
        XCTAssertEqual(Discovery.discoveryArtist("  Zoé   -   TOPIC  "), "zoe")
        XCTAssertEqual(Discovery.discoveryArtist("Los Ángeles Azules!"), "los angeles azules")
    }

    func testSongIdentitiesAndKnownMusic() {
        let saved = SongRecord(
            id: SongRecord.youtubeId("knownVid001"),
            title: "Luz de Día",
            artist: "Enanitos Verdes",
            album: "Amores Lejanos",
            source: "youtube",
            favorite: true,
            saved: true,
            artistId: "UCenanitos",
            albumId: "MPREb_amores"
        )
        let known = Discovery.knownMusic([saved])

        let sameId = YouTubeSong(
            videoId: "knownVid001",
            title: "Otro Título",
            artists: ["Otro Artista"]
        )
        XCTAssertFalse(Discovery.isUnknownSong(sameId, known: known))

        let remasterVariant = YouTubeSong(
            videoId: "otherVid002",
            title: "Luz de Día (Official Audio) [Remastered 2023]",
            artists: ["Enanitos Verdes - Topic"]
        )
        XCTAssertFalse(Discovery.isUnknownSong(remasterVariant, known: known))

        let sameChannelId = YouTubeSong(
            videoId: "otherVid003",
            title: "Luz de Dia (Letra)",
            artists: ["Los Enanitos Verdes"],
            artistRefs: [YouTubeArtistRef(id: "UCenanitos", name: "Los Enanitos Verdes")]
        )
        XCTAssertFalse(Discovery.isUnknownSong(sameChannelId, known: known))

        let trulyUnknown = YouTubeSong(
            videoId: "freshVid004",
            title: "Lamento Boliviano",
            artists: ["Enanitos Verdes"],
            artistRefs: [YouTubeArtistRef(id: "UCenanitos", name: "Enanitos Verdes")]
        )
        XCTAssertTrue(Discovery.isUnknownSong(trulyUnknown, known: known))
    }

    func testSeedsRankByAccumulatedListenedMsWithoutRepeatingArtist() {
        let localSong = SongRecord(
            id: "local-1",
            title: "Archivo local",
            artist: "Artista Local",
            source: "local"
        )
        let ytA1 = SongRecord(
            id: SongRecord.youtubeId("ytA1_______"),
            title: "Uno",
            artist: "Artista A",
            source: "youtube",
            artistId: "UC_A"
        )
        let ytA2 = SongRecord(
            id: SongRecord.youtubeId("ytA2_______"),
            title: "Dos",
            artist: "Artista A - Topic",
            source: "youtube",
            artistId: "UC_A"
        )
        let ytB = SongRecord(
            id: SongRecord.youtubeId("ytB1_______"),
            title: "Tres",
            artist: "Artista B",
            source: "youtube",
            artistId: "UC_B"
        )
        let ytC = SongRecord(
            id: SongRecord.youtubeId("ytC1_______"),
            title: "Cuatro",
            artist: "Artista C",
            source: "youtube",
            artistId: "UC_C"
        )
        let ytD = SongRecord(
            id: SongRecord.youtubeId("ytD1_______"),
            title: "Cinco",
            artist: "Artista D",
            source: "youtube",
            artistId: "UC_D"
        )

        let listening: [ListeningRecord] = [
            // Local song has the most time, but must be ignored as a YouTube seed.
            ListeningRecord(id: "2026-01-01:local-1", songId: "local-1", day: "2026-01-01", listenedMs: 900_000, plays: 5, lastPlayedAt: 100),
            // ytA1 accumulated across two days = 250_000 (highest YouTube)
            ListeningRecord(id: "2026-01-01:ytA1", songId: ytA1.id, day: "2026-01-01", listenedMs: 120_000, plays: 1, lastPlayedAt: 10),
            ListeningRecord(id: "2026-01-02:ytA1", songId: ytA1.id, day: "2026-01-02", listenedMs: 130_000, plays: 1, lastPlayedAt: 20),
            // ytA2 is second highest (240_000) but repeats Artista A -> skipped
            ListeningRecord(id: "2026-01-02:ytA2", songId: ytA2.id, day: "2026-01-02", listenedMs: 240_000, plays: 2, lastPlayedAt: 30),
            // ytB = 200_000
            ListeningRecord(id: "2026-01-02:ytB", songId: ytB.id, day: "2026-01-02", listenedMs: 200_000, plays: 2, lastPlayedAt: 40),
            // ytC = 150_000
            ListeningRecord(id: "2026-01-02:ytC", songId: ytC.id, day: "2026-01-02", listenedMs: 150_000, plays: 1, lastPlayedAt: 50),
            // ytD = 100_000 (4th distinct artist -> capped at 3)
            ListeningRecord(id: "2026-01-02:ytD", songId: ytD.id, day: "2026-01-02", listenedMs: 100_000, plays: 1, lastPlayedAt: 60),
        ]

        let seeds = Discovery.seeds(
            songs: [localSong, ytA1, ytA2, ytB, ytC, ytD],
            listening: listening
        )
        XCTAssertEqual(seeds.map(\.id), [ytA1.id, ytB.id, ytC.id])
    }

    func testSeedsDiscardSongsWithoutNamedArtist() throws {
        let blankMetaSong = YouTubeSong(
            videoId: "blankMeta01",
            title: "Sin Artista Meta",
            artists: ["   "],
            artistRefs: [YouTubeArtistRef(id: "UC_blank", name: "  ")]
        )
        let blankMetaJson = try XCTUnwrap(String(data: try JSONEncoder().encode(blankMetaSong), encoding: .utf8))

        let refOnlySong = YouTubeSong(
            videoId: "refOnly0001",
            title: "Con Ref",
            artists: [],
            artistRefs: [YouTubeArtistRef(id: "UC_ref", name: "Banda Ref")]
        )
        let refOnlyJson = try XCTUnwrap(String(data: try JSONEncoder().encode(refOnlySong), encoding: .utf8))

        XCTAssertFalse(Discovery.hasNamedArtist(blankMetaSong))
        XCTAssertTrue(Discovery.hasNamedArtist(refOnlySong))

        let onlyIdRecord = SongRecord(
            id: SongRecord.youtubeId("onlyId00001"),
            title: "Solo ID",
            artist: "   ",
            source: "youtube",
            artistId: "UC_only_id"
        )
        let blankMetaRecord = SongRecord(
            id: SongRecord.youtubeId("blankMeta01"),
            title: "Sin Artista Meta",
            artist: "Nombre Obsoleto",
            source: "youtube",
            metadata: blankMetaJson,
            artistId: "UC_blank"
        )
        let refOnlyRecord = SongRecord(
            id: SongRecord.youtubeId("refOnly0001"),
            title: "Con Ref",
            artist: "",
            source: "youtube",
            metadata: refOnlyJson,
            artistId: "UC_ref"
        )
        let validRecord = SongRecord(
            id: SongRecord.youtubeId("validArt001"),
            title: "Válida",
            artist: "Artista Válido",
            source: "youtube",
            artistId: "UC_valid"
        )

        let listening: [ListeningRecord] = [
            ListeningRecord(id: "2026-01-01:onlyId", songId: onlyIdRecord.id, day: "2026-01-01", listenedMs: 500_000, plays: 5, lastPlayedAt: 50),
            ListeningRecord(id: "2026-01-01:blankMeta", songId: blankMetaRecord.id, day: "2026-01-01", listenedMs: 400_000, plays: 4, lastPlayedAt: 40),
            ListeningRecord(id: "2026-01-01:refOnly", songId: refOnlyRecord.id, day: "2026-01-01", listenedMs: 300_000, plays: 3, lastPlayedAt: 30),
            ListeningRecord(id: "2026-01-01:valid", songId: validRecord.id, day: "2026-01-01", listenedMs: 200_000, plays: 2, lastPlayedAt: 20),
        ]

        let seeds = Discovery.seeds(
            songs: [onlyIdRecord, blankMetaRecord, refOnlyRecord, validRecord],
            listening: listening
        )
        XCTAssertEqual(seeds.map(\.id), [refOnlyRecord.id, validRecord.id])
    }

    func testInterleaveAndDistinctAlbums() {
        let g1 = ["a", "b", "c"]
        let g2 = ["b", "d"]
        let g3 = ["e", "a", "f"]
        XCTAssertEqual(Discovery.interleave([g1, g2, g3], by: { $0 }), ["a", "b", "e", "d", "c", "f"])

        let album1 = YouTubeAlbum(id: "alb1", title: "Uno", artists: [], artwork: nil, year: 2026)
        let album1Dup = YouTubeAlbum(id: "alb1", title: "Uno", artists: [], artwork: nil, year: 2026)
        let album2 = YouTubeAlbum(id: "alb2", title: "Dos", artists: [], artwork: nil, year: 2026)
        let excluded = YouTubeAlbum(id: "albKnown", title: "Conocido", artists: [], artwork: nil, year: 2026)

        let result = Discovery.distinctAlbums(
            [[album1, excluded], [album1Dup, album2]],
            excludedAlbumIds: ["albKnown"]
        )
        XCTAssertEqual(result.map(\.id), ["alb1", "alb2"])
    }

    func testCurrentYearReleasesAndMexicoCityTimeZone() throws {
        // 2027-01-01T02:00:00Z is 2026-12-31 20:00:00 in America/Mexico_City (UTC-6).
        let formatter = ISO8601DateFormatter()
        let lateDecMexico = try XCTUnwrap(formatter.date(from: "2027-01-01T02:00:00Z"))
        let earlyJanMexico = try XCTUnwrap(formatter.date(from: "2027-01-01T07:00:00Z"))

        XCTAssertEqual(Discovery.homeYear(at: lateDecMexico), 2026)
        XCTAssertEqual(Discovery.homeYear(at: earlyJanMexico), 2027)

        var candidates: [YouTubeAlbum] = [
            YouTubeAlbum(id: "old", title: "Anterior", artists: [], artwork: nil, year: 2025),
            YouTubeAlbum(id: "nodate", title: "Sin fecha", artists: [], artwork: nil, year: nil),
            YouTubeAlbum(id: "future", title: "Futuro", artists: [], artwork: nil, year: 2027),
            YouTubeAlbum(id: "dup", title: "Primero", artists: [], artwork: nil, year: 2026),
            YouTubeAlbum(id: "dup", title: "Duplicado", artists: [], artwork: nil, year: 2026),
        ]
        for index in 1...15 {
            candidates.append(
                YouTubeAlbum(id: "rel-\(index)", title: "Disco \(index)", artists: [], artwork: nil, year: 2026)
            )
        }

        let releases = Discovery.currentYearReleases(candidates, year: Discovery.homeYear(at: lateDecMexico))
        XCTAssertEqual(releases.count, 12)
        XCTAssertEqual(releases.first?.id, "dup")
        XCTAssertTrue(releases.allSatisfy { $0.year == 2026 })
        XCTAssertEqual(Set(releases.map(\.id)).count, 12)
    }
}
