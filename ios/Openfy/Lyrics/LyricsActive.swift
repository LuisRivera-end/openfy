import Foundation

struct ActiveLyricsWord: Equatable, Hashable, Sendable {
    let index: Int
    let progress: Double
}

/// Returns the index of the latest line whose timestamp is `<= time`, or `nil` before the first line.
func activeLyricsLine(lines: [LyricsLine], time: Double) -> Int? {
    guard !lines.isEmpty else { return nil }
    var low = 0
    var high = lines.count - 1
    var found = -1
    while low <= high {
        let middle = (low + high) >> 1
        if lines[middle].time <= time {
            found = middle
            low = middle + 1
        } else {
            high = middle - 1
        }
    }
    return found >= 0 ? found : nil
}

/// Returns the timestamp of the active line, or `nil` before the first line.
func activeLyricsTime(lines: [LyricsLine], time: Double) -> Double? {
    activeLyricsLine(lines: lines, time: time).map { lines[$0].time }
}

/// Twin of `activeLyricsWord` in `shared/utils/lyrics.ts` and `Lyricsfile.kt`.
/// Returns `(index: -1, progress: 0)` before the first word, or `nil` when the line has no word timing.
func activeLyricsWord(line: LyricsLine?, nextLineTime: Double?, time: Double) -> ActiveLyricsWord? {
    guard let line, !line.words.isEmpty else { return nil }
    let words = line.words
    if time < words[0].time {
        return ActiveLyricsWord(index: -1, progress: 0)
    }
    var low = 0
    var high = words.count - 1
    var found = 0
    while low <= high {
        let middle = (low + high) >> 1
        if words[middle].time <= time {
            found = middle
            low = middle + 1
        } else {
            high = middle - 1
        }
    }
    let start = words[found].time
    let nextStart: Double? = (found + 1 < words.count) ? words[found + 1].time : nil
    let wordEnd = words[found].end
    let end: Double
    if let wordEnd {
        end = nextStart != nil ? min(wordEnd, nextStart!) : wordEnd
    } else {
        end = nextStart ?? line.end ?? nextLineTime ?? (start + 1.0)
    }
    let progress = end <= start ? 1.0 : min(1.0, max(0.0, (time - start) / (end - start)))
    return ActiveLyricsWord(index: found, progress: progress)
}
