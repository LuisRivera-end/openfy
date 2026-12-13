import XCTest
@testable import Openfy

/// Loads `tests/fixtures/lyrics-contract.json`, the same fixture Vitest, xUnit, and Android use.
final class LyricsContractTests: XCTestCase {
    private struct Fixture: Decodable {
        struct ParseCase: Decodable {
            let name: String
            let lrc: String
            let lines: [LyricsLine]
        }

        struct LyricsfileCase: Decodable {
            let name: String
            let yaml: String
            let lines: [LyricsLine]?
        }

        struct ActiveExpected: Decodable {
            let index: Int
            let progress: Double
        }

        struct ActiveCase: Decodable {
            let line: String
            let next: Double?
            let position: Double
            let expected: ActiveExpected?
        }

        struct SignatureFixture: Decodable {
            let title: String
            let artists: [String]
            let album: String?
            let duration: Double?

            var signature: LyricsSignature {
                LyricsSignature(title: title, artists: artists, album: album, duration: duration)
            }
        }

        struct RecordFixture: Decodable {
            let id: Int64
            let trackName: String
            let artistName: String
            let albumName: String?
            let duration: Double?
            let tier: Int?

            func toRecord(instrumental: Bool = false) -> LrcRecord {
                LrcRecord(
                    id: id,
                    trackName: trackName,
                    artistName: artistName,
                    albumName: albumName ?? "",
                    duration: duration,
                    instrumental: instrumental
                )
            }
        }

        struct TitleParsingExpected: Decodable {
            let base: String
            let searchTitle: String
            let versions: [String]
            let feats: [String]
        }

        struct TitleParsingCase: Decodable {
            let title: String
            let artists: [String]
            let expected: TitleParsingExpected
        }

        struct CandidateMatchingCase: Decodable {
            let name: String
            let signature: SignatureFixture
            let record: RecordFixture
            let expected: Bool
        }

        struct CandidateRankingCase: Decodable {
            let name: String
            let signature: SignatureFixture
            let records: [RecordFixture]
            let expectedId: Int64
        }

        struct MatchingSection: Decodable {
            let titleParsing: [TitleParsingCase]
            let candidateMatching: [CandidateMatchingCase]
            let candidateRanking: [CandidateRankingCase]
        }

        let parse: [ParseCase]
        let lyricsfile: [LyricsfileCase]
        let active: [ActiveCase]
        let lines: [String: LyricsLine]
        let matching: MatchingSection
    }

    private func loadFixture() throws -> Fixture {
        let url = try XCTUnwrap(
            Bundle(for: Self.self).url(forResource: "lyrics-contract", withExtension: "json", subdirectory: "fixtures")
        )
        return try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
    }

    private func assertLinesEqual(_ actual: [LyricsLine], _ expected: [LyricsLine], context: String) throws {
        XCTAssertEqual(actual.count, expected.count, context)
        for index in 0..<min(actual.count, expected.count) {
            let got = actual[index]
            let wanted = expected[index]
            XCTAssertEqual(got.time, wanted.time, accuracy: 0.00001, "\(context) [\(index)] time")
            XCTAssertEqual(got.text, wanted.text, "\(context) [\(index)] text")
            XCTAssertEqual(got.words.count, wanted.words.count, "\(context) [\(index)] words count")
            if !got.words.isEmpty {
                XCTAssertEqual(got.text, got.words.map(\.text).joined(), "\(context) [\(index)] words join")
            }
            for wordIndex in 0..<min(got.words.count, wanted.words.count) {
                let gw = got.words[wordIndex]
                let ww = wanted.words[wordIndex]
                XCTAssertEqual(gw.text, ww.text, "\(context) [\(index)].words[\(wordIndex)] text")
                XCTAssertEqual(gw.time, ww.time, accuracy: 0.00001, "\(context) [\(index)].words[\(wordIndex)] time")
                if let wantedEnd = ww.end {
                    XCTAssertEqual(try XCTUnwrap(gw.end), wantedEnd, accuracy: 0.00001, "\(context) [\(index)].words[\(wordIndex)] end")
                } else {
                    XCTAssertNil(gw.end, "\(context) [\(index)].words[\(wordIndex)] end")
                }
            }
            if let wantedLineEnd = wanted.end {
                XCTAssertEqual(try XCTUnwrap(got.end), wantedLineEnd, accuracy: 0.00001, "\(context) [\(index)] end")
            } else {
                XCTAssertNil(got.end, "\(context) [\(index)] end")
            }
        }
    }

    func testLrcParseMatchesCrossPlatformContract() throws {
        let contract = try loadFixture()
        XCTAssertFalse(contract.parse.isEmpty)
        for item in contract.parse {
            let actual = LrcParser.parse(item.lrc)
            try assertLinesEqual(actual, item.lines, context: item.name)
        }

        // JSON shape parity with Android/web: omit nil `end` and empty `words`.
        let withoutEnd = String(decoding: try JSONEncoder().encode(LyricsWord(time: 10.0, text: "Hola ")), as: UTF8.self)
        XCTAssertFalse(withoutEnd.contains("\"end\""))
        let withEnd = String(decoding: try JSONEncoder().encode(LyricsWord(time: 10.0, text: "Uno ", end: 10.5)), as: UTF8.self)
        XCTAssertTrue(withEnd.contains("\"end\":10.5"))
        let plainLineJson = String(decoding: try JSONEncoder().encode(LyricsLine(time: 10.0, text: "Hola")), as: UTF8.self)
        XCTAssertFalse(plainLineJson.contains("\"words\""))
        XCTAssertFalse(plainLineJson.contains("\"end\""))
    }

    func testLrcParseStripsAllStampMatchesFromLineText() throws {
        let interleaved = LrcParser.parse("[00:01]a[00:02]b")
        try assertLinesEqual(
            interleaved,
            [
                LyricsLine(time: 1.0, text: "ab"),
                LyricsLine(time: 2.0, text: "ab"),
            ],
            context: "interleaved stamps"
        )

        let withInvalidSeconds = LrcParser.parse("[00:01][00:99]hola")
        try assertLinesEqual(
            withInvalidSeconds,
            [
                LyricsLine(time: 1.0, text: "hola"),
            ],
            context: "invalid seconds stamp stripped from text"
        )
    }

    func testLyricsfileMatchesCrossPlatformContractAndRejectsUnsafeYaml() throws {
        XCTAssertEqual(LyricsResult.format, 4)
        let contract = try loadFixture()
        XCTAssertFalse(contract.lyricsfile.isEmpty)
        for item in contract.lyricsfile {
            let parsed = Lyricsfile.parse(item.yaml)
            if let expectedLines = item.lines {
                let result = try XCTUnwrap(parsed, item.name)
                try assertLinesEqual(result.lines, expectedLines, context: item.name)
            } else {
                XCTAssertNil(parsed, item.name)
            }
        }

        // Security and strict schema rejections matching server/PWA/Android unit tests.
        XCTAssertNil(Lyricsfile.parse("version: '1.0'\nmetadata:\n  title: Dup\n  title: Dup2\n  artist: A\nlines:\n- text: Hi\n  start_ms: 0\n"))
        XCTAssertNil(Lyricsfile.parse("version: '1.0'\nmetadata: &m\n  title: A\n  artist: B\nplain: *m\n"))
        XCTAssertNil(Lyricsfile.parse("version: '1.0'\nmetadata:\n  title: &s A\n  artist: *s\nplain: hi\n"))
        XCTAssertNil(Lyricsfile.parse("version: '1.0'\nmetadata:\n  title: !tag A\n  artist: B\nplain: hi\n"))
        XCTAssertNil(Lyricsfile.parse("version: '1.0'\nmetadata:\n  title: A\n  artist: B\n---\nother: 1\n"))
        XCTAssertNil(Lyricsfile.parse(String(repeating: "a", count: Lyricsfile.maxLength + 1)))

        let instrumental = try XCTUnwrap(Lyricsfile.parse("version: '1.0'\nmetadata:\n  title: Inst\n  artist: A\n  instrumental: true\n"))
        XCTAssertTrue(instrumental.instrumental)
        XCTAssertTrue(instrumental.lines.isEmpty)

        let plainBlock = try XCTUnwrap(Lyricsfile.parse("\u{FEFF}version: '1.0'\nmetadata:\n  title: Plain\n  artist: A\nplain: |\n  Línea 1\n  Línea 2\n"))
        XCTAssertFalse(plainBlock.instrumental)
        XCTAssertTrue(plainBlock.lines.isEmpty)
        XCTAssertEqual(plainBlock.plainText, "Línea 1\nLínea 2")
    }

    func testLyricsfileRejectsExcessiveNestingDepthAndFallsBackToLrc() throws {
        var deepMap = "version: '1.0'\nmetadata:\n  title: Deep\n  artist: A\nextra:\n"
        for level in 1...(Lyricsfile.maxDepth + 4) {
            deepMap += String(repeating: "  ", count: level) + "k\(level):\n"
        }
        deepMap += String(repeating: "  ", count: Lyricsfile.maxDepth + 5) + "leaf: ok\n"
        XCTAssertNil(Lyricsfile.parse(deepMap))

        var deepSeq = "version: '1.0'\nmetadata:\n  title: DeepSeq\n  artist: A\nextra:\n"
        for level in 1...(Lyricsfile.maxDepth + 4) {
            deepSeq += String(repeating: "  ", count: level) + "-\n"
        }
        deepSeq += String(repeating: "  ", count: Lyricsfile.maxDepth + 5) + "leaf\n"
        XCTAssertNil(Lyricsfile.parse(deepSeq))

        // When lyricsfile fails depth validation, parseLrcRecord falls back to synced LRC.
        let record = LrcRecord(
            id: 777,
            trackName: "Deep",
            artistName: "A",
            syncedLyrics: "[00:05.00]Fallback LRC",
            lyricsfile: deepMap
        )
        let evaluated = try XCTUnwrap(LyricsMatching.parseLrcRecord(record))
        XCTAssertEqual(evaluated.lines.count, 1)
        XCTAssertEqual(evaluated.lines[0].text, "Fallback LRC")
    }

    func testLyricsfileRejectsFlowCollectionsWhereScalarExpected() throws {
        let flowSeqText = """
        version: '1.0'
        metadata:
          title: Flow
          artist: A
        lines:
        - text: [Chorus, 1]
          start_ms: 1000
        """
        XCTAssertNil(Lyricsfile.parse(flowSeqText))

        let flowMapText = """
        version: '1.0'
        metadata:
          title: Flow
          artist: A
        lines:
        - text: {a: b}
          start_ms: 1000
        """
        XCTAssertNil(Lyricsfile.parse(flowMapText))

        let quotedBrackets = """
        version: '1.0'
        metadata:
          title: Quoted
          artist: A
        lines:
        - text: "[Chorus]"
          start_ms: 1000
          words: []
        """
        let parsed = try XCTUnwrap(Lyricsfile.parse(quotedBrackets))
        XCTAssertEqual(parsed.lines.count, 1)
        XCTAssertEqual(parsed.lines[0].text, "[Chorus]")
    }

    func testActiveWordAndLineMatchCrossPlatformContract() throws {
        let contract = try loadFixture()
        XCTAssertFalse(contract.active.isEmpty)
        for example in contract.active {
            let line = try XCTUnwrap(contract.lines[example.line], example.line)
            let actual = activeLyricsWord(line: line, nextLineTime: example.next, time: example.position)
            if let expected = example.expected {
                let got = try XCTUnwrap(actual, "\(example.line) @ \(example.position)")
                XCTAssertEqual(got.index, expected.index, "\(example.line) @ \(example.position) index")
                XCTAssertEqual(got.progress, expected.progress, accuracy: 0.00001, "\(example.line) @ \(example.position) progress")
            } else {
                XCTAssertNil(actual, "\(example.line) @ \(example.position)")
            }
        }

        let sampleLines = [
            LyricsLine(time: 10.0, text: "Uno"),
            LyricsLine(time: 15.0, text: "Dos"),
            LyricsLine(time: 15.0, text: "Dos coro"),
            LyricsLine(time: 20.0, text: "Tres"),
        ]
        XCTAssertNil(activeLyricsLine(lines: sampleLines, time: 9.99))
        XCTAssertEqual(activeLyricsLine(lines: sampleLines, time: 10.0), 0)
        XCTAssertEqual(activeLyricsLine(lines: sampleLines, time: 15.0), 2)
        XCTAssertEqual(activeLyricsTime(lines: sampleLines, time: 15.0), 15.0)
        XCTAssertEqual(activeLyricsLine(lines: sampleLines, time: 25.0), 3)
    }

    func testMatchingAndRankingMatchCrossPlatformContract() throws {
        let matching = try loadFixture().matching

        XCTAssertFalse(matching.titleParsing.isEmpty)
        for item in matching.titleParsing {
            let parsed = LyricsMatching.parseTitleMetadata(item.title, knownArtists: item.artists)
            XCTAssertEqual(parsed.base, item.expected.base, item.title)
            XCTAssertEqual(parsed.searchTitle, item.expected.searchTitle, item.title)
            XCTAssertEqual(parsed.versions, item.expected.versions, item.title)
            XCTAssertEqual(parsed.feats, item.expected.feats, item.title)
        }

        XCTAssertFalse(matching.candidateMatching.isEmpty)
        for item in matching.candidateMatching {
            let actual = LyricsMatching.matchesLyrics(item.record.toRecord(), signature: item.signature.signature)
            XCTAssertEqual(actual, item.expected, item.name)
        }

        XCTAssertFalse(matching.candidateRanking.isEmpty)
        for item in matching.candidateRanking {
            let sig = item.signature.signature
            var bestId: Int64 = -1
            var bestScore = -1
            for recFixture in item.records {
                let tier = try XCTUnwrap(recFixture.tier, item.name)
                let rec = recFixture.toRecord(instrumental: tier == 1)
                if !LyricsMatching.matchesLyrics(rec, signature: sig) { continue }
                let score = LyricsMatching.scoreLyricsCandidate(rec, signature: sig, tier: tier)
                if score > bestScore {
                    bestScore = score
                    bestId = rec.id
                }
            }
            XCTAssertEqual(bestId, item.expectedId, item.name)
        }
    }
}
