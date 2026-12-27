import Foundation
import SwiftUI

// MARK: - Protocol constants

enum RecapBridgeConstants {
    static let protocolVersion = 1
    static let scheme = "openfy-recap"
    static let host = "app"
    static let baseOrigin = "openfy-recap://app"
    static let entryURL = URL(string: "openfy-recap://app/index.html")!
    static let messageHandlerName = "openfyRecap"
    /// Largest base64 piece of an exported file, shared with every platform by recap-bridge-contract.json.
    static let maxChunkBase64 = 524_288
}

// MARK: - Seen state persistence

/// Stores seen Recap period IDs inside a comma-separated `@AppStorage` value so
/// `ScreenshotFixtures.active` stays isolated in its ephemeral `UserDefaults` suite.
enum RecapSeenStore {
    static let storageKey = "openfy.recap.seenPeriods"
    static let mutedStorageKey = "openfy.recap.muted"

    static func isSeen(_ periodId: String, stored: String) -> Bool {
        stored.split(separator: ",").contains(Substring(periodId))
    }

    static func markingSeen(_ periodId: String, stored: String) -> String {
        guard !periodId.isEmpty else { return stored }
        var items = stored.split(separator: ",").map(String.init)
        if !items.contains(periodId) {
            items.append(periodId)
        }
        return items.joined(separator: ",")
    }
}

// MARK: - Story tones, slides, and es-MX formatting

enum RecapStoryTone: String, Equatable, Sendable {
    case emerald
    case violet
    case indigo
    case crimson
    case forest
    case amber
    case ocean
    case signature
}

enum RecapStorySlideKind: String, CaseIterable, Equatable, Sendable {
    case intro
    case minutes
    case topTrack
    case topTracks
    case topArtist
    case topArtists
    case topAlbum
    case topAlbums
    case topGenres
    case hour
    case weekday
    case streak
    case discoveries
    case summary
}

struct RecapStorySlide: Identifiable, Equatable, Sendable {
    let kind: RecapStorySlideKind
    let tone: RecapStoryTone
    let dwellSeconds: TimeInterval?
    let trackKey: String?

    var id: String { kind.rawValue }
}

enum RecapStoryFormat {
    private static let mexicoLocale = Locale(identifier: "es_MX")
    private static let monthNames = [
        "enero", "febrero", "marzo", "abril", "mayo", "junio",
        "julio", "agosto", "septiembre", "octubre", "noviembre", "diciembre",
    ]
    private static let weekdayShort = ["Dom", "Lun", "Mar", "Mié", "Jue", "Vie", "Sáb"]
    private static let weekdayFull = ["domingo", "lunes", "martes", "miércoles", "jueves", "viernes", "sábado"]
    private static let weekdayPlural = ["domingos", "lunes", "martes", "miércoles", "jueves", "viernes", "sábados"]

    static func buildSlides(for summary: RecapSummary) -> [RecapStorySlide] {
        let leadKey = summary.top.tracks.first?.key
        let artist = summary.top.artists.first
        let album = summary.top.albums.first

        var slides: [RecapStorySlide] = [
            RecapStorySlide(kind: .intro, tone: .emerald, dwellSeconds: 5.2, trackKey: leadKey),
            RecapStorySlide(kind: .minutes, tone: .violet, dwellSeconds: 6.0, trackKey: leadKey),
        ]
        if !summary.top.tracks.isEmpty {
            slides.append(RecapStorySlide(kind: .topTrack, tone: .emerald, dwellSeconds: 6.0, trackKey: leadKey))
        }
        if summary.top.tracks.count > 1 {
            slides.append(RecapStorySlide(kind: .topTracks, tone: .ocean, dwellSeconds: 6.0, trackKey: leadKey))
        }
        if let artist {
            slides.append(RecapStorySlide(kind: .topArtist, tone: .indigo, dwellSeconds: 9.0, trackKey: artist.trackKey))
        }
        if !summary.top.artists.isEmpty {
            slides.append(RecapStorySlide(kind: .topArtists, tone: .indigo, dwellSeconds: 6.0, trackKey: artist?.trackKey))
        }
        if let album {
            slides.append(RecapStorySlide(kind: .topAlbum, tone: .crimson, dwellSeconds: 9.0, trackKey: album.trackKey))
        }
        if !summary.top.albums.isEmpty {
            slides.append(RecapStorySlide(kind: .topAlbums, tone: .crimson, dwellSeconds: 6.0, trackKey: album?.trackKey))
        }
        if !summary.top.genres.isEmpty {
            slides.append(RecapStorySlide(kind: .topGenres, tone: .forest, dwellSeconds: 6.0, trackKey: nil))
        }
        if summary.habits.favoriteHour != nil {
            slides.append(RecapStorySlide(kind: .hour, tone: .violet, dwellSeconds: 6.0, trackKey: nil))
        }
        if summary.habits.favoriteWeekday != nil {
            slides.append(RecapStorySlide(kind: .weekday, tone: .indigo, dwellSeconds: 6.0, trackKey: nil))
        }
        if summary.habits.longestStreak != nil || summary.habits.biggestDay != nil {
            slides.append(RecapStorySlide(kind: .streak, tone: .forest, dwellSeconds: 6.0, trackKey: nil))
        }
        if hasDiscoveries(summary) {
            slides.append(RecapStorySlide(kind: .discoveries, tone: .amber, dwellSeconds: summary.highlight == nil ? 6 : 8.5, trackKey: summary.highlight?.track.key))
        }
        slides.append(RecapStorySlide(kind: .summary, tone: .signature, dwellSeconds: nil, trackKey: leadKey))
        return slides
    }

    static func contiguousTrackDwellSeconds(slides: [RecapStorySlide], from index: Int) -> TimeInterval? {
        guard slides.indices.contains(index),
              let key = slides[index].trackKey,
              let dwell = slides[index].dwellSeconds else {
            return nil
        }
        var total = dwell
        var cursor = index + 1
        while cursor < slides.count {
            let next = slides[cursor]
            guard next.trackKey == key, let nextDwell = next.dwellSeconds else { break }
            total += nextDwell
            cursor += 1
        }
        return total
    }

    static func hasDiscoveries(_ summary: RecapSummary) -> Bool {
        if summary.highlight != nil { return true }
        if let dataFrom = summary.dataFrom, dataFrom >= summary.from {
            return false
        }
        let d = summary.discoveries
        return d.newTracks > 0 || d.newArtists > 0 || !d.topNew.isEmpty
    }

    static func minutesInt(from ms: Int64) -> Int {
        guard ms > 0 else { return 0 }
        return Int((Double(ms) / 60_000.0).rounded())
    }

    // Song rows format their play count on every scroll step.
    private static let integerFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = mexicoLocale
        return formatter
    }()

    static func integer(_ value: Int) -> String {
        integerFormatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }

    static func minutes(_ ms: Int64) -> String {
        integer(minutesInt(from: ms))
    }

    static func minutesText(_ count: Int) -> String {
        "\(integer(count)) \(count == 1 ? "minuto" : "minutos")"
    }

    static func hoursText(_ count: Int) -> String {
        "\(integer(count)) \(count == 1 ? "hora" : "horas")"
    }

    static func playsFullText(_ count: Int) -> String {
        "\(integer(count)) \(count == 1 ? "reproducción" : "reproducciones")"
    }

    static func activeDaysText(_ count: Int) -> String {
        "\(integer(count)) \(count == 1 ? "día activo" : "días activos")"
    }

    static func daysText(_ count: Int) -> String {
        "\(integer(count)) \(count == 1 ? "día" : "días")"
    }

    static func hourLabel(_ hour: Int) -> String {
        let normalized = ((hour % 24) + 24) % 24
        return String(format: "%02d:00", normalized)
    }

    static func shortWeekday(_ index: Int) -> String {
        weekdayShort.indices.contains(index) ? weekdayShort[index] : ""
    }

    static func fullWeekday(_ index: Int) -> String {
        weekdayFull.indices.contains(index) ? weekdayFull[index] : ""
    }

    static func pluralWeekday(_ index: Int) -> String {
        weekdayPlural.indices.contains(index) ? weekdayPlural[index] : ""
    }

    static func capitalized(_ value: String) -> String {
        guard let first = value.first else { return value }
        return String(first).uppercased(with: mexicoLocale) + value.dropFirst()
    }

    static func periodYear(_ periodId: String) -> Int {
        Int(periodId.prefix(4)) ?? Recap.calendar.component(.year, from: Date())
    }

    static func periodMonth(_ periodId: String) -> Int? {
        guard periodId.count >= 7 else { return nil }
        return Int(periodId.dropFirst(5).prefix(2))
    }

    static func periodLabel(periodId: String, partial: Bool) -> String {
        let year = periodYear(periodId)
        if let month = periodMonth(periodId), (1...12).contains(month) {
            return "\(capitalized(monthNames[month - 1])) \(year)"
        }
        return partial ? "\(year) (parcial)" : "\(year)"
    }

    static func readySubject(for periodId: String) -> String {
        if let month = periodMonth(periodId), (1...12).contains(month) {
            return monthNames[month - 1]
        }
        return "\(periodYear(periodId))"
    }

    static func parseISODay(_ iso: String) -> (year: Int, month: Int, day: Int)? {
        let parts = iso.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, (1...12).contains(parts[1]), (1...31).contains(parts[2]) else { return nil }
        return (parts[0], parts[1], parts[2])
    }

    static func dayMonth(_ iso: String) -> String {
        guard let p = parseISODay(iso) else { return iso }
        return "\(p.day) de \(monthNames[p.month - 1])"
    }

    static func dateRange(from: String, to: String) -> String {
        guard let start = parseISODay(from), let end = parseISODay(to) else {
            return "\(from) – \(to)"
        }
        if start.year == end.year && start.month == end.month {
            return "Del \(start.day) al \(end.day) de \(monthNames[start.month - 1]) de \(start.year)"
        }
        return "Del \(dayMonth(from)) al \(dayMonth(to)) de \(end.year)"
    }

    static func streakSpan(from: String, to: String) -> (String, String) {
        if let start = parseISODay(from), let end = parseISODay(to),
           start.year == end.year && start.month == end.month {
            return ("\(start.day)", dayMonth(to))
        }
        return (dayMonth(from), dayMonth(to))
    }

    static func weekdayIndex(of isoDay: String) -> Int {
        guard let p = parseISODay(isoDay),
              let date = Recap.calendar.date(from: DateComponents(year: p.year, month: p.month, day: p.day, hour: 12)) else {
            return 0
        }
        return Recap.calendar.component(.weekday, from: date) - 1
    }

    static func streakCalendarMonth(for summary: RecapSummary) -> (year: Int, month: Int, dayCount: Int, title: String) {
        let refISO = summary.habits.longestStreak?.from ?? summary.habits.biggestDay?.day ?? summary.from
        let ref = parseISODay(refISO)
        let year = periodMonth(summary.periodId) != nil ? periodYear(summary.periodId) : (ref?.year ?? periodYear(summary.periodId))
        let month = periodMonth(summary.periodId) ?? ref?.month ?? 1
        let safeMonth = min(12, max(1, month))
        let date = Recap.calendar.date(from: DateComponents(year: year, month: safeMonth, day: 1))
        let count = date.flatMap { Recap.calendar.range(of: .day, in: .month, for: $0)?.count } ?? 30
        let title = "\(capitalized(monthNames[safeMonth - 1])) \(year)"
        return (year, safeMonth, count, title)
    }

    static func coverURLs(from summary: RecapSummary, max count: Int = 4) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        let candidates: [String?] = summary.top.tracks.map(\.artwork)
            + summary.top.albums.map(\.artwork)
            + summary.top.artists.map(\.artwork)
            + summary.discoveries.topNew.map(\.artwork)

        for raw in candidates {
            guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !trimmed.isEmpty,
                  seen.insert(trimmed).inserted else {
                continue
            }
            result.append(trimmed)
            if result.count >= count { break }
        }
        return result
    }

    /// Normalizes a `#RRGGBB` artwork dominant color into a vivid dark stage stop matching Android's `normalizeTrackGradientColor`.
    static func normalizedTrackGradientColor(_ hex: String) -> Color {
        var clean = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.hasPrefix("#") { clean.removeFirst() }
        guard clean.count == 6, let value = Int(clean, radix: 16) else {
            return Color(openfyHex: "#166B5B")
        }
        var r = Double((value >> 16) & 0xFF) / 255.0
        var g = Double((value >> 8) & 0xFF) / 255.0
        var b = Double(value & 0xFF) / 255.0

        func rgbToHSL(_ r: Double, _ g: Double, _ b: Double) -> (h: Double, s: Double, l: Double, d: Double) {
            let mx = max(r, max(g, b))
            let mn = min(r, min(g, b))
            let d = mx - mn
            let l = (mx + mn) / 2.0
            var h = 0.0
            var s = 0.0
            if d != 0 {
                s = l > 0.5 ? d / (2.0 - mx - mn) : d / (mx + mn)
                if mx == r {
                    h = ((g - b) / d + (g < b ? 6.0 : 0.0)) / 6.0
                } else if mx == g {
                    h = ((b - r) / d + 2.0) / 6.0
                } else {
                    h = ((r - g) / d + 4.0) / 6.0
                }
            }
            return (h, s, l, d)
        }

        var hsl = rgbToHSL(r, g, b)
        if hsl.s < 0.12 || hsl.d < 0.035 {
            // Fall back to Openfy emerald accent when artwork is achromatic.
            hsl = rgbToHSL(0x1E / 255.0, 0xD7 / 255.0, 0x60 / 255.0)
        }
        let targetS = min(1.0, max(hsl.s, 0.56))
        let targetL = min(0.395, max(0.285, hsl.l))

        let q = targetL < 0.5 ? targetL * (1.0 + targetS) : targetL + targetS - targetL * targetS
        let p = 2.0 * targetL - q
        func hue2rgb(_ t: Double) -> Double {
            var n = t
            if n < 0 { n += 1 }
            if n > 1 { n -= 1 }
            if n < 1.0 / 6.0 { return p + (q - p) * 6.0 * n }
            if n < 0.5 { return q }
            if n < 2.0 / 3.0 { return p + (q - p) * (2.0 / 3.0 - n) * 6.0 }
            return p
        }
        r = hue2rgb(hsl.h + 1.0 / 3.0)
        g = hue2rgb(hsl.h)
        b = hue2rgb(hsl.h - 1.0 / 3.0)
        return Color(.sRGB, red: r, green: g, blue: b, opacity: 1.0)
    }
}

// MARK: - Bridge v1 models

enum RecapPlatform: String, Codable, Equatable, Sendable {
    case web
    case windows
    case android
    case ios
}

enum RecapLocale: String, Codable, Equatable, Sendable {
    case esMX = "es-MX"
    case enUS = "en-US"
}

enum RecapPauseReason: String, Codable, Equatable, Sendable {
    case manual
    case background
    case host
    case share
}

enum RecapCloseReason: String, Codable, Equatable, Sendable {
    case user
    case escape
    case done
    case error
}

struct RecapSafeAreaInsets: Codable, Equatable, Sendable {
    let top: Double
    let bottom: Double
    let left: Double
    let right: Double
}

struct RecapCapabilities: Codable, Equatable, Sendable {
    var share: Bool?
    var motionArt: Bool?
    var audio: Bool?
    var keyboardHints: Bool?

    init(
        share: Bool? = nil,
        motionArt: Bool? = nil,
        audio: Bool? = nil,
        keyboardHints: Bool? = nil
    ) {
        self.share = share
        self.motionArt = motionArt
        self.audio = audio
        self.keyboardHints = keyboardHints
    }
}

struct RecapInitPayload: Codable, Equatable, Sendable {
    let summary: RecapSummary
    let locale: RecapLocale
    let platform: RecapPlatform
    let reducedMotion: Bool?
    let safeArea: RecapSafeAreaInsets?
    let initialSlideIndex: Int?
    let initialPaused: Bool?
    let audioStarted: Bool?
    let audioMuted: Bool?
    let capabilities: RecapCapabilities?

    private enum CodingKeys: String, CodingKey {
        case summary
        case locale
        case platform
        case reducedMotion
        case safeArea
        case initialSlideIndex
        case initialPaused
        case audioStarted
        case audioMuted
        case capabilities
    }

    init(
        summary: RecapSummary,
        locale: RecapLocale,
        platform: RecapPlatform,
        reducedMotion: Bool? = nil,
        safeArea: RecapSafeAreaInsets? = nil,
        initialSlideIndex: Int? = nil,
        initialPaused: Bool? = nil,
        audioStarted: Bool? = nil,
        audioMuted: Bool? = nil,
        capabilities: RecapCapabilities? = nil
    ) {
        self.summary = summary
        self.locale = locale
        self.platform = platform
        self.reducedMotion = reducedMotion
        self.safeArea = safeArea
        self.initialSlideIndex = initialSlideIndex
        self.initialPaused = initialPaused
        self.audioStarted = audioStarted
        self.audioMuted = audioMuted
        self.capabilities = capabilities
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let wireSummary = try container.decode(RecapWireSummary.self, forKey: .summary)
        self.summary = wireSummary.asSummary()
        self.locale = try container.decode(RecapLocale.self, forKey: .locale)
        self.platform = try container.decode(RecapPlatform.self, forKey: .platform)
        self.reducedMotion = try container.decodeIfPresent(Bool.self, forKey: .reducedMotion)
        self.safeArea = try container.decodeIfPresent(RecapSafeAreaInsets.self, forKey: .safeArea)
        self.initialSlideIndex = try container.decodeIfPresent(Int.self, forKey: .initialSlideIndex)
        self.initialPaused = try container.decodeIfPresent(Bool.self, forKey: .initialPaused)
        self.audioStarted = try container.decodeIfPresent(Bool.self, forKey: .audioStarted)
        self.audioMuted = try container.decodeIfPresent(Bool.self, forKey: .audioMuted)
        self.capabilities = try container.decodeIfPresent(RecapCapabilities.self, forKey: .capabilities)
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(RecapWireSummary(summary), forKey: .summary)
        try container.encode(locale, forKey: .locale)
        try container.encode(platform, forKey: .platform)
        try container.encodeIfPresent(reducedMotion, forKey: .reducedMotion)
        try container.encodeIfPresent(safeArea, forKey: .safeArea)
        try container.encodeIfPresent(initialSlideIndex, forKey: .initialSlideIndex)
        try container.encodeIfPresent(initialPaused, forKey: .initialPaused)
        try container.encodeIfPresent(audioStarted, forKey: .audioStarted)
        try container.encodeIfPresent(audioMuted, forKey: .audioMuted)
        try container.encodeIfPresent(capabilities, forKey: .capabilities)
    }
}

enum RecapCommand: Codable, Equatable, Sendable {
    case next
    case prev
    case togglePause
    case toggleMute
    case share
    case close
    case seekSlide(index: Int, settled: Bool, animateEntrance: Bool? = nil)

    private enum CodingKeys: String, CodingKey {
        case type
        case index
        case settled
        case animateEntrance
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(String.self, forKey: .type)
        switch type {
        case "next":
            self = .next
        case "prev":
            self = .prev
        case "togglePause":
            self = .togglePause
        case "toggleMute":
            self = .toggleMute
        case "share":
            self = .share
        case "close":
            self = .close
        case "seekSlide":
            let index = try container.decode(Int.self, forKey: .index)
            let settled = try container.decode(Bool.self, forKey: .settled)
            let animateEntrance = try container.decodeIfPresent(Bool.self, forKey: .animateEntrance)
            self = .seekSlide(index: index, settled: settled, animateEntrance: animateEntrance)
        default:
            throw DecodingError.dataCorruptedError(
                forKey: .type,
                in: container,
                debugDescription: "Unknown recap command type: \(type)"
            )
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .next:
            try container.encode("next", forKey: .type)
        case .prev:
            try container.encode("prev", forKey: .type)
        case .togglePause:
            try container.encode("togglePause", forKey: .type)
        case .toggleMute:
            try container.encode("toggleMute", forKey: .type)
        case .share:
            try container.encode("share", forKey: .type)
        case .close:
            try container.encode("close", forKey: .type)
        case let .seekSlide(index, settled, animateEntrance):
            try container.encode("seekSlide", forKey: .type)
            try container.encode(index, forKey: .index)
            try container.encode(settled, forKey: .settled)
            try container.encodeIfPresent(animateEntrance, forKey: .animateEntrance)
        }
    }
}

enum RecapHostToPlayerMessage: Codable, Equatable, Sendable {
    case initPlayer(RecapInitPayload)
    case updateSummary(RecapSummary)
    case audioState(started: Bool, muted: Bool, playing: Bool? = nil)
    case setPaused(paused: Bool, reason: RecapPauseReason? = nil)
    case motionResolved(slideId: String, trackKey: String?, url: String?, width: Int? = nil, height: Int? = nil)
    case shareResult(requestId: String, ok: Bool, error: String? = nil)
    case command(RecapCommand)

    private enum CodingKeys: String, CodingKey {
        case protocolVersion = "protocol"
        case type
        case payload
        case summary
        case started
        case muted
        case playing
        case paused
        case reason
        case slideId
        case trackKey
        case url
        case width
        case height
        case requestId
        case ok
        case error
        case command
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let version = try container.decode(Int.self, forKey: .protocolVersion)
        guard version == RecapBridgeConstants.protocolVersion else {
            throw DecodingError.dataCorruptedError(
                forKey: .protocolVersion,
                in: container,
                debugDescription: "Unsupported recap bridge protocol version: \(version)"
            )
        }
        let type = try container.decode(String.self, forKey: .type)
        switch type {
        case "init":
            self = .initPlayer(try container.decode(RecapInitPayload.self, forKey: .payload))
        case "updateSummary":
            self = .updateSummary(try container.decode(RecapWireSummary.self, forKey: .summary).asSummary())
        case "audioState":
            let started = try container.decode(Bool.self, forKey: .started)
            let muted = try container.decode(Bool.self, forKey: .muted)
            let playing = try container.decodeIfPresent(Bool.self, forKey: .playing)
            self = .audioState(started: started, muted: muted, playing: playing)
        case "setPaused":
            let paused = try container.decode(Bool.self, forKey: .paused)
            let reason = try container.decodeIfPresent(RecapPauseReason.self, forKey: .reason)
            self = .setPaused(paused: paused, reason: reason)
        case "motionResolved":
            let slideId = try container.decode(String.self, forKey: .slideId)
            let trackKey = try container.decodeNullable(String.self, forKey: .trackKey)
            let url = try container.decodeNullable(String.self, forKey: .url)
            let width = try container.decodeIfPresent(Int.self, forKey: .width)
            let height = try container.decodeIfPresent(Int.self, forKey: .height)
            self = .motionResolved(slideId: slideId, trackKey: trackKey, url: url, width: width, height: height)
        case "shareResult":
            let requestId = try container.decode(String.self, forKey: .requestId)
            let ok = try container.decode(Bool.self, forKey: .ok)
            let error = try container.decodeIfPresent(String.self, forKey: .error)
            self = .shareResult(requestId: requestId, ok: ok, error: error)
        case "command":
            self = .command(try container.decode(RecapCommand.self, forKey: .command))
        default:
            throw DecodingError.dataCorruptedError(
                forKey: .type,
                in: container,
                debugDescription: "Unknown recap host message type: \(type)"
            )
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(RecapBridgeConstants.protocolVersion, forKey: .protocolVersion)
        switch self {
        case let .initPlayer(payload):
            try container.encode("init", forKey: .type)
            try container.encode(payload, forKey: .payload)
        case let .updateSummary(summary):
            try container.encode("updateSummary", forKey: .type)
            try container.encode(RecapWireSummary(summary), forKey: .summary)
        case let .audioState(started, muted, playing):
            try container.encode("audioState", forKey: .type)
            try container.encode(started, forKey: .started)
            try container.encode(muted, forKey: .muted)
            try container.encodeIfPresent(playing, forKey: .playing)
        case let .setPaused(paused, reason):
            try container.encode("setPaused", forKey: .type)
            try container.encode(paused, forKey: .paused)
            try container.encodeIfPresent(reason, forKey: .reason)
        case let .motionResolved(slideId, trackKey, url, width, height):
            try container.encode("motionResolved", forKey: .type)
            try container.encode(slideId, forKey: .slideId)
            try container.encodeNullable(trackKey, forKey: .trackKey)
            try container.encodeNullable(url, forKey: .url)
            try container.encodeIfPresent(width, forKey: .width)
            try container.encodeIfPresent(height, forKey: .height)
        case let .shareResult(requestId, ok, error):
            try container.encode("shareResult", forKey: .type)
            try container.encode(requestId, forKey: .requestId)
            try container.encode(ok, forKey: .ok)
            try container.encodeIfPresent(error, forKey: .error)
        case let .command(command):
            try container.encode("command", forKey: .type)
            try container.encode(command, forKey: .command)
        }
    }
}

enum RecapPlayerToHostMessage: Codable, Equatable, Sendable {
    case ready
    case slideChanged(
        index: Int,
        total: Int,
        slideId: String,
        trackKey: String?,
        contiguousDwellMs: Double,
        announcement: String, cue: Int? = nil, positionMs: Int? = nil
    )
    case shareChunk(requestId: String, filename: String, offset: Int, last: Bool, base64: String)
    case seen(periodId: String)
    case playbackPaused(paused: Bool)
    case toggleMute
    case requestMotionArt(slideId: String, trackKey: String?)
    case sharePng(
        requestId: String,
        slideId: String,
        filename: String,
        title: String,
        mime: String,
        base64: String
    )
    case close(reason: RecapCloseReason)
    case error(code: String, message: String)

    private enum CodingKeys: String, CodingKey {
        case protocolVersion = "protocol"
        case type
        case index
        case total
        case slideId
        case trackKey
        case contiguousDwellMs
        case announcement, cue, positionMs, offset, last
        case periodId
        case paused
        case requestId
        case filename
        case title
        case mime
        case base64
        case reason
        case code
        case message
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let version = try container.decode(Int.self, forKey: .protocolVersion)
        guard version == RecapBridgeConstants.protocolVersion else {
            throw DecodingError.dataCorruptedError(
                forKey: .protocolVersion,
                in: container,
                debugDescription: "Unsupported recap bridge protocol version: \(version)"
            )
        }
        let type = try container.decode(String.self, forKey: .type)
        switch type {
        case "ready":
            self = .ready
        case "slideChanged":
            self = .slideChanged(
                index: try container.decode(Int.self, forKey: .index),
                total: try container.decode(Int.self, forKey: .total),
                slideId: try container.decode(String.self, forKey: .slideId),
                trackKey: try container.decodeNullable(String.self, forKey: .trackKey),
                contiguousDwellMs: try container.decode(Double.self, forKey: .contiguousDwellMs),
                announcement: try container.decode(String.self, forKey: .announcement),
                cue: try container.contains(.cue) ? container.decode(Int.self, forKey: .cue) : nil,
                positionMs: try container.contains(.positionMs) ? container.decode(Int.self, forKey: .positionMs) : nil
            )
        case "shareChunk":
            let offset = try container.decode(Int.self, forKey: .offset)
            let base64 = try container.decode(String.self, forKey: .base64)
            guard offset >= 0, base64.utf8.count <= RecapBridgeConstants.maxChunkBase64 else {
                throw DecodingError.dataCorruptedError(
                    forKey: .offset,
                    in: container,
                    debugDescription: "Share chunk outside the bridge limits"
                )
            }
            self = .shareChunk(
                requestId: try container.decode(String.self, forKey: .requestId),
                filename: try container.decode(String.self, forKey: .filename),
                offset: offset,
                last: try container.decode(Bool.self, forKey: .last),
                base64: base64
            )
        case "seen":
            self = .seen(periodId: try container.decode(String.self, forKey: .periodId))
        case "playbackPaused":
            self = .playbackPaused(paused: try container.decode(Bool.self, forKey: .paused))
        case "toggleMute":
            self = .toggleMute
        case "requestMotionArt":
            self = .requestMotionArt(
                slideId: try container.decode(String.self, forKey: .slideId),
                trackKey: try container.decodeNullable(String.self, forKey: .trackKey)
            )
        case "sharePng":
            let mime = try container.decode(String.self, forKey: .mime)
            guard mime == "image/png" else {
                throw DecodingError.dataCorruptedError(
                    forKey: .mime,
                    in: container,
                    debugDescription: "Unsupported sharePng mime type: \(mime)"
                )
            }
            self = .sharePng(
                requestId: try container.decode(String.self, forKey: .requestId),
                slideId: try container.decode(String.self, forKey: .slideId),
                filename: try container.decode(String.self, forKey: .filename),
                title: try container.decode(String.self, forKey: .title),
                mime: mime,
                base64: try container.decode(String.self, forKey: .base64)
            )
        case "close":
            self = .close(reason: try container.decode(RecapCloseReason.self, forKey: .reason))
        case "error":
            self = .error(
                code: try container.decode(String.self, forKey: .code),
                message: try container.decode(String.self, forKey: .message)
            )
        default:
            throw DecodingError.dataCorruptedError(
                forKey: .type,
                in: container,
                debugDescription: "Unknown recap player message type: \(type)"
            )
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(RecapBridgeConstants.protocolVersion, forKey: .protocolVersion)
        switch self {
        case .ready:
            try container.encode("ready", forKey: .type)
        case let .slideChanged(index, total, slideId, trackKey, contiguousDwellMs, announcement, cue, positionMs):
            try container.encode("slideChanged", forKey: .type)
            try container.encode(index, forKey: .index)
            try container.encode(total, forKey: .total)
            try container.encode(slideId, forKey: .slideId)
            try container.encodeNullable(trackKey, forKey: .trackKey)
            try container.encode(contiguousDwellMs, forKey: .contiguousDwellMs)
            try container.encode(announcement, forKey: .announcement)
            try container.encodeIfPresent(cue, forKey: .cue)
            try container.encodeIfPresent(positionMs, forKey: .positionMs)
        case let .shareChunk(requestId, filename, offset, last, base64):
            try container.encode("shareChunk", forKey: .type)
            try container.encode(requestId, forKey: .requestId)
            try container.encode(filename, forKey: .filename)
            try container.encode(offset, forKey: .offset)
            try container.encode(last, forKey: .last)
            try container.encode(base64, forKey: .base64)
        case let .seen(periodId):
            try container.encode("seen", forKey: .type)
            try container.encode(periodId, forKey: .periodId)
        case let .playbackPaused(paused):
            try container.encode("playbackPaused", forKey: .type)
            try container.encode(paused, forKey: .paused)
        case .toggleMute:
            try container.encode("toggleMute", forKey: .type)
        case let .requestMotionArt(slideId, trackKey):
            try container.encode("requestMotionArt", forKey: .type)
            try container.encode(slideId, forKey: .slideId)
            try container.encodeNullable(trackKey, forKey: .trackKey)
        case let .sharePng(requestId, slideId, filename, title, mime, base64):
            try container.encode("sharePng", forKey: .type)
            try container.encode(requestId, forKey: .requestId)
            try container.encode(slideId, forKey: .slideId)
            try container.encode(filename, forKey: .filename)
            try container.encode(title, forKey: .title)
            try container.encode(mime, forKey: .mime)
            try container.encode(base64, forKey: .base64)
        case let .close(reason):
            try container.encode("close", forKey: .type)
            try container.encode(reason, forKey: .reason)
        case let .error(code, message):
            try container.encode("error", forKey: .type)
            try container.encode(code, forKey: .code)
            try container.encode(message, forKey: .message)
        }
    }
}

// MARK: - Canonical wire summary (preserves explicit JSON null for required nullable fields)

/// Wire adapter for `RecapSummary` that always emits explicit JSON `null` instead of omitting
/// required-nullable properties, matching `recap-player/src/bridge/protocol.ts`.
struct RecapWireSummary: Codable, Equatable, Sendable {
    struct Track: Codable, Equatable, Sendable {
        let key: String
        let title: String
        let artist: String
        let album: String?
        let artwork: String?
        let source: String
        let listenedMs: Int64
        let plays: Int
        let item: SongRecord?

        private enum CodingKeys: String, CodingKey {
            case key, title, artist, album, artwork, source, listenedMs, plays, item
        }

        init(_ track: RecapTrack) {
            self.key = track.key
            self.title = track.title
            self.artist = track.artist
            self.album = track.album
            self.artwork = track.artwork
            self.source = track.source
            self.listenedMs = track.listenedMs
            self.plays = track.plays
            self.item = track.item
        }

        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.key = try c.decode(String.self, forKey: .key)
            self.title = try c.decode(String.self, forKey: .title)
            self.artist = try c.decode(String.self, forKey: .artist)
            self.album = try c.decodeNullable(String.self, forKey: .album)
            self.artwork = try c.decodeNullable(String.self, forKey: .artwork)
            self.source = try c.decode(String.self, forKey: .source)
            self.listenedMs = try c.decode(Int64.self, forKey: .listenedMs)
            self.plays = try c.decode(Int.self, forKey: .plays)
            self.item = try c.decodeNullable(SongRecord.self, forKey: .item)
        }

        func encode(to encoder: any Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(key, forKey: .key)
            try c.encode(title, forKey: .title)
            try c.encode(artist, forKey: .artist)
            try c.encodeNullable(album, forKey: .album)
            try c.encodeNullable(artwork, forKey: .artwork)
            try c.encode(source, forKey: .source)
            try c.encode(listenedMs, forKey: .listenedMs)
            try c.encode(plays, forKey: .plays)
            try c.encodeNullable(item, forKey: .item)
        }

        func asTrack() -> RecapTrack {
            RecapTrack(
                key: key,
                title: title,
                artist: artist,
                album: album,
                artwork: artwork,
                source: source,
                listenedMs: listenedMs,
                plays: plays,
                item: item
            )
        }
    }

    struct Group: Codable, Equatable, Sendable {
        let name: String
        let subtitle: String
        let id: String?
        let artwork: String?
        let listenedMs: Int64
        let plays: Int
        let trackKey: String?

        private enum CodingKeys: String, CodingKey {
            case name, subtitle, id, artwork, listenedMs, plays, trackKey
        }

        init(_ group: RecapGroup) {
            self.name = group.name
            self.subtitle = group.subtitle
            self.id = group.id
            self.artwork = group.artwork
            self.listenedMs = group.listenedMs
            self.plays = group.plays
            self.trackKey = group.trackKey
        }

        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.name = try c.decode(String.self, forKey: .name)
            self.subtitle = try c.decode(String.self, forKey: .subtitle)
            self.id = try c.decodeNullable(String.self, forKey: .id)
            self.artwork = try c.decodeNullable(String.self, forKey: .artwork)
            self.listenedMs = try c.decode(Int64.self, forKey: .listenedMs)
            self.plays = try c.decode(Int.self, forKey: .plays)
            self.trackKey = try c.decodeNullable(String.self, forKey: .trackKey)
        }

        func encode(to encoder: any Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(name, forKey: .name)
            try c.encode(subtitle, forKey: .subtitle)
            try c.encodeNullable(id, forKey: .id)
            try c.encodeNullable(artwork, forKey: .artwork)
            try c.encode(listenedMs, forKey: .listenedMs)
            try c.encode(plays, forKey: .plays)
            try c.encodeNullable(trackKey, forKey: .trackKey)
        }

        func asGroup() -> RecapGroup {
            RecapGroup(
                name: name,
                subtitle: subtitle,
                id: id,
                artwork: artwork,
                listenedMs: listenedMs,
                plays: plays,
                trackKey: trackKey
            )
        }
    }

    struct Top: Codable, Equatable, Sendable {
        let tracks: [Track]
        let artists: [Group]
        let albums: [Group]
        let genres: [RecapGenre]

        init(_ top: RecapSummary.Top) {
            self.tracks = top.tracks.map(Track.init)
            self.artists = top.artists.map(Group.init)
            self.albums = top.albums.map(Group.init)
            self.genres = top.genres
        }

        func asTop() -> RecapSummary.Top {
            RecapSummary.Top(
                tracks: tracks.map { $0.asTrack() },
                artists: artists.map { $0.asGroup() },
                albums: albums.map { $0.asGroup() },
                genres: genres
            )
        }
    }

    struct Habits: Codable, Equatable, Sendable {
        let hours: [Int]
        let weekdays: [Int64]
        let favoriteHour: Int?
        let favoriteWeekday: Int?
        let longestStreak: RecapHabits.Streak?
        let biggestDay: RecapHabits.Day?

        private enum CodingKeys: String, CodingKey {
            case hours, weekdays, favoriteHour, favoriteWeekday, longestStreak, biggestDay
        }

        init(_ habits: RecapHabits) {
            self.hours = habits.hours
            self.weekdays = habits.weekdays
            self.favoriteHour = habits.favoriteHour
            self.favoriteWeekday = habits.favoriteWeekday
            self.longestStreak = habits.longestStreak
            self.biggestDay = habits.biggestDay
        }

        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.hours = try c.decode([Int].self, forKey: .hours)
            self.weekdays = try c.decode([Int64].self, forKey: .weekdays)
            self.favoriteHour = try c.decodeNullable(Int.self, forKey: .favoriteHour)
            self.favoriteWeekday = try c.decodeNullable(Int.self, forKey: .favoriteWeekday)
            self.longestStreak = try c.decodeNullable(RecapHabits.Streak.self, forKey: .longestStreak)
            self.biggestDay = try c.decodeNullable(RecapHabits.Day.self, forKey: .biggestDay)
        }

        func encode(to encoder: any Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(hours, forKey: .hours)
            try c.encode(weekdays, forKey: .weekdays)
            try c.encodeNullable(favoriteHour, forKey: .favoriteHour)
            try c.encodeNullable(favoriteWeekday, forKey: .favoriteWeekday)
            try c.encodeNullable(longestStreak, forKey: .longestStreak)
            try c.encodeNullable(biggestDay, forKey: .biggestDay)
        }

        func asHabits() -> RecapHabits {
            RecapHabits(
                hours: hours,
                weekdays: weekdays,
                favoriteHour: favoriteHour,
                favoriteWeekday: favoriteWeekday,
                longestStreak: longestStreak,
                biggestDay: biggestDay
            )
        }
    }

    struct Discoveries: Codable, Equatable, Sendable {
        let newTracks: Int
        let newArtists: Int
        let topNew: [Track]

        init(_ discoveries: RecapSummary.Discoveries) {
            self.newTracks = discoveries.newTracks
            self.newArtists = discoveries.newArtists
            self.topNew = discoveries.topNew.map(Track.init)
        }

        func asDiscoveries() -> RecapSummary.Discoveries {
            RecapSummary.Discoveries(
                newTracks: newTracks,
                newArtists: newArtists,
                topNew: topNew.map { $0.asTrack() }
            )
        }
    }

    let version: Int
    let periodId: String
    let kind: String
    let from: String
    let to: String
    let timezone: String
    let partial: Bool
    let dataFrom: String?
    let generatedAt: Int64
    let totals: RecapTotals
    let top: Top
    let habits: Habits
    let discoveries: Discoveries
    let soundtrack: [RecapSong]?
    let artistTracks: Int?
    struct Highlight: Codable, Equatable, Sendable {
        let kind: RecapHighlight.Kind
        let track: Track
        let plays, previousPlays: Int
        let from, to: String
        let firstListenMs: Int64?

        init(_ value: RecapHighlight) {
            kind = value.kind
            track = Track(value.track)
            plays = value.plays
            previousPlays = value.previousPlays
            from = value.from
            to = value.to
            firstListenMs = value.firstListenMs
        }

        func asHighlight() -> RecapHighlight {
            .init(kind: kind, track: track.asTrack(), plays: plays, previousPlays: previousPlays,
                  from: from, to: to, firstListenMs: firstListenMs)
        }
    }
    let highlight: Highlight?

    private enum CodingKeys: String, CodingKey {
        case version, periodId, kind, from, to, timezone, partial, dataFrom, generatedAt
        case totals, top, habits, discoveries, soundtrack, artistTracks, highlight
    }

    init(_ summary: RecapSummary) {
        self.version = summary.version
        self.periodId = summary.periodId
        self.kind = summary.kind
        self.from = summary.from
        self.to = summary.to
        self.timezone = summary.timezone
        self.partial = summary.partial
        self.dataFrom = summary.dataFrom
        self.generatedAt = summary.generatedAt
        self.totals = summary.totals
        self.top = Top(summary.top)
        self.habits = Habits(summary.habits)
        self.discoveries = Discoveries(summary.discoveries)
        self.soundtrack = summary.soundtrack
        self.artistTracks = summary.artistTracks
        self.highlight = summary.highlight.map(Highlight.init)
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.version = try c.decode(Int.self, forKey: .version)
        self.periodId = try c.decode(String.self, forKey: .periodId)
        self.kind = try c.decode(String.self, forKey: .kind)
        self.from = try c.decode(String.self, forKey: .from)
        self.to = try c.decode(String.self, forKey: .to)
        self.timezone = try c.decode(String.self, forKey: .timezone)
        self.partial = try c.decode(Bool.self, forKey: .partial)
        self.dataFrom = try c.decodeNullable(String.self, forKey: .dataFrom)
        self.generatedAt = try c.decode(Int64.self, forKey: .generatedAt)
        self.totals = try c.decode(RecapTotals.self, forKey: .totals)
        self.top = try c.decode(Top.self, forKey: .top)
        self.habits = try c.decode(Habits.self, forKey: .habits)
        self.discoveries = try c.decode(Discoveries.self, forKey: .discoveries)
        soundtrack = try c.decodeIfPresent([RecapSong].self, forKey: .soundtrack)
        artistTracks = try c.decodeIfPresent(Int.self, forKey: .artistTracks)
        highlight = try c.decodeIfPresent(Highlight.self, forKey: .highlight)
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(version, forKey: .version)
        try c.encode(periodId, forKey: .periodId)
        try c.encode(kind, forKey: .kind)
        try c.encode(from, forKey: .from)
        try c.encode(to, forKey: .to)
        try c.encode(timezone, forKey: .timezone)
        try c.encode(partial, forKey: .partial)
        try c.encodeNullable(dataFrom, forKey: .dataFrom)
        try c.encode(generatedAt, forKey: .generatedAt)
        try c.encode(totals, forKey: .totals)
        try c.encode(top, forKey: .top)
        try c.encode(habits, forKey: .habits)
        try c.encode(discoveries, forKey: .discoveries)
        try c.encodeIfPresent(soundtrack, forKey: .soundtrack)
        try c.encodeIfPresent(artistTracks, forKey: .artistTracks)
        try c.encodeIfPresent(highlight, forKey: .highlight)
    }

    func asSummary() -> RecapSummary {
        RecapSummary(
            version: version,
            periodId: periodId,
            kind: kind,
            from: from,
            to: to,
            timezone: timezone,
            partial: partial,
            dataFrom: dataFrom,
            generatedAt: generatedAt,
            totals: totals,
            top: top.asTop(),
            habits: habits.asHabits(),
            discoveries: discoveries.asDiscoveries(), soundtrack: soundtrack, artistTracks: artistTracks,
            highlight: highlight?.asHighlight()
        )
    }
}

// MARK: - Serialization helpers

enum RecapBridge {
    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        return encoder
    }()

    private static let decoder = JSONDecoder()

    static func encodeJSON<T: Encodable>(_ value: T) throws -> Data {
        try encoder.encode(value)
    }

    static func encodeForJavaScript<T: Encodable>(_ value: T) throws -> String {
        let data = try encodeJSON(value)
        guard let raw = String(data: data, encoding: .utf8) else {
            throw EncodingError.invalidValue(
                value,
                .init(codingPath: [], debugDescription: "Encoded JSON is not valid UTF-8")
            )
        }
        return raw
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
    }

    static func decodePlayerMessage(from body: Any) -> RecapPlayerToHostMessage? {
        if let text = body as? String {
            guard let data = text.data(using: .utf8) else { return nil }
            return try? decoder.decode(RecapPlayerToHostMessage.self, from: data)
        }
        guard JSONSerialization.isValidJSONObject(body),
              let data = try? JSONSerialization.data(withJSONObject: body) else {
            return nil
        }
        return try? decoder.decode(RecapPlayerToHostMessage.self, from: data)
    }
}

private extension KeyedEncodingContainer {
    mutating func encodeNullable<T: Encodable>(_ value: T?, forKey key: Key) throws {
        if let value {
            try encode(value, forKey: key)
        } else {
            try encodeNil(forKey: key)
        }
    }
}

private extension KeyedDecodingContainer {
    func decodeNullable<T: Decodable>(_ type: T.Type, forKey key: Key) throws -> T? {
        guard contains(key) else {
            throw DecodingError.keyNotFound(
                key,
                .init(codingPath: codingPath, debugDescription: "Missing required nullable key '\(key.stringValue)'")
            )
        }
        if try decodeNil(forKey: key) {
            return nil
        }
        return try decode(type, forKey: key)
    }
}
