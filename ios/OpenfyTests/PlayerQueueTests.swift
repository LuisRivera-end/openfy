import XCTest
@testable import Openfy

final class PlayerQueueTests: XCTestCase {
    private func track(_ id: String) -> Track {
        Track(videoId: id, title: id, artists: [], album: nil, artwork: nil, duration: 123)
    }

    private func state(_ mode: ShuffleMode) -> QueueState {
        let original = ["a", "b", "c", "d", "e"]
        let keys = mode == .off ? original : ["a", "c", "e", "b", "d"]
        return QueueState(queue: keys.map(track), keys: keys, originalOrder: original, index: 1, shuffleMode: mode)
    }

    func testNaturalEndAndRepeatCycle() {
        XCTAssertEqual(RepeatMode.off.next, .all)
        XCTAssertEqual(RepeatMode.all.next, .one)
        XCTAssertEqual(RepeatMode.one.next, .off)
        XCTAssertNil(PlaybackSession.nextIndex(after: 2, count: 3))
        XCTAssertEqual(PlaybackSession.nextIndex(after: 1, count: 3, repeatMode: .one), 1)
        XCTAssertEqual(PlaybackSession.nextIndex(after: 2, count: 3, repeatMode: .all), 0)
        XCTAssertEqual(PlaybackSession.nextIndex(after: 0, count: 1, repeatMode: .all), 0)
        XCTAssertNil(PlaybackSession.nextIndex(after: 0, count: 0, repeatMode: .one))
    }

    func testAddAndPlayNextPreserveDuplicateIdentityAndOriginalOrder() {
        for mode in ShuffleMode.allCases {
            var queue = state(mode)
            let previous = queue.upcoming.map(\.id)
            let current = queue.entries[queue.index].id
            queue.insert([track("d"), track("z")], playNext: false)
            XCTAssertEqual(queue.upcoming.suffix(2).map(\.track.title), ["d", "z"])
            let appended = queue.upcoming.suffix(2).map(\.id)
            queue.insert([track("d"), track("d")], playNext: true)
            let next = queue.upcoming.prefix(2).map(\.id)
            XCTAssertEqual(queue.upcoming.map(\.id), next + previous + appended)
            XCTAssertEqual(Set(queue.entries.map(\.id)).count, 9)
            XCTAssertEqual(Set(queue.entries.map(\.id)), Set(queue.originalOrder))
            let anchor = queue.originalOrder.firstIndex(of: current)!
            XCTAssertEqual(Array(queue.originalOrder.dropFirst(anchor + 1).prefix(2)), next)
            XCTAssertEqual(Array(queue.originalOrder.suffix(2)), appended)
        }
    }

    func testMoveChangesActualNextAndPreservesHistory() throws {
        for mode in ShuffleMode.allCases {
            var queue = state(mode)
            let prefix = queue.entries.prefix(2).map(\.id)
            let last = try XCTUnwrap(queue.upcoming.last)
            let original = queue.originalOrder
            queue.moveUpcoming(fromOffsets: IndexSet(integer: 2), toOffset: 0)
            let index = try XCTUnwrap(PlaybackSession.nextIndex(after: queue.index, count: queue.entries.count))
            XCTAssertEqual(queue.entries[index].id, last.id)
            XCTAssertEqual(queue.upcoming.first?.id, last.id)
            XCTAssertEqual(queue.entries.prefix(2).map(\.id), prefix)
            XCTAssertEqual(queue.originalOrder, mode == .off ? queue.entries.map(\.id) : original)
            queue.moveUpcoming(fromOffsets: IndexSet(integer: 0), toOffset: 3)
            XCTAssertEqual(queue.upcoming.last?.id, last.id)
        }
    }

    func testRemoveOnlyPendingEntryByKey() {
        var queue = state(.smart)
        queue.insert([track("b")], playNext: true)
        let duplicate = queue.upcoming[0].id
        queue.removeUpcoming(id: duplicate)
        queue.removeUpcoming(id: "c")
        XCTAssertEqual(queue.entries.map(\.id), ["a", "c", "e", "b", "d"])
        XCTAssertFalse(queue.originalOrder.contains(duplicate))
        XCTAssertEqual(queue.upcoming.first?.id, "e")
    }

    func testTimerDeadlineAndSleepOverrideAllModes() {
        let now = Date(timeIntervalSince1970: 100)
        XCTAssertEqual(SleepTimer.end(minutes: 15, now: now), now.addingTimeInterval(900))
        for mode in [RepeatMode.off, .all, .one] {
            XCTAssertNil(PlaybackSession.nextIndex(after: 0, count: 2, repeatMode: mode, sleepAtTrackEnd: true))
            XCTAssertNil(PlaybackSession.nextIndex(after: 1, count: 2, repeatMode: mode, sleepAtTrackEnd: true))
        }
    }

    func testLegacySessionAndRepeatRoundTrip() throws {
        let data = Data(#"{"queue":[{"videoId":"a","artists":[],"title":"A"}],"index":0,"position":3}"#.utf8)
        var session = try JSONDecoder().decode(PlaybackSession.self, from: data)
        XCTAssertNil(session.repeatMode)
        session.repeatMode = .one
        session.queueContext = "Favoritas"
        let encoded = try JSONEncoder().encode(session)
        XCTAssertEqual(try JSONDecoder().decode(PlaybackSession.self, from: encoded), session)
    }
}
