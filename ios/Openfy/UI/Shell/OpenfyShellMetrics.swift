import SwiftUI
import UIKit

/// Stable accessibility identifiers shared by the Openfy shell and UI tests.
enum OpenfyShellIdentifiers {
    static let tabBar = "openfy.shell.tabBar"
    static let tabHome = "openfy.shell.tab.home"
    static let tabSearch = "openfy.shell.tab.search"
    static let tabLibrary = "openfy.shell.tab.library"
    static let tabDownloads = "openfy.shell.tab.downloads"
    static let settingsButton = "openfy.shell.settings"
    static let pageHeaderTitle = "openfy.pageHeader.title"
    static let backButton = "openfy.pageHeader.back"
    static let miniPlayer = "openfy.shell.miniPlayer"
    static let miniPlayerFavorite = "openfy.shell.miniPlayer.favorite"
    static let miniPlayerPlayPause = "openfy.shell.miniPlayer.playPause"
    static let miniPlayerNext = "openfy.shell.miniPlayer.next"
}

/// Single source of truth for Openfy shell chrome dimensions and scroll thresholds.
enum OpenfyShellMetrics {
    static let tabBarExpandedHeight: CGFloat = 62
    static let tabBarCompactHeight: CGFloat = 48
    static let tabBarHorizontalPadding: CGFloat = Theme.Spacing.sm
    static let tabBarBottomPadding: CGFloat = 6
    static let dockTopPadding: CGFloat = Theme.Spacing.xxs
    static let miniPlayerHeight: CGFloat = 60
    static let miniPlayerGap: CGFloat = Theme.Spacing.xs
    static let miniPlayerProgressHeight: CGFloat = 2.5
    static let headerHorizontalPadding: CGFloat = Theme.Spacing.md
    static let headerExpandedVerticalPadding: CGFloat = 10
    static let headerCompactVerticalPadding: CGFloat = 6
    static let headerCompactOffset: CGFloat = 24
    static let scrollCompactionThreshold: CGFloat = 24
    static let scrollExpansionThreshold: CGFloat = 14

    /// Reserved bottom chrome height so root screens and subpages clear the dock cleanly.
    static func bottomInsetHeight(
        hasMiniPlayer: Bool,
        isCompact: Bool,
        isKeyboardVisible: Bool
    ) -> CGFloat {
        guard !isKeyboardVisible else { return 0 }
        let barHeight = (isCompact ? tabBarCompactHeight : tabBarExpandedHeight)
            + tabBarBottomPadding
            + dockTopPadding
        guard hasMiniPlayer else { return barHeight }
        return barHeight + miniPlayerGap + miniPlayerHeight
    }
}

/// Routes temporarily expand the dock without changing the source tab's scroll state.
struct OpenfyDockState: Sendable {
    private var compactTabs: Set<OpenfyTab> = []

    mutating func setCompact(_ compact: Bool, for tab: OpenfyTab) {
        if compact {
            compactTabs.insert(tab)
        } else {
            compactTabs.remove(tab)
        }
    }

    func isCompact(for tab: OpenfyTab, atRoot: Bool) -> Bool {
        atRoot && compactTabs.contains(tab)
    }
}

/// Pure scroll compaction state machine driving both the floating tab bar and page header.
struct OpenfyShellScrollState: Equatable, Sendable {
    var isTabBarCompact: Bool = false
    var isHeaderCompact: Bool = false
    private var lastOffset: CGFloat = 0
    private var accumulatedDelta: CGFloat = 0

    mutating func reset() {
        isTabBarCompact = false
        isHeaderCompact = false
        lastOffset = 0
        accumulatedDelta = 0
    }

    mutating func update(scrollOffset: CGFloat, isUserDriven: Bool = true) {
        let clampedOffset = max(0, scrollOffset)
        isHeaderCompact = clampedOffset >= OpenfyShellMetrics.headerCompactOffset

        if clampedOffset <= 4 {
            isTabBarCompact = false
            accumulatedDelta = 0
            lastOffset = clampedOffset
            return
        }

        let delta = clampedOffset - lastOffset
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
    let resetToken: Int
    let onStateChange: (Bool, Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onStateChange: onStateChange)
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
        context.coordinator.onStateChange = onStateChange
        context.coordinator.setActive(isActive, resetToken: resetToken)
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
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            onAttach?(self)
        }
    }

    @MainActor
    final class Coordinator {
        var onStateChange: (Bool, Bool) -> Void
        private var isActive = true
        private var lastResetToken = -1
        private var state = OpenfyShellScrollState()
        private var observations: [ObjectIdentifier: NSKeyValueObservation] = [:]
        private weak var trackedRoot: UIView?

        init(onStateChange: @escaping (Bool, Bool) -> Void) {
            self.onStateChange = onStateChange
        }

        func invalidate() {
            observations.values.forEach { $0.invalidate() }
            observations.removeAll()
            trackedRoot = nil
        }

        func setActive(_ active: Bool, resetToken: Int) {
            isActive = active
            if resetToken != lastResetToken {
                lastResetToken = resetToken
                let previous = state
                state.reset()
                if previous != state {
                    onStateChange(state.isTabBarCompact, state.isHeaderCompact)
                }
            }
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
                observations[id] = scrollView.observe(\.contentOffset, options: [.old, .new]) { [weak self] sv, change in
                    guard let oldOffset = change.oldValue, let newOffset = change.newValue else { return }
                    guard abs(newOffset.y - oldOffset.y) > 0.5 else { return }
                    Task { @MainActor [weak self, weak sv] in
                        guard let self, let sv, self.isActive, sv.window != nil else { return }
                        // Ignore horizontal carousels and small embedded scrollers.
                        guard sv.bounds.height >= 220 else { return }
                        let isVertical = sv.contentSize.height > sv.bounds.height + 1 || sv.alwaysBounceVertical
                        guard isVertical else { return }
                        let offset = sv.contentOffset.y + sv.adjustedContentInset.top
                        let userDriven = sv.isDragging || sv.isDecelerating
                        let previous = self.state
                        self.state.update(scrollOffset: offset, isUserDriven: userDriven)
                        if self.state.isTabBarCompact != previous.isTabBarCompact
                            || self.state.isHeaderCompact != previous.isHeaderCompact {
                            self.onStateChange(self.state.isTabBarCompact, self.state.isHeaderCompact)
                        }
                    }
                }
            }

            // Drop observers for scroll views that were removed from the view hierarchy.
            let staleIds = observations.keys.filter { !liveIdentifiers.contains($0) }
            for id in staleIds {
                observations.removeValue(forKey: id)?.invalidate()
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
