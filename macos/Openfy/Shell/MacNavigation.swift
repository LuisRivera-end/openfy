import Foundation
import Observation
import SwiftUI

enum SidebarItem: Hashable, Sendable {
    case home, search, library, downloads, favorites, mostPlayed
    case playlist(String)
}

enum MacRoute: Hashable {
    case detail(DetailModel.Target)
    case artistAllSongs(id: String, name: String)
    case artistDiscography(id: String, name: String)
    case playlist(String)
    case localAlbum(artist: String, title: String)
    case localArtist(String)
    case mostPlayed, history
}

/// Stable stack entry identity so `PageContent` preserves scroll offset, selection,
/// and loaded models while routes remain on the stack, and releases them when popped.
struct MacPageEntry: Identifiable, Hashable {
    let id: UUID
    let route: MacRoute

    init(id: UUID = UUID(), route: MacRoute) {
        self.id = id
        self.route = route
    }
}

enum PlayerPanel: String, Hashable, Sendable { case queue, lyrics }

/// Environment signal telling a mounted stack page whether it is the visible top page.
/// Non-visible pages stay mounted to preserve scroll/selection/loaded data, but stop
/// active work (polling, animations, video, and frame tint reporting).
private struct MacPageVisibleKey: EnvironmentKey {
    static let defaultValue = true
}

/// Whether a page of Amigos covers the whole stack.
private struct MacPagesCoveredKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var macPagesCovered: Bool {
        get { self[MacPagesCoveredKey.self] }
        set { self[MacPagesCoveredKey.self] = newValue }
    }

    var macPageVisible: Bool {
        get { self[MacPageVisibleKey.self] }
        set { self[MacPageVisibleKey.self] = newValue }
    }
}

/// Frozen interface of block C1. Each section keeps its own stack.
@MainActor
@Observable
final class MacNavigation {
    var section: SidebarItem = .home {
        didSet { if section != oldValue { social?.close() } }
    }
    /// Amigos covers the page: while it is open, going back and forward belongs to it.
    @ObservationIgnored weak var social: SocialModel?
    var expanded = false
    var panel: PlayerPanel?
    /// The expanded player closes its own panel before closing itself.
    @ObservationIgnored var escapeExpanded: (() -> Void)?
    /// Created once: it goes in the environment, where a new closure on every update makes each view check it again.
    @ObservationIgnored private(set) lazy var openDetail: (DetailModel.Target) -> Void = { [weak self] target in
        MainActor.assumeIsolated { self?.open(.detail(target)) }
    }
    /// The search field takes focus whenever it changes.
    private(set) var searchFocus = 0
    private(set) var stacks: [SidebarItem: [MacRoute]] = [:]
    private(set) var stackEntriesBySection: [SidebarItem: [MacPageEntry]] = [:]
    private var undone: [SidebarItem: [MacRoute]] = [:]

    var path: [MacRoute] { stacks[section] ?? [] }
    var stackEntries: [MacPageEntry] { stackEntriesBySection[section] ?? [] }
    var currentRoute: MacRoute? { path.last }
    var canGoBack: Bool { social?.isOpen == true || !path.isEmpty }
    var canGoForward: Bool {
        if let social, social.isOpen { return social.forwardSteps > 0 }
        return !(undone[section] ?? []).isEmpty
    }
    var isShowingHistory: Bool { section == .library && path.last == .history }

    func open(_ route: MacRoute) {
        social?.close()
        guard path.last != route else { return }
        stacks[section, default: []].append(route)
        stackEntriesBySection[section, default: []].append(MacPageEntry(route: route))
        undone[section] = nil
    }

    func back() {
        if let social, social.isOpen { social.back(); return }
        guard let route = stacks[section]?.popLast() else { return }
        _ = stackEntriesBySection[section]?.popLast()
        if stacks[section]?.isEmpty == true {
            stacks[section] = nil
            stackEntriesBySection[section] = nil
        }
        undone[section, default: []].append(route)
    }

    func forward() {
        if let social, social.isOpen { social.forward(); return }
        guard let route = undone[section]?.popLast() else { return }
        stacks[section, default: []].append(route)
        stackEntriesBySection[section, default: []].append(MacPageEntry(route: route))
    }

    func focusSearch() {
        expanded = false
        social?.close()
        section = .search
        searchFocus &+= 1
    }

    /// Selects a sidebar section. Reselecting the active section returns to its root.
    func select(_ item: SidebarItem) {
        expanded = false
        social?.close()
        if section == item {
            popToRoot()
        } else {
            section = item
        }
    }

    /// Opens the listening history route inside the Library stack so Back returns to Library.
    func openHistory() {
        expanded = false
        social?.close()
        section = .library
        if path.last != .history {
            open(.history)
        }
    }

    /// Clears the active section's pushed routes and forward history.
    func popToRoot() {
        stacks[section] = nil
        stackEntriesBySection[section] = nil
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
        if let social, social.showsSheet { social.back(); return true }
        if panel != nil {
            panel = nil
            return true
        }
        if let social, social.isOpen { social.back(); return true }
        return false
    }

    /// Cleans up navigation state when a playlist is deleted.
    func handlePlaylistDeleted(_ id: String) {
        let deletedItem = SidebarItem.playlist(id)
        stacks[deletedItem] = nil
        stackEntriesBySection[deletedItem] = nil
        undone[deletedItem] = nil
        for key in Array(stacks.keys) {
            stacks[key]?.removeAll { $0 == .playlist(id) }
            stackEntriesBySection[key]?.removeAll { $0.route == .playlist(id) }
            if stacks[key]?.isEmpty == true {
                stacks[key] = nil
                stackEntriesBySection[key] = nil
            }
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
