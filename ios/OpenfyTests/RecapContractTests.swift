import GRDB
import SwiftUI
import WebKit
import XCTest
@testable import Openfy

final class RecapContractTests: XCTestCase {
    private struct Fixture: Decodable {
        struct Session: Decodable {
            let track: String
            let startedAt: Date
            let qualifiedAt: Date?
            let days: [String: Int64]
        }
        let now: Date
        let periodId: String
        let tracks: [String: RecapMeta]
        let sessions: [Session]
        let threshold: [String: Int]
    }

    private func fixture() throws -> (Fixture, RecapSummary) {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(
            forResource: "recap-contract", withExtension: "json", subdirectory: "fixtures"
        ))
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let fixture = try decoder.decode(Fixture.self, from: data)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var expected = try XCTUnwrap(object["expected"] as? [String: Any])
        expected["generatedAt"] = Int64((fixture.now.timeIntervalSince1970 * 1000).rounded())
        return (fixture, try decoder.decode(RecapSummary.self, from: JSONSerialization.data(withJSONObject: expected)))
    }

    func testCompleteSharedContract() throws {
        let (fixture, expected) = try fixture()
        XCTAssertEqual(fixture.threshold, ["activeDays": 3, "distinctTracks": 5, "listenedMs": 1_800_000])
        let sessions = fixture.sessions.map {
            RecapSession(key: $0.track, startedAt: $0.startedAt, qualifiedAt: $0.qualifiedAt, days: $0.days)
        }
        let metadata = fixture.tracks.mapValues { meta -> RecapMeta in
            var copy = meta
            copy.artwork = "/art/\(meta.title).jpg"
            return copy
        }
        let period = try XCTUnwrap(Recap.period(fixture.periodId))
        let summary = Recap.build(sessions, period: period, metadata: metadata, now: fixture.now)
        XCTAssertEqual(summary, expected)
        XCTAssertTrue(summary.totals.qualifies)
        XCTAssertEqual(Recap.availablePeriods(sessions, now: fixture.now), [
            .init(id: "2026", kind: "year", partial: true, listenedMs: 3_760_000, activeDays: 9),
            .init(id: "2026-11", kind: "month", partial: false, listenedMs: 3_260_000, activeDays: 7)
        ])
        let annual = RecapRepository.annual(sessions: sessions, metadata: metadata, now: fixture.now)
        XCTAssertEqual(annual.summary?.from, "2025-12-01")
        XCTAssertEqual(annual.summary?.to, "2026-12-23")
        XCTAssertEqual(annual.summary?.totals.listenedMs, 3_760_000)
    }

    func testAnnualHighlightSelectionAndCutoff() throws {
        let (fixture, _) = try fixture()
        let keys = fixture.tracks.keys.sorted()
        let period = try XCTUnwrap(Recap.period("2026"))
        let formatter = ISO8601DateFormatter()
        func play(_ i: Int, _ day: String, _ hour: Int, _ qualified: Bool = true) throws -> RecapSession {
            let start = try XCTUnwrap(formatter.date(from: "\(day)T\(hour):00:00Z"))
            return RecapSession(key: keys[i], startedAt: start, qualifiedAt: qualified ? start : nil,
                                days: [day: qualified ? 180_000 : 2035])
        }
        let now = try XCTUnwrap(formatter.date(from: "2026-12-25T18:00:00Z"))
        func build(_ rows: [RecapSession]) -> RecapSummary {
            Recap.build(rows.reversed(), period: period, metadata: fixture.tracks, now: now)
        }
        var rows = try [play(1, "2026-12-09", 12), play(0, "2026-12-10", 12, false),
                        play(0, "2026-12-17", 12), play(0, "2026-12-18", 12),
                        play(1, "2026-12-19", 12, false), play(0, "2026-12-23", 12),
                        play(0, "2026-12-24", 12)]
        let growth = build(rows)
        XCTAssertEqual(growth.highlight?.kind, .obsession)
        XCTAssertEqual(growth.highlight?.firstListenMs, 2035)
        XCTAssertEqual(growth.highlight?.plays, 3)
        XCTAssertEqual(growth.highlight?.from, "2026-12-17")
        XCTAssertEqual(growth.highlight?.to, "2026-12-23")
        XCTAssertEqual(Recap.period("2027")?.from, "2026-12-01")
        XCTAssertEqual(Recap.period("2027")?.to, "2027-11-30")
        rows.remove(at: 4)
        let loop = build(rows)
        XCTAssertEqual(loop.highlight?.kind, .loop)
        XCTAssertEqual(loop.highlight?.plays, 3)
        XCTAssertEqual(RecapStoryFormat.buildSlides(for: loop).dropLast().last?.trackKey, keys[0])
        let wire = try JSONEncoder().encode(RecapWireSummary(loop))
        XCTAssertEqual(try JSONDecoder().decode(RecapWireSummary.self, from: wire).asSummary().highlight, loop.highlight)
        rows[2].synthetic = true
        XCTAssertEqual(build(rows).highlight?.kind, .obsession)
    }

    func testRankingPeriodsAndFullStoryOrder() throws {
        let (_, summary) = try fixture()
        XCTAssertEqual(ListeningPeriod.allCases.map(\.rawValue), ["sevenDays", "thirtyDays", "thisYear", "all"])
        XCTAssertEqual(RecapStoryFormat.buildSlides(for: summary).map(\.kind), [
            .intro, .minutes, .topTrack, .topTracks, .topArtist, .topArtists, .topAlbum, .topAlbums,
            .topGenres, .hour, .weekday, .streak, .discoveries, .summary
        ])
    }

    func testArtistPortraitIsNeverReplacedByTheSongCover() throws {
        var (_, summary) = try fixture()
        let artist = try XCTUnwrap(summary.top.artists.first)
        let cover = try XCTUnwrap(summary.top.tracks.first { $0.key == artist.trackKey }?.artwork)
        XCTAssertNil(RecapWireSummary(summary).top.artists.first?.artwork)
        let portrait = "https://openfy-fixture.invalid/portrait.jpg"
        summary.top.artists[0].artwork = portrait
        let wire = RecapWireSummary(summary)
        XCTAssertEqual(wire.top.artists.first?.artwork, portrait)
        XCTAssertEqual(wire.top.tracks.first { $0.key == artist.trackKey }?.artwork, cover)
    }

    @MainActor
    func testUnreadableHistoryDoesNotBecomeEmptyProgress() async throws {
        let database = try LibraryDatabase.inMemory()
        let library = LibraryRepository(database: database, filesRoot: FileManager.default.temporaryDirectory)
        try await database.writer.write { db in try db.execute(sql: "DROP TABLE listening_sessions") }
        do {
            _ = try await RecapRepository.annual(library: library)
            XCTFail("An unreadable history should propagate its database error")
        } catch is DatabaseError {
            // Expected: a failed query must not be presented as zero listening time.
        }
    }

    @MainActor
    /// A simulator that has just started needs from seconds to more than half a minute to launch its first WebKit
    /// process, before asking for any file of the player. The 40 seconds of the player are not for that.
    @MainActor
    private func startWebKit() async throws {
        let web = WKWebView(frame: .zero)
        web.loadHTMLString("<title>ready</title>", baseURL: nil)
        let deadline = Date().addingTimeInterval(60)
        while Date() < deadline {
            if (try? await web.evaluateJavaScript("document.title")) as? String == "ready" { return }
            try await Task.sleep(for: .milliseconds(200))
        }
        XCTFail("El simulador no puso en marcha WebKit en 60 segundos.")
    }

    func testBundledPlayerRendersAndExportsOnWebKit() async throws {
        executionTimeAllowance = 120
        try await startWebKit()
        let (_, summary) = try fixture()
        let controller = RecapWebController()
        let firstSlide = expectation(description: "Native player rendered the first story")
        let export = expectation(description: "WebKit fetched the audio cut and exported a PNG")
        var image = Data()
        var announced = false
        let player = RecapWebView(
            controller: controller,
            safeAreaInsets: .init(top: 0, bottom: 0, left: 0, right: 0),
            isPaused: true,
            checkMode: true,
            allowFixtureArtwork: true,
            exportAudio: { key, cue, ms in
                XCTAssertEqual(key, "fixture")
                XCTAssertEqual(cue, 350)
                XCTAssertEqual(ms, 5000)
                return Data([7, 11, 13])
            },
            onMessage: { message in
                switch message {
                case .ready:
                    controller.send(.initPlayer(.init(
                        summary: summary, locale: .esMX, platform: .ios,
                        reducedMotion: true, initialPaused: true
                    )))
                case let .slideChanged(index, _, slideId, _, _, _, _, _) where !announced:
                    XCTAssertEqual(index, 0)
                    XCTAssertEqual(slideId, "intro")
                    announced = true
                    firstSlide.fulfill()
                case let .shareChunk(requestId, name, offset, last, base64):
                    XCTAssertTrue(name.hasSuffix("-01.png"))
                    XCTAssertEqual(offset, image.count)
                    image.append(Data(base64Encoded: base64) ?? Data())
                    controller.send(.shareResult(requestId: requestId, ok: true))
                    if last { export.fulfill() }
                default:
                    break
                }
            },
            onFailure: { XCTFail($0) }
        )
        #if os(macOS)
        let host = NSHostingController(rootView: player)
        let window = MacTestHost.show(host.view)
        defer { MacTestHost.close(window) }
        #else
        let host = UIHostingController(rootView: player)
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let previousWindow = scene?.keyWindow
        let window = scene.map { UIWindow(windowScene: $0) }
            ?? UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
            previousWindow?.makeKey()
        }
        host.view.layoutIfNeeded()
        #endif
        await fulfillment(of: [firstSlide], timeout: 45)
        guard announced else { return }
        func findWebView(_ view: PlatformView) -> WKWebView? {
            if let web = view as? WKWebView { return web }
            for child in view.subviews {
                if let web = findWebView(child) { return web }
            }
            return nil
        }
        let web = try XCTUnwrap(findWebView(host.view))
        let script = """
        document.getElementById('openSave').click();
        fetch('/audio?key=fixture&cue=350&ms=5000&exportId=42&index=0&count=1').then(r=>r.text()).then(result=>{
            if (result==='OK') {
                document.querySelector('#saveSheet [data-format=png]').click();
            }
        });
        document.querySelectorAll('#saveSheet [data-format]').length
        """
        let count = try await web.evaluateJavaScript(script)
        XCTAssertEqual(count as? Int, 5)
        await fulfillment(of: [export], timeout: 15)
        let clips = try controller.soundtrack.take(requestId: "42-0")
        XCTAssertEqual(clips.first?.data, Data([7, 11, 13]))
        XCTAssertEqual(clips.first?.milliseconds, 5000)
        let png = try XCTUnwrap(PlatformImage(data: image))
        XCTAssertEqual(png.size, CGSize(width: 1080, height: 1920))

        // The last chunk is delivered before WebKit processes the native shareResult.
        // Finish that round trip and release the renderer while its window is still visible.
        let finished = try await web.evaluateJavaScript("""
        (() => {
            const button = document.querySelector('#saveSheet [data-format=png]');
            const acknowledged = !!button && !button.disabled && document.querySelector('progress').hidden;
            window.dispatchEvent(new PageTransitionEvent('pagehide'));
            return acknowledged && !window.__OPENFY_RECAP__;
        })()
        """)
        XCTAssertEqual(finished as? Bool, true)
        await web.setAllMediaPlaybackSuspended(true)
    }

    func testPreviewRestoresOnlyItsOwnPause() {
        let pause = RecapMainPause(songID: "a", revision: 8)
        XCTAssertTrue(pause.canResume(songID: "a", revision: 8, status: .paused))
        XCTAssertFalse(pause.canResume(songID: "a", revision: 9, status: .paused))
        XCTAssertFalse(pause.canResume(songID: "b", revision: 8, status: .paused))
        XCTAssertFalse(pause.canResume(songID: "a", revision: 8, status: .playing))
        XCTAssertFalse(pause.canResume(songID: nil, revision: 8, status: .idle))
    }

    func testCalendarAndProgress() throws {
        XCTAssertNil(Recap.period("2026-13"))
        XCTAssertNil(Recap.period("2026-1"))
        XCTAssertEqual(Recap.period("2024-02")?.to, "2024-02-29")
        let period = try XCTUnwrap(Recap.period("2026"))
        let before = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-01T05:59:59Z"))
        XCTAssertFalse(period.available(on: before))
        XCTAssertTrue(period.available(on: before.addingTimeInterval(1)))
        let session = RecapSession(key: "a", startedAt: before, qualifiedAt: nil, days: ["2026-11-30": 90_000])
        let result = RecapRepository.annual(sessions: [session], metadata: [:], now: before)
        XCTAssertNil(result.summary)
        XCTAssertEqual(result.year, 2026)
        XCTAssertEqual(result.remainingMinutes, 29)
        XCTAssertEqual(result.remainingDays, 2)
        XCTAssertEqual(result.remainingTracks, 4)
    }

    func testRemoteReplayAndHistoricalResidualAreCountedOnlyOnce() throws {
        let database = try LibraryDatabase.inMemory()
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-11-02T16:00:00Z"))
        let timestamp = Int64(now.timeIntervalSince1970 * 1000)
        let song = SongRecord(id: "local-id", title: "Alba", artist: "Luz Norte", source: "local", hash: "abc")
        try database.writer.write { db in
            try song.insert(db)
            let session = ListeningSessionRecord(
                id: "remote", deviceId: "pc", trackKey: "portable:abc", entryJson: "{}",
                startedAt: timestamp, updatedAt: timestamp, listenedMs: 60_000,
                daysJson: #"{"2026-11-02":60000}"#, qualifiedAt: timestamp, remote: true
            )
            try session.save(db)
            try session.save(db)
            try ListeningRecord(id: "daily", songId: song.id, day: "2026-11-02", listenedMs: 90_000,
                                plays: 2, lastPlayedAt: timestamp).insert(db)
        }
        let history = try database.writer.read { db in try RecapRepository.readHistory(db) }
        let period = try XCTUnwrap(Recap.period("2026-11"))
        let result = Recap.build(history.sessions, period: period, metadata: history.metadata, now: now)
        XCTAssertEqual(result.totals.listenedMs, 90_000)
        XCTAssertEqual(result.totals.plays, 2)
        XCTAssertEqual(result.totals.distinctTracks, 1)
        XCTAssertEqual(result.top.tracks.first?.item?.id, song.id)
    }

    func testAlbumGroupingAndRankingBeforePagination() {
        let songs = (0..<55).map { index -> MostPlayedSong in
            let song = SongRecord(id: String(index), title: "Canción", artist: "Luz", album: "Mareas")
            return MostPlayedSong(song: song, plays: index, listenedMs: Int64(55 - index) * 60_000)
        }
        let snapshot = MostPlayedSnapshot(totals: .zero, songs: songs, artists: [])
        let minutes = LibraryQuery.recapRanking(snapshot, byMinutes: true)
        XCTAssertEqual(minutes.songs.count, 55)
        XCTAssertEqual(minutes.songs.first?.id, "0")
        XCTAssertEqual(minutes.albums.count, 1)
        XCTAssertEqual(minutes.albums.first?.plays, 1_485)
        XCTAssertEqual(LibraryQuery.recapRanking(snapshot, byMinutes: false).songs.first?.id, "54")
    }

    func testBridgeContractRoundTrip() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(
            forResource: "recap-bridge-contract", withExtension: "json", subdirectory: "fixtures"
        ))
        let data = try Data(contentsOf: url)
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(root["protocolVersion"] as? Int, RecapBridgeConstants.protocolVersion)

        let decoder = JSONDecoder()

        let summaryObject = try XCTUnwrap(root["summary"])
        let summaryData = try JSONSerialization.data(withJSONObject: summaryObject)
        let wireSummary = try decoder.decode(RecapWireSummary.self, from: summaryData)
        let reencodedSummary = try JSONSerialization.jsonObject(with: RecapBridge.encodeJSON(wireSummary))
        assertJSONEqual(reencodedSummary, summaryObject, path: "summary")
        XCTAssertEqual(wireSummary.asSummary().top.tracks.count, 3)

        let hostMessages = try XCTUnwrap(root["hostToPlayer"] as? [Any])
        XCTAssertFalse(hostMessages.isEmpty)
        for (index, rawMessage) in hostMessages.enumerated() {
            let messageData = try JSONSerialization.data(withJSONObject: rawMessage)
            let decoded = try decoder.decode(RecapHostToPlayerMessage.self, from: messageData)
            let encodedData = try RecapBridge.encodeJSON(decoded)
            let reencoded = try JSONSerialization.jsonObject(with: encodedData)
            assertJSONEqual(reencoded, rawMessage, path: "hostToPlayer[\(index)]")
            let jsLiteral = try RecapBridge.encodeForJavaScript(decoded)
            XCTAssertFalse(jsLiteral.contains("\u{2028}"))
            XCTAssertFalse(jsLiteral.contains("\u{2029}"))
        }

        let playerMessages = try XCTUnwrap(root["playerToHost"] as? [Any])
        XCTAssertFalse(playerMessages.isEmpty)
        for (index, rawMessage) in playerMessages.enumerated() {
            let messageData = try JSONSerialization.data(withJSONObject: rawMessage)
            let decoded = try decoder.decode(RecapPlayerToHostMessage.self, from: messageData)
            let encodedData = try RecapBridge.encodeJSON(decoded)
            let reencoded = try JSONSerialization.jsonObject(with: encodedData)
            assertJSONEqual(reencoded, rawMessage, path: "playerToHost[\(index)]")
            XCTAssertEqual(RecapBridge.decodePlayerMessage(from: rawMessage), decoded)
            let rawText = try XCTUnwrap(String(data: messageData, encoding: .utf8))
            XCTAssertEqual(RecapBridge.decodePlayerMessage(from: rawText), decoded)
        }
    }

    func testBridgeRejectsMissingRequiredNullableKeys() throws {
        let missingTrackKey = #"{"protocol":1,"type":"motionResolved","slideId":"topTrack","url":null}"#
        XCTAssertNil(RecapBridge.decodePlayerMessage(from: missingTrackKey))
        XCTAssertThrowsError(try JSONDecoder().decode(RecapHostToPlayerMessage.self, from: Data(missingTrackKey.utf8)))
    }

    func testSchemeHandlerArtworkValidation() throws {
        let allowed = [
            "https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg",
            "https://lh3.googleusercontent.com/sample=w512-h512",
            "https://yt3.ggpht.com/avatar=s512",
            "https://img.youtube.com/vi/dQw4w9WgXcQ/0.jpg",
        ]
        for raw in allowed {
            let url = try XCTUnwrap(URL(string: raw))
            XCTAssertTrue(RecapSchemeHandler.isAllowedArtworkURL(url, allowFixtureHost: false), raw)
        }

        let blocked = [
            "http://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg",
            "https://ytimg.com.evil.example/cover.jpg",
            "https://evil.example/cover.jpg",
            "https://user:pass@i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg",
            "https://i.ytimg.com:8443/vi/dQw4w9WgXcQ/hqdefault.jpg",
        ]
        for raw in blocked {
            let url = try XCTUnwrap(URL(string: raw))
            XCTAssertFalse(RecapSchemeHandler.isAllowedArtworkURL(url, allowFixtureHost: false), raw)
        }

        let fixtureURL = try XCTUnwrap(URL(string: "https://openfy-fixture.invalid/artist-album.png"))
        XCTAssertFalse(RecapSchemeHandler.isAllowedArtworkURL(fixtureURL, allowFixtureHost: false))
        XCTAssertTrue(RecapSchemeHandler.isAllowedArtworkURL(fixtureURL, allowFixtureHost: true))

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("openfy-recap-scheme-test-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("artwork", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }

        XCTAssertEqual(
            RecapSchemeHandler.resolveLocalArtworkURL(src: "artwork/cover.jpg", artworkRoot: root)?.lastPathComponent,
            "cover.jpg"
        )
        XCTAssertEqual(
            RecapSchemeHandler.resolveLocalArtworkURL(src: "/api/artwork/deadbeef.webp", artworkRoot: root)?.lastPathComponent,
            "deadbeef.webp"
        )
        XCTAssertNil(RecapSchemeHandler.resolveLocalArtworkURL(src: "../secret.jpg", artworkRoot: root))
        XCTAssertNil(RecapSchemeHandler.resolveLocalArtworkURL(src: "artwork/../../etc/passwd.jpg", artworkRoot: root))
        XCTAssertNil(RecapSchemeHandler.resolveLocalArtworkURL(src: "file:///etc/passwd.jpg", artworkRoot: root))
        XCTAssertNil(RecapSchemeHandler.resolveLocalArtworkURL(src: "artwork/vector.svg", artworkRoot: root))
    }

    private func assertJSONEqual(_ actual: Any, _ expected: Any, path: String, file: StaticString = #filePath, line: UInt = #line) {
        if expected is NSNull {
            XCTAssertTrue(actual is NSNull, "Expected null at \(path), got \(actual)", file: file, line: line)
            return
        }
        if let expectedDict = expected as? [String: Any] {
            guard let actualDict = actual as? [String: Any] else {
                XCTFail("Expected object at \(path), got \(actual)", file: file, line: line)
                return
            }
            XCTAssertEqual(Set(actualDict.keys), Set(expectedDict.keys), "Key mismatch at \(path)", file: file, line: line)
            for (key, expectedValue) in expectedDict {
                guard let actualValue = actualDict[key] else { continue }
                assertJSONEqual(actualValue, expectedValue, path: "\(path).\(key)", file: file, line: line)
            }
            return
        }
        if let expectedArray = expected as? [Any] {
            guard let actualArray = actual as? [Any] else {
                XCTFail("Expected array at \(path), got \(actual)", file: file, line: line)
                return
            }
            XCTAssertEqual(actualArray.count, expectedArray.count, "Array length mismatch at \(path)", file: file, line: line)
            for (idx, expectedItem) in expectedArray.enumerated() where idx < actualArray.count {
                assertJSONEqual(actualArray[idx], expectedItem, path: "\(path)[\(idx)]", file: file, line: line)
            }
            return
        }
        if let expectedNumber = expected as? NSNumber, let actualNumber = actual as? NSNumber {
            let expectedIsBool = CFGetTypeID(expectedNumber) == CFBooleanGetTypeID()
            let actualIsBool = CFGetTypeID(actualNumber) == CFBooleanGetTypeID()
            XCTAssertEqual(actualIsBool, expectedIsBool, "Bool/number mismatch at \(path)", file: file, line: line)
            if expectedIsBool {
                XCTAssertEqual(actualNumber.boolValue, expectedNumber.boolValue, "Bool mismatch at \(path)", file: file, line: line)
            } else {
                XCTAssertEqual(actualNumber.doubleValue, expectedNumber.doubleValue, accuracy: 0.0001, "Number mismatch at \(path)", file: file, line: line)
            }
            return
        }
        if let expectedString = expected as? String {
            XCTAssertEqual(actual as? String, expectedString, "String mismatch at \(path)", file: file, line: line)
            return
        }
        XCTFail("Unhandled JSON value at \(path)", file: file, line: line)
    }
}
