import Foundation

/// Layout and queue transitions shared with shared/utils/immersive.ts.
enum ImmersiveLayout: String, Sendable {
    case cover, split, stacked

    static let splitMinWidth: CGFloat = 900
    static let splitMinAspect: CGFloat = 1.1

    static func resolve(width: CGFloat, height: CGFloat, lyrics: Bool) -> ImmersiveLayout {
        guard lyrics else { return .cover }
        return width >= splitMinWidth && height > 0 && width / height >= splitMinAspect ? .split : .stacked
    }

    static func bigPictureLyrics(status: String?, pending: Bool, previous: Bool) -> Bool {
        status == "synced" || (status == nil && pending && previous)
    }

    static func nextAutomaticIndex(count: Int, index: Int, repeatMode: String) -> Int? {
        guard index >= 0, index < count else { return nil }
        if repeatMode == "one" { return index }
        if index + 1 < count { return index + 1 }
        return repeatMode == "all" ? 0 : nil
    }

    static func upcomingSeconds(position: Double, duration: Double) -> Int? {
        guard position.isFinite, duration.isFinite, duration > 0 else { return nil }
        let remaining = duration - position
        return (0...BigPicture.leadSeconds).contains(remaining) ? Int(ceil(remaining)) : nil
    }

    enum BigPicture {
        static let idleMs = 4000
        static let leadSeconds = 10.0
        static let transitionMs = 1200
        static let compactScale: CGFloat = 1.2
        static let compactMs = 320
        static let cardEnterMs = 320
        static let layoutMs = 600
        static let lyricsTop: CGFloat = 0.2
        static let lyricsEdge: CGFloat = 0.18
        static let sideMargin: CGFloat = 48
        static let cardWidth: CGFloat = 420
        static let cardHeight: CGFloat = 120
        static let cornerHeight: CGFloat = 160
        static let cornerMargin: CGFloat = 32
        static let cornerWidth: CGFloat = 0.38
        static let cornerMaxWidth: CGFloat = 640
        static let avoidGap: CGFloat = 24
    }

    struct NextCardBounds: Equatable, Sendable {
        let x, y, width, height, scale: CGFloat
    }

    static func nextCardBounds(
        viewport: CGSize, contentRight: CGFloat, contentWidth: CGFloat, dockTop: CGFloat,
        idle: Bool, avoid: CGRect? = nil
    ) -> NextCardBounds {
        typealias B = BigPicture
        let right = idle ? viewport.width - B.cornerMargin : contentRight
        let cornerWidth = max(B.cardWidth, min(B.cornerMaxWidth, viewport.width * B.cornerWidth))
        var width = idle
            ? max(1, min(viewport.width - 2 * B.cornerMargin, cornerWidth))
            : max(1, min(B.cardWidth, contentWidth))
        var height = idle ? B.cornerHeight : B.cardHeight
        var y = max(68, idle ? viewport.height - B.cornerMargin - height : dockTop - 136)
        if let avoid, avoid.maxY + B.avoidGap > y {
            let available = right - (avoid.maxX + B.avoidGap)
            let minimum = B.cardWidth * 0.75
            if idle && available < B.cardWidth {
                height = B.cardHeight * max(1, available / minimum)
                width = max(available, minimum)
                y = max(68, viewport.height - B.cornerMargin - height)
            } else {
                width = max(minimum, min(width, available))
            }
        }
        return NextCardBounds(x: right - width, y: y, width: width, height: height, scale: height / B.cardHeight)
    }
}
