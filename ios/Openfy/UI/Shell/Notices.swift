import SwiftUI

@MainActor
enum Haptics {
    static func light() {
        PlatformFeedback.impact()
    }
}

/// Short confirmations for actions whose result is otherwise invisible.
enum OpenfyNotice: Equatable, Sendable {
    case playingNext(Int)
    case queued(Int)
    case removedFromPlaylist
    case addedToPlaylist(String)
    case imported(Int)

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
        case let .imported(count):
            return count == 1 ? "alerts.success.imported_one" : "alerts.success.imported_other"
        }
    }

    func text(locale: Locale) -> String {
        let format = AppearancePreferences.localized(key, locale: locale)
        switch self {
        case let .playingNext(count), let .queued(count), let .imported(count):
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

    /// An action that failed. It stays until it is retried, closed or replaced.
    struct Failure: Identifiable {
        let id: Int
        let operation: String
        let reason: AlertReason
        let retry: (() -> Void)?
        var message: String { Alerts.text(operation, reason) }
    }

    private(set) var failure: Failure?

    /// `operation` is one of `Alerts.operations`. Retry only appears when the reason allows it.
    func fail(_ operation: String, _ failure: AlertFailure, retry: (() -> Void)? = nil) {
        lastID += 1
        let reason = Alerts.classify(failure)
        let item = Failure(id: lastID, operation: operation, reason: reason, retry: reason.action == .none ? nil : retry)
        self.failure = item
        PlatformFeedback.announce(item.message)
    }

    func dismissFailure() { failure = nil }

    func show(_ notice: OpenfyNotice) {
        lastID += 1
        current = Item(id: lastID, notice: notice)
        Haptics.light()
        dismissal?.cancel()
        dismissal = Task { [weak self] in
            // Announce after the menu that triggered the action has closed.
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            self?.announce(notice)
            do { try await Task.sleep(for: .milliseconds((Alerts.duration(.success, hasAction: false) ?? 4000) - 500)) } catch { return }
            self?.current = nil
        }
    }

    private func announce(_ notice: OpenfyNotice) {
        PlatformFeedback.announce(notice.text(locale: Alerts.locale))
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

/// Why the song stopped, with Retry when it can help. It stays until the song plays again or it is closed.
struct PlaybackFailureCard: View {
    @EnvironmentObject private var playback: PlaybackController
    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var closed: String?
    @State private var online = NetworkReachability.shared.isOnline

    private var message: String? {
        if case let .failed(message) = playback.status { return message }
        return nil
    }

    var body: some View {
        ZStack {
            if let message, closed != message {
                card(message).transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: message)
        .onChange(of: playback.status) { _, status in
            online = NetworkReachability.shared.isOnline
            if case .failed = status { return }
            closed = nil
        }
        .onReceive(NotificationCenter.default.publisher(for: .openfyNetworkBecameOnline)) { _ in online = true }
    }

    private func card(_ message: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: colors.radii.card, style: .continuous)
        return VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
            Label(message, systemImage: "exclamationmark.circle")
                .openfyFont(.bodyMedium)
                .foregroundStyle(colors.text)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: Theme.Spacing.md) {
                Spacer(minLength: 0)
                Button { closed = message } label: { actionLabel("Cerrar") }
                    .foregroundStyle(colors.secondaryForeground)
                if Alerts.playbackRetry(recovery: playback.recoveryAction, online: online) {
                    Button { playback.play() } label: { actionLabel("Reintentar") }
                        .foregroundStyle(colors.accentText)
                }
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.top, Theme.Spacing.sm)
        .openfyShellChrome(shape)
        .padding(.horizontal, Theme.Spacing.md)
        .accessibilityElement(children: .contain)
    }

    private func actionLabel(_ key: LocalizedStringKey) -> some View {
        Text(key)
            .openfyFont(.bodyMedium)
            .fontWeight(.semibold)
            .frame(minWidth: Theme.Size.minTouchTarget, minHeight: Theme.Size.minTouchTarget)
            .contentShape(Rectangle())
    }
}

/// Its own view, so the root does not redraw on every play and pause.
struct PlaybackFailureAnnouncer: View {
    @EnvironmentObject private var playback: PlaybackController

    var body: some View {
        Color.clear
            .accessibilityHidden(true)
            .onChange(of: playback.status) { _, status in
                if case let .failed(message) = status {
                    PlatformFeedback.announce(message)
                }
            }
    }
}

extension View {
    /// Draws the current notice above this view without taking its touches. `failures` adds the card of a stopped song.
    func noticeOverlay(edge: VerticalEdge = .bottom, inset: CGFloat = Theme.Spacing.md, failures: Bool = false) -> some View {
        overlay(alignment: edge == .top ? .top : .bottom) {
            VStack(spacing: Theme.Spacing.xs) {
                if failures { PlaybackFailureCard() }
                NoticeBanner(edge: edge)
            }
            .padding(edge == .top ? .top : .bottom, inset)
        }
    }
}
