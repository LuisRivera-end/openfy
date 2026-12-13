import Foundation

/// Port of shared/utils/artwork.ts and Android ui/ArtworkUrls.kt, pinned by
/// tests/fixtures/artwork-contract.json.
enum ArtworkUrls {
    private static let box = try! NSRegularExpression(pattern: "=w(\\d+)-h(\\d+)(?=-|$)")
    private static let square = try! NSRegularExpression(pattern: "=s\\d+(?=-|$)")
    private static let video = try! NSRegularExpression(pattern: "^/vi(?:_webp)?/([A-Za-z0-9_-]{11})/([A-Za-z0-9_]+)\\.(?:jpg|webp)$")

    /// Provider URL for a square rendition of about `px` pixels; local paths and unknown hosts are returned unchanged.
    static func sized(_ source: String?, px: Int) -> String? {
        guard let source else { return nil }
        guard let url = httpsURL(source) else { return source }
        let size = px <= 128 ? 128 : px <= 256 ? 256 : px <= 512 ? 512 : 1024
        if isGoogle(url) { return googleSquare(source, size: size) }
        guard let id = videoThumbnail(url)?.id else { return source }
        let name = size <= 256 ? "mqdefault" : size <= 512 ? "hqdefault" : "maxresdefault"
        return thumbnail(id, name)
    }

    /// Largest useful rendition (port of largeArtworkUrl).
    static func large(_ source: String) -> String {
        guard let url = httpsURL(source) else { return source }
        if isGoogle(url) {
            if let match = box.firstMatch(in: source, range: NSRange(source.startIndex..., in: source)),
               let width = Double(group(match, 1, in: source)), let height = Double(group(match, 2, in: source)),
               width > 0, width >= 1.5 * height,
               let range = Range(match.range, in: source) {
                return source.replacingCharacters(in: range, with: "=w2048-h\(Int((2048 * height / width).rounded()))")
            }
            return googleSquare(source, size: 1024)
        }
        guard let id = videoThumbnail(url)?.id else { return source }
        return thumbnail(id, "maxresdefault")
    }

    /// Next URL to try when `failed` could not be loaded (maxresdefault → hqdefault for ytimg), or nil.
    static func fallback(_ failed: String) -> String? {
        guard let url = httpsURL(failed), let match = videoThumbnail(url), match.name == "maxresdefault" else { return nil }
        return thumbnail(match.id, "hqdefault")
    }

    /// Port of artworkIdentity: same identity regardless of size suffix.
    static func identity(_ source: String) -> String {
        guard source.hasPrefix("https://") else { return source }
        return replaceFirst(square, in: replaceFirst(box, in: source, with: "=wSIZE-hSIZE"), with: "=sSIZE")
    }

    private static func httpsURL(_ source: String) -> URLComponents? {
        guard source.hasPrefix("https://") else { return nil }
        return URLComponents(string: source)
    }

    private static func googleSquare(_ source: String, size: Int) -> String {
        replaceFirst(square, in: replaceFirst(box, in: source, with: "=w\(size)-h\(size)"), with: "=s\(size)")
    }

    private static func isHost(_ url: URLComponents, _ domain: String) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return host == domain || host.hasSuffix("." + domain)
    }

    private static func isGoogle(_ url: URLComponents) -> Bool {
        isHost(url, "googleusercontent.com") || isHost(url, "ggpht.com")
    }

    private static func videoThumbnail(_ url: URLComponents) -> (id: String, name: String)? {
        guard isHost(url, "ytimg.com") else { return nil }
        let path = url.percentEncodedPath
        guard let match = video.firstMatch(in: path, range: NSRange(path.startIndex..., in: path)) else { return nil }
        return (group(match, 1, in: path), group(match, 2, in: path))
    }

    private static func thumbnail(_ id: String, _ name: String) -> String {
        "https://i.ytimg.com/vi/\(id)/\(name).jpg"
    }

    private static func group(_ match: NSTextCheckingResult, _ index: Int, in text: String) -> String {
        guard let range = Range(match.range(at: index), in: text) else { return "" }
        return String(text[range])
    }

    private static func replaceFirst(_ expression: NSRegularExpression, in text: String, with template: String) -> String {
        guard let match = expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range, in: text)
        else { return text }
        return text.replacingCharacters(in: range, with: template)
    }
}
