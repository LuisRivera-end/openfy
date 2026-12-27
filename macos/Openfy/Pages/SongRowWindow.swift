import SwiftUI

/// Draws only the rows near the visible area. Every row has the same height, so the rest is empty space. A lazy
/// stack visits each earlier row on every scroll step, and with thousands of songs that blocks the main thread.
struct SongRowWindow<Row: View>: View {
    let rows: [SongTableRowItem]
    let rowHeight: CGFloat
    @ViewBuilder let content: (SongTableRowItem) -> Row
    @State private var window = 0..<SongRowRange.initial

    var body: some View {
        let count = rows.count
        let height = rowHeight
        let shown = window.clamped(to: 0..<count)
        VStack(spacing: 0) {
            ForEach(rows[shown]) { content($0) }
        }
        .padding(.top, CGFloat(shown.lowerBound) * height)
        .frame(height: CGFloat(count) * height, alignment: .top)
        .onGeometryChange(for: Range<Int>.self) { proxy in
            SongRowRange.visible(in: proxy.bounds(of: .scrollView), count: count, rowHeight: height)
        } action: { window = $0 }
    }
}

enum SongRowRange {
    static let block = 12
    static let initial = 36

    /// Moves in whole blocks, with one of margin on each side, so most scroll steps change nothing.
    static func visible(in bounds: CGRect?, count: Int, rowHeight: CGFloat) -> Range<Int> {
        guard let bounds, bounds.minY.isFinite, bounds.maxY.isFinite, rowHeight > 0 else { return 0..<count }
        func clamp(_ row: CGFloat) -> Int { Int(max(0, min(CGFloat(count), row))) }
        let first = clamp((bounds.minY / rowHeight).rounded(.down))
        let last = clamp((bounds.maxY / rowHeight).rounded(.up))
        let lower = max(0, (first / block - 1) * block)
        let upper = min(count, ((last + block - 1) / block + 1) * block)
        return lower..<max(lower, upper)
    }
}
