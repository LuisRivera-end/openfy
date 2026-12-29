import SwiftUI
import XCTest
@testable import Openfy

@MainActor
final class FillingLayoutTests: XCTestCase {
    private struct Probe: Layout {
        let measured: () -> Void
        let placed: (CGSize) -> Void

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            if proposal == .zero || proposal == .unspecified { measured() }
            return proposal.replacingUnspecifiedDimensions(by: CGSize(width: 5_000, height: 5_000))
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            placed(bounds.size)
        }
    }

    func testThePageFillsTheWindowWithoutBeingMeasuredForItsMinimum() {
        var measured = 0
        var size = CGSize.zero
        let view = NSHostingView(rootView: FillingLayout {
            Probe(measured: { measured += 1 }, placed: { size = $0 }) { Color.clear }
        })
        let window = MacTestHost.show(view, size: CGSize(width: 900, height: 640))
        defer { MacTestHost.close(window) }
        view.layoutSubtreeIfNeeded()
        XCTAssertLessThan(view.fittingSize.width, 5_000)
        XCTAssertEqual(measured, 0)
        XCTAssertEqual(size, view.bounds.size)
    }

    func testSizedFillingLayoutUsesExplicitFallbackWithoutMeasuringContent() {
        var measured = 0
        var size = CGSize.zero
        let fallback = CGSize(width: 780, height: 560)
        let view = NSHostingView(rootView: SizedFillingLayout(fallback: fallback) {
            Probe(measured: { measured += 1 }, placed: { size = $0 }) { Color.clear }
        })
        let window = MacTestHost.show(view, size: CGSize(width: 940, height: 660))
        defer { MacTestHost.close(window) }
        view.layoutSubtreeIfNeeded()
        XCTAssertEqual(view.fittingSize, fallback)
        XCTAssertEqual(measured, 0)
        XCTAssertEqual(size, view.bounds.size)
    }
}
