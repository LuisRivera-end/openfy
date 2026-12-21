import XCTest
@testable import Openfy

final class RecognitionTests: XCTestCase {
    func testSharedFingerprintAndRequest() throws {
        let input: [Int16] = (0..<48000).map { $0 % 4000 < 24 ? 12000 : 0 }
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "recognition-pulses", withExtension: "txt", subdirectory: "fixtures"))
        let expected = try String(contentsOf: fixture, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertEqual(try RecognitionClient.signature(input), expected)
        XCTAssertThrowsError(try RecognitionClient.signature([0]))
        let silence = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "recognition-silence", withExtension: "txt", subdirectory: "fixtures"))
        XCTAssertEqual(try RecognitionClient.signature(Array(repeating: 0, count: 32000)),
                       try String(contentsOf: silence, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines))
        let request = try RecognitionClient.request(input, installation: UUID(), timestamp: 123)
        XCTAssertEqual(request.url?.host, "amp.shazam.com")
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        XCTAssertEqual(Set(json.keys), ["timestamp", "signature", "timezone"])
        let signature = try XCTUnwrap(json["signature"] as? [String: Any])
        XCTAssertEqual(signature["samplems"] as? Int, 3000)
        XCTAssertEqual(signature["uri"] as? String, expected)
    }

    func testRedactedResponse() throws {
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "recognition-response", withExtension: "json", subdirectory: "fixtures"))
        let track = try XCTUnwrap(try RecognizedTrack.parse(Data(contentsOf: fixture)))
        XCTAssertEqual(track.title, "Horizonte")
        XCTAssertEqual(track.artist, "Luna del Sur")
        XCTAssertEqual(track.album, "Mar")
        XCTAssertEqual(track.isrc, "MXABC2600001")
        XCTAssertNil(try RecognizedTrack.parse(Data(#"{"matches":[]}"#.utf8)))
        XCTAssertThrowsError(try RecognizedTrack.parse(Data("{}".utf8)))
    }

    @MainActor func testFoundReviewMissingAndCancel() {
        let song = YouTubeSong(videoId: "id", title: "Horizonte", artists: ["Luna del Sur"])
        XCTAssertEqual(RecognitionModel.result(.init(status: .matched, song: song)), .identified(song))
        XCTAssertEqual(RecognitionModel.result(.init(status: .review, candidates: Array(repeating: song, count: 5))),
                       .review([song, song, song]))
        XCTAssertEqual(RecognitionModel.result(.init(status: .missing)), .missing)
        let model = RecognitionModel()
        model.state = .listening
        model.interrupt()
        XCTAssertEqual(model.state, .error("Se interrumpió el reconocimiento."))
        model.close()
    }
}
