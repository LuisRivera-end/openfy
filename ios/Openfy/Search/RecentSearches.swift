import Foundation

/// Persists the user's recent search queries in `UserDefaults`, newest first, deduplicated,
/// and bounded to `maxCount` (20) entries.
@MainActor
final class RecentSearchesStore: ObservableObject {
    nonisolated static let storageKey = "openfy.search.recent.v1"
    nonisolated static let maxCount = 20

    @Published private(set) var items: [String]

    private let defaults: UserDefaults
    private let key: String

    init(defaults: UserDefaults = .standard, key: String = RecentSearchesStore.storageKey) {
        self.defaults = defaults
        self.key = key
        let stored = defaults.stringArray(forKey: key) ?? []
        self.items = Self.normalizeList(stored)
    }

    /// Records a search query at the top of the history, removing case/diacritic duplicates.
    func record(_ query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let normalizedKey = Self.dedupeKey(trimmed)
        var next = items.filter { Self.dedupeKey($0) != normalizedKey }
        next.insert(trimmed, at: 0)
        if next.count > Self.maxCount {
            next = Array(next.prefix(Self.maxCount))
        }
        guard next != items else { return }
        items = next
        persist()
    }

    /// Removes a specific query from history.
    func remove(_ query: String) {
        let normalizedKey = Self.dedupeKey(query)
        let next = items.filter { Self.dedupeKey($0) != normalizedKey }
        guard next.count != items.count else { return }
        items = next
        persist()
    }

    /// Removes the entry at `index` if in bounds.
    func remove(at index: Int) {
        guard items.indices.contains(index) else { return }
        items.remove(at: index)
        persist()
    }

    /// Clears all recent search history.
    func clear() {
        guard !items.isEmpty else { return }
        items = []
        persist()
    }

    private func persist() {
        if items.isEmpty {
            defaults.removeObject(forKey: key)
        } else {
            defaults.set(items, forKey: key)
        }
    }

    nonisolated static func dedupeKey(_ text: String) -> String {
        text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "es"))
    }

    nonisolated private static func normalizeList(_ raw: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for entry in raw {
            let trimmed = entry.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let key = dedupeKey(trimmed)
            guard seen.insert(key).inserted else { continue }
            result.append(trimmed)
            if result.count >= maxCount { break }
        }
        return result
    }
}
