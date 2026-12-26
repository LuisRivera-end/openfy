import Foundation
import Observation

enum SidebarItem: Hashable, Sendable {
    case home, search, library, downloads, favorites, mostPlayed
    case playlist(String)
}

enum MacRoute: Hashable {
    case detail(DetailModel.Target)
    case playlist(String)
    case localAlbum(artist: String, title: String)
    case localArtist(String)
    case mostPlayed, history
}

enum PlayerPanel: String, Hashable, Sendable { case queue, lyrics }

/// Frozen interface of block C1. Each section keeps its own stack.
@MainActor
@Observable
final class MacNavigation {
    var section: SidebarItem = .home
    var expanded = false
    var panel: PlayerPanel?
    /// The expanded player closes its own panel before closing itself.
    @ObservationIgnored var escapeExpanded: (() -> Void)?
    /// The search field takes focus whenever it changes.
    private(set) var searchFocus = 0
    private(set) var stacks: [SidebarItem: [MacRoute]] = [:]
    private var undone: [SidebarItem: [MacRoute]] = [:]

    var path: [MacRoute] { stacks[section] ?? [] }
    var currentRoute: MacRoute? { path.last }
    var canGoBack: Bool { !path.isEmpty }
    var canGoForward: Bool { !(undone[section] ?? []).isEmpty }
    var isShowingHistory: Bool { section == .library && path.last == .history }

    func open(_ route: MacRoute) {
        guard path.last != route else { return }
        stacks[section, default: []].append(route)
        undone[section] = nil
    }

    func back() {
        guard let route = stacks[section]?.popLast() else { return }
        undone[section, default: []].append(route)
    }

    func forward() {
        guard let route = undone[section]?.popLast() else { return }
        stacks[section, default: []].append(route)
    }

    func focusSearch() {
        expanded = false
        section = .search
        searchFocus &+= 1
    }

    /// Selects a sidebar section. Reselecting the active section returns to its root.
    func select(_ item: SidebarItem) {
        expanded = false
        if section == item {
            popToRoot()
        } else {
            section = item
        }
    }

    /// Opens the listening history route inside the Library stack so Back returns to Library.
    func openHistory() {
        expanded = false
        section = .library
        if path.last != .history {
            open(.history)
        }
    }

    /// Clears the active section's pushed routes and forward history.
    func popToRoot() {
        stacks[section] = nil
        undone[section] = nil
    }

    /// Toggles the right-side Queue or Lyrics panel.
    func togglePanel(_ target: PlayerPanel) {
        panel = panel == target ? nil : target
    }

    func closePanel() {
        panel = nil
    }

    /// Closes what is on top: the expanded player covers the side panel.
    @discardableResult
    func handleEscape() -> Bool {
        if expanded {
            if let escapeExpanded { escapeExpanded() } else { expanded = false }
            return true
        }
        if panel != nil {
            panel = nil
            return true
        }
        return false
    }

    /// Cleans up navigation state when a playlist is deleted.
    func handlePlaylistDeleted(_ id: String) {
        let deletedItem = SidebarItem.playlist(id)
        stacks[deletedItem] = nil
        undone[deletedItem] = nil
        for key in Array(stacks.keys) {
            stacks[key]?.removeAll { $0 == .playlist(id) }
            if stacks[key]?.isEmpty == true { stacks[key] = nil }
        }
        for key in Array(undone.keys) {
            undone[key]?.removeAll { $0 == .playlist(id) }
            if undone[key]?.isEmpty == true { undone[key] = nil }
        }
        if section == deletedItem {
            section = .home
        }
    }
}
