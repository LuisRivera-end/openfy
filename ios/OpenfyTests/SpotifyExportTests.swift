import XCTest
import ZIPFoundation
@testable import Openfy

final class SpotifyExportTests: XCTestCase {
    func testZipFindsNestedFilesAndKeepsPlaylistOrderAfterDeduplication() throws {
        let zipData = try makeZip([
            (
                "other/YourLibrary.json",
                """
                {"tracks":[null,7,
                  {"track":"Tití Me Preguntó","artist":"Bad Bunny","album":"Un Verano Sin Ti","uri":"spotify:track:abc"},
                  {"track":"Titi Me Pregunto","artist":"Bad Bunny"},
                  {"track":"Local recording","artist":"Artist","uri":"spotify:local:artist:album:recording"}
                ]}
                """
            ),
            (
                "Spotify Account Data/Playlist2.json",
                """
                {"playlists":[{"name":"Mezcla","items":[
                  {"track":{"trackName":"Get Lucky","artistName":"Daft Punk","trackUri":"spotify:track:def"}},
                  {"track":null,"episode":{"name":"Podcast"}},
                  {"track":{"trackName":"Local recording"},"localTrack":{"name":"Local recording"}},
                  {"track":{"trackName":"Titi Me Pregunto","artistName":"Bad Bunny","trackUri":"spotify:track:abc"}},
                  {"track":{"trackName":"Get Lucky","artistName":"Daft Punk","trackUri":"spotify:track:def"}},
                  {"track":{"trackName":null}},null
                ]},{"name":"Vacía"}]}
                """
            ),
            ("Spotify Account Data/Playlist3.json", "{broken"),
            ("history/StreamingHistory_music_0.json", "{}"),
        ])

        let library = try SpotifyExport.read(data: zipData)
        XCTAssertEqual(library.tracks.map(\.title), ["Tití Me Preguntó", "Get Lucky"])
        XCTAssertEqual(library.tracks.filter(\.saved).count, 1)
        XCTAssertEqual(
            library.playlists,
            [
                SpotifyPlaylist(name: "Mezcla", tracks: [1, 0]),
                SpotifyPlaylist(name: "Vacía", tracks: []),
            ]
        )
    }

    func testReadsStandaloneJsonWithBomAndMissingArtistFromDisk() throws {
        let json = #"{"name":"Favoritas","items":[{"track":{"trackName":"MÍA","artists":[null,{}]}}]}"#
        var bytes = Data([0xEF, 0xBB, 0xBF])
        bytes.append(Data(json.utf8))

        let tempFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("spotify-standalone-\(UUID().uuidString).json", isDirectory: false)
        try bytes.write(to: tempFile)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: tempFile)
        }

        let library = try SpotifyExport.read(url: tempFile)
        XCTAssertEqual(library.tracks.count, 1)
        let track = try XCTUnwrap(library.tracks.first)
        XCTAssertEqual(track.title, "MÍA")
        XCTAssertTrue(track.artists.isEmpty)
        XCTAssertFalse(track.saved)
        XCTAssertEqual(library.playlists, [SpotifyPlaylist(name: "Favoritas", tracks: [0])])
    }

    func testDeduplicatesExportWithPlaylistBeforeLibrary() throws {
        let zipData = try makeZip([
            (
                "Playlist1.json",
                """
                {"playlists":[{"name":"Mezcla","items":[{"track":{"trackName":"Linger","artistName":"The Cranberries"}}]}]}
                """
            ),
            (
                "YourLibrary.json",
                """
                {"tracks":[{"track":"Linger","artist":"The Cranberries","album":"Everybody Else Is Doing It, So Why Can't We?",
                    "uri":"spotify:track:linger"}]}
                """
            ),
        ])

        let library = try SpotifyExport.read(data: zipData)
        XCTAssertEqual(library.tracks.count, 1)
        let track = try XCTUnwrap(library.tracks.first)
        XCTAssertTrue(track.saved)
        XCTAssertEqual(track.uri, "spotify:track:linger")
        XCTAssertEqual(track.album, "Everybody Else Is Doing It, So Why Can't We?")
        XCTAssertEqual(library.playlists, [SpotifyPlaylist(name: "Mezcla", tracks: [0])])
    }

    func testRejectsEntryLargerThan50MB() throws {
        let archive = try Archive(accessMode: .create)
        let libraryData = Data(#"{"tracks":[]}"#.utf8)
        try archive.addEntry(
            with: "YourLibrary.json",
            type: .file,
            uncompressedSize: Int64(libraryData.count),
            compressionMethod: .deflate,
            bufferSize: 32 * 1024,
            provider: { position, size in
                let start = Int(position)
                return libraryData.subdata(in: start..<(start + size))
            }
        )

        let oversizeBytes: Int64 = 51 * 1024 * 1024
        try archive.addEntry(
            with: "ignored/data.txt",
            type: .file,
            uncompressedSize: oversizeBytes,
            compressionMethod: .deflate,
            bufferSize: 1024 * 1024,
            provider: { _, size in
                Data(count: size)
            }
        )

        let zipData = try XCTUnwrap(archive.data)
        XCTAssertThrowsError(try SpotifyExport.read(data: zipData)) { error in
            XCTAssertEqual(error as? SpotifyExportError, .tooLarge)
        }
    }

    func testRejectsArchiveWithMoreThan1024Entries() throws {
        let archive = try Archive(accessMode: .create)
        let tiny = Data("{}".utf8)
        for index in 0..<(SpotifyExport.entryCountLimit + 1) {
            try archive.addEntry(
                with: "entry-\(index).txt",
                type: .file,
                uncompressedSize: Int64(tiny.count),
                bufferSize: 1024,
                provider: { position, size in
                    let start = Int(position)
                    return tiny.subdata(in: start..<(start + size))
                }
            )
        }

        let zipData = try XCTUnwrap(archive.data)
        XCTAssertThrowsError(try SpotifyExport.read(data: zipData)) { error in
            XCTAssertEqual(error as? SpotifyExportError, .tooLarge)
        }
    }

    func testRejectsUnsupportedJson() {
        let data = Data(#"{"hello":"world"}"#.utf8)
        XCTAssertThrowsError(try SpotifyExport.read(data: data)) { error in
            XCTAssertEqual(error as? SpotifyExportError, .unsupported)
        }
    }

    func testClampsPlaylistNameByUTF16UnitsWithoutSplittingCharacters() throws {
        // "a" (1 UTF-16 unit) + 60 emojis (120 UTF-16 units) -> clamped to 99 UTF-16 units (1 + 49 * 2).
        let emojiName = "a" + String(repeating: "🎵", count: 60)
        let json = #"{"playlists":[{"name":"\#(emojiName)","items":[]}]}"#
        let library = try SpotifyExport.read(data: Data(json.utf8))
        let playlist = try XCTUnwrap(library.playlists.first)
        XCTAssertEqual(playlist.name.utf16.count, 99)
        XCTAssertEqual(playlist.name, "a" + String(repeating: "🎵", count: 49))
    }

    // MARK: - Helpers

    private func makeZip(_ entries: [(String, String)]) throws -> Data {
        let archive = try Archive(accessMode: .create)
        for (path, content) in entries {
            let data = Data(content.utf8)
            try archive.addEntry(
                with: path,
                type: .file,
                uncompressedSize: Int64(data.count),
                compressionMethod: .deflate,
                bufferSize: 32 * 1024,
                provider: { position, size in
                    let start = Int(position)
                    return data.subdata(in: start..<(start + size))
                }
            )
        }
        return try XCTUnwrap(archive.data)
    }
}
