import Foundation
import GRDB

/// Isolated data for simulator screenshots; never enabled in a normal launch.
@MainActor
final class ScreenshotFixtures {
    static var active: Bool {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "-openfyScreenshots"), index + 1 < args.count else { return false }
        return args[index + 1] == "YES"
    }

    static let mixScene: (layout: MixScene.Arrangement, progress: Double)? = {
        let args = ProcessInfo.processInfo.arguments
        guard active, let i = args.firstIndex(of: "-openfyMixScene"), i + 1 < args.count else { return nil }
        let parts = args[i + 1].split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let layout = MixScene.Arrangement(rawValue: String(parts[0])),
              let progress = Double(parts[1]), (0...1).contains(progress) else { return nil }
        return (layout, progress)
    }()

    let defaults: UserDefaults
    let filesRoot: URL
    var sessionStore: PlaybackSessionStore { PlaybackSessionStore(defaults: defaults) }

    init() {
        let suite = "app.openfy.screenshots.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)!
        filesRoot = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        try? FileManager.default.createDirectory(at: filesRoot, withIntermediateDirectories: true)
        let args = ProcessInfo.processInfo.arguments
        func argument(_ key: String, fallback: String) -> String {
            guard let i = args.firstIndex(of: key), i + 1 < args.count else { return fallback }
            return args[i + 1]
        }
        let theme = ThemeStore(defaults: defaults)
        theme.select(style: ThemeStyle(rawValue: argument("-openfyTheme", fallback: "glass")) ?? .glass)
        theme.select(mode: ThemeMode(rawValue: argument("-openfyMode", fallback: "light")) ?? .light)
        let recent = RecentSearchesStore(defaults: defaults)
        ["The Weeknd", "Bad Bunny", "Junior H"].forEach { recent.record($0) }
    }

    func seed(library: LibraryRepository, database: LibraryDatabase) {
        let catalog: [(String, String, String)] = [
            ("Blinding Lights", "The Weeknd", "4NRXx6U8ABQ"),
            ("Tit\u{00ED} Me Pregunt\u{00F3}", "Bad Bunny", "Cr8K88UcO0s"),
            ("Ojitos Lindos", "Bad Bunny", "Dwij-bHkwL0"),
            ("Classy 101", "Feid", "K9KfHkH3P2M"),
            ("Flowers", "Miley Cyrus", "G7KNmW9a75Y"),
            ("As It Was", "Harry Styles", "H5v3kku4y6Q"),
            ("Starboy", "The Weeknd", "34Na4j8AVgA"),
            ("La Bachata", "Manuel Turizo", "wlS6Ix7mA0w"),
            ("Despech\u{00E1}", "ROSAL\u{00CD}A", "5g2hT4GmAGU"),
            ("Vampire", "Olivia Rodrigo", "RlPNh_PBZb4"),
            ("Flower In A Hurricane [From GTAVI: Original Score]", "Tangerine Dream", "dQw4w9WgXcQ"),
            ("Save Your Tears", "The Weeknd", "XXYlFuWEuKI"),
            ("Levitating", "Dua Lipa", "TUVcZfQe-Kw"),
            ("Watermelon Sugar", "Harry Styles", "E07s5ZYygMg"),
            ("Haw\u{00E1}i", "Maluma", "pK060iUFWXg"),
            ("Provenza", "Karol G", "ca48oMV59LU"),
            ("La Canci\u{00F3}n", "J Balvin", "uC6x8XU0X0U"),
            ("Ella Baila Sola", "Eslabon Armado", "lZiaYpD9ZrI"),
            ("Luna", "Feid", "jRv_3Z0iU0Y"),
            ("Un x100to", "Grupo Frontera", "IHW9s5miC9M"),
            ("Todo de Ti", "Rauw Alejandro", "CFPLIaMpGrY"),
            ("D\u{00E1}kiti", "Bad Bunny", "TmKh7lAwnBI"),
            ("La Curiosidad", "Jay Wheeler", "g8YkArD1fJM"),
            ("Bichota", "Karol G", "QaXhVryxVBk"),
            ("Tusa", "Karol G", "tbneQDc2H3I"),
            ("Mon Amour", "zzoilo", "_gYjh863j4g"),
            ("Heat Waves", "Glass Animals", "mRD0-GxqHVo"),
            ("Stay", "The Kid LAROI", "kTJczUoc26U"),
            ("Golden", "Harry Styles", "P3cffdsEXXw"),
            ("Houdini", "Dua Lipa", "suAR1PYFNYA")
        ]
        do {
            var tracks: [Track] = []
            var ids: [String] = []
            for (index, item) in catalog.enumerated() {
                let song = YouTubeSong(videoId: item.2, title: item.0, artists: [item.1], album: "Favoritas", artwork: "https://i.ytimg.com/vi/\(item.2)/hqdefault.jpg", duration: 210 + Double(index))
                let record = try library.saveRemote(song)
                if index % 3 == 0 { try library.toggleFavorite(id: record.id) }
                ids.append(record.id)
                tracks.append(Track(song: song))
            }
            _ = try library.createPlaylist(id: "screenshot-gym", name: "GYM", songIds: Array(ids.prefix(12)))
            _ = try library.createPlaylist(id: "screenshot-manejar", name: "Para manejar", songIds: Array(ids.suffix(12)))
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = "yyyy-MM-dd"
            try database.writer.write { db in
                for day in 0..<30 {
                    let date = Date().addingTimeInterval(Double(-day * 86400))
                    let songId = ids[day % ids.count]
                    try db.execute(sql: "INSERT INTO listening (id, songId, day, listenedMs, plays, lastPlayedAt) VALUES (?, ?, ?, ?, ?, ?)", arguments: ["fixture-\(day)", songId, formatter.string(from: date), 180000, 1 + day % 5, Int64(date.timeIntervalSince1970 * 1000)])
                }
            }
            let longTitle = ProcessInfo.processInfo.arguments.contains("-openfyScreenshotLongTitle")
            sessionStore.save(PlaybackSession(queue: Array(tracks.prefix(11)), index: longTitle ? 10 : 0, position: 42))
        } catch {
            fatalError("Could not seed screenshot fixtures: \(error)")
        }
    }
}
