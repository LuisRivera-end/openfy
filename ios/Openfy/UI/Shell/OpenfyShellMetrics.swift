import Observation
import SwiftUI
import UIKit

/// Stable accessibility identifiers shared by the Openfy shell and UI tests.
enum OpenfyShellIdentifiers {
    static let tabBar = "openfy.shell.tabBar"
    static let expandTabs = "openfy.shell.expandTabs"
    static let tabHome = "openfy.shell.tab.home"
    static let tabSearch = "openfy.shell.tab.search"
    static let tabLibrary = "openfy.shell.tab.library"
    static let tabDownloads = "openfy.shell.tab.downloads"
    static func settingsButton(for tab: OpenfyTab) -> String {
        "openfy.shell.settings.\(tab.rawValue)"
    }

    static func pageHeaderTitle(for tab: OpenfyTab, isRoot: Bool) -> String {
        let route = isRoot ? "root" : "settings"
        return "openfy.pageHeader.title.\(tab.rawValue).\(route)"
    }

    static let backButton = "openfy.pageHeader.back"
    static let miniPlayer = "openfy.shell.miniPlayer"
    static let miniPlayerFavorite = "openfy.shell.miniPlayer.favorite"
    static let miniPlayerPlayPause = "openfy.shell.miniPlayer.playPause"
    static let miniPlayerNext = "openfy.shell.miniPlayer.next"
}

private enum DockHeightKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    var openfyDockHeight: CGFloat {
        get { self[DockHeightKey.self] }
        set { self[DockHeightKey.self] = newValue }
    }
}

// Apply clearance inside the destination. NavigationStack can discard an
// inset placed outside it when it installs a new hosting controller.
private struct DockClearance: ViewModifier {
    @Environment(\.openfyDockHeight) private var height

    func body(content: Content) -> some View {
        content.safeAreaPadding(.bottom, height)
    }
}

struct DockNavigation {
    let state: OpenfyDockState
    let tab: OpenfyTab
    let isSelected: Bool
}

private enum DockNavigationKey: EnvironmentKey {
    static let defaultValue: DockNavigation? = nil
}

extension EnvironmentValues {
    var dockNavigation: DockNavigation? {
        get { self[DockNavigationKey.self] }
        set { self[DockNavigationKey.self] = newValue }
    }
}

private struct DockDestinationObserver: ViewModifier {
    @Environment(\.dockNavigation) private var navigation
    @State private var page = OpenfyDockPage()

    func body(content: Content) -> some View {
        content.background {
            if let navigation {
                OpenfyScrollObserver(
                    isActive: navigation.isSelected && navigation.state.isVisible(page, for: navigation.tab),
                    page: page
                )
                .onAppear { navigation.state.show(page, for: navigation.tab) }
                .onDisappear { navigation.state.hide(page, for: navigation.tab) }
            }
        }
    }
}

extension View {
    func aboveOpenfyDock() -> some View {
        modifier(DockClearance()).observeDockDestination()
    }

    func observeDockDestination() -> some View { modifier(DockDestinationObserver()) }

    func aboveRootDock() -> some View { modifier(DockClearance()) }
}

extension ThemeStyle {
    /// Clay floats with opaque controls. Only Minimal fills the whole bottom region.
    var hasFloatingDock: Bool { self != .minimal }
}

/// Single source of truth for Openfy shell chrome dimensions and scroll thresholds.
enum OpenfyShellMetrics {
    static let tabBarHeight: CGFloat = 62
    static let tabBarHorizontalPadding: CGFloat = Theme.Spacing.sm
    static let tabBarBottomPadding: CGFloat = 6
    static let dockTopPadding: CGFloat = Theme.Spacing.xxs
    static let miniPlayerHeight: CGFloat = 60
    static let miniPlayerGap: CGFloat = Theme.Spacing.xs
    static let dockRowSpacing = tabBarHeight + miniPlayerGap
    static let miniPlayerProgressHeight: CGFloat = 2.5
    static let headerHorizontalPadding: CGFloat = Theme.Spacing.md
    static let headerExpandedVerticalPadding: CGFloat = 10
    static let headerCompactVerticalPadding: CGFloat = 6
    static let headerCompactOffset: CGFloat = 24
    static let scrollCompactionThreshold: CGFloat = 24
    static let scrollExpansionThreshold: CGFloat = 14

    static func bottomInsetHeight(dockHeight: CGFloat, isKeyboardVisible: Bool) -> CGFloat {
        // Reserve the expanded footprint even when the controls share a row. Changing
        // safeAreaPadding mid-gesture relays out the list and moves its scroll limit.
        isKeyboardVisible ? 0 : max(0, dockHeight)
    }
}

/// Keep the outer measurement stable while moving both controls inside it.
/// Both controls keep their identity and their hit regions follow the animated frames.
struct OpenfyDockLayout: Layout {
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    private var height: CGFloat { OpenfyShellMetrics.tabBarHeight }
    private var stride: CGFloat { OpenfyShellMetrics.dockRowSpacing }

    // Ease each axis separately. The player starts descending within the vertical gap
    // and finishes moving sideways after the tabs have cleared its leading edge.
    private func eased(_ value: CGFloat) -> CGFloat {
        let t = min(1, max(0, value))
        return t * t * (3 - 2 * t)
    }

    private var shrink: CGFloat { eased(progress / 0.63) }
    private var drop: CGFloat { eased((progress - 0.45) / 0.55) }

    private func playerWidth(for width: CGFloat) -> CGFloat {
        max(0, width - stride * shrink)
    }

    func frames(width: CGFloat, playerHeight: CGFloat?) -> (tabs: CGRect, player: CGRect?) {
        let fraction = playerHeight == nil ? eased(progress) : eased(progress / 0.55)
        let tabsWidth = width + (height - width) * fraction
        let tabsY = playerHeight.map { max(0, $0 + OpenfyShellMetrics.miniPlayerGap - stride * drop) } ?? 0
        let tabs = CGRect(x: 0, y: tabsY, width: tabsWidth, height: height)
        let player = playerHeight.map {
            CGRect(x: stride * shrink, y: 0, width: playerWidth(for: width), height: $0)
        }
        return (tabs, player)
    }

    func containerHeight(playerHeight: CGFloat?) -> CGFloat {
        guard let playerHeight else { return height }
        return max(height, playerHeight) + stride
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? subviews[0].sizeThatFits(.unspecified).width
        // Single-line labels keep the same height throughout the width animation.
        let player = subviews.dropFirst().first
        let playerHeight = player?.sizeThatFits(ProposedViewSize(width: width, height: nil)).height
        return CGSize(width: width, height: containerHeight(playerHeight: playerHeight))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let playerHeight = subviews.count > 1 ? bounds.height - stride : nil
        let layout = frames(width: bounds.width, playerHeight: playerHeight)
        let top = bounds.maxY - layout.tabs.maxY
        func place(_ index: Int, in rect: CGRect) {
            let origin = CGPoint(x: bounds.minX + rect.minX, y: top + rect.minY)
            subviews[index].place(at: origin, anchor: .topLeading, proposal: ProposedViewSize(rect.size))
        }
        place(0, in: layout.tabs)
        if let player = layout.player { place(1, in: player) }
    }
}

/// A pushed page keeps its own scroll history even when its UIKit host is recreated.
@Observable
final class OpenfyDockPage {
    @ObservationIgnored var scroll = OpenfyShellScrollState()
    private(set) var compact = false

    func setCompact(_ value: Bool) {
        if compact != value { compact = value }
    }

    func expand() {
        scroll.expandDock()
        setCompact(false)
    }
}

@Observable
final class OpenfyDockState {
    private let roots = Dictionary(uniqueKeysWithValues: OpenfyTab.allCases.map { ($0, OpenfyDockPage()) })
    private var destinations: [OpenfyTab: OpenfyDockPage] = [:]

    func show(_ page: OpenfyDockPage, for tab: OpenfyTab) {
        if !isVisible(page, for: tab) { destinations[tab] = page }
    }

    func isVisible(_ page: OpenfyDockPage, for tab: OpenfyTab) -> Bool {
        destinations[tab] === page
    }

    func hide(_ page: OpenfyDockPage, for tab: OpenfyTab) {
        // Outgoing and incoming pages can overlap during interactive navigation.
        if isVisible(page, for: tab) { destinations[tab] = nil }
    }

    func root(for tab: OpenfyTab) -> OpenfyDockPage { roots[tab]! }

    func expand(for tab: OpenfyTab, atRoot: Bool) {
        (atRoot ? roots[tab] : destinations[tab])?.expand()
    }

    func resetRoot(for tab: OpenfyTab) {
        let page = root(for: tab)
        page.scroll.reset()
        page.setCompact(false)
    }

    func isCompact(for tab: OpenfyTab, atRoot: Bool) -> Bool {
        (atRoot ? roots[tab] : destinations[tab])?.compact == true
    }
}

/// Pure scroll compaction state machine driving both the floating tab bar and page header.
struct OpenfyShellScrollState: Equatable, Sendable {
    var isTabBarCompact: Bool = false
    var isHeaderCompact: Bool = false
    private var lastOffset: CGFloat = 0
    private var accumulatedDelta: CGFloat = 0

    mutating func expandDock() {
        isTabBarCompact = false
        accumulatedDelta = 0
    }

    mutating func reset() {
        isTabBarCompact = false
        isHeaderCompact = false
        lastOffset = 0
        accumulatedDelta = 0
    }

    mutating func update(
        scrollOffset: CGFloat,
        maximumOffset: CGFloat = .greatestFiniteMagnitude,
        isUserDriven: Bool = true
    ) {
        // Rubber-banding and dock height changes can both move the bottom boundary.
        let limit = max(0, maximumOffset)
        let clampedOffset = min(limit, max(0, scrollOffset))
        isHeaderCompact = clampedOffset >= OpenfyShellMetrics.headerCompactOffset

        if clampedOffset <= 4 || limit - clampedOffset <= 4 {
            isTabBarCompact = false
            accumulatedDelta = 0
            lastOffset = clampedOffset
            return
        }

        let delta = clampedOffset - min(lastOffset, limit)
        lastOffset = clampedOffset

        guard isUserDriven else { return }

        if (delta > 0 && accumulatedDelta < 0) || (delta < 0 && accumulatedDelta > 0) {
            accumulatedDelta = 0
        }
        accumulatedDelta += delta

        if accumulatedDelta >= OpenfyShellMetrics.scrollCompactionThreshold {
            isTabBarCompact = true
            accumulatedDelta = 0
        } else if accumulatedDelta <= -OpenfyShellMetrics.scrollExpansionThreshold {
            isTabBarCompact = false
            accumulatedDelta = 0
        }
    }
}

/// Observes vertical scroll offsets of descendant `UIScrollView`s (both SwiftUI `ScrollView`
/// and `List`) on iOS 17-26 without modifying child views or causing per-frame SwiftUI updates.
struct OpenfyScrollObserver: UIViewRepresentable {
    let isActive: Bool
    let page: OpenfyDockPage
    var onHeaderChange: (Bool) -> Void = { _ in }

    func makeCoordinator() -> Coordinator {
        Coordinator(page: page, onHeaderChange: onHeaderChange)
    }

    func makeUIView(context: Context) -> ObserverHostView {
        let view = ObserverHostView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        view.onAttach = { [weak coordinator = context.coordinator] host in
            coordinator?.attach(to: host)
        }
        return view
    }

    func updateUIView(_ uiView: ObserverHostView, context: Context) {
        context.coordinator.onHeaderChange = onHeaderChange
        context.coordinator.isActive = isActive
        context.coordinator.attach(to: uiView)
    }

    static func dismantleUIView(_ uiView: ObserverHostView, coordinator: Coordinator) {
        uiView.onAttach = nil
        coordinator.invalidate()
    }

    final class ObserverHostView: UIView {
        var onAttach: (@MainActor (UIView) -> Void)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            onAttach?(self)
            // A SwiftUI List can install its collection view after the host enters the window.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window != nil else { return }
                self.onAttach?(self)
            }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            onAttach?(self)
        }
    }

    @MainActor
    final class Coordinator {
        var onHeaderChange: (Bool) -> Void
        var isActive = true {
            didSet {
                if oldValue && !isActive { invalidate() }
            }
        }
        private let page: OpenfyDockPage
        private var observations: [ObjectIdentifier: [NSKeyValueObservation]] = [:]
        private weak var trackedRoot: UIView?

        init(page: OpenfyDockPage, onHeaderChange: @escaping (Bool) -> Void = { _ in }) {
            self.page = page
            self.onHeaderChange = onHeaderChange
        }

        func invalidate() {
            observations.values.forEach { $0.forEach { $0.invalidate() } }
            observations.removeAll()
            trackedRoot = nil
        }

        func attach(to host: UIView) {
            guard isActive, host.window != nil else { return }
            guard let root = enclosingViewControllerView(for: host) else { return }
            if trackedRoot !== root {
                invalidate()
                trackedRoot = root
            }
            discoverScrollViews(in: root)
        }

        private func enclosingViewControllerView(for view: UIView) -> UIView? {
            var responder: UIResponder? = view
            while let current = responder {
                if let controller = current as? UIViewController {
                    return controller.view
                }
                responder = current.next
            }
            return view.superview
        }

        private func discoverScrollViews(in root: UIView) {
            var liveIdentifiers: Set<ObjectIdentifier> = []
            collectVerticalScrollViews(in: root) { scrollView in
                let id = ObjectIdentifier(scrollView)
                liveIdentifiers.insert(id)
                guard observations[id] == nil else { return }
                observations[id] = [
                    scrollView.observe(\.contentOffset, options: [.old, .new]) { [weak self] sv, change in
                        guard change.oldValue?.y != change.newValue?.y else { return }
                        MainActor.assumeIsolated { self?.sample(sv, moved: true) }
                    },
                    scrollView.observe(\.contentSize, options: [.old, .new]) { [weak self] sv, change in
                        guard change.oldValue?.height != change.newValue?.height else { return }
                        MainActor.assumeIsolated { self?.sample(sv, moved: false) }
                    },
                    scrollView.observe(\.bounds, options: [.old, .new]) { [weak self] sv, change in
                        guard change.oldValue?.height != change.newValue?.height else { return }
                        MainActor.assumeIsolated { self?.sample(sv, moved: false) }
                    }
                ]
                sample(scrollView, moved: false)
            }

            // Drop observers for scroll views that were removed from the view hierarchy.
            let staleIds = observations.keys.filter { !liveIdentifiers.contains($0) }
            for id in staleIds {
                observations.removeValue(forKey: id)?.forEach { $0.invalidate() }
            }
        }

        private func sample(_ sv: UIScrollView, moved: Bool) {
            guard isActive, sv.window != nil, sv.bounds.height > 0 else { return }
            let insets = sv.adjustedContentInset
            let limit = sv.contentSize.height + insets.top + insets.bottom - sv.bounds.height
            // Ignore horizontal shelves inside the artist page and other nested controls.
            guard sv.alwaysBounceVertical || (limit > 1 && !sv.alwaysBounceHorizontal
                    && sv.contentSize.width <= sv.bounds.width + 1) else { return }
            let previous = page.scroll
            page.scroll.update(
                scrollOffset: sv.contentOffset.y + insets.top,
                maximumOffset: limit,
                isUserDriven: moved && (sv.isDragging || sv.isDecelerating || sv.isTracking)
            )
            guard page.scroll.isTabBarCompact != previous.isTabBarCompact
                || page.scroll.isHeaderCompact != previous.isHeaderCompact else { return }
            // Defer SwiftUI writes until the current UIKit layout pass finishes.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isActive else { return }
                self.page.setCompact(self.page.scroll.isTabBarCompact)
                self.onHeaderChange(self.page.scroll.isHeaderCompact)
            }
        }

        private func collectVerticalScrollViews(in view: UIView, visit: (UIScrollView) -> Void) {
            if let scrollView = view as? UIScrollView {
                visit(scrollView)
            }
            for subview in view.subviews {
                collectVerticalScrollViews(in: subview, visit: visit)
            }
        }
    }
}
