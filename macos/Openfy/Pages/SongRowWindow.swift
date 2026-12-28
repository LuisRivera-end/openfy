import SwiftUI

/// Draws only the rows near the visible area. Every row has the same height, so the rest is empty space. A lazy
/// stack visits each earlier row on every scroll step, and with thousands of songs that blocks the main thread.
/// Scrolling hands the views that leave to the rows that enter, so a row must not keep state of its own song.
struct SongRowWindow<Row: View>: View {
    let rows: [SongTableRowItem]
    let rowHeight: CGFloat
    @ViewBuilder let content: (SongTableRowItem) -> Row
    @State private var window = 0..<SongRowRange.initial
    /// Rows drawn so far. Building all of them in one turn blocks the page for a third of a second when it opens.
    @State private var built = SongRowRange.step

    var body: some View {
        let count = rows.count
        let height = rowHeight
        let shown = SongRowRange.fitted(window, count: count)
        SongRowStack(rowHeight: height, total: count) {
            ForEach(SongRowRange.slots(shown).prefix(built), id: \.id) { slot in
                content(rows[slot.row]).layoutValue(key: SongRowIndex.self, value: slot.row)
            }
        }
        .onGeometryChange(for: Range<Int>.self) { proxy in
            SongRowRange.visible(in: proxy.bounds(of: .scrollView), count: count, rowHeight: height)
        } action: { window = $0 }
        .task {
            while built < count, built < SongRowRange.staged {
                do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
                built += SongRowRange.step
            }
            built = .max
        }
    }
}

private struct SongRowIndex: LayoutValueKey {
    static let defaultValue = 0
}

/// Places rows by their index without measuring them.
private struct SongRowStack: Layout {
    let rowHeight: CGFloat
    let total: Int

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: proposal.replacingUnspecifiedDimensions().width, height: CGFloat(total) * rowHeight)
    }

    // Without an answer the default asks every child.
    func explicitAlignment(of guide: HorizontalAlignment, in bounds: CGRect, proposal: ProposedViewSize,
                           subviews: Subviews, cache: inout ()) -> CGFloat? { nil }

    func explicitAlignment(of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize,
                           subviews: Subviews, cache: inout ()) -> CGFloat? { nil }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let size = ProposedViewSize(width: bounds.width, height: rowHeight)
        for view in subviews {
            view.place(at: CGPoint(x: bounds.minX, y: bounds.minY + CGFloat(view[SongRowIndex.self]) * rowHeight),
                       anchor: .topLeading, proposal: size)
        }
    }
}

/// The columns of a row. Their widths are known, so no cell is measured: a stack would ask each one several times.
struct SongRowColumns: Layout {
    static let spacing: CGFloat = 10
    static let minimumTitle: CGFloat = 112
    let widths: [CGFloat?]
    let height: CGFloat

    /// The column without a width takes what the others leave.
    static func resolved(_ widths: [CGFloat?], available: CGFloat) -> [CGFloat] {
        let fixed: CGFloat = widths.reduce(0) { $0 + ($1 ?? 0) } + spacing * CGFloat(max(0, widths.count - 1))
        let flexible = max(minimumTitle, available - fixed)
        return widths.map { $0 ?? flexible }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: proposal.replacingUnspecifiedDimensions().width, height: height)
    }

    // Without an answer the default asks every child.
    func explicitAlignment(of guide: HorizontalAlignment, in bounds: CGRect, proposal: ProposedViewSize,
                           subviews: Subviews, cache: inout ()) -> CGFloat? { nil }

    func explicitAlignment(of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize,
                           subviews: Subviews, cache: inout ()) -> CGFloat? { nil }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let fixed: CGFloat = widths.reduce(0) { $0 + ($1 ?? 0) }
            + Self.spacing * CGFloat(max(0, widths.count - 1))
        let flexible = max(Self.minimumTitle, bounds.width - fixed)
        var x = bounds.minX
        for (view, fixedWidth) in zip(subviews, widths) {
            let width = fixedWidth ?? flexible
            view.place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading,
                       proposal: ProposedViewSize(width: width, height: height))
            x += width + Self.spacing
        }
    }
}

enum SongRowRange {
    struct Slot: Equatable {
        let id: Int
        let row: Int
    }

    static let block = 3
    static let initial = 24
    /// A new list draws this many rows per frame until it reaches `staged`.
    static let step = 4
    static let staged = 32

    /// Moves in whole blocks, with one of margin on each side, so most scroll steps change nothing. Its length
    /// depends only on the visible height, which lets `slots` reuse every view.
    static func visible(in bounds: CGRect?, count: Int, rowHeight: CGFloat) -> Range<Int> {
        guard let bounds, bounds.minY.isFinite, bounds.maxY.isFinite, rowHeight > 0 else { return 0..<count }
        let visibleRows = Int((max(0, bounds.height) / rowHeight).rounded(.up)) + 1
        let length = ((visibleRows + block - 1) / block + 3) * block
        let first = Int(max(0, min(CGFloat(count), (bounds.minY / rowHeight).rounded(.down))))
        let lower = max(0, (first / block - 1) * block)
        return fitted(lower..<(lower + length), count: count)
    }

    /// Keeps the length when the end of the list is reached.
    static func fitted(_ range: Range<Int>, count: Int) -> Range<Int> {
        let lower = max(0, min(range.lowerBound, count - range.count))
        return lower..<min(count, lower + range.count)
    }

    /// Two ranges of the same length share all their ids.
    static func slots(_ range: Range<Int>) -> [Slot] {
        range.map { Slot(id: $0 % max(1, range.count), row: $0) }
    }
}
