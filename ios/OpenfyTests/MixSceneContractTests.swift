import XCTest
@testable import Openfy

final class MixSceneContractTests: XCTestCase {
    private func load<T: Decodable>(_ name: String) throws -> T {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: name, withExtension: "json",
                                                          subdirectory: "fixtures"))
        return try JSONDecoder().decode(T.self, from: Data(contentsOf: url))
    }

    private struct Fixture: Decodable {
        struct Phase<T: Decodable>: Decodable { let durationSec: Double; let expected: T }
        struct Gain: Decodable { let gain, expected: Double }
        struct Growth: Decodable { let elapsedSec, durationSec, expected: Double }
        struct Clock: Decodable {
            let name: String
            let previous: Double?
            let estimate, durationSec, dt, expected: Double
        }
        struct Parse: Decodable { let key: String?; let expected: String }
        struct Front: Decodable {
            let arrangement: MixScene.Arrangement
            let outgoingGain, incomingGain: Double
            let expected: Bool
        }
        struct Geometry<T: Decodable>: Decodable {
            let name: String
            let arrangement: MixScene.Arrangement?
            let portrait: Bool?
            let stage: MixScene.Box
            let slot: MixScene.Box?
            let elapsedSec, durationSec: Double?
            let viewportWidth: Double
            let expected: T
        }
        struct Layout: Decodable {
            let left, right, bridge: MixScene.Box
            let leftCaption, rightCaption: MixScene.Box?
            let leftCaptionAlign, rightCaptionAlign: MixScene.CaptionAlign?
            let showRoles: Bool?
        }
        let tolerance: Double
        let constants, arrangementConstants: [String: Double]
        let phaseSeconds: [Phase<Double>]
        let presents: [Phase<Bool>]
        let depth, dim: [Gain]
        let grow: [Growth]
        let stepClock: [Clock]
        let parseArrangement: [Parse]
        let incomingInFront: [Front]
        let pair, portraitPair, arrange: [Geometry<Layout>]
        let frame, portraitFrame, frameFor: [Geometry<MixScene.State>]
    }

    func testScene() throws {
        let f: Fixture = try load("mix-scene-contract")
        XCTAssertEqual(f.tolerance, 1e-9)
        func check(_ actual: Double, _ expected: Double, _ name: String = "", line: UInt = #line) {
            XCTAssertEqual(actual, expected, accuracy: f.tolerance, name, line: line)
        }
        func checkConstants(_ expected: [String: Double], _ actual: [String: Double]) {
            XCTAssertEqual(Set(actual.keys), Set(expected.keys))
            for (key, value) in expected { check(actual[key] ?? .nan, value, key) }
        }
        checkConstants(f.constants, [
            "minPresentSeconds": MixScene.minPresentSeconds,
            "maxPhaseSeconds": MixScene.maxPhaseSeconds,
            "phaseShare": MixScene.phaseShare,
            "stageMargin": MixScene.stageMargin,
            "bridgeShare": MixScene.bridgeShare,
            "bridgeMin": MixScene.bridgeMin,
            "maxHeightShare": MixScene.maxHeightShare,
            "captionSpace": MixScene.captionSpace,
            "captionGap": MixScene.captionGap,
            "depthScale": MixScene.depthScale,
            "depthDim": MixScene.depthDim,
            "pulseScale": MixScene.pulseScale,
            "arriveShare": MixScene.arriveShare,
            "infoLands": MixScene.infoLands,
            "lyricsLand": MixScene.lyricsLand,
            "veilOpacity": MixScene.veilOpacity,
            "beamAlpha": MixScene.beamAlpha,
            "portraitPairGap": MixScene.portraitPairGap,
            "portraitCaptionSpace": MixScene.portraitCaptionSpace,
            "portraitCaptionGap": MixScene.portraitCaptionGap,
            "portraitBridgeGap": MixScene.portraitBridgeGap,
            "portraitBridgeHeight": MixScene.portraitBridgeHeight,
            "portraitMaxHeightShare": MixScene.portraitMaxHeightShare,
            "portraitFootRoom": MixScene.portraitFootRoom,
        ])
        checkConstants(f.arrangementConstants, [
            "diagonalSideShare": MixScene.diagonalSideShare,
            "diagonalOverlapShare": MixScene.diagonalOverlapShare,
            "diagonalPocketGap": MixScene.diagonalPocketGap,
            "diagonalBridgeGap": MixScene.diagonalBridgeGap,
            "diagonalBridgeHeight": MixScene.diagonalBridgeHeight,
            "diagonalFootRoom": MixScene.diagonalFootRoom,
            "stackedMaxWidthShare": MixScene.stackedMaxWidthShare,
            "stackedBridgeShare": MixScene.stackedBridgeShare,
            "stackedBridgeMin": MixScene.stackedBridgeMin,
            "stackedBridgeMinWidth": MixScene.stackedBridgeMinWidth,
            "stackedBridgeWidthShare": MixScene.stackedBridgeWidthShare,
            "stackedCaptionSpace": MixScene.stackedCaptionSpace,
            "stackedCaptionGap": MixScene.stackedCaptionGap,
            "stackedVerticalPad": MixScene.stackedVerticalPad,
            "landscapeDiagonalBridgeGap": MixScene.landscapeDiagonalBridgeGap,
            "landscapeDiagonalBridgeMinWidth": MixScene.landscapeDiagonalBridgeMinWidth,
            "landscapeDiagonalBridgeWidthShare": MixScene.landscapeDiagonalBridgeWidthShare,
            "landscapeStackedBridgeMin": MixScene.landscapeStackedBridgeMin,
            "landscapeStackedWidthShare": MixScene.landscapeStackedWidthShare,
            "landscapeStackedBridgeShare": MixScene.landscapeStackedBridgeShare,
            "landscapeStackedBridgeMinWidth": MixScene.landscapeStackedBridgeMinWidth,
            "landscapeStackedBridgeWidthShare": MixScene.landscapeStackedBridgeWidthShare,
            "landscapeStackedCaptionShare": MixScene.landscapeStackedCaptionShare,
            "landscapeStackedCaptionMin": MixScene.landscapeStackedCaptionMin,
            "landscapeStackedGap": MixScene.landscapeStackedGap,
        ])
        for c in f.phaseSeconds { check(MixScene.phaseSeconds(c.durationSec), c.expected) }
        for c in f.presents { XCTAssertEqual(MixScene.presents(c.durationSec), c.expected) }
        for c in f.depth { check(MixScene.depth(c.gain), c.expected) }
        for c in f.dim { check(MixScene.dim(c.gain), c.expected) }
        for c in f.grow { check(MixScene.grow(c.elapsedSec, c.durationSec), c.expected) }
        for c in f.stepClock {
            check(MixScene.stepClock(c.previous, c.estimate, c.durationSec, c.dt), c.expected, c.name)
        }
        for c in f.parseArrangement { XCTAssertEqual(MixScene.parseArrangement(c.key).key, c.expected) }
        for c in f.incomingInFront {
            XCTAssertEqual(MixScene.incomingInFront(c.arrangement, c.outgoingGain, c.incomingGain), c.expected)
        }

        func box(_ a: MixScene.Box, _ b: MixScene.Box, _ name: String) {
            check(a.x, b.x, name + ".x")
            check(a.y, b.y, name + ".y")
            check(a.width, b.width, name + ".width")
            check(a.height, b.height, name + ".height")
        }
        func layout(_ a: MixScene.Layout, _ c: Fixture.Geometry<Fixture.Layout>) {
            box(a.left, c.expected.left, c.name + ".left")
            box(a.right, c.expected.right, c.name + ".right")
            box(a.bridge, c.expected.bridge, c.name + ".bridge")
        }
        for c in f.pair { layout(MixScene.pair(c.stage, c.viewportWidth), c) }
        for c in f.portraitPair { layout(MixScene.portraitPair(c.stage, c.viewportWidth), c) }
        for c in f.arrange {
            let a = MixScene.arrange(try XCTUnwrap(c.arrangement), try XCTUnwrap(c.portrait), c.stage, c.viewportWidth)
            layout(a, c)
            box(a.leftCaption, try XCTUnwrap(c.expected.leftCaption), c.name + ".leftCaption")
            box(a.rightCaption, try XCTUnwrap(c.expected.rightCaption), c.name + ".rightCaption")
            XCTAssertEqual(a.leftCaptionAlign, c.expected.leftCaptionAlign, c.name)
            XCTAssertEqual(a.rightCaptionAlign, c.expected.rightCaptionAlign, c.name)
            XCTAssertEqual(a.showRoles, c.expected.showRoles, c.name)
        }
        func state(_ a: MixScene.State, _ c: Fixture.Geometry<MixScene.State>) {
            let b = c.expected
            box(a.outgoing, b.outgoing, c.name + ".outgoing")
            box(a.incoming, b.incoming, c.name + ".incoming")
            check(a.outgoingOpacity, b.outgoingOpacity, c.name)
            check(a.incomingOpacity, b.incomingOpacity, c.name)
            check(a.beams, b.beams, c.name)
            check(a.captions, b.captions, c.name)
            check(a.fader, b.fader, c.name)
            check(a.outgoingGain, b.outgoingGain, c.name)
            check(a.incomingGain, b.incomingGain, c.name)
        }
        for c in f.frame {
            state(MixScene.frame(try XCTUnwrap(c.elapsedSec), try XCTUnwrap(c.durationSec),
                                 try XCTUnwrap(c.slot), c.stage, c.viewportWidth), c)
        }
        for c in f.portraitFrame {
            state(MixScene.portraitFrame(try XCTUnwrap(c.elapsedSec), try XCTUnwrap(c.durationSec),
                                         try XCTUnwrap(c.slot), c.stage, c.viewportWidth), c)
        }
        for c in f.frameFor {
            state(MixScene.frameFor(try XCTUnwrap(c.arrangement), try XCTUnwrap(c.portrait),
                                    try XCTUnwrap(c.elapsedSec), try XCTUnwrap(c.durationSec),
                                    try XCTUnwrap(c.slot), c.stage, c.viewportWidth), c)
        }
    }

    @MainActor
    func testDeviceLayout() throws {
        let suite = "openfy.tests.layout.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = MixSettings(defaults: defaults)
        XCTAssertEqual(settings.layout, .pair)
        for value in MixScene.Arrangement.allCases {
            settings.setLayout(value)
            XCTAssertEqual(MixSettings(defaults: defaults).layout, value)
        }
        defaults.set(" Diagonal ", forKey: "openfy.mix.layout.v1")
        XCTAssertEqual(MixSettings(defaults: defaults).layout, .diagonal)
        defaults.set("unknown", forKey: "openfy.mix.layout.v1")
        XCTAssertEqual(MixSettings(defaults: defaults).layout, .pair)
    }

    func testPacing() {
        let pacing = MixScene.summarizePacing([0.03, 0.01, 0.02], targetFps: 60)
        XCTAssertEqual(pacing.frames, 3)
        XCTAssertEqual(pacing.actualFps, 50, accuracy: 1e-9)
        XCTAssertEqual(pacing.medianMs, 20)
        XCTAssertEqual(pacing.p95Ms, 30)
        XCTAssertEqual(pacing.maxMs, 30)
        XCTAssertEqual(pacing.drops, 1)
    }

    func testDescription() throws {
        struct Descriptions: Decodable {
            struct Example: Decodable {
                let name: String
                let input: MixScene.DescribeInput
                let expected: MixScene.Description
            }
            struct Seconds: Decodable { let seconds: Double; let expected: String }
            let cases: [Example]
            let seconds: [Seconds]
        }
        let f: Descriptions = try load("mix-describe-contract")
        for c in f.cases { XCTAssertEqual(MixScene.mixDescribe(c.input), c.expected, c.name) }
        for c in f.seconds { XCTAssertEqual(MixScene.mixSeconds(c.seconds), c.expected) }
        XCTAssertEqual(MixScene.mixSeconds(1.25), "1.3")
        XCTAssertEqual(MixScene.mixSeconds(.nan), "0.0")
    }
}
