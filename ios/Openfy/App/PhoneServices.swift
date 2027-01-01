#if os(iOS)
import Foundation

/// What only the iPhone adds to `AppServices`: Openfy Link with the Mac. One instance for the process.
@MainActor
final class PhoneServices {
    static let shared = PhoneServices(services: .shared)

    let link: LinkModel
    let intent: PlaybackIntent
    let driver: PhoneLinkDriver

    init(services: AppServices) {
        let driver = PhoneLinkDriver(services: services)
        let link = LinkModel(driver: driver)
        self.driver = driver
        self.link = link
        intent = driver.makeIntent(link: link)
        intent.receiveChoices(from: services.playback)
    }

    /// Also runs when CarPlay or a Shortcut opens the app without a window.
    func start() {
        guard !ScreenshotFixtures.active, NSClassFromString("XCTestCase") == nil else { return }
        link.start()
    }

    /// `openfy://pair` only fills in the comparison screen. Nothing is linked until the person confirms.
    func open(_ url: URL) { PairURL.open(url, with: driver) }
}
#endif
