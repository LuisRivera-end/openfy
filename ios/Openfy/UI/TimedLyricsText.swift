import SwiftUI

/// Only the active line samples the display clock. Its text and wrapping stay
/// fixed while the renderer moves a soft edge through the actual glyphs.
struct TimedLyricsText: View {
    let line: LyricsLine
    let nextTime: Double?
    let clock: LyricsClock
    let ink: Color
    let reduceMotion: Bool
    #if os(macOS)
    @Environment(\.scenePhase) private var scenePhase
    #endif

    private var timelinePaused: Bool {
        #if os(macOS)
        return !clock.playing || scenePhase != .active
        #else
        return !clock.playing
        #endif
    }

    var body: some View {
        if #available(iOS 18.0, macOS 15.0, *), !reduceMotion {
            let text = line.words.enumerated().reduce(Text(verbatim: "")) { result, pair in
                result + Text(verbatim: pair.element.text).customAttribute(WordIndex(index: pair.offset))
            }
            TimelineView(.animation(paused: timelinePaused)) { tick in
                text.foregroundStyle(ink)
                    .textRenderer(LyricsSweepRenderer(current: current(at: tick.date), ink: ink))
            }
        } else {
            TimelineView(.animation(minimumInterval: reduceMotion ? 0.1 : 1.0 / 60, paused: timelinePaused)) { tick in
                legacyText(current: current(at: tick.date))
            }
        }
    }

    private func current(at date: Date) -> ActiveLyricsWord {
        activeLyricsWord(line: line, nextLineTime: nextTime, time: clock.time(at: date))
            ?? ActiveLyricsWord(index: -1, progress: 0)
    }

    // iOS 17 has no textRenderer modifier. Keep the same line breaks and
    // soften the fill over neighboring characters. Reduce Motion steps by word.
    private func legacyText(current: ActiveLyricsWord) -> Text {
        var text = AttributedString()
        func append(_ value: String, amount: Double) {
            var part = AttributedString(value)
            part.foregroundColor = ink.opacity(0.60 + 0.40 * amount)
            text.append(part)
        }
        for (index, word) in line.words.enumerated() {
            if index == current.index && !reduceMotion {
                let length = max(1, word.text.trimmingCharacters(in: .whitespaces).count)
                let cursor = (Double(length) + 1) * current.progress
                for (offset, character) in word.text.enumerated() {
                    append(String(character), amount: min(1, max(0, (cursor - Double(offset)) / 2)))
                }
            } else {
                append(word.text, amount: index <= current.index ? 1 : 0)
            }
        }
        return Text(text)
    }
}

@available(iOS 18.0, macOS 15.0, *)
private struct WordIndex: TextAttribute {
    let index: Int
}

@available(iOS 18.0, macOS 15.0, *)
private struct LyricsSweepRenderer: TextRenderer {
    let current: ActiveLyricsWord
    let ink: Color

    /// What a shadow of radius 5 reaches around the glyphs.
    private static let glow: CGFloat = 16

    var displayPadding: EdgeInsets {
        EdgeInsets(top: Self.glow, leading: Self.glow, bottom: Self.glow, trailing: Self.glow)
    }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        // The drawn area changes when the glow leaves the first word. The verse was then seen for an instant at the
        // origin of the former area, without its first letter. An invisible fill keeps the area the same.
        let area = layout.reduce(CGRect.null) { $0.union($1.typographicBounds.rect) }
        if !area.isNull {
            context.fill(Path(area.insetBy(dx: -Self.glow, dy: -Self.glow)), with: .color(ink.opacity(0.001)))
        }
        let runs = layout.lazy.flatMap { $0 }
        let width = runs.reduce(CGFloat.zero) { total, run in
            run[WordIndex.self]?.index == current.index ? total + run.typographicBounds.rect.width : total
        }
        let edge = LyricsMotion.sweep(width: width, progress: current.progress)
        var advance: CGFloat = 0
        for run in runs {
            guard let index = run[WordIndex.self]?.index else {
                context.draw(run)
                continue
            }

            var layer = context
            if index < current.index {
                // Let the last word's glow decay as the next word lights up.
                if index == current.index - 1 {
                    layer.addFilter(.shadow(color: ink.opacity(0.48 * (1 - current.progress)), radius: 5))
                }
                layer.draw(run)
                continue
            }

            var dim = context
            dim.opacity *= 0.60
            dim.draw(run)
            guard index == current.index, width > 0 else { continue }

            let rect = run.typographicBounds.rect
            let rtl = run.layoutDirection == .rightToLeft
            func point(_ offset: CGFloat) -> CGPoint {
                CGPoint(x: rtl ? rect.maxX - offset : rect.minX + offset, y: rect.midY)
            }
            let start = point(edge.lowerBound - advance)
            let end = point(edge.upperBound - advance)
            advance += rect.width
            layer.addFilter(.shadow(color: ink.opacity(0.48), radius: 5))
            layer.drawLayer { lit in
                lit.clipToLayer { mask in
                    mask.fill(Path(rect.insetBy(dx: -12, dy: -12)), with: .linearGradient(
                        Gradient(colors: [.white, .clear]), startPoint: start, endPoint: end
                    ))
                }
                lit.draw(run)
            }
        }
    }
}
