import SwiftUI
import UIKit

/// Fixed pixel dimensions make the exported artwork independent of the device's display scale.
@MainActor
enum RecapShare {
    static func image(for summary: RecapSummary, colors: OpenfyColors = .classicDark) -> UIImage {
        let size = CGSize(width: 1080, height: 1350)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(colors.bg).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let gutter: CGFloat = 72
            let width = size.width - 2 * gutter
            func line(_ string: String, y: CGFloat, size: CGFloat, color: Color, weight: OpenfyFontWeight = .bold) {
                let style = NSMutableParagraphStyle()
                style.lineBreakMode = .byTruncatingTail
                let text = string.components(separatedBy: .newlines).joined(separator: " ")
                let font = OpenfyType.uiFont(weight: weight, size: size, scaled: false)
                let natural = (text as NSString).size(withAttributes: [.font: font]).width
                let fitted = font.withSize(max(size * 0.72, min(size, size * width / max(1, natural))))
                (text as NSString).draw(in: CGRect(x: gutter, y: y, width: width, height: size * 1.45),
                                        withAttributes: [.font: fitted, .foregroundColor: UIColor(color), .paragraphStyle: style])
            }
            line("Openfy   /   Recap \(summary.periodId)", y: 72, size: 48, color: colors.text)
            line("\(summary.totals.listenedMs / 60_000)", y: 164, size: 178, color: colors.accentText)
            line("minutos de música", y: 378, size: 57, color: colors.text)
            let peak = max(1, summary.habits.hours.max() ?? 1)
            let step = width / 24
            for (hour, value) in summary.habits.hours.prefix(24).enumerated() {
                let height = max(10, 172 * CGFloat(value) / CGFloat(peak))
                let rect = CGRect(x: gutter + step * CGFloat(hour), y: 668 - height, width: step - 9, height: height)
                UIColor(value == peak ? colors.accent : colors.textMuted).setFill()
                UIBezierPath(roundedRect: rect, cornerRadius: 6).fill()
            }
            let rows: [(String, String?)] = [
                ("Canción favorita", summary.top.tracks.first?.title),
                ("Artista favorito", summary.top.artists.first?.name),
                ("Álbum favorito", summary.top.albums.first?.name)
            ]
            for (index, row) in rows.filter({ $0.1 != nil }).enumerated() {
                let y = CGFloat(734 + 164 * index)
                line(row.0, y: y, size: 35, color: colors.accentText, weight: .medium)
                line(row.1 ?? "", y: y + 48, size: 62, color: colors.text)
            }
            line("\(summary.totals.distinctTracks) canciones · \(summary.totals.activeDays) días de música",
                 y: 1230, size: 37, color: colors.text, weight: .medium)
        }
    }
}
