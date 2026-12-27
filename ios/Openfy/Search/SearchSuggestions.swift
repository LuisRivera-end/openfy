import Foundation

/// Twin of `shared/utils/search-suggestions.ts`, pinned by `search-suggestions-contract.json`.
enum SearchSuggestions {
    static let minChars = 2
    static let debounceMs = 300
    static let maxVisible = 4

    private static let whitespace: Set<Unicode.Scalar> = {
        var set = Set<Unicode.Scalar>()
        let ranges: [ClosedRange<UInt32>] = [
            0x09...0x0D, 0x20...0x20, 0x85...0x85, 0xA0...0xA0, 0x1680...0x1680, 0x2000...0x200A,
            0x2028...0x2029, 0x202F...0x202F, 0x205F...0x205F, 0x3000...0x3000, 0xFEFF...0xFEFF,
        ]
        for value in ranges.joined() { if let scalar = Unicode.Scalar(value) { set.insert(scalar) } }
        return set
    }()

    private static func words(_ value: String) -> [String] {
        value.unicodeScalars.split(whereSeparator: whitespace.contains).map { String(String.UnicodeScalarView($0)) }
    }

    static func normalize(_ value: String) -> String {
        let folded = words(value).joined(separator: " ").lowercased().decomposedStringWithCanonicalMapping
        return String(String.UnicodeScalarView(folded.unicodeScalars.filter { $0.properties.generalCategory != .nonspacingMark }))
    }

    static func visible(query: String, suggestions: [String]) -> [String] {
        let scalars = Array(query.unicodeScalars)
        guard let first = scalars.firstIndex(where: { !whitespace.contains($0) }),
              let last = scalars.lastIndex(where: { !whitespace.contains($0) }) else { return [] }
        // JavaScript counts UTF-16 units.
        let trimmed = String(String.UnicodeScalarView(scalars[first...last]))
        guard trimmed.utf16.count >= minChars else { return [] }
        let target = normalize(trimmed)
        var seen = Set<String>()
        var result: [String] = []
        for suggestion in suggestions where result.count < maxVisible {
            let key = normalize(suggestion)
            guard !key.isEmpty, key != target, seen.insert(key).inserted else { continue }
            result.append(suggestion)
        }
        return result
    }
}
