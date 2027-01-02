import SwiftUI
import XCTest
@testable import Openfy

@MainActor
final class SlidingCoverTests: XCTestCase {
    @Observable
    final class Model {
        var open = true
        @ObservationIgnored var mounted = 0
    }

    /// Its view leaves the window only when SwiftUI really takes the content down.
    private struct Probe: NSViewRepresentable {
        let model: Model

        func makeCoordinator() -> Model { model }
        func makeNSView(context: Context) -> NSView { context.coordinator.mounted += 1; return NSView() }
        func updateNSView(_ view: NSView, context: Context) {}
        static func dismantleNSView(_ view: NSView, coordinator: Model) { coordinator.mounted -= 1 }
    }

    private struct Host: View {
        let model: Model
        let duration: Double
        let removal: Duration

        var body: some View {
            SlidingCover(isPresented: model.open, reduceMotion: false, duration: duration, removal: removal) {
                Probe(model: model)
            }
        }
    }

    private func show(_ model: Model, duration: Double, removal: Duration) -> NSWindow {
        MacTestHost.show(NSHostingView(rootView: Host(model: model, duration: duration, removal: removal)),
                         size: CGSize(width: 320, height: 240))
    }

    private func wait(for count: Int, in model: Model) async throws {
        for _ in 0..<100 where model.mounted != count { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(model.mounted, count)
    }

    /// The animation lasts a minute: only the fixed time can take the content down.
    func testContentLeavesEvenIfItsAnimationDoesNotEnd() async throws {
        let model = Model()
        let window = show(model, duration: 60, removal: .milliseconds(200))
        defer { MacTestHost.close(window) }
        try await wait(for: 1, in: model)
        model.open = false
        try await wait(for: 0, in: model)
        model.open = true
        try await wait(for: 1, in: model)
    }

    func testOpeningAgainWhileLeavingKeepsTheContent() async throws {
        let model = Model()
        let window = show(model, duration: 0.2, removal: .milliseconds(400))
        defer { MacTestHost.close(window) }
        try await wait(for: 1, in: model)
        model.open = false
        try await Task.sleep(for: .milliseconds(100))
        model.open = true
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertEqual(model.mounted, 1)
    }
}
