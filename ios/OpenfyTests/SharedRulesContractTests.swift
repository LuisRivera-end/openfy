import Foundation
import XCTest
@testable import Openfy

/// Rules pinned by the fixtures shared with web, Windows and Android.
final class SharedRulesContractTests: XCTestCase {
    private func fixture<T: Decodable>(_ name: String, as type: T.Type) throws -> T {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: name, withExtension: "json", subdirectory: "fixtures"))
        return try JSONDecoder().decode(type, from: Data(contentsOf: url))
    }

    // MARK: - Alerts

    func testAlerts() throws {
        struct Contract: Decodable {
            struct Duration: Decodable { let success, info, failure: Int; let withAction: Int? }
            struct Reason: Decodable { let severity, action: String }
            struct Case: Decodable { let cause, code: String?; let status: Int?; let availability, accessReason: String?; let reason: String }
            struct Retry: Decodable { let recovery: String?; let online, retry: Bool }
            let duration: Duration
            let reasons: [String: Reason]
            let operations: [String]
            let classification: [Case]
            let playbackRetry: [Retry]
        }
        let contract = try fixture("alerts-contract", as: Contract.self)
        XCTAssertEqual(Alerts.duration(.success, hasAction: false), contract.duration.success)
        XCTAssertEqual(Alerts.duration(.info, hasAction: false), contract.duration.info)
        XCTAssertEqual(Alerts.duration(.error, hasAction: false), contract.duration.failure)
        XCTAssertEqual(Alerts.duration(.error, hasAction: true), contract.duration.withAction)
        XCTAssertEqual(Alerts.operations, contract.operations)
        XCTAssertEqual(Set(AlertReason.allCases.map(\.rawValue)), Set(contract.reasons.keys))
        for reason in AlertReason.allCases {
            XCTAssertEqual(reason.severity.rawValue, contract.reasons[reason.rawValue]?.severity, reason.rawValue)
            XCTAssertEqual(reason.action.rawValue, contract.reasons[reason.rawValue]?.action, reason.rawValue)
        }
        for item in contract.classification {
            let failure = AlertFailure(cause: item.cause, code: item.code, status: item.status,
                                       availability: item.availability, accessReason: item.accessReason)
            XCTAssertEqual(Alerts.classify(failure).rawValue, item.reason, "\(item)")
        }
        for item in contract.playbackRetry {
            let recovery = try item.recovery.map { try XCTUnwrap(RecoveryAction(rawValue: $0)) }
            XCTAssertEqual(Alerts.playbackRetry(recovery: recovery, online: item.online), item.retry, "\(item)")
        }
    }

    func testAlertsNeverShowTechnicalText() {
        let spanish = Locale(identifier: "es-MX")
        let errors: [Error] = [
            AudioStreamError.badStatus(403), AudioStreamError.truncated, ProviderHTTPError.hostRejected, DecipherError.timeout,
            ProviderError.provider(code: nil, message: "HTTP 403", statusCode: 403), LibraryError.io("SQLITE_FULL"),
            URLError(.timedOut), NSError(domain: "app.openfy.audio", code: 404),
        ]
        for error in errors {
            let text = Alerts.text("play", Alerts.classify(Alerts.failure(error, online: true)), locale: spanish)
            XCTAssertTrue(text.hasPrefix("No se pudo reproducir la canción. "), text)
            XCTAssertNil(text.range(of: #"HTTP|SQLITE|[45][0-9]{2}|alerts\."#, options: .regularExpression), text)
        }
        XCTAssertEqual(Alerts.classify(Alerts.failure(AudioStreamError.badStatus(403), online: true)), .server)
        XCTAssertEqual(Alerts.classify(Alerts.failure(URLError(.timedOut), online: false)), .offline)
    }

    // MARK: - Search

    func testSearchSuggestions() throws {
        struct Contract: Decodable {
            struct Normalize: Decodable { let input, output: String }
            struct Visible: Decodable { let name, query: String; let suggestions, visible: [String] }
            let minChars, debounceMs, maxVisible: Int
            let normalize: [Normalize]
            let visible: [Visible]
        }
        let contract = try fixture("search-suggestions-contract", as: Contract.self)
        XCTAssertEqual(SearchSuggestions.minChars, contract.minChars)
        XCTAssertEqual(SearchSuggestions.debounceMs, contract.debounceMs)
        XCTAssertEqual(SearchSuggestions.maxVisible, contract.maxVisible)
        for item in contract.normalize {
            XCTAssertEqual(Array(SearchSuggestions.normalize(item.input).unicodeScalars), Array(item.output.unicodeScalars), item.input)
        }
        for item in contract.visible {
            XCTAssertEqual(SearchSuggestions.visible(query: item.query, suggestions: item.suggestions), item.visible, item.name)
        }
    }

    @MainActor
    func testRecentSearches() throws {
        struct Contract: Decodable {
            struct Key: Decodable { let input, output: String }
            struct Change: Decodable { let name: String; let items: [String]; let query: String; let result: [String] }
            struct Restore: Decodable { let name: String; let items, result: [String] }
            let maxCount: Int
            let key: [Key]
            let record, remove: [Change]
            let restore: [Restore]
        }
        let contract = try fixture("recent-searches-contract", as: Contract.self)
        XCTAssertEqual(RecentSearchesStore.maxCount, contract.maxCount)
        for item in contract.key { XCTAssertEqual(RecentSearchesStore.dedupeKey(item.input), item.output) }

        let suite = "openfy.test.recent.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        func store(_ items: [String]) -> RecentSearchesStore {
            defaults.set(items, forKey: "recent")
            return RecentSearchesStore(defaults: defaults, key: "recent")
        }
        for item in contract.record {
            let recent = store(item.items)
            recent.record(item.query)
            XCTAssertEqual(recent.items, item.result, item.name)
        }
        for item in contract.remove {
            let recent = store(item.items)
            recent.remove(item.query)
            XCTAssertEqual(recent.items, item.result, item.name)
        }
        for item in contract.restore { XCTAssertEqual(store(item.items).items, item.result, item.name) }
    }

    func testAccentsNeverMatterInTheLibrary() {
        let song = SongRecord(id: "s", title: "Canción", artist: "Beyoncé", album: "Éxitos")
        for query in ["cancion", "BEYONCE", "exitos", "Cancíon"] {
            XCTAssertEqual(LibraryQuery.filterAndSort(songs: [song], searchQuery: query).count, 1, query)
        }
    }

    // MARK: - Playback recovery

    func testQueueRecovery() throws {
        struct Contract: Decodable {
            struct Timing: Decodable { let skipDelayMs: Int; let retryDelaysMs: [Int]; let confirmMs, maxConsecutiveRestrictions: Int }
            struct Failure: Decodable { let code: String?; let status: Int?; let availability, accessReason: String?; let kind: String }
            struct Step: Decodable {
                let op: String; let id: String?; let hasNext, online: Bool?
                let action: String?; let number: Int?; let needsConfirmation: Bool?
            }
            struct Sequence: Decodable { let name: String; let steps: [Step] }
            struct Next: Decodable { let name: String; let ids, failed: [String]; let index: Int; let repeatOne: Bool; let next: Int? }
            let timing: Timing
            let classification: [Failure]
            let sequences: [Sequence]
            let nextIndex: [Next]
        }
        let contract = try fixture("queue-recovery-contract", as: Contract.self)
        XCTAssertEqual(QueueRecovery.skipDelayMs, contract.timing.skipDelayMs)
        XCTAssertEqual(QueueRecovery.retryDelaysMs, contract.timing.retryDelaysMs)
        XCTAssertEqual(QueueRecovery.confirmMs, contract.timing.confirmMs)
        XCTAssertEqual(QueueRecovery.maxRestrictions, contract.timing.maxConsecutiveRestrictions)
        for item in contract.classification {
            let kind = PlaybackFailureKind(code: item.code, status: item.status,
                                           availability: item.availability, accessReason: item.accessReason)
            XCTAssertEqual(kind.rawValue, item.kind, "\(item)")
        }
        for sequence in contract.sequences {
            var recovery = QueueRecovery()
            for step in sequence.steps {
                var notice: RecoveryNotice?
                switch step.op {
                case "restricted": notice = recovery.restricted(try XCTUnwrap(step.id), hasNext: try XCTUnwrap(step.hasNext))
                case "transport": notice = recovery.transport(try XCTUnwrap(step.id), online: try XCTUnwrap(step.online))
                case "changedItem": recovery.changedItem()
                case "confirmed": recovery.confirmed()
                case "newQueue": recovery.newQueue()
                default: XCTFail("Unknown operation \(step.op)")
                }
                XCTAssertEqual(notice?.action.rawValue, step.action, sequence.name)
                XCTAssertEqual(notice?.number, step.number, sequence.name)
                if let expected = step.needsConfirmation { XCTAssertEqual(recovery.needsConfirmation, expected, sequence.name) }
            }
        }
        for item in contract.nextIndex {
            var recovery = QueueRecovery()
            for id in item.failed { _ = recovery.restricted(id, hasNext: true) }
            XCTAssertEqual(recovery.nextIndex(item.index, ids: item.ids, repeatOne: item.repeatOne), item.next, item.name)
        }
    }

    // MARK: - Metered networks

    func testMusicVideoAccess() throws {
        struct Contract: Decodable {
            struct Case: Decodable { let name, network, access: String; let consent: Bool; let quality: Int }
            let access: [Case]
        }
        for item in try fixture("music-video-contract", as: Contract.self).access {
            let network: MusicVideoPlayer.NetworkState = switch item.network {
            case "unmetered": .unrestricted
            case "metered": .cellular
            default: .constrained
            }
            let expected: MusicVideoPlayer.Access = switch item.access {
            case "stream": .stream(cellular: item.quality == 360)
            case "consent": .consent
            default: .constrained
            }
            XCTAssertEqual(MusicVideoPlayer.access(for: network, consent: item.consent), expected, item.name)
        }
    }

    func testStreamAnalysisPolicy() throws {
        struct Contract: Decodable {
            struct Case: Decodable { let mode, network: String; let online, allowMetered, smartDuration, analyze: Bool }
            let streamAnalysis: [Case]
        }
        for item in try fixture("mix-contract", as: Contract.self).streamAnalysis {
            let result = MixNetworkPolicy.shouldAnalyzeStream(
                isOnline: item.online, isExpensive: item.network != "unmetered", isConstrained: item.network == "saver",
                analyzeOnCellular: item.allowMetered, transitionMode: try XCTUnwrap(TransitionMode(rawValue: item.mode)),
                smartDuration: item.smartDuration)
            XCTAssertEqual(result, item.analyze, "\(item)")
        }
    }

    // MARK: - Release notes

    func testReleaseNotes() throws {
        struct Contract: Decodable {
            struct Case: Decodable { let name: String; let lastSeen: String?; let current: String; let expected: [String] }
            let releases: [String]
            let cases: [Case]
        }
        let contract = try fixture("release-notes-contract", as: Contract.self)
        for item in contract.cases {
            XCTAssertEqual(ReleaseNotes.since(contract.releases, version: { $0 }, lastSeen: item.lastSeen, current: item.current),
                           item.expected, item.name)
        }
        XCTAssertFalse(ReleaseNotes.bundled.isEmpty)
    }

    func testReleaseNotesAppearOncePerUpdate() throws {
        let suite = "openfy.test.notes.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let notes = ["1.2.0", "1.1.0", "1.0.0"].map { ReleaseNote(version: $0, date: "2026-01-01", summary: nil, items: []) }
        func pending(_ current: String, existing: Bool = true) -> PendingReleaseNotes? {
            ReleaseNotes.resolvePending(notes, current: current, hasPreviousInstall: existing, defaults: defaults)
        }
        XCTAssertNil(pending("1.0.0", existing: false))
        XCTAssertEqual(defaults.string(forKey: ReleaseNotes.lastSeenKey), "1.0.0")
        let update = try XCTUnwrap(pending("1.2.0"))
        XCTAssertEqual(update.releases.map(\.version), ["1.2.0", "1.1.0"])
        XCTAssertEqual(update.sinceVersion, "1.0.0")
        XCTAssertNotNil(pending("1.2.0"), "Notes stay pending until they are dismissed")
        ReleaseNotes.markSeen("1.2.0", defaults: defaults)
        XCTAssertNil(pending("1.2.0"))
    }

    // MARK: - Queue, sleep timer and Recap

    func testSeveralPlayNextAdditionsKeepTheirOrder() {
        func track(_ id: String) -> Track {
            Track(videoId: id, title: id, artists: [], album: nil, artwork: nil, duration: 1)
        }
        var queue = QueueState(queue: ["a", "b"].map(track), keys: ["a", "b"], originalOrder: ["a", "b"], index: 0, shuffleMode: .off)
        queue.insert([track("x")], playNext: true)
        queue.insert([track("y")], playNext: true)
        XCTAssertEqual(queue.upcoming.map(\.track.title), ["x", "y", "b"])
    }

    func testSleepTimerFadesForThreeSeconds() {
        XCTAssertEqual(SleepTimer.fadeDuration, .seconds(3))
    }

    func testHomeShowsTheRecapOnlyInDecemberOfItsYear() throws {
        let format = ISO8601DateFormatter()
        func date(_ text: String) throws -> Date { try XCTUnwrap(format.date(from: text)) }
        XCTAssertTrue(Recap.isHomePeriodEligible("2026", now: try date("2026-12-15T12:00:00Z")))
        XCTAssertFalse(Recap.isHomePeriodEligible("2026", now: try date("2026-11-15T12:00:00Z")))
        XCTAssertFalse(Recap.isHomePeriodEligible("2026", now: try date("2027-01-15T12:00:00Z")))
    }

    // MARK: - Library and downloads

    func testAlbumsWithTheSameNameStaySeparate() {
        let songs = [
            SongRecord(id: "1", title: "A", artist: "Queen", album: "Greatest Hits"),
            SongRecord(id: "2", title: "B", artist: "ABBA", album: "Greatest Hits"),
            SongRecord(id: "3", title: "C", artist: "Invitado", album: "Greatest Hits", metadata: #"{"albumArtist":"Queen"}"#),
        ]
        let groups = LibraryQuery.albumGroups(from: songs, sort: .alphabetical).sorted { ($0.artist ?? "") < ($1.artist ?? "") }
        XCTAssertEqual(groups.map(\.artist), ["ABBA", "Queen"])
        XCTAssertEqual(groups.map(\.count), [1, 2])
        XCTAssertEqual(Set(LibraryQuery.albumSongs(songs, name: "Greatest Hits", artist: "Queen").map(\.id)), ["1", "3"])
    }

    func testCollectionFiltersSurviveWithoutTheSearchText() {
        var state = CollectionFilterState()
        state.query = "abc"
        state.sort = .plays
        state.descending = true
        state.source = .youtube
        state.genre = "Pop"
        var expected = state
        expected.query = ""
        XCTAssertEqual(CollectionFilterState(encoded: state.encoded), expected)
        XCTAssertEqual(CollectionFilterState().encoded, "")
        XCTAssertEqual(CollectionFilterState(encoded: "x"), CollectionFilterState())
    }

    func testCollectionOrdersByPlaysAndFiltersFavorites() {
        var first = SongRecord(id: "1", title: "A"), second = SongRecord(id: "2", title: "B")
        first.favorite = true
        second.favorite = true
        let third = SongRecord(id: "3", title: "C")
        var state = CollectionFilterState()
        state.sort = .plays
        state.descending = true
        state.onlyFavorites = true
        let stats = ["1": SongListeningStats(plays: 1, listenedMs: 1), "2": SongListeningStats(plays: 5, listenedMs: 1),
                     "3": SongListeningStats(plays: 9, listenedMs: 1)]
        XCTAssertEqual(CollectionFilterEngine.apply(records: [first, second, third], state: state, downloads: [:], stats: stats).map(\.id),
                       ["2", "1"])
    }

    func testOfflineCoversShareOneFilePerCover() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let small = "https://lh3.googleusercontent.com/abc=w120-h120-l90-rj", large = "https://lh3.googleusercontent.com/abc=w544-h544-l90-rj"
        XCTAssertEqual(OfflineArtwork.name(for: small), OfflineArtwork.name(for: large))
        try Data([1]).write(to: directory.appendingPathComponent(OfflineArtwork.name(for: small)))
        XCTAssertEqual(OfflineArtwork.data(for: large, in: directory), Data([1]))
        OfflineArtwork.prune(keeping: [large], in: directory)
        XCTAssertNotNil(OfflineArtwork.data(for: small, in: directory))
        OfflineArtwork.prune(keeping: [], in: directory)
        XCTAssertNil(OfflineArtwork.data(for: small, in: directory))
        XCTAssertFalse(OfflineArtwork.isAllowed(try XCTUnwrap(URL(string: "https://example.com/a.jpg"))))
    }

    func testDiagnosticsRemovePrivateData() {
        let text = DiagnosticsLog.redact("GET https://r1.googlevideo.com/videoplayback?sig=abc&x=1 https://a.com/b?token=secret Bearer abc.def key=123\nend")
        for secret in ["abc", "secret", "123", "videoplayback", "\n"] { XCTAssertFalse(text.contains(secret), text) }
        XCTAssertTrue(text.contains("https://a.com/b?<redacted>"))
    }

    func testListeningContextMatchesTheWireFormat() throws {
        let album = RecentContext(kind: .album, id: "MPRE", title: "T", subtitle: "S").listening
        XCTAssertEqual(try JSONDecoder().decode(ListeningContextWire.self, from: JSONEncoder().encode(album)), album)
        XCTAssertEqual(RecentContext.favorites.listening, .favorites)
    }
}
