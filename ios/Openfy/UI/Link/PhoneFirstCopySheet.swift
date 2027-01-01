#if os(iOS)
import SwiftUI

/// Selective first-copy sheet ("Traer todo a tu Mac") showing parts, song count, size estimate,
/// and live transfer progress. Dismissing the sheet does not stop an active transfer.
struct PhoneFirstCopySheet: View {
    let peerName: String?
    let initialParts: Set<ImportPart>
    private let estimateOverride: ((Set<ImportPart>) async throws -> (songs: Int, bytes: Int64))?

    @Environment(LinkModel.self) private var link: LinkModel?
    @Environment(\.openfyColors) private var colors
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss

    @State private var selectedParts: Set<ImportPart>
    @State private var activeParts: Set<ImportPart>
    @State private var estimateResult: (songs: Int, bytes: Int64)?
    @State private var isEstimating = false
    @State private var estimateFailed = false

    init(
        peerName: String? = nil,
        initialParts: Set<ImportPart> = Set(ImportPart.allCases),
        estimate: ((Set<ImportPart>) async throws -> (songs: Int, bytes: Int64))? = nil
    ) {
        let resolvedParts = initialParts.isEmpty ? Set(ImportPart.allCases) : initialParts
        self.peerName = peerName
        self.initialParts = resolvedParts
        self.estimateOverride = estimate
        _selectedParts = State(initialValue: resolvedParts)
        _activeParts = State(initialValue: resolvedParts)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                    if let link, let transfer = link.transfer {
                        progressContent(transfer: transfer, link: link)
                    } else {
                        selectionContent
                    }
                }
                .padding(Theme.Spacing.md)
            }
            .background(OpenfyScreenBackground())
            .navigationTitle("Traer todo a tu Mac")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cerrar") { dismiss() }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(PhoneLinkIdentifiers.firstCopySheet)
        .task(id: selectedParts) {
            await refreshEstimate()
        }
        .onDisappear {
            if estimateOverride == nil { PhoneServices.shared.driver.releaseCopy() }
        }
    }

    // MARK: - Selection

    private var selectionContent: some View {
        let subtitle: String = {
            if let peerName, !peerName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return PhoneDevicePickerLogic.formatted(
                    "Elige qué quieres copiar a %@ por la red local.",
                    locale: locale,
                    peerName
                )
            }
            return AppearancePreferences.localized(
                "Elige qué quieres copiar a tu Mac por la red local.",
                locale: locale
            )
        }()

        return VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            Text(verbatim: subtitle)
                .openfyFont(.bodyMedium)
                .foregroundStyle(colors.secondaryForeground)
                .fixedSize(horizontal: false, vertical: true)

            estimateCard

            VStack(spacing: 0) {
                ForEach(Array(ImportPart.allCases.enumerated()), id: \.element) { index, part in
                    if index > 0 {
                        OpenfyDivider(leadingInset: 44)
                    }
                    partToggleRow(part)
                }
            }
            .openfySurface(.surface, cornerRadius: colors.radii.card)

            Text("El tema y el ecualizador se copian una vez. Después cada equipo conserva los suyos.")
                .openfyFont(.bodySmall)
                .foregroundStyle(colors.secondaryForeground)
                .fixedSize(horizontal: false, vertical: true)

            if let link {
                Button {
                    startCopy(link: link)
                } label: {
                    Text("Empezar copia")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(AccentPillButtonStyle())
                .disabled(selectedParts.isEmpty)
                .accessibilityIdentifier(PhoneLinkIdentifiers.firstCopyStart)
            }

            Button {
                dismiss()
            } label: {
                Text("Ahora no")
                    .openfyFont(.titleSmall)
                    .foregroundStyle(colors.secondaryForeground)
                    .frame(maxWidth: .infinity, minHeight: Theme.Size.minTouchTarget)
            }
            .buttonStyle(.plain)
        }
    }

    private var estimateCard: some View {
        HStack(spacing: Theme.Spacing.sm) {
            Image(systemName: "arrow.left.arrow.right.circle.fill")
                .font(.title3)
                .foregroundStyle(colors.accentText)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text("Resumen de la copia")
                    .openfyFont(.labelLarge)
                    .foregroundStyle(colors.text)

                if isEstimating {
                    HStack(spacing: Theme.Spacing.xs) {
                        ProgressView()
                            .controlSize(.small)
                            .tint(colors.accent)
                        Text("Calculando canciones y tamaño…")
                            .openfyFont(.bodySmall)
                            .foregroundStyle(colors.secondaryForeground)
                    }
                } else if estimateFailed {
                    Text("No se pudo calcular el tamaño.")
                        .openfyFont(.bodySmall)
                        .foregroundStyle(colors.secondaryForeground)
                } else if let result = estimateResult {
                    Text(verbatim: PhoneDevicePickerLogic.estimateSummary(
                        songs: result.songs,
                        bytes: result.bytes,
                        locale: locale
                    ))
                    .openfyFont(.bodySmall, monospacedDigits: true)
                    .foregroundStyle(colors.secondaryForeground)
                } else {
                    Text("Selecciona al menos una opción.")
                        .openfyFont(.bodySmall)
                        .foregroundStyle(colors.secondaryForeground)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(Theme.Spacing.md)
        .openfySurface(.raised, cornerRadius: colors.radii.card)
        .accessibilityElement(children: .combine)
    }

    private func partToggleRow(_ part: ImportPart) -> some View {
        let isOn = Binding<Bool>(
            get: { selectedParts.contains(part) },
            set: { enabled in
                if enabled { selectedParts.insert(part) } else { selectedParts.remove(part) }
            }
        )
        return Toggle(isOn: isOn) {
            HStack(spacing: Theme.Spacing.sm) {
                Image(systemName: PhoneDevicePickerLogic.importPartIcon(part))
                    .font(.body)
                    .foregroundStyle(colors.accentText)
                    .frame(width: 24)
                    .accessibilityHidden(true)

                Text(verbatim: PhoneDevicePickerLogic.importPartTitle(part, locale: locale))
                    .openfyFont(.bodyLarge)
                    .foregroundStyle(colors.text)
            }
        }
        .tint(colors.accent)
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.vertical, Theme.Spacing.xs)
        .frame(minHeight: Theme.Size.minTouchTarget)
    }

    // MARK: - Live Transfer Progress

    private func progressContent(transfer: TransferProgress, link: LinkModel) -> some View {
        let fraction = PhoneDevicePickerLogic.transferFraction(transfer)
        let percent = Int((fraction * 100).rounded())
        let partTitle = PhoneDevicePickerLogic.importPartTitle(transfer.part, locale: locale)
        let detail = PhoneDevicePickerLogic.transferDetail(transfer, locale: locale)
        let heading: String = transfer.paused
            ? PhoneDevicePickerLogic.formatted("Copia en pausa · %@", locale: locale, partTitle)
            : String(
                format: AppearancePreferences.localized("Copiando %@ (%lld %%)", locale: locale),
                partTitle,
                Int64(percent)
            )

        return VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                Text(verbatim: heading)
                    .openfyFont(.titleSmall)
                    .foregroundStyle(colors.text)

                ProgressView(value: fraction, total: 1)
                    .tint(transfer.paused ? colors.secondaryForeground : colors.accent)
                    .accessibilityLabel(Text("Progreso de la copia"))
                    .accessibilityValue(
                        Text(verbatim: String(
                            format: AppearancePreferences.localized("%lld por ciento", locale: locale),
                            Int64(percent)
                        ))
                    )

                if !detail.isEmpty {
                    Text(verbatim: detail)
                        .openfyFont(.bodySmall, monospacedDigits: true)
                        .foregroundStyle(colors.secondaryForeground)
                }

                Text(LocalizedStringKey(
                    transfer.paused
                        ? "La copia se pausó por conexión o batería baja. Puedes reanudarla sin perder lo copiado."
                        : "Puedes cerrar esta ventana; la copia seguirá en curso mientras Openfy esté abierto."
                ))
                    .openfyFont(.bodySmall)
                    .foregroundStyle(colors.secondaryForeground)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(Theme.Spacing.md)
            .openfySurface(.surface, cornerRadius: colors.radii.card)

            if transfer.paused {
                Button {
                    resumeCopy(link: link)
                } label: {
                    Text("Reanudar copia")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(AccentPillButtonStyle())
                .accessibilityIdentifier(PhoneLinkIdentifiers.firstCopyResume)
            }

            Button(role: .destructive) {
                link.cancelImport()
            } label: {
                Text("Cancelar copia")
                    .openfyFont(.titleSmall)
                    .foregroundStyle(colors.danger)
                    .frame(maxWidth: .infinity, minHeight: Theme.Size.minTouchTarget)
                    .openfySurface(.control, cornerRadius: colors.radii.control)
                    .contentShape(Rectangle())
            }
            .buttonStyle(OpenfyPressButtonStyle())
            .accessibilityIdentifier(PhoneLinkIdentifiers.firstCopyCancel)
        }
    }

    // MARK: - Actions

    private func refreshEstimate() async {
        guard link?.transfer == nil else { return }
        guard !selectedParts.isEmpty else {
            estimateResult = (0, 0)
            isEstimating = false
            estimateFailed = false
            return
        }
        isEstimating = true
        estimateFailed = false
        let parts = selectedParts
        do {
            let result: (songs: Int, bytes: Int64)
            if let estimateOverride {
                result = try await estimateOverride(parts)
            } else {
                result = try await PhoneServices.shared.driver.estimateImport(parts)
            }
            guard !Task.isCancelled else { return }
            estimateResult = result
            isEstimating = false
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            estimateFailed = true
            isEstimating = false
        }
    }

    private func startCopy(link: LinkModel) {
        let parts = selectedParts
        guard !parts.isEmpty else { return }
        activeParts = parts
        // Owned by PhoneLinkDriver; closing this sheet must not stop the ongoing copy.
        Task { @MainActor in
            await link.startImport(parts)
        }
    }

    private func resumeCopy(link: LinkModel) {
        let parts = PhoneServices.shared.driver.copyParts ?? activeParts
        Task { @MainActor in
            await link.startImport(parts)
        }
    }
}

/// Compact transfer progress card displayed inside `SyncSettingsView` while a copy runs in the background.
struct PhoneFirstCopyProgressCard: View {
    let transfer: TransferProgress
    let onOpenDetails: () -> Void
    let onResume: () -> Void
    let onCancel: () -> Void

    @Environment(\.openfyColors) private var colors
    @Environment(\.locale) private var locale

    var body: some View {
        let fraction = PhoneDevicePickerLogic.transferFraction(transfer)
        let percent = Int((fraction * 100).rounded())
        let partTitle = PhoneDevicePickerLogic.importPartTitle(transfer.part, locale: locale)
        let detail = PhoneDevicePickerLogic.transferDetail(transfer, locale: locale)
        let heading = transfer.paused
            ? PhoneDevicePickerLogic.formatted("Copia en pausa · %@", locale: locale, partTitle)
            : String(
                format: AppearancePreferences.localized("Copiando %@ (%lld %%)", locale: locale),
                partTitle,
                Int64(percent)
            )

        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            Button(action: onOpenDetails) {
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    Text(verbatim: heading)
                        .appFont(.rowTitle)
                        .foregroundStyle(colors.text)

                    ProgressView(value: fraction, total: 1)
                        .tint(transfer.paused ? colors.secondaryForeground : colors.accent)

                    if !detail.isEmpty {
                        Text(verbatim: detail)
                            .appFont(.caption.monospacedDigit())
                            .foregroundStyle(colors.secondaryForeground)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            HStack(spacing: Theme.Spacing.sm) {
                if transfer.paused {
                    Button("Reanudar", action: onResume)
                        .buttonStyle(.plain)
                        .openfyFont(.labelLarge)
                        .foregroundStyle(colors.accentText)
                        .frame(minHeight: Theme.Size.minTouchTarget)
                }

                Spacer(minLength: 0)

                Button("Cancelar copia", role: .destructive, action: onCancel)
                    .buttonStyle(.plain)
                    .openfyFont(.labelLarge)
                    .foregroundStyle(colors.danger)
                    .frame(minHeight: Theme.Size.minTouchTarget)
            }
        }
        .padding(.vertical, Theme.Spacing.xxs)
    }
}
#endif
