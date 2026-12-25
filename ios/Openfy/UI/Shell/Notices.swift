import SwiftUI
import UIKit

@MainActor
enum Haptics {
    static func light() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
}

/// Short confirmations for actions whose result is otherwise invisible.
enum OpenfyNotice: Equatable, Sendable {
    case playingNext(Int)
    case queued(Int)
    case removedFromPlaylist
    case addedToPlaylist(String)

    /// "Añadir a la cola" always reports the queue, even when the preference inserts songs next.
    static func enqueued(count: Int, next: Bool) -> OpenfyNotice? {
        guard count > 0 else { return nil }
        return next ? .playingNext(count) : .queued(count)
    }

    var key: String {
        switch self {
        case let .playingNext(count):
            return count == 1 ? "Sonará a continuación" : "%lld canciones sonarán a continuación"
        case let .queued(count):
            return count == 1 ? "Añadida a la cola" : "%lld canciones añadidas a la cola"
        case .removedFromPlaylist:
            return "Quitada de esta playlist"
        case .addedToPlaylist:
            return "Añadida a %@"
        }
    }

    func text(locale: Locale) -> String {
        let format = AppearancePreferences.localized(key, locale: locale)
        switch self {
        case let .playingNext(count), let .queued(count):
            return count == 1 ? format : String(format: format, count)
        case .removedFromPlaylist:
            return format
        case let .addedToPlaylist(name):
            return String(format: format, name)
        }
    }
}

/// One notice for the whole app. The shell, the player and Big Picture each draw it,
/// because a full-screen cover hides whatever its presenter shows.
@MainActor
@Observable
final class NoticeCenter {
    static let shared = NoticeCenter()

    struct Item: Equatable {
        let id: Int
        let notice: OpenfyNotice
    }

    private(set) var current: Item?
    @ObservationIgnored private var lastID = 0
    @ObservationIgnored private var dismissal: Task<Void, Never>?

    func show(_ notice: OpenfyNotice) {
        lastID += 1
        current = Item(id: lastID, notice: notice)
        Haptics.light()
        dismissal?.cancel()
        dismissal = Task { [weak self] in
            // Announce after the menu that triggered the action has closed.
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            self?.announce(notice)
            do { try await Task.sleep(for: .milliseconds(1900)) } catch { return }
            self?.current = nil
        }
    }

    private func announce(_ notice: OpenfyNotice) {
        let language = UserDefaults.standard.string(forKey: "openfy.language") ?? "system"
        let locale = AppearancePreferences.locale(language, system: .autoupdatingCurrent)
        UIAccessibility.post(notification: .announcement, argument: notice.text(locale: locale))
    }
}

/// Queue changes the user asked for. Internal queue edits call `addToQueue` and `playNext` directly.
extension PlaybackController {
    func userAddToQueue(_ tracks: [Track]) {
        addToQueue(tracks)
        if let notice = OpenfyNotice.enqueued(count: tracks.count, next: false) {
            NoticeCenter.shared.show(notice)
        }
    }

    func userPlayNext(_ tracks: [Track]) {
        playNext(tracks)
        if let notice = OpenfyNotice.enqueued(count: tracks.count, next: true) {
            NoticeCenter.shared.show(notice)
        }
    }
}

private struct NoticeBanner: View {
    let edge: VerticalEdge

    @Environment(\.openfyColors) private var colors
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var transition: AnyTransition {
        reduceMotion
            ? .opacity
            : .move(edge: edge == .top ? .top : .bottom).combined(with: .opacity)
    }

    var body: some View {
        let item = NoticeCenter.shared.current
        ZStack {
            if let item {
                label(item.notice.text(locale: locale))
                    .id(item.id)
                    .transition(transition)
            }
        }
        .animation(.easeOut(duration: 0.2), value: item)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func label(_ text: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: colors.radii.control, style: .continuous)
        return Text(text)
            .openfyFont(.bodyMedium)
            .foregroundStyle(colors.text)
            .multilineTextAlignment(.center)
            .lineLimit(3)
            .padding(.horizontal, Theme.Spacing.md)
            .padding(.vertical, Theme.Spacing.sm)
            .openfyShellChrome(shape)
            .padding(.horizontal, Theme.Spacing.md)
    }
}

extension View {
    /// Draws the current notice above this view without taking its touches.
    func noticeOverlay(edge: VerticalEdge = .bottom, inset: CGFloat = Theme.Spacing.md) -> some View {
        overlay(alignment: edge == .top ? .top : .bottom) {
            NoticeBanner(edge: edge)
                .padding(edge == .top ? .top : .bottom, inset)
        }
    }
}
