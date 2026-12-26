import Foundation
import XCTest
@testable import Openfy

final class OpenfyLinkTests: XCTestCase {
    private struct Contract: Decodable {
        struct Pair: Decodable { let nonceA, nonceB, commit: Data; let pin, deviceId, code: String }
        struct Clock: Decodable { let left, right, merged: SyncStamp; let order: SyncOrder }
        struct Offset: Decodable { let samples: [[Int64]]; let expected: Int64 }
        struct Handoff: Decodable {
            struct LateState: Decodable {
                enum Interruption: String, Decodable { case timeout, disconnected }
                let committed: Bool
                let interruption: Interruption
                let releases: Int
            }
            struct TargetCancel: Decodable {
                enum Phase: String, Decodable { case preparing, ready, committing, started }
                let phase: Phase
                let stop: Bool
            }
            let order: [LinkMessageType]
            let readyMs, startedMs: Int64
            let lateState: [LateState]
            let targetCancel: [TargetCancel]
        }
        let clocks: [Clock]
        let offset: Offset
        let pair: Pair
        let messages: [String: [String]]
        let commands: [String]
        let handoff: Handoff
        let limits: [String:Int]
    }

    private func fixture() throws -> Contract {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "openfy-link-contract", withExtension: "json", subdirectory: "fixtures"))
        return try JSONDecoder().decode(Contract.self, from: Data(contentsOf: url))
    }

    func testClockCommitmentCodeAndWireLimits() throws {
        let contract = try fixture()
        let pair = contract.pair
        XCTAssertEqual(LinkPairing.commitment(pair.nonceA), pair.commit)
        XCTAssertEqual(try LinkPairing.code(nonceA: pair.nonceA, nonceB: pair.nonceB, pin: pair.pin, deviceId: pair.deviceId), pair.code)
        XCTAssertNotEqual(try LinkPairing.code(nonceA: pair.nonceA, nonceB: pair.nonceB,
                                               pin: pair.nonceB.base64EncodedString(), deviceId: pair.deviceId), pair.code)
        for row in contract.clocks {
            XCTAssertEqual(row.left.compare(row.right), row.order)
            XCTAssertEqual(row.left.merged(row.right), row.merged)
            XCTAssertEqual(row.right.merged(row.left), row.merged)
        }
        var clock = LinkClock()
        for sample in contract.offset.samples {
            guard sample.count == 3 else { return XCTFail("Bad sample") }
            clock.add(sentAtMs: sample[0], remoteAtMs: sample[1], receivedAtMs: sample[2])
        }
        XCTAssertEqual(clock.offsetMs, contract.offset.expected)
        XCTAssertEqual(LinkClock.position(3, sampledAtMs: 100, nowMs: 500, offsetMs: clock.offsetMs, playing: true), 3.5)
        XCTAssertEqual(LinkClock.position(3, sampledAtMs: 100, nowMs: 500, offsetMs: clock.offsetMs, playing: false), 3)
        XCTAssertEqual(Set(contract.messages.keys), Set(LinkMessageType.allCases.map(\.rawValue)))
        XCTAssertEqual(Set(contract.commands), Set(RemoteCommand.Kind.allCases.map(\.rawValue)))
        XCTAssertEqual(contract.limits["message"], LinkLimits.message)
        XCTAssertEqual(contract.limits["chunk"], LinkLimits.chunk)
        var gate = LinkGate()
        let data = try LinkEnvelope(type: .libraryChanged).encoded()
        for _ in 0..<LinkLimits.perSecond { _ = try gate.receive(data, nowMs: 0) }
        XCTAssertThrowsError(try gate.receive(data, nowMs: 999))
        XCTAssertNotNil(try gate.receive(data, nowMs: 1000))
        XCTAssertNil(try LinkEnvelope.decode(Data(#"{"v":1,"type":"future"}"#.utf8)))
        XCTAssertThrowsError(try LinkEnvelope.decode(Data(count: LinkLimits.message + 1)))
        XCTAssertThrowsError(try LinkEnvelope(type: .fileRequest, body: .init(hash: "../file", offset: 0)).encoded())
    }

    func testPairingCommitmentTwoApprovalsReplayExpiryAndBackoff() throws {
        let pair = try fixture().pair
        let request = LinkPairingGate.Start(deviceId: pair.deviceId, name: "Phone", commit: pair.commit)
        var gate = LinkPairingGate()
        let first = try gate.start(request, nonceB: pair.nonceB, nowMs: 0)
        XCTAssertThrowsError(try gate.start(request, nonceB: pair.nonceB, nowMs: 1))
        XCTAssertThrowsError(try gate.answer(requestId: first.requestId, local: true, accepted: true, nowMs: 2))
        let reveal = LinkPairingGate.Reveal(requestId: first.requestId, nonceA: pair.nonceA)
        XCTAssertEqual(try gate.reveal(reveal, pin: pair.pin, nowMs: 3), pair.code)
        XCTAssertNil(try gate.answer(requestId: first.requestId, local: false, accepted: true, nowMs: 4))
        XCTAssertEqual(try gate.answer(requestId: first.requestId, local: true, accepted: true, nowMs: 5)?.deviceId, pair.deviceId)
        XCTAssertThrowsError(try gate.answer(requestId: first.requestId, local: true, accepted: true, nowMs: 6))
        let expired = try gate.start(request, nonceB: pair.nonceB, nowMs: 10)
        XCTAssertThrowsError(try gate.reveal(.init(requestId: expired.requestId, nonceA: pair.nonceA), pin: pair.pin, nowMs: 60010))
        for step in 0..<3 {
            let now = 70000 + Int64(step)
            let challenge = try gate.start(request, nonceB: pair.nonceB, nowMs: now)
            let wrong = LinkPairingGate.Reveal(requestId: challenge.requestId, nonceA: pair.nonceB)
            XCTAssertThrowsError(try gate.reveal(wrong, pin: pair.pin, nowMs: now))
        }
        XCTAssertThrowsError(try gate.start(request, nonceB: pair.nonceB, nowMs: 370001))
        XCTAssertNoThrow(try gate.start(request, nonceB: pair.nonceB, nowMs: 370002))
    }

    func testCommandRoundTripAndDeduplication() throws {
        let track = Track(song: YouTubeSong(videoId: "abcdefghijk", title: "Uno", artists: []))
        let commands: [RemoteCommand] = [.play,.pause,.toggle,.next,.previous,.seek(2),.shuffle(.smart),.repeatMode(.one),
            .favorite(true),.jump("a"),.queueMove(id: "a", before: nil),.queueRemove("a"),.queuePlayNext([track]),.queueAdd([track]),
            .playTracks([track], startAt: 0),.volume(0.5),.mute(true),.video(true),.bigPictureOpen,.bigPictureClose,.bigPictureScene("a")]
        for command in commands {
            let body = LinkBody(commandId: UUID(), expectedRevision: 5, command: command)
            let encoded = try LinkEnvelope(type: .command, body: body).encoded()
            XCTAssertEqual(try LinkEnvelope.decode(encoded)?.body.command, command)
            var history = CommandHistory()
            var count = 0
            XCTAssertEqual(history.perform(body, revision: 5, volumeAvailable: true) { _ in count += 1; return .accepted }, .accepted)
            XCTAssertEqual(history.perform(body, revision: 6, volumeAvailable: true) { _ in count += 1; return .failed }, .accepted)
            XCTAssertEqual(count, 1)
            var stale = history
            var another = body
            another.commandId = UUID()
            XCTAssertEqual(stale.perform(another, revision: 6, volumeAvailable: true) { _ in .accepted }, .staleQueue)
        }
        XCTAssertFalse(RemoteCommand.queueAdd(Array(repeating: track, count: 501)).valid)
        XCTAssertFalse(RemoteCommand.playTracks([track], startAt: 1).valid)
        XCTAssertFalse(RemoteCommand.volume(2).valid)
    }

    func testHandoffEveryMessageLostDuplicatedOrLate() throws {
        let spec = try fixture().handoff
        XCTAssertEqual(spec.order, [.handoffOffer,.handoffReady,.handoffCommit,.handoffStarted])
        for dropped in -1..<spec.order.count {
            let id = UUID()
            var source = HandoffMachine(role: .source, id: id)
            var target = HandoffMachine(role: .target, id: id)
            let packets = spec.order.map { LinkEnvelope(type: $0, body: .init(handoffId: id)) }
            XCTAssertEqual(source.handle(.start), [.send(.handoffOffer)])
            var effects: [HandoffMachine.Effect] = []
            for (i,packet) in packets.enumerated() {
                if i == dropped { break }
                for _ in 0..<2 {
                    if i.isMultiple(of: 2) { effects += target.handle(.received(packet)) }
                    else { effects += source.handle(.received(packet)) }
                }
                if i == 0 { XCTAssertEqual(target.handle(.prepared), [.send(.handoffReady)]) }
                if i == 2 { XCTAssertEqual(target.handle(.startedPlaying), [.send(.handoffStarted),.finish]) }
            }
            XCTAssertEqual(effects.filter { $0 == .prepare }.count, dropped == 0 ? 0 : 1)
            XCTAssertEqual(effects.filter { $0 == .commit }.count, dropped < 0 || dropped == 3 ? 1 : 0)
            XCTAssertEqual(effects.filter { $0 == .release }.count, dropped < 0 ? 1 : 0)
            if dropped >= 0 {
                let time = dropped < 2 ? spec.readyMs : spec.startedMs
                XCTAssertTrue(source.handle(.tick(nowMs: time - 1)).isEmpty)
                XCTAssertTrue(source.handle(.tick(nowMs: time)).contains(.cancel(.timeout)))
                _ = target.handle(.tick(nowMs: spec.readyMs + spec.startedMs))
            }
            for packet in packets.reversed() {
                XCTAssertFalse(source.handle(.received(packet)).contains(.release))
                let late = target.handle(.received(packet))
                XCTAssertFalse(late.contains(.commit))
                XCTAssertFalse(late.contains(.prepare))
            }
        }
    }

    func testCancelDropReplayAndPreparationFailureNeverReleaseSource() {
        let id = UUID()
        let offer = LinkEnvelope(type: .handoffOffer, body: .init(handoffId: id))
        let cancel = LinkEnvelope(type: .handoffCancel, body: .init(handoffId: id, reason: .preparation))
        var target = HandoffMachine(role: .target, id: id)
        XCTAssertEqual(target.handle(.received(offer)), [.prepare])
        XCTAssertEqual(target.handle(.prepareFailed), [.send(.handoffCancel),.cancel(.preparation),.finish])
        XCTAssertTrue(target.handle(.received(offer)).isEmpty)
        for drop in [true,false] {
            var source = HandoffMachine(role: .source, id: id)
            _ = source.handle(.start)
            if drop { XCTAssertTrue(source.handle(.tick(nowMs: 8000)).contains(.cancel(.timeout))) }
            else { XCTAssertEqual(source.handle(.received(cancel)), [.cancel(.preparation),.finish]) }
            XCTAssertTrue(source.handle(.received(cancel)).isEmpty)
            XCTAssertTrue(source.handle(.received(.init(type: .handoffStarted, body: .init(handoffId: id)))).isEmpty)
        }
    }

    func testLateStateAfterTimeoutOrDisconnectReleasesOnlyACommittedSourceOnce() throws {
        let spec = try fixture().handoff
        for scenario in spec.lateState {
            let id = UUID()
            var source = HandoffMachine(role: .source, id: id)
            _ = source.handle(.start)
            if scenario.committed {
                let ready = LinkEnvelope(type: .handoffReady, body: .init(handoffId: id))
                XCTAssertEqual(source.handle(.received(ready)), [.send(.handoffCommit)])
            }
            let interruption: HandoffMachine.Event = scenario.interruption == .timeout
                ? .tick(nowMs: scenario.committed ? spec.startedMs : spec.readyMs) : .disconnected
            let cancelled = source.handle(interruption)
            XCTAssertTrue(cancelled.contains(.cancel(scenario.interruption == .timeout ? .timeout : .disconnected)))
            XCTAssertFalse(cancelled.contains(.release))
            XCTAssertTrue(source.handle(.disconnected).isEmpty)
            let wrong = LinkEnvelope(type: .state, body: .init(state: .init(activeHandoff: UUID())))
            XCTAssertTrue(source.handle(.received(wrong)).isEmpty)
            let started = LinkEnvelope(type: .handoffStarted, body: .init(handoffId: id))
            XCTAssertTrue(source.handle(.received(started)).isEmpty)
            let state = LinkEnvelope(type: .state, body: .init(state: .init(activeHandoff: id)))
            let recovered = source.handle(.received(state))
            XCTAssertEqual(recovered.filter { $0 == .release }.count, scenario.releases)
            XCTAssertTrue(source.handle(.received(state)).isEmpty)
        }
    }

    func testTargetCancelStopsPreparationOrPendingStart() throws {
        for scenario in try fixture().handoff.targetCancel {
            let id = UUID()
            var target = HandoffMachine(role: .target, id: id)
            let offer = LinkEnvelope(type: .handoffOffer, body: .init(handoffId: id))
            XCTAssertEqual(target.handle(.received(offer)), [.prepare])
            if scenario.phase != .preparing { XCTAssertEqual(target.handle(.prepared), [.send(.handoffReady)]) }
            if scenario.phase == .committing || scenario.phase == .started {
                let commit = LinkEnvelope(type: .handoffCommit, body: .init(handoffId: id, position: 0, sampledAtMs: 0, playing: true))
                XCTAssertEqual(target.handle(.received(commit)), [.commit])
            }
            if scenario.phase == .started { XCTAssertEqual(target.handle(.startedPlaying), [.send(.handoffStarted),.finish]) }
            let cancel = LinkEnvelope(type: .handoffCancel, body: .init(handoffId: id, reason: .timeout))
            let expected: [HandoffMachine.Effect] = scenario.stop ? [.cancel(.timeout),.finish] : []
            XCTAssertEqual(target.handle(.received(cancel)), expected)
            XCTAssertTrue(target.handle(.received(cancel)).isEmpty)
            XCTAssertTrue(target.handle(.prepared).isEmpty)
            XCTAssertTrue(target.handle(.startedPlaying).isEmpty)
        }
    }

    func testStateRecoversLostStartedAndSmallerOfferWins() {
        let id = UUID()
        var source = HandoffMachine(role: .source, id: id)
        _ = source.handle(.start)
        _ = source.handle(.received(.init(type: .handoffReady, body: .init(handoffId: id))))
        let state = LinkEnvelope(type: .state, body: .init(state: .init(activeHandoff: id)))
        XCTAssertEqual(source.handle(.received(state)), [.release,.finish])
        XCTAssertTrue(source.handle(.received(state)).isEmpty)
        let other = UUID()
        let smaller = id.uuidString < other.uuidString ? id : other
        var simultaneous = HandoffMachine(role: .source, id: smaller == id ? other : id)
        _ = simultaneous.handle(.start)
        XCTAssertEqual(simultaneous.handle(.received(.init(type: .handoffOffer, body: .init(handoffId: smaller)))),
                       [.cancel(.superseded),.prepare])
        XCTAssertTrue(simultaneous.handle(.disconnected).contains(.cancel(.disconnected)))
        XCTAssertTrue(simultaneous.handle(.prepared).isEmpty)
    }

    func testQueuePartsAndPlaybackContextSurvive() throws {
        let track = Track(song: YouTubeSong(videoId: "abcdefghijk", title: "Uno", artists: ["A"]))
        let keys = (0..<501).map { String($0) }
        let session = PlaybackSession(queue: Array(repeating: track, count: keys.count), index: 250, position: 24,
                                      shuffleMode: .smart, queueEntryKeys: keys, originalOrder: keys, repeatMode: .all,
                                      queueContext: "Test", manualKeys: ["1"], origin: .favorites, addedKeys: ["2"])
        let value = LinkSnapshot(id: UUID(), session: session, playing: false, sampledAtMs: 500, videoMode: true,
                                 sleepEndsAtMs: nil, sleepAtTrackEnd: true, carriedMs: 2000, carriedQualified: false)
        let messages = try value.messages()
        var assembly = HandoffAssembly()
        for message in messages.dropLast().reversed() {
            let packet = try XCTUnwrap(LinkEnvelope.decode(message.encoded()))
            XCTAssertNil(try assembly.accept(packet))
            XCTAssertNil(try assembly.accept(packet))
        }
        let offer = try XCTUnwrap(messages.last)
        XCTAssertEqual(try assembly.accept(offer), value)
        XCTAssertThrowsError(try assembly.accept(offer))
    }

    @MainActor
    func testRemoteQueueAndLyricsFollowTheControlledDevice() throws {
        let driver = SimulatedLinkDriver()
        let model = LinkModel(driver: driver)
        model.start()
        defer { model.stop() }
        let peer = try XCTUnwrap(model.peers.first { $0.canControl })
        let song = try XCTUnwrap(driver.state.track)
        let queue = RemoteQueue(entries: [.init(id: song.id, title: song.title, artist: song.artist, entry: "a"),
                                          .init(id: song.id, title: song.title, artist: song.artist, entry: "b")],
                                index: 0, revision: 3)
        driver.onEvent?(.queue(peerId: peer.id, queue))
        driver.onEvent?(.lyrics(peerId: peer.id, .init(trackId: song.id, lines: [])))
        driver.onEvent?(.queue(peerId: "unknown", queue))
        XCTAssertNil(model.remoteQueue)
        model.select(peer)
        XCTAssertEqual(model.remoteQueue, queue)
        XCTAssertEqual(model.remoteLyrics?.trackId, song.id)
        driver.state.track = .init(id: "next", title: "Dos", artist: "Openfy")
        driver.publish()
        XCTAssertNil(model.remoteLyrics)
        model.select(nil)
        XCTAssertNil(model.remoteQueue)
    }

    @MainActor
    func testRoutingDismissalAndClosure() async throws {
        let driver = SimulatedLinkDriver()
        let model = LinkModel(driver: driver)
        var locals: [RemoteCommand] = []
        let intent = PlaybackIntent(link: model, localState: { RemoteState(position: 7) },
                                    localAction: { locals.append($0) }, now: { driver.state.sampledAtMs + 1000 })
        model.start()
        let peer = try XCTUnwrap(model.suggestion?.peer)
        model.dismissSuggestion()
        driver.publish()
        XCTAssertNil(model.suggestion)
        driver.state.track = .init(id: "next", title: "Dos", artist: "Openfy")
        driver.publish()
        XCTAssertEqual(model.suggestion?.track.id, "next")
        intent.perform(.play)
        XCTAssertEqual(locals, [.play])
        model.select(peer)
        XCTAssertEqual(intent.position, 25)
        intent.perform(.pause)
        for _ in 0..<50 where driver.lastCommand == nil { await Task.yield() }
        XCTAssertEqual(driver.lastCommand, .pause)
        XCTAssertEqual(locals, [.play])
        try await model.continueHere(from: peer)
        XCTAssertNil(model.target)
        try await model.play(on: peer)
        XCTAssertEqual(model.target, peer)
        driver.onEvent?(.pairing(.compare(code: "123456", name: peer.name)))
        model.acceptPairing()
        XCTAssertEqual(model.pairing, .done)
        await model.startImport([.albums])
        XCTAssertEqual(model.transfer?.part, .albums)
        model.cancelImport()
        XCTAssertNil(model.transfer)
        await model.unlink(peer)
        XCTAssertNil(model.target)
        intent.stop()
        model.stop()
        XCTAssertNil(driver.onEvent)
        XCTAssertFalse(driver.running)
    }
}
