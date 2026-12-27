import Foundation

struct RecognizedTrack: Equatable, Sendable {
    let title: String
    let artist: String
    let album: String?
    let isrc: String?
    let durationMs: Int?

    var query: String { "\(title) \(artist)" }
}
