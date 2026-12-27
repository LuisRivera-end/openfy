import Foundation

enum SettingsPage: String, CaseIterable, Hashable, Sendable {
    case appearance, playback, equalizer, lyrics, library, downloads, devices, scenes, mac, shortcuts, updates, contact, about
}

/// Windows of the app. Only `MacServices` holds the instance, and only it is asked to open one.
@MainActor
protocol MacWindows: AnyObject {
    func showMain()
    func toggleMiniPlayer()
    func openBigPicture()
    func closeBigPicture()
    func openRecap(_ periodId: String)
    func openSettings(_ page: SettingsPage?)
}
