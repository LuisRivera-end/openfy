import SwiftUI

/// Draws only the rows near the visible area. Every row has the same height, so the rest is empty space. A lazy
/// stack visits each earlier row on every scroll step, and with thousands of songs that blocks the main thread.
/// Scrolling hands the views that leave to the rows that enter, so a row must not keep state of its own song.
struct SongRowWindow<Row: View>: View {
    let rows: [SongTableRowItem]
    let rowHeight: CGFloat
    var showsArtwork = true
    @ViewBuilder let content: (SongTableRowItem) -> Row
    @State private var window = 0..<SongRowRange.initial
    /// Rows drawn so far. Starting at 0 lets the table container and header finish their frame before rows build.
    @State private var built = 0

    var body: some View {
        let count = rows.count
        let height = rowHeight
        let shown = SongRowRange.fitted(window, count: count)
        SongRowStack(rowHeight: height, total: count) {
            ForEach(SongRowRange.slots(shown).prefix(built), id: \.id) { slot in
                content(rows[slot.row]).layoutValue(key: SongRowIndex.self, value: slot.row)
            }
        }
        .background(alignment: .top) {
            let first = min(count, SongRowRange.initial)
            if built < first {
                SongRowPlaceholders(count: first, rowHeight: height, skipping: built, showsArtwork: showsArtwork)
            }
        }
        .onGeometryChange(for: Range<Int>.self) { proxy in
            SongRowRange.visible(in: proxy.bounds(of: .scrollView), count: count, rowHeight: height)
        } action: { window = $0 }
        .task {
            while built < rows.count, built < SongRowRange.staged {
                do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
                built += SongRowRange.step
            }
            built = .max
        }
    }
}

/// The same for any list of equal rows. Here each view belongs to its item, so a row may keep state.
struct FixedRowWindow<Item, ID: Hashable, Row: View>: View {
    let items: [Item]
    let id: KeyPath<Item, ID>
    let rowHeight: CGFloat
    @ViewBuilder let content: (Int, Item) -> Row
    @State private var window = 0..<SongRowRange.initial

    private struct Entry { let row: Int; let id: ID }

    var body: some View {
        let count = items.count
        let height = rowHeight
        SongRowStack(rowHeight: height, total: count) {
            ForEach(SongRowRange.fitted(window, count: count).map { Entry(row: $0, id: items[$0][keyPath: id]) }, id: \.id) { entry in
                content(entry.row, items[entry.row]).layoutValue(key: SongRowIndex.self, value: entry.row)
            }
        }
        .onGeometryChange(for: Range<Int>.self) { proxy in
            SongRowRange.visible(in: proxy.bounds(of: .scrollView), count: count, rowHeight: height)
        } action: { window = $0 }
    }
}

/// Rows that are still to come, in one drawing: as views they would cost what the staged start saves.
struct SongRowPlaceholders: View {
    var count = SongRowRange.initial
    var rowHeight: CGFloat = 52
    var skipping = 0
    var showsArtwork = true

    @Environment(\.openfyColors) private var colors

    var body: some View {
        Canvas { context, size in
            let fill = GraphicsContext.Shading.color(colors.raised)
            func bar(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, radius: CGFloat = 4) {
                context.fill(Path(roundedRect: CGRect(x: x, y: y, width: width, height: height), cornerRadius: radius), with: fill)
            }
            for row in skipping..<max(skipping, count) {
                let middle = (CGFloat(row) + 0.5) * rowHeight
                if showsArtwork { bar(48, middle - 17, 34, 34, radius: min(6, colors.radii.art)) }
                bar(showsArtwork ? 94 : 48, middle - 6, row.isMultiple(of: 2) ? 170 : 130, 12)
                if size.width > 700 {
                    bar(size.width * 0.42, middle - 5, row.isMultiple(of: 2) ? 90 : 110, 10)
                }
            }
        }
        .frame(height: CGFloat(count) * rowHeight)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Holds the place of a song table while it loads, so its rows arrive where the gray ones were.
struct SongTablePlaceholder: View {
    /// The songs that will come. Without a count, the height exceeds the window, like most tables: a scroll bar that
    /// arrives with the table takes 17 points of width and moves the filters.
    var count: Int?
    /// Pages that show the filter bar only once they have songs.
    var reservesFilters = false
    var mode: SongTableMode = .standard
    var label: LocalizedStringKey = "Cargando canciones…"

    private static let header: CGFloat = 37
    private static let filters: CGFloat = 50

    var body: some View {
        let top = Self.header + (reservesFilters ? Self.filters : 0)
        let rowHeight = mode.rowHeight
        SongRowPlaceholders(count: min(count ?? SongRowRange.initial, SongRowRange.initial), rowHeight: rowHeight,
                            showsArtwork: mode != .album)
            .padding(.top, top)
            .frame(minHeight: count.map { top + CGFloat($0) * rowHeight } ?? 1600, alignment: .top)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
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
    static let comfortableTitle: CGFloat = 200
    static let widestShared: CGFloat = 220
    let columns: [SongTableColumn]
    let height: CGFloat
    var horizontalPadding: CGFloat = 0

    /// The title takes what the others leave. Above a comfortable width, the artist and the album get half of the rest.
    static func resolved(_ columns: [SongTableColumn], available: CGFloat) -> [CGFloat] {
        var fixed = spacing * CGFloat(max(0, columns.count - 1))
        var sharing = 0
        for column in columns {
            fixed += column.width(among: columns) ?? 0
            if column.grows { sharing += 1 }
        }
        let flexible = max(minimumTitle, available - fixed)
        let extra = sharing == 0 ? 0 : max(0, flexible - comfortableTitle) / 2 / CGFloat(sharing)
        var title = flexible
        var result = columns.map { column -> CGFloat in
            guard let width = column.width(among: columns) else { return 0 }
            guard column.grows else { return width }
            let grown = min(widestShared, width + extra)
            title -= grown - width
            return grown
        }
        if let index = columns.firstIndex(of: .title) { result[index] = title }
        return result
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
        let count = min(subviews.count, columns.count)
        guard count > 0 else { return }
        let available = max(0, bounds.width - horizontalPadding * 2)
        var fixed = Self.spacing * CGFloat(max(0, columns.count - 1))
        var sharing = 0
        for column in columns {
            fixed += column.width(among: columns) ?? 0
            if column.grows { sharing += 1 }
        }
        let flexible = max(Self.minimumTitle, available - fixed)
        let extra = sharing == 0 ? 0 : max(0, flexible - Self.comfortableTitle) / 2 / CGFloat(sharing)
        var titleWidth = flexible
        if sharing > 0 {
            for column in columns where column.grows {
                if let base = column.width(among: columns) {
                    let grown = min(Self.widestShared, base + extra)
                    titleWidth -= grown - base
                }
            }
        }
        var x = bounds.minX + horizontalPadding
        for index in 0..<count {
            let column = columns[index]
            let width: CGFloat
            if column == .title {
                width = titleWidth
            } else if let base = column.width(among: columns) {
                width = column.grows ? min(Self.widestShared, base + extra) : base
            } else {
                width = 0
            }
            let anchorX: CGFloat
            let anchor: UnitPoint
            switch column {
            case .number, .favorite:
                anchorX = x + width * 0.5
                anchor = .center
            case .duration, .plays, .minutes, .more:
                anchorX = x + width
                anchor = .trailing
            case .title, .artist, .album, .genre:
                anchorX = x
                anchor = .leading
            }
            subviews[index].place(
                at: CGPoint(x: anchorX, y: bounds.midY),
                anchor: anchor,
                proposal: ProposedViewSize(width: width, height: height)
            )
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
