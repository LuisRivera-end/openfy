import Foundation

/// What only the Mac adds to `AppServices`. One instance for the process.
@MainActor
final class MacServices {
    static let shared = MacServices(services: .shared)

    let services: AppServices
    let navigation = MacNavigation()
    let link: LinkModel
    let local: LocalPlayback
    let intent: PlaybackIntent
    /// Set by the shell when the app starts.
    var windows: (any MacWindows)?

    init(services: AppServices, driver: (any LinkDriver)? = nil) {
        self.services = services
        let link = LinkModel(driver: driver ?? IdleLinkDriver())
        let local = LocalPlayback(playback: services.playback, library: services.library,
                                  musicVideo: services.musicVideo, controlsVolume: true)
        self.link = link
        self.local = local
        intent = PlaybackIntent(link: link, localState: { local.state }, localPosition: { local.position },
                                localAction: { local.perform($0) })
    }

    func close() {
        intent.stop()
        link.stop()
    }
}

/// Stands in until block C4 connects `MacLinkDriver`: no devices and no network.
@MainActor
private final class IdleLinkDriver: LinkDriver {
    var onEvent: ((LinkDriverEvent) -> Void)?
    func start() {}
    func stop() {}
    func send(_ command: RemoteCommand, to peer: LinkPeer) async -> CommandResult { .unavailable }
    func handoff(from source: LinkPeer?, to target: LinkPeer?) async throws { throw LinkFailure.unavailable }
    func answerPairing(_ accepted: Bool) {}
    func cancelPairing() {}
    func startImport(_ parts: Set<ImportPart>) async {}
    func cancelImport() {}
    func unlink(_ peer: LinkPeer) async {}
}
