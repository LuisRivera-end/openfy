import Metal
import XCTest
@testable import Openfy

/// Loads `tests/fixtures/kinetic-lyrics-contract.json`, the same fixture Vitest, xUnit, and Android use.
final class KineticLyricsContractTests: XCTestCase {
    private enum AnyJSONInput: Decodable {
        case string(String)
        case number(Double)
        case null

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if container.decodeNil() {
                self = .null
            } else if let str = try? container.decode(String.self) {
                self = .string(str)
            } else if let num = try? container.decode(Double.self) {
                self = .number(num)
            } else {
                self = .null
            }
        }

        var asAny: Any? {
            switch self {
            case let .string(value): return value
            case let .number(value): return value
            case .null: return nil
            }
        }
    }

    private struct Fixture: Decodable {
        struct ConstantsFixture: Decodable {
            let wordInMs: Int
            let sceneFadeMs: Int
            let gap: Double
            let linger: Double
            let lead: Double
            let sectionLines: Int
            let minWord: Double
            let maxWordPerToken: Double
            let defaultWordPerToken: Double
        }

        struct StyleCase: Decodable {
            let input: AnyJSONInput
            let expected: String
        }

        struct HashCase: Decodable {
            let input: String
            let expected: UInt32
        }

        struct TimedWordFixture: Decodable {
            let text: String
            let time: Double
            let end: Double
        }

        struct InterpolationCase: Decodable {
            let song: String
            let line: LyricsLine
            let nextTime: Double?
            let expected: [TimedWordFixture]
        }

        struct KineticWordFixture: Decodable {
            let text: String
            let time: Double
            let end: Double
            let line: Int
            let word: Int
            let style: String
            let icon: String?
        }

        struct SceneSectionFixture: Decodable {
            let index: Int
            let start: Double
            let scene: String
        }

        struct WordRefFixture: Decodable {
            let line: Int
            let word: Int
        }

        struct StackCase: Decodable {
            let position: Double
            let prev: WordRefFixture?
            let current: WordRefFixture?
            let next: WordRefFixture?
            let progress: Double
        }

        struct SceneLookupCase: Decodable {
            let position: Double
            let section: Int
        }

        struct SongCase: Decodable {
            let name: String
            let trackId: String
            let lines: [LyricsLine]
            let words: [KineticWordFixture]
            let sections: [SceneSectionFixture]
            let stacks: [StackCase]
            let scenes: [SceneLookupCase]
        }

        struct EmptySongCase: Decodable {
            let trackId: String
            let sections: [SceneSectionFixture]
        }

        let constants: ConstantsFixture
        let styles: [StyleCase]
        let hashes: [HashCase]
        let interpolation: [InterpolationCase]
        let songs: [SongCase]
        let emptySong: EmptySongCase
    }

    private func loadFixture() throws -> Fixture {
        let url = try XCTUnwrap(
            Bundle(for: Self.self).url(
                forResource: "kinetic-lyrics-contract",
                withExtension: "json",
                subdirectory: "fixtures"
            )
        )
        return try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
    }

    private func assertWordRef(
        _ expected: Fixture.WordRefFixture?,
        _ actual: KineticWord?,
        label: String
    ) throws {
        if let expected {
            let got = try XCTUnwrap(actual, label)
            XCTAssertEqual(got.line, expected.line, "\(label) line")
            XCTAssertEqual(got.word, expected.word, "\(label) word")
        } else {
            XCTAssertNil(actual, label)
        }
    }

    @MainActor
    func testLocalActionTargetPreservesSourceWithoutLibraryRecord() throws {
        let track = Track(videoId: "", title: "Local", artists: ["Artista"], album: nil,
                          artwork: nil, duration: nil, songId: "local:1", source: "local", localPath: "song.m4a")
        let target = try XCTUnwrap(SongActionTarget.localActionTarget(track))
        XCTAssertTrue(target.isLocal)
        XCTAssertEqual(target.songId, track.songId)
        guard case let .record(record) = target else { return XCTFail("Expected a local record") }
        XCTAssertEqual(record.path, track.localPath)
    }

    func testConstantsMatchContract() throws {
        let c = try loadFixture().constants
        XCTAssertEqual(KineticLyrics.wordInMs, c.wordInMs)
        XCTAssertEqual(KineticLyrics.sceneFadeMs, c.sceneFadeMs)
        XCTAssertEqual(KineticLyrics.gap, c.gap, accuracy: 1e-9)
        XCTAssertEqual(KineticLyrics.linger, c.linger, accuracy: 1e-9)
        XCTAssertEqual(KineticLyrics.lead, c.lead, accuracy: 1e-9)
        XCTAssertEqual(KineticLyrics.sectionLines, c.sectionLines)
        XCTAssertEqual(KineticLyrics.minWord, c.minWord, accuracy: 1e-9)
        XCTAssertEqual(KineticLyrics.maxWordPerToken, c.maxWordPerToken, accuracy: 1e-9)
        XCTAssertEqual(KineticLyrics.defaultWordPerToken, c.defaultWordPerToken, accuracy: 1e-9)
    }

    func testBigPictureStyleNormalizesValues() throws {
        let cases = try loadFixture().styles
        XCTAssertFalse(cases.isEmpty)
        for item in cases {
            let got = KineticLyrics.bigPictureStyle(item.input.asAny)
            XCTAssertEqual(got.rawValue, item.expected, "input=\(item.input)")
        }
    }

    func testFnv1aMatchesUtf8ContractHashes() throws {
        let cases = try loadFixture().hashes
        XCTAssertFalse(cases.isEmpty)
        for item in cases {
            XCTAssertEqual(KineticLyrics.fnv1a(item.input), item.expected, "input=\(item.input)")
        }
    }

    func testInterpolateWordsMatchesContract() throws {
        let cases = try loadFixture().interpolation
        XCTAssertFalse(cases.isEmpty)
        for (index, item) in cases.enumerated() {
            let actual = KineticLyrics.interpolateWords(line: item.line, nextTime: item.nextTime)
            XCTAssertEqual(actual.count, item.expected.count, "\(item.song)[\(index)] size")
            for wordIndex in 0..<min(actual.count, item.expected.count) {
                let got = actual[wordIndex]
                let want = item.expected[wordIndex]
                let label = "\(item.song)[\(index)][\(wordIndex)]"
                XCTAssertEqual(got.text, want.text, "\(label) text")
                XCTAssertEqual(got.time, want.time, accuracy: 1e-9, "\(label) time")
                XCTAssertEqual(got.end, want.end, accuracy: 1e-9, "\(label) end")
            }
        }
    }

    func testSongsWordsSectionsStacksAndScenesMatchContract() throws {
        let songs = try loadFixture().songs
        XCTAssertFalse(songs.isEmpty)

        for song in songs {
            let words = KineticLyrics.kineticWords(lines: song.lines, trackId: song.trackId)
            XCTAssertEqual(words.count, song.words.count, "\(song.name) words size")
            for (index, pair) in zip(words, song.words).enumerated() {
                let (got, want) = pair
                let label = "\(song.name) word[\(index)]"
                XCTAssertEqual(got.text, want.text, "\(label) text")
                XCTAssertEqual(got.time, want.time, accuracy: 1e-9, "\(label) time")
                XCTAssertEqual(got.end, want.end, accuracy: 1e-9, "\(label) end")
                XCTAssertEqual(got.line, want.line, "\(label) line")
                XCTAssertEqual(got.word, want.word, "\(label) word")
                XCTAssertEqual(got.style.rawValue, want.style, "\(label) style")
                XCTAssertEqual(got.icon?.rawValue, want.icon, "\(label) icon")
                if index > 0 {
                    XCTAssertFalse(
                        got.style == .box && words[index - 1].style == .box,
                        "\(label) consecutive box styles are forbidden"
                    )
                    XCTAssertFalse(
                        got.style == .icon && words[index - 1].style == .icon,
                        "\(label) consecutive icon styles are forbidden"
                    )
                }
            }

            let sections = KineticLyrics.sceneSections(words: words, trackId: song.trackId)
            XCTAssertEqual(sections.count, song.sections.count, "\(song.name) sections size")
            for (index, pair) in zip(sections, song.sections).enumerated() {
                let (got, want) = pair
                let label = "\(song.name) section[\(index)]"
                XCTAssertEqual(got.index, want.index, "\(label) index")
                XCTAssertEqual(got.start, want.start, accuracy: 1e-9, "\(label) start")
                XCTAssertEqual(got.scene.rawValue, want.scene, "\(label) scene")
            }

            for stackCase in song.stacks {
                let got = KineticLyrics.kineticStack(words: words, position: stackCase.position)
                let label = "\(song.name) stack@\(stackCase.position)"
                try assertWordRef(stackCase.prev, got.prev, label: "\(label) prev")
                try assertWordRef(stackCase.current, got.current, label: "\(label) current")
                try assertWordRef(stackCase.next, got.next, label: "\(label) next")
                XCTAssertEqual(
                    KineticLyrics.roundMs(got.progress),
                    stackCase.progress,
                    accuracy: 1e-9,
                    "\(label) progress"
                )
            }

            for sceneCase in song.scenes {
                let got = KineticLyrics.sceneAt(sections: sections, position: sceneCase.position)
                XCTAssertEqual(got.index, sceneCase.section, "\(song.name) scene@\(sceneCase.position)")
            }
        }
    }

    func testEmptySongProducesSingleSectionFromTrackOffset() throws {
        let empty = try loadFixture().emptySong
        let sections = KineticLyrics.sceneSections(words: [], trackId: empty.trackId)
        XCTAssertEqual(sections.count, empty.sections.count)
        for (index, want) in empty.sections.enumerated() {
            XCTAssertEqual(sections[index].index, want.index)
            XCTAssertEqual(sections[index].start, want.start, accuracy: 1e-9)
            XCTAssertEqual(sections[index].scene.rawValue, want.scene)
        }
        XCTAssertEqual(KineticLyrics.sceneAt(sections: sections, position: 0.0), sections[0])
        XCTAssertEqual(KineticLyrics.sceneAt(sections: sections, position: 120.0), sections[0])
    }

    func testScenesPaletteRespectsChromaFloorAndBoxInkContrast() throws {
        let boxInk = try XCTUnwrap(ScenesPaletteEngine.parseHex("#09080e"))
        let neutralGrey = SceneRgb(r: 0.45, g: 0.45, b: 0.46)
        XCTAssertLessThan(ScenesPaletteEngine.oklchChroma(neutralGrey), 0.08)

        for scene in SceneName.allCases {
            let fromNil = ScenesPaletteEngine.resolve(scene: scene, cover: nil)
            let fromGrey = ScenesPaletteEngine.resolve(scene: scene, cover: neutralGrey)
            XCTAssertEqual(fromGrey.accent, fromNil.accent, "\(scene) low-chroma falls back to video accent")
            XCTAssertGreaterThanOrEqual(ScenesPaletteEngine.contrastRatio(fromNil.accent, boxInk), 7.0)
            XCTAssertGreaterThanOrEqual(ScenesPaletteEngine.contrastRatio(fromGrey.accent, boxInk), 7.0)
        }

        let saturatedCobalt = try XCTUnwrap(ScenesPaletteEngine.parseHex("#2652cc"))
        XCTAssertGreaterThanOrEqual(ScenesPaletteEngine.oklchChroma(saturatedCobalt), 0.08)
        for scene in SceneName.allCases {
            let resolved = ScenesPaletteEngine.resolve(scene: scene, cover: saturatedCobalt)
            XCTAssertGreaterThanOrEqual(ScenesPaletteEngine.contrastRatio(resolved.accent, boxInk), 7.0)
        }
    }

    func testWordOnsetPulseDecaysMonotonicallyAndStaysBounded() {
        let word = KineticWord(text: "stars", time: 10.0, end: 10.6, line: 0, word: 0, style: .box)
        let start = ScenesPaletteEngine.wordOnsetPulse(current: word, positionSec: 10.0)
        let mid = ScenesPaletteEngine.wordOnsetPulse(current: word, positionSec: 10.25)
        let late = ScenesPaletteEngine.wordOnsetPulse(current: word, positionSec: 11.0)
        XCTAssertTrue((0...1).contains(start.bass) && (0...1).contains(start.mid) && (0...1).contains(start.high))
        XCTAssertGreaterThan(start.bass, mid.bass)
        XCTAssertGreaterThan(mid.bass, late.bass)
        XCTAssertGreaterThan(start.high, mid.high)
        XCTAssertGreaterThan(mid.high, late.high)

        let zero = ScenesPaletteEngine.wordOnsetPulse(current: nil, positionSec: 10.0)
        XCTAssertEqual(zero.bass, 0, accuracy: 1e-6)
        XCTAssertEqual(zero.mid, 0, accuracy: 1e-6)
        XCTAssertEqual(zero.high, 0, accuracy: 1e-6)
    }

    func testSemanticLyricIconsMatchAndParseSharedGeometry() {
        XCTAssertEqual(LyricIconVector.glyphs.count, LyricIcon.allCases.count)
        for icon in LyricIcon.allCases {
            let paths = LyricIconVector.paths(for: icon)
            XCTAssertFalse(paths.isEmpty, "\(icon.rawValue) must have vector paths")
            for path in paths {
                XCTAssertFalse(path.isEmpty, "\(icon.rawValue) path must parse to non-empty geometry")
            }
        }
        XCTAssertEqual(KineticLyrics.normalizeLyricToken("«Star's!»"), "star")
        XCTAssertEqual(KineticLyrics.normalizeLyricToken("¡Corazón!"), "corazon")
        XCTAssertEqual(KineticLyrics.lyricIcon("stars"), .star)
        XCTAssertNil(KineticLyrics.lyricIcon("missing"))
    }

    func testScenesMetalShaderCompilesWhenDeviceAvailable() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let library = try ScenesMetalShader.compileLibrary(device: device)
        XCTAssertNotNil(library.makeFunction(name: "scenesVertex"))
        XCTAssertNotNil(library.makeFunction(name: "scenesFragment"))
    }
}
