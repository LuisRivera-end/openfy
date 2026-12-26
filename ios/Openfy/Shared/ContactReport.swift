import Foundation

typealias ContactLine = (label: String, value: String)

/// Contact email rules (bug report and suggestion). Pinned by tests/fixtures/contact-report-contract.json.
enum ContactReport {
    static let address = "leliezerrivera@gmail.com"
    static let maxMailto = 1900
    static let maxLogChars = 256 * 1024
    private static let maxErrors = 5
    private static let maxErrorChars = 160

    /// The subject stays in Spanish in every language so the recipient can filter it.
    static let platforms = ["Web", "PWA", "Windows", "Android", "iOS", "macOS"]
    static let areas: [(id: String, label: String)] = [
        ("playback", "Reproducción"), ("downloads", "Descargas"), ("lyrics", "Letras"), ("mixup", "Mixup"),
        ("sync", "Sincronización"), ("search", "Búsqueda"), ("appearance", "Apariencia"),
        ("updates", "Actualizaciones"), ("other", "Otro"),
    ]
    static let frequencies = ["always", "sometimes", "once"]

    private static let redactions: [(NSRegularExpression, String)] = [
        (#"https?://[^\s"'<>)\]\\]*googlevideo\.com[^\s"'<>)\]\\]*"#, "https://<googlevideo>"),
        (#"(https?://)[^\s/@"'<>\\]+@"#, "$1"),
        (#"(https?://[^\s"'<>)\]?#\\]+)[?#](?!<)[^\s"'<>)\]\\]*"#, "$1?<redacted>"),
        (#"Bearer[ \t]+[A-Za-z0-9._~+/=-]+"#, "Bearer <redacted>"),
        (#"\b(sig|signature|token|key|password|secret|cookie|authorization)(["\\]*[ \t]*[=:][ \t]*["\\]*)[^\s&,;"'<>)\]\\}]+"#, "$1$2<redacted>"),
        (#"[A-Z0-9._%+-]+@[A-Z0-9-]+(?:\.[A-Z0-9-]+)*\.[A-Z]{2,}\b"#, "<email>"),
        (#"((?:[A-Z]:)?[\\/]+(?:Users|home)[\\/]+)(?:[^\\/"'\r\n:<>|]+(?=[\\/])|[^\\/\s"':<>|]+)"#, "$1<user>"),
        (#"\b[A-Z0-9-]+(?:\.[A-Z0-9-]+)*\.(?:ts\.net|local)\b"#, "<host>"),
        (#"(?<![\d.])(?!127\.0\.0\.1(?!\d))(?:(?:25[0-5]|2[0-4][0-9]|1?[0-9]?[0-9])\.){3}(?:25[0-5]|2[0-4][0-9]|1?[0-9]?[0-9])(?![\d.]*\d)"#, "<ip>"),
        (#"(?<![\w:])(?:fe80|f[cd][0-9a-f]{2}|2[0-9a-f]{3}):[0-9a-f:]*[0-9a-f](?:%\w+)?"#, "<ip>"),
    ].map { pattern, template in
        // The patterns are literals covered by the contract test.
        (try! NSRegularExpression(pattern: pattern, options: .caseInsensitive), template)
    }

    /// Removes signed links, credentials, addresses and the account name from a log.
    static func redact(_ text: String) -> String {
        redactions.reduce(text) { result, rule in
            rule.0.stringByReplacingMatches(in: result, range: NSRange(location: 0, length: (result as NSString).length), withTemplate: rule.1)
        }
    }

    static func subject(bug: Bool, area: String, platform: String, version: String, build: String) -> String {
        let label = areas.first { $0.id == area }?.label ?? area
        return "[Openfy] " + (bug ? "Error · \(label)" : "Mejora") + " · \(platform) \(version) (\(build))"
    }

    private static func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Answers under their questions; unanswered questions are left out.
    static func message(_ fields: [ContactLine]) -> String {
        fields.filter { !trimmed($0.value).isEmpty }.map { "\($0.label)\n\(trimmed($0.value))" }.joined(separator: "\n\n")
    }

    private static func technicalText(_ lines: [ContactLine]) -> String {
        lines.filter { !trimmed($0.value).isEmpty }.map { "\($0.label): \(trimmed($0.value))" }.joined(separator: "\n")
    }

    /// Keeps the end of a long log, starting on a whole line.
    static func tail(_ text: String, limit: Int = maxLogChars) -> String {
        let source = text as NSString
        guard source.length > limit else { return text }
        let end = source.substring(from: source.length - limit) as NSString
        let line = end.range(of: "\n", options: .literal)
        return line.location == NSNotFound ? end as String : end.substring(from: line.location + 1)
    }

    /// The last failures of a log, for the summary inside the email.
    static func recentErrors(_ text: String) -> [String] {
        text.components(separatedBy: .newlines)
            .filter { $0.contains(#""outcome":"failed""#) || $0.range(of: #" [EW]/[\w.]+: "#, options: .regularExpression) != nil }
            .suffix(maxErrors)
            .map { prefix(redact(trimmed($0)), maxErrorChars) }
    }

    /// Cuts by Unicode scalar, like the other platforms.
    private static func prefix(_ text: String, _ count: Int) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.prefix(count)))
    }

    private static func join(_ blocks: [String]) -> String { blocks.filter { !$0.isEmpty }.joined(separator: "\n\n") }

    /// The attached file.
    static func report(subject: String, message: String, technical: [ContactLine], logs: [ContactLine]) -> String {
        let sections = logs.map { log -> String in
            let text = trimmed(log.value)
            return "--- \(log.label) ---\n\(text.isEmpty ? "-" : text)"
        }
        return join([subject, message, technicalText(technical)] + sections) + "\n"
    }

    /// The text of the email.
    static func body(message: String, technical: [ContactLine], errors: [String]) -> String {
        join([message, technicalText(technical), errors.joined(separator: "\n")])
    }

    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
    private static func encode(_ text: String) -> String { text.addingPercentEncoding(withAllowedCharacters: unreserved) ?? "" }

    /// Drops the oldest errors first and then the end of the message until the draft fits.
    static func mailto(subject: String, message: String, technical: [ContactLine], errors: [String]) -> (url: String, truncated: Bool) {
        func link(_ text: String, _ lines: [String]) -> String {
            let content = body(message: text, technical: technical, errors: lines)
                .replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\n", with: "\r\n")
            return "mailto:\(address)?subject=\(encode(subject))&body=\(encode(content))"
        }
        var kept = errors
        while !kept.isEmpty, link(message, kept).utf8.count > maxMailto { kept.removeFirst() }
        let full = link(message, kept)
        if full.utf8.count <= maxMailto { return (full, false) }
        var low = 0
        var high = message.unicodeScalars.count
        while low < high {
            let middle = (low + high + 1) / 2
            if link(prefix(message, middle) + "…", []).utf8.count <= maxMailto { low = middle } else { high = middle - 1 }
        }
        return (link(prefix(message, low) + "…", []), true)
    }
}
