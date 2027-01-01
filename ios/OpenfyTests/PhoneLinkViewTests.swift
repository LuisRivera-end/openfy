#if os(iOS)
import SwiftUI
import UIKit
import XCTest
@testable import Openfy

@MainActor
final class PhoneLinkViewTests: XCTestCase {
    private func makeLocalStack() throws -> (
        defaults: UserDefaults,
        suite: String,
        root: URL,
        library: LibraryRepository,
        playback: PlaybackController
    ) {
        let suite = "PhoneLinkViewTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("openfy-link-view-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let db = try LibraryDatabase.inMemory()
        let library = LibraryRepository(database: db, filesRoot: root, defaults: defaults)
        let runtime = ProviderRuntime()
        let catalog = Catalog(runtime: runtime)
        let playback = PlaybackController(
            loader: YouTubeResourceLoader(catalog: catalog),
            library: library,
            store: PlaybackSessionStore(defaults: defaults),
            mixSettings: MixSettings(defaults: defaults),
            musicVideo: nil
        )
        return (defaults, suite, root, library, playback)
    }

    private func cleanup(_ stack: (
        defaults: UserDefaults,
        suite: String,
        root: URL,
        library: LibraryRepository,
        playback: PlaybackController
    )) {
        stack.playback.close()
        stack.defaults.removePersistentDomain(forName: stack.suite)
        try? FileManager.default.removeItem(at: stack.root)
    }

    private func measure<V: View>(_ view: V, size: CGSize = CGSize(width: 390, height: 844)) -> CGSize {
        let controller = UIHostingController(rootView: view)
        return controller.sizeThatFits(in: size)
    }

    func testLocalPathUnchangedWithoutTarget() throws {
        let stack = try makeLocalStack()
        defer { cleanup(stack) }

        let driver = SimulatedLinkDriver()
        driver.peers = []
        let link = LinkModel(driver: driver)
        var localCommands: [RemoteCommand] = []
        let intent = PlaybackIntent(
            link: link,
            localState: { RemoteState() },
            localAction: { localCommands.append($0) }
        )
        link.start()
        defer { intent.stop(); link.stop() }

        XCTAssertNil(link.target)
        XCTAssertFalse(PhoneDevicePickerLogic.hasLinkedMac(link.peers))

        let mini = MiniPlayerView(isCompact: false, onTap: {})
            .environmentObject(stack.playback)
            .environmentObject(stack.library)
            .environment(link)
            .environment(intent)
            .environment(\.openfyColors, .classicDark)

        // Without local playback and without a remote target, MiniPlayerView collapses to zero height.
        let size = measure(mini)
        XCTAssertEqual(size.height, 0, accuracy: 1)

        intent.perform(.toggle)
        intent.perform(.next)
        XCTAssertEqual(localCommands, [.toggle, .next])
        XCTAssertNil(driver.lastCommand)
    }

    func testMiniPlayerShowsRemoteStateWhenTargetSelected() async throws {
        let stack = try makeLocalStack()
        defer { cleanup(stack) }

        let driver = SimulatedLinkDriver()
        driver.peers = [
            LinkPeer(
                id: "mac-1",
                name: "MacBook Air",
                system: .mac,
                status: .online,
                capabilities: ["localTracks", "volume", "bigPicture", "lyrics", "queue", "handoff"]
            )
        ]
        driver.state = RemoteState(
            track: RemoteTrack(id: "youtube:abcdefghijk", title: "Pulso de Neón", artist: "Solsticio Norte"),
            status: .playing,
            position: 32,
            sampledAtMs: Int64(Date().timeIntervalSince1970 * 1000),
            duration: 210,
            volume: 0.7
        )

        let link = LinkModel(driver: driver)
        let intent = PlaybackIntent(
            link: link,
            localState: { RemoteState() },
            localAction: { _ in XCTFail("Remote target must not invoke local action") }
        )
        link.start()
        defer { intent.stop(); link.stop() }

        let mac = try XCTUnwrap(link.peers.first)
        link.select(mac)
        XCTAssertEqual(link.target?.id, "mac-1")
        XCTAssertEqual(intent.state.track?.title, "Pulso de Neón")
        XCTAssertEqual(intent.state.volume, 0.7)
        XCTAssertEqual(
            PhoneDevicePickerLogic.playingOnLabel(for: mac, locale: Locale(identifier: "es-MX")),
            "En MacBook Air"
        )

        // Even with no local song, MiniPlayerView renders with at least miniPlayerHeight across all 4 themes.
        XCTAssertNil(stack.playback.current)
        for style in ThemeStyle.allCases {
            let colors = OpenfyColors.resolve(style: style, mode: .dark, colorScheme: .dark, selection: nil)
            let mini = MiniPlayerView(isCompact: false, onTap: {})
                .environmentObject(stack.playback)
                .environmentObject(stack.library)
                .environment(link)
                .environment(intent)
                .environment(\.openfyColors, colors)
            let measured = measure(mini)
            XCTAssertGreaterThanOrEqual(measured.height, OpenfyShellMetrics.miniPlayerHeight - 1, "\(style)")
        }

        intent.perform(.toggle)
        for _ in 0..<100 where driver.lastCommand == nil { await Task.yield() }
        XCTAssertEqual(driver.lastCommand, .toggle)
    }

    func testSongChosenInAListPlaysOnTheSelectedMac() async throws {
        let stack = try makeLocalStack()
        defer { cleanup(stack) }
        let driver = SimulatedLinkDriver()
        driver.peers = [LinkPeer(id: "mac-1", name: "Mac", system: .mac, status: .online, capabilities: ["queue"])]
        let link = LinkModel(driver: driver)
        let intent = PlaybackIntent(link: link, localState: { RemoteState() }, localAction: { _ in })
        intent.receiveChoices(from: stack.playback)
        link.start()
        defer { intent.stop(); link.stop() }
        link.select(try XCTUnwrap(link.peers.first))

        let songs = (0..<300).map { Track(song: YouTubeSong(videoId: "video-\($0)", title: "\($0)", artists: ["Openfy"])) }
        stack.playback.play(songs, startAt: 250)
        for _ in 0..<100 where driver.lastCommand == nil { await Task.yield() }
        XCTAssertNil(stack.playback.current)
        guard case let .playTracks(sent, start) = driver.lastCommand else { return XCTFail("Nothing was sent") }
        XCTAssertEqual(sent.count, LinkLimits.queue)
        XCTAssertEqual(sent[start].title, "250")

        stack.playback.locally { XCTAssertNil(stack.playback.forward) }
        XCTAssertNotNil(stack.playback.forward)
    }

    func testTheSameFailureIsAnnouncedAgain() {
        let driver = SimulatedLinkDriver()
        let link = LinkModel(driver: driver)
        link.start()
        defer { link.stop() }
        driver.onEvent?(.failure(.unavailable))
        driver.onEvent?(.failure(.unavailable))
        XCTAssertEqual(link.failureCount, 2)
    }

    func testPairingConfirmationAppearsOnCompare() {
        let driver = SimulatedLinkDriver()
        let link = LinkModel(driver: driver)
        link.start()
        defer { link.stop() }

        XCTAssertEqual(link.pairing, .idle)
        XCTAssertEqual(PhoneDevicePickerLogic.formatVerificationCode("482917"), "482 917")
        XCTAssertEqual(PhoneDevicePickerLogic.spokenVerificationCode("482917"), "4 8 2 9 1 7")

        driver.onEvent?(.pairing(.compare(code: "482917", name: "MacBook Pro")))
        XCTAssertEqual(link.pairing, .compare(code: "482917", name: "MacBook Pro"))

        let overlay = PhonePairingConfirmationCard(
            code: "482917",
            peerName: "MacBook Pro",
            onAccept: { link.acceptPairing() },
            onReject: { link.rejectPairing() }
        )
        .environment(\.openfyColors, .classicDark)
        let cardSize = measure(overlay)
        XCTAssertGreaterThan(cardSize.height, 150)

        let hostOverlay = Color.clear
            .frame(width: 390, height: 844)
            .pairingConfirmationOverlay(isActive: true, handlesFirstCopy: false)
            .environment(link)
            .environment(\.openfyColors, .classicDark)
        XCTAssertEqual(measure(hostOverlay).height, 844, accuracy: 1)

        link.rejectPairing()
        XCTAssertEqual(link.pairing, .failed(.rejected))

        driver.onEvent?(.pairing(.compare(code: "123456", name: "MacBook Pro")))
        link.acceptPairing()
        XCTAssertEqual(link.pairing, .done)
    }

    func testContinueBannerHidesWhenDismissed() {
        let driver = SimulatedLinkDriver()
        let link = LinkModel(driver: driver)
        link.start()
        defer { link.stop() }

        XCTAssertNil(link.target)
        XCTAssertNotNil(link.suggestion)

        let shownSize = measure(
            PhoneContinueBanner()
                .environment(link)
                .environment(\.openfyColors, .classicDark)
        )
        XCTAssertGreaterThan(shownSize.height, 40)

        link.dismissSuggestion()
        XCTAssertNil(link.suggestion)

        let hiddenSize = measure(
            PhoneContinueBanner()
                .environment(link)
                .environment(\.openfyColors, .classicDark)
        )
        XCTAssertEqual(hiddenSize.height, 0, accuracy: 1)
    }

    func testNoticeCenterFailureOffersRetryOnlyWhenRetryable() {
        defer { NoticeCenter.shared.dismissFailure() }

        var retried = false
        NoticeCenter.shared.fail("favorite", AlertFailure(cause: "timeout")) {
            retried = true
        }
        XCTAssertNotNil(NoticeCenter.shared.failure)
        XCTAssertNotNil(NoticeCenter.shared.failure?.retry)
        NoticeCenter.shared.failure?.retry?()
        XCTAssertTrue(retried)

        NoticeCenter.shared.fail("favorite", AlertFailure(cause: "offline")) {
            XCTFail("Offline failures must not expose retry")
        }
        XCTAssertNotNil(NoticeCenter.shared.failure)
        XCTAssertNil(NoticeCenter.shared.failure?.retry)

        NoticeCenter.shared.failLink(.unavailable) { retried = false }
        XCTAssertEqual(NoticeCenter.shared.failure?.customKey, "errors.linkUnavailable")
        XCTAssertNotNil(NoticeCenter.shared.failure?.retry)

        NoticeCenter.shared.failLink(.rejected) { XCTFail("Rejected pairing is not retryable") }
        XCTAssertEqual(NoticeCenter.shared.failure?.customKey, "errors.linkRejected")
        XCTAssertNil(NoticeCenter.shared.failure?.retry)
    }

    func testDevicePickerSortingCapabilitiesAndQueueMove() {
        let peers = [
            LinkPeer(id: "3", name: "Zeta", system: .pc, status: .offline),
            LinkPeer(id: "2", name: "Beta", system: .mac, status: .online, capabilities: ["bigPicture", "queue"]),
            LinkPeer(id: "1", name: "Alfa", system: .mac, status: .online, capabilities: ["lyrics"]),
            LinkPeer(id: "4", name: "Gamma", system: .mac, status: .connecting)
        ]
        let sorted = PhoneDevicePickerLogic.sortedPeers(peers)
        XCTAssertEqual(sorted.map(\.id), ["1", "2", "4", "3"])

        XCTAssertTrue(PhoneDevicePickerLogic.supports("bigPicture", peer: sorted[1]))
        XCTAssertFalse(PhoneDevicePickerLogic.supports("video", peer: sorted[1]))
        XCTAssertFalse(PhoneDevicePickerLogic.supports("bigPicture", peer: sorted[0]))

        let keys = ["e1", "e2", "e3"]
        XCTAssertEqual(
            PhoneDevicePickerLogic.remoteMoveCommand(keys: keys, id: "e2", down: false),
            .queueMove(id: "e2", before: "e1")
        )
        XCTAssertEqual(
            PhoneDevicePickerLogic.remoteMoveCommand(keys: keys, id: "e2", down: true),
            .queueMove(id: "e2", before: nil)
        )
        XCTAssertNil(PhoneDevicePickerLogic.remoteMoveCommand(keys: keys, id: "e1", down: false))
        XCTAssertNil(PhoneDevicePickerLogic.remoteMoveCommand(keys: keys, id: "e3", down: true))
    }

    func testNonPlaybackOperationsOfferRetryAndRespectNonRetryableReasons() {
        defer { NoticeCenter.shared.dismissFailure() }

        let operations = [
            "favorite", "saveAlbum", "addToPlaylist", "createPlaylist",
            "updatePlaylist", "deletePlaylist", "deleteSong", "load", "import"
        ]
        for op in operations {
            XCTAssertTrue(Alerts.operations.contains(op), "Unknown operation \(op)")
            var calls = 0
            NoticeCenter.shared.fail(op, AlertFailure(cause: "inUse")) {
                calls += 1
            }
            XCTAssertEqual(NoticeCenter.shared.failure?.operation, op)
            XCTAssertNotNil(NoticeCenter.shared.failure?.retry)
            NoticeCenter.shared.failure?.retry?()
            XCTAssertEqual(calls, 1)

            // Non-retryable causes (invalid file, conflict, no space) must hide Retry.
            for nonRetryable in [
                AlertFailure(cause: "invalidFile"),
                AlertFailure(status: 409),
                AlertFailure(cause: "noSpace")
            ] {
                NoticeCenter.shared.fail(op, nonRetryable) {
                    XCTFail("Non-retryable cause must not retain or run retry for \(op)")
                }
                XCTAssertNil(NoticeCenter.shared.failure?.retry)
            }
        }

        // ActionFailureCard renders when a failure is active and collapses after dismissal.
        NoticeCenter.shared.fail("saveAlbum", AlertFailure(cause: "timeout")) {}
        let visibleSize = measure(ActionFailureCard().environment(\.openfyColors, .classicDark))
        XCTAssertGreaterThan(visibleSize.height, 44)

        NoticeCenter.shared.dismissFailure()
        let hiddenSize = measure(ActionFailureCard().environment(\.openfyColors, .classicDark))
        XCTAssertEqual(hiddenSize.height, 0, accuracy: 1)
    }

    func testRetryClosureDoesNotRetainAfterDismissalAndSheetMountsOverlay() throws {
        let stack = try makeLocalStack()
        defer {
            NoticeCenter.shared.dismissFailure()
            cleanup(stack)
        }

        final class Token {}
        weak var weakToken: Token?
        do {
            let token = Token()
            weakToken = token
            NoticeCenter.shared.fail("updatePlaylist", AlertFailure(cause: "timeout")) {
                _ = token
            }
            XCTAssertNotNil(weakToken)
            NoticeCenter.shared.dismissFailure()
        }
        XCTAssertNil(weakToken)

        let song = YouTubeSong(videoId: "abcdefghijk", title: "Horizonte", artists: ["Openfy"],
                               album: nil, artwork: nil, duration: 180)
        NoticeCenter.shared.fail("addToPlaylist", AlertFailure(cause: "timeout")) {}
        let themeStore = ThemeStore(defaults: stack.defaults)
        let sheet = AddToPlaylistSheet(target: .youtube(song))
            .environmentObject(stack.library)
            .environmentObject(themeStore)
            .environment(\.openfyColors, .classicDark)
        let sheetSize = measure(sheet)
        XCTAssertGreaterThan(sheetSize.height, 100)
    }
}
#endif
