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
    /// Entries added with "play next", so several additions play in the order they were added.
    private(set) var manual: Set<String>
    let index: Int
    let shuffleMode: ShuffleMode

    init(queue: [Track], keys: [String], originalOrder: [String], index: Int, shuffleMode: ShuffleMode,
         manual: Set<String> = []) {
        entries = zip(keys, queue).map { QueueItem(id: $0.0, track: $0.1) }
        self.originalOrder = originalOrder
        self.index = index
        self.shuffleMode = shuffleMode
        self.manual = manual
    }

    var upcoming: [QueueItem] { Array(entries.dropFirst(index + 1)) }

    mutating func insert(_ tracks: [Track], playNext: Bool) {
        let added = tracks.map { QueueItem(id: UUID().uuidString.lowercased(), track: $0) }
        var offset = entries.count
        var originalOffset = originalOrder.count
        if playNext, entries.indices.contains(index) {
            offset = index + 1
            while offset < entries.count, manual.contains(entries[offset].id) { offset += 1 }
            if let anchor = originalOrder.firstIndex(of: entries[offset - 1].id) { originalOffset = anchor + 1 }
            manual.formUnion(added.map(\.id))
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
        manual.remove(id)
    }
}
