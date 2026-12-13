import Foundation
import SwiftUI

enum RepeatMode: String, Codable {
    case off, all, one

    var next: Self {
        switch self {
        case .off: return .all
        case .all: return .one
        case .one: return .off
        }
    }
}

struct QueueItem: Identifiable {
    let id: String
    let track: Track
}

/// Entries are always in audible order. The separate key order restores the unshuffled tail.
struct QueueState {
    private(set) var entries: [QueueItem]
    private(set) var originalOrder: [String]
    let index: Int
    let shuffleMode: ShuffleMode

    init(queue: [Track], keys: [String], originalOrder: [String], index: Int, shuffleMode: ShuffleMode) {
        entries = zip(keys, queue).map { QueueItem(id: $0.0, track: $0.1) }
        self.originalOrder = originalOrder
        self.index = index
        self.shuffleMode = shuffleMode
    }

    var upcoming: [QueueItem] { Array(entries.dropFirst(index + 1)) }

    mutating func insert(_ tracks: [Track], playNext: Bool) {
        let added = tracks.map { QueueItem(id: UUID().uuidString.lowercased(), track: $0) }
        let offset = playNext ? min(index + 1, entries.count) : entries.count
        var originalOffset = originalOrder.count
        if playNext, entries.indices.contains(index),
           let anchor = originalOrder.firstIndex(of: entries[index].id) {
            originalOffset = anchor + 1
        }
        entries.insert(contentsOf: added, at: offset)
        originalOrder.insert(contentsOf: added.map(\.id), at: originalOffset)
    }

    mutating func moveUpcoming(fromOffsets offsets: IndexSet, toOffset destination: Int) {
        let start = index + 1
        guard entries.count > start, !offsets.isEmpty,
              offsets.allSatisfy({ $0 < entries.count - start && $0 >= 0 }),
              (0...(entries.count - start)).contains(destination) else { return }
        entries.move(fromOffsets: IndexSet(offsets.map { $0 + start }), toOffset: destination + start)
        if shuffleMode == .off { originalOrder = entries.map(\.id) }
    }

    mutating func removeUpcoming(id: String) {
        guard let offset = entries.firstIndex(where: { $0.id == id }), offset > index else { return }
        entries.remove(at: offset)
        originalOrder.removeAll { $0 == id }
    }
}
