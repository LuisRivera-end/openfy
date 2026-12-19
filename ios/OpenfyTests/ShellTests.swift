import XCTest
@testable import Openfy

final class ShellTests: XCTestCase {
    func testDockFloatsIndependentlyOfCapsuleMaterial() {
        for style in ThemeStyle.allCases {
            XCTAssertEqual(style.hasFloatingDock, [.classic, .glass, .clay].contains(style))
            for mode in [ThemeMode.light, .dark] {
                let colors = OpenfyColors.resolve(style: style, mode: mode, colorScheme: .light, selection: nil)
                XCTAssertEqual(colors.usesSystemGlass, [.classic, .glass].contains(style))
            }
        }
    }

    func testTabDestinationsMatchFourTabOrderWithoutSettings() {
        XCTAssertEqual(OpenfyTab.allCases, [.home, .search, .library, .downloads])
        XCTAssertEqual(
            OpenfyTab.allCases.map(\.title),
            ["Inicio", "Buscar", "Biblioteca", "Descargas"]
        )
        let identifiers = OpenfyTab.allCases.map(\.accessibilityIdentifier)
        XCTAssertEqual(Set(identifiers).count, 4)
        XCTAssertEqual(identifiers, [
            OpenfyShellIdentifiers.tabHome,
            OpenfyShellIdentifiers.tabSearch,
            OpenfyShellIdentifiers.tabLibrary,
            OpenfyShellIdentifiers.tabDownloads,
        ])
    }

    func testShellMetricsRespectTouchTargetsProgressVisibilityAndKeyboardInset() {
        XCTAssertGreaterThanOrEqual(OpenfyShellMetrics.tabBarCompactHeight, Theme.Size.minTouchTarget)
        XCTAssertGreaterThan(OpenfyShellMetrics.tabBarExpandedHeight, OpenfyShellMetrics.tabBarCompactHeight)
        XCTAssertGreaterThanOrEqual(OpenfyShellMetrics.miniPlayerProgressHeight, 2.0)

        XCTAssertEqual(
            OpenfyShellMetrics.bottomInsetHeight(hasMiniPlayer: true, isCompact: false, isKeyboardVisible: true),
            0
        )

        let expandedWithoutMini = OpenfyShellMetrics.bottomInsetHeight(
            hasMiniPlayer: false,
            isCompact: false,
            isKeyboardVisible: false
        )
        let expandedWithMini = OpenfyShellMetrics.bottomInsetHeight(
            hasMiniPlayer: true,
            isCompact: false,
            isKeyboardVisible: false
        )
        let compactWithMini = OpenfyShellMetrics.bottomInsetHeight(
            hasMiniPlayer: true,
            isCompact: true,
            isKeyboardVisible: false
        )

        XCTAssertEqual(
            expandedWithMini - expandedWithoutMini,
            OpenfyShellMetrics.miniPlayerHeight + OpenfyShellMetrics.miniPlayerGap,
            accuracy: 0.01
        )
        XCTAssertEqual(
            expandedWithMini - compactWithMini,
            OpenfyShellMetrics.tabBarExpandedHeight - OpenfyShellMetrics.tabBarCompactHeight,
            accuracy: 0.01
        )
    }

    func testDockRestoresCompactionAfterSwitchingTabsAndPoppingRoutes() {
        var dock = OpenfyDockState()
        var home = OpenfyShellScrollState()
        home.update(scrollOffset: 65)
        dock.setCompact(home.isTabBarCompact, for: .home)
        XCTAssertTrue(dock.isCompact(for: .home, atRoot: true))
        XCTAssertFalse(dock.isCompact(for: .library, atRoot: true))
        XCTAssertTrue(dock.isCompact(for: .home, atRoot: true))

        // Push a route, switch tabs and return before popping the route.
        XCTAssertFalse(dock.isCompact(for: .home, atRoot: false))
        dock.setCompact(true, for: .library)
        XCTAssertTrue(dock.isCompact(for: .library, atRoot: true))
        XCTAssertFalse(dock.isCompact(for: .home, atRoot: false))
        XCTAssertTrue(dock.isCompact(for: .home, atRoot: true))

        home.reset()
        dock.setCompact(home.isTabBarCompact, for: .home)
        XCTAssertFalse(dock.isCompact(for: .home, atRoot: true))
        XCTAssertTrue(dock.isCompact(for: .library, atRoot: true))
    }

    func testBottomBounceAndChangingViewportKeepDockCompactUntilUserScrollsBack() {
        var state = OpenfyShellScrollState()
        state.update(scrollOffset: 90, maximumOffset: 100)
        XCTAssertTrue(state.isTabBarCompact)
        state.update(scrollOffset: 155, maximumOffset: 100)
        state.update(scrollOffset: 100, maximumOffset: 100)
        XCTAssertTrue(state.isTabBarCompact)
        state.update(scrollOffset: 86, maximumOffset: 86)
        XCTAssertTrue(state.isTabBarCompact)
        state.update(scrollOffset: 70, maximumOffset: 86)
        XCTAssertFalse(state.isTabBarCompact)
        state.update(scrollOffset: 50, maximumOffset: 0)
        XCTAssertFalse(state.isHeaderCompact)
    }

    func testScrollStateCompactsOnScrollDownAndExpandsOnScrollUpOrTop() {
        var state = OpenfyShellScrollState()
        XCTAssertFalse(state.isTabBarCompact)
        XCTAssertFalse(state.isHeaderCompact)

        // Programmatic offset adjustment must not compact the floating tab bar.
        state.update(scrollOffset: 40, isUserDriven: false)
        XCTAssertFalse(state.isTabBarCompact)
        XCTAssertTrue(state.isHeaderCompact)

        // User scrolls down past the compaction threshold.
        state.update(scrollOffset: 50, isUserDriven: true)
        state.update(scrollOffset: 70, isUserDriven: true)
        XCTAssertTrue(state.isTabBarCompact)
        XCTAssertTrue(state.isHeaderCompact)

        // User scrolls up past the expansion threshold.
        state.update(scrollOffset: 52, isUserDriven: true)
        XCTAssertFalse(state.isTabBarCompact)
        XCTAssertTrue(state.isHeaderCompact)

        // Scrolling back to the top expands both bar and header.
        state.update(scrollOffset: 2, isUserDriven: true)
        XCTAssertFalse(state.isTabBarCompact)
        XCTAssertFalse(state.isHeaderCompact)

        // Explicit reset restores initial expanded state.
        state.update(scrollOffset: 40, isUserDriven: true)
        state.update(scrollOffset: 80, isUserDriven: true)
        XCTAssertTrue(state.isTabBarCompact)
        state.reset()
        XCTAssertFalse(state.isTabBarCompact)
        XCTAssertFalse(state.isHeaderCompact)
    }

    @MainActor
    func testWideArtistFixtureLoadsOfflineWithoutNetwork() async throws {
        XCTAssertNil(ScreenshotFixtures.makeFixtureDetail(for: .album(id: "real-album", title: "Album")))
        XCTAssertNil(ScreenshotFixtures.makeFixtureDetail(for: .artist(id: "real-artist", name: "Artist")))

        let target = DetailModel.Target.artist(
            id: ScreenshotFixtures.wideArtistId,
            name: ScreenshotFixtures.wideArtistName
        )
        let model = try XCTUnwrap(ScreenshotFixtures.makeFixtureDetail(for: target))
        await model.load()

        XCTAssertTrue(model.hasLoaded)
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(model.title, ScreenshotFixtures.wideArtistName)
        XCTAssertEqual(model.banner, ScreenshotFixtures.wideBannerURL)
        XCTAssertEqual(model.artwork, ScreenshotFixtures.wideAvatarURL)
        XCTAssertNotNil(model.descriptionText)
        XCTAssertEqual(model.songs.count, 5)
        XCTAssertEqual(model.albums.count, 2)
        XCTAssertEqual(model.singles.count, 2)
        XCTAssertEqual(model.similarArtists.count, 3)
        XCTAssertNotNil(model.latestRelease)
    }
}
