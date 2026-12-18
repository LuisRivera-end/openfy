import SwiftUI
import UIKit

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

struct RecapStoryPalette: Equatable, Sendable {
    let bgTop: Color
    let bgMid: Color
    let bgBot: Color
    let bgOrb: Color
    let surface: Color
    let surfaceRaised: Color
    let border: Color
    let hairline: Color
    let text: Color
    let textMuted: Color
    let accent: Color
    let accentAlt: Color
    let barMuted: Color
    let onAccent: Color

    static func palette(for tone: RecapStoryTone) -> RecapStoryPalette {
        switch tone {
        case .emerald:
            return RecapStoryPalette(
                bgTop: Color(openfyHex: "#166B5B"), bgMid: Color(openfyHex: "#0C3D38"),
                bgBot: Color(openfyHex: "#081C22"), bgOrb: Color(openfyHex: "#472882"),
                surface: Color(openfyHex: "#0F3B37"), surfaceRaised: Color(openfyHex: "#15524C"),
                border: Color(openfyHex: "#6EE7C8"), hairline: Color.white.opacity(0.20),
                text: Color.white, textMuted: Color(openfyHex: "#DCF7EF"),
                accent: Color(openfyHex: "#6CF5BA"), accentAlt: Color(openfyHex: "#D5C4FF"),
                barMuted: Color(openfyHex: "#76C9B4"), onAccent: Color(openfyHex: "#062216")
            )
        case .violet:
            return RecapStoryPalette(
                bgTop: Color(openfyHex: "#5829A8"), bgMid: Color(openfyHex: "#2D1666"),
                bgBot: Color(openfyHex: "#11092B"), bgOrb: Color(openfyHex: "#14635C"),
                surface: Color(openfyHex: "#281557"), surfaceRaised: Color(openfyHex: "#391F78"),
                border: Color(openfyHex: "#B99EFF"), hairline: Color.white.opacity(0.20),
                text: Color.white, textMuted: Color(openfyHex: "#EBE3FF"),
                accent: Color(openfyHex: "#6CF5BA"), accentAlt: Color(openfyHex: "#D9C8FF"),
                barMuted: Color(openfyHex: "#B4A1F5"), onAccent: Color(openfyHex: "#0A1F15")
            )
        case .indigo:
            return RecapStoryPalette(
                bgTop: Color(openfyHex: "#2841B8"), bgMid: Color(openfyHex: "#16246E"),
                bgBot: Color(openfyHex: "#090F33"), bgOrb: Color(openfyHex: "#4D228F"),
                surface: Color(openfyHex: "#172469"), surfaceRaised: Color(openfyHex: "#203187"),
                border: Color(openfyHex: "#8CB2FF"), hairline: Color.white.opacity(0.20),
                text: Color.white, textMuted: Color(openfyHex: "#E0EBFF"),
                accent: Color(openfyHex: "#8CE5FF"), accentAlt: Color(openfyHex: "#D5C4FF"),
                barMuted: Color(openfyHex: "#80A5FF"), onAccent: Color(openfyHex: "#081C29")
            )
        case .crimson:
            return RecapStoryPalette(
                bgTop: Color(openfyHex: "#912147"), bgMid: Color(openfyHex: "#4F1128"),
                bgBot: Color(openfyHex: "#1D0610"), bgOrb: Color(openfyHex: "#5E1966"),
                surface: Color(openfyHex: "#451124"), surfaceRaised: Color(openfyHex: "#611833"),
                border: Color(openfyHex: "#FF9BB8"), hairline: Color.white.opacity(0.20),
                text: Color.white, textMuted: Color(openfyHex: "#FFE0E8"),
                accent: Color(openfyHex: "#FFB8A1"), accentAlt: Color(openfyHex: "#FFD6E4"),
                barMuted: Color(openfyHex: "#F58CB0"), onAccent: Color(openfyHex: "#29090D")
            )
        case .forest:
            return RecapStoryPalette(
                bgTop: Color(openfyHex: "#1B6B33"), bgMid: Color(openfyHex: "#0F3D1E"),
                bgBot: Color(openfyHex: "#061A0D"), bgOrb: Color(openfyHex: "#124C5C"),
                surface: Color(openfyHex: "#113B1E"), surfaceRaised: Color(openfyHex: "#185229"),
                border: Color(openfyHex: "#7EE695"), hairline: Color.white.opacity(0.20),
                text: Color.white, textMuted: Color(openfyHex: "#DFFAE5"),
                accent: Color(openfyHex: "#C2F768"), accentAlt: Color(openfyHex: "#78F5AD"),
                barMuted: Color(openfyHex: "#72CF89"), onAccent: Color(openfyHex: "#0C2105")
            )
        case .amber:
            return RecapStoryPalette(
                bgTop: Color(openfyHex: "#943C14"), bgMid: Color(openfyHex: "#542009"),
                bgBot: Color(openfyHex: "#210B03"), bgOrb: Color(openfyHex: "#701F3B"),
                surface: Color(openfyHex: "#471C09"), surfaceRaised: Color(openfyHex: "#66280D"),
                border: Color(openfyHex: "#FFAB73"), hairline: Color.white.opacity(0.20),
                text: Color.white, textMuted: Color(openfyHex: "#FFE5D4"),
                accent: Color(openfyHex: "#FFCB77"), accentAlt: Color(openfyHex: "#FFE2B3"),
                barMuted: Color(openfyHex: "#F29A63"), onAccent: Color(openfyHex: "#291403")
            )
        case .ocean:
            return RecapStoryPalette(
                bgTop: Color(openfyHex: "#106482"), bgMid: Color(openfyHex: "#0C3852"),
                bgBot: Color(openfyHex: "#181445"), bgOrb: Color(openfyHex: "#4E2A8C"),
                surface: Color(openfyHex: "#0D384F"), surfaceRaised: Color(openfyHex: "#144D6B"),
                border: Color(openfyHex: "#73D7F5"), hairline: Color.white.opacity(0.20),
                text: Color.white, textMuted: Color(openfyHex: "#DCF4FC"),
                accent: Color(openfyHex: "#5EF2CB"), accentAlt: Color(openfyHex: "#D0BFFF"),
                barMuted: Color(openfyHex: "#7CC4EB"), onAccent: Color(openfyHex: "#05241C")
            )
        case .signature:
            return RecapStoryPalette(
                bgTop: Color(openfyHex: "#166B5B"), bgMid: Color(openfyHex: "#103242"),
                bgBot: Color(openfyHex: "#1B1140"), bgOrb: Color(openfyHex: "#5528A3"),
                surface: Color(openfyHex: "#123E42"), surfaceRaised: Color(openfyHex: "#164F4D"),
                border: Color(openfyHex: "#78F0C8"), hairline: Color.white.opacity(0.20),
                text: Color.white, textMuted: Color(openfyHex: "#DCF7EF"),
                accent: Color(openfyHex: "#6CF5BA"), accentAlt: Color(openfyHex: "#D5C4FF"),
                barMuted: Color(openfyHex: "#76C9B4"), onAccent: Color(openfyHex: "#062216")
            )
        }
    }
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

    // The shared contract keeps artist portraits separate from album artwork.
    // Use the ranked track cover only as a presentation fallback on iPhone.
    static func displayedArtists(for summary: RecapSummary) -> [RecapGroup] {
        summary.top.artists.map { artist in
            var display = artist
            if display.artwork == nil, let key = artist.trackKey {
                display.artwork = summary.top.tracks.first { $0.key == key }?.artwork
            }
            return display
        }
    }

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
            slides.append(RecapStorySlide(kind: .discoveries, tone: .amber, dwellSeconds: 6.0, trackKey: nil))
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

    static func integer(_ value: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = mexicoLocale
        return formatter.string(from: NSNumber(value: value)) ?? "\(value)"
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

// MARK: - Full-screen Recap Story View

/// Full-screen annual Recap story experience matching Android's `RecapStoryOverlay`.
///
/// Supports all annual slides (intro, minutes, top track, top 5 tracks, artist spotlight,
/// top 5 artists, album spotlight, top 5 albums, genres, favorite hour, favorite weekday,
/// streak calendar, discoveries, and shareable summary), tap navigation (1/3 left, 2/3 right),
/// hold-to-pause (>= 180 ms), isolated audio snippets, and native iOS share sheet export.
/// Under `ScreenshotFixtures.active`, audio and auto-advance are disabled and animations settle
/// immediately for deterministic screenshot capture of every slide.
struct RecapStoryView: View {
    private static let trackGradientFallbacks = [
        "#166B5B", "#4D228F", "#7A5210", "#2B4F6E", "#106482",
    ]
    private static let holdThreshold: TimeInterval = 0.18
    private static let dragSlop: CGFloat = 14

    let summary: RecapSummary
    let initialSlideKind: RecapStorySlideKind?

    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var playback: PlaybackController
    @EnvironmentObject private var downloads: DownloadManager
    @Environment(\.openfyColors) private var colors
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @AppStorage("openfy.interfaceAnimations") private var interfaceAnimations = true
    @AppStorage(RecapSeenStore.mutedStorageKey) private var isMuted = false
    @AppStorage(RecapSeenStore.storageKey) private var seenPeriods = ""

    @State private var currentIndex = 0
    @State private var progressFill: Double = 0
    @State private var holdPaused = false
    @State private var sharePaused = false
    @State private var lifecyclePaused = false
    @State private var spotlightSettled = false
    @State private var sharing = false
    @State private var shareImageItem: ShareableRecapImage?
    @State private var trackGradientColors: [Color] = RecapStoryView.trackGradientFallbacks.map { Color(openfyHex: $0) }
    @State private var audioPlayer: RecapAudioPlayer?

    // Unified tap / hold gesture state.
    @State private var pressStartLocation: CGPoint?
    @State private var pressMoved = false
    @State private var holdTask: Task<Void, Never>?

    init(summary: RecapSummary, initialSlide: RecapStorySlideKind? = nil) {
        self.summary = summary
        let resolvedInitial = initialSlide ?? Self.fixtureInitialSlide()
        self.initialSlideKind = resolvedInitial
        let initialSlides = RecapStoryFormat.buildSlides(for: summary)
        let startIndex = resolvedInitial.flatMap { kind in
            initialSlides.firstIndex(where: { $0.kind == kind })
        } ?? 0
        _currentIndex = State(initialValue: startIndex)
    }

    private static func fixtureInitialSlide() -> RecapStorySlideKind? {
        guard ScreenshotFixtures.active else { return nil }
        let args = ProcessInfo.processInfo.arguments
        guard let idx = args.firstIndex(of: "-openfyRecapSlide"), idx + 1 < args.count else {
            return nil
        }
        return RecapStorySlideKind(rawValue: args[idx + 1])
    }

    private var isScreenshotMode: Bool {
        ScreenshotFixtures.active
    }

    private var effectiveReducedMotion: Bool {
        reduceMotion || !interfaceAnimations || isScreenshotMode
    }

    private var slides: [RecapStorySlide] {
        RecapStoryFormat.buildSlides(for: summary)
    }

    private var currentSlide: RecapStorySlide {
        if slides.indices.contains(currentIndex) {
            return slides[currentIndex]
        }
        return slides.first ?? RecapStorySlide(kind: .intro, tone: .emerald, dwellSeconds: nil, trackKey: nil)
    }

    private var palette: RecapStoryPalette {
        RecapStoryPalette.palette(for: currentSlide.tone)
    }

    private var isPaused: Bool {
        holdPaused || sharePaused || lifecyclePaused
    }

    private var periodLabel: String {
        RecapStoryFormat.periodLabel(periodId: summary.periodId, partial: summary.partial)
    }

    private var brandSubtitle: String {
        if isPaused && !effectiveReducedMotion {
            return "En pausa · \(periodLabel)"
        }
        if currentSlide.kind == .intro {
            return "Tu resumen"
        }
        return periodLabel
    }

    var body: some View {
        ZStack {
            StoryStageBackground(
                slide: currentSlide,
                summary: summary,
                palette: palette,
                trackGradientColors: trackGradientColors,
                spotlightSettled: spotlightSettled,
                paused: isPaused,
                reducedMotion: effectiveReducedMotion
            )
            .ignoresSafeArea()

            VStack(spacing: 0) {
                topChrome

                ZStack {
                    GeometryReader { stageProxy in
                        slideBody(for: currentSlide)
                            .id(currentSlide.id)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .contentShape(Rectangle())
                            .simultaneousGesture(
                                DragGesture(minimumDistance: 0, coordinateSpace: .local)
                                    .onChanged { value in
                                        handleStageDragChanged(value)
                                    }
                                    .onEnded { value in
                                        handleStageDragEnded(value, stageWidth: stageProxy.size.width)
                                    }
                            )
                    }

                    // Invisible, always-hittable edge controls for VoiceOver and deterministic XCUITest navigation.
                    HStack {
                        Button {
                            prevSlide()
                        } label: {
                            Color.white.opacity(0.001)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Tarjeta anterior")
                        .accessibilityIdentifier("openfy.recap.prev")

                        Spacer()

                        Button {
                            nextSlide()
                        } label: {
                            Color.white.opacity(0.001)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Siguiente tarjeta")
                        .accessibilityIdentifier("openfy.recap.next")
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if currentSlide.kind == .summary {
                    summaryFooterActions
                }
            }
        }
        .preferredColorScheme(.dark)
        .statusBarHidden(false)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("openfy.recap.story")
        .accessibilityValue("Tarjeta \(currentIndex + 1) de \(slides.count)")
        .accessibilityAction(named: "Tarjeta anterior") { prevSlide() }
        .accessibilityAction(named: "Siguiente tarjeta") { nextSlide() }
        .onAppear {
            configureInitialState()
        }
        .onDisappear {
            holdTask?.cancel()
            holdTask = nil
            audioPlayer?.stopAndRelease()
            audioPlayer = nil
        }
        .onChange(of: scenePhase) { _, phase in
            lifecyclePaused = (phase != .active)
        }
        .onChange(of: isPaused) { _, paused in
            if paused {
                audioPlayer?.pause()
            } else {
                audioPlayer?.resume()
            }
        }
        .onChange(of: isMuted) { _, muted in
            audioPlayer?.setMuted(muted)
        }
        .onChange(of: playback.isPlaying) { _, mainPlaying in
            audioPlayer?.onMainPlayerStateChanged(mainPlaying)
        }
        .task(id: summary.periodId) {
            await loadTrackGradientColors()
        }
        .task(id: "\(currentIndex):\(effectiveReducedMotion):\(voiceOverEnabled):\(slides.count)") {
            onSlideChanged()
            await runSlideTimer()
        }
        .sheet(item: $shareImageItem, onDismiss: {
            sharePaused = false
            sharing = false
        }) { item in
            RecapActivitySheet(image: item.image, caption: "Tu resumen · \(periodLabel)")
                .ignoresSafeArea()
        }
    }

    // MARK: - Top Chrome

    private var topChrome: some View {
        VStack(spacing: 10) {
            StoryProgressBar(
                total: slides.count,
                currentIndex: currentIndex,
                activeFill: progressFill
            )
            .accessibilityLabel(
                isPaused && !effectiveReducedMotion
                    ? "Progreso en pausa: tarjeta \(currentIndex + 1) de \(slides.count)"
                    : "Progreso de la historia: tarjeta \(currentIndex + 1) de \(slides.count)"
            )

            HStack(spacing: 8) {
                HStack(spacing: 9) {
                    RecapBrandMark(accent: palette.accent)
                        .frame(width: 26, height: 26)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 1) {
                        Text(currentSlide.kind == .intro ? "Openfy" : "Tu resumen")
                            .font(OpenfyType.font(size: 13.5, weight: .bold, relativeTo: .footnote))
                            .foregroundStyle(Color.white)
                            .lineLimit(1)

                        Text(brandSubtitle)
                            .font(OpenfyType.font(size: 12, weight: .regular, relativeTo: .caption))
                            .foregroundStyle(palette.textMuted)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)

                HStack(spacing: 6) {
                    StoryCircleButton(
                        systemImage: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                        accessibilityLabel: isMuted ? "Activar sonido" : "Silenciar",
                        accessibilityValue: isMuted ? "Silenciado" : "Con sonido",
                        identifier: "openfy.recap.mute"
                    ) {
                        isMuted.toggle()
                    }

                    StoryCircleButton(
                        systemImage: "square.and.arrow.up",
                        accessibilityLabel: "Compartir resumen",
                        identifier: "openfy.recap.share",
                        enabled: !sharing
                    ) {
                        triggerShare()
                    }

                    StoryCircleButton(
                        systemImage: "xmark",
                        accessibilityLabel: "Cerrar",
                        identifier: "openfy.recap.close"
                    ) {
                        closeStory()
                    }
                }
            }
            .frame(minHeight: 44)
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
    }

    private var summaryFooterActions: some View {
        VStack(spacing: 8) {
            Button {
                triggerShare()
            } label: {
                Text(sharing ? "Preparando imagen…" : "Compartir")
                    .font(OpenfyType.font(size: 15.5, weight: .bold, relativeTo: .headline))
                    .foregroundStyle(palette.onAccent)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(Capsule().fill(palette.accent))
            }
            .buttonStyle(.plain)
            .disabled(sharing)
            .accessibilityIdentifier("openfy.recap.summary.share")

            Button {
                closeStory()
            } label: {
                Text("Listo")
                    .font(OpenfyType.font(size: 15.5, weight: .bold, relativeTo: .headline))
                    .foregroundStyle(Color.white)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(Capsule().fill(palette.surfaceRaised))
                    .overlay(Capsule().strokeBorder(palette.border, lineWidth: 2))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("openfy.recap.summary.done")
        }
        .padding(.horizontal, 22)
        .padding(.top, 8)
        .padding(.bottom, 18)
    }

    // MARK: - Slide Dispatcher

    private func slideBody(for slide: RecapStorySlide) -> some View {
        ZStack {
            switch slide.kind {
            case .intro:
                SlideIntroView(summary: summary, palette: palette)
            case .minutes:
                SlideMinutesView(summary: summary, palette: palette, reducedMotion: effectiveReducedMotion)
            case .topTrack:
                SlideTopTrackView(summary: summary, palette: palette)
            case .topTracks:
                SlideTopTracksView(summary: summary, palette: palette)
            case .topArtist:
                RecapSpotlight(
                    items: Array(RecapStoryFormat.displayedArtists(for: summary).prefix(5)),
                    variant: .artist,
                    title: "Tu artista del año",
                    palette: palette,
                    paused: isPaused,
                    reducedMotion: effectiveReducedMotion,
                    onSettledChange: { spotlightSettled = $0 }
                )
            case .topArtists:
                SlideTopArtistsView(summary: summary, palette: palette)
            case .topAlbum:
                RecapSpotlight(
                    items: Array(summary.top.albums.prefix(5)),
                    variant: .album,
                    title: "Tu disco del año",
                    palette: palette,
                    paused: isPaused,
                    reducedMotion: effectiveReducedMotion,
                    onSettledChange: { spotlightSettled = $0 }
                )
            case .topAlbums:
                SlideTopAlbumsView(summary: summary, palette: palette)
            case .topGenres:
                SlideTopGenresView(summary: summary, palette: palette, reducedMotion: effectiveReducedMotion)
            case .hour:
                SlideHourView(summary: summary, palette: palette, reducedMotion: effectiveReducedMotion)
            case .weekday:
                SlideWeekdayView(summary: summary, palette: palette, reducedMotion: effectiveReducedMotion)
            case .streak:
                SlideStreakView(summary: summary, palette: palette, reducedMotion: effectiveReducedMotion)
            case .discoveries:
                SlideDiscoveriesView(summary: summary, palette: palette, reducedMotion: effectiveReducedMotion)
            case .summary:
                SlideSummaryView(summary: summary, palette: palette)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("openfy.recap.slide.\(slide.kind.rawValue)")
    }

    // MARK: - State, gestures, audio, and sharing

    private func configureInitialState() {
        if let requested = initialSlideKind,
           let matchedIndex = slides.firstIndex(where: { $0.kind == requested }) {
            currentIndex = matchedIndex
        } else {
            currentIndex = 0
        }
        spotlightSettled = effectiveReducedMotion

        if !isScreenshotMode && audioPlayer == nil {
            let player = RecapAudioPlayer(
                library: library,
                downloads: downloads,
                initialMuted: isMuted,
                disabled: false,
                mainPlayback: playback
            )
            audioPlayer = player
            playCurrentSlideAudio(using: player)
        }
    }

    private func onSlideChanged() {
        spotlightSettled = effectiveReducedMotion
        if currentIndex >= slides.count - 1 || currentSlide.kind == .summary {
            markSeen()
        }
        if let audioPlayer {
            playCurrentSlideAudio(using: audioPlayer)
        }
    }

    private func playCurrentSlideAudio(using player: RecapAudioPlayer) {
        guard !isScreenshotMode else { return }
        let key = currentSlide.trackKey
        let song = key.flatMap(resolveSongRecord(for:))
        let dwell = RecapStoryFormat.contiguousTrackDwellSeconds(slides: slides, from: currentIndex)
        player.play(trackKey: key, song: song, durationSeconds: dwell)
    }

    private func resolveSongRecord(for trackKey: String) -> SongRecord? {
        if let track = summary.top.tracks.first(where: { $0.key == trackKey }), let item = track.item {
            return item
        }
        if let track = summary.discoveries.topNew.first(where: { $0.key == trackKey }), let item = track.item {
            return item
        }
        if let direct = library.songsById[trackKey] {
            return direct
        }
        if trackKey.hasPrefix("portable:") {
            let hash = String(trackKey.dropFirst("portable:".count)).lowercased()
            return library.songs.first { $0.isLocal && $0.hash?.lowercased() == hash }
        }
        return nil
    }

    private func markSeen() {
        let updated = RecapSeenStore.markingSeen(summary.periodId, stored: seenPeriods)
        if updated != seenPeriods {
            seenPeriods = updated
        }
    }

    private func closeStory() {
        markSeen()
        holdTask?.cancel()
        holdTask = nil
        audioPlayer?.stopAndRelease()
        audioPlayer = nil
        dismiss()
    }

    private func goToSlide(_ index: Int) {
        guard !slides.isEmpty else { return }
        let bounded = min(slides.count - 1, max(0, index))
        sharePaused = false
        currentIndex = bounded
    }

    private func prevSlide() {
        goToSlide(max(0, currentIndex - 1))
    }

    private func nextSlide() {
        if currentIndex < slides.count - 1 {
            goToSlide(currentIndex + 1)
        }
    }

    private func handleStageDragChanged(_ value: DragGesture.Value) {
        if pressStartLocation == nil {
            pressStartLocation = value.startLocation
            pressMoved = false
            if !effectiveReducedMotion {
                holdTask?.cancel()
                holdTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: UInt64(Self.holdThreshold * 1_000_000_000))
                    guard !Task.isCancelled, !pressMoved else { return }
                    holdPaused = true
                }
            }
        }

        let dx = abs(value.location.x - value.startLocation.x)
        let dy = abs(value.location.y - value.startLocation.y)
        if dx > Self.dragSlop || dy > Self.dragSlop {
            pressMoved = true
            holdTask?.cancel()
            holdTask = nil
        }
    }

    private func handleStageDragEnded(_ value: DragGesture.Value, stageWidth: CGFloat) {
        holdTask?.cancel()
        holdTask = nil
        let wasHolding = holdPaused
        let wasMoved = pressMoved
        pressStartLocation = nil
        pressMoved = false

        if wasHolding {
            holdPaused = false
            return
        }
        guard !wasMoved else { return }

        if value.startLocation.x < stageWidth / 3.0 {
            prevSlide()
        } else {
            nextSlide()
        }
    }

    @MainActor
    private func runSlideTimer() async {
        guard !isScreenshotMode, !voiceOverEnabled, !effectiveReducedMotion, let dwell = currentSlide.dwellSeconds, dwell > 0 else {
            progressFill = 1
            return
        }

        progressFill = 0
        var elapsed: TimeInterval = 0
        var lastTick: TimeInterval?

        while elapsed < dwell && !Task.isCancelled {
            if isPaused {
                lastTick = nil
                try? await Task.sleep(nanoseconds: 50_000_000)
                continue
            }
            let now = ProcessInfo.processInfo.systemUptime
            if let lastTick {
                elapsed += max(0, now - lastTick)
            }
            lastTick = now
            let ratio = min(1, max(0, elapsed / dwell))
            progressFill = ratio
            if ratio >= 1 {
                nextSlide()
                return
            }
            try? await Task.sleep(nanoseconds: 16_000_000)
        }
    }

    @MainActor
    private func triggerShare() {
        guard !sharing else { return }
        sharing = true
        sharePaused = true
        let rendered = RecapShare.image(for: summary, colors: colors)
        shareImageItem = ShareableRecapImage(image: rendered)
    }

    @MainActor
    private func loadTrackGradientColors() async {
        let topFive = Array(summary.top.tracks.prefix(5))
        guard !topFive.isEmpty else { return }
        var resolved: [Color] = []
        resolved.reserveCapacity(topFive.count)
        for (idx, track) in topFive.enumerated() {
            let fallback = Self.trackGradientFallbacks[idx % Self.trackGradientFallbacks.count]
            let dominant: String
            if !isScreenshotMode, let extracted = await ClayTint.extractHex(fromArtwork: track.artwork) {
                dominant = extracted
            } else {
                dominant = fallback
            }
            guard !Task.isCancelled else { return }
            resolved.append(RecapStoryFormat.normalizedTrackGradientColor(dominant))
        }
        trackGradientColors = resolved
    }
}

private struct ShareableRecapImage: Identifiable {
    let id = UUID()
    let image: UIImage
}

private struct RecapActivitySheet: UIViewControllerRepresentable {
    let image: UIImage
    let caption: String

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [image, caption], applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

// MARK: - Story Chrome & Stage Background

private struct StoryStageBackground: View {
    let slide: RecapStorySlide
    let summary: RecapSummary
    let palette: RecapStoryPalette
    let trackGradientColors: [Color]
    let spotlightSettled: Bool
    let paused: Bool
    let reducedMotion: Bool

    @State private var driftUp = false

    private var ambientArtwork: String? {
        if slide.kind == .topTrack {
            let art = summary.top.tracks.first?.artwork?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (art?.isEmpty == false) ? art : nil
        }
        if slide.kind == .topAlbum && spotlightSettled {
            let art = summary.top.albums.first?.artwork?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (art?.isEmpty == false) ? art : nil
        }
        return nil
    }

    private var isSpotlight: Bool {
        slide.kind == .topArtist || slide.kind == .topAlbum
    }

    var body: some View {
        ZStack {
            Color(openfyHex: "#07080A")

            if slide.kind == .topTracks {
                topTracksBackdrop
            } else {
                tonalStageBackdrop
            }

            if let ambientArtwork {
                AmbientBackground(artwork: ambientArtwork, isPlaying: !paused && !reducedMotion)

                LinearGradient(
                    stops: [
                        .init(color: Color(openfyHex: "#060910").opacity(0.52), location: 0.0),
                        .init(color: Color(openfyHex: "#060910").opacity(0.37), location: 0.48),
                        .init(color: Color(openfyHex: "#060910").opacity(0.73), location: 0.84),
                        .init(color: Color(openfyHex: "#060910").opacity(0.85), location: 1.0),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var topTracksBackdrop: some View {
        let stops: [Gradient.Stop] = {
            if trackGradientColors.count <= 1 {
                let c = trackGradientColors.first ?? palette.bgTop
                return [.init(color: c, location: 0), .init(color: c, location: 1)]
            }
            var list: [Gradient.Stop] = [.init(color: trackGradientColors[0], location: 0)]
            let denom = Double(trackGradientColors.count - 1)
            for (idx, color) in trackGradientColors.enumerated() {
                list.append(.init(color: color, location: 0.32 + (Double(idx) / denom) * 0.50))
            }
            list.append(.init(color: trackGradientColors.last ?? palette.bgBot, location: 1))
            return list
        }()

        return GeometryReader { proxy in
            ZStack {
                LinearGradient(stops: stops, startPoint: .top, endPoint: .bottom)
                    .scaleEffect(reducedMotion ? 1.0 : 1.08)
                    .offset(y: reducedMotion || paused ? 0 : (driftUp ? -proxy.size.height * 0.025 : proxy.size.height * 0.025))
                    .onAppear {
                        guard !reducedMotion else { return }
                        withAnimation(.easeInOut(duration: 9).repeatForever(autoreverses: true)) {
                            driftUp = true
                        }
                    }

                LinearGradient(
                    stops: [
                        .init(color: Color(openfyHex: "#060910").opacity(0.48), location: 0.0),
                        .init(color: Color(openfyHex: "#060910").opacity(0.44), location: 0.20),
                        .init(color: Color(openfyHex: "#060910").opacity(0.22), location: 0.38),
                        .init(color: Color(openfyHex: "#060910").opacity(0.20), location: 0.84),
                        .init(color: Color(openfyHex: "#060910").opacity(0.28), location: 1.0),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .clipped()
        }
    }

    private var tonalStageBackdrop: some View {
        Canvas { context, size in
            let rect = CGRect(origin: .zero, size: size)
            let maxDim = max(size.width, size.height)

            context.fill(
                Path(rect),
                with: .linearGradient(
                    Gradient(colors: [palette.bgMid, palette.bgBot]),
                    startPoint: .zero,
                    endPoint: CGPoint(x: 0, y: size.height)
                )
            )
            context.fill(
                Path(rect),
                with: .radialGradient(
                    Gradient(colors: [palette.bgTop, .clear]),
                    center: CGPoint(x: size.width * 0.18, y: size.height * 0.08),
                    startRadius: 0,
                    endRadius: maxDim * 0.72
                )
            )
            context.fill(
                Path(rect),
                with: .radialGradient(
                    Gradient(colors: [palette.bgOrb, .clear]),
                    center: CGPoint(x: size.width * 0.88, y: size.height * 0.92),
                    startRadius: 0,
                    endRadius: maxDim * 0.65
                )
            )

            if !isSpotlight {
                func strokeCircle(center: CGPoint, radius: CGFloat, color: Color, lineWidth: CGFloat) {
                    let circleRect = CGRect(
                        x: center.x - radius,
                        y: center.y - radius,
                        width: radius * 2,
                        height: radius * 2
                    )
                    context.stroke(Path(ellipseIn: circleRect), with: .color(color), lineWidth: lineWidth)
                }

                strokeCircle(
                    center: CGPoint(x: size.width * 0.85, y: size.height * 0.25),
                    radius: size.width * 0.46,
                    color: palette.accent.opacity(0.18),
                    lineWidth: 1.5
                )
                strokeCircle(
                    center: CGPoint(x: size.width * 0.85, y: size.height * 0.25),
                    radius: size.width * 0.67,
                    color: Color.white.opacity(0.11),
                    lineWidth: 1
                )
                strokeCircle(
                    center: CGPoint(x: size.width * 0.15, y: size.height * 0.83),
                    radius: size.width * 0.54,
                    color: palette.accentAlt.opacity(0.17),
                    lineWidth: 1.5
                )
            }
        }
    }
}

private struct StoryProgressBar: View {
    let total: Int
    let currentIndex: Int
    let activeFill: Double

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<max(1, total), id: \.self) { idx in
                let fill: Double = {
                    if idx < currentIndex { return 1 }
                    if idx == currentIndex { return min(1, max(0, activeFill)) }
                    return 0
                }()
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.white.opacity(0.27))
                        if fill > 0 {
                            Capsule()
                                .fill(Color.white)
                                .frame(width: proxy.size.width * fill)
                        }
                    }
                }
                .frame(height: 3.5)
            }
        }
        .accessibilityElement(children: .ignore)
    }
}

private struct StoryCircleButton: View {
    let systemImage: String
    let accessibilityLabel: String
    var accessibilityValue: String? = nil
    let identifier: String
    var enabled: Bool = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Color.white.opacity(enabled ? 1 : 0.45))
                .frame(width: 44, height: 44)
                .background(Circle().fill(Color(openfyHex: "#080B12").opacity(0.35)))
                .overlay(Circle().strokeBorder(Color.white.opacity(0.32), lineWidth: 1.5))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(accessibilityValue ?? "")
        .accessibilityIdentifier(identifier)
    }
}

private struct RecapBrandMark: View {
    let accent: Color

    var body: some View {
        Canvas { context, size in
            let w = size.width
            let h = size.height
            let radius = (112.0 / 512.0) * w
            let bg = Color(openfyHex: "#09090B")

            context.fill(
                Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: radius),
                with: .color(bg)
            )
            let center = CGPoint(x: w / 2, y: h / 2)
            let outerR = (155.0 / 512.0) * w
            context.fill(
                Path(ellipseIn: CGRect(x: center.x - outerR, y: center.y - outerR, width: outerR * 2, height: outerR * 2)),
                with: .color(accent)
            )
            let ringR = (91.0 / 512.0) * w
            context.stroke(
                Path(ellipseIn: CGRect(x: center.x - ringR, y: center.y - ringR, width: ringR * 2, height: ringR * 2)),
                with: .color(bg),
                lineWidth: (18.0 / 512.0) * w
            )
            let dotR = (29.0 / 512.0) * w
            context.fill(
                Path(ellipseIn: CGRect(x: center.x - dotR, y: center.y - dotR, width: dotR * 2, height: dotR * 2)),
                with: .color(bg)
            )
            var stem = Path()
            stem.move(to: CGPoint(x: (304.0 / 512.0) * w, y: (161.0 / 512.0) * h))
            stem.addLine(to: CGPoint(x: (304.0 / 512.0) * w, y: (272.0 / 512.0) * h))
            context.stroke(stem, with: .color(accent), lineWidth: (33.0 / 512.0) * w)
        }
    }
}

private struct StoryHead: View {
    let title: String
    let subtitle: String?
    let palette: RecapStoryPalette
    var large: Bool = false

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(OpenfyType.font(
                    size: large ? 34 : 28,
                    weight: .bold,
                    relativeTo: large ? .largeTitle : .title
                ))
                .tracking(-0.8)
                .foregroundStyle(Color.white)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 2)
                .minimumScaleFactor(0.8)
                .accessibilityAddTraits(.isHeader)

            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(OpenfyType.font(size: 15, weight: .medium, relativeTo: .callout))
                    .foregroundStyle(palette.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct AnimatedCountText: View {
    let target: Int
    let reducedMotion: Bool
    var fromOne: Bool = false
    let format: (Int) -> String

    @State private var displayed: Int

    init(target: Int, reducedMotion: Bool, fromOne: Bool = false, format: @escaping (Int) -> String) {
        self.target = target
        self.reducedMotion = reducedMotion
        self.fromOne = fromOne
        self.format = format
        _displayed = State(initialValue: reducedMotion ? target : max(0, target))
    }

    var body: some View {
        Text(format(reducedMotion ? target : displayed))
            .monospacedDigit()
            .task(id: "\(target):\(reducedMotion)") {
                if reducedMotion || target <= 0 {
                    displayed = target
                    return
                }
                let start = (fromOne || target <= 30) ? 1 : Int((Double(target) * 0.65).rounded())
                displayed = start
                let duration: TimeInterval = 0.72
                let begin = ProcessInfo.processInfo.systemUptime
                while !Task.isCancelled {
                    let t = min(1, max(0, (ProcessInfo.processInfo.systemUptime - begin) / duration))
                    let inv = 1 - t
                    let eased = 1 - inv * inv * inv
                    displayed = Int((Double(start) + Double(target - start) * eased).rounded())
                    if t >= 1 { break }
                    try? await Task.sleep(nanoseconds: 16_000_000)
                }
                displayed = target
            }
    }
}

// MARK: - Individual Slide Views

private struct SlideIntroView: View {
    let summary: RecapSummary
    let palette: RecapStoryPalette

    private var covers: [String] {
        RecapStoryFormat.coverURLs(from: summary, max: 3)
    }

    private var year: Int {
        RecapStoryFormat.periodYear(summary.periodId)
    }

    private var title: String {
        summary.partial ? "Tu \(year) hasta ahora" : "Tu \(year) en Openfy"
    }

    var body: some View {
        let c0 = covers.first
        let c1 = covers.count > 1 ? covers[1] : c0
        let c2 = covers.count > 2 ? covers[2] : c0

        VStack(alignment: .leading, spacing: 18) {
            GeometryReader { proxy in
                let mainSize = min(proxy.size.width * 0.54, proxy.size.height * 0.66, 204)
                let secSize = min(proxy.size.width * 0.38, proxy.size.height * 0.46, 144)
                let terSize = min(proxy.size.width * 0.35, proxy.size.height * 0.42, 132)
                let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)

                ZStack {
                    RecapMediaTile(
                        artwork: c0,
                        fallbackInitial: nil,
                        palette: palette,
                        resolutionPoints: mainSize,
                        largeMonogram: false
                    )
                    .frame(width: mainSize, height: mainSize)
                    .clipShape(shape)
                    .overlay(shape.strokeBorder(palette.accent, lineWidth: 2))
                    .shadow(color: Color.black.opacity(0.42), radius: 18, x: 0, y: 10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .offset(y: 20)

                    RecapMediaTile(
                        artwork: c1,
                        fallbackInitial: nil,
                        palette: palette,
                        resolutionPoints: secSize,
                        largeMonogram: false
                    )
                    .frame(width: secSize, height: secSize)
                    .clipShape(shape)
                    .overlay(shape.strokeBorder(palette.accentAlt, lineWidth: 2))
                    .shadow(color: Color.black.opacity(0.38), radius: 16, x: 0, y: 8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)

                    RecapMediaTile(
                        artwork: c2,
                        fallbackInitial: nil,
                        palette: palette,
                        resolutionPoints: terSize,
                        largeMonogram: false
                    )
                    .frame(width: terSize, height: terSize)
                    .clipShape(shape)
                    .overlay(shape.strokeBorder(palette.border, lineWidth: 2))
                    .shadow(color: Color.black.opacity(0.38), radius: 16, x: 0, y: 8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .offset(x: -14, y: -4)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityHidden(true)

            StoryHead(
                title: title,
                subtitle: "Un recorrido por tu biblioteca local y tus descubrimientos.",
                palette: palette,
                large: true
            )

            VStack(spacing: 14) {
                Rectangle()
                    .fill(palette.hairline)
                    .frame(height: 1.5)
                    .accessibilityHidden(true)

                HStack(spacing: 10) {
                    Text(RecapStoryFormat.dateRange(from: summary.from, to: summary.to))
                        .font(OpenfyType.font(size: 14.5, weight: .semibold, relativeTo: .footnote))
                        .foregroundStyle(palette.textMuted)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Text(RecapStoryFormat.activeDaysText(summary.totals.activeDays))
                        .font(OpenfyType.font(size: 14.5, weight: .semibold, relativeTo: .footnote).monospacedDigit())
                        .foregroundStyle(palette.textMuted)
                }
            }
        }
        .padding(.horizontal, 22)
        .padding(.top, 8)
        .padding(.bottom, 18)
    }
}

private struct SlideMinutesView: View {
    let summary: RecapSummary
    let palette: RecapStoryPalette
    let reducedMotion: Bool

    private var totalMinutes: Int {
        RecapStoryFormat.minutesInt(from: summary.totals.listenedMs)
    }

    private var subtitle: String {
        let hours = totalMinutes / 60
        let mins = totalMinutes % 60
        if hours > 0 {
            return "Equivale a \(RecapStoryFormat.hoursText(hours)) y \(RecapStoryFormat.minutesText(mins)) sin parar."
        }
        return "Equivale a \(RecapStoryFormat.minutesText(mins)) de escucha continua."
    }

    var body: some View {
        let heroShape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        let statShape = RoundedRectangle(cornerRadius: 16, style: .continuous)

        VStack(alignment: .leading, spacing: 18) {
            StoryHead(title: "Tu tiempo con la música", subtitle: subtitle, palette: palette)

            Spacer(minLength: 8)

            VStack(alignment: .leading, spacing: 8) {
                AnimatedCountText(target: totalMinutes, reducedMotion: reducedMotion) {
                    RecapStoryFormat.integer($0)
                }
                .font(OpenfyType.font(size: 72, weight: .bold, relativeTo: .largeTitle))
                .tracking(-2)
                .foregroundStyle(Color.white)
                .lineLimit(1)
                .minimumScaleFactor(0.55)

                Text("minutos escuchados")
                    .font(OpenfyType.font(size: 21, weight: .bold, relativeTo: .title3))
                    .foregroundStyle(palette.accent)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 22)
            .padding(.vertical, 28)
            .background(heroShape.fill(palette.surface))
            .overlay(heroShape.strokeBorder(palette.border, lineWidth: 2))
            .shadow(color: Color.black.opacity(0.38), radius: 18, x: 0, y: 10)
            .accessibilityElement(children: .combine)

            Spacer(minLength: 8)

            HStack(spacing: 8) {
                statTile(
                    value: RecapStoryFormat.integer(summary.totals.plays),
                    label: "reproducciones",
                    shape: statShape
                )
                statTile(
                    value: RecapStoryFormat.integer(summary.totals.distinctTracks),
                    label: "canciones",
                    shape: statShape
                )
                statTile(
                    value: RecapStoryFormat.integer(summary.totals.distinctArtists),
                    label: "artistas",
                    shape: statShape
                )
            }
        }
        .padding(.horizontal, 22)
        .padding(.top, 8)
        .padding(.bottom, 18)
    }

    private func statTile(value: String, label: String, shape: RoundedRectangle) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value)
                .font(OpenfyType.font(size: 22, weight: .bold, relativeTo: .title3).monospacedDigit())
                .foregroundStyle(Color.white)
                .lineLimit(1)
                .minimumScaleFactor(0.75)

            Text(label)
                .font(OpenfyType.font(size: 13, weight: .semibold, relativeTo: .caption))
                .foregroundStyle(palette.textMuted)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 13)
        .background(shape.fill(palette.surface))
        .overlay(shape.strokeBorder(palette.border, lineWidth: 1.5))
        .accessibilityElement(children: .combine)
    }
}

private struct SlideTopTrackView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let summary: RecapSummary
    let palette: RecapStoryPalette

    var body: some View {
        if let track = summary.top.tracks.first {
            let subject = RecapStoryFormat.readySubject(for: summary.periodId)
            let subtitle = track.plays > 0
                ? "Sonó \(RecapStoryFormat.playsFullText(track.plays)) en \(subject)."
                : "Acumuló \(RecapStoryFormat.minutesText(RecapStoryFormat.minutesInt(from: track.listenedMs))) en \(subject)."
            let artShape = RoundedRectangle(cornerRadius: 24, style: .continuous)
            let cardShape = RoundedRectangle(cornerRadius: 20, style: .continuous)

            let content = VStack(alignment: .leading, spacing: 16) {
                StoryHead(title: "La que más tiempo escuchaste", subtitle: subtitle, palette: palette)

                GeometryReader { proxy in
                    let side = min(proxy.size.width * 0.72, proxy.size.height * 0.88, 248)
                    RecapMediaTile(
                        artwork: track.artwork,
                        fallbackInitial: nil,
                        palette: palette,
                        resolutionPoints: max(side, 220),
                        largeMonogram: false
                    )
                    .frame(width: side, height: side)
                    .clipShape(artShape)
                    .overlay(artShape.strokeBorder(palette.accent, lineWidth: 2.5))
                    .shadow(color: Color.black.opacity(0.45), radius: 20, x: 0, y: 12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(minHeight: typeSize.isAccessibilitySize ? 175 : 0, maxHeight: .infinity)

                VStack(alignment: .leading, spacing: 6) {
                    Text(track.title)
                        .font(OpenfyType.font(size: 24, weight: .bold, relativeTo: .title2))
                        .foregroundStyle(Color.white)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 2)

                    Text(track.artist)
                        .font(OpenfyType.font(size: 16.5, weight: .bold, relativeTo: .headline))
                        .foregroundStyle(palette.accent)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 1)

                    Rectangle()
                        .fill(palette.hairline)
                        .frame(height: 1)
                        .padding(.vertical, 4)
                        .accessibilityHidden(true)

                    let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 10))
                    layout {
                        Text(track.album.flatMap { $0.isEmpty ? nil : "Álbum \($0)" } ?? "Sencillo")
                            .font(OpenfyType.font(size: 14.5, weight: .semibold, relativeTo: .subheadline))
                            .foregroundStyle(palette.textMuted)
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        Text("\(RecapStoryFormat.minutes(track.listenedMs)) min")
                            .font(OpenfyType.font(size: 16.5, weight: .bold, relativeTo: .headline).monospacedDigit())
                            .foregroundStyle(Color.white)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 16)
                .background(cardShape.fill(Color(openfyHex: "#0A0E16").opacity(0.76)))
                .overlay(cardShape.strokeBorder(Color.white.opacity(0.24), lineWidth: 1.5))
                .accessibilityElement(children: .combine)
            }
            .padding(.horizontal, 22)
            .padding(.top, 8)
            .padding(.bottom, 18)
            if typeSize.isAccessibilitySize {
                ScrollView { content }
            } else {
                content
            }
        }
    }
}

private struct SlideTopTracksView: View {
    let summary: RecapSummary
    let palette: RecapStoryPalette

    var body: some View {
        let tracks = summary.top.tracks
        if let lead = tracks.first {
            let subject = RecapStoryFormat.readySubject(for: summary.periodId)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 12) {
                    StoryHead(
                        title: "Tus \(tracks.count) canciones",
                        subtitle: "Las pistas que marcaron el pulso de \(subject).",
                        palette: palette
                    )

                    StoryHeroRankCard(
                        title: lead.title,
                        subtitle: lead.artist,
                        metric: "\(RecapStoryFormat.minutes(lead.listenedMs)) min · \(RecapStoryFormat.integer(lead.plays)) rep.",
                        artwork: lead.artwork,
                        palette: palette,
                        darkOverlay: true,
                        isArtist: false,
                        vinylDisc: false,
                        fallbackInitial: nil
                    )

                    VStack(spacing: 8) {
                        ForEach(Array(tracks.dropFirst().prefix(4).enumerated()), id: \.element.id) { idx, track in
                            StoryRankedRowCard(
                                rank: idx + 2,
                                title: track.title,
                                subtitle: track.artist,
                                primaryVal: "\(RecapStoryFormat.minutes(track.listenedMs)) min",
                                secondaryVal: "\(RecapStoryFormat.integer(track.plays)) rep.",
                                artwork: track.artwork,
                                palette: palette,
                                darkOverlay: true,
                                circle: false,
                                fallbackInitial: nil,
                                highlightFirst: false
                            )
                        }
                    }
                }
                .padding(.horizontal, 22)
                .padding(.top, 8)
                .padding(.bottom, 18)
            }
        }
    }
}

private struct SlideTopArtistsView: View {
    let summary: RecapSummary
    let palette: RecapStoryPalette

    var body: some View {
        let artists = RecapStoryFormat.displayedArtists(for: summary)
        if let lead = artists.first {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 12) {
                    StoryHead(
                        title: artists.count == 5 ? "Tus 5 artistas del año" : "Tus \(artists.count) artistas del año",
                        subtitle: "De \(RecapStoryFormat.integer(summary.totals.distinctArtists)) artistas distintos, \(artists.count) lideraron tu escucha.",
                        palette: palette
                    )

                    StoryHeroRankCard(
                        title: lead.name,
                        subtitle: nil,
                        metric: "\(RecapStoryFormat.minutes(lead.listenedMs)) min · \(RecapStoryFormat.integer(lead.plays)) rep.",
                        artwork: lead.artwork,
                        palette: palette,
                        darkOverlay: false,
                        isArtist: true,
                        vinylDisc: false,
                        fallbackInitial: lead.name
                    )

                    VStack(spacing: 8) {
                        ForEach(Array(artists.dropFirst().prefix(4).enumerated()), id: \.offset) { idx, artist in
                            StoryRankedRowCard(
                                rank: idx + 2,
                                title: artist.name,
                                subtitle: "\(RecapStoryFormat.integer(artist.plays)) rep.",
                                primaryVal: "\(RecapStoryFormat.minutes(artist.listenedMs)) min",
                                secondaryVal: nil,
                                artwork: artist.artwork,
                                palette: palette,
                                darkOverlay: false,
                                circle: true,
                                fallbackInitial: artist.name,
                                highlightFirst: false
                            )
                        }
                    }
                }
                .padding(.horizontal, 22)
                .padding(.top, 8)
                .padding(.bottom, 18)
            }
        }
    }
}

private struct SlideTopAlbumsView: View {
    let summary: RecapSummary
    let palette: RecapStoryPalette

    var body: some View {
        let albums = summary.top.albums
        if let lead = albums.first {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 12) {
                    StoryHead(
                        title: albums.count == 5 ? "Tus 5 discos del año" : "Tus \(albums.count) discos del año",
                        subtitle: "El tiempo que le dedicaste a cada disco.",
                        palette: palette
                    )

                    StoryHeroRankCard(
                        title: lead.name,
                        subtitle: lead.subtitle,
                        metric: "\(RecapStoryFormat.minutes(lead.listenedMs)) min · \(RecapStoryFormat.integer(lead.plays)) rep.",
                        artwork: lead.artwork,
                        palette: palette,
                        darkOverlay: false,
                        isArtist: false,
                        vinylDisc: true,
                        fallbackInitial: nil
                    )

                    VStack(spacing: 8) {
                        ForEach(Array(albums.dropFirst().prefix(4).enumerated()), id: \.offset) { idx, album in
                            StoryRankedRowCard(
                                rank: idx + 2,
                                title: album.name,
                                subtitle: album.subtitle,
                                primaryVal: "\(RecapStoryFormat.minutes(album.listenedMs)) min",
                                secondaryVal: "\(RecapStoryFormat.integer(album.plays)) rep.",
                                artwork: album.artwork,
                                palette: palette,
                                darkOverlay: false,
                                circle: false,
                                fallbackInitial: nil,
                                highlightFirst: false
                            )
                        }
                    }
                }
                .padding(.horizontal, 22)
                .padding(.top, 8)
                .padding(.bottom, 18)
            }
        }
    }
}

private struct StoryHeroRankCard: View {
    let title: String
    let subtitle: String?
    let metric: String
    let artwork: String?
    let palette: RecapStoryPalette
    let darkOverlay: Bool
    let isArtist: Bool
    let vinylDisc: Bool
    let fallbackInitial: String?

    var body: some View {
        let cardShape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        let bg = darkOverlay ? Color(openfyHex: "#080C16").opacity(0.78) : palette.surfaceRaised

        HStack(spacing: 14) {
            if vinylDisc {
                ZStack(alignment: .leading) {
                    Circle()
                        .fill(
                            RadialGradient(
                                stops: [
                                    .init(color: palette.accent, location: 0.0),
                                    .init(color: palette.accent, location: 0.28),
                                    .init(color: Color(openfyHex: "#120910"), location: 0.30),
                                    .init(color: Color(openfyHex: "#3B1C2A"), location: 0.62),
                                    .init(color: Color(openfyHex: "#140A10"), location: 1.0),
                                ],
                                center: .center,
                                startRadius: 0,
                                endRadius: 42
                            )
                        )
                        .frame(width: 84, height: 84)
                        .overlay(Circle().strokeBorder(palette.border, lineWidth: 1.5))
                        .frame(maxWidth: .infinity, alignment: .trailing)

                    let coverShape = RoundedRectangle(cornerRadius: 12, style: .continuous)
                    RecapMediaTile(
                        artwork: artwork,
                        fallbackInitial: nil,
                        palette: palette,
                        resolutionPoints: 92,
                        largeMonogram: false
                    )
                    .frame(width: 92, height: 92)
                    .clipShape(coverShape)
                    .overlay(coverShape.strokeBorder(palette.accent, lineWidth: 2))
                }
                .frame(width: 112, height: 92)
                .accessibilityHidden(true)
            } else {
                let artSize: CGFloat = isArtist ? 96 : 92
                Group {
                    if isArtist {
                        RecapMediaTile(
                            artwork: artwork,
                            fallbackInitial: fallbackInitial,
                            palette: palette,
                            resolutionPoints: artSize,
                            largeMonogram: false
                        )
                        .clipShape(Circle())
                        .overlay(Circle().strokeBorder(palette.accent, lineWidth: 3))
                    } else {
                        let artShape = RoundedRectangle(cornerRadius: 14, style: .continuous)
                        RecapMediaTile(
                            artwork: artwork,
                            fallbackInitial: fallbackInitial,
                            palette: palette,
                            resolutionPoints: artSize,
                            largeMonogram: false
                        )
                        .clipShape(artShape)
                        .overlay(artShape.strokeBorder(palette.accent, lineWidth: 2))
                    }
                }
                .frame(width: artSize, height: artSize)
                .accessibilityHidden(true)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Puesto 1")
                    .font(OpenfyType.font(size: 12.5, weight: .bold, relativeTo: .caption))
                    .foregroundStyle(palette.onAccent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(palette.accent))

                Text(title)
                    .font(OpenfyType.font(size: 20, weight: .bold, relativeTo: .title3))
                    .foregroundStyle(Color.white)
                    .lineLimit(2)

                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(OpenfyType.font(size: 14, weight: .semibold, relativeTo: .subheadline))
                        .foregroundStyle(palette.textMuted)
                        .lineLimit(1)
                }

                Text(metric)
                    .font(OpenfyType.font(size: 14, weight: .bold, relativeTo: .subheadline).monospacedDigit())
                    .foregroundStyle(palette.accent)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .background(cardShape.fill(bg))
        .overlay(cardShape.strokeBorder(palette.accent, lineWidth: 2))
        .shadow(color: Color.black.opacity(0.35), radius: 14, x: 0, y: 8)
        .accessibilityElement(children: .combine)
    }
}

private struct StoryRankedRowCard: View {
    let rank: Int
    let title: String
    let subtitle: String
    let primaryVal: String
    let secondaryVal: String?
    let artwork: String?
    let palette: RecapStoryPalette
    let darkOverlay: Bool
    let circle: Bool
    let fallbackInitial: String?
    let highlightFirst: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
        let bg: Color = {
            if darkOverlay { return Color(openfyHex: "#080C16").opacity(0.76) }
            if highlightFirst { return palette.surfaceRaised }
            return palette.surface
        }()
        let border: Color = {
            if highlightFirst { return palette.accent }
            if darkOverlay { return Color.white.opacity(0.24) }
            return palette.border
        }()

        HStack(spacing: 10) {
            Text("\(rank)")
                .font(OpenfyType.font(size: 17, weight: .bold, relativeTo: .headline).monospacedDigit())
                .foregroundStyle(palette.accent)
                .frame(width: 22, alignment: .center)

            Group {
                if circle {
                    RecapMediaTile(
                        artwork: artwork,
                        fallbackInitial: fallbackInitial,
                        palette: palette,
                        resolutionPoints: 48,
                        largeMonogram: false
                    )
                    .clipShape(Circle())
                    .overlay(Circle().strokeBorder(palette.border, lineWidth: 1.5))
                } else {
                    let artShape = RoundedRectangle(cornerRadius: 9, style: .continuous)
                    RecapMediaTile(
                        artwork: artwork,
                        fallbackInitial: fallbackInitial,
                        palette: palette,
                        resolutionPoints: 48,
                        largeMonogram: false
                    )
                    .clipShape(artShape)
                    .overlay(artShape.strokeBorder(palette.border, lineWidth: 1.5))
                }
            }
            .frame(width: 48, height: 48)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(OpenfyType.font(size: 15, weight: .bold, relativeTo: .subheadline))
                    .foregroundStyle(Color.white)
                    .lineLimit(2)

                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(OpenfyType.font(size: 13.5, weight: .regular, relativeTo: .footnote))
                        .foregroundStyle(palette.textMuted)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .trailing, spacing: 2) {
                Text(primaryVal)
                    .font(OpenfyType.font(size: 14.5, weight: .bold, relativeTo: .subheadline).monospacedDigit())
                    .foregroundStyle(Color.white)
                    .lineLimit(1)

                if let secondaryVal, !secondaryVal.isEmpty {
                    Text(secondaryVal)
                        .font(OpenfyType.font(size: 13, weight: .semibold, relativeTo: .caption).monospacedDigit())
                        .foregroundStyle(palette.accent)
                        .lineLimit(1)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(shape.fill(bg))
        .overlay(shape.strokeBorder(border, lineWidth: highlightFirst ? 2 : 1.5))
        .accessibilityElement(children: .combine)
    }
}

private struct SlideTopGenresView: View {
    let summary: RecapSummary
    let palette: RecapStoryPalette
    let reducedMotion: Bool

    @State private var fillFactor: Double = 0

    var body: some View {
        let genres = Array(summary.top.genres.prefix(5))
        if let topGenre = genres.first {
            let sumMs = max(Int64(1), genres.reduce(Int64(0)) { $0 + $1.listenedMs })
            let maxMs = max(Int64(1), genres.map(\.listenedMs).max() ?? 1)
            let pct = Int(((Double(topGenre.listenedMs) / Double(sumMs)) * 100.0).rounded())
            let panelShape = RoundedRectangle(cornerRadius: 22, style: .continuous)

            VStack(alignment: .leading, spacing: 14) {
                StoryHead(
                    title: "\(topGenre.name) marcó el tono",
                    subtitle: "\(pct) % de tu escucha con género sonó aquí.",
                    palette: palette
                )

                VStack(spacing: 16) {
                    ForEach(Array(genres.enumerated()), id: \.offset) { idx, genre in
                        let isFirst = idx == 0
                        let ratio = max(0.04, min(1.0, Double(genre.listenedMs) / Double(maxMs)))
                        let effectiveFill = max(0.04, ratio * (reducedMotion ? 1.0 : fillFactor))

                        VStack(alignment: .leading, spacing: 7) {
                            HStack(spacing: 8) {
                                Text("\(idx + 1). \(genre.name)")
                                    .font(OpenfyType.font(
                                        size: isFirst ? 19 : 16.5,
                                        weight: .bold,
                                        relativeTo: isFirst ? .title3 : .headline
                                    ))
                                    .foregroundStyle(isFirst ? palette.accent : Color.white)
                                    .lineLimit(1)
                                    .frame(maxWidth: .infinity, alignment: .leading)

                                Text("\(RecapStoryFormat.minutes(genre.listenedMs)) min")
                                    .font(OpenfyType.font(size: 14.5, weight: .bold, relativeTo: .subheadline).monospacedDigit())
                                    .foregroundStyle(palette.textMuted)
                            }

                            GeometryReader { proxy in
                                ZStack(alignment: .leading) {
                                    Capsule()
                                        .fill(palette.bgBot)
                                        .overlay(Capsule().strokeBorder(palette.border, lineWidth: 1.5))

                                    Capsule()
                                        .fill(isFirst ? palette.accent : palette.accentAlt)
                                        .frame(width: max(12, proxy.size.width * effectiveFill))
                                }
                            }
                            .frame(height: isFirst ? 19 : 14)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                .background(panelShape.fill(palette.surface))
                .overlay(panelShape.strokeBorder(palette.border, lineWidth: 1.5))
            }
            .padding(.horizontal, 22)
            .padding(.top, 8)
            .padding(.bottom, 18)
            .onAppear {
                if reducedMotion {
                    fillFactor = 1
                } else {
                    fillFactor = 0
                    withAnimation(.easeOut(duration: 0.68)) {
                        fillFactor = 1
                    }
                }
            }
        }
    }
}

private struct SlideHourView: View {
    let summary: RecapSummary
    let palette: RecapStoryPalette
    let reducedMotion: Bool

    @State private var barFactor: Double = 0

    var body: some View {
        let favHour = summary.habits.favoriteHour ?? 0
        let hours = Array(summary.habits.hours.prefix(24))
        let paddedHours = hours + Array(repeating: 0, count: max(0, 24 - hours.count))
        let peakMinutes = paddedHours.indices.contains(favHour) ? paddedHours[favHour] : 0
        let maxMins = max(1, paddedHours.max() ?? 1)
        let start = RecapStoryFormat.hourLabel(favHour)
        let end = RecapStoryFormat.hourLabel((favHour + 1) % 24)
        let panelShape = RoundedRectangle(cornerRadius: 22, style: .continuous)

        VStack(alignment: .leading, spacing: 14) {
            StoryHead(
                title: "Tu hora favorita",
                subtitle: "Entre las \(start) y las \(end) concentraste \(RecapStoryFormat.minutesText(peakMinutes)).",
                palette: palette
            )

            VStack(spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text(start)
                        .font(OpenfyType.font(size: 38, weight: .bold, relativeTo: .largeTitle).monospacedDigit())
                        .foregroundStyle(palette.accent)

                    Spacer()

                    Text("\(RecapStoryFormat.minutesText(peakMinutes)) en esa hora")
                        .font(OpenfyType.font(size: 14, weight: .semibold, relativeTo: .subheadline).monospacedDigit())
                        .foregroundStyle(palette.textMuted)
                }

                GeometryReader { proxy in
                    HStack(alignment: .bottom, spacing: 3) {
                        ForEach(0..<24, id: \.self) { hour in
                            let mins = paddedHours[hour]
                            let isPeak = hour == favHour
                            let baseFrac = mins > 0 ? max(0.08, Double(mins) / Double(maxMins)) : 0.04
                            let hFrac = max(0.04, baseFrac * (reducedMotion ? 1.0 : barFactor))

                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(isPeak ? palette.accent : palette.barMuted.opacity(0.65))
                                .frame(height: max(6, proxy.size.height * hFrac))
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        }
                    }
                }
                .frame(maxHeight: .infinity)
                .accessibilityHidden(true)

                HStack {
                    Text("00:00")
                    Spacer()
                    Text("06:00")
                    Spacer()
                    Text("12:00")
                    Spacer()
                    Text("18:00")
                    Spacer()
                    Text("23:00")
                }
                .font(OpenfyType.font(size: 12, weight: .semibold, relativeTo: .caption).monospacedDigit())
                .foregroundStyle(palette.textMuted)
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(panelShape.fill(palette.surface))
            .overlay(panelShape.strokeBorder(palette.border, lineWidth: 1.5))
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Escucha por hora: pico a las \(start) con \(RecapStoryFormat.minutesText(peakMinutes))")
        }
        .padding(.horizontal, 22)
        .padding(.top, 8)
        .padding(.bottom, 18)
        .onAppear {
            if reducedMotion {
                barFactor = 1
            } else {
                barFactor = 0
                withAnimation(.easeOut(duration: 0.6)) {
                    barFactor = 1
                }
            }
        }
    }
}

private struct SlideWeekdayView: View {
    let summary: RecapSummary
    let palette: RecapStoryPalette
    let reducedMotion: Bool

    @State private var barFactor: Double = 0

    var body: some View {
        let favDay = summary.habits.favoriteWeekday ?? 0
        let rawWeekdays = Array(summary.habits.weekdays.prefix(7))
        let paddedMs = rawWeekdays + Array(repeating: Int64(0), count: max(0, 7 - rawWeekdays.count))
        let weekdayMins = paddedMs.map(RecapStoryFormat.minutesInt(from:))
        let maxMins = max(1, weekdayMins.max() ?? 1)
        let sortedDays = paddedMs.enumerated().sorted { $0.element > $1.element }
        let secondDay = sortedDays.count > 1 && sortedDays[1].element > 0 ? sortedDays[1].offset : nil

        let favMins = weekdayMins.indices.contains(favDay) ? weekdayMins[favDay] : 0
        let subtitle: String = {
            if let secondDay {
                return "Sumaste \(RecapStoryFormat.minutesText(favMins)) en \(RecapStoryFormat.fullWeekday(favDay)), por delante del \(RecapStoryFormat.fullWeekday(secondDay))."
            }
            return "Sumaste \(RecapStoryFormat.minutesText(favMins)) en \(RecapStoryFormat.fullWeekday(favDay))."
        }()

        let panelShape = RoundedRectangle(cornerRadius: 22, style: .continuous)

        VStack(alignment: .leading, spacing: 14) {
            StoryHead(
                title: "Los \(RecapStoryFormat.pluralWeekday(favDay)) fueron tu día",
                subtitle: subtitle,
                palette: palette
            )

            HStack(alignment: .bottom, spacing: 6) {
                ForEach(0..<7, id: \.self) { day in
                    let mins = weekdayMins[day]
                    let isPeak = day == favDay
                    let baseFrac = mins > 0 ? max(0.06, Double(mins) / Double(maxMins)) : 0.03
                    let hFrac = max(0.03, baseFrac * (reducedMotion ? 1.0 : barFactor))

                    VStack(spacing: 7) {
                        Text(RecapStoryFormat.integer(mins))
                            .font(OpenfyType.font(size: 12.5, weight: isPeak ? .bold : .semibold, relativeTo: .caption).monospacedDigit())
                            .foregroundStyle(isPeak ? palette.accent : palette.textMuted)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)

                        GeometryReader { proxy in
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(isPeak ? palette.accent : palette.barMuted)
                                .frame(height: max(6, proxy.size.height * hFrac))
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        }

                        Text(RecapStoryFormat.shortWeekday(day))
                            .font(OpenfyType.font(size: 13.5, weight: .bold, relativeTo: .caption))
                            .foregroundStyle(isPeak ? Color.white : palette.textMuted)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(RecapStoryFormat.capitalized(RecapStoryFormat.fullWeekday(day))), \(RecapStoryFormat.minutesText(mins))")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 18)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(panelShape.fill(palette.surface))
            .overlay(panelShape.strokeBorder(palette.border, lineWidth: 1.5))
        }
        .padding(.horizontal, 22)
        .padding(.top, 8)
        .padding(.bottom, 18)
        .onAppear {
            if reducedMotion {
                barFactor = 1
            } else {
                barFactor = 0
                withAnimation(.easeOut(duration: 0.6)) {
                    barFactor = 1
                }
            }
        }
    }
}

private struct SlideStreakView: View {
    let summary: RecapSummary
    let palette: RecapStoryPalette
    let reducedMotion: Bool

    var body: some View {
        let streak = summary.habits.longestStreak
        let biggest = summary.habits.biggestDay
        let cal = RecapStoryFormat.streakCalendarMonth(for: summary)
        let streakSubtitle: String? = streak.map {
            let (f, t) = RecapStoryFormat.streakSpan(from: $0.from, to: $0.to)
            return "Del \(f) al \(t) pusiste música cada día."
        }
        let calShape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        let biggestShape = RoundedRectangle(cornerRadius: 18, style: .continuous)

        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    AnimatedCountText(target: streak?.days ?? 0, reducedMotion: reducedMotion, fromOne: true) {
                        RecapStoryFormat.daysText($0)
                    }
                    .font(OpenfyType.font(size: 48, weight: .bold, relativeTo: .largeTitle))
                    .foregroundStyle(Color.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)

                    StoryHead(title: "Tu racha sin pausa", subtitle: streakSubtitle, palette: palette)
                }

                VStack(spacing: 10) {
                    HStack {
                        Text(cal.title)
                            .font(OpenfyType.font(size: 14, weight: .bold, relativeTo: .subheadline))
                            .foregroundStyle(palette.textMuted)
                        Spacer()
                        Text(RecapStoryFormat.activeDaysText(summary.totals.activeDays))
                            .font(OpenfyType.font(size: 14, weight: .bold, relativeTo: .subheadline).monospacedDigit())
                            .foregroundStyle(palette.textMuted)
                    }

                    let weeks = stride(from: 1, through: cal.dayCount, by: 7).map { start -> [Int] in
                        Array(start...min(cal.dayCount, start + 6))
                    }
                    VStack(spacing: 5) {
                        ForEach(Array(weeks.enumerated()), id: \.offset) { _, week in
                            HStack(spacing: 5) {
                                ForEach(0..<7, id: \.self) { col in
                                    if col < week.count {
                                        let dayNum = week[col]
                                        let iso = String(format: "%04d-%02d-%02d", cal.year, cal.month, dayNum)
                                        let inStreak = streak.map { iso >= $0.from && iso <= $0.to } ?? false
                                        let isBiggest = biggest?.day == iso
                                        let cellShape = RoundedRectangle(cornerRadius: 8, style: .continuous)

                                        Text("\(dayNum)")
                                            .font(OpenfyType.font(size: 13, weight: .bold, relativeTo: .caption).monospacedDigit())
                                            .foregroundStyle(inStreak ? palette.onAccent : palette.textMuted)
                                            .frame(maxWidth: .infinity)
                                            .frame(height: 32)
                                            .background(
                                                cellShape.fill(inStreak ? palette.accent : Color.white.opacity(0.08))
                                            )
                                            .overlay(
                                                cellShape.strokeBorder(
                                                    isBiggest ? Color.white : (inStreak ? palette.accent : Color.white.opacity(0.14)),
                                                    lineWidth: isBiggest ? 2 : 1
                                                )
                                            )
                                    } else {
                                        Color.clear
                                            .frame(maxWidth: .infinity)
                                            .frame(height: 32)
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(14)
                .background(calShape.fill(palette.surface))
                .overlay(calShape.strokeBorder(palette.border, lineWidth: 1.5))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(
                    streak.map {
                        let (f, t) = RecapStoryFormat.streakSpan(from: $0.from, to: $0.to)
                        return "Calendario de \(cal.title): racha del \(f) al \(t)"
                    } ?? "Calendario de \(cal.title)"
                )

                if let biggest {
                    let weekdayIdx = RecapStoryFormat.weekdayIndex(of: biggest.day)
                    let weekdayName = RecapStoryFormat.capitalized(RecapStoryFormat.fullWeekday(weekdayIdx))
                    let inStreak = streak.map { biggest.day >= $0.from && biggest.day <= $0.to } ?? false

                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Tu día más largo: \(RecapStoryFormat.dayMonth(biggest.day))")
                                .font(OpenfyType.font(size: 15, weight: .bold, relativeTo: .subheadline))
                                .foregroundStyle(Color.white)
                                .lineLimit(1)

                            Text(inStreak ? "\(weekdayName) dentro de tu mejor racha" : "\(weekdayName) con más música")
                                .font(OpenfyType.font(size: 13.5, weight: .regular, relativeTo: .footnote))
                                .foregroundStyle(palette.textMuted)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        Text("\(RecapStoryFormat.minutes(biggest.listenedMs)) min")
                            .font(OpenfyType.font(size: 20, weight: .bold, relativeTo: .title3).monospacedDigit())
                            .foregroundStyle(palette.accent)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                    .background(biggestShape.fill(palette.surfaceRaised))
                    .overlay(biggestShape.strokeBorder(palette.accent, lineWidth: 2))
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 8)
            .padding(.bottom, 18)
        }
    }
}

private struct SlideDiscoveriesView: View {
    let summary: RecapSummary
    let palette: RecapStoryPalette
    let reducedMotion: Bool

    var body: some View {
        let subject = RecapStoryFormat.readySubject(for: summary.periodId)
        let cardShape = RoundedRectangle(cornerRadius: 20, style: .continuous)

        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                StoryHead(
                    title: "Lo nuevo que llegó",
                    subtitle: "Música que escuchaste por primera vez en \(subject).",
                    palette: palette
                )

                HStack(spacing: 10) {
                    discoveryMetricCard(
                        target: summary.discoveries.newTracks,
                        label: "canciones nuevas",
                        shape: cardShape
                    )
                    discoveryMetricCard(
                        target: summary.discoveries.newArtists,
                        label: "artistas nuevos",
                        shape: cardShape
                    )
                }

                if !summary.discoveries.topNew.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Tus \(summary.discoveries.topNew.count) hallazgos más repetidos")
                            .font(OpenfyType.font(size: 15.5, weight: .bold, relativeTo: .headline))
                            .foregroundStyle(Color.white)

                        ForEach(Array(summary.discoveries.topNew.prefix(3).enumerated()), id: \.element.id) { idx, track in
                            StoryRankedRowCard(
                                rank: idx + 1,
                                title: track.title,
                                subtitle: track.artist,
                                primaryVal: "\(RecapStoryFormat.minutes(track.listenedMs)) min",
                                secondaryVal: "\(RecapStoryFormat.integer(track.plays)) rep.",
                                artwork: track.artwork,
                                palette: palette,
                                darkOverlay: false,
                                circle: false,
                                fallbackInitial: nil,
                                highlightFirst: idx == 0
                            )
                        }
                    }
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 8)
            .padding(.bottom, 18)
        }
    }

    private func discoveryMetricCard(target: Int, label: String, shape: RoundedRectangle) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            AnimatedCountText(target: target, reducedMotion: reducedMotion) {
                RecapStoryFormat.integer($0)
            }
            .font(OpenfyType.font(size: 44, weight: .bold, relativeTo: .largeTitle))
            .foregroundStyle(palette.accent)
            .lineLimit(1)
            .minimumScaleFactor(0.65)

            Text(label)
                .font(OpenfyType.font(size: 14, weight: .semibold, relativeTo: .subheadline))
                .foregroundStyle(palette.textMuted)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 16)
        .background(shape.fill(palette.surfaceRaised))
        .overlay(shape.strokeBorder(palette.border, lineWidth: 1.5))
        .accessibilityElement(children: .combine)
    }
}

private struct SlideSummaryView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let summary: RecapSummary
    let palette: RecapStoryPalette

    var body: some View {
        let periodLabel = RecapStoryFormat.periodLabel(periodId: summary.periodId, partial: summary.partial)
        let subject = RecapStoryFormat.readySubject(for: summary.periodId)
        let covers = RecapStoryFormat.coverURLs(from: summary, max: 4)
        let topTrack = summary.top.tracks.first
        let topArtist = summary.top.artists.first
        let topGenre = summary.top.genres.first
        let topAlbum = summary.top.albums.first
        let favWeekday = summary.habits.favoriteWeekday.map {
            RecapStoryFormat.capitalized(RecapStoryFormat.fullWeekday($0))
        } ?? "—"
        let streakDays = summary.habits.longestStreak?.days ?? 0
        let cardShape = RoundedRectangle(cornerRadius: 24, style: .continuous)

        let pairs: [(String, String)] = [
            ("Canción principal", topTrack?.title ?? "—"),
            ("Artista principal", topArtist?.name ?? "—"),
            (topGenre != nil ? "Género principal" : "Álbum principal", topGenre?.name ?? topAlbum?.name ?? "—"),
            ("Día favorito", favWeekday),
            ("Mejor racha", RecapStoryFormat.daysText(streakDays)),
            ("Canciones nuevas", RecapStoryFormat.integer(summary.discoveries.newTracks)),
        ]

        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                StoryHead(
                    title: "Así sonó \(subject)",
                    subtitle: "Todo tu resumen reunido en una tarjeta para guardar.",
                    palette: palette
                )

                VStack(alignment: .leading, spacing: 14) {
                    let headerLayout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
                    headerLayout {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(RecapStoryFormat.minutes(summary.totals.listenedMs))
                                .font(OpenfyType.font(size: 44, weight: .bold, relativeTo: .largeTitle).monospacedDigit())
                                .foregroundStyle(Color.white)
                                .lineLimit(1)
                                .minimumScaleFactor(0.65)

                            Text("minutos escuchados")
                                .font(OpenfyType.font(size: 14.5, weight: .bold, relativeTo: .subheadline))
                                .foregroundStyle(palette.accent)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        VStack(spacing: 6) {
                            ForEach(0..<2, id: \.self) { row in
                                HStack(spacing: 6) {
                                    ForEach(0..<2, id: \.self) { col in
                                        let idx = row * 2 + col
                                        let src = idx < covers.count ? covers[idx] : covers.first
                                        let tileShape = RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        RecapMediaTile(
                                            artwork: src,
                                            fallbackInitial: nil,
                                            palette: palette,
                                            resolutionPoints: 56,
                                            largeMonogram: false
                                        )
                                        .frame(width: 54, height: 54)
                                        .clipShape(tileShape)
                                        .overlay(tileShape.strokeBorder(Color.white.opacity(0.25), lineWidth: 1.5))
                                    }
                                }
                            }
                        }
                        .accessibilityHidden(true)
                    }

                    Rectangle()
                        .fill(palette.hairline)
                        .frame(height: 1.5)
                        .accessibilityHidden(true)

                    let columns = Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .topLeading),
                                        count: typeSize.isAccessibilitySize ? 1 : 2)
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
                        ForEach(pairs.indices, id: \.self) { index in
                            let entry = pairs[index]
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.0)
                                    .font(OpenfyType.font(size: 13, weight: .semibold, relativeTo: .caption))
                                    .foregroundStyle(palette.textMuted)
                                Text(entry.1)
                                    .font(OpenfyType.font(size: 15, weight: .bold, relativeTo: .subheadline))
                                    .foregroundStyle(palette.text)
                            }
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityElement(children: .combine)
                        }
                    }

                    Rectangle()
                        .fill(palette.hairline)
                        .frame(height: 1.5)
                        .accessibilityHidden(true)

                    HStack {
                        Text("Openfy")
                            .font(OpenfyType.font(size: 14, weight: .bold, relativeTo: .footnote))
                            .foregroundStyle(Color.white)
                        Spacer()
                        Text(periodLabel)
                            .font(OpenfyType.font(size: 14, weight: .bold, relativeTo: .footnote))
                            .foregroundStyle(palette.textMuted)
                    }
                }
                .padding(18)
                .background(
                    cardShape.fill(
                        LinearGradient(
                            colors: [
                                Color(openfyHex: "#144E4B"),
                                Color(openfyHex: "#0C2A30"),
                                Color(openfyHex: "#281956"),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                )
                .overlay(cardShape.strokeBorder(palette.border, lineWidth: 2))
                .shadow(color: Color.black.opacity(0.4), radius: 18, x: 0, y: 10)
            }
            .padding(.horizontal, 22)
            .padding(.top, 8)
            .padding(.bottom, 12)
        }
    }
}
