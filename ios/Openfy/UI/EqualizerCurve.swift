import SwiftUI

struct EqualizerCurve: View {
    @ObservedObject var settings: EqualizerSettings
    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @ScaledMetric(relativeTo: .caption) private var labelHeight: CGFloat = 25
    @GestureState private var editing: Int?
    @State private var dragOrigin: Double?

    private let height: CGFloat = 168
    private let labels = ["32", "64", "125", "250", "500", "1K", "2K", "4K", "8K", "16K"]
    private var ink: Color { settings.enabled ? colors.accentText : colors.secondaryForeground }

    static func gain(_ db: Double) -> String {
        let sign = db > 0 ? "+" : ""
        return sign + db.formatted(.number.precision(.fractionLength(0...1))) + " dB"
    }

    private func frequency(_ index: Int) -> String {
        let hz = Equalizer.frequencies[index]
        return hz < 1000 ? "\(hz) Hz" : "\(hz / 1000) kHz"
    }

    private func y(_ db: Double) -> CGFloat {
        22 + height * CGFloat(12 - min(12, max(-12, db))) / 24
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ViewThatFits(in: .horizontal) {
                HStack { title.fixedSize(); Spacer(); readout.fixedSize() }
                VStack(alignment: .leading) { title; readout }
            }
            HStack(alignment: .top, spacing: 3) {
                VStack(alignment: .trailing, spacing: 0) {
                    ForEach(["+12", "0", "−12"], id: \.self) { label in
                        Text(label).frame(height: height / 2)
                    }
                }
                .appFont(.caption.monospacedDigit())
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .foregroundStyle(colors.secondaryForeground)
                .offset(y: 22 - height / 4)
                .accessibilityHidden(true)

                GeometryReader { proxy in
                    let step = proxy.size.width / CGFloat(labels.count)
                    ZStack(alignment: .topLeading) {
                        plot(step: step)
                            .frame(width: proxy.size.width, height: height + 44)
                            .accessibilityHidden(true)
                        ForEach(labels.indices, id: \.self) { i in
                            let x = (CGFloat(i) + 0.5) * step
                            handle(i, width: step)
                                .position(x: x, y: height / 2 + 22)
                            Text(labels[i])
                                .appFont(.caption2.monospacedDigit())
                                .foregroundStyle(colors.secondaryForeground)
                                .lineLimit(1)
                                .minimumScaleFactor(0.3)
                                .frame(width: max(1, step - 2))
                                .position(x: x, y: height + 44 + labelHeight / 2)
                                .accessibilityHidden(true)
                        }
                    }
                    .coordinateSpace(name: "eqPlot")
                }
            }
            .frame(height: height + 52 + labelHeight, alignment: .top)
        }
        .onChange(of: editing) { _, index in
            if index == nil { dragOrigin = nil }
        }
    }

    private var title: some View {
        Text("Bandas").appFont(.headline).accessibilityAddTraits(.isHeader)
    }

    private var readout: some View {
        Group {
            if let editing {
                Text("\(frequency(editing)) · \(Self.gain(settings.gains[editing]))")
            } else {
                Text(settings.enabled ? "Activado" : "Desactivado")
            }
        }
        .appFont(.subheadline.monospacedDigit())
        .foregroundStyle(ink)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func handle(_ i: Int, width: CGFloat) -> some View {
        Circle()
            .fill(editing == i ? ink : colors.surface)
            .stroke(ink, lineWidth: 2.5)
            .frame(width: 13, height: 13)
            .offset(y: y(settings.gains[i]) - height / 2 - 22)
            .frame(width: width, height: height + 44)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { settings.setBand(i, db: 0) }
            .highPriorityGesture(
                DragGesture(minimumDistance: 4, coordinateSpace: .named("eqPlot"))
                    .updating($editing) { value, state, _ in
                        guard state != nil || abs(value.translation.height) >= abs(value.translation.width) else { return }
                        state = i
                    }
                    .onChanged { value in
                        if dragOrigin == nil {
                            guard abs(value.translation.height) >= abs(value.translation.width) else { return }
                            dragOrigin = settings.gains[i]
                        }
                        let delta = Double(value.translation.height / height) * 24
                        settings.setBand(i, db: (dragOrigin ?? settings.gains[i]) - delta)
                    }
                    .onEnded { _ in dragOrigin = nil }
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Banda de \(frequency(i))")
            .accessibilityValue(Self.gain(settings.gains[i]))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: settings.setBand(i, db: settings.gains[i] + 0.5)
                case .decrement: settings.setBand(i, db: settings.gains[i] - 0.5)
                @unknown default: break
                }
            }
            .accessibilityAction(named: "Restablecer") { settings.setBand(i, db: 0) }
            #if os(macOS)
            .focusable()
            .help("\(frequency(i)) · \(Self.gain(settings.gains[i]))")
            .onKeyPress(.upArrow) {
                settings.setBand(i, db: settings.gains[i] + 0.5)
                return .handled
            }
            .onKeyPress(.downArrow) {
                settings.setBand(i, db: settings.gains[i] - 0.5)
                return .handled
            }
            .onKeyPress(.return) {
                settings.setBand(i, db: 0)
                return .handled
            }
            #endif
    }

    private func plot(step: CGFloat) -> some View {
        let gains = settings.gains
        let preamp = settings.preamp
        return Canvas { context, size in
            var grid = Path()
            for i in 0..<10 {
                let x = (CGFloat(i) + 0.5) * step
                grid.move(to: CGPoint(x: x, y: 22))
                grid.addLine(to: CGPoint(x: x, y: height + 22))
            }
            for db in [-12.0, 0, 12] {
                grid.move(to: CGPoint(x: 0, y: y(db)))
                grid.addLine(to: CGPoint(x: size.width, y: y(db)))
            }
            context.stroke(grid, with: .color(colors.line), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            var curve = Path()
            var last = CGPoint(x: step / 2, y: y(gains[0] + preamp))
            curve.move(to: last)
            for i in 1..<10 {
                let point = CGPoint(x: last.x + step, y: y(gains[i] + preamp))
                let mid = last.x + step / 2
                curve.addCurve(to: point, control1: CGPoint(x: mid, y: last.y),
                               control2: CGPoint(x: mid, y: point.y))
                last = point
            }
            if !opaque {
                var fill = curve
                fill.addLine(to: CGPoint(x: last.x, y: height + 22))
                fill.addLine(to: CGPoint(x: step / 2, y: height + 22))
                fill.closeSubpath()
                context.fill(fill, with: .linearGradient(Gradient(colors: [ink.opacity(0.24), .clear]),
                                                         startPoint: CGPoint(x: 0, y: 22),
                                                         endPoint: CGPoint(x: 0, y: height + 22)))
            }
            context.stroke(curve, with: .color(ink), lineWidth: 2.5)
        }
    }
}
