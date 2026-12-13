import Foundation

struct LyricsSignature: Equatable, Hashable, Sendable {
    let title: String
    let artists: [String]
    let album: String?
    let duration: Double?

    init(title: String, artists: [String], album: String? = nil, duration: Double? = nil) {
        self.title = title
        self.artists = artists
        self.album = album
        self.duration = duration
    }
}

struct LrcRecord: Equatable, Hashable, Sendable {
    let id: Int64
    let trackName: String
    let artistName: String
    let albumName: String
    let duration: Double?
    let instrumental: Bool
    let hasWordSync: Bool?
    let plainLyrics: String?
    let syncedLyrics: String?
    let lyricsfile: String?

    init(
        id: Int64,
        trackName: String,
        artistName: String,
        albumName: String = "",
        duration: Double? = nil,
        instrumental: Bool = false,
        hasWordSync: Bool? = nil,
        plainLyrics: String? = nil,
        syncedLyrics: String? = nil,
        lyricsfile: String? = nil
    ) {
        self.id = id
        self.trackName = trackName
        self.artistName = artistName
        self.albumName = albumName
        self.duration = duration
        self.instrumental = instrumental
        self.hasWordSync = hasWordSync
        self.plainLyrics = plainLyrics
        self.syncedLyrics = syncedLyrics
        self.lyricsfile = lyricsfile
    }
}

struct ParsedTitleMetadata: Equatable, Hashable, Sendable {
    let base: String
    let searchTitle: String
    let versions: [String]
    let feats: [String]
}

struct EvaluatedLrcCandidate: Equatable, Hashable, Sendable {
    let record: LrcRecord
    let lines: [LyricsLine]
    let plainText: String
    let instrumental: Bool
    let tier: Int
    let score: Int
}

enum LyricsMatching {
    private static let enUSLocale = Locale(identifier: "en_US")
    private static let posixLocale = Locale(identifier: "en_US_POSIX")

    private static let punctuationAndSymbols = LyricsRegex.make(#"[\p{P}\p{S}]+"#)
    private static let multiSpaces = LyricsRegex.make(#"\s+"#)
    private static let artistTopicSuffix = LyricsRegex.make(#"\s+-\s+topic$"#, options: [.caseInsensitive])
    private static let artistSplitRegex = LyricsRegex.make(
        #"\s*(?:,|;|&|/|•|·|\||×|\s+(?:feat\.?|ft\.?|featuring|with)\s+)\s*"#,
        options: [.caseInsensitive]
    )
    static let primaryArtistFeatSuffix = LyricsRegex.make(
        #"\s+(?:feat\.?|ft\.?|featuring|with)\s+.+$"#,
        options: [.caseInsensitive]
    )
    static let artistStopwords: Set<String> = ["the", "el", "la", "los", "las"]
    static let placeholderAlbums: Set<String> = ["", "null", "unknown", "sin album", "youtube music"]

    private static let albumEditionRegex = LyricsRegex.make(
        #"\s*(?:\([^()]*\b(?:deluxe|expanded|special|anniversary|explicit|remaster(?:ed)?|edition|version|cd\s*\d+|disc\s*\d+|bonus\s+track)\b[^()]*\)|\[[^\[\]]*\b(?:deluxe|expanded|special|anniversary|explicit|remaster(?:ed)?|edition|version|cd\s*\d+|disc\s*\d+|bonus\s+track)\b[^\[\]]*\])\s*"#,
        options: [.caseInsensitive]
    )
    private static let benignDecoratorRegex = LyricsRegex.make(
        #"^(?:official(?:\s+(?:music\s+)?(?:video|audio|lyric(?:s)?(?:\s+video)?|visuali[sz]er|hd(?:\s+video)?|4k(?:\s+video)?|mv))?|lyric(?:s)?(?:\s+video)?|letra|con\s+letra|audio(?:\s+oficial)?|video(?:\s+oficial)?|music\s+video|visuali[sz]er|mv|hd|hq|4k|explicit(?:\s+version)?|album\s+version|single\s+version|original(?:\s+version)?|lp\s+version|topic|m4a(?:\s+\d+k)?|mp3|flac|\d+kbps|(?:\d{4}\s+)?remaster(?:ed)?(?:\s+(?:version|\d{4}))?|from\s+.+)$"#
    )
    private static let versionKeywordRegex = LyricsRegex.make(
        #"\b(?:live|en\s+vivo|ao\s+vivo|directo|concert|unplugged|remix|rework|reworked|mashup|bootleg|megamix|flip|vip|dub|acoustic|acustic[ao]|instrumental|karaoke|backing\s+track|off\s+vocal|cover|tribute|sped\s+up|speed\s+up|slowed|reverb|nightcore|8d|chopped|screwed|demo|sessions?|a\s+cappella|acapella|stripped|piano|orchestral|radio\s+edit|extended|club\s+mix|clean|censored|version|spanish|english|japanese|korean|french|italian|portuguese|spanglish)\b"#
    )
    private static let featLeadRegex = LyricsRegex.make(#"^(?:feat\.?|ft\.?|featuring|with|con)\b[:.\s]+(.+)$"#, options: [.caseInsensitive])
    private static let featOnlyRegex = LyricsRegex.make(#"^(?:feat|ft|featuring|with|con)$"#)
    private static let trailingParenRegex = LyricsRegex.make(#"^(.*?)\s*([(\[])([^()\[\]]+)([)\]])\s*$"#)
    private static let prefixArtistRegex = LyricsRegex.make(#"^(.+?)\s+[-–—|:]\s+(.+)$"#)
    private static let suffixDashRegex = LyricsRegex.make(#"^(.+?)\s+[-–—|]\s+(.+)$"#)
    private static let trailingFeatRegex = LyricsRegex.make(#"^(.+?)\s+(?:feat\.?|ft\.?|featuring)\s+(.+)$"#, options: [.caseInsensitive])

    private static let versionTokenMatchers: [(String, NSRegularExpression)] = [
        ("live", LyricsRegex.make(#"\b(?:live|en\s+vivo|ao\s+vivo|directo|concert|unplugged)\b"#)),
        ("acoustic", LyricsRegex.make(#"\b(?:acoustic|acustic[ao])\b"#)),
        ("remix", LyricsRegex.make(#"\b(?:remix|rework|reworked|mashup|bootleg|megamix|flip|vip|dub)\b"#)),
        ("instrumental", LyricsRegex.make(#"\b(?:instrumental|karaoke|backing\s+track|off\s+vocal)\b"#)),
        ("sped_up", LyricsRegex.make(#"\b(?:sped\s+up|speed\s+up|nightcore)\b"#)),
        ("slowed", LyricsRegex.make(#"\b(?:slowed|chopped|screwed)\b"#)),
        ("reverb", LyricsRegex.make(#"\breverb\b"#)),
        ("cover", LyricsRegex.make(#"\b(?:cover|tribute)\b"#)),
        ("demo", LyricsRegex.make(#"\bdemo\b"#)),
        ("session", LyricsRegex.make(#"\bsessions?\b"#)),
        ("acapella", LyricsRegex.make(#"\b(?:a\s+cappella|acapella)\b"#)),
        ("stripped", LyricsRegex.make(#"\bstripped\b"#)),
        ("piano", LyricsRegex.make(#"\bpiano\b"#)),
        ("orchestral", LyricsRegex.make(#"\borchestral\b"#)),
        ("extended", LyricsRegex.make(#"\b(?:extended|club\s+mix)\b"#)),
        ("radio_edit", LyricsRegex.make(#"\bradio\s+edit\b"#)),
        ("clean", LyricsRegex.make(#"\b(?:clean|censored)\b"#)),
        ("8d", LyricsRegex.make(#"\b8d\b"#)),
    ]
    private static let versionLangMatchers: [(String, NSRegularExpression)] = [
        "spanish", "english", "japanese", "korean", "french", "italian", "portuguese", "spanglish",
    ].map { lang in ("lang:\(lang)", LyricsRegex.make("\\b\(lang)\\b")) }
    private static let versionWordRegex = LyricsRegex.make(#"\bversion\b"#)

    static func normalizeLyricsName(_ value: String) -> String {
        let nfkc = value.precomposedStringWithCompatibilityMapping.lowercased(with: posixLocale)
        let noPunct = LyricsRegex.replacing(punctuationAndSymbols, in: nfkc, with: " ")
        return LyricsRegex.replacing(multiSpaces, in: noPunct, with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Folds Latin diacritics while keeping non-Latin scripts and normalizing punctuation into spaces.
    static func foldLyricsText(_ value: String) -> String {
        let decomposed = value.decomposedStringWithCanonicalMapping
        var strippedScalars = String.UnicodeScalarView()
        strippedScalars.reserveCapacity(decomposed.unicodeScalars.count)
        for scalar in decomposed.unicodeScalars {
            if scalar.value < 0x0300 || scalar.value > 0x036F {
                strippedScalars.append(scalar)
            }
        }
        let nfkc = String(strippedScalars).precomposedStringWithCompatibilityMapping.lowercased(with: enUSLocale)
        let noPunct = LyricsRegex.replacing(punctuationAndSymbols, in: nfkc, with: " ")
        return LyricsRegex.replacing(multiSpaces, in: noPunct, with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func stripArtistTopic(_ value: String) -> String {
        LyricsRegex.replacing(artistTopicSuffix, in: value, with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func splitArtistNames(_ value: String) -> [String] {
        let cleaned = stripArtistTopic(value)
        if cleaned.isEmpty { return [] }
        let parts = LyricsRegex.split(cleaned, by: artistSplitRegex)
            .map(stripArtistTopic)
            .filter { !$0.isEmpty }
        return parts.isEmpty ? [cleaned] : parts
    }

    private static func artistMatchTokens(_ artists: [String]) -> (full: Set<String>, parts: Set<String>) {
        var full = Set<String>()
        var parts = Set<String>()
        for raw in artists {
            let cleaned = stripArtistTopic(raw)
            let foldedFull = foldLyricsText(cleaned)
            if !foldedFull.isEmpty {
                full.insert(foldedFull)
                parts.insert(foldedFull)
            }
            for part in splitArtistNames(cleaned) {
                let foldedPart = foldLyricsText(part)
                if foldedPart.utf16.count >= 2 && !artistStopwords.contains(foldedPart) {
                    parts.insert(foldedPart)
                }
            }
        }
        return (full, parts)
    }

    private static func isArtistSegment(_ segment: String, knownTokens: (full: Set<String>, parts: Set<String>)) -> Bool {
        let folded = foldLyricsText(segment)
        if folded.isEmpty { return false }
        if knownTokens.full.contains(folded) || knownTokens.parts.contains(folded) { return true }
        let segParts = splitArtistNames(segment).map(foldLyricsText).filter { !$0.isEmpty }
        return !segParts.isEmpty && segParts.allSatisfy { knownTokens.full.contains($0) || knownTokens.parts.contains($0) }
    }

    private static func canonicalVersionTokens(_ segment: String) -> [String] {
        let folded = foldLyricsText(segment)
        if folded.isEmpty { return [] }
        var tokens = Set<String>()
        for (token, regex) in versionTokenMatchers {
            if LyricsRegex.hasMatch(regex, in: folded) {
                tokens.insert(token)
            }
        }
        for (token, regex) in versionLangMatchers {
            if LyricsRegex.hasMatch(regex, in: folded) {
                tokens.insert(token)
            }
        }
        if tokens.isEmpty {
            let stripped = LyricsRegex.replacing(
                multiSpaces,
                in: LyricsRegex.replacing(versionWordRegex, in: folded, with: ""),
                with: " "
            ).trimmingCharacters(in: .whitespacesAndNewlines)
            tokens.insert("version:\(stripped.isEmpty ? folded : stripped)")
        }
        return tokens.sorted()
    }

    private enum QualifierKind {
        case decorator
        case feat([String])
        case version([String])
        case keep
    }

    private static func classifyQualifier(_ segment: String) -> QualifierKind {
        let folded = foldLyricsText(segment)
        if folded.isEmpty { return .decorator }
        if LyricsRegex.hasMatch(benignDecoratorRegex, in: folded) { return .decorator }
        let trimmed = segment.trimmingCharacters(in: .whitespacesAndNewlines)
        if let featMatch = LyricsRegex.firstMatch(featLeadRegex, in: trimmed),
           let guestText = LyricsRegex.group(1, in: featMatch, of: trimmed) {
            let feats = splitArtistNames(guestText).map(foldLyricsText).filter { !$0.isEmpty }
            return feats.isEmpty ? .decorator : .feat(feats)
        }
        if LyricsRegex.hasMatch(featOnlyRegex, in: folded) { return .decorator }
        if LyricsRegex.hasMatch(versionKeywordRegex, in: folded) {
            return .version(canonicalVersionTokens(segment))
        }
        return .keep
    }

    static func parseTitleMetadata(_ rawTitle: String, knownArtists: [String] = []) -> ParsedTitleMetadata {
        var working = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if working.isEmpty {
            return ParsedTitleMetadata(base: "", searchTitle: "", versions: [], feats: [])
        }
        let knownTokens = artistMatchTokens(knownArtists)
        var versions = Set<String>()
        var feats = Set<String>()
        var preservedVersionSuffixes: [String] = []

        for _ in 0..<8 {
            if let paren = LyricsRegex.firstMatch(trailingParenRegex, in: working),
               let leftRaw = LyricsRegex.group(1, in: paren, of: working),
               !foldLyricsText(leftRaw).isEmpty,
               let openBracket = LyricsRegex.group(2, in: paren, of: working),
               let inner = LyricsRegex.group(3, in: paren, of: working),
               let closeBracket = LyricsRegex.group(4, in: paren, of: working) {
                let left = leftRaw.trimmingCharacters(in: .whitespacesAndNewlines)
                switch classifyQualifier(inner) {
                case .keep:
                    break
                case .decorator:
                    working = left
                    continue
                case let .feat(items):
                    feats.formUnion(items)
                    working = left
                    continue
                case let .version(items):
                    versions.formUnion(items)
                    preservedVersionSuffixes.insert("\(openBracket)\(inner.trimmingCharacters(in: .whitespacesAndNewlines))\(closeBracket)", at: 0)
                    working = left
                    continue
                }
            }

            if let prefix = LyricsRegex.firstMatch(prefixArtistRegex, in: working),
               let left = LyricsRegex.group(1, in: prefix, of: working),
               let right = LyricsRegex.group(2, in: prefix, of: working),
               !foldLyricsText(right).isEmpty,
               isArtistSegment(left, knownTokens: knownTokens) {
                working = right.trimmingCharacters(in: .whitespacesAndNewlines)
                continue
            }

            if let suffix = LyricsRegex.firstMatch(suffixDashRegex, in: working),
               let leftRaw = LyricsRegex.group(1, in: suffix, of: working),
               !foldLyricsText(leftRaw).isEmpty,
               let rightRaw = LyricsRegex.group(2, in: suffix, of: working) {
                let left = leftRaw.trimmingCharacters(in: .whitespacesAndNewlines)
                let right = rightRaw.trimmingCharacters(in: .whitespacesAndNewlines)
                if isArtistSegment(right, knownTokens: knownTokens) {
                    working = left
                    continue
                }
                switch classifyQualifier(right) {
                case .keep:
                    break
                case .decorator:
                    working = left
                    continue
                case let .feat(items):
                    feats.formUnion(items)
                    working = left
                    continue
                case let .version(items):
                    versions.formUnion(items)
                    preservedVersionSuffixes.insert("(\(right))", at: 0)
                    working = left
                    continue
                }
            }

            if let trailingFeat = LyricsRegex.firstMatch(trailingFeatRegex, in: working),
               let leftRaw = LyricsRegex.group(1, in: trailingFeat, of: working),
               !foldLyricsText(leftRaw).isEmpty,
               let rightRaw = LyricsRegex.group(2, in: trailingFeat, of: working) {
                let parsedFeats = splitArtistNames(rightRaw).map(foldLyricsText).filter { !$0.isEmpty }
                feats.formUnion(parsedFeats)
                working = leftRaw.trimmingCharacters(in: .whitespacesAndNewlines)
                continue
            }

            break
        }

        let base = foldLyricsText(working)
        if base.isEmpty {
            return ParsedTitleMetadata(
                base: foldLyricsText(rawTitle),
                searchTitle: rawTitle.trimmingCharacters(in: .whitespacesAndNewlines),
                versions: [],
                feats: []
            )
        }
        let searchTitle = preservedVersionSuffixes.isEmpty
            ? working
            : "\(working) \(preservedVersionSuffixes.joined(separator: " "))"
        return ParsedTitleMetadata(
            base: base,
            searchTitle: searchTitle,
            versions: versions.sorted(),
            feats: feats.sorted()
        )
    }

    private struct ArtistMatch {
        let matched: Bool
        let fullExact: Bool
        let overlapCount: Int
    }

    private static func matchArtists(_ recordArtistName: String, signatureArtists: [String]) -> ArtistMatch {
        let sig = artistMatchTokens(signatureArtists)
        let rec = artistMatchTokens([recordArtistName])
        let sigJoined = foldLyricsText(signatureArtists.map(stripArtistTopic).joined(separator: " "))
        let recSingle = foldLyricsText(stripArtistTopic(recordArtistName))
        let fullExact = !recSingle.isEmpty && (recSingle == sigJoined || sig.full.contains(recSingle))
        var overlapCount = 0
        for part in sig.parts where rec.parts.contains(part) {
            overlapCount += 1
        }
        if !fullExact && overlapCount == 0 {
            return ArtistMatch(matched: false, fullExact: false, overlapCount: 0)
        }
        return ArtistMatch(matched: true, fullExact: fullExact, overlapCount: max(overlapCount, fullExact ? 1 : 0))
    }

    private static func cleanAlbumName(_ value: String) -> String {
        foldLyricsText(LyricsRegex.replacing(albumEditionRegex, in: value, with: " "))
    }

    static func scoreAlbumMatch(_ recordAlbum: String, signatureAlbum: String?) -> Int {
        let recFolded = foldLyricsText(recordAlbum)
        let sigFolded = foldLyricsText(signatureAlbum ?? "")
        if sigFolded.isEmpty || placeholderAlbums.contains(sigFolded) {
            return (!recFolded.isEmpty && !placeholderAlbums.contains(recFolded)) ? 20 : 0
        }
        if recFolded.isEmpty || placeholderAlbums.contains(recFolded) { return 0 }
        if recFolded == sigFolded { return 200 }
        let recClean = cleanAlbumName(recordAlbum)
        let sigClean = cleanAlbumName(signatureAlbum ?? "")
        if !recClean.isEmpty && !sigClean.isEmpty && recClean == sigClean { return 160 }
        if recClean.utf16.count >= 4 && sigClean.utf16.count >= 4 && (recClean.contains(sigClean) || sigClean.contains(recClean)) {
            return 80
        }
        return 20
    }

    static func matchesLyrics(_ record: LrcRecord, signature: LyricsSignature) -> Bool {
        if let sigDuration = signature.duration {
            guard let recDuration = record.duration, abs(recDuration - sigDuration) <= 2.0 else {
                return false
            }
        }
        if !matchArtists(record.artistName, signatureArtists: signature.artists).matched {
            return false
        }
        let knownArtists = signature.artists + [record.artistName]
        let recTitle = parseTitleMetadata(record.trackName, knownArtists: knownArtists)
        let sigTitle = parseTitleMetadata(signature.title, knownArtists: knownArtists)
        if recTitle.base.isEmpty || sigTitle.base.isEmpty { return false }
        if recTitle.base != sigTitle.base { return false }
        if recTitle.versions != sigTitle.versions { return false }
        if !recTitle.feats.isEmpty && !sigTitle.feats.isEmpty {
            let sigFeatSet = Set(sigTitle.feats)
            if !recTitle.feats.contains(where: { sigFeatSet.contains($0) }) {
                return false
            }
        }
        return true
    }

    static func scoreLyricsCandidate(_ record: LrcRecord, signature: LyricsSignature, tier: Int) -> Int {
        var score = tier * 1000
        if foldLyricsText(record.trackName) == foldLyricsText(signature.title) {
            score += 300
            if normalizeLyricsName(record.trackName) == normalizeLyricsName(signature.title) {
                score += 20
            }
        } else {
            score += 150
        }

        let artistMatch = matchArtists(record.artistName, signatureArtists: signature.artists)
        score += artistMatch.fullExact ? 250 : 120 + min(60, artistMatch.overlapCount * 30)

        let knownArtists = signature.artists + [record.artistName]
        let recTitle = parseTitleMetadata(record.trackName, knownArtists: knownArtists)
        let sigTitle = parseTitleMetadata(signature.title, knownArtists: knownArtists)
        if !recTitle.feats.isEmpty && !sigTitle.feats.isEmpty {
            let sigFeatSet = Set(sigTitle.feats)
            if recTitle.feats.contains(where: { sigFeatSet.contains($0) }) {
                score += 30
            }
        }

        score += scoreAlbumMatch(record.albumName, signatureAlbum: signature.album)

        if let sigDuration = signature.duration, let recDuration = record.duration {
            score += max(0, 100 - Int((abs(recDuration - sigDuration) * 40.0).rounded()))
        } else if record.duration != nil {
            score += 20
        }
        return score
    }

    static func parseLrcRecord(_ record: LrcRecord) -> EvaluatedLrcCandidate? {
        if record.instrumental {
            return EvaluatedLrcCandidate(record: record, lines: [], plainText: "", instrumental: true, tier: 1, score: 0)
        }
        let syncedIsBlank = record.syncedLyrics?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true
        let parsedYaml: ParsedLyricsfile?
        if let lyricsfile = record.lyricsfile,
           !lyricsfile.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           (record.hasWordSync != false || syncedIsBlank) {
            parsedYaml = Lyricsfile.parse(lyricsfile)
        } else {
            parsedYaml = nil
        }

        let yamlLines = (parsedYaml?.lines.contains(where: { !$0.text.isEmpty }) == true) ? (parsedYaml?.lines ?? []) : []
        let yamlHasWords = yamlLines.contains { !$0.words.isEmpty }

        let lrcLinesAll: [LyricsLine]
        if !yamlHasWords, let synced = record.syncedLyrics, !synced.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lrcLinesAll = LrcParser.parse(synced)
        } else {
            lrcLinesAll = []
        }
        let lrcLines = lrcLinesAll.contains(where: { !$0.text.isEmpty }) ? lrcLinesAll : []
        let lrcHasWords = lrcLines.contains { !$0.words.isEmpty }

        let chosenLines: [LyricsLine]
        if yamlHasWords {
            chosenLines = yamlLines
        } else if lrcHasWords {
            chosenLines = lrcLines
        } else if !lrcLines.isEmpty {
            chosenLines = lrcLines
        } else {
            chosenLines = yamlLines
        }

        let trimmedPlain = record.plainLyrics?.trimmingCharacters(in: .whitespacesAndNewlines)
        let plainText: String
        if let trimmedPlain, !trimmedPlain.isEmpty {
            plainText = trimmedPlain
        } else if let yamlPlain = parsedYaml?.plainText, !yamlPlain.isEmpty {
            plainText = yamlPlain
        } else {
            plainText = chosenLines.map(\.text).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let yamlInstrumental = parsedYaml?.instrumental == true && chosenLines.isEmpty && plainText.isEmpty
        if !yamlInstrumental && plainText.isEmpty && chosenLines.isEmpty {
            return nil
        }
        let tier: Int
        if yamlInstrumental {
            tier = 1
        } else if yamlHasWords || lrcHasWords {
            tier = 4
        } else if !chosenLines.isEmpty {
            tier = 3
        } else {
            tier = 2
        }
        return EvaluatedLrcCandidate(
            record: record,
            lines: yamlInstrumental ? [] : chosenLines,
            plainText: yamlInstrumental ? "" : plainText,
            instrumental: yamlInstrumental,
            tier: tier,
            score: 0
        )
    }

    static func selectBestLrcCandidate(_ records: [LrcRecord], signature: LyricsSignature) -> EvaluatedLrcCandidate? {
        var best: EvaluatedLrcCandidate?
        for record in records {
            if !matchesLyrics(record, signature: signature) { continue }
            guard let parsed = parseLrcRecord(record) else { continue }
            let score = scoreLyricsCandidate(record, signature: signature, tier: parsed.tier)
            if best == nil || score > best!.score {
                best = EvaluatedLrcCandidate(
                    record: parsed.record,
                    lines: parsed.lines,
                    plainText: parsed.plainText,
                    instrumental: parsed.instrumental,
                    tier: parsed.tier,
                    score: score
                )
            }
        }
        return best
    }
}
