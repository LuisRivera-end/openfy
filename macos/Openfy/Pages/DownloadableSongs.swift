/// The songs of a list that can still be downloaded. Pages ask for them every time they are redrawn, and walking
/// thousands of songs on the main thread each time blocks it. Comparing an unchanged list is immediate.
final class DownloadableSongs<Item: Equatable> {
    private var items: [Item] = []
    private var downloads: [String: DownloadRecord] = [:]
    private var result: [SongRecord] = []

    func callAsFunction(_ items: [Item], downloads: [String: DownloadRecord], song: (Item) -> SongRecord) -> [SongRecord] {
        if items != self.items || downloads != self.downloads {
            self.items = items
            self.downloads = downloads
            result = CollectionRules.downloadableSongs(items.map(song), downloads: downloads)
        }
        return result
    }
}
