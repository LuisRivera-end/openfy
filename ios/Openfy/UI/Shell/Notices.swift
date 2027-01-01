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
    @ObservationIgnored private var failureDismissal: Task<Void, Never>?

    /// An action that failed. It stays until it is retried, closed or replaced.
    struct Failure: Identifiable {
        let id: Int
        let operation: String
        let reason: AlertReason
        let customKey: String?
        let retry: (() -> Void)?

        init(
            id: Int,
            operation: String,
            reason: AlertReason,
            customKey: String? = nil,
            retry: (() -> Void)?
        ) {
            self.id = id
            self.operation = operation
            self.reason = reason
            self.customKey = customKey
            self.retry = retry
        }

        var message: String { text(locale: Alerts.locale) }

        var actionTitleKey: LocalizedStringKey {
            reason.action == .refresh ? "Actualizar" : "Reintentar"
        }

        func text(locale: Locale) -> String {
            if let customKey {
                return AppearancePreferences.localized(customKey, locale: locale)
            }
            return Alerts.text(operation, reason, locale: locale)
        }
    }

    private(set) var failure: Failure?

    deinit {
        dismissal?.cancel()
        failureDismissal?.cancel()
    }

    /// `operation` is one of `Alerts.operations`. Retry only appears when the reason allows it.
    func fail(_ operation: String, _ failure: AlertFailure, retry: (() -> Void)? = nil) {
        dismissal?.cancel()
        dismissal = nil
        current = nil
        failureDismissal?.cancel()
        failureDismissal = nil

        lastID += 1
        let reason = Alerts.classify(failure)
        let item = Failure(
            id: lastID,
            operation: operation,
            reason: reason,
            retry: reason.action == .none ? nil : retry
        )
        self.failure = item
        PlatformFeedback.announce(item.message)
        scheduleFailureDismissal(for: item, severity: reason.severity)
    }

    /// Surfaces an Openfy Link error using the catalog keys from `alerts.md` / `openfy-link-design.md`.
    func failLink(
        _ linkFailure: LinkFailure?,
        fallbackKey: String = "errors.linkUnavailable",
        retry: (() -> Void)? = nil
    ) {
        dismissal?.cancel()
        dismissal = nil
        current = nil
        failureDismissal?.cancel()
        failureDismissal = nil

        let key: String
        let reason: AlertReason
        let allowsRetry: Bool
        switch linkFailure {
        case .unavailable:
            key = "errors.linkUnavailable"
            reason = .pcUnavailable
            allowsRetry = true
        case .rejected:
            key = "errors.linkRejected"
            reason = .permission
            allowsRetry = false
        case .suspended:
            key = "errors.linkSuspended"
            reason = .pcUnavailable
            allowsRetry = true
        case .fileOnOtherDevice:
            key = "errors.fileOnOtherDevice"
            reason = .unavailable
            allowsRetry = false
        case .noSpace:
            key = "errors.linkNoSpace"
            reason = .noSpace
            allowsRetry = false
        case .staleQueue:
            key = "alerts.reasons.conflict"
            reason = .conflict
            allowsRetry = true
        case .limit:
            key = "alerts.reasons.rateLimited"
            reason = .rateLimited
            allowsRetry = false
        case .invalid:
            key = "alerts.reasons.unknown"
            reason = .unknown
            allowsRetry = false
        case nil:
            key = fallbackKey
            reason = .unknown
            allowsRetry = true
        }

        lastID += 1
        let item = Failure(
            id: lastID,
            operation: "sync",
            reason: reason,
            customKey: key,
            retry: allowsRetry ? retry : nil
        )
        self.failure = item
        PlatformFeedback.announce(item.message)
        scheduleFailureDismissal(for: item, severity: reason.severity)
    }

    func dismissFailure() {
        failureDismissal?.cancel()
        failureDismissal = nil
        failure = nil
    }

    func show(_ notice: OpenfyNotice) {
        failureDismissal?.cancel()
        failureDismissal = nil
        failure = nil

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

    private func scheduleFailureDismissal(for item: Failure, severity: AlertSeverity) {
        guard let durationMs = Alerts.duration(severity, hasAction: item.retry != nil) else { return }
        let targetID = item.id
        failureDismissal = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(durationMs)) } catch { return }
            guard let self, !Task.isCancelled, self.failure?.id == targetID else { return }
            self.failure = nil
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
        return Text(verbatim: text)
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

/// Draws a non-playback action failure from `NoticeCenter.shared.failure` with optional Retry.
struct ActionFailureCard: View {
    @Environment(\.openfyColors) private var colors
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let item = NoticeCenter.shared.failure
        ZStack {
            if let item {
                card(for: item)
                    .id(item.id)
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: item?.id)
    }

    private func card(for item: NoticeCenter.Failure) -> some View {
        let shape = RoundedRectangle(cornerRadius: colors.radii.card, style: .continuous)
        let text = item.text(locale: locale)
        return VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
            HStack(alignment: .top, spacing: Theme.Spacing.xs) {
                Image(systemName: "exclamationmark.circle")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(colors.danger)
                    .accessibilityHidden(true)
                Text(verbatim: text)
                    .openfyFont(.bodyMedium)
                    .foregroundStyle(colors.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack(spacing: Theme.Spacing.md) {
                Spacer(minLength: 0)
                Button {
                    NoticeCenter.shared.dismissFailure()
                } label: {
                    actionLabel("Cerrar")
                }
                .foregroundStyle(colors.secondaryForeground)

                if let retry = item.retry {
                    Button {
                        NoticeCenter.shared.dismissFailure()
                        retry()
                    } label: {
                        actionLabel(item.actionTitleKey)
                    }
                    .foregroundStyle(colors.accentText)
                }
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.top, Theme.Spacing.sm)
        .openfyShellChrome(shape, interactive: true)
        .padding(.horizontal, Theme.Spacing.md)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("openfy.notice.failureCard")
    }

    private func actionLabel(_ key: LocalizedStringKey) -> some View {
        Text(key)
            .openfyFont(.bodyMedium)
            .fontWeight(.semibold)
            .frame(minWidth: Theme.Size.minTouchTarget, minHeight: Theme.Size.minTouchTarget)
            .contentShape(Rectangle())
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
                #if os(iOS)
                ActionFailureCard()
                #endif
                NoticeBanner(edge: edge)
            }
            .padding(edge == .top ? .top : .bottom, inset)
        }
    }
}
