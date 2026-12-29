import AppKit
import SwiftUI
import XCTest
@testable import Openfy

@MainActor
final class LyricsVersePinTests: XCTestCase {
    private struct Verses: View {
        let following: Bool

        var body: some View {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 10) {
                    ForEach(0 ..< 40, id: \.self) { index in
                        Color.clear
                            .frame(height: 40)
                            .background {
                                if index == 20 { LyricsVersePin(following: following, anchor: 0.30) }
                            }
                    }
                }
            }
        }
    }

    private func pin(in view: NSView) -> LyricsVersePin.Pin? {
        if let pin = view as? LyricsVersePin.Pin { return pin }
        return view.subviews.lazy.compactMap { self.pin(in: $0) }.first
    }

    /// Changes the size of the window and puts the list at its beginning, as the end of full screen does.
    private func originAfterResize(following: Bool) throws -> (origin: CGFloat, expected: CGFloat) {
        let view = NSHostingView(rootView: Verses(following: following))
        let window = MacTestHost.show(view, size: CGSize(width: 600, height: 700))
        defer { MacTestHost.close(window) }
        view.layoutSubtreeIfNeeded()
        let verse = try XCTUnwrap(pin(in: view))
        let clip = try XCTUnwrap(verse.enclosingScrollView?.contentView)
        window.setContentSize(CGSize(width: 500, height: 400))
        view.layoutSubtreeIfNeeded()
        clip.scroll(to: .zero)
        let frame = verse.convert(verse.bounds, to: clip.documentView)
        return (clip.bounds.minY, frame.minY + (frame.height - clip.bounds.height) * 0.30)
    }

    func testTheCurrentVerseKeepsItsPlaceBeforeDrawingWhenTheWindowChangesSize() throws {
        let result = try originAfterResize(following: true)
        XCTAssertGreaterThan(result.expected, 100)
        XCTAssertEqual(result.origin, result.expected, accuracy: 1)
    }

    func testTheListStaysWhereTheUserLeftIt() throws {
        XCTAssertEqual(try originAfterResize(following: false).origin, 0, accuracy: 1)
    }
}
