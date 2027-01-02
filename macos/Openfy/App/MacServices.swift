import Foundation

/// What only the Mac adds to `AppServices`. One instance for the process.
@MainActor
final class MacServices {
    static let shared = MacServices(services: .shared)

    let services: AppServices
    let navigation = MacNavigation()
    let social: SocialModel
    let link: LinkModel
    let local: LocalPlayback
    let intent: PlaybackIntent
    /// Set by the shell when the app starts.
    var windows: (any MacWindows)?
    private let macDriver: MacLinkDriver?

    init(services: AppServices, driver: (any LinkDriver)? = nil) {
        self.services = services
        social = SocialModel(services: services)
        let local = LocalPlayback(playback: services.playback, library: services.library,
                                  musicVideo: services.musicVideo, controlsVolume: true)
        let link: LinkModel
        if let driver {
            macDriver = nil
            link = LinkModel(driver: driver)
        } else {
            let mac = MacLinkDriver(services: services, local: local)
            // The Mac discovers its own service on the network and must never offer to pair with itself.
            mac.onServiceId = { [weak sync = services.sync] in sync?.localServiceId = $0 }
            macDriver = mac
            link = LinkModel(driver: mac)
        }
        self.link = link
        self.local = local
        intent = PlaybackIntent(link: link, localState: { local.state }, localPosition: { local.position },
                                localAction: { local.perform($0) })
        intent.receiveChoices(from: services.playback)
        navigation.social = social
        social.statusChanged = { DiscordPresence.shared.privacyChanged() }
    }

    func start() {
        guard !ScreenshotFixtures.active, NSClassFromString("XCTestCase") == nil else { return }
        link.start()
        social.start()
    }

    func close() {
        intent.stop()
        link.stop()
        social.stop()
    }

    /// Lets the server withdraw from the network and close its connections before the process ends.
    func finishShutdown() async {
        close()
        await macDriver?.finishShutdown()
    }
}
