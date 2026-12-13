import Foundation

struct ParsedLyricsfile: Equatable, Hashable, Sendable {
    let lines: [LyricsLine]
    let plainText: String
    let instrumental: Bool
    let format: Int

    init(lines: [LyricsLine], plainText: String, instrumental: Bool, format: Int = LyricsResult.format) {
        self.lines = lines
        self.plainText = plainText
        self.instrumental = instrumental
        self.format = format
    }
}

/// Strict minimal reader for Lyricsfile 1.0 YAML documents without external dependencies.
/// Rejects duplicate keys, YAML anchors/aliases, custom tags, multi-document streams, and unknown versions.
enum Lyricsfile {
    static let maxLength = 1_000_000
    static let maxDepth = 32

    private static let whitespaceRun = LyricsRegex.make(#"\s+"#)

    private enum YamlError: Error {
        case invalid
    }

    private enum YamlValue {
        case map([String: YamlValue])
        case seq([YamlValue])
        case string(String)
        case number(Double)
        case bool(Bool)
        case null

        var mapValue: [String: YamlValue]? {
            if case let .map(value) = self { return value }
            return nil
        }

        var seqValue: [YamlValue]? {
            if case let .seq(value) = self { return value }
            return nil
        }

        var stringValue: String? {
            if case let .string(value) = self { return value }
            return nil
        }

        var boolValue: Bool? {
            if case let .bool(value) = self { return value }
            return nil
        }

        var validMs: Double? {
            if case let .number(value) = self, value.isFinite, value >= 0.0 {
                return value
            }
            return nil
        }
    }

    private struct Parser {
        let lines: [String]
        var index: Int = 0

        mutating func parseDocument() throws -> YamlValue {
            skipIgnorable()
            if index < lines.count, isDocumentStart(lines[index]) {
                index += 1
                skipIgnorable()
            }
            guard index < lines.count else { throw YamlError.invalid }
            let rootIndent = try leadingSpaces(of: lines[index])
            let trimmed = String(lines[index].dropFirst(rootIndent))
            if isSequenceItem(trimmed) { throw YamlError.invalid }
            let root = try parseMapping(indent: rootIndent, firstLine: nil, depth: 1)
            skipIgnorable()
            if index < lines.count, isDocumentEnd(lines[index]) {
                index += 1
                skipIgnorable()
            }
            // Reject multi-document streams or trailing unexpected content.
            if index < lines.count { throw YamlError.invalid }
            return root
        }

        private func isBlankOrComment(_ line: String) -> Bool {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            return trimmed.isEmpty || trimmed.hasPrefix("#")
        }

        private func isDocumentStart(_ line: String) -> Bool {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            return trimmed == "---" || trimmed.hasPrefix("--- ") || trimmed.hasPrefix("---\t")
        }

        private func isDocumentEnd(_ line: String) -> Bool {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            return trimmed == "..." || trimmed.hasPrefix("... ") || trimmed.hasPrefix("...\t")
        }

        private func isSequenceItem(_ trimmed: String) -> Bool {
            trimmed == "-" || trimmed.hasPrefix("- ") || trimmed.hasPrefix("-\t")
        }

        private func leadingSpaces(of line: String) throws -> Int {
            var count = 0
            for ch in line {
                if ch == " " {
                    count += 1
                } else if ch == "\t" {
                    throw YamlError.invalid
                } else {
                    break
                }
            }
            return count
        }

        private mutating func skipIgnorable() {
            while index < lines.count && isBlankOrComment(lines[index]) {
                index += 1
            }
        }

        private mutating func parseMapping(indent: Int, firstLine: (content: String, contentIndent: Int)?, depth: Int) throws -> YamlValue {
            guard depth <= Lyricsfile.maxDepth else { throw YamlError.invalid }
            var dict: [String: YamlValue] = [:]

            if let first = firstLine {
                let (key, value) = try parseMappingEntry(content: first.content, entryIndent: first.contentIndent, depth: depth)
                dict[key] = value
            }

            while true {
                skipIgnorable()
                guard index < lines.count else { break }
                let raw = lines[index]
                if isDocumentStart(raw) || isDocumentEnd(raw) { break }
                let lineIndent = try leadingSpaces(of: raw)
                if lineIndent < indent { break }
                if lineIndent > indent { throw YamlError.invalid }
                let trimmed = String(raw.dropFirst(lineIndent))
                if isSequenceItem(trimmed) { break }
                index += 1
                let (key, value) = try parseMappingEntry(content: trimmed, entryIndent: indent, depth: depth)
                if dict[key] != nil { throw YamlError.invalid }
                dict[key] = value
            }

            return .map(dict)
        }

        private mutating func parseMappingEntry(content: String, entryIndent: Int, depth: Int) throws -> (String, YamlValue) {
            guard let colonIndex = findMappingColon(in: content) else {
                throw YamlError.invalid
            }
            let rawKey = String(content[content.startIndex..<colonIndex]).trimmingCharacters(in: .whitespaces)
            let key = try parseKey(rawKey)
            let afterColonStart = content.index(after: colonIndex)
            let rawRest = String(content[afterColonStart..<content.endIndex]).trimmingCharacters(in: .whitespaces)

            if rawRest.isEmpty || rawRest.hasPrefix("#") {
                let value = try parseBlockValue(parentIndent: entryIndent, depth: depth + 1)
                return (key, value)
            }
            if isBlockScalarHeader(rawRest) {
                let value = try parseBlockScalar(header: rawRest, parentIndent: entryIndent)
                return (key, .string(value))
            }
            let value = try parseInlineValue(rawRest)
            return (key, value)
        }

        private mutating func parseBlockValue(parentIndent: Int, depth: Int) throws -> YamlValue {
            guard depth <= Lyricsfile.maxDepth else { throw YamlError.invalid }
            skipIgnorable()
            guard index < lines.count else { return .null }
            let raw = lines[index]
            if isDocumentStart(raw) || isDocumentEnd(raw) { return .null }
            let nextIndent = try leadingSpaces(of: raw)
            if nextIndent < parentIndent { return .null }
            let trimmed = String(raw.dropFirst(nextIndent))
            if nextIndent == parentIndent {
                if isSequenceItem(trimmed) {
                    return try parseSequence(indent: nextIndent, depth: depth)
                }
                return .null
            }
            if isSequenceItem(trimmed) {
                return try parseSequence(indent: nextIndent, depth: depth)
            }
            return try parseMapping(indent: nextIndent, firstLine: nil, depth: depth)
        }

        private mutating func parseSequence(indent: Int, depth: Int) throws -> YamlValue {
            guard depth <= Lyricsfile.maxDepth else { throw YamlError.invalid }
            var items: [YamlValue] = []

            while true {
                skipIgnorable()
                guard index < lines.count else { break }
                let raw = lines[index]
                if isDocumentStart(raw) || isDocumentEnd(raw) { break }
                let lineIndent = try leadingSpaces(of: raw)
                if lineIndent < indent { break }
                if lineIndent > indent { throw YamlError.invalid }
                let trimmed = String(raw.dropFirst(lineIndent))
                guard isSequenceItem(trimmed) else { break }
                index += 1

                let afterDash = String(trimmed.dropFirst(1))
                var extraSpaces = 0
                for ch in afterDash {
                    if ch == " " {
                        extraSpaces += 1
                    } else if ch == "\t" {
                        throw YamlError.invalid
                    } else {
                        break
                    }
                }
                let content = String(afterDash.dropFirst(extraSpaces))
                let itemIndent = indent + 1 + extraSpaces

                if content.isEmpty || content.hasPrefix("#") {
                    items.append(try parseBlockValue(parentIndent: indent, depth: depth + 1))
                } else if isBlockScalarHeader(content) {
                    let text = try parseBlockScalar(header: content, parentIndent: indent)
                    items.append(.string(text))
                } else if findMappingColon(in: content) != nil {
                    items.append(try parseMapping(indent: itemIndent, firstLine: (content, itemIndent), depth: depth + 1))
                } else {
                    items.append(try parseInlineValue(content))
                }
            }

            return .seq(items)
        }

        private func isBlockScalarHeader(_ text: String) -> Bool {
            guard let first = text.first, first == "|" || first == ">" else { return false }
            let rest = text.dropFirst()
            var idx = rest.startIndex
            while idx < rest.endIndex {
                let ch = rest[idx]
                if ch == "-" || ch == "+" || (ch >= "1" && ch <= "9") {
                    idx = rest.index(after: idx)
                    continue
                }
                if ch == " " || ch == "\t" {
                    let trailing = rest[idx...].trimmingCharacters(in: .whitespaces)
                    return trailing.isEmpty || trailing.hasPrefix("#")
                }
                return false
            }
            return true
        }

        private mutating func parseBlockScalar(header: String, parentIndent: Int) throws -> String {
            let folded = header.first == ">"
            var chomp: Character = " "
            var explicitIndent: Int?
            for ch in header.dropFirst() {
                if ch == " " || ch == "\t" || ch == "#" { break }
                if ch == "-" || ch == "+" {
                    chomp = ch
                } else if let digit = ch.wholeNumberValue, digit >= 1 && digit <= 9 {
                    explicitIndent = digit
                }
            }

            var collected: [(indent: Int, text: String, isEmpty: Bool)] = []
            var blockIndent: Int? = explicitIndent.map { parentIndent + $0 }

            while index < lines.count {
                let raw = lines[index]
                let spaces = countLeadingSpaces(raw)
                let rest = String(raw.dropFirst(spaces))
                if rest.isEmpty {
                    collected.append((spaces, "", true))
                    index += 1
                    continue
                }
                if isDocumentStart(raw) || isDocumentEnd(raw) {
                    if spaces == 0 { break }
                }
                if let target = blockIndent {
                    if spaces < target { break }
                    collected.append((spaces, String(raw.dropFirst(target)), false))
                    index += 1
                } else {
                    if spaces <= parentIndent { break }
                    blockIndent = spaces
                    collected.append((spaces, rest, false))
                    index += 1
                }
            }

            var trailingEmptyCount = 0
            while let last = collected.last, last.isEmpty {
                collected.removeLast()
                trailingEmptyCount += 1
            }

            var output: String
            if !folded {
                output = collected.map(\.text).joined(separator: "\n")
            } else {
                var result = ""
                for (idx, item) in collected.enumerated() {
                    if idx > 0 {
                        if item.isEmpty || collected[idx - 1].isEmpty {
                            result += "\n"
                        } else {
                            result += " "
                        }
                    }
                    result += item.text
                }
                output = result
            }

            if !collected.isEmpty {
                if chomp == "+" {
                    output += String(repeating: "\n", count: 1 + trailingEmptyCount)
                } else if chomp != "-" {
                    output += "\n"
                }
            } else if chomp == "+" && trailingEmptyCount > 0 {
                output = String(repeating: "\n", count: trailingEmptyCount)
            }
            return output
        }

        private func countLeadingSpaces(_ line: String) -> Int {
            var count = 0
            for ch in line {
                if ch == " " { count += 1 } else { break }
            }
            return count
        }

        private func findMappingColon(in line: String) -> String.Index? {
            var inSingle = false
            var inDouble = false
            var escaped = false
            var idx = line.startIndex
            while idx < line.endIndex {
                let ch = line[idx]
                if inDouble {
                    if escaped {
                        escaped = false
                    } else if ch == "\\" {
                        escaped = true
                    } else if ch == "\"" {
                        inDouble = false
                    }
                } else if inSingle {
                    if ch == "'" {
                        let next = line.index(after: idx)
                        if next < line.endIndex && line[next] == "'" {
                            idx = next
                        } else {
                            inSingle = false
                        }
                    }
                } else {
                    if ch == "\"" {
                        inDouble = true
                    } else if ch == "'" {
                        inSingle = true
                    } else if ch == "#" && (idx == line.startIndex || line[line.index(before: idx)] == " ") {
                        return nil
                    } else if ch == ":" {
                        let next = line.index(after: idx)
                        if next == line.endIndex || line[next] == " " || line[next] == "\t" {
                            return idx
                        }
                    }
                }
                idx = line.index(after: idx)
            }
            return nil
        }

        private func parseKey(_ raw: String) throws -> String {
            guard !raw.isEmpty else { throw YamlError.invalid }
            if raw.hasPrefix("&") || raw.hasPrefix("*") || raw.hasPrefix("!") || raw.hasPrefix("[") || raw.hasPrefix("{") {
                throw YamlError.invalid
            }
            if raw.hasPrefix("'") {
                return try parseSingleQuoted(raw)
            }
            if raw.hasPrefix("\"") {
                return try parseDoubleQuoted(raw)
            }
            return raw
        }

        private func parseInlineValue(_ raw: String) throws -> YamlValue {
            guard !raw.isEmpty else { return .null }
            if raw.hasPrefix("&") || raw.hasPrefix("*") || raw.hasPrefix("!") {
                throw YamlError.invalid
            }
            if raw.hasPrefix("'") {
                return .string(try parseSingleQuoted(raw))
            }
            if raw.hasPrefix("\"") {
                return .string(try parseDoubleQuoted(raw))
            }

            let cleaned = stripInlineComment(raw).trimmingCharacters(in: .whitespaces)
            if cleaned.isEmpty { return .null }
            if cleaned == "[]" { return .seq([]) }
            if cleaned == "{}" { return .map([:]) }
            if cleaned.hasPrefix("[") || cleaned.hasPrefix("{") {
                throw YamlError.invalid
            }
            if cleaned == "null" || cleaned == "Null" || cleaned == "NULL" || cleaned == "~" {
                return .null
            }
            if cleaned == "true" || cleaned == "True" || cleaned == "TRUE" {
                return .bool(true)
            }
            if cleaned == "false" || cleaned == "False" || cleaned == "FALSE" {
                return .bool(false)
            }
            if isYamlNumber(cleaned), let number = Double(cleaned), number.isFinite {
                return .number(number)
            }
            return .string(cleaned)
        }

        private func stripInlineComment(_ raw: String) -> String {
            var idx = raw.startIndex
            while idx < raw.endIndex {
                if raw[idx] == "#", idx > raw.startIndex, raw[raw.index(before: idx)].isWhitespace {
                    return String(raw[..<idx])
                }
                idx = raw.index(after: idx)
            }
            return raw
        }

        private func isYamlNumber(_ value: String) -> Bool {
            var idx = value.startIndex
            if idx < value.endIndex && (value[idx] == "+" || value[idx] == "-") {
                idx = value.index(after: idx)
            }
            guard idx < value.endIndex else { return false }
            var sawDigit = false
            var sawDot = false
            var sawExp = false
            while idx < value.endIndex {
                let ch = value[idx]
                if ch >= "0" && ch <= "9" {
                    sawDigit = true
                } else if ch == "." && !sawDot && !sawExp {
                    sawDot = true
                } else if (ch == "e" || ch == "E") && sawDigit && !sawExp {
                    sawExp = true
                    sawDigit = false
                    let next = value.index(after: idx)
                    if next < value.endIndex && (value[next] == "+" || value[next] == "-") {
                        idx = next
                    }
                } else {
                    return false
                }
                idx = value.index(after: idx)
            }
            return sawDigit
        }

        private func parseSingleQuoted(_ raw: String) throws -> String {
            var result = ""
            var idx = raw.index(after: raw.startIndex)
            while idx < raw.endIndex {
                let ch = raw[idx]
                if ch == "'" {
                    let next = raw.index(after: idx)
                    if next < raw.endIndex && raw[next] == "'" {
                        result.append("'")
                        idx = raw.index(after: next)
                        continue
                    }
                    let trailing = String(raw[next..<raw.endIndex]).trimmingCharacters(in: .whitespaces)
                    if !trailing.isEmpty && !trailing.hasPrefix("#") {
                        throw YamlError.invalid
                    }
                    return result
                }
                result.append(ch)
                idx = raw.index(after: idx)
            }
            throw YamlError.invalid
        }

        private func parseDoubleQuoted(_ raw: String) throws -> String {
            var result = ""
            var idx = raw.index(after: raw.startIndex)
            while idx < raw.endIndex {
                let ch = raw[idx]
                if ch == "\"" {
                    let next = raw.index(after: idx)
                    let trailing = String(raw[next..<raw.endIndex]).trimmingCharacters(in: .whitespaces)
                    if !trailing.isEmpty && !trailing.hasPrefix("#") {
                        throw YamlError.invalid
                    }
                    return result
                }
                if ch == "\\" {
                    idx = raw.index(after: idx)
                    guard idx < raw.endIndex else { throw YamlError.invalid }
                    let esc = raw[idx]
                    switch esc {
                    case "\"": result.append("\"")
                    case "\\": result.append("\\")
                    case "/": result.append("/")
                    case "n": result.append("\n")
                    case "r": result.append("\r")
                    case "t": result.append("\t")
                    case "0": result.append("\u{0000}")
                    case "b": result.append("\u{0008}")
                    case "f": result.append("\u{000C}")
                    case "x":
                        let (scalar, nextIdx) = try parseHexScalar(in: raw, after: idx, count: 2)
                        result.append(Character(scalar))
                        idx = nextIdx
                        continue
                    case "u":
                        let (scalar, nextIdx) = try parseHexScalar(in: raw, after: idx, count: 4)
                        result.append(Character(scalar))
                        idx = nextIdx
                        continue
                    case "U":
                        let (scalar, nextIdx) = try parseHexScalar(in: raw, after: idx, count: 8)
                        result.append(Character(scalar))
                        idx = nextIdx
                        continue
                    default:
                        throw YamlError.invalid
                    }
                    idx = raw.index(after: idx)
                    continue
                }
                result.append(ch)
                idx = raw.index(after: idx)
            }
            throw YamlError.invalid
        }

        private func parseHexScalar(in raw: String, after idx: String.Index, count: Int) throws -> (UnicodeScalar, String.Index) {
            let start = raw.index(after: idx)
            guard let end = raw.index(start, offsetBy: count, limitedBy: raw.endIndex),
                  let code = UInt32(raw[start..<end], radix: 16),
                  let scalar = UnicodeScalar(code)
            else {
                throw YamlError.invalid
            }
            return (scalar, end)
        }
    }

    static func parse(_ input: String) -> ParsedLyricsfile? {
        let raw = input.hasPrefix("\u{FEFF}") ? String(input.dropFirst()) : input
        if raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || raw.utf16.count > maxLength {
            return nil
        }

        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let lineArray = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var parser = Parser(lines: lineArray)
        guard let root = try? parser.parseDocument(), let rootMap = root.mapValue else {
            return nil
        }

        guard rootMap["version"]?.stringValue == "1.0" else { return nil }
        guard let metadata = rootMap["metadata"]?.mapValue else { return nil }

        if let instrumentalValue = metadata["instrumental"] {
            if case .bool(true) = instrumentalValue {
                return ParsedLyricsfile(lines: [], plainText: "", instrumental: true)
            }
            if case .bool(false) = instrumentalValue {
                // Valid non-instrumental
            } else if case .null = instrumentalValue {
                // Allowed null/absent
            } else {
                return nil
            }
        }

        var parsedLines: [LyricsLine] = []
        if let rawLinesValue = rootMap["lines"] {
            guard let rawLines = rawLinesValue.seqValue else { return nil }
            for entry in rawLines {
                guard let map = entry.mapValue,
                      let rawText = map["text"]?.stringValue,
                      let startMs = map["start_ms"]?.validMs
                else { continue }

                let time = startMs / 1000.0
                let endMs = map["end_ms"]?.validMs
                let lineEnd: Double? = if let endMs, endMs >= startMs { endMs / 1000.0 } else { nil }
                let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
                if text.isEmpty {
                    parsedLines.append(LyricsLine(time: time, text: ""))
                    continue
                }

                var timed: LyricsLine?
                if let rawWords = map["words"]?.seqValue, !rawWords.isEmpty {
                    var fragments: [LyricsWord] = []
                    fragments.reserveCapacity(rawWords.count)
                    var validShape = true
                    for rawWord in rawWords {
                        guard let wordMap = rawWord.mapValue,
                              let wordText = wordMap["text"]?.stringValue,
                              let wordStartMs = wordMap["start_ms"]?.validMs
                        else {
                            validShape = false
                            break
                        }
                        let wordTime = wordStartMs / 1000.0
                        let wordEndMs = wordMap["end_ms"]?.validMs
                        let wordEnd: Double? = if let wordEndMs, wordEndMs >= wordStartMs { wordEndMs / 1000.0 } else { nil }
                        fragments.append(LyricsWord(time: wordTime, text: wordText, end: wordEnd))
                    }
                    if validShape, let candidate = LrcParser.wordLine(fragments, lineTime: time, explicitEnd: lineEnd) {
                        let candidateCollapsed = LyricsRegex.replacing(whitespaceRun, in: candidate.text, with: " ")
                        let textCollapsed = LyricsRegex.replacing(whitespaceRun, in: text, with: " ")
                        if candidateCollapsed == textCollapsed {
                            timed = candidate
                        }
                    }
                }
                parsedLines.append(timed ?? LyricsLine(time: time, text: text))
            }
        }

        parsedLines.sort { $0.time < $1.time }
        let checkedLines = LrcParser.checkWordTiming(parsedLines, allowLineEndOverlap: true)
        let plainFromField = rootMap["plain"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let plainText = plainFromField.isEmpty
            ? checkedLines.map(\.text).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            : plainFromField
        if checkedLines.isEmpty && plainText.isEmpty {
            return nil
        }

        return ParsedLyricsfile(lines: checkedLines, plainText: plainText, instrumental: false)
    }
}
