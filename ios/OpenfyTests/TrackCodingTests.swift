import XCTest
@testable import Openfy

final class TrackCodingTests: XCTestCase {
    func testDecodesLegacyTrackJSONWithoutNewFields() throws {
        let legacyJSON = """
        {
            "videoId": "dQw4w9WgXcQ",
            "title": "Never Gonna Give You Up",
            "artists": ["Rick Astley"],
            "album": "Whenever You Need Somebody",
            "artwork": "https://lh3.googleusercontent.com/cover",
            "duration": 213.0
        }
        """
        let data = try XCTUnwrap(legacyJSON.data(using: .utf8))
        let track = try JSONDecoder().decode(Track.self, from: data)

        XCTAssertEqual(track.videoId, "dQw4w9WgXcQ")
        XCTAssertEqual(track.songId, "youtube:dQw4w9WgXcQ")
        XCTAssertEqual(track.id, "youtube:dQw4w9WgXcQ")
        XCTAssertEqual(track.source, "youtube")
        XCTAssertNil(track.localPath)
        XCTAssertFalse(track.isLocal)
        XCTAssertEqual(track.title, "Never Gonna Give You Up")
        XCTAssertEqual(track.artists, ["Rick Astley"])
        XCTAssertEqual(track.album, "Whenever You Need Somebody")
        XCTAssertEqual(track.duration, 213.0)
    }

    func testDecodesLegacyPlaybackSessionJSON() throws {
        let legacySessionJSON = """
        {
            "queue": [
                {
                    "videoId": "abcDEF12345",
                    "title": "Canción antigua",
                    "artists": ["Artista A", "Artista B"],
                    "album": null,
                    "artwork": null,
                    "duration": 180.5
                }
            ],
            "index": 0,
            "position": 42.25
        }
        """
        let data = try XCTUnwrap(legacySessionJSON.data(using: .utf8))
        let session = try JSONDecoder().decode(PlaybackSession.self, from: data)

        XCTAssertEqual(session.index, 0)
        XCTAssertEqual(session.position, 42.25)
        XCTAssertEqual(session.queue.count, 1)
        XCTAssertEqual(session.queue[0].songId, "youtube:abcDEF12345")
        XCTAssertEqual(session.queue[0].source, "youtube")
        XCTAssertFalse(session.queue[0].isLocal)
    }

    func testRoundTripsLocalTrack() throws {
        let original = Track(
            videoId: "",
            title: "Grabación local",
            artists: ["Artista local"],
            album: "Maqueta",
            artwork: nil,
            duration: 95.0,
            songId: "550e8400-e29b-41d4-a716-446655440000",
            source: "local",
            localPath: "local/550e8400.mp3"
        )
        let encoded = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(Track.self, from: encoded)

        XCTAssertEqual(decoded, original)
        XCTAssertEqual(decoded.id, "550e8400-e29b-41d4-a716-446655440000")
        XCTAssertTrue(decoded.isLocal)
        XCTAssertEqual(decoded.videoId, "")
        XCTAssertEqual(decoded.localPath, "local/550e8400.mp3")
    }

    func testSongRecordTrackConversion() throws {
        let ytSong = YouTubeSong(
            videoId: "xyz98765432",
            title: "Tema YouTube",
            artists: ["Banda"],
            album: "Disco",
            artwork: "https://i.ytimg.com/vi/xyz98765432/hqdefault.jpg",
            duration: 180.5
        )
        let metadataData = try JSONEncoder().encode(ytSong)
        let metadataString = try XCTUnwrap(String(data: metadataData, encoding: .utf8))

        let ytRow = SongRecord(
            id: "youtube:xyz98765432",
            title: "Tema YouTube",
            artist: "Banda",
            album: "Disco",
            duration: 180_500,
            artwork: ytSong.artwork,
            source: "youtube",
            path: nil,
            hash: nil,
            metadata: metadataString,
            favorite: false,
            saved: true,
            offlineReady: false,
            artistId: nil,
            albumId: nil,
            addedAt: 1_700_000_000_000
        )
        let ytTrack = try XCTUnwrap(ytRow.track)
        XCTAssertEqual(ytTrack.songId, "youtube:xyz98765432")
        XCTAssertEqual(ytTrack.videoId, "xyz98765432")
        XCTAssertFalse(ytTrack.isLocal)
        XCTAssertEqual(ytTrack.duration, 180.5)

        let localRow = SongRecord(
            id: "local-uuid-1",
            title: "Archivo MP3",
            artist: "Autor",
            album: "Álbum",
            duration: 215_000,
            artwork: "artwork/abc.jpg",
            source: "local",
            path: "local/abc.mp3",
            hash: "deadbeef",
            metadata: "{}",
            favorite: false,
            saved: true,
            offlineReady: true,
            artistId: nil,
            albumId: nil,
            addedAt: 1_700_000_000_000
        )
        let localTrack = try XCTUnwrap(localRow.track)
        XCTAssertEqual(localTrack.videoId, "")
        XCTAssertEqual(localTrack.songId, "local-uuid-1")
        XCTAssertEqual(localTrack.source, "local")
        XCTAssertEqual(localTrack.localPath, "local/abc.mp3")
        XCTAssertTrue(localTrack.isLocal)
        XCTAssertEqual(localTrack.duration, 215.0)
    }

    func testListeningEntryCodecMatchesYouTubeContract() throws {
        let track = Track(
            videoId: "abcdefghijk",
            title: "Horizonte",
            artists: ["Openfy"],
            album: nil,
            artwork: "https://evil.example.com/cover.jpg",
            duration: 100
        )
        let encoded = try XCTUnwrap(ListeningEntryCodec.trackEntry(for: track, song: nil))
        XCTAssertEqual(encoded.trackKey, "youtube:abcdefghijk")

        let data = try XCTUnwrap(encoded.entryJson.data(using: .utf8))
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(root["source"] as? String, "youtube")

        let song = try XCTUnwrap(root["song"] as? [String: Any])
        XCTAssertEqual(song["videoId"] as? String, "abcdefghijk")
        XCTAssertEqual(song["title"] as? String, "Horizonte")
        XCTAssertEqual(song["artists"] as? [String], ["Openfy"])
        XCTAssertTrue(song["album"] is NSNull)
        XCTAssertTrue(song["artwork"] is NSNull)
        XCTAssertEqual((song["duration"] as? NSNumber)?.doubleValue, 100.0)
    }

    func testListeningEntryCodecProducesPortableEntryWithoutLocalPaths() throws {
        let localRow = SongRecord(
            id: "local-uuid-1",
            title: "Archivo MP3",
            artist: "Autor",
            album: "Álbum",
            duration: 215_000,
            artwork: "artwork/deadbeef.jpg",
            source: "local",
            path: "originals/deadbeef.mp3",
            hash: "DEADBEEF",
            metadata: "{}",
            favorite: false,
            saved: true,
            offlineReady: true,
            artistId: nil,
            albumId: nil,
            addedAt: 1_700_000_000_000
        )
        let track = try XCTUnwrap(localRow.track)
        let encoded = try XCTUnwrap(ListeningEntryCodec.trackEntry(for: track, song: localRow))
        XCTAssertEqual(encoded.trackKey, "portable:deadbeef")
        XCTAssertFalse(encoded.entryJson.contains("originals/deadbeef.mp3"))

        let data = try XCTUnwrap(encoded.entryJson.data(using: .utf8))
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(root["source"] as? String, "portable")
        XCTAssertEqual(root["hash"] as? String, "deadbeef")
        XCTAssertEqual(root["title"] as? String, "Archivo MP3")
        XCTAssertEqual(root["artist"] as? String, "Autor")
        XCTAssertEqual(root["album"] as? String, "Álbum")
        XCTAssertEqual((root["durationMs"] as? NSNumber)?.int64Value, 215_000)
        XCTAssertNil(root["path"])
        XCTAssertNil(root["localPath"])

        let outOfRange = ListeningEntryCodec.portableEntry(
            hash: "abc",
            title: "",
            artist: "A",
            album: "  ",
            durationMs: 90_000_000
        )
        XCTAssertEqual(outOfRange["title"] as? String, "Sin título")
        XCTAssertTrue(outOfRange["album"] is NSNull)
        XCTAssertTrue(outOfRange["durationMs"] is NSNull)
    }
}
