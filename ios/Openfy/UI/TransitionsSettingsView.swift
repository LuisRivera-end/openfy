import SwiftUI

/// Settings screen for Mixup transitions (Off / Crossfade / AutoMix), smart duration,
/// manual crossfade duration (2–12 s in 0.5 s steps), and cellular streaming analysis.
struct TransitionsSettingsView: View {
    @EnvironmentObject private var mixSettings: MixSettings
    @Environment(\.openfyColors) private var colors
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.displayScale) private var displayScale

    private var hairline: CGFloat {
        1.0 / max(displayScale, 1.0)
    }

    private var containerRadius: CGFloat {
        colors.style == .minimal ? 8 : colors.radii.card
    }

    private var transitionsActive: Bool {
        mixSettings.isTransitionsActive
    }

    private var sliderEnabled: Bool {
        transitionsActive && !mixSettings.smartDuration
    }

    private var durationBinding: Binding<Double> {
        Binding(
            get: { mixSettings.crossfadeSeconds },
            set: { newValue in
                mixSettings.setCrossfadeSeconds(newValue)
            }
        )
    }

    private var smartDurationBinding: Binding<Bool> {
        Binding(
            get: { mixSettings.smartDuration },
            set: { mixSettings.setSmartDuration($0) }
        )
    }

    private var cellularBinding: Binding<Bool> {
        Binding(
            get: { mixSettings.analyzeOnCellular },
            set: { mixSettings.setAnalyzeOnCellular($0) }
        )
    }

    private var durationReadout: String {
        if mixSettings.smartDuration && transitionsActive {
            return "Automática"
        }
        return MixSettings.formatSecondsShort(mixSettings.crossfadeSeconds)
    }

    private var durationAccessibilityValue: String {
        if !transitionsActive {
            return "\(MixSettings.formatSecondsAccessible(mixSettings.crossfadeSeconds)), desactivado"
        }
        if mixSettings.smartDuration {
            return "Automática"
        }
        return MixSettings.formatSecondsAccessible(mixSettings.crossfadeSeconds)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.lg) {
                Text("Mezcla las canciones al final y al principio para que no haya silencios.")
                    .font(Theme.Typography.rowSubtitle)
                    .foregroundStyle(colors.textMuted)

                modeSection

                smartDurationSection

                manualDurationSection

                cellularAnalysisSection
            }
            .padding(.horizontal, Theme.Spacing.md)
            .padding(.top, Theme.Spacing.xs)
            .padding(.bottom, Theme.Spacing.xl)
        }
        .background(OpenfyScreenBackground())
        .navigationTitle("Transiciones")
        .navigationBarTitleDisplayMode(.large)
        .toolbarBackground(
            colors.navBarBackgroundStyle(reduceTransparency: reduceTransparency),
            for: .navigationBar
        )
    }

    // MARK: - Mode section

    private var modeSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            Text("Modo de mezcla")
                .font(Theme.Typography.sectionTitle)
                .foregroundStyle(colors.text)
                .accessibilityAddTraits(.isHeader)

            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: Theme.Spacing.xs) {
                    ForEach(TransitionMode.allCases, id: \.self) { mode in
                        modeSegmentButton(mode, fullWidth: true)
                    }
                }
            } else {
                modeSegmentedBar
            }

            if mixSettings.transitionMode == .automix {
                Text("Ajusta el ritmo, la tonalidad y los puntos de entrada y salida automáticamente cuando la canción está analizada.")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(colors.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, Theme.Spacing.xxs)
            }
        }
        .padding(Theme.Spacing.md)
        .openfySurface(.surface, cornerRadius: containerRadius)
    }

    @ViewBuilder
    private var modeSegmentedBar: some View {
        let isClay = colors.style == .clay
        let isMinimal = colors.style == .minimal
        let barRadius: CGFloat = isMinimal ? 4 : colors.radii.control

        let row = HStack(spacing: 4) {
            ForEach(TransitionMode.allCases, id: \.self) { mode in
                modeSegmentButton(mode, fullWidth: false)
            }
        }
        .padding(4)

        if isClay {
            row.openfySurface(.well, cornerRadius: barRadius)
        } else if isMinimal {
            row
                .background(RoundedRectangle(cornerRadius: barRadius, style: .continuous).fill(colors.surface))
                .overlay(
                    RoundedRectangle(cornerRadius: barRadius, style: .continuous)
                        .strokeBorder(colors.glassBorder, lineWidth: hairline)
                )
        } else {
            row.openfySurface(.raised, cornerRadius: barRadius)
        }
    }

    @ViewBuilder
    private func modeSegmentButton(_ mode: TransitionMode, fullWidth: Bool) -> some View {
        let isSelected = mixSettings.transitionMode == mode
        let isClay = colors.style == .clay
        let isMinimal = colors.style == .minimal
        let segmentRadius: CGFloat = isMinimal ? 4 : colors.radii.control

        let labelColor: Color = {
            if !isSelected { return colors.textMuted }
            if isClay { return colors.accentText }
            if isMinimal { return colors.text }
            return colors.onAccent
        }()

        Button {
            if reduceMotion {
                mixSettings.setTransitionMode(mode)
            } else {
                withAnimation(.easeInOut(duration: 0.16)) {
                    mixSettings.setTransitionMode(mode)
                }
            }
        } label: {
            HStack(spacing: Theme.Spacing.xxs) {
                if isSelected && (isClay || fullWidth) {
                    Image(systemName: "checkmark")
                        .font(.caption.weight(.bold))
                        .accessibilityHidden(true)
                } else if isSelected && isMinimal {
                    Rectangle()
                        .fill(colors.text)
                        .frame(width: 5, height: 5)
                        .accessibilityHidden(true)
                }

                Text(Self.modeTitle(for: mode))
                    .font(Theme.Typography.rowSubtitle.weight(isSelected ? .semibold : .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .foregroundStyle(labelColor)
            .frame(maxWidth: .infinity, minHeight: Theme.Size.minTouchTarget)
            .padding(.horizontal, Theme.Spacing.xs)
            .background {
                if isSelected {
                    if isClay {
                        RoundedRectangle(cornerRadius: segmentRadius, style: .continuous)
                            .fill(colors.raised)
                    } else if isMinimal {
                        RoundedRectangle(cornerRadius: segmentRadius, style: .continuous)
                            .fill(colors.surface)
                    } else {
                        RoundedRectangle(cornerRadius: segmentRadius, style: .continuous)
                            .fill(colors.accent)
                    }
                } else if fullWidth {
                    RoundedRectangle(cornerRadius: segmentRadius, style: .continuous)
                        .fill(colors.surface)
                }
            }
            .overlay {
                if isSelected && isMinimal {
                    RoundedRectangle(cornerRadius: segmentRadius, style: .continuous)
                        .strokeBorder(colors.text, lineWidth: 1.5)
                } else if isSelected && isClay, let clay = colors.clay {
                    RoundedRectangle(cornerRadius: segmentRadius, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [clay.highlight, .clear, clay.shade],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1.25
                        )
                } else if fullWidth {
                    RoundedRectangle(cornerRadius: segmentRadius, style: .continuous)
                        .strokeBorder(colors.line, lineWidth: isMinimal ? hairline : 1)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: segmentRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            isSelected
                ? "\(Self.modeTitle(for: mode)), seleccionado"
                : Self.modeTitle(for: mode)
        )
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    // MARK: - Smart duration section

    private var smartDurationSection: some View {
        Toggle(isOn: smartDurationBinding) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Duración inteligente")
                    .font(Theme.Typography.rowTitle)
                    .foregroundStyle(colors.text)

                Text("Calcula automáticamente la duración ideal según los últimos segundos de la canción actual y cómo sube la siguiente.")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(colors.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.trailing, Theme.Spacing.xs)
        }
        .tint(colors.accent)
        .disabled(!transitionsActive)
        .frame(minHeight: Theme.Size.minTouchTarget)
        .padding(Theme.Spacing.md)
        .openfySurface(.surface, cornerRadius: containerRadius)
        .opacity(transitionsActive ? 1.0 : 0.5)
    }

    // MARK: - Manual duration section

    private var manualDurationSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.xs) {
                Text("Duración manual")
                    .font(Theme.Typography.rowTitle)
                    .foregroundStyle(colors.text)
                    .accessibilityAddTraits(.isHeader)

                Spacer(minLength: Theme.Spacing.xs)

                Text(durationReadout)
                    .font(Theme.Typography.rowSubtitle.weight(.semibold).monospacedDigit())
                    .foregroundStyle(sliderEnabled ? colors.accentText : colors.textMuted)
            }

            Slider(
                value: durationBinding,
                in: MixConstants.minCrossfadeSeconds...MixConstants.maxCrossfadeSeconds,
                step: MixConstants.crossfadeStep
            )
            .tint(colors.accent)
            .disabled(!sliderEnabled)
            .frame(minHeight: Theme.Size.minTouchTarget)
            .accessibilityLabel("Duración manual")
            .accessibilityValue(durationAccessibilityValue)
            .accessibilityAction(named: "Restablecer a 6 segundos") {
                if sliderEnabled {
                    mixSettings.resetCrossfadeSeconds()
                }
            }

            HStack {
                Text(MixSettings.formatSecondsShort(MixConstants.minCrossfadeSeconds))
                Spacer()
                Text(MixSettings.formatSecondsShort(MixConstants.defaultCrossfadeSeconds))
                Spacer()
                Text(MixSettings.formatSecondsShort(MixConstants.maxCrossfadeSeconds))
            }
            .font(Theme.Typography.duration)
            .foregroundStyle(colors.textMuted)
            .accessibilityHidden(true)
        }
        .padding(Theme.Spacing.md)
        .openfySurface(.surface, cornerRadius: containerRadius)
        .opacity(sliderEnabled ? 1.0 : 0.5)
    }

    // MARK: - Cellular analysis section

    private var streamingAnalysisRelevant: Bool {
        mixSettings.transitionMode == .automix
            || (mixSettings.transitionMode == .crossfade && mixSettings.smartDuration)
    }

    private var cellularAnalysisSection: some View {
        Toggle(isOn: cellularBinding) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Analizar también con datos móviles")
                    .font(Theme.Typography.rowTitle)
                    .foregroundStyle(colors.text)

                Text("Por defecto, el análisis en streaming (usado en AutoMix y en Fundido con duración inteligente) se hace solo con Wi-Fi y se pausa en el modo de datos reducidos.")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(colors.textMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.trailing, Theme.Spacing.xs)
        }
        .tint(colors.accent)
        .disabled(!streamingAnalysisRelevant)
        .frame(minHeight: Theme.Size.minTouchTarget)
        .padding(Theme.Spacing.md)
        .openfySurface(.surface, cornerRadius: containerRadius)
        .opacity(streamingAnalysisRelevant ? 1.0 : 0.5)
    }

    private static func modeTitle(for mode: TransitionMode) -> String {
        switch mode {
        case .off: return "Desactivado"
        case .crossfade: return "Fundido"
        case .automix: return "AutoMix"
        }
    }
}
