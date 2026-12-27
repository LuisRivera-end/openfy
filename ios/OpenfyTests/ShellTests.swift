import Observation
#if os(iOS)
import UIKit
#endif
import XCTest
@testable import Openfy

final class ShellTests: XCTestCase {
    func testBackSwipeRequiresInwardHorizontalTravel() {
        XCTAssertTrue(BackSwipe.committed(CGSize(width: 90, height: 14), rtl: false))
        XCTAssertTrue(BackSwipe.committed(CGSize(width: -90, height: 14), rtl: true))
        XCTAssertFalse(BackSwipe.committed(CGSize(width: 40, height: 0), rtl: false))
        XCTAssertFalse(BackSwipe.committed(CGSize(width: 90, height: -80), rtl: false))
        XCTAssertFalse(BackSwipe.committed(CGSize(width: 90, height: 0), rtl: true))
    }

    #if os(iOS)
    func testTabStripTracksGrabPointAndCancelsVerticalEscapes() {
        let strip = TabStripGeometry(width: 360, rtl: false)
        let start = CGPoint(x: 30, y: 27)
        func target(_ x: CGFloat, _ y: CGFloat = 27) -> CGFloat? {
            strip.target(start: start, location: CGPoint(x: x, y: y), selected: .home)
        }
        XCTAssertNil(target(34))
        XCTAssertNil(target(48, 62))
        XCTAssertNil(target(240, -90))
        XCTAssertEqual(target(201), 216)
        XCTAssertEqual(target(201).map { strip.tab(at: $0) }, .library)
        XCTAssertEqual(target(-100), strip.center(.home))
        XCTAssertEqual(target(430), strip.center(.downloads))
        XCTAssertEqual(strip.target(start: start, location: CGPoint(x: 225, y: 27), selected: .search), 225)
        let mirrored = TabStripGeometry(width: 360, rtl: true)
        for tab in OpenfyTab.allCases {
            XCTAssertEqual(mirrored.center(tab), 360 - strip.center(tab))
            XCTAssertEqual(mirrored.tab(at: mirrored.center(tab)), tab)
        }
    }

    func testTabDragKeepsTrackingAcrossStartBetweenHomeAndSearch() {
        for rtl in [false, true] {
            let strip = TabStripGeometry(width: 360, rtl: rtl)
            func point(_ x: CGFloat) -> CGPoint { CGPoint(x: rtl ? 360 - x : x, y: 27) }
            let start = point(90)
            var preview: CGFloat?
            let positions: [CGFloat] = [105, 96, 95, 91, 90, 89, 85, 84, 89]
            for x in positions {
                preview = strip.target(start: start, location: point(x), selected: .library,
                                       tracking: preview != nil)
                XCTAssertEqual(preview, point(x).x)
            }
            XCTAssertEqual(preview.map { strip.tab(at: $0) }, .home)
            XCTAssertNil(strip.target(start: start, location: CGPoint(x: start.x, y: 80),
                                      selected: .library, tracking: true))
            XCTAssertNil(strip.target(start: start, location: point(89), selected: .library))
        }
    }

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
        XCTAssertGreaterThanOrEqual(OpenfyShellMetrics.tabBarHeight, Theme.Size.minTouchTarget)
        XCTAssertGreaterThanOrEqual(OpenfyShellMetrics.miniPlayerProgressHeight, 2.0)
        XCTAssertEqual(OpenfyShellMetrics.bottomInsetHeight(dockHeight: 140, isKeyboardVisible: true), 0)
        XCTAssertEqual(OpenfyShellMetrics.bottomInsetHeight(dockHeight: 72, isKeyboardVisible: false), 72)
    }

    func testCompactDockAlignsPlayerAndActiveTabWithoutOverlappingDuringTransition() throws {
        for width: CGFloat in [320, 375, 390, 430] {
            let available = width - 2 * OpenfyShellMetrics.tabBarHorizontalPadding
            let expanded = OpenfyDockLayout(progress: 0).frames(width: available, playerHeight: 60)
            let fullPlayer = try XCTUnwrap(expanded.player)
            XCTAssertEqual(fullPlayer.width, available)
            XCTAssertEqual(expanded.tabs.width, available)
            XCTAssertEqual(expanded.tabs.minY - fullPlayer.maxY, 8)

            for step in 0...20 {
                let layout = OpenfyDockLayout(progress: CGFloat(step) / 20)
                let frames = layout.frames(width: available, playerHeight: 62)
                let player = try XCTUnwrap(frames.player)
                XCTAssertFalse(player.intersects(frames.tabs))
                XCTAssertEqual(player.maxX, available, accuracy: 0.01)
            }

            let compact = OpenfyDockLayout(progress: 1)
            let row = compact.frames(width: available, playerHeight: 62)
            let player = try XCTUnwrap(row.player)
            XCTAssertEqual(row.tabs, CGRect(x: 0, y: 0, width: 62, height: 62))
            XCTAssertEqual(player.minX - row.tabs.maxX, 8)
            XCTAssertEqual(player.midY, row.tabs.midY)
            XCTAssertEqual(compact.frames(width: available, playerHeight: nil).tabs, row.tabs)
            XCTAssertEqual(compact.frames(width: available, playerHeight: 80).tabs.maxY, 80)
        }
    }

    func testTabLabelsKeepTheirWidthAndNeverOverlapTheCompactIcon() {
        for width: CGFloat in [296, 366, 406, 820] {
            for playerHeight: CGFloat? in [nil, 62] {
                for step in 0...100 {
                    let layout = OpenfyDockLayout(progress: CGFloat(step) / 100)
                    let capsule = layout.frames(width: width, playerHeight: playerHeight).tabs
                    let reveal = TabBarReveal(width: capsule.width, expandedWidth: width)
                    XCTAssertEqual(reveal.stripWidth, width, accuracy: 0.01)
                    XCTAssertEqual(reveal.tabsOpacity * reveal.iconOpacity, 0)
                    if capsule.width <= OpenfyShellMetrics.tabBarHeight * 2 {
                        XCTAssertEqual(reveal.tabsOpacity, 0)
                    }
                    if step == 0 { XCTAssertEqual(reveal.tabsOpacity, 1) }
                    if step == 100 { XCTAssertEqual(reveal.iconOpacity, 1) }
                }
            }
        }
    }

    func testDockMotionRoundsTheCornerWithoutResizingTheScrollViewport() throws {
        for height: CGFloat in [62, 80, 110] {
            for width: CGFloat in [296, 366, 406, 1024] {
                var previous = CGPoint.zero
                for step in 0...320 {
                    let layout = OpenfyDockLayout(progress: CGFloat(step) / 320)
                    let container = layout.containerHeight(playerHeight: height)
                    XCTAssertEqual(container, height + 70)
                    XCTAssertEqual(layout.containerHeight(playerHeight: nil), 62)
                    let frames = layout.frames(width: width, playerHeight: height)
                    let player = try XCTUnwrap(frames.player)
                    let origin = CGPoint(x: player.minX, y: container - frames.tabs.maxY)
                    XCTAssertFalse(player.intersects(frames.tabs))
                    XCTAssertGreaterThanOrEqual(origin.x, previous.x)
                    XCTAssertGreaterThanOrEqual(origin.y, previous.y)
                    XCTAssertLessThan(hypot(origin.x - previous.x, origin.y - previous.y), 0.7)
                    if step == 160 {
                        XCTAssertGreaterThan(origin.y, 0)
                        XCTAssertLessThan(origin.x, 70)
                    }
                    previous = origin
                }
                XCTAssertEqual(previous, CGPoint(x: 70, y: 70))
            }
        }
    }

    func testRapidScrollReversalsKeepTheSameBottomInsetAndRespectThresholds() {
        var scroll = OpenfyShellScrollState()
        let dock = OpenfyDockState()
        let steps: [(CGFloat, Bool)] = [
            (100, true), (87, true), (86, false), (109, false), (110, true),
            (96, false), (120, true), (106, false), (130, true), (0, false)
        ]
        for (offset, expected) in steps {
            scroll.update(scrollOffset: offset)
            dock.root(for: .home).setCompact(scroll.isTabBarCompact)
            let compact = dock.isCompact(for: .home, atRoot: true)
            XCTAssertEqual(compact, expected, "Offset: \(offset)")
            let layout = OpenfyDockLayout(progress: compact ? 1 : 0)
            let height = layout.containerHeight(playerHeight: compact ? 62 : 60)
                + OpenfyShellMetrics.dockTopPadding + OpenfyShellMetrics.tabBarBottomPadding
            XCTAssertEqual(OpenfyShellMetrics.bottomInsetHeight(dockHeight: height, isKeyboardVisible: false), 142)
        }
    }

    func testRepeatedDockTargetDoesNotInvalidateTheOverlay() {
        for compact in [true, false] {
            let dock = OpenfyDockState()
            dock.root(for: .home).setCompact(compact)
            let current = withObservationTracking {
                dock.isCompact(for: .home, atRoot: true)
            } onChange: {
                XCTFail("Redundant dock update")
            }
            XCTAssertEqual(current, compact)
            dock.root(for: .home).setCompact(compact)
        }
    }

    func testExpandingTabsPreservesScrollPositionAndRearmsCompaction() {
        var scroll = OpenfyShellScrollState()
        scroll.update(scrollOffset: 150)
        XCTAssertTrue(scroll.isTabBarCompact)
        scroll.expandDock()
        XCTAssertTrue(scroll.isHeaderCompact)
        scroll.update(scrollOffset: 152)
        XCTAssertFalse(scroll.isTabBarCompact)
        scroll.update(scrollOffset: 174)
        XCTAssertTrue(scroll.isTabBarCompact)
    }

    func testDockRestoresCompactionAfterSwitchingTabsAndPoppingRoutes() {
        let dock = OpenfyDockState()
        var home = OpenfyShellScrollState()
        home.update(scrollOffset: 65)
        dock.root(for: .home).setCompact(home.isTabBarCompact)
        XCTAssertTrue(dock.isCompact(for: .home, atRoot: true))
        XCTAssertFalse(dock.isCompact(for: .library, atRoot: true))
        XCTAssertTrue(dock.isCompact(for: .home, atRoot: true))

        // Push a route, switch tabs and return before popping the route.
        XCTAssertFalse(dock.isCompact(for: .home, atRoot: false))
        dock.root(for: .library).setCompact(true)
        XCTAssertTrue(dock.isCompact(for: .library, atRoot: true))
        XCTAssertFalse(dock.isCompact(for: .home, atRoot: false))
        XCTAssertTrue(dock.isCompact(for: .home, atRoot: true))

        home.reset()
        dock.root(for: .home).setCompact(home.isTabBarCompact)
        XCTAssertFalse(dock.isCompact(for: .home, atRoot: true))
        XCTAssertTrue(dock.isCompact(for: .library, atRoot: true))
    }

    func testDockExpandsAtBottomAndStaysOpenDuringBounceAndResizing() {
        var state = OpenfyShellScrollState()
        state.update(scrollOffset: 90, maximumOffset: 100)
        XCTAssertTrue(state.isTabBarCompact)
        state.update(scrollOffset: 155, maximumOffset: 100)
        XCTAssertFalse(state.isTabBarCompact)
        state.update(scrollOffset: 100, maximumOffset: 100)
        XCTAssertFalse(state.isTabBarCompact)
        XCTAssertTrue(state.isHeaderCompact)
        state.update(scrollOffset: 86, maximumOffset: 86)
        XCTAssertFalse(state.isTabBarCompact)
        state.update(scrollOffset: 70, maximumOffset: 86)
        XCTAssertFalse(state.isTabBarCompact)
        state.update(scrollOffset: 50, maximumOffset: 0)
        XCTAssertFalse(state.isHeaderCompact)
    }

    func testDockExpandsWhenFilteringReachesEndAndRearmsAfterScrollingAway() {
        var state = OpenfyShellScrollState()
        state.update(scrollOffset: 220, maximumOffset: 900)
        XCTAssertTrue(state.isTabBarCompact)
        state.update(scrollOffset: 220, maximumOffset: 222, isUserDriven: false)
        XCTAssertFalse(state.isTabBarCompact)
        state.update(scrollOffset: 90, maximumOffset: 222)
        state.update(scrollOffset: 115, maximumOffset: 222)
        XCTAssertTrue(state.isTabBarCompact)
        state.update(scrollOffset: 222, maximumOffset: 222)
        XCTAssertFalse(state.isTabBarCompact)
    }

    func testPushedPagesRestoreIndependentCompactionAcrossTabSwitchAndPop() {
        let dock = OpenfyDockState()
        let artist = OpenfyDockPage(), album = OpenfyDockPage(), favorites = OpenfyDockPage()
        dock.show(artist, for: .home)
        artist.setCompact(true)
        XCTAssertTrue(dock.isCompact(for: .home, atRoot: false))
        dock.show(album, for: .home)
        dock.hide(artist, for: .home)
        XCTAssertFalse(dock.isCompact(for: .home, atRoot: false))
        album.setCompact(true)
        dock.show(favorites, for: .library)
        favorites.setCompact(true)
        dock.expand(for: .home, atRoot: false)
        XCTAssertFalse(dock.isCompact(for: .home, atRoot: false))
        XCTAssertTrue(dock.isCompact(for: .library, atRoot: false))
        dock.show(artist, for: .home)
        dock.hide(album, for: .home)
        XCTAssertTrue(dock.isCompact(for: .home, atRoot: false))
        dock.hide(artist, for: .home)
        XCTAssertFalse(dock.isCompact(for: .home, atRoot: true))
    }

    @MainActor
    func testDockObserverTracksVerticalDestinationAndItsBottomInset() async {
        final class DraggingList: UIScrollView {
            override var isDragging: Bool { true }
        }
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) }
            ?? UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let host = UIViewController()
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        let list = DraggingList(frame: CGRect(x: 0, y: 0, width: 390, height: 600))
        list.contentInsetAdjustmentBehavior = .never
        list.contentInset.bottom = 142
        list.contentSize = CGSize(width: 390, height: 1200)
        host.view.addSubview(list)
        let marker = UIView()
        host.view.addSubview(marker)
        let page = OpenfyDockPage()
        let observer = OpenfyScrollObserver.Coordinator(page: page)
        defer { observer.invalidate() }
        observer.attach(to: marker)
        func scroll(to y: CGFloat) async {
            list.contentOffset = CGPoint(x: 0, y: y)
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async { continuation.resume() }
            }
        }
        await scroll(to: 600)
        XCTAssertTrue(page.compact)
        await scroll(to: 742)
        XCTAssertFalse(page.compact)
        await scroll(to: 300)
        await scroll(to: 340)
        XCTAssertTrue(page.compact)
        observer.isActive = false
        await scroll(to: 0)
        XCTAssertTrue(page.compact)
    }

    @MainActor
    func testHeaderTracksScrollInBothDirectionsWithoutChangingOtherTabs() {
        let dock = OpenfyDockState()
        let page = dock.root(for: .home)
        for offset in [-4, 0, 6, 12, 23, 24, 25, 23, 12, 6, 0, 48] {
            page.scroll.update(scrollOffset: CGFloat(offset))
            page.publishScroll()
            XCTAssertEqual(page.headerProgress, CGFloat(min(24, max(0, offset))) / 24)
            XCTAssertEqual(dock.root(for: .search).headerProgress, 0)
        }
        dock.resetRoot(for: .home)
        XCTAssertEqual(page.headerProgress, 0)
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

    #endif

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
