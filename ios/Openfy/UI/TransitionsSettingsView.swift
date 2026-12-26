import SwiftUI

/// Settings screen for Mixup transitions (Off / Crossfade / AutoMix), smart duration,
/// manual crossfade duration (2-12 s in 0.5 s steps), and cellular streaming analysis.
struct TransitionsSettingsView: View {
    @EnvironmentObject private var mixSettings: MixSettings
    @Environment(\.openfyColors) private var colors
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var transitionsActive: Bool {
        mixSettings.isTransitionsActive
    }

    private var sliderEnabled: Bool {
        transitionsActive && !mixSettings.smartDuration
    }

    private var streamingAnalysisRelevant: Bool {
        mixSettings.transitionMode == .automix
            || (mixSettings.transitionMode == .crossfade && mixSettings.smartDuration)
    }

    private var modeBinding: Binding<TransitionMode> {
        Binding(
            get: { mixSettings.transitionMode },
            set: { newMode in
                if reduceMotion {
                    mixSettings.setTransitionMode(newMode)
                } else {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        mixSettings.setTransitionMode(newMode)
                    }
                }
            }
        )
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
        List {
            Section {
                if dynamicTypeSize.isAccessibilitySize {
                    ForEach(TransitionMode.allCases, id: \.self) { mode in
                        Button {
                            modeBinding.wrappedValue = mode
                        } label: {
                            HStack {
                                Text(Self.modeTitle(for: mode))
                                    .appFont(.rowTitle)
                                    .foregroundStyle(colors.text)
                                Spacer(minLength: Theme.Spacing.xs)
                                if mixSettings.transitionMode == mode {
                                    Image(systemName: "checkmark")
                                        .font(.body.weight(.semibold))
                                        .foregroundStyle(colors.accent)
                                        .accessibilityHidden(true)
                                }
                            }
                            .frame(minHeight: Theme.Size.minTouchTarget)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(colors.surface)
                        .listRowSeparatorTint(colors.line)
                        .accessibilityLabel(
                            mixSettings.transitionMode == mode
                                ? "\(Self.modeTitle(for: mode)), seleccionado"
                                : Self.modeTitle(for: mode)
                        )
                        .accessibilityAddTraits(
                            mixSettings.transitionMode == mode ? [.isButton, .isSelected] : .isButton
                        )
                    }
                } else {
                    FontAwareSegments(selection: modeBinding, values: TransitionMode.allCases) { Self.modeTitle(for: $0) }
                    .accessibilityLabel("Modo de mezcla")
                    .padding(.vertical, Theme.Spacing.xxs)
                    .listRowBackground(colors.surface)
                    .listRowSeparatorTint(colors.line)
                }
            } header: {
                Text("Modo de mezcla")
            } footer: {
                if mixSettings.transitionMode == .automix {
                    Text("Ajusta el ritmo, la tonalidad y los puntos de entrada y salida automáticamente cuando la canción está analizada.")
                        .foregroundStyle(colors.secondaryForeground)
                } else {
                    Text("Mezcla las canciones al final y al principio para que no haya silencios.")
                        .foregroundStyle(colors.secondaryForeground)
                }
            }

            Section {
                Toggle(isOn: smartDurationBinding) {
                    Text("Duración inteligente")
                        .appFont(.rowTitle)
                        .foregroundStyle(colors.text)
                }
                .tint(colors.accent)
                .disabled(!transitionsActive)
                .frame(minHeight: Theme.Size.minTouchTarget)
                .listRowBackground(colors.surface)
                .listRowSeparatorTint(colors.line)
                .opacity(transitionsActive ? 1.0 : 0.5)
            } footer: {
                Text("Calcula automáticamente la duración ideal según los últimos segundos de la canción actual y cómo sube la siguiente.")
                    .foregroundStyle(colors.secondaryForeground)
            }

            Section {
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.xs) {
                        Text("Duración manual")
                            .appFont(.rowTitle)
                            .foregroundStyle(colors.text)

                        Spacer(minLength: Theme.Spacing.xs)

                        Text(durationReadout)
                            .appFont(.rowSubtitle.weight(.semibold).monospacedDigit())
                            .foregroundStyle(sliderEnabled ? colors.accentText : colors.secondaryForeground)

                        #if os(macOS)
                        if sliderEnabled && mixSettings.crossfadeSeconds != MixConstants.defaultCrossfadeSeconds {
                            Button("Restablecer a 6 segundos") {
                                mixSettings.resetCrossfadeSeconds()
                            }
                            .buttonStyle(.link)
                            .appFont(.caption)
                        }
                        #endif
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
                    .appFont(.duration)
                    .foregroundStyle(colors.secondaryForeground)
                    .accessibilityHidden(true)
                }
                .padding(.vertical, Theme.Spacing.xxs)
                .listRowBackground(colors.surface)
                .listRowSeparatorTint(colors.line)
                .opacity(sliderEnabled ? 1.0 : 0.5)
            }

            Section {
                Toggle(isOn: cellularBinding) {
                    #if os(macOS)
                    Text("Analizar también con conexiones de uso medido")
                        .appFont(.rowTitle)
                        .foregroundStyle(colors.text)
                    #else
                    Text("Analizar también con datos móviles")
                        .appFont(.rowTitle)
                        .foregroundStyle(colors.text)
                    #endif
                }
                .tint(colors.accent)
                .disabled(!streamingAnalysisRelevant)
                .frame(minHeight: Theme.Size.minTouchTarget)
                .listRowBackground(colors.surface)
                .listRowSeparatorTint(colors.line)
                .opacity(streamingAnalysisRelevant ? 1.0 : 0.5)
            } footer: {
                #if os(macOS)
                Text("Por defecto, el análisis en streaming (usado en AutoMix y en Fundido con duración inteligente) evita conexiones de uso medido y se pausa con el modo de bajo consumo.")
                    .foregroundStyle(colors.secondaryForeground)
                #else
                Text("Por defecto, el análisis en streaming (usado en AutoMix y en Fundido con duración inteligente) se hace solo con Wi-Fi y se pausa en el modo de datos reducidos.")
                    .foregroundStyle(colors.secondaryForeground)
                #endif
            }
        }
        #if os(macOS)
        .listStyle(.inset)
        #else
        .listStyle(.insetGrouped)
        #endif
        .scrollContentBackground(.hidden)
        .contentMargins(.bottom, Theme.Spacing.xl, for: .scrollContent)
        .background(OpenfyScreenBackground())
        .navigationTitle("Transiciones")
        .background(NavigationTitleFont().frame(width: 0, height: 0))
        .platformTitleMode(.large)
        .openfyNavigationBarBackground(colors: colors, reduceTransparency: reduceTransparency)
    }

    private static func modeTitle(for mode: TransitionMode) -> String {
        switch mode {
        case .off: return "Desactivado"
        case .crossfade: return "Fundido"
        case .automix: return "AutoMix"
        }
    }
}
