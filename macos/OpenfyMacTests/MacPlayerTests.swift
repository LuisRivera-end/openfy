import Foundation
import XCTest
@testable import Openfy

@MainActor
final class MacPlayerTests: XCTestCase {

    // MARK: - Volume

    func testVolumeClampingIconsAndRememberedMute() {
        XCTAssertEqual(VolumeControlLogic.normalized(-0.4), 0)
        XCTAssertEqual(VolumeControlLogic.normalized(1.8), 1)
        XCTAssertEqual(VolumeControlLogic.normalized(.nan), 0)
        XCTAssertEqual(VolumeControlLogic.normalized(.infinity), 0)
        XCTAssertEqual(VolumeControlLogic.step(0.5, delta: 0.05), 0.55, accuracy: 0.0001)
        XCTAssertEqual(VolumeControlLogic.step(0.02, delta: -0.05), 0, accuracy: 0.0001)
        XCTAssertEqual(VolumeControlLogic.step(0.98, delta: 0.05), 1, accuracy: 0.0001)

        XCTAssertEqual(VolumeControlLogic.iconName(volume: 0.8, isMuted: true), "speaker.slash.fill")
        XCTAssertEqual(VolumeControlLogic.iconName(volume: 0, isMuted: false), "speaker.slash.fill")
        XCTAssertEqual(VolumeControlLogic.iconName(volume: 0.2, isMuted: false), "speaker.wave.1.fill")
        XCTAssertEqual(VolumeControlLogic.iconName(volume: 0.5, isMuted: false), "speaker.wave.2.fill")
        XCTAssertEqual(VolumeControlLogic.iconName(volume: 0.9, isMuted: false), "speaker.wave.3.fill")

        let muted = VolumeControlLogic.toggleMute(volume: 0.72, isMuted: false, remembered: 0.5)
        XCTAssertTrue(muted.muted)
        XCTAssertEqual(muted.remembered, 0.72, accuracy: 0.0001)

        let unmuted = VolumeControlLogic.toggleMute(volume: muted.volume, isMuted: muted.muted, remembered: muted.remembered)
        XCTAssertFalse(unmuted.muted)
        XCTAssertEqual(unmuted.volume, 0.72, accuracy: 0.0001)

        let fromZero = VolumeControlLogic.toggleMute(volume: 0, isMuted: false, remembered: 0.65)
        XCTAssertFalse(fromZero.muted)
        XCTAssertEqual(fromZero.volume, 0.65, accuracy: 0.0001)

        XCTAssertEqual(
            VolumeControlLogic.percentageLabel(volume: 0.65, isMuted: false, locale: Locale(identifier: "es")),
            "65 %"
        )
        XCTAssertEqual(
            VolumeControlLogic.percentageLabel(volume: 0.65, isMuted: true, locale: Locale(identifier: "es")),
            "Silenciado"
        )
        XCTAssertEqual(
            VolumeControlLogic.percentageLabel(volume: 0.65, isMuted: true, locale: Locale(identifier: "en")),
            "Muted"
        )
    }

    func testVolumeAvailabilityAndRemoteRouting() async throws {
        let driver = SimulatedLinkDriver()
        let iphone = LinkPeer(id: "iphone-1", name: "iPhone de Sofía", system: .iphone, status: .online)
        let mac = LinkPeer(id: "mac-1", name: "MacBook Pro", system: .mac, status: .online)
        driver.peers = [iphone, mac]
        let link = LinkModel(driver: driver)
        defer { link.stop() }

        var localVolume: Float = 0.8
        var localMuted = false
        let intent = PlaybackIntent(
            link: link,
            localState: { RemoteState(status: .playing, volume: localVolume, muted: localMuted) },
            localAction: { command in
                switch command {
                case .volume(let v): localVolume = v
                case .mute(let m): localMuted = m
                default: break
                }
            }
        )
        defer { intent.stop() }
        link.start()

        // Local Mac supports volume control.
        XCTAssertTrue(VolumeControlLogic.isAvailable(state: intent.state))
        intent.perform(.volume(0.4))
        intent.perform(.mute(true))
        XCTAssertEqual(localVolume, 0.4, accuracy: 0.0001)
        XCTAssertTrue(localMuted)

        // Remote Mac with non-nil volume supports remote volume control.
        driver.state = RemoteState(status: .playing, volume: 0.6, muted: false)
        driver.onEvent?(.state(peerId: mac.id, state: driver.state, offsetMs: 0))
        link.select(mac)
        XCTAssertTrue(VolumeControlLogic.isAvailable(state: intent.state))
        intent.perform(.volume(0.3))
        for _ in 0..<50 where driver.lastCommand != .volume(0.3) { await Task.yield() }
        XCTAssertEqual(driver.lastCommand, .volume(0.3))
        XCTAssertEqual(driver.state.volume ?? -1, 0.3, accuracy: 0.0001)

        // Remote iPhone exposes nil volume: control hides and remote volume commands are unsupported.
        let phoneState = RemoteState(status: .playing, volume: nil, muted: false)
        driver.onEvent?(.state(peerId: iphone.id, state: phoneState, offsetMs: 0))
        link.select(iphone)
        XCTAssertFalse(VolumeControlLogic.isAvailable(state: intent.state))
        let result = await link.send(.volume(0.5))
        XCTAssertEqual(result, .unsupported)
    }

    func testLocalVolumePersistsToIsolatedDefaults() {
        let suite = "app.openfy.tests.volume.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            return XCTFail("Could not create isolated UserDefaults suite")
        }
        defer { defaults.removePersistentDomain(forName: suite) }

        let database = try! LibraryDatabase.inMemory()
        let runtime = ProviderRuntime()
        let catalog = Catalog(runtime: runtime)
        let store = PlaybackSessionStore(defaults: defaults, key: "session.test")
        let mixSettings = MixSettings(defaults: defaults)
        let mixStore = MixStore(database: database)
        let controller = PlaybackController(
            loader: YouTubeResourceLoader(catalog: catalog),
            library: nil,
            downloads: nil,
            store: store,
            mixSettings: mixSettings,
            mixStore: mixStore,
            musicVideo: nil
        )
        defer { controller.close() }

        controller.setVolume(0.42)
        XCTAssertEqual(controller.volume, 0.42, accuracy: 0.0001)
        XCTAssertEqual(controller.outputVolume, 0.42, accuracy: 0.0001)
        XCTAssertEqual(defaults.float(forKey: "openfy.player.volume"), 0.42, accuracy: 0.0001)

        controller.setMuted(true)
        XCTAssertTrue(controller.isMuted)
        XCTAssertEqual(controller.outputVolume, 0, accuracy: 0.0001)
        XCTAssertTrue(defaults.bool(forKey: "openfy.player.muted"))

        controller.setMuted(false)
        XCTAssertFalse(controller.isMuted)
        XCTAssertEqual(controller.outputVolume, 0.42, accuracy: 0.0001)

        controller.setMuted(true)
        let restored = PlaybackController(
            loader: YouTubeResourceLoader(catalog: catalog),
            library: nil,
            downloads: nil,
            store: store,
            mixSettings: mixSettings,
            mixStore: mixStore,
            musicVideo: nil
        )
        defer { restored.close() }
        XCTAssertEqual(restored.volume, 0.42, accuracy: 0.0001)
        XCTAssertTrue(restored.isMuted)
        XCTAssertEqual(restored.outputVolume, 0, accuracy: 0.0001)
    }

    // MARK: - Keyboard Reorder

    private func makeTrack(_ id: String) -> Track {
        Track(videoId: id, title: "Canción \(id)", artists: ["Artista"], album: nil, artwork: nil, duration: 180)
    }

    private func makeUpcoming(_ ids: [String]) -> [QueueItem] {
        ids.map { QueueItem(id: $0, track: makeTrack($0)) }
    }

    func testKeyboardReorderUpDownAndBounds() {
        let upcoming = makeUpcoming(["k1", "k2", "k3", "k4"])

        XCTAssertNil(QueueReorder.moveCommand(upcoming: upcoming, id: "k1", direction: .up))
        XCTAssertEqual(
            QueueReorder.moveCommand(upcoming: upcoming, id: "k2", direction: .up),
            .queueMove(id: "k2", before: "k1")
        )
        XCTAssertEqual(
            QueueReorder.moveCommand(upcoming: upcoming, id: "k2", direction: .down),
            .queueMove(id: "k2", before: "k4")
        )
        XCTAssertEqual(
            QueueReorder.moveCommand(upcoming: upcoming, id: "k3", direction: .down),
            .queueMove(id: "k3", before: nil)
        )
        XCTAssertNil(QueueReorder.moveCommand(upcoming: upcoming, id: "k4", direction: .down))
        XCTAssertNil(QueueReorder.moveCommand(upcoming: upcoming, id: "missing", direction: .up))

        XCTAssertEqual(QueueReorder.adjacentSelection(upcoming: upcoming, current: nil, direction: .down), "k1")
        XCTAssertEqual(QueueReorder.adjacentSelection(upcoming: upcoming, current: nil, direction: .up), "k4")
        XCTAssertEqual(QueueReorder.adjacentSelection(upcoming: upcoming, current: "k2", direction: .down), "k3")
        XCTAssertEqual(QueueReorder.adjacentSelection(upcoming: upcoming, current: "k2", direction: .up), "k1")
        XCTAssertEqual(QueueReorder.adjacentSelection(upcoming: upcoming, current: "k1", direction: .up), "k1")
    }

    func testKeyboardAndDragReorderAppliedToQueueState() throws {
        let keys = ["now", "k1", "k2", "k3", "k4"]
        var state = QueueState(
            queue: keys.map(makeTrack),
            keys: keys,
            originalOrder: keys,
            index: 0,
            shuffleMode: .off
        )

        func apply(_ command: RemoteCommand?) throws {
            guard case let .queueMove(id, before) = try XCTUnwrap(command) else {
                return XCTFail("Expected queueMove command")
            }
            let upcoming = state.upcoming
            let from = try XCTUnwrap(upcoming.firstIndex { $0.id == id })
            let dest = before.flatMap { target in upcoming.firstIndex { $0.id == target } } ?? upcoming.count
            state.moveUpcoming(fromOffsets: IndexSet(integer: from), toOffset: dest)
        }

        // Option+Up on k3 -> [k1, k3, k2, k4]
        try apply(QueueReorder.moveCommand(upcoming: state.upcoming, id: "k3", direction: .up))
        XCTAssertEqual(state.upcoming.map(\.id), ["k1", "k3", "k2", "k4"])

        // Option+Down on k2 -> [k1, k3, k4, k2]
        try apply(QueueReorder.moveCommand(upcoming: state.upcoming, id: "k2", direction: .down))
        XCTAssertEqual(state.upcoming.map(\.id), ["k1", "k3", "k4", "k2"])

        // Drag k4 (index 2) to top (toOffset 0) -> [k4, k1, k3, k2]
        try apply(QueueReorder.moveCommand(upcoming: state.upcoming, fromOffsets: IndexSet(integer: 2), toOffset: 0))
        XCTAssertEqual(state.upcoming.map(\.id), ["k4", "k1", "k3", "k2"])

        // Drag k4 (index 0) to end (toOffset 4) -> [k1, k3, k2, k4]
        try apply(QueueReorder.moveCommand(upcoming: state.upcoming, fromOffsets: IndexSet(integer: 0), toOffset: 4))
        XCTAssertEqual(state.upcoming.map(\.id), ["k1", "k3", "k2", "k4"])

        // No-op drags return nil
        XCTAssertNil(QueueReorder.moveCommand(upcoming: state.upcoming, fromOffsets: IndexSet(integer: 1), toOffset: 1))
        XCTAssertNil(QueueReorder.moveCommand(upcoming: state.upcoming, fromOffsets: IndexSet(integer: 1), toOffset: 2))
    }

    // MARK: - Lyrics Following & Progress Accessibility

    func testLyricsFollowStateAndResolvedActiveIndex() {
        var follow = LyricsFollowState()
        XCTAssertFalse(follow.autoScrollPaused)

        follow.onTrackChanged("song-1")
        XCTAssertFalse(follow.autoScrollPaused)

        follow.onUserScroll()
        XCTAssertTrue(follow.autoScrollPaused)

        // Same track notification must not prematurely resume follow.
        follow.onTrackChanged("song-1")
        XCTAssertTrue(follow.autoScrollPaused)

        // Clicking a line resumes follow.
        follow.onSelectLine()
        XCTAssertFalse(follow.autoScrollPaused)

        // Manual scroll pauses again; "Seguir reproducción" resumes.
        follow.onUserScroll()
        XCTAssertTrue(follow.autoScrollPaused)
        follow.onResumeFollow()
        XCTAssertFalse(follow.autoScrollPaused)

        // Changing to a new track resets follow pause.
        follow.onUserScroll()
        XCTAssertTrue(follow.autoScrollPaused)
        follow.onTrackChanged("song-2")
        XCTAssertFalse(follow.autoScrollPaused)

        let lines = [
            LyricsLine(time: 4.0, text: "   "),
            LyricsLine(time: 8.0, text: "Queda luz en la avenida"),
            LyricsLine(time: 14.0, text: "Van los trenes hacia el sur"),
            LyricsLine(time: 21.0, text: "Baila la ciudad entera")
        ]

        // While playing before the first line, no active line yet.
        XCTAssertNil(LyricsFollowState.resolvedActiveIndex(lines: lines, time: 2.0, isPlaying: true))
        // While paused before the first line, highlights first non-empty line.
        XCTAssertEqual(LyricsFollowState.resolvedActiveIndex(lines: lines, time: 2.0, isPlaying: false), 1)
        // Follows timestamps accurately.
        XCTAssertEqual(LyricsFollowState.resolvedActiveIndex(lines: lines, time: 14.5, isPlaying: true), 2)
        XCTAssertEqual(LyricsFollowState.resolvedActiveIndex(lines: lines, time: 25.0, isPlaying: true), 3)
    }

    func testWavyProgressAccessibleDurationFormatting() {
        let es = Locale(identifier: "es")
        let en = Locale(identifier: "en")

        XCTAssertEqual(WavyProgress.accessibleDuration(0, locale: es), "0 segundos")
        XCTAssertEqual(WavyProgress.accessibleDuration(84, locale: es), "1 minuto y 24 segundos")
        XCTAssertEqual(
            WavyProgress.accessibleProgressValue(position: 84, duration: 222, locale: es),
            "1 minuto y 24 segundos de 3 minutos y 42 segundos"
        )
        XCTAssertEqual(WavyProgress.accessibleDuration(3723, locale: es), "1 hora, 2 minutos y 3 segundos")
        XCTAssertEqual(
            WavyProgress.accessibleProgressValue(position: 61, duration: 120, locale: en),
            "1 minute and 1 second of 2 minutes"
        )
    }

    // MARK: - Device Picker

    func testDevicePickerSortingSelectionHandoffAndMutualExclusion() async throws {
        let offlinePhone = LinkPeer(id: "p-off", name: "iPhone antiguo", system: .iphone, status: .offline)
        let pc = LinkPeer(id: "pc-1", name: "PC de escritorio", system: .pc, status: .online)
        let onlinePhone = LinkPeer(id: "p-on", name: "iPhone de Sofía", system: .iphone, status: .online)
        let suspendedMac = LinkPeer(id: "m-susp", name: "Mac mini", system: .mac, status: .suspended)

        let sorted = DevicePickerLogic.sortedPeers([offlinePhone, suspendedMac, pc, onlinePhone])
        XCTAssertEqual(sorted.map(\.id), ["p-on", "pc-1", "m-susp", "p-off"])

        XCTAssertTrue(DevicePickerLogic.canSelect(onlinePhone))
        XCTAssertFalse(DevicePickerLogic.canSelect(offlinePhone))
        XCTAssertFalse(DevicePickerLogic.canSelect(pc))
        XCTAssertFalse(DevicePickerLogic.canSelect(suspendedMac))

        XCTAssertEqual(DevicePickerLogic.iconName(for: .iphone), "iphone")
        XCTAssertEqual(DevicePickerLogic.iconName(for: .mac), "laptopcomputer")
        XCTAssertEqual(DevicePickerLogic.iconName(for: .pc), "desktopcomputer")

        let driver = SimulatedLinkDriver()
        driver.peers = [onlinePhone, offlinePhone, pc]
        let link = LinkModel(driver: driver)
        defer { link.stop() }
        link.start()

        // Before controlling the remote peer, suggestion is visible and target is local.
        XCTAssertNil(link.target)
        XCTAssertFalse(DevicePickerLogic.shouldShowContinueHere(target: link.target))
        XCTAssertEqual(link.suggestion?.peer.id, onlinePhone.id)

        // Selecting an offline peer fails without changing target.
        link.select(offlinePhone)
        XCTAssertNil(link.target)
        XCTAssertEqual(link.failure, .unavailable)

        // Selecting the online iPhone hides the "Continuar aquí" suggestion (mutual exclusion) and exposes "Cambiar aquí".
        link.select(onlinePhone)
        XCTAssertEqual(link.target?.id, onlinePhone.id)
        XCTAssertNil(link.suggestion)
        XCTAssertTrue(DevicePickerLogic.shouldShowContinueHere(target: link.target))

        // Handoff back to this Mac clears target.
        try await link.continueHere(from: onlinePhone)
        XCTAssertNil(link.target)
        XCTAssertEqual(driver.lastHandoff?.0, onlinePhone.id)
        XCTAssertNil(driver.lastHandoff?.1)

        // Handoff to iPhone sets target to iPhone.
        try await link.play(on: onlinePhone)
        XCTAssertEqual(link.target?.id, onlinePhone.id)
        XCTAssertNil(driver.lastHandoff?.0)
        XCTAssertEqual(driver.lastHandoff?.1, onlinePhone.id)
    }

    // MARK: - English Localizations

    func testEnglishLocalizationsForDeviceStatusShuffleRepeatAndHandoffFailure() {
        let en = Locale(identifier: "en")

        let onlinePhone = LinkPeer(id: "p-on", name: "Sofia's iPhone", system: .iphone, status: .online)
        let pc = LinkPeer(id: "pc-1", name: "Office PC", system: .pc, status: .online)
        let connectingMac = LinkPeer(id: "m-conn", name: "MacBook", system: .mac, status: .connecting)
        let suspendedPhone = LinkPeer(id: "p-susp", name: "iPhone", system: .iphone, status: .suspended)
        let offlineMac = LinkPeer(id: "m-off", name: "Mac mini", system: .mac, status: .offline)

        XCTAssertEqual(
            DevicePickerLogic.statusText(for: onlinePhone, isTarget: true, remoteTrackTitle: "Noche", locale: en),
            "Playing · Noche"
        )
        XCTAssertEqual(
            DevicePickerLogic.statusText(for: onlinePhone, isTarget: false, remoteTrackTitle: nil, locale: en),
            "Connected"
        )
        XCTAssertEqual(
            DevicePickerLogic.statusText(for: pc, isTarget: false, remoteTrackTitle: nil, locale: en),
            "Sync only"
        )
        XCTAssertEqual(
            DevicePickerLogic.statusText(for: connectingMac, isTarget: false, remoteTrackTitle: nil, locale: en),
            "Connecting…"
        )
        XCTAssertEqual(
            DevicePickerLogic.statusText(for: suspendedPhone, isTarget: false, remoteTrackTitle: nil, locale: en),
            "Paused in background"
        )
        XCTAssertEqual(
            DevicePickerLogic.statusText(for: offlineMac, isTarget: false, remoteTrackTitle: nil, locale: en),
            "Offline"
        )

        XCTAssertEqual(PlayerTrackHelper.shuffleValue(.off, locale: en), "Off")
        XCTAssertEqual(PlayerTrackHelper.shuffleValue(.shuffle, locale: en), "On")
        XCTAssertEqual(PlayerTrackHelper.shuffleValue(.smart, locale: en), "Smart")

        XCTAssertEqual(PlayerTrackHelper.repeatValue(.off, locale: en), "Repeat: off")
        XCTAssertEqual(PlayerTrackHelper.repeatValue(.all, locale: en), "Repeat: entire queue")
        XCTAssertEqual(PlayerTrackHelper.repeatValue(.one, locale: en), "Repeat: one song")

        XCTAssertEqual(
            DevicePickerLogic.failureMessage(for: LinkFailure.suspended, locale: en),
            "Open Openfy on the other device to continue."
        )
        XCTAssertEqual(
            DevicePickerLogic.failureMessage(for: LinkFailure.unavailable, locale: en),
            "Could not connect to the other device."
        )
        XCTAssertEqual(
            DevicePickerLogic.failureMessage(for: LinkFailure.rejected, locale: en),
            "The other device rejected the request."
        )
        XCTAssertEqual(
            DevicePickerLogic.failureMessage(for: LinkFailure.staleQueue, locale: en),
            "The queue changed on the other device. Try again."
        )
        XCTAssertEqual(
            DevicePickerLogic.failureMessage(for: LinkFailure.fileOnOtherDevice, locale: en),
            "That local file is only on the other device."
        )
        XCTAssertEqual(
            DevicePickerLogic.failureMessage(for: LinkFailure.invalid, locale: en),
            "Could not complete the device switch."
        )
        XCTAssertEqual(
            DevicePickerLogic.failureMessage(for: LinkFailure.limit, locale: en),
            "Could not complete the device switch."
        )
    }

    // MARK: - Remote Volume Coalescing

    func testPlaybackIntentCoalesces60RemoteVolumeUpdatesWithoutFailing() async {
        let driver = CoalescingVolumeLinkDriver()
        let remoteMac = LinkPeer(id: "mac-remote", name: "Mac Studio", system: .mac, status: .online)
        driver.peers = [remoteMac]

        let link = LinkModel(driver: driver)
        defer { link.stop() }
        link.start()
        driver.onEvent?(.state(peerId: remoteMac.id, state: RemoteState(status: .playing, volume: 0.2, muted: false), offsetMs: 0))
        link.select(remoteMac)

        let intent = PlaybackIntent(
            link: link,
            localState: { RemoteState(status: .playing, volume: 0.5, muted: false) },
            localAction: { _ in }
        )
        defer { intent.stop() }

        // Pause the first in-flight request so 60 consecutive updates queue up behind it and must coalesce.
        driver.pauseFirstSend = true
        intent.perform(.volume(0.01))
        for _ in 0..<50 where !driver.firstSendEntered { await Task.yield() }
        XCTAssertTrue(driver.firstSendEntered)

        for step in 1...60 {
            intent.perform(.volume(Float(step) / 60.0))
        }
        driver.releaseFirstSend()

        for _ in 0..<100 where driver.deliveredVolumes.last != 1.0 {
            await Task.yield()
        }

        XCTAssertEqual(intent.lastResult, .accepted)
        XCTAssertEqual(driver.deliveredVolumes.last ?? -1, 1.0, accuracy: 0.0001)
        XCTAssertLessThan(driver.deliveredVolumes.count, 60)
    }

    // MARK: - Big Picture Classic Layout & Remote Queue Keys

    func testBigPictureNextCardLyricsClearanceAndUniformRestingScale() {
        let viewport = CGSize(width: 1440, height: 900)
        let dockTop = viewport.height - 128

        // Visible controls: card at dockTop - 136 = 636; lyrics default bottom at 900 - 148 = 752 -> trim 132 so lyrics end at 620 (16 px above 636).
        let visibleBounds = ImmersiveLayout.nextCardBounds(
            viewport: viewport,
            contentRight: viewport.width - ImmersiveLayout.BigPicture.sideMargin,
            contentWidth: min(1520, viewport.width - 2 * ImmersiveLayout.BigPicture.sideMargin),
            dockTop: dockTop,
            idle: false
        )
        let visibleInset = BigPictureClassicLayout.lyricsBottomClearance(
            viewportHeight: viewport.height,
            baseBottomClearance: 148,
            cardTopY: visibleBounds.y,
            cardVisible: true
        )
        XCTAssertEqual((viewport.height - 148) - visibleInset, visibleBounds.y - 16, accuracy: 0.01)

        // Resting mode: corner card at 900 - 32 - 160 = 708; lyrics default bottom at 900 - 24 = 876 -> trim 184 so lyrics end at 692 (16 px above 708).
        let restingBounds = ImmersiveLayout.nextCardBounds(
            viewport: viewport,
            contentRight: viewport.width - ImmersiveLayout.BigPicture.sideMargin,
            contentWidth: min(1520, viewport.width - 2 * ImmersiveLayout.BigPicture.sideMargin),
            dockTop: dockTop,
            idle: true
        )
        let restingInset = BigPictureClassicLayout.lyricsBottomClearance(
            viewportHeight: viewport.height,
            baseBottomClearance: 24,
            cardTopY: restingBounds.y,
            cardVisible: true
        )
        XCTAssertEqual((viewport.height - 24) - restingInset, restingBounds.y - 16, accuracy: 0.01)

        // Hidden card requires zero bottom trim.
        XCTAssertEqual(
            BigPictureClassicLayout.lyricsBottomClearance(
                viewportHeight: viewport.height,
                baseBottomClearance: 148,
                cardTopY: visibleBounds.y,
                cardVisible: false
            ),
            0
        )

        // Resting keeps unscaled lyrics width constant (no line re-wrapping) and respects sideMargin = 48.
        let fullMetrics = BigPictureClassicLayout.splitMetrics(
            size: viewport,
            topSlotHeight: 66,
            dockSlotHeight: 128,
            resting: false,
            nextCardInset: 0
        )
        let restMetrics = BigPictureClassicLayout.splitMetrics(
            size: viewport,
            topSlotHeight: 66,
            dockSlotHeight: 128,
            resting: true,
            nextCardInset: restingInset
        )
        XCTAssertEqual(fullMetrics.lyricsBaseWidth, restMetrics.lyricsBaseWidth, accuracy: 0.01)
        XCTAssertEqual(fullMetrics.scale, 1.0, accuracy: 0.001)
        XCTAssertGreaterThan(restMetrics.scale, 1.0)
        XCTAssertLessThanOrEqual(restMetrics.scale, ImmersiveLayout.BigPicture.compactScale)
        let scaledRowWidth = restMetrics.baseCoverSide * restMetrics.scale
            + restMetrics.columnGap
            + restMetrics.lyricsBaseWidth * restMetrics.scale
        XCTAssertLessThanOrEqual(scaledRowWidth, viewport.width - 2 * ImmersiveLayout.BigPicture.sideMargin + 0.01)
    }

    func testRemoteQueueReorderUsesEntryFallbackToId() {
        let entries = [
            RemoteTrack(id: "youtube:a", title: "A", artist: "Art", entry: "e1"),
            RemoteTrack(id: "youtube:b", title: "B", artist: "Art", entry: nil),
            RemoteTrack(id: "youtube:a", title: "A", artist: "Art", entry: "e3")
        ]
        let keys = entries.map { $0.entry ?? $0.id }
        XCTAssertEqual(keys, ["e1", "youtube:b", "e3"])
        XCTAssertEqual(
            QueueReorder.moveCommand(ids: keys, id: "e3", direction: .up),
            .queueMove(id: "e3", before: "youtube:b")
        )
        XCTAssertEqual(
            QueueReorder.moveCommand(ids: keys, id: "e1", direction: .down),
            .queueMove(id: "e1", before: "e3")
        )
    }

    func testMixAnchorFramesStoresAndUpdatesDistinctRects() {
        let frames = MixAnchorFrames()
        XCTAssertNil(frames.stage)
        XCTAssertNil(frames.art)
        XCTAssertNil(frames.buttons)

        let stageRect = CGRect(x: 0, y: 60, width: 960, height: 520)
        let artRect = CGRect(x: 320, y: 140, width: 320, height: 320)
        let buttonsRect = CGRect(x: 24, y: 600, width: 912, height: 56)

        frames.update(.stage, to: stageRect)
        frames.update(.art, to: artRect)
        frames.update(.buttons, to: buttonsRect)

        XCTAssertEqual(frames.stage, stageRect)
        XCTAssertEqual(frames.art, artRect)
        XCTAssertEqual(frames.buttons, buttonsRect)

        let resizedArt = CGRect(x: 300, y: 120, width: 360, height: 360)
        frames.update(.art, to: artRect)
        XCTAssertEqual(frames.art, artRect)
        frames.update(.art, to: resizedArt)
        XCTAssertEqual(frames.art, resizedArt)
    }
}

@MainActor
private final class CoalescingVolumeLinkDriver: LinkDriver {
    var onEvent: ((LinkDriverEvent) -> Void)?
    var peers: [LinkPeer] = []
    var deliveredVolumes: [Float] = []
    var pauseFirstSend = false
    private(set) var firstSendEntered = false
    private var continuation: CheckedContinuation<Void, Never>?

    func start() {
        onEvent?(.peers(peers))
    }

    func stop() {
        releaseFirstSend()
    }

    func releaseFirstSend() {
        continuation?.resume()
        continuation = nil
    }

    func send(_ command: RemoteCommand, to peer: LinkPeer) async -> CommandResult {
        if pauseFirstSend && !firstSendEntered {
            firstSendEntered = true
            await withCheckedContinuation { continuation in
                self.continuation = continuation
            }
        } else {
            await Task.yield()
        }
        if case let .volume(level) = command {
            deliveredVolumes.append(level)
        }
        return .accepted
    }

    func handoff(from source: LinkPeer?, to target: LinkPeer?) async throws {}
    func answerPairing(_ accepted: Bool) {}
    func cancelPairing() {}
    func startImport(_ parts: Set<ImportPart>) async {}
    func cancelImport() {}
    func unlink(_ peer: LinkPeer) async {}
}
