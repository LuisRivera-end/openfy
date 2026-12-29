import SwiftUI
import XCTest
@testable import Openfy

@MainActor
final class MacNavigationTests: XCTestCase {
    func testPerSectionStacksStayIndependent() {
        let navigation = MacNavigation()

        navigation.open(.detail(.artist(id: "ar-1", name: "Brisa del Pacífico")))
        navigation.open(.detail(.album(id: "al-1", title: "Horizontes del Norte")))
        XCTAssertEqual(navigation.path.count, 2)
        XCTAssertTrue(navigation.canGoBack)

        navigation.section = .library
        XCTAssertTrue(navigation.path.isEmpty)
        XCTAssertFalse(navigation.canGoBack)
        XCTAssertFalse(navigation.canGoForward)

        navigation.open(.localArtist("Estación Sur"))
        XCTAssertEqual(navigation.path, [.localArtist("Estación Sur")])

        navigation.section = .favorites
        XCTAssertTrue(navigation.path.isEmpty)

        navigation.section = .home
        XCTAssertEqual(
            navigation.path,
            [
                .detail(.artist(id: "ar-1", name: "Brisa del Pacífico")),
                .detail(.album(id: "al-1", title: "Horizontes del Norte")),
            ]
        )

        navigation.section = .library
        XCTAssertEqual(navigation.path, [.localArtist("Estación Sur")])
    }

    func testTheSharedDetailActionOpensInTheCurrentSection() {
        let navigation = MacNavigation()
        let open = navigation.openDetail
        navigation.section = .library
        open(.album(id: "al-1", title: "Horizontes del Norte"))
        XCTAssertEqual(navigation.path, [.detail(.album(id: "al-1", title: "Horizontes del Norte"))])
    }

    func testTheWindowActionsReachItsCurrentState() {
        let navigation = MacNavigation()
        final class State { var importing = false; var surfaces: [SidebarItem: MacDetailSurface] = [:] }
        let state = State()
        let actions = ShellActions()
        let open = actions.openImporter
        let report = actions.reportSurface
        actions.connect(navigation: navigation, importer: Binding(get: { state.importing }, set: { state.importing = $0 }),
                        surfaces: Binding(get: { state.surfaces }, set: { state.surfaces = $0 }))
        open()
        XCTAssertTrue(state.importing)
        report(UUID(), nil)
        XCTAssertTrue(state.surfaces.isEmpty)
    }

    func testShellActionsSkipsDuplicateSurfaceWrites() {
        let navigation = MacNavigation()
        navigation.section = .library
        final class State {
            var importing = false
            var surfaces: [SidebarItem: MacDetailSurface] = [:]
            var writes = 0
        }
        let state = State()
        let actions = ShellActions()
        actions.connect(
            navigation: navigation,
            importer: Binding(get: { state.importing }, set: { state.importing = $0 }),
            surfaces: Binding(get: { state.surfaces }, set: {
                state.writes += 1
                state.surfaces = $0
            })
        )
        let id = UUID()
        let surface = MacDetailSurface(id: id, kind: .album, colors: OpenfyColors.classicDark)
        actions.reportSurface(id, surface)
        XCTAssertEqual(state.writes, 1)

        actions.reportSurface(id, surface)
        XCTAssertEqual(state.writes, 1)

        actions.reportSurface(id, nil)
        XCTAssertEqual(state.writes, 2)
        XCTAssertTrue(state.surfaces.isEmpty)
    }

    func testBackAndForwardTraverseHistoryAndIgnoreEmptyEnds() {
        let navigation = MacNavigation()
        XCTAssertFalse(navigation.canGoBack)
        XCTAssertFalse(navigation.canGoForward)

        // Safe no-ops on empty stacks.
        navigation.back()
        navigation.forward()
        XCTAssertTrue(navigation.path.isEmpty)

        let first = MacRoute.mostPlayed
        let second = MacRoute.localAlbum(artist: "Solsticio Norte", title: "Luces de Medianoche")
        let third = MacRoute.history
        navigation.open(first)
        navigation.open(second)
        navigation.open(third)

        XCTAssertEqual(navigation.path, [first, second, third])
        XCTAssertTrue(navigation.canGoBack)
        XCTAssertFalse(navigation.canGoForward)

        navigation.back()
        XCTAssertEqual(navigation.path, [first, second])
        XCTAssertTrue(navigation.canGoForward)

        navigation.back()
        XCTAssertEqual(navigation.path, [first])

        navigation.forward()
        XCTAssertEqual(navigation.path, [first, second])

        navigation.forward()
        XCTAssertEqual(navigation.path, [first, second, third])
        XCTAssertFalse(navigation.canGoForward)
    }

    func testOpeningRouteAfterGoingBackClearsForwardOnlyForActiveSection() {
        let navigation = MacNavigation()

        navigation.section = .home
        navigation.open(.mostPlayed)
        navigation.open(.history)
        navigation.back()
        XCTAssertTrue(navigation.canGoForward)

        navigation.section = .library
        navigation.open(.playlist("pl-1"))
        navigation.open(.playlist("pl-2"))
        navigation.back()
        XCTAssertTrue(navigation.canGoForward)

        // Branching in Library clears Library's forward stack only.
        navigation.open(.localArtist("Valeria del Mar"))
        XCTAssertFalse(navigation.canGoForward)
        XCTAssertEqual(navigation.path, [.playlist("pl-1"), .localArtist("Valeria del Mar")])

        // Home's forward stack remains intact.
        navigation.section = .home
        XCTAssertTrue(navigation.canGoForward)
        navigation.forward()
        XCTAssertEqual(navigation.path, [.mostPlayed, .history])
    }

    func testOpeningSameTopRouteIsIgnored() {
        let navigation = MacNavigation()
        let route = MacRoute.playlist("pl-1")
        navigation.open(route)
        navigation.open(route)
        XCTAssertEqual(navigation.path, [route])
    }

    func testFocusSearchSwitchesToSearchClosesExpandedAndIncrementsCounter() {
        let navigation = MacNavigation()
        navigation.section = .library
        navigation.expanded = true
        let before = navigation.searchFocus

        navigation.focusSearch()

        XCTAssertEqual(navigation.section, .search)
        XCTAssertFalse(navigation.expanded)
        XCTAssertEqual(navigation.searchFocus, before + 1)

        // Calling again while already on Search still triggers focus.
        navigation.focusSearch()
        XCTAssertEqual(navigation.searchFocus, before + 2)
    }

    func testPanelToggleSwitchCloseAndEscapePriority() {
        let navigation = MacNavigation()
        XCTAssertNil(navigation.panel)

        navigation.togglePanel(.queue)
        XCTAssertEqual(navigation.panel, .queue)

        navigation.togglePanel(.lyrics)
        XCTAssertEqual(navigation.panel, .lyrics)

        navigation.togglePanel(.lyrics)
        XCTAssertNil(navigation.panel)

        // The expanded player covers the side panel, so Escape closes it first.
        navigation.expanded = true
        navigation.togglePanel(.queue)
        var asked = 0
        navigation.escapeExpanded = { asked += 1 }
        XCTAssertTrue(navigation.handleEscape())
        XCTAssertEqual(asked, 1)
        XCTAssertTrue(navigation.expanded)
        navigation.escapeExpanded = nil

        XCTAssertTrue(navigation.handleEscape())
        XCTAssertFalse(navigation.expanded)
        XCTAssertEqual(navigation.panel, .queue)

        XCTAssertTrue(navigation.handleEscape())
        XCTAssertNil(navigation.panel)

        XCTAssertFalse(navigation.handleEscape())
    }

    func testReselectingActiveSectionReturnsToRootAndHistoryWorksWithBack() {
        let navigation = MacNavigation()
        navigation.select(.library)
        navigation.openHistory()

        XCTAssertEqual(navigation.section, .library)
        XCTAssertTrue(navigation.isShowingHistory)
        XCTAssertTrue(navigation.canGoBack)

        navigation.back()
        XCTAssertFalse(navigation.isShowingHistory)
        XCTAssertTrue(navigation.path.isEmpty)

        navigation.open(.localArtist("Estación Sur"))
        navigation.select(.library)
        XCTAssertTrue(navigation.path.isEmpty)
        XCTAssertFalse(navigation.canGoForward)
    }

    func testDeletingPlaylistCleansUpSectionAndStacks() {
        let navigation = MacNavigation()
        navigation.open(.playlist("pl-del"))
        navigation.back()
        XCTAssertTrue(navigation.canGoForward)

        navigation.select(.playlist("pl-del"))
        XCTAssertEqual(navigation.section, .playlist("pl-del"))

        navigation.handlePlaylistDeleted("pl-del")
        XCTAssertEqual(navigation.section, .home)
        XCTAssertFalse(navigation.canGoForward)
    }

    func testTheSearchIgnoresTheFocusThatNobodyAskedFor() {
        XCTAssertFalse(ShellSearchDropdownState.acceptsFocus(requested: false, event: nil))
        XCTAssertFalse(ShellSearchDropdownState.acceptsFocus(requested: false, event: .appKitDefined))
        XCTAssertTrue(ShellSearchDropdownState.acceptsFocus(requested: true, event: nil))
        XCTAssertTrue(ShellSearchDropdownState.acceptsFocus(requested: false, event: .leftMouseDown))
        XCTAssertTrue(ShellSearchDropdownState.acceptsFocus(requested: false, event: .keyDown))
    }

    func testSearchDropdownSelectionWrapsAndResetsOnClose() {
        let dropdown = ShellSearchDropdownState()
        XCTAssertFalse(dropdown.isOpen)
        XCTAssertNil(dropdown.highlightedIndex)

        dropdown.moveSelection(delta: 1, total: 3)
        XCTAssertTrue(dropdown.isOpen)
        XCTAssertEqual(dropdown.highlightedIndex, 0)

        dropdown.moveSelection(delta: 1, total: 3)
        XCTAssertEqual(dropdown.highlightedIndex, 1)

        dropdown.moveSelection(delta: -1, total: 3)
        XCTAssertEqual(dropdown.highlightedIndex, 0)

        dropdown.moveSelection(delta: -1, total: 3)
        XCTAssertEqual(dropdown.highlightedIndex, 2)

        dropdown.close()
        XCTAssertFalse(dropdown.isOpen)
        XCTAssertNil(dropdown.highlightedIndex)
    }

    func testContinueSuggestionHidesWhileControllingRemotePeer() {
        let driver = SimulatedLinkDriver()
        let link = LinkModel(driver: driver)
        link.start()
        defer { link.stop() }

        XCTAssertNil(link.target)
        XCTAssertNotNil(link.suggestion)

        guard let peer = link.peers.first(where: \.canControl) else {
            XCTFail("Expected an online controllable peer")
            return
        }
        link.select(peer)
        XCTAssertEqual(link.target?.id, peer.id)
        XCTAssertNil(link.suggestion)

        link.select(nil)
        XCTAssertNil(link.target)
        XCTAssertNotNil(link.suggestion)
    }
}
