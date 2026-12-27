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
    /// The search field takes focus whenever it changes.
    private(set) var searchFocus = 0
    private(set) var stacks: [SidebarItem: [MacRoute]] = [:]
    private var undone: [SidebarItem: [MacRoute]] = [:]

    var path: [MacRoute] { stacks[section] ?? [] }
    var canGoBack: Bool { !path.isEmpty }
    var canGoForward: Bool { !(undone[section] ?? []).isEmpty }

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
}
