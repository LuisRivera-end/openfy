import Foundation

/// A timed fragment (word or syllable) of a line; fragments concatenate to the line text, spaces included.
struct LyricsWord: Codable, Hashable, Sendable {
    let time: Double
    let text: String
    let end: Double?

    init(time: Double, text: String, end: Double? = nil) {
        self.time = time
        self.text = text
        self.end = end
    }
}

/// One timed lyrics line. `words` is non-empty only when the source provides real per-word timing.
struct LyricsLine: Codable, Hashable, Sendable {
    let time: Double
    let text: String
    let words: [LyricsWord]
    let end: Double?

    private enum CodingKeys: String, CodingKey {
        case time
        case text
        case words
        case end
    }

    init(time: Double, text: String, words: [LyricsWord] = [], end: Double? = nil) {
        self.time = time
        self.text = text
        self.words = words
        self.end = end
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        time = try container.decode(Double.self, forKey: .time)
        text = try container.decode(String.self, forKey: .text)
        words = try container.decodeIfPresent([LyricsWord].self, forKey: .words) ?? []
        end = try container.decodeIfPresent(Double.self, forKey: .end)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(time, forKey: .time)
        try container.encode(text, forKey: .text)
        if !words.isEmpty {
            try container.encode(words, forKey: .words)
        }
        try container.encodeIfPresent(end, forKey: .end)
    }
}

enum LyricsStatus: String, Codable, Hashable, Sendable {
    case synced
    case plain
    case instrumental
    case notFound = "not_found"
    case error
}

enum LyricsSource: String, Codable, Hashable, Sendable {
    case embedded
    case lrclib
    case youtube
    case none = ""
}

struct LyricsResult: Codable, Hashable, Sendable {
    /// Bumped when parsing or lookup changes so cached results are resolved again (4: reinforced LRCLIB search & matching).
    static let format = 4

    let status: LyricsStatus
    let source: LyricsSource
    let plainText: String
    let lines: [LyricsLine]
    let fetchedAt: Int64
    let expiresAt: Int64
    let format: Int

    init(
        status: LyricsStatus,
        source: LyricsSource = .none,
        plainText: String = "",
        lines: [LyricsLine] = [],
        fetchedAt: Int64 = 0,
        expiresAt: Int64 = 0,
        format: Int = LyricsResult.format
    ) {
        self.status = status
        self.source = source
        self.plainText = plainText
        self.lines = lines
        self.fetchedAt = fetchedAt
        self.expiresAt = expiresAt
        self.format = format
    }
}
