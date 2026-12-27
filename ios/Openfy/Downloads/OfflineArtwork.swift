import CryptoKit
import Foundation
import ImageIO

/// Covers saved with downloaded songs, so they are visible without a connection.
/// The library keeps the remote address; every size of a cover shares one file.
enum OfflineArtwork {
    static let maxBytes = 8 * 1024 * 1024
    private static let hosts = ["ytimg.com", "googleusercontent.com", "ggpht.com"]
    private static let directory = (try? LibraryDatabase.filesRoot())?.appendingPathComponent("covers", isDirectory: true)

    static func isAllowed(_ url: URL) -> Bool {
        guard url.scheme == "https", url.user == nil, url.port == nil, let host = url.host?.lowercased() else { return false }
        return hosts.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    /// Google renditions differ only in their size suffix and ytimg ones in their file name.
    static func name(for source: String) -> String {
        let key = ArtworkUrls.identity(ArtworkUrls.large(source))
        return SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined() + ".jpg"
    }

    private static func file(for source: String, in directory: URL?) -> URL? {
        guard source.hasPrefix("https://") else { return nil }
        return directory?.appendingPathComponent(name(for: source))
    }

    static func data(for source: String, in directory: URL? = directory) -> Data? {
        file(for: source, in: directory).flatMap { try? Data(contentsOf: $0, options: .mappedIfSafe) }
    }

    /// Saves the largest rendition available. A failure never affects the download.
    static func save(_ source: String, in directory: URL? = directory, session: URLSession = .shared) async {
        guard let directory, let file = file(for: source, in: directory),
              !FileManager.default.fileExists(atPath: file.path) else { return }
        let large = ArtworkUrls.large(source)
        var tried = Set<String>()
        for address in [large, ArtworkUrls.fallback(large), source].compactMap({ $0 }) where tried.insert(address).inserted {
            guard let url = URL(string: address), isAllowed(url),
                  let (data, response) = try? await session.data(from: url),
                  (response as? HTTPURLResponse)?.statusCode == 200, response.url.map(isAllowed) == true,
                  data.count <= maxBytes,
                  let image = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(image) > 0 else { continue }
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
            return
        }
    }

    /// Deletes the covers that no remaining download uses.
    static func prune(keeping sources: [String], in directory: URL? = directory) {
        guard let directory,
              let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
        let keep = Set(sources.map(name(for:)))
        for file in files where !keep.contains(file.lastPathComponent) { try? FileManager.default.removeItem(at: file) }
    }
}
