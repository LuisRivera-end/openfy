import XCTest
@testable import Openfy

final class MacDiscordTests: XCTestCase {
    private final class Socket: DiscordTransport {
        var descriptor: Int32 { -1 }
        var attempts = 0
        var fail = false
        var reject = false
        var closed = false
        var values: [DiscordActivity?] = []
        func connect() throws {
            attempts += 1
            if fail { throw DiscordError.connection }
            closed = false
        }
        func receive() throws {
            if reject { reject = false; throw DiscordError.rejected }
        }
        func publish(_ activity: DiscordActivity?) { values.append(activity) }
        func close() { closed = true }
    }

    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func song(_ sequence: UInt64 = 1, _ status: DiscordSample.Status = .playing) -> DiscordSample {
        let track = Track(videoId: "abc", title: "Tema", artists: ["Artista"], album: "Disco",
                          artwork: "https://i.ytimg.com/test.png", duration: 180)
        return DiscordSample(generation: 1, sequence: sequence, track: track, status: status,
                             position: 30, duration: 180, captured: now)
    }

    func testClockAndStates() throws {
        let activity = try XCTUnwrap(song().activity(at: now))
        XCTAssertEqual(activity.start, now.addingTimeInterval(-30))
        XCTAssertEqual(activity.end, now.addingTimeInterval(150))
        XCTAssertEqual(activity.state, "Artista · Disco")
        for status in [DiscordSample.Status.idle, .ended, .loading, .failed] {
            XCTAssertNil(song(1, status).activity(at: now))
        }
        let paused = try XCTUnwrap(song(1, .paused).activity(at: now))
        XCTAssertNil(paused.start)
        XCTAssertEqual(paused.state, "En pausa · Artista · Disco")
        for duration in [0, -1, Double.infinity, .nan, 31536000] {
            var sample = song()
            sample.duration = duration
            XCTAssertNil(sample.activity(at: now)?.start)
        }
        let waiting = song(2, .buffering)
        XCTAssertNotNil(waiting.activity(at: now.addingTimeInterval(1.999))?.start)
        XCTAssertNil(waiting.activity(at: now.addingTimeInterval(2))?.start)
        XCTAssertEqual(waiting.activity(at: now.addingTimeInterval(2))?.state, "Cargando… · Artista · Disco")
    }

    func testPrivateArtworkAndUnicode() {
        for url in ["file:///private/a.jpg", "https://localhost/a", "https://x.lan/a", "https://x.local/a",
                    "http://example.org/a", "https://x.org/a?sig=1", "https://x.org/#x", "https://user@x.org/",
                    "https://192.168.1.1/", "https://[::1]/", "https://x.org/" + String(repeating: "x", count: 256)] {
            XCTAssertNil(DiscordActivity.artwork(url))
        }
        let title = String(repeating: "a", count: 126)
        XCTAssertEqual(DiscordActivity.text(title + "👩🏽‍🎤abcdef"), title + "…")
        XCTAssertEqual(DiscordActivity.text(" a\n b "), "a b")
        var local = song()
        local.track = Track(videoId: "", title: "", artists: [], album: nil, artwork: "https://x.org/a",
                            duration: 10, source: "local")
        XCTAssertEqual(local.activity(at: now)?.image, "openfy")
    }

    func testRestoredQueueDebounceSeekStaleDisableAndShutdown() throws {
        let socket = Socket()
        let session = DiscordSession { socket }
        session.update(song(1, .paused), enabled: true, now: now)
        session.tick(now)
        XCTAssertTrue(socket.values.isEmpty)
        session.update(song(2), enabled: true, now: now)
        session.tick(now)
        var sought = song(4)
        sought.position = 5
        session.update(song(3), enabled: true, now: now)
        session.update(sought, enabled: true, now: now)
        session.update(song(2), enabled: true, now: now)
        session.tick(now.addingTimeInterval(0.249))
        XCTAssertEqual(socket.values.count, 1)
        session.tick(now.addingTimeInterval(0.25))
        XCTAssertEqual(socket.values.count, 2)
        XCTAssertEqual(socket.values.compactMap { $0 }.last?.start, now.addingTimeInterval(-5))
        session.update(song(5, .paused), enabled: false, now: now)
        session.tick(now)
        XCTAssertTrue(socket.closed)
        XCTAssertNil(socket.values.last ?? nil)
        session.update(song(6, .paused), enabled: true, now: now)
        session.tick(now)
        XCTAssertNil(socket.values.compactMap { $0 }.last?.start)
        session.close()
        let count = socket.values.count
        session.tick(now)
        XCTAssertEqual(socket.values.count, count)
        XCTAssertTrue(socket.closed)
    }

    func testBackoffAndImageRetry() {
        let socket = Socket()
        socket.fail = true
        let session = DiscordSession { socket }
        defer { session.close() }
        session.update(song(), enabled: true, now: now)
        session.tick(now)
        session.tick(now.addingTimeInterval(14.999))
        XCTAssertEqual(socket.attempts, 1)
        socket.fail = false
        socket.reject = true
        session.tick(now.addingTimeInterval(15))
        XCTAssertEqual(socket.attempts, 2)
        XCTAssertEqual(socket.values.compactMap { $0 }.map(\.image), ["https://i.ytimg.com/test.png", "openfy"])
    }

    func testSupersededHandshakeAndReconnectDoNotReplayTheOldSong() {
        let socket = Socket()
        let session = DiscordSession { socket }
        defer { session.close() }
        session.update(song(), enabled: true, now: now)
        session.tick(now, superseded: { true })
        XCTAssertTrue(socket.values.isEmpty)
        var latest = song(2)
        latest.generation = 2
        latest.position = 55
        session.update(latest, enabled: true, now: now)
        session.update(song(999), enabled: true, now: now)
        session.tick(now)
        XCTAssertEqual(socket.values.compactMap { $0?.start }, [now.addingTimeInterval(-55)])
        session.tick(now.addingTimeInterval(5))
        XCTAssertEqual(socket.values.count, 1)
        latest.sequence += 1
        session.update(latest, enabled: false, now: now)
        session.tick(now)
        XCTAssertTrue(socket.closed)
        session.close()
        XCTAssertTrue(socket.closed)
    }

    func testFraming() throws {
        XCTAssertEqual(try DiscordSocket.frame(1, Data([7, 8])), Data([1, 0, 0, 0, 2, 0, 0, 0, 7, 8]))
        XCTAssertThrowsError(try DiscordSocket.frame(1, Data(count: 65537)))
    }
}
