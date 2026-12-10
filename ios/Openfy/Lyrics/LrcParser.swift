import Foundation

/// Internal helpers for `NSRegularExpression` matching in Swift 5 mode without bare-slash regex literals.
enum LyricsRegex {
    static func make(_ pattern: String, options: NSRegularExpression.Options = []) -> NSRegularExpression {
        do {
            return try NSRegularExpression(pattern: pattern, options: options)
        } catch {
            preconditionFailure("Invalid regex pattern \(pattern): \(error)")
        }
    }

    static func matches(_ regex: NSRegularExpression, in string: String) -> [NSTextCheckingResult] {
        let range = NSRange(string.startIndex..<string.endIndex, in: string)
        return regex.matches(in: string, options: [], range: range)
    }

    static func firstMatch(_ regex: NSRegularExpression, in string: String) -> NSTextCheckingResult? {
        let range = NSRange(string.startIndex..<string.endIndex, in: string)
        return regex.firstMatch(in: string, options: [], range: range)
    }

    static func hasMatch(_ regex: NSRegularExpression, in string: String) -> Bool {
        firstMatch(regex, in: string) != nil
    }

    static func replacing(_ regex: NSRegularExpression, in string: String, with template: String) -> String {
        let range = NSRange(string.startIndex..<string.endIndex, in: string)
        return regex.stringByReplacingMatches(in: string, options: [], range: range, withTemplate: template)
    }

    static func group(_ index: Int, in match: NSTextCheckingResult, of string: String) -> String? {
        guard index < match.numberOfRanges else { return nil }
        let nsRange = match.range(at: index)
        guard nsRange.location != NSNotFound, let range = Range(nsRange, in: string) else { return nil }
        return String(string[range])
    }

    static func split(_ string: String, by regex: NSRegularExpression) -> [String] {
        let results = matches(regex, in: string)
        if results.isEmpty { return [string] }
        var parts: [String] = []
        var cursor = string.startIndex
        for result in results {
            guard let range = Range(result.range, in: string) else { continue }
            parts.append(String(string[cursor..<range.lowerBound]))
            cursor = range.upperBound
        }
        parts.append(String(string[cursor..<string.endIndex]))
        return parts
    }
}

/// Standard LRC plus enhanced (A2) inline `<mm:ss.xx>` per-word stamps.
enum LrcParser {
    private static let stampRegex = LyricsRegex.make(#"\[(\d+):(\d{2})(?:[.:](\d{1,3}))?\]"#)
    private static let wordStampRegex = LyricsRegex.make(#"<(\d+):(\d{2})(?:[.:](\d{1,3}))?>"#)
    private static let offsetRegex = LyricsRegex.make(#"\[offset:\s*([+-]?\d+)\s*\]"#, options: [.caseInsensitive])
    private static let spacesRegex = LyricsRegex.make(#"\s+"#)

    private static func trimLeadingWhitespace(_ value: String) -> String {
        String(value.drop(while: { $0.isWhitespace }))
    }

    private static func trimTrailingWhitespace(_ value: String) -> String {
        var end = value.endIndex
        while end > value.startIndex {
            let prev = value.index(before: end)
            if !value[prev].isWhitespace { break }
            end = prev
        }
        return String(value[..<end])
    }

    private static func seconds(from match: NSTextCheckingResult, in text: String, offset: Double) -> Double {
        let minutes = Double(LyricsRegex.group(1, in: match, of: text) ?? "") ?? 0
        let secs = Double(LyricsRegex.group(2, in: match, of: text) ?? "") ?? 0
        let fractionStr = LyricsRegex.group(3, in: match, of: text) ?? ""
        let fraction = fractionStr.isEmpty ? 0.0 : (Double("0." + fractionStr) ?? 0.0)
        return minutes * 60.0 + secs + fraction + offset
    }

    /// Builds a line from timed fragments. Whitespace-only fragments join the previous word, a trailing empty
    /// fragment becomes the explicit end, and outer whitespace is trimmed so the words concatenate to the text.
    static func wordLine(_ fragments: [LyricsWord], lineTime: Double? = nil, explicitEnd: Double? = nil) -> LyricsLine? {
        var words: [LyricsWord] = []
        var end: Double?

        for (index, fragment) in fragments.enumerated() {
            if fragment.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if index == fragments.count - 1 && fragment.text.isEmpty {
                    end = fragment.time
                } else if !words.isEmpty {
                    let previous = words.removeLast()
                    words.append(LyricsWord(time: previous.time, text: previous.text + fragment.text, end: previous.end))
                }
                continue
            }
            let time = max(0.0, fragment.time)
            let wordEnd: Double? = if let e = fragment.end, e.isFinite, e >= time { e } else { nil }
            words.append(LyricsWord(time: time, text: fragment.text, end: wordEnd))
        }

        if words.isEmpty { return nil }
        words[0] = LyricsWord(time: words[0].time, text: trimLeadingWhitespace(words[0].text), end: words[0].end)
        let lastIndex = words.count - 1
        words[lastIndex] = LyricsWord(time: words[lastIndex].time, text: trimTrailingWhitespace(words[lastIndex].text), end: words[lastIndex].end)

        let resolvedStart = max(0.0, lineTime ?? words[0].time)
        let text = words.map(\.text).joined()
        let rawEnd = explicitEnd ?? end
        let resolvedEnd: Double? = if let e = rawEnd, e.isFinite, e >= words[lastIndex].time { e } else { nil }
        return LyricsLine(time: resolvedStart, text: text, words: words, end: resolvedEnd)
    }

    static func validWords(_ line: LyricsLine, next: Double?, allowLineEndOverlap: Bool) -> LyricsLine {
        let words = line.words
        if words.isEmpty { return line }
        if words[0].time < line.time - 0.5 {
            return LyricsLine(time: line.time, text: line.text)
        }
        for i in 1..<words.count {
            if words[i].time < words[i - 1].time {
                return LyricsLine(time: line.time, text: line.text)
            }
        }
        let cleanedLineEnd: Double? = if let e = line.end, e >= words[words.count - 1].time { e } else { nil }
        let cleanedWords = words.map { word -> LyricsWord in
            if let wordEnd = word.end, wordEnd < word.time {
                return LyricsWord(time: word.time, text: word.text, end: nil)
            }
            return word
        }
        let valid: Bool
        if allowLineEndOverlap {
            let upper = cleanedLineEnd ?? next
            valid = upper == nil || cleanedWords[cleanedWords.count - 1].time <= upper! + 0.5
        } else {
            let last = cleanedLineEnd ?? cleanedWords[cleanedWords.count - 1].time
            valid = next == nil || last <= next! + 0.5
        }
        if valid {
            return LyricsLine(time: line.time, text: line.text, words: cleanedWords, end: cleanedLineEnd)
        }
        return LyricsLine(time: line.time, text: line.text)
    }

    /// Drops per-word timing that decreases or runs past its line boundary. Lines must be sorted.
    static func checkWordTiming(_ lines: [LyricsLine], allowLineEndOverlap: Bool = false) -> [LyricsLine] {
        lines.enumerated().map { index, line in
            if line.words.isEmpty {
                return line
            }
            let next = lines[(index + 1)...].first(where: { $0.time > line.time })?.time
            return validWords(line, next: next, allowLineEndOverlap: allowLineEndOverlap)
        }
    }

    private static func timedLine(time: Double, body: String, offset: Double) -> LyricsLine {
        let lineTime = max(0.0, time)
        let tags = LyricsRegex.matches(wordStampRegex, in: body).filter { match in
            (Int(LyricsRegex.group(2, in: match, of: body) ?? "") ?? 99) < 60
        }
        let clean: String
        if tags.isEmpty {
            clean = body.trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            let stripped = LyricsRegex.replacing(wordStampRegex, in: body, with: "")
            clean = LyricsRegex.replacing(spacesRegex, in: stripped, with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let fallback = LyricsLine(time: lineTime, text: clean)
        if tags.isEmpty { return fallback }

        var fragments: [LyricsWord] = []
        if let firstRange = Range(tags[0].range, in: body) {
            let lead = String(body[body.startIndex..<firstRange.lowerBound])
            if !lead.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                fragments.append(LyricsWord(time: lineTime, text: lead))
            }
        }
        for (index, tag) in tags.enumerated() {
            guard let tagRange = Range(tag.range, in: body) else { continue }
            let start = tagRange.upperBound
            let end: String.Index
            if index + 1 < tags.count, let nextRange = Range(tags[index + 1].range, in: body) {
                end = nextRange.lowerBound
            } else {
                end = body.endIndex
            }
            fragments.append(LyricsWord(time: seconds(from: tag, in: body, offset: offset), text: String(body[start..<end])))
        }

        if let timed = wordLine(fragments, lineTime: lineTime) {
            let collapsed = LyricsRegex.replacing(spacesRegex, in: timed.text, with: " ")
            if collapsed == clean {
                return timed
            }
        }
        return fallback
    }

    static func parse(_ input: String) -> [LyricsLine] {
        let offset: Double
        if let offsetMatch = LyricsRegex.firstMatch(offsetRegex, in: input),
           let rawOffset = LyricsRegex.group(1, in: offsetMatch, of: input),
           let ms = Double(rawOffset) {
            offset = ms / 1000.0
        } else {
            offset = 0.0
        }

        let cleanInput = input.hasPrefix("\u{FEFF}") ? String(input.dropFirst()) : input
        var parsed: [LyricsLine] = []

        for rawLine in cleanInput.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = String(rawLine)
            let stamps = LyricsRegex.matches(stampRegex, in: line).filter { match in
                (Int(LyricsRegex.group(2, in: match, of: line) ?? "") ?? 99) < 60
            }
            if stamps.isEmpty { continue }
            guard let lastStamp = stamps.last, let lastRange = Range(lastStamp.range, in: line) else { continue }
            let body = String(line[lastRange.upperBound..<line.endIndex])
            for match in stamps {
                let time = seconds(from: match, in: line, offset: offset)
                if time.isFinite {
                    parsed.append(timedLine(time: time, body: body, offset: offset))
                }
            }
        }

        parsed.sort { $0.time < $1.time }
        return checkWordTiming(parsed, allowLineEndOverlap: false)
    }
}
