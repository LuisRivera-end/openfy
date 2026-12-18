import CoreGraphics
import Foundation
import SwiftUI

/// "Scenes" Big Picture: kinetic word-by-word lyrics over a generative scene that changes per song section.
/// Twin of `shared/utils/kinetic.ts`, `Openfy.Core/Kinetic.cs`, and Android `Kinetic.kt`,
/// pinned by `tests/fixtures/kinetic-lyrics-contract.json`.

enum BigPictureStyle: String, CaseIterable, Codable, Hashable, Sendable {
    case classic
    case scenes

    var displayName: String {
        switch self {
        case .classic: return "Clásico"
        case .scenes: return "Escenas"
        }
    }
}

enum SceneName: String, CaseIterable, Codable, Hashable, Sendable {
    case aurora
    case relief
    case contours
}

enum WordStyle: String, CaseIterable, Codable, Hashable, Sendable {
    case plain
    case accent
    case icon
    case box
}

enum LyricIcon: String, CaseIterable, Codable, Hashable, Sendable {
    case star
    case sparkle
    case heart
    case brokenHeart
    case moon
    case sun
    case fire
    case bolt
    case drop
    case cloud
    case snow
    case wave
    case leaf
    case flower
    case butterfly
    case planet
    case globe
    case wing
    case eye
    case lips
    case ghost
    case skull
    case crown
    case diamond
    case infinity
    case hourglass
    case key
    case lock
    case music
    case vinyl
    case mic
    case wine
    case home
}

struct TimedWord: Equatable, Hashable, Sendable {
    let text: String
    let time: Double
    let end: Double
}

struct KineticWord: Equatable, Hashable, Sendable {
    let text: String
    let time: Double
    let end: Double
    let line: Int
    let word: Int
    let style: WordStyle
    let icon: LyricIcon?

    init(
        text: String,
        time: Double,
        end: Double,
        line: Int,
        word: Int,
        style: WordStyle,
        icon: LyricIcon? = nil
    ) {
        self.text = text
        self.time = time
        self.end = end
        self.line = line
        self.word = word
        self.style = style
        self.icon = icon
    }
}

struct KineticStack: Equatable, Hashable, Sendable {
    let prev: KineticWord?
    let current: KineticWord?
    let next: KineticWord?
    /// 0...1 across the current word.
    let progress: Double
}

struct SceneSection: Equatable, Hashable, Sendable {
    let index: Int
    let start: Double
    let scene: SceneName
}

/// Pure kinetic lyrics contract shared across Web, Windows, Android, and iOS.
enum KineticLyrics {
    /// Word entrance animation duration in milliseconds.
    static let wordInMs: Int = 180
    /// Cross-fade duration between two scenes in milliseconds.
    static let sceneFadeMs: Int = 1200
    /// A silence this long (seconds) splits the stack and starts a new section.
    static let gap: Double = 3.5
    /// The last sung word stays on screen this long after it ends.
    static let linger: Double = 1.5
    /// The next word is announced this long before it is sung when nothing is on screen.
    static let lead: Double = 1.0
    /// A section also ends after this many lines.
    static let sectionLines: Int = 8
    /// Interpolated words last at least this long.
    static let minWord: Double = 0.12
    /// Interpolated lines are capped to this much time per word.
    static let maxWordPerToken: Double = 0.9
    /// Interpolated lines without an end or next line use this much time per word.
    static let defaultWordPerToken: Double = 0.4

    private static let styleWeights: [Int] = [0, 0, 0, 0, 0, 1, 1, 1, 3, 3]
    private static let orderedWordStyles: [WordStyle] = WordStyle.allCases
    private static let orderedScenes: [SceneName] = SceneName.allCases

    private static let lyricIconByTerm: [String: LyricIcon] = {
        var map: [String: LyricIcon] = [:]
        func add(_ icon: LyricIcon, _ terms: [String]) {
            for term in terms {
                map[term] = icon
            }
        }
        add(.star, ["star", "stars", "starlight", "starry", "superstar", "estrella", "estrellas", "estelar", "lucero"])
        add(.sparkle, ["magic", "shine", "shining", "glow", "sparkle", "sparkles", "magia", "brillar", "brillo", "destello", "destellos"])
        add(.heart, ["heart", "hearts", "heartbeat", "love", "loves", "loved", "lover", "lovers", "loving", "corazon", "corazones", "amor", "amores", "latido", "latidos"])
        add(.brokenHeart, ["heartbreak", "heartbroken", "heartache", "desamor"])
        add(.moon, ["moon", "moonlight", "moonbeam", "luna", "lunar", "lunita"])
        add(.sun, ["sun", "sunshine", "sunlight", "sunrise", "sunset", "sol", "soleado", "amanecer", "atardecer"])
        add(.fire, ["fire", "fires", "flame", "flames", "burn", "burning", "fuego", "llama", "llamas", "ardiendo"])
        add(.bolt, ["lightning", "thunder", "electric", "spark", "sparks", "rayo", "rayos", "trueno", "truenos", "relampago", "chispa", "chispas"])
        add(.drop, ["rain", "raining", "rainy", "raindrop", "raindrops", "tear", "tears", "teardrop", "lluvia", "llover", "gota", "gotas", "lagrima", "lagrimas"])
        add(.cloud, ["cloud", "clouds", "cloudy", "nube", "nubes", "nublado"])
        add(.snow, ["snow", "snowing", "ice", "frozen", "winter", "nieve", "hielo", "congelado", "invierno"])
        add(.wave, ["wave", "waves", "ocean", "sea", "tide", "ola", "olas", "oceano", "mar", "marea"])
        add(.leaf, ["leaf", "leaves", "tree", "forest", "autumn", "hoja", "hojas", "arbol", "bosque", "otono"])
        add(.flower, ["flower", "flowers", "rose", "roses", "flor", "flores", "rosa", "rosas"])
        add(.butterfly, ["butterfly", "butterflies", "mariposa", "mariposas"])
        add(.planet, ["planet", "planets", "universe", "galaxy", "space", "cosmos", "orbit", "planeta", "planetas", "universo", "galaxia", "espacio", "orbita"])
        add(.globe, ["world", "earth", "globe", "mundo", "tierra"])
        add(.wing, ["wing", "wings", "angel", "angels", "fly", "flying", "ala", "alas", "angeles", "volar", "vuelo"])
        add(.eye, ["eye", "eyes", "gaze", "ojo", "ojos", "mirada"])
        add(.lips, ["kiss", "kisses", "kissing", "lips", "beso", "besos", "besar", "labios"])
        add(.ghost, ["ghost", "ghosts", "phantom", "spirit", "fantasma", "fantasmas", "espectro"])
        add(.skull, ["skull", "skulls", "bones", "calavera", "huesos"])
        add(.crown, ["crown", "king", "queen", "corona", "rey", "reina"])
        add(.diamond, ["diamond", "diamonds", "gem", "diamante", "diamantes", "joya"])
        add(.infinity, ["infinity", "infinite", "forever", "endless", "eternal", "eternity", "infinito", "siempre", "eterno", "eternidad"])
        add(.hourglass, ["midnight", "clock", "hourglass", "medianoche", "reloj"])
        add(.key, ["key", "keys", "unlock", "llave", "llaves", "clave"])
        add(.lock, ["lock", "locked", "cage", "chain", "chains", "candado", "jaula", "cadena", "cadenas"])
        add(.music, ["music", "song", "songs", "melody", "sing", "singing", "musica", "cancion", "canciones", "melodia", "cantar", "ritmo", "rhythm"])
        add(.vinyl, ["vinyl", "record", "stereo", "radio", "vinilo", "disco"])
        add(.mic, ["mic", "microphone", "voice", "scream", "microfono", "voz", "grito", "gritar"])
        add(.wine, ["wine", "champagne", "cheers", "toast", "vino", "copa", "brindis", "brindar"])
        add(.home, ["home", "house", "casa", "hogar"])
        return map
    }()

    /// Unknown or missing stored values fall back to the classic layout (old state files).
    static func bigPictureStyle(_ value: Any?) -> BigPictureStyle {
        if let raw = value as? String, raw == BigPictureStyle.scenes.rawValue {
            return .scenes
        }
        return .classic
    }

    /// 32-bit FNV-1a over the UTF-8 bytes; identical in TypeScript, C#, and Kotlin.
    static func fnv1a(_ value: String) -> UInt32 {
        var hash: UInt32 = 0x811c9dc5
        for byte in value.utf8 {
            hash ^= UInt32(byte)
            hash = hash &* 0x01000193
        }
        return hash
    }

    /// Matches JS `Math.round(value * 1000) / 1000`, rounding .5 toward +infinity (not banker's rounding).
    static func roundMs(_ value: Double) -> Double {
        floor(value * 1000.0 + 0.5) / 1000.0
    }

    /// Strips diacritics, outer punctuation, and English possessive `'s` for bilingual icon matching.
    static func normalizeLyricToken(_ raw: String) -> String {
        let decomposed = raw.decomposedStringWithCanonicalMapping
        var strippedScalars = String.UnicodeScalarView()
        strippedScalars.reserveCapacity(decomposed.unicodeScalars.count)
        for scalar in decomposed.unicodeScalars {
            if scalar.properties.generalCategory != .nonspacingMark {
                strippedScalars.append(scalar)
            }
        }
        let lowered = String(strippedScalars).lowercased()
        let trimmedOuter = trimOuterPunctuation(lowered)
        let withoutPossessive: String
        if trimmedOuter.hasSuffix("'s") || trimmedOuter.hasSuffix("\u{2019}s") {
            withoutPossessive = String(trimmedOuter.dropLast(2))
        } else {
            withoutPossessive = trimmedOuter
        }
        return trimOuterPunctuation(withoutPossessive)
    }

    /// Semantic icon matching one lyric token, or `nil` when the word should use plain/accent/box.
    static func lyricIcon(_ raw: String) -> LyricIcon? {
        let token = normalizeLyricToken(raw)
        guard !token.isEmpty else { return nil }
        return lyricIconByTerm[token]
    }

    /// Words of one line with start and end. Real word timing is kept (ends follow `activeLyricsWord`);
    /// otherwise the line's span is split across whitespace tokens: each gets `minWord`, the rest by letter count.
    static func interpolateWords(line: LyricsLine, nextTime: Double?) -> [TimedWord] {
        if !line.words.isEmpty {
            let words = line.words
            var result: [TimedWord] = []
            result.reserveCapacity(words.count)
            for i in words.indices {
                let word = words[i]
                let trimmed = word.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty { continue }
                let nextStart: Double? = (i + 1 < words.count) ? words[i + 1].time : nil
                let end: Double
                if let wordEnd = word.end {
                    end = nextStart.map { min(wordEnd, $0) } ?? wordEnd
                } else {
                    end = nextStart ?? line.end ?? nextTime ?? (word.time + 1.0)
                }
                result.append(
                    TimedWord(
                        text: trimmed,
                        time: roundMs(word.time),
                        end: roundMs(max(word.time, end))
                    )
                )
            }
            return result
        }

        let tokens = splitWhitespaceTokens(line.text)
        guard !tokens.isEmpty else { return [] }
        let n = tokens.count
        let upper = line.end ?? nextTime ?? (line.time + defaultWordPerToken * Double(n))
        let span = min(maxWordPerToken * Double(n), max(minWord * Double(n), upper - line.time))
        let weights = tokens.map(wordWeight)
        let total = Double(weights.reduce(0, +))
        let spare = span - minWord * Double(n)
        var cursor = line.time
        var result: [TimedWord] = []
        result.reserveCapacity(n)
        for i in 0..<n {
            let time = cursor
            cursor += minWord + spare * Double(weights[i]) / total
            let end = (i == n - 1) ? (line.time + span) : cursor
            result.append(
                TimedWord(
                    text: tokens[i],
                    time: roundMs(time),
                    end: roundMs(end)
                )
            )
        }
        return result
    }

    /// Every word of the song in order, with its deterministic/semantic style.
    /// Empty lines (instrumental markers) produce no words.
    static func kineticWords(lines: [LyricsLine], trackId: String) -> [KineticWord] {
        var result: [KineticWord] = []
        for (lineIndex, line) in lines.enumerated() {
            var nextTime: Double?
            if lineIndex + 1 < lines.count {
                for candidate in lines[(lineIndex + 1)...] where candidate.time > line.time {
                    nextTime = candidate.time
                    break
                }
            }
            let interpolated = interpolateWords(line: line, nextTime: nextTime)
            for (wordIndex, word) in interpolated.enumerated() {
                let prev = result.last
                if let matched = lyricIcon(word.text) {
                    let isRepeat = prev?.style == .icon
                    result.append(
                        KineticWord(
                            text: word.text,
                            time: word.time,
                            end: word.end,
                            line: lineIndex,
                            word: wordIndex,
                            style: isRepeat ? .accent : .icon,
                            icon: isRepeat ? nil : matched
                        )
                    )
                } else {
                    let weightSlot = Int(fnv1a("\(trackId):\(lineIndex):\(wordIndex)") % 10)
                    var style = orderedWordStyles[styleWeights[weightSlot]]
                    if style == .box && prev?.style == .box {
                        style = .accent
                    }
                    result.append(
                        KineticWord(
                            text: word.text,
                            time: word.time,
                            end: word.end,
                            line: lineIndex,
                            word: wordIndex,
                            style: style
                        )
                    )
                }
            }
        }
        return result
    }

    /// The three words on screen: the sung one, and its neighbours unless a `gap` silence separates them.
    /// The sung word lingers after its end; with nothing on screen the next word is announced `lead` seconds early.
    static func kineticStack(words: [KineticWord], position: Double) -> KineticStack {
        var low = 0
        var high = words.count - 1
        var found = -1
        while low <= high {
            let middle = (low + high) >> 1
            if words[middle].time <= position {
                found = middle
                low = middle + 1
            } else {
                high = middle - 1
            }
        }

        let current: KineticWord? = (found >= 0 && position - words[found].end <= linger) ? words[found] : nil
        guard let current else {
            let upcoming = (found + 1 < words.count) ? words[found + 1] : nil
            return KineticStack(
                prev: nil,
                current: nil,
                next: (upcoming != nil && upcoming!.time - position <= lead) ? upcoming : nil,
                progress: 0.0
            )
        }

        let before = (found - 1 >= 0) ? words[found - 1] : nil
        let after = (found + 1 < words.count) ? words[found + 1] : nil
        let duration = current.end - current.time
        let progress = duration <= 0.0 ? 1.0 : min(1.0, max(0.0, (position - current.time) / duration))
        return KineticStack(
            prev: (before != nil && current.time - before!.end < gap) ? before : nil,
            current: current,
            next: (after != nil && after!.time - current.end < gap) ? after : nil,
            progress: progress
        )
    }

    /// Song sections: a new one starts after a `gap` silence between lines or every `sectionLines` lines.
    /// Scenes rotate from an offset derived from the track id; without lines the whole song is section 0.
    static func sceneSections(words: [KineticWord], trackId: String) -> [SceneSection] {
        let offset = Int(fnv1a(trackId) % UInt32(orderedScenes.count))
        func scene(_ index: Int) -> SceneName {
            orderedScenes[(offset + index) % orderedScenes.count]
        }

        var sections: [SceneSection] = [SceneSection(index: 0, start: 0.0, scene: scene(0))]
        var lineCount = 0
        var lastLine = -1
        var lastEnd = -Double.infinity

        for word in words {
            if word.line == lastLine {
                lastEnd = word.end
                continue
            }
            if lastLine >= 0 && (word.time - lastEnd >= gap || lineCount >= sectionLines) {
                sections.append(SceneSection(index: sections.count, start: word.time, scene: scene(sections.count)))
                lineCount = 0
            }
            lineCount += 1
            lastLine = word.line
            lastEnd = word.end
        }
        return sections
    }

    /// The section playing at `position`.
    static func sceneAt(sections: [SceneSection], position: Double) -> SceneSection {
        guard var found = sections.first else {
            return SceneSection(index: 0, start: 0.0, scene: .aurora)
        }
        for section in sections where section.start <= position {
            found = section
        }
        return found
    }

    // MARK: - Unicode token helpers

    private static func isLetterOrNumber(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
             .decimalNumber, .letterNumber, .otherNumber:
            return true
        default:
            return false
        }
    }

    private static func trimOuterPunctuation(_ string: String) -> String {
        let scalars = string.unicodeScalars
        var start = scalars.startIndex
        var end = scalars.endIndex
        while start < end && !isLetterOrNumber(scalars[start]) {
            start = scalars.index(after: start)
        }
        while end > start {
            let before = scalars.index(before: end)
            if isLetterOrNumber(scalars[before]) {
                break
            }
            end = before
        }
        return String(scalars[start..<end])
    }

    private static func wordWeight(_ token: String) -> Int {
        var count = 0
        for scalar in token.unicodeScalars where isLetterOrNumber(scalar) {
            count += 1
        }
        return max(1, count)
    }

    private static func splitWhitespaceTokens(_ text: String) -> [String] {
        var tokens: [String] = []
        var current = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            if scalar.properties.isWhitespace {
                if !current.isEmpty {
                    tokens.append(String(current))
                    current = String.UnicodeScalarView()
                }
            } else {
                current.append(scalar)
            }
        }
        if !current.isEmpty {
            tokens.append(String(current))
        }
        return tokens
    }
}

// MARK: - Shared 24x24 Vector Silhouettes (mirror of shared/lyric-icons.json)

struct LyricIconGlyph: Sendable {
    let tiltDegrees: Double
    let svgPaths: [String]
}

/// Crisp 24x24 solid vector silhouettes matching `shared/lyric-icons.json` (never falls back to system emojis).
enum LyricIconVector {
    static let glyphs: [LyricIcon: LyricIconGlyph] = [
        .star: LyricIconGlyph(tiltDegrees: -11, svgPaths: [
            "M 12 1.5 L 14.59 8.44 L 21.99 8.76 L 16.18 13.36 L 18.17 20.49 L 12 16.4 L 5.83 20.49 L 7.82 13.36 L 2.01 8.76 L 9.41 8.44 Z",
        ]),
        .sparkle: LyricIconGlyph(tiltDegrees: -8, svgPaths: [
            "M 11.2 1.8 C 12.1 7.6 15.6 11.1 21.4 12 C 15.6 12.9 12.1 16.4 11.2 22.2 C 10.3 16.4 6.8 12.9 1 12 C 6.8 11.1 10.3 7.6 11.2 1.8 Z",
            "M 19.6 1.8 L 20.5 4.1 L 22.8 5 L 20.5 5.9 L 19.6 8.2 L 18.7 5.9 L 16.4 5 L 18.7 4.1 Z",
        ]),
        .heart: LyricIconGlyph(tiltDegrees: 0, svgPaths: [
            "M 12 21.2 L 10.55 19.88 C 5.4 15.2 2 12.12 2 8.35 C 2 5.27 4.42 2.85 7.5 2.85 C 9.24 2.85 10.91 3.66 12 4.94 C 13.09 3.66 14.76 2.85 16.5 2.85 C 19.58 2.85 22 5.27 22 8.35 C 22 12.12 18.6 15.2 13.45 19.88 L 12 21.2 Z",
        ]),
        .brokenHeart: LyricIconGlyph(tiltDegrees: 0, svgPaths: [
            "M 11.1 5.9 C 10.1 4.1 8.4 2.9 6.6 2.9 C 3.9 2.9 2 5.1 2 8.1 C 2 11.9 5.3 15.1 10.7 20.1 L 11.4 20.7 L 9.9 15.4 L 12.2 12.2 L 9.7 9 L 11.1 5.9 Z",
            "M 17.4 2.9 C 15.5 2.9 13.8 4.1 12.8 5.9 L 11.5 8.8 L 14.1 12.2 L 11.8 15.6 L 12.9 20.7 L 13.3 20.3 C 18.6 15.2 22 12 22 8.1 C 22 5.1 20.1 2.9 17.4 2.9 Z",
        ]),
        .moon: LyricIconGlyph(tiltDegrees: -8, svgPaths: [
            "M 12 2 A 10 10 0 1 0 22 12 A 7.4 7.4 0 0 1 12 2 Z",
        ]),
        .sun: LyricIconGlyph(tiltDegrees: 0, svgPaths: [
            "M 12 6.9 A 5.1 5.1 0 1 0 12 17.1 A 5.1 5.1 0 1 0 12 6.9 Z",
            "M 19.8 10.85 L 22.3 10.85 A 1.15 1.15 0 0 1 22.3 13.15 L 19.8 13.15 A 1.15 1.15 0 0 1 19.8 10.85 Z",
            "M 18.33 16.7 L 20.1 18.47 A 1.15 1.15 0 0 1 18.47 20.1 L 16.7 18.33 A 1.15 1.15 0 0 1 18.33 16.7 Z",
            "M 13.15 19.8 L 13.15 22.3 A 1.15 1.15 0 0 1 10.85 22.3 L 10.85 19.8 A 1.15 1.15 0 0 1 13.15 19.8 Z",
            "M 7.3 18.33 L 5.53 20.1 A 1.15 1.15 0 0 1 3.9 18.47 L 5.67 16.7 A 1.15 1.15 0 0 1 7.3 18.33 Z",
            "M 4.2 13.15 L 1.7 13.15 A 1.15 1.15 0 0 1 1.7 10.85 L 4.2 10.85 A 1.15 1.15 0 0 1 4.2 13.15 Z",
            "M 5.67 7.3 L 3.9 5.53 A 1.15 1.15 0 0 1 5.53 3.9 L 7.3 5.67 A 1.15 1.15 0 0 1 5.67 7.3 Z",
            "M 10.85 4.2 L 10.85 1.7 A 1.15 1.15 0 0 1 13.15 1.7 L 13.15 4.2 A 1.15 1.15 0 0 1 10.85 4.2 Z",
            "M 16.7 5.67 L 18.47 3.9 A 1.15 1.15 0 0 1 20.1 5.53 L 18.33 7.3 A 1.15 1.15 0 0 1 16.7 5.67 Z",
        ]),
        .fire: LyricIconGlyph(tiltDegrees: 0, svgPaths: [
            "M 12.6 1.8 C 12.6 1.8 18.8 6.4 18.8 13.2 C 18.8 18.2 15.7 21.8 12 21.8 C 8.3 21.8 5.2 18.2 5.2 13.2 C 5.2 10.1 6.8 7.5 8.2 6.1 C 8.2 6.1 7.9 8.7 9.4 9.7 C 8.8 6.8 10.6 3.7 12.6 1.8 Z M 12.2 12.6 C 11.1 14 10.4 15.4 10.4 16.7 C 10.4 18.2 11.1 19.2 12 19.2 C 13 19.2 13.8 18.2 13.8 16.7 C 13.8 15 13 13.7 12.2 12.6 Z",
        ]),
        .bolt: LyricIconGlyph(tiltDegrees: -10, svgPaths: [
            "M 13.6 1.5 L 4.5 13.2 L 11.2 13.2 L 9.8 22.5 L 19.5 10.4 L 12.6 10.4 Z",
        ]),
        .drop: LyricIconGlyph(tiltDegrees: 0, svgPaths: [
            "M 12 2 C 12 2 5 10.2 5 15 C 5 18.87 8.13 22 12 22 C 15.87 22 19 18.87 19 15 C 19 10.2 12 2 12 2 Z",
        ]),
        .cloud: LyricIconGlyph(tiltDegrees: 0, svgPaths: [
            "M 6.5 19.2 H 17.8 A 4.4 4.4 0 0 0 18.4 10.45 A 6 6 0 0 0 6.9 8.4 A 5 5 0 0 0 6.5 19.2 Z",
        ]),
        .snow: LyricIconGlyph(tiltDegrees: 0, svgPaths: [
            "M 12 9.9 A 2.1 2.1 0 1 0 12 14.1 A 2.1 2.1 0 1 0 12 9.9 Z",
            "M 11.05 10.4 L 11.05 1.6 A 0.95 0.95 0 0 1 12.95 1.6 L 12.95 10.4 A 0.95 0.95 0 0 1 11.05 10.4 Z",
            "M 11.46 6.35 L 9.07 4.38 A 0.85 0.85 0 0 1 10.15 3.07 L 12.54 5.05 A 0.85 0.85 0 0 1 11.46 6.35 Z",
            "M 11.46 5.05 L 13.85 3.07 A 0.85 0.85 0 0 1 14.93 4.38 L 12.54 6.35 A 0.85 0.85 0 0 1 11.46 5.05 Z",
            "M 12.91 10.38 L 20.53 5.98 A 0.95 0.95 0 0 1 21.48 7.62 L 13.86 12.02 A 0.95 0.95 0 0 1 12.91 10.38 Z",
            "M 16.62 8.71 L 17.13 5.65 A 0.85 0.85 0 0 1 18.81 5.94 L 18.29 8.99 A 0.85 0.85 0 0 1 16.62 8.71 Z",
            "M 17.75 8.05 L 20.66 9.13 A 0.85 0.85 0 0 1 20.07 10.73 L 17.16 9.65 A 0.85 0.85 0 0 1 17.75 8.05 Z",
            "M 13.86 11.98 L 21.48 16.38 A 0.95 0.95 0 0 1 20.53 18.02 L 12.91 13.62 A 0.95 0.95 0 0 1 13.86 11.98 Z",
            "M 17.16 14.35 L 20.07 13.27 A 0.85 0.85 0 0 1 20.66 14.87 L 17.75 15.95 A 0.85 0.85 0 0 1 17.16 14.35 Z",
            "M 18.29 15.01 L 18.81 18.06 A 0.85 0.85 0 0 1 17.13 18.35 L 16.62 15.29 A 0.85 0.85 0 0 1 18.29 15.01 Z",
            "M 12.95 13.6 L 12.95 22.4 A 0.95 0.95 0 0 1 11.05 22.4 L 11.05 13.6 A 0.95 0.95 0 0 1 12.95 13.6 Z",
            "M 12.54 17.65 L 14.93 19.62 A 0.85 0.85 0 0 1 13.85 20.93 L 11.46 18.95 A 0.85 0.85 0 0 1 12.54 17.65 Z",
            "M 12.54 18.95 L 10.15 20.93 A 0.85 0.85 0 0 1 9.07 19.62 L 11.46 17.65 A 0.85 0.85 0 0 1 12.54 18.95 Z",
            "M 11.09 13.62 L 3.47 18.02 A 0.95 0.95 0 0 1 2.52 16.38 L 10.14 11.98 A 0.95 0.95 0 0 1 11.09 13.62 Z",
            "M 7.38 15.29 L 6.87 18.35 A 0.85 0.85 0 0 1 5.19 18.06 L 5.71 15.01 A 0.85 0.85 0 0 1 7.38 15.29 Z",
            "M 6.25 15.95 L 3.34 14.87 A 0.85 0.85 0 0 1 3.93 13.27 L 6.84 14.35 A 0.85 0.85 0 0 1 6.25 15.95 Z",
            "M 10.14 12.02 L 2.52 7.62 A 0.95 0.95 0 0 1 3.47 5.98 L 11.09 10.38 A 0.95 0.95 0 0 1 10.14 12.02 Z",
            "M 6.84 9.65 L 3.93 10.73 A 0.85 0.85 0 0 1 3.34 9.13 L 6.25 8.05 A 0.85 0.85 0 0 1 6.84 9.65 Z",
            "M 5.71 8.99 L 5.19 5.94 A 0.85 0.85 0 0 1 6.87 5.65 L 7.38 8.71 A 0.85 0.85 0 0 1 5.71 8.99 Z",
        ]),
        .wave: LyricIconGlyph(tiltDegrees: 0, svgPaths: [
            "M 2 16.2 C 4.5 9.8 9.5 6.4 14.5 7.1 C 17.5 7.5 19.2 9.5 18.6 11.7 C 18.2 13.1 16.6 13.5 15.4 12.7 C 16.2 11.3 15.2 9.9 13.4 10.1 C 10.8 10.4 9.2 13.1 10.6 15.3 C 11.8 17.1 14.5 17.3 17.2 16.1 C 19 15.3 20.6 14.1 22 13.3 L 22 19.5 L 2 19.5 Z",
        ]),
        .leaf: LyricIconGlyph(tiltDegrees: -8, svgPaths: [
            "M 19.5 3.5 C 12 3.5 5.5 7.8 4.5 15.3 C 4.3 16.8 4.7 18.2 5.4 19.2 L 3.3 21.3 L 4.7 22.7 L 6.9 20.5 C 8.1 21.2 9.7 21.4 11.4 21.1 C 17.7 19.9 20.8 13.3 19.5 3.5 Z M 16.6 6.4 L 15.5 7.5 L 9.1 16.3 L 8.1 15.3 L 15.5 6.4 Z",
        ]),
        .flower: LyricIconGlyph(tiltDegrees: 0, svgPaths: [
            "M 7.82 6.24 A 4.2 4.2 0 1 1 16.18 6.24 A 4.2 4.2 0 1 1 18.77 14.2 A 4.2 4.2 0 1 1 12 19.12 A 4.2 4.2 0 1 1 5.23 14.2 A 4.2 4.2 0 1 1 7.82 6.24 Z M 12 9.2 A 2.8 2.8 0 1 0 12 14.8 A 2.8 2.8 0 1 0 12 9.2 Z",
        ]),
        .butterfly: LyricIconGlyph(tiltDegrees: 0, svgPaths: [
            "M 11.1 9.5 C 9.2 4.3 4.3 2.8 2.2 5.2 C 0.8 6.8 1.8 11.5 6.2 13.2 C 3.4 14.4 2.9 17.8 4.9 19.6 C 6.8 21.3 10.1 19.6 11.1 15.5 V 9.5 Z",
            "M 12.9 9.5 C 14.8 4.3 19.7 2.8 21.8 5.2 C 23.2 6.8 22.2 11.5 17.8 13.2 C 20.6 14.4 21.1 17.8 19.1 19.6 C 17.2 21.3 13.9 19.6 12.9 15.5 V 9.5 Z",
            "M 12 6 H 12 Q 12.9 6 12.9 6.9 V 18.3 Q 12.9 19.2 12 19.2 H 12 Q 11.1 19.2 11.1 18.3 V 6.9 Q 11.1 6 12 6 Z",
        ]),
        .planet: LyricIconGlyph(tiltDegrees: -11, svgPaths: [
            "M 12 5.8 A 6.2 6.2 0 1 0 12 18.2 A 6.2 6.2 0 1 0 12 5.8 Z",
            "M 1.5 12 C 1.5 9.2 6.2 7.5 12 7.5 C 17.8 7.5 22.5 9.2 22.5 12 C 22.5 14.8 17.8 16.5 12 16.5 C 6.2 16.5 1.5 14.8 1.5 12 Z M 3.8 12 C 3.8 13.4 7.5 14.5 12 14.5 C 16.5 14.5 20.2 13.4 20.2 12 C 20.2 10.6 16.5 9.5 12 9.5 C 7.5 9.5 3.8 10.6 3.8 12 Z",
        ]),
        .globe: LyricIconGlyph(tiltDegrees: 0, svgPaths: [
            "M 12 2 A 10 10 0 1 0 12 22 A 10 10 0 1 0 12 2 Z M 11.1 3.8 C 8.4 5.8 7.2 8.7 7.2 11.1 H 11.1 V 3.8 Z M 12.9 3.8 V 11.1 H 16.8 C 16.8 8.7 15.6 5.8 12.9 3.8 Z M 7.2 12.9 C 7.2 15.3 8.4 18.2 11.1 20.2 V 12.9 H 7.2 Z M 12.9 12.9 V 20.2 C 15.6 18.2 16.8 15.3 16.8 12.9 H 12.9 Z M 3.8 11.1 H 5.5 C 5.6 8.3 6.7 5.7 8.4 4.1 C 5.8 5.4 4.1 8.1 3.8 11.1 Z M 18.5 11.1 H 20.2 C 19.9 8.1 18.2 5.4 15.6 4.1 C 17.3 5.7 18.4 8.3 18.5 11.1 Z M 3.8 12.9 C 4.1 15.9 5.8 18.6 8.4 19.9 C 6.7 18.3 5.6 15.7 5.5 12.9 H 3.8 Z M 18.5 12.9 C 18.4 15.7 17.3 18.3 15.6 19.9 C 18.2 18.6 19.9 15.9 20.2 12.9 H 18.5 Z",
        ]),
        .wing: LyricIconGlyph(tiltDegrees: -8, svgPaths: [
            "M 3 18.5 C 4.2 11.2 10.2 4.2 21.5 3.5 C 19.8 6.8 17.2 8.5 14.2 9.4 C 16.4 9.8 18.5 9.6 20.2 8.9 C 18.6 12.2 15.4 14 11.8 14.6 C 14 15.1 16 14.9 17.5 14.4 C 15.4 17.8 11.2 19.5 6.8 19.5 C 5.4 19.5 4.1 19.1 3 18.5 Z",
        ]),
        .eye: LyricIconGlyph(tiltDegrees: 0, svgPaths: [
            "M 1.5 12 C 4 7 7.8 4.8 12 4.8 C 16.2 4.8 20 7 22.5 12 C 20 17 16.2 19.2 12 19.2 C 7.8 19.2 4 17 1.5 12 Z M 12 7.4 A 4.6 4.6 0 1 0 12 16.6 A 4.6 4.6 0 1 0 12 7.4 Z M 12 9.8 A 2.2 2.2 0 1 0 12 14.2 A 2.2 2.2 0 1 0 12 9.8 Z",
        ]),
        .lips: LyricIconGlyph(tiltDegrees: 0, svgPaths: [
            "M 2.2 11.6 C 4.8 8.4 7.8 7 9.6 7 C 10.8 7 11.5 7.8 12 8.4 C 12.5 7.8 13.2 7 14.4 7 C 16.2 7 19.2 8.4 21.8 11.6 C 18.8 11.9 15.4 11.3 12 11.3 C 8.6 11.3 5.2 11.9 2.2 11.6 Z",
            "M 2.5 12.8 C 5.8 12.8 8.8 13.2 12 13.2 C 15.2 13.2 18.2 12.8 21.5 12.8 C 19.2 16.4 15.8 18.2 12 18.2 C 8.2 18.2 4.8 16.4 2.5 12.8 Z",
        ]),
        .ghost: LyricIconGlyph(tiltDegrees: 0, svgPaths: [
            "M 12 2 C 7.03 2 3 6.03 3 11 V 21 L 6 18.5 L 9 21 L 12 18.5 L 15 21 L 18 18.5 L 21 21 V 11 C 21 6.03 16.97 2 12 2 Z M 8.8 8.8 A 1.7 1.7 0 1 0 8.8 12.2 A 1.7 1.7 0 1 0 8.8 8.8 Z M 15.2 8.8 A 1.7 1.7 0 1 0 15.2 12.2 A 1.7 1.7 0 1 0 15.2 8.8 Z",
        ]),
        .skull: LyricIconGlyph(tiltDegrees: 0, svgPaths: [
            "M 12 2 C 6.8 2 3 5.8 3 10.8 C 3 13.9 4.5 16.5 6.8 18 V 21.2 C 6.8 21.6 7.2 22 7.6 22 H 9.5 V 19.5 H 11 V 22 H 13 V 19.5 H 14.5 V 22 H 16.4 C 16.8 22 17.2 21.6 17.2 21.2 V 18 C 19.5 16.5 21 13.9 21 10.8 C 21 5.8 17.2 2 12 2 Z M 8.4 9.4 A 2.1 2.1 0 1 0 8.4 13.6 A 2.1 2.1 0 1 0 8.4 9.4 Z M 15.6 9.4 A 2.1 2.1 0 1 0 15.6 13.6 A 2.1 2.1 0 1 0 15.6 9.4 Z M 12 13.8 L 10.6 16.4 H 13.4 Z",
        ]),
        .crown: LyricIconGlyph(tiltDegrees: 0, svgPaths: [
            "M 3.2 17 L 2 7 L 7.5 11.6 L 12 4.2 L 16.5 11.6 L 22 7 L 20.8 17 Z",
            "M 4.7 18.4 H 19.3 Q 20.5 18.4 20.5 19.6 V 20 Q 20.5 21.2 19.3 21.2 H 4.7 Q 3.5 21.2 3.5 20 V 19.6 Q 3.5 18.4 4.7 18.4 Z",
        ]),
        .diamond: LyricIconGlyph(tiltDegrees: 0, svgPaths: [
            "M 6.2 3.5 H 17.8 L 22.4 9.5 L 12 21.2 L 1.6 9.5 Z M 7.2 5.4 L 4.4 9 H 8.8 Z M 12 5.4 L 9.8 9 H 14.2 Z M 16.8 5.4 L 15.2 9 H 19.6 Z M 4.6 10.6 L 10.2 17.4 L 8.6 10.6 Z M 10.4 10.6 L 12 17.8 L 13.6 10.6 Z M 15.4 10.6 L 13.8 17.4 L 19.4 10.6 Z",
        ]),
        .infinity: LyricIconGlyph(tiltDegrees: 0, svgPaths: [
            "M 17.2 6.2 C 14.4 6.2 12.9 8.2 12 9.6 C 11.1 8.2 9.6 6.2 6.8 6.2 C 3.6 6.2 1.2 8.7 1.2 12 C 1.2 15.3 3.6 17.8 6.8 17.8 C 9.6 17.8 11.1 15.8 12 14.4 C 12.9 15.8 14.4 17.8 17.2 17.8 C 20.4 17.8 22.8 15.3 22.8 12 C 22.8 8.7 20.4 6.2 17.2 6.2 Z M 6.8 14.9 C 5.1 14.9 4 13.7 4 12 C 4 10.3 5.1 9.1 6.8 9.1 C 8.4 9.1 9.6 10.5 10.5 12 C 9.6 13.5 8.4 14.9 6.8 14.9 Z M 17.2 14.9 C 15.6 14.9 14.4 13.5 13.5 12 C 14.4 10.5 15.6 9.1 17.2 9.1 C 18.9 9.1 20 10.3 20 12 C 20 13.7 18.9 14.9 17.2 14.9 Z",
        ]),
        .hourglass: LyricIconGlyph(tiltDegrees: 0, svgPaths: [
            "M 5.6 2.2 H 18.4 Q 19.5 2.2 19.5 3.3 V 3.6 Q 19.5 4.7 18.4 4.7 H 5.6 Q 4.5 4.7 4.5 3.6 V 3.3 Q 4.5 2.2 5.6 2.2 Z",
            "M 5.6 19.3 H 18.4 Q 19.5 19.3 19.5 20.4 V 20.7 Q 19.5 21.8 18.4 21.8 H 5.6 Q 4.5 21.8 4.5 20.7 V 20.4 Q 4.5 19.3 5.6 19.3 Z",
            "M 6.5 5.4 H 17.5 C 17.5 8.8 14.8 10.8 13.4 12 C 14.8 13.2 17.5 15.2 17.5 18.6 H 6.5 C 6.5 15.2 9.2 13.2 10.6 12 C 9.2 10.8 6.5 8.8 6.5 5.4 Z",
        ]),
        .key: LyricIconGlyph(tiltDegrees: -10, svgPaths: [
            "M 7.5 6 C 4.46 6 2 8.46 2 11.5 C 2 14.54 4.46 17 7.5 17 C 9.95 17 12.02 15.4 12.74 13.2 H 16.5 V 16 H 19 V 13.2 H 20.5 V 15.2 H 22.5 V 10.2 H 12.8 C 12.14 7.78 9.98 6 7.5 6 Z M 7.2 9.3 A 2.2 2.2 0 1 0 7.2 13.7 A 2.2 2.2 0 1 0 7.2 9.3 Z",
        ]),
        .lock: LyricIconGlyph(tiltDegrees: 0, svgPaths: [
            "M 17 10 H 7 V 7.5 A 5 5 0 0 1 17 7.5 V 10 Z M 14.8 10 V 7.5 A 2.8 2.8 0 0 0 9.2 7.5 V 10 H 14.8 Z",
            "M 6.6 10 H 17.4 Q 20 10 20 12.6 V 19.4 Q 20 22 17.4 22 H 6.6 Q 4 22 4 19.4 V 12.6 Q 4 10 6.6 10 Z M 12 13.4 A 1.8 1.8 0 1 0 12 17 A 1.8 1.8 0 1 0 12 13.4 Z M 11.2 16.2 H 12.8 L 13.1 19.2 H 10.9 Z",
        ]),
        .music: LyricIconGlyph(tiltDegrees: -6, svgPaths: [
            "M 9 5 L 21 3 V 15.5 C 21 17.43 19.43 19 17.5 19 C 15.57 19 14 17.43 14 15.5 C 14 13.57 15.57 12 17.5 12 C 18.06 12 18.6 12.14 19 12.38 V 6.7 L 11 8.05 V 17.5 C 11 19.43 9.43 21 7.5 21 C 5.57 21 4 19.43 4 17.5 C 4 15.57 5.57 14 7.5 14 C 8.06 14 8.6 14.14 9 14.38 V 5 Z",
        ]),
        .vinyl: LyricIconGlyph(tiltDegrees: 0, svgPaths: [
            "M 12 2 A 10 10 0 1 0 12 22 A 10 10 0 1 0 12 2 Z M 12 7.7 A 4.3 4.3 0 1 0 12 16.3 A 4.3 4.3 0 1 0 12 7.7 Z M 12 9.8 A 2.2 2.2 0 1 0 12 14.2 A 2.2 2.2 0 1 0 12 9.8 Z",
        ]),
        .mic: LyricIconGlyph(tiltDegrees: -8, svgPaths: [
            "M 12 2 H 12 Q 16 2 16 6 V 9.5 Q 16 13.5 12 13.5 H 12 Q 8 13.5 8 9.5 V 6 Q 8 2 12 2 Z",
            "M 6.2 10.5 A 5.8 5.8 0 0 0 17.8 10.5 H 19.6 A 7.6 7.6 0 0 1 13 18 V 20.2 H 16.2 V 22 H 7.8 V 20.2 H 11 V 18 A 7.6 7.6 0 0 1 4.4 10.5 H 6.2 Z",
        ]),
        .wine: LyricIconGlyph(tiltDegrees: 0, svgPaths: [
            "M 6.2 3 H 17.8 L 17.2 8.8 C 16.9 11.8 14.8 13.7 13 14 V 19.6 H 16.6 V 21.6 H 7.4 V 19.6 H 11 V 14 C 9.2 13.7 7.1 11.8 6.8 8.8 L 6.2 3 Z",
        ]),
        .home: LyricIconGlyph(tiltDegrees: 0, svgPaths: [
            "M 12 2.4 L 2.2 10.8 H 5 V 20.6 C 5 21.15 5.45 21.6 6 21.6 H 18 C 18.55 21.6 19 21.15 19 20.6 V 10.8 H 21.8 L 12 2.4 Z M 9.8 21.6 V 14.8 C 9.8 13.6 10.8 12.6 12 12.6 C 13.2 12.6 14.2 13.6 14.2 14.8 V 21.6 H 9.8 Z",
        ]),
    ]

    /// Builds SwiftUI `Path` shapes in 24x24 coordinates for one semantic icon.
    static func paths(for icon: LyricIcon) -> [Path] {
        guard let glyph = glyphs[icon] else { return [] }
        return glyph.svgPaths.map(parseSVGPath)
    }

    static func tiltDegrees(for icon: LyricIcon) -> Double {
        glyphs[icon]?.tiltDegrees ?? 0
    }

    /// Parses an SVG path string containing absolute M/L/H/V/C/Q/A/Z commands.
    static func parseSVGPath(_ raw: String) -> Path {
        let tokens = raw.split(whereSeparator: \.isWhitespace).map(String.init)
        let cgPath = CGMutablePath()
        var index = 0
        var command: Character = "M"
        var current = CGPoint.zero
        var subpathStart = CGPoint.zero

        func nextNumber() -> Double? {
            guard index < tokens.count, let value = Double(tokens[index]) else { return nil }
            index += 1
            return value
        }

        while index < tokens.count {
            let token = tokens[index]
            if token.count == 1, let first = token.first, first.isLetter {
                command = first
                index += 1
                if command == "Z" || command == "z" {
                    cgPath.closeSubpath()
                    current = subpathStart
                }
                continue
            }

            switch command {
            case "M":
                guard let x = nextNumber(), let y = nextNumber() else { return Path(cgPath) }
                let pt = CGPoint(x: x, y: y)
                cgPath.move(to: pt)
                current = pt
                subpathStart = pt
                command = "L"

            case "L":
                guard let x = nextNumber(), let y = nextNumber() else { return Path(cgPath) }
                let pt = CGPoint(x: x, y: y)
                cgPath.addLine(to: pt)
                current = pt

            case "H":
                guard let x = nextNumber() else { return Path(cgPath) }
                let pt = CGPoint(x: x, y: current.y)
                cgPath.addLine(to: pt)
                current = pt

            case "V":
                guard let y = nextNumber() else { return Path(cgPath) }
                let pt = CGPoint(x: current.x, y: y)
                cgPath.addLine(to: pt)
                current = pt

            case "C":
                guard let x1 = nextNumber(), let y1 = nextNumber(),
                      let x2 = nextNumber(), let y2 = nextNumber(),
                      let x = nextNumber(), let y = nextNumber() else { return Path(cgPath) }
                let end = CGPoint(x: x, y: y)
                cgPath.addCurve(
                    to: end,
                    control1: CGPoint(x: x1, y: y1),
                    control2: CGPoint(x: x2, y: y2)
                )
                current = end

            case "Q":
                guard let x1 = nextNumber(), let y1 = nextNumber(),
                      let x = nextNumber(), let y = nextNumber() else { return Path(cgPath) }
                let end = CGPoint(x: x, y: y)
                cgPath.addQuadCurve(to: end, control: CGPoint(x: x1, y: y1))
                current = end

            case "A":
                guard let rx = nextNumber(), let ry = nextNumber(),
                      let rotationDeg = nextNumber(),
                      let largeArc = nextNumber(), let sweep = nextNumber(),
                      let x = nextNumber(), let y = nextNumber() else { return Path(cgPath) }
                let end = CGPoint(x: x, y: y)
                appendEllipticalArc(
                    to: cgPath,
                    from: current,
                    to: end,
                    rx: rx,
                    ry: ry,
                    xAxisRotationDegrees: rotationDeg,
                    largeArc: largeArc != 0,
                    sweep: sweep != 0
                )
                current = end

            default:
                index += 1
            }
        }
        return Path(cgPath)
    }

    /// W3C SVG 1.1 F.6.5/F.6.6 elliptical arc conversion to cubic Bezier segments.
    private static func appendEllipticalArc(
        to path: CGMutablePath,
        from start: CGPoint,
        to end: CGPoint,
        rx rawRx: Double,
        ry rawRy: Double,
        xAxisRotationDegrees: Double,
        largeArc: Bool,
        sweep: Bool
    ) {
        let x1 = Double(start.x)
        let y1 = Double(start.y)
        let x2 = Double(end.x)
        let y2 = Double(end.y)
        if abs(x1 - x2) < 1e-9 && abs(y1 - y2) < 1e-9 { return }

        var rx = abs(rawRx)
        var ry = abs(rawRy)
        if rx < 1e-9 || ry < 1e-9 {
            path.addLine(to: end)
            return
        }

        let phi = xAxisRotationDegrees * .pi / 180.0
        let cosPhi = cos(phi)
        let sinPhi = sin(phi)

        let dx2 = (x1 - x2) / 2.0
        let dy2 = (y1 - y2) / 2.0
        let x1p = cosPhi * dx2 + sinPhi * dy2
        let y1p = -sinPhi * dx2 + cosPhi * dy2

        let rxSqInit = rx * rx
        let rySqInit = ry * ry
        let x1pSq = x1p * x1p
        let y1pSq = y1p * y1p

        let lambda = x1pSq / rxSqInit + y1pSq / rySqInit
        if lambda > 1.0 {
            let scale = sqrt(lambda)
            rx *= scale
            ry *= scale
        }

        let rxSq = rx * rx
        let rySq = ry * ry
        let numerator = max(0.0, rxSq * rySq - rxSq * y1pSq - rySq * x1pSq)
        let denominator = max(1e-12, rxSq * y1pSq + rySq * x1pSq)
        let factor = (largeArc == sweep ? -1.0 : 1.0) * sqrt(numerator / denominator)
        let cxp = factor * (rx * y1p / ry)
        let cyp = factor * (-ry * x1p / rx)

        let cx = cosPhi * cxp - sinPhi * cyp + (x1 + x2) / 2.0
        let cy = sinPhi * cxp + cosPhi * cyp + (y1 + y2) / 2.0

        func vectorAngle(_ ux: Double, _ uy: Double, _ vx: Double, _ vy: Double) -> Double {
            let dot = ux * vx + uy * vy
            let mag = max(1e-12, hypot(ux, uy) * hypot(vx, vy))
            let cosVal = min(1.0, max(-1.0, dot / mag))
            let sign = (ux * vy - uy * vx) < 0 ? -1.0 : 1.0
            return sign * acos(cosVal)
        }

        let ux = (x1p - cxp) / rx
        let uy = (y1p - cyp) / ry
        let vx = (-x1p - cxp) / rx
        let vy = (-y1p - cyp) / ry

        let theta1 = vectorAngle(1.0, 0.0, ux, uy)
        var dTheta = vectorAngle(ux, uy, vx, vy)
        if !sweep && dTheta > 0 {
            dTheta -= 2.0 * .pi
        } else if sweep && dTheta < 0 {
            dTheta += 2.0 * .pi
        }

        let segments = max(1, Int(ceil(abs(dTheta) / (.pi / 2.0))))
        let delta = dTheta / Double(segments)
        let alpha = (4.0 / 3.0) * tan(delta / 4.0)

        func mapPoint(_ px: Double, _ py: Double) -> CGPoint {
            let sx = px * rx
            let sy = py * ry
            return CGPoint(
                x: cosPhi * sx - sinPhi * sy + cx,
                y: sinPhi * sx + cosPhi * sy + cy
            )
        }

        var angle = theta1
        for _ in 0..<segments {
            let nextAngle = angle + delta
            let cos1 = cos(angle)
            let sin1 = sin(angle)
            let cos2 = cos(nextAngle)
            let sin2 = sin(nextAngle)

            let cp1 = mapPoint(cos1 - alpha * sin1, sin1 + alpha * cos1)
            let cp2 = mapPoint(cos2 + alpha * sin2, sin2 - alpha * cos2)
            let p2 = mapPoint(cos2, sin2)
            path.addCurve(to: p2, control1: cp1, control2: cp2)
            angle = nextAngle
        }
    }
}
