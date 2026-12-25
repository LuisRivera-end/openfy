import Observation
import XCTest
@testable import Openfy

final class MixPlaybackTests: XCTestCase {
    private func track(_ seconds: Double?, source: String = "youtube") -> Track {
        Track(videoId: "video", title: "Song", artists: [], album: nil, artwork: nil,
              duration: seconds, source: source)
    }

    func testYouTubeTimelineSurvivesReadinessAndLateItemUpdates() {
        let samples: [(Double, Double)] = [
            (191, 381), (253, 505), (237, 472), (240, 479), (192, 382), (225, 448)
        ]
        for (catalog, inflated) in samples {
            let song = track(catalog)
            XCTAssertEqual(song.playbackSeconds(itemSeconds: nil), catalog)
            XCTAssertEqual(song.playbackSeconds(itemSeconds: inflated), catalog)
            XCTAssertEqual(song.playbackSeconds(itemSeconds: .nan), catalog)
            XCTAssertEqual(song.playbackEndSeconds, catalog)
            XCTAssertEqual(song.playbackPosition(8), 8)
            XCTAssertEqual(song.playbackPosition(inflated), catalog)
        }
    }

    func testEndAdvancesOnceOrStopsAtLastTrack() {
        XCTAssertEqual(PlaybackSession.nextIndex(after: 0, count: 2), 1)
        XCTAssertNil(PlaybackSession.nextIndex(after: 1, count: 2))
    }

    func testMissingCatalogAndLocalFilesUseValidItemWithoutAnArtificialEnd() {
        let missing: [Double?] = [nil, 0, -1, .nan, .infinity]
        for value in missing {
            let song = track(value)
            XCTAssertNil(song.playbackEndSeconds)
            XCTAssertEqual(song.playbackSeconds(itemSeconds: 191.25), 191.25)
            XCTAssertEqual(song.playbackSeconds(itemSeconds: value), 0)
        }
        let local = track(191, source: "local")
        XCTAssertNil(local.playbackEndSeconds)
        XCTAssertEqual(local.playbackSeconds(itemSeconds: .nan), 191)
        XCTAssertEqual(local.playbackSeconds(itemSeconds: 192.5), 192.5)
    }

    func testCrossfadeUsesCatalogTimeOnBothDecks() {
        let outgoing = track(191).playbackSeconds(itemSeconds: 381)
        let incoming = track(253).playbackSeconds(itemSeconds: 505)
        let preload = makeSnapshot(positionSec: 180, currentDurationSec: outgoing, nextDurationSec: incoming)
        guard case let .preload(key, plan) = MixTransitionEvaluator.evaluate(preload) else {
            return XCTFail("Expected preload before the catalog end")
        }
        XCTAssertEqual(plan.outgoingStartSec, 185, accuracy: 0.001)
        let ready = makeSnapshot(positionSec: 185, currentDurationSec: outgoing, nextDurationSec: incoming,
                                 isStandbyReady: true, preloadedKey: key, preloadedPlan: plan)
        guard case let .beginTransition(_, overlap) = MixTransitionEvaluator.evaluate(ready) else {
            return XCTFail("Expected transition six seconds before the catalog end")
        }
        XCTAssertEqual(overlap, 6, accuracy: 0.001)
    }

    func testRepeatAllPreloadsAndStartsFirstEntryFromLast() throws {
        let keys = ["first", "middle", "last"]
        let target = try XCTUnwrap(PlaybackSession.mixTarget(after: 2, count: keys.count,
                                                            repeatMode: .all, sleeping: false))
        XCTAssertEqual(target.index, 0)
        for mode in [TransitionMode.crossfade, .automix] {
            let snapshot = makeSnapshot(currentIndex: 2, queueCount: target.timelineCount,
                                        currentKey: keys[2], nextKey: keys[target.index],
                                        positionSec: 194, mode: mode)
            guard case let .preload(key, plan) = MixTransitionEvaluator.evaluate(snapshot) else {
                return XCTFail("Expected wraparound preload for \(mode)")
            }
            XCTAssertTrue(key.hasPrefix("last->first@"))
            let ready = makeSnapshot(currentIndex: 2, queueCount: target.timelineCount,
                                     currentKey: keys[2], nextKey: keys[target.index],
                                     positionSec: plan.outgoingStartSec, mode: mode,
                                     isStandbyReady: true, preloadedKey: key, preloadedPlan: plan)
            guard case .beginTransition = MixTransitionEvaluator.evaluate(ready) else {
                return XCTFail("Expected wraparound transition for \(mode)")
            }
        }
    }

    /// Views on every tab observe the controller. A mix must only redraw the ones that read its state.
    @MainActor
    func testMixStateReachesItsReadersWithoutInvalidatingEveryView() {
        let suite = "mix-state-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let playback = PlaybackController(loader: YouTubeResourceLoader { id in
            YouTubeAudioStream(videoId: id, resolve: { _, _ in throw AudioStreamError.resolveFailed },
                               fetch: { _, _ in throw AudioStreamError.resolveFailed })
        }, store: PlaybackSessionStore(defaults: defaults))
        var invalidations = 0
        let observer = playback.objectWillChange.sink { invalidations += 1 }
        defer { observer.cancel() }
        let song = track(60)
        let scene = MixSceneSnapshot(hostStart: 1, outgoing: song, incoming: song, input: .init(
            mode: "automix", durationSec: 6, planKind: nil, outgoing: nil, incoming: nil))
        for (next, active) in [(MixSceneSnapshot?.some(scene), true), (nil, false)] {
            let notified = expectation(description: "Readers of the scene are notified")
            withObservationTracking { _ = playback.mixScene } onChange: { notified.fulfill() }
            playback.publishMix(next, active: active)
            wait(for: [notified], timeout: 0)
            XCTAssertEqual(playback.isTransitionActive, active)
            XCTAssertEqual(playback.mixScene != nil, active)
        }
        XCTAssertEqual(invalidations, 0)
    }

    /// A favorites list can keep hundreds of rows mounted under the player.
    @MainActor
    func testSongChangeOnlyNotifiesTheTwoAffectedRows() {
        let suite = "song-marker-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let playback = PlaybackController(loader: YouTubeResourceLoader { id in
            YouTubeAudioStream(videoId: id, resolve: { _, _ in throw AudioStreamError.resolveFailed },
                               fetch: { _, _ in throw AudioStreamError.resolveFailed })
        }, store: PlaybackSessionStore(defaults: defaults))
        defer { playback.pause() }
        let tracks = (0..<5).map {
            Track(videoId: "marker0000\($0)", title: "Song", artists: [], album: nil, artwork: nil, duration: 60)
        }
        playback.play(tracks, startAt: 1)
        XCTAssertEqual(tracks.map { playback.isCurrent(songId: $0.songId) }, [false, true, false, false, false])
        final class Changes: @unchecked Sendable { var ids: Set<String> = [] }
        let changes = Changes()
        for id in tracks.map(\.songId) {
            withObservationTracking { _ = playback.isCurrent(songId: id) } onChange: { changes.ids.insert(id) }
        }
        playback.next()
        XCTAssertEqual(playback.index, 2)
        XCTAssertEqual(changes.ids, [tracks[1].songId, tracks[2].songId])
        XCTAssertEqual(tracks.map { playback.isCurrent(songId: $0.songId) }, [false, false, true, false, false])
        XCTAssertTrue(playback.hasCurrent)
    }

    func testMixTargetRespectsSleepAndRepeatExclusions() {
        XCTAssertNil(PlaybackSession.mixTarget(after: 2, count: 3, repeatMode: .off, sleeping: false))
        XCTAssertNil(PlaybackSession.mixTarget(after: 1, count: 3, repeatMode: .one, sleeping: false))
        XCTAssertNil(PlaybackSession.mixTarget(after: 2, count: 3, repeatMode: .all, sleeping: true))
        XCTAssertNil(PlaybackSession.mixTarget(after: 0, count: 1, repeatMode: .all, sleeping: false))
        let next = PlaybackSession.mixTarget(after: 1, count: 3, repeatMode: .all, sleeping: false)
        XCTAssertEqual(next?.index, 2)
        XCTAssertEqual(next?.timelineCount, 3)
    }

    func testListeningQualifiesAtNinetyPercentOfCatalogTime() {
        let seconds = track(191).playbackSeconds(itemSeconds: 381)
        var clock = ListeningClock()
        let times: [Int64] = [0, 171_899, 171_900, 191_000]
        for ms in times {
            let counted = clock.sample(positionMs: ms, durationMs: Int64(seconds * 1000),
                                       monotonicMs: ms, at: Date(timeIntervalSince1970: Double(ms) / 1000),
                                       playing: true)
            XCTAssertEqual(counted, ms == 171_900)
        }
    }

    private func makeSnapshot(
        currentIndex: Int = 0,
        queueCount: Int = 3,
        currentKey: String = "slot-0",
        nextKey: String? = "slot-1",
        positionSec: Double = 100.0,
        currentDurationSec: Double = 200.0,
        nextDurationSec: Double? = 200.0,
        currentAnalysis: MixAnalysisResult? = nil,
        nextAnalysis: MixAnalysisResult? = nil,
        mode: TransitionMode = .crossfade,
        crossfadeSeconds: Double = 6.0,
        smartDuration: Bool = false,
        isPlaying: Bool = true,
        isTransitionActive: Bool = false,
        isStandbyReady: Bool = false,
        preloadedKey: String? = nil,
        preloadedPlan: TransitionPlan? = nil,
        failedPreloadKey: String? = nil
    ) -> MixPlaybackSnapshot {
        MixPlaybackSnapshot(
            currentIndex: currentIndex,
            queueCount: queueCount,
            currentKey: currentKey,
            nextKey: nextKey,
            positionSec: positionSec,
            currentDurationSec: currentDurationSec,
            nextDurationSec: nextDurationSec,
            currentAnalysis: currentAnalysis,
            nextAnalysis: nextAnalysis,
            mode: mode,
            crossfadeSeconds: crossfadeSeconds,
            smartDuration: smartDuration,
            isPlaying: isPlaying,
            isTransitionActive: isTransitionActive,
            isStandbyReady: isStandbyReady,
            preloadedKey: preloadedKey,
            preloadedPlan: preloadedPlan,
            failedPreloadKey: failedPreloadKey
        )
    }

    // MARK: - Overlap scheduling & preload timing

    func testPreloadWaitsUntilPreloadLeadWindowAndBeginsAtOutgoingStart() {
        // 200 s track, manual 6 s crossfade -> outgoingStartSec = 194 s. Without analysis the next song is
        // ready 35 s before the end: preloadLeadSec = 29 s, so the window begins at 194 - (29 + 2) = 163 s.
        let tooEarly = makeSnapshot(positionSec: 162.0)
        XCTAssertEqual(MixTransitionEvaluator.evaluate(tooEarly), .none)

        let inPreloadWindow = makeSnapshot(positionSec: 180.0)
        let preloadAction = MixTransitionEvaluator.evaluate(inPreloadWindow)
        guard case let .preload(targetKey, plan) = preloadAction else {
            return XCTFail("Expected .preload, got \(preloadAction)")
        }
        XCTAssertEqual(targetKey, "slot-0->slot-1@1")
        XCTAssertEqual(plan.outgoingStartSec, 194.0, accuracy: 0.001)
        XCTAssertEqual(plan.durationSec, 6.0, accuracy: 0.001)

        // Standby ready before outgoingStartSec -> waits.
        let waitingForStart = makeSnapshot(
            positionSec: 193.0,
            isStandbyReady: true,
            preloadedKey: targetKey,
            preloadedPlan: plan
        )
        XCTAssertEqual(MixTransitionEvaluator.evaluate(waitingForStart), .none)

        // At outgoingStartSec with standby ready -> begins transition.
        let readyToStart = makeSnapshot(
            positionSec: 194.2,
            isStandbyReady: true,
            preloadedKey: targetKey,
            preloadedPlan: plan
        )
        guard case let .beginTransition(activePlan, effectiveDur) = MixTransitionEvaluator.evaluate(readyToStart) else {
            return XCTFail("Expected .beginTransition")
        }
        XCTAssertEqual(activePlan.kind, .crossfade)
        XCTAssertEqual(effectiveDur, 5.8, accuracy: 0.01)
    }

    // MARK: - Equal-power gains & beatmatch rate ramp at 0 / 50 / 100 %

    func testEqualPowerGainsAndBeatmatchRampAtZeroFiftyAndHundredPercent() {
        let plan = TransitionPlan(
            kind: .beatmatch,
            durationSec: 8.0,
            outgoingStartSec: 192.0,
            incomingStartSec: 4.0,
            initialPlaybackRate: 1.06,
            bassSwap: true,
            outCurvePower: 1.0,
            inCurvePower: 1.0
        )

        let start = MixTransitionEvaluator.rampFrame(elapsedSec: 0.0, durationSec: 8.0, plan: plan)
        XCTAssertEqual(start.progress, 0.0, accuracy: 1e-6)
        XCTAssertEqual(start.outgoingVolume, 1.0, accuracy: 1e-5)
        XCTAssertEqual(start.incomingVolume, 0.0, accuracy: 1e-5)
        XCTAssertEqual(start.incomingRate, 1.06, accuracy: 1e-4)
        XCTAssertFalse(start.isComplete)

        let mid = MixTransitionEvaluator.rampFrame(elapsedSec: 4.0, durationSec: 8.0, plan: plan)
        XCTAssertEqual(mid.progress, 0.5, accuracy: 1e-6)
        let expectedMidGain = Float(sqrt(0.5))
        XCTAssertEqual(mid.outgoingVolume, expectedMidGain, accuracy: 1e-4)
        XCTAssertEqual(mid.incomingVolume, expectedMidGain, accuracy: 1e-4)
        XCTAssertEqual(
            mid.outgoingVolume * mid.outgoingVolume + mid.incomingVolume * mid.incomingVolume,
            1.0,
            accuracy: 1e-4
        )
        XCTAssertEqual(mid.incomingRate, 1.06, accuracy: 1e-4)
        XCTAssertFalse(mid.isComplete)

        let end = MixTransitionEvaluator.rampFrame(elapsedSec: 8.0, durationSec: 8.0, plan: plan)
        XCTAssertEqual(end.progress, 1.0, accuracy: 1e-6)
        XCTAssertEqual(end.outgoingVolume, 0.0, accuracy: 1e-5)
        XCTAssertEqual(end.incomingVolume, 1.0, accuracy: 1e-5)
        XCTAssertEqual(end.incomingRate, 1.06, accuracy: 1e-5)
        XCTAssertTrue(end.isComplete)
        XCTAssertEqual(MixTransitionEvaluator.playbackRate(elapsedSec: 12, plan: plan), 1.03, accuracy: 1e-5)
        XCTAssertEqual(MixTransitionEvaluator.playbackRate(elapsedSec: 16, plan: plan), 1)
    }

    func testLateStartUsesMediaOffsetAndCutsBelowQuarterSecond() {
        let plan = TransitionPlan(kind: .beatmatch, durationSec: 6, outgoingStartSec: 180,
                                  incomingStartSec: 2, initialPlaybackRate: 1.05, bassSwap: true)
        let late = MixTransitionEvaluator.startTiming(plan: plan, position: 181)
        XCTAssertEqual(late.offset, 3.05, accuracy: 1e-9)
        XCTAssertEqual(late.duration, 5)
        XCTAssertEqual(MixTransitionEvaluator.startTiming(plan: plan, position: 185.75).duration, 0.25)
        XCTAssertEqual(MixTransitionEvaluator.startTiming(plan: plan, position: 185.8).duration, 0)
    }

    func testLateBeatmatchShortensHoldWithoutShorteningRecovery() {
        let plan = TransitionPlan(kind: .beatmatch, durationSec: 6, outgoingStartSec: 180,
                                  incomingStartSec: 2, initialPlaybackRate: 1.06, bassSwap: true)
        XCTAssertEqual(MixTransitionEvaluator.startTiming(plan: plan, position: 179.5).hold, 6)
        let hold = MixTransitionEvaluator.startTiming(plan: plan, position: 181).hold
        XCTAssertEqual(hold, 5)
        XCTAssertEqual(MixTransitionEvaluator.playbackRate(elapsedSec: 5, plan: plan, hold: hold), 1.06, accuracy: 1e-5)
        XCTAssertEqual(MixTransitionEvaluator.playbackRate(elapsedSec: 9, plan: plan, hold: hold), 1.03, accuracy: 1e-5)
        XCTAssertEqual(MixTransitionEvaluator.playbackRate(elapsedSec: 13, plan: plan, hold: hold), 1)
        let cut = MixTransitionEvaluator.startTiming(plan: plan, position: 185.875)
        XCTAssertEqual(cut.duration, 0)
        XCTAssertEqual(cut.hold, 0.125)
        XCTAssertEqual(MixTransitionEvaluator.startTiming(plan: plan, position: 187).hold, 0)
    }

    func testSleepDeadlineBlocksScheduledAndImmediateStarts() {
        XCTAssertTrue(MixTransitionEvaluator.shouldStopForSleep(remaining: -1, startDelay: 0))
        XCTAssertTrue(MixTransitionEvaluator.shouldStopForSleep(remaining: 0.03, startDelay: 0))
        XCTAssertTrue(MixTransitionEvaluator.shouldStopForSleep(remaining: 0.4, startDelay: 0.7))
        XCTAssertTrue(MixTransitionEvaluator.shouldStopForSleep(remaining: 0.71, startDelay: 0.7))
        XCTAssertFalse(MixTransitionEvaluator.shouldStopForSleep(remaining: 1, startDelay: 0.7))
        XCTAssertFalse(MixTransitionEvaluator.shouldStopForSleep(remaining: nil, startDelay: 0.7))
    }

    func testBassSwapEnvelope() {
        for (t, outDb, inDb) in [(0.0, 0.0, -18.0), (0.15, 0, -18), (0.25, -3, -18),
                                 (0.45, -9, -12), (0.55, -12, -9), (0.75, -18, -3),
                                 (0.85, -18, 0), (1, -18, 0)] {
            let gains = MixTransitionEvaluator.bassGains(progress: t)
            XCTAssertEqual(gains.outgoing, Float(outDb), accuracy: 1e-5)
            XCTAssertEqual(gains.incoming, Float(inDb), accuracy: 1e-5)
        }
    }

    func testBeatmatchRateIsClampedWithinEightPercent() {
        let extremePlan = TransitionPlan(
            kind: .beatmatch,
            durationSec: 6.0,
            outgoingStartSec: 194.0,
            incomingStartSec: 0.0,
            initialPlaybackRate: 1.25,
            bassSwap: true
        )
        let start = MixTransitionEvaluator.rampFrame(elapsedSec: 0.0, durationSec: 6.0, plan: extremePlan)
        XCTAssertEqual(start.incomingRate, Float(1.0 + MixConstants.beatmatchMaxDiff), accuracy: 1e-5)
    }

    // MARK: - Last track, cancellation on skip / mode off, incoming failure

    func testLastTrackInQueueNeverPreloadsOrFades() {
        let lastTrack = makeSnapshot(
            currentIndex: 2,
            queueCount: 3,
            currentKey: "slot-2",
            nextKey: nil,
            positionSec: 195.0
        )
        XCTAssertEqual(MixTransitionEvaluator.evaluate(lastTrack), .none)

        let lastTrackWithStalePreload = makeSnapshot(
            currentIndex: 2,
            queueCount: 3,
            currentKey: "slot-2",
            nextKey: nil,
            positionSec: 195.0,
            preloadedKey: "slot-1->slot-2@2"
        )
        XCTAssertEqual(MixTransitionEvaluator.evaluate(lastTrackWithStalePreload), .cancelPreload)
    }

    func testGaplessPreloadsOffAndConsecutiveAlbumTracks() {
        for mode in [TransitionMode.off, .automix] {
            var snapshot = makeSnapshot(positionSec: 190, mode: mode)
            snapshot.inOrder = true
            snapshot.outgoing = TransitionTrackInput(albumId: "album", trackNumber: 1)
            snapshot.incoming = TransitionTrackInput(albumId: "album", trackNumber: 2)
            guard case let .preload(key, plan) = MixTransitionEvaluator.evaluate(snapshot) else {
                return XCTFail("Expected gapless preload")
            }
            XCTAssertEqual(plan.kind, .none)
            XCTAssertEqual(plan.preloadLeadSec, 10)
            var ready = makeSnapshot(positionSec: 199.5, mode: mode, isStandbyReady: true,
                                     preloadedKey: key, preloadedPlan: plan)
            ready.inOrder = true
            ready.outgoing = snapshot.outgoing
            ready.incoming = snapshot.incoming
            XCTAssertEqual(MixTransitionEvaluator.evaluate(ready), .beginTransition(plan: plan, effectiveDurationSec: 0))
            XCTAssertEqual(MixTransitionEvaluator.startTiming(plan: plan, position: 199.5).delay, 0.5)
        }
        XCTAssertEqual(MixTransitionEvaluator.evaluate(makeSnapshot(positionSec: 189, mode: .off)), .none)
    }

    func testSkipReplacesPriorPreloadCleanly() {
        // After skipping from slot-0 to slot-1, targetKey changes so stale preload is replaced.
        let afterSkip = makeSnapshot(
            currentIndex: 1,
            queueCount: 3,
            currentKey: "slot-1",
            nextKey: "slot-2",
            positionSec: 185.0,
            preloadedKey: "slot-0->slot-1@1"
        )
        if case let .preload(targetKey, _) = MixTransitionEvaluator.evaluate(afterSkip) {
            XCTAssertEqual(targetKey, "slot-1->slot-2@2")
        } else {
            XCTFail("Expected fresh preload for new next track after skip")
        }
    }

    func testFailedPreloadKeyPreventsRetryWithoutCuttingOutgoing() {
        let failed = makeSnapshot(
            positionSec: 195.0,
            failedPreloadKey: "slot-0->slot-1@1"
        )
        XCTAssertEqual(MixTransitionEvaluator.evaluate(failed), .none)
    }

    // MARK: - Wi-Fi / cellular / Low Data Mode & mode streaming analysis policy

    func testStreamingAnalysisRespectsWiFiCellularConstrainedAndModeRules() {
        // Wi-Fi (not expensive, not constrained) -> allowed when online and AutoMix active.
        XCTAssertTrue(MixNetworkPolicy.shouldAnalyzeStream(
            isOnline: true,
            isExpensive: false,
            isConstrained: false,
            analyzeOnCellular: false,
            transitionMode: .automix,
            smartDuration: false
        ))

        // Crossfade with smart duration -> allowed on Wi-Fi.
        XCTAssertTrue(MixNetworkPolicy.shouldAnalyzeStream(
            isOnline: true,
            isExpensive: false,
            isConstrained: false,
            analyzeOnCellular: false,
            transitionMode: .crossfade,
            smartDuration: true
        ))

        // Crossfade with manual duration -> blocked (analysis is unused).
        XCTAssertFalse(MixNetworkPolicy.shouldAnalyzeStream(
            isOnline: true,
            isExpensive: false,
            isConstrained: false,
            analyzeOnCellular: true,
            transitionMode: .crossfade,
            smartDuration: false
        ))

        // Low Data Mode (constrained) -> blocked even on Wi-Fi and with cellular opt-in.
        XCTAssertFalse(MixNetworkPolicy.shouldAnalyzeStream(
            isOnline: true,
            isExpensive: false,
            isConstrained: true,
            analyzeOnCellular: true,
            transitionMode: .automix,
            smartDuration: true
        ))

        // Cellular (expensive) + default opt-out -> blocked.
        XCTAssertFalse(MixNetworkPolicy.shouldAnalyzeStream(
            isOnline: true,
            isExpensive: true,
            isConstrained: false,
            analyzeOnCellular: false,
            transitionMode: .automix,
            smartDuration: true
        ))

        // Cellular (expensive) + user opted in -> allowed when not constrained.
        XCTAssertTrue(MixNetworkPolicy.shouldAnalyzeStream(
            isOnline: true,
            isExpensive: true,
            isConstrained: false,
            analyzeOnCellular: true,
            transitionMode: .automix,
            smartDuration: true
        ))

        // Offline -> blocked even with opt-in.
        XCTAssertFalse(MixNetworkPolicy.shouldAnalyzeStream(
            isOnline: false,
            isExpensive: false,
            isConstrained: false,
            analyzeOnCellular: true,
            transitionMode: .automix,
            smartDuration: true
        ))

        // Transitions off -> blocked even on Wi-Fi.
        XCTAssertFalse(MixNetworkPolicy.shouldAnalyzeStream(
            isOnline: true,
            isExpensive: false,
            isConstrained: false,
            analyzeOnCellular: true,
            transitionMode: .off,
            smartDuration: true
        ))
    }

    // MARK: - MixSettings persistence & sanitization

    @MainActor
    func testMixSettingsDefaultsSanitizationAndAccessibleFormatting() {
        let suiteName = "openfy.tests.mixsettings.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = MixSettings(defaults: defaults)
        XCTAssertEqual(settings.transitionMode, .off)
        XCTAssertEqual(settings.crossfadeSeconds, 6.0)
        XCTAssertTrue(settings.smartDuration)
        XCTAssertEqual(settings.shuffleMode, .off)
        XCTAssertFalse(settings.analyzeOnCellular)
        XCTAssertEqual(settings.summaryText, "Desactivado")

        settings.setTransitionMode(.automix)
        settings.setCrossfadeSeconds(19.3) // clamped to 12.0
        settings.setSmartDuration(false)
        settings.setShuffleMode(.smart)
        settings.setAnalyzeOnCellular(true)

        let reloaded = MixSettings(defaults: defaults)
        XCTAssertEqual(reloaded.transitionMode, .automix)
        XCTAssertEqual(reloaded.crossfadeSeconds, 12.0)
        XCTAssertFalse(reloaded.smartDuration)
        XCTAssertEqual(reloaded.shuffleMode, .smart)
        XCTAssertTrue(reloaded.analyzeOnCellular)
        XCTAssertEqual(reloaded.summaryText, "AutoMix · 12 s")

        XCTAssertEqual(MixSettings.formatSecondsShort(6.0), "6 s")
        XCTAssertEqual(MixSettings.formatSecondsShort(6.5), "6.5 s")
        XCTAssertEqual(MixSettings.formatSecondsAccessible(6.0), "6 segundos")
        XCTAssertEqual(MixSettings.formatSecondsAccessible(6.5), "6.5 segundos")
    }
}
