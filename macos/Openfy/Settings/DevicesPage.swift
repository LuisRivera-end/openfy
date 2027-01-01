import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI

/// Target device format for the QR code displayed on Mac.
enum DevicesQRPlatform: String, CaseIterable, Hashable, Sendable {
    case iphone = "iPhone"
    case android = "Android"
}

typealias DevicesPairingOffer = LinkPairingOffer

extension LinkPairingOffer {
    func qrContent(for platform: DevicesQRPlatform) -> String {
        switch platform {
        case .iphone: return iphoneURI
        case .android: return androidJSON
        }
    }

    func remainingSeconds(at now: Date = Date()) -> Int {
        max(0, Int(expiresAt.timeIntervalSince(now).rounded(.down)))
    }

    func formattedCountdown(at now: Date = Date()) -> String {
        let total = remainingSeconds(at: now)
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    /// Encodes a `PairingPayload` into both the iPhone deep-link (`openfy://pair?d=<base64url>`)
    /// and the Android-compatible raw JSON payload defined by `openfy-link-design.md`.
    static func make(from payload: PairingPayload, expiresAt: Date, serviceName: String) -> DevicesPairingOffer? {
        struct Wire: Encodable {
            let v: Int
            let id: String
            let name: String
            let ips: [String]
            let port: Int
            let pin: String
            let code: String
        }
        let wire = Wire(
            v: payload.v,
            id: payload.id,
            name: payload.name,
            ips: payload.ips,
            port: payload.port,
            pin: payload.pin,
            code: PairingCode.normalize(payload.code)
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(wire),
              let json = String(data: data, encoding: .utf8) else {
            return nil
        }
        let base64url = data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return DevicesPairingOffer(
            code: PairingCode.format(payload.code),
            expiresAt: expiresAt,
            iphoneURI: "openfy://pair?d=\(base64url)",
            androidJSON: json,
            serviceName: serviceName
        )
    }
}

/// Generates crisp QR code bitmaps via CoreImage without touching the network.
enum DevicesQRRenderer {
    private static let context = CIContext(options: [.useSoftwareRenderer: false])

    nonisolated static func makeCGImage(from text: String, scale: CGFloat = 8) -> CGImage? {
        guard !text.isEmpty else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        return context.createCGImage(scaled, from: scaled.extent)
    }

    @MainActor
    static func makeImage(from text: String, scale: CGFloat = 8) -> NSImage? {
        guard let cgImage = makeCGImage(from: text, scale: scale) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }
}

/// "Tus equipos" settings page backed exclusively by `LinkModel` (Openfy Link) and `SyncCoordinator`
/// (optional outbound Windows PC link). Performs zero custom networking.
struct DevicesPage: View {
    let link: LinkModel
    private let offerOverride: DevicesPairingOffer?
    private var pairingOffer: DevicesPairingOffer? { offerOverride ?? link.pairingOffer }

    @EnvironmentObject private var sync: SyncCoordinator
    @Environment(\.openfyColors) private var colors
    @Environment(\.locale) private var locale

    @State private var qrPlatform: DevicesQRPlatform = .iphone
    @State private var qrImage: NSImage?
    @State private var qrTask: Task<Void, Never>?
    @State private var countdownText = ""
    @State private var countdownTask: Task<Void, Never>?

    @State private var selectedImportParts: Set<ImportPart> = Set(ImportPart.allCases)
    @State private var showImportSheet = false
    @State private var importPeer: LinkPeer?
    @State private var peerToUnlink: LinkPeer?
    @State private var showUnpairPCConfirmation = false
    @State private var syncingPeerIds: Set<String> = []

    @State private var selectedServiceId: String?
    @State private var discoveredCode = ""
    @State private var manualAddress = ""
    @State private var manualCode = ""
    @State private var isDiscoveringPCs = false

    init(
        link: LinkModel,
        pairingOffer: DevicesPairingOffer? = nil
    ) {
        self.link = link
        offerOverride = pairingOffer
    }

    private var needsPCHistoryChoice: Bool {
        sync.isLinked && sync.link?.telemetryConfirmedAt == 0 && !ScreenshotFixtures.active
    }

    private var unlinkPeerBinding: Binding<Bool> {
        Binding(get: { peerToUnlink != nil }, set: { if !$0 { peerToUnlink = nil } })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                if let failure = link.failure {
                    errorBanner(Self.linkFailureMessage(failure, locale: locale))
                }

                linkedPeersSection

                if let transfer = link.transfer {
                    transferProgressCard(transfer)
                }

                pairingGrid

                windowsPCSection
            }
            .padding(Theme.Spacing.lg)
        }
        .background(OpenfyScreenBackground())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(SettingsIdentifiers.devicesRoot)
        .onAppear {
            link.beginPairing()
            updateQRImage()
            restartCountdown()
        }
        .onChange(of: qrPlatform) { _, _ in
            updateQRImage()
        }
        .onChange(of: pairingOffer) { _, _ in
            updateQRImage()
            restartCountdown()
        }
        .onDisappear {
            link.endPairing()
            qrTask?.cancel()
            qrTask = nil
            countdownTask?.cancel()
            countdownTask = nil
            if isDiscoveringPCs {
                sync.stopDiscovery()
                isDiscoveringPCs = false
            }
        }
        .sheet(isPresented: $showImportSheet) {
            importPartsSheet
        }
        .sheet(isPresented: Binding(get: { needsPCHistoryChoice }, set: { _ in })) {
            pcHistoryChoiceSheet
        }
        .confirmationDialog(
            "Desvincular equipo",
            isPresented: unlinkPeerBinding,
            titleVisibility: .visible,
            presenting: peerToUnlink
        ) { peer in
            Button("Desvincular", role: .destructive) {
                runAction {
                    await link.unlink(peer)
                }
            }
            Button("Cancelar", role: .cancel) { peerToUnlink = nil }
        } message: { peer in
            Text("Se dejará de sincronizar con \(peer.name). Tus favoritos y listas seguirán en esta Mac.")
        }
        .confirmationDialog(
            "Desvincular PC",
            isPresented: $showUnpairPCConfirmation,
            titleVisibility: .visible
        ) {
            Button("Desvincular", role: .destructive) {
                runAction {
                    await sync.unpair()
                }
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Se dejará de sincronizar con \(sync.linkedPCName). Tus favoritos y listas seguirán en esta Mac.")
        }
    }

    // MARK: - Linked Peers (LinkModel)

    private var linkedPeersSection: some View {
        SettingsSectionCard("Equipos vinculados") {
            if link.peers.isEmpty {
                HStack(spacing: Theme.Spacing.sm) {
                    Image(systemName: "laptopcomputer.and.iphone")
                        .font(.title3)
                        .foregroundStyle(colors.secondaryForeground)
                        .frame(width: 28)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Aún no hay equipos vinculados con Openfy Link")
                            .appFont(.rowTitle)
                            .foregroundStyle(colors.text)
                        Text("Acerca tu iPhone en la misma red local o usa el código QR para conectar tus dispositivos sin cuentas ni nube.")
                            .appFont(.caption)
                            .foregroundStyle(colors.secondaryForeground)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(Theme.Spacing.md)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(link.peers.enumerated()), id: \.element.id) { index, peer in
                        if index > 0 {
                            OpenfyDivider()
                        }
                        peerRow(peer)
                    }
                }
            }
        }
    }

    private func peerRow(_ peer: LinkPeer) -> some View {
        let isSyncingPeer = syncingPeerIds.contains(peer.id)
        let libraryBinding = Binding<Bool>(
            get: { peer.preferences.syncLibrary },
            set: { enabled in
                var updated = peer.preferences
                let now = Int64(Date().timeIntervalSince1970 * 1000)
                updated.syncLibrary = enabled
                updated.preferencesUpdatedAt = SyncPreferences.nextTimestamp(
                    now: now,
                    storedPreferencesUpdatedAt: updated.preferencesUpdatedAt
                )
                runAction {
                    await link.setPreferences(updated, for: peer)
                }
            }
        )
        let historyBinding = Binding<Bool>(
            get: { peer.preferences.syncTelemetry },
            set: { enabled in
                var updated = peer.preferences
                let now = Int64(Date().timeIntervalSince1970 * 1000)
                updated.syncTelemetry = enabled
                updated.telemetryConfirmedAt = max(now, updated.telemetryConfirmedAt + 1)
                updated.preferencesUpdatedAt = SyncPreferences.nextTimestamp(
                    now: now,
                    storedPreferencesUpdatedAt: updated.preferencesUpdatedAt
                )
                runAction {
                    await link.setPreferences(updated, for: peer)
                }
            }
        )

        return VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            HStack(spacing: Theme.Spacing.sm) {
                Image(systemName: Self.systemIcon(for: peer.system))
                    .font(.title3)
                    .foregroundStyle(peer.status == .online ? colors.accent : colors.secondaryForeground)
                    .frame(width: 30, height: 30)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(colors.raised)
                    )
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: Theme.Spacing.xs) {
                        Text(verbatim: peer.name)
                            .appFont(.rowTitle)
                            .foregroundStyle(colors.text)
                        statusPill(for: peer.status)
                    }
                    Text(verbatim: Self.peerPreferencesSummary(peer.preferences, locale: locale))
                        .appFont(.caption)
                        .foregroundStyle(colors.secondaryForeground)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Button(isSyncingPeer ? "Sincronizando…" : "Sincronizar ahora") {
                    syncingPeerIds.insert(peer.id)
                    runAction {
                        defer { syncingPeerIds.remove(peer.id) }
                        await link.syncNow(peer)
                    }
                }
                .buttonStyle(.bordered)
                .disabled(isSyncingPeer)

                if peer.system == .iphone && peer.status == .online && link.transfer == nil {
                    Button("Traer todo…") {
                        selectedImportParts = Set(ImportPart.allCases)
                        importPeer = peer
                        showImportSheet = true
                    }
                    .buttonStyle(.bordered)
                }

                Button("Desvincular", role: .destructive) {
                    peerToUnlink = peer
                }
                .buttonStyle(.bordered)
                .tint(colors.danger)
            }

            HStack(spacing: Theme.Spacing.lg) {
                Toggle("Sincronizar biblioteca", isOn: libraryBinding)
                    .toggleStyle(.switch)
                    .tint(colors.accent)
                    .appFont(.caption)
                    .foregroundStyle(colors.text)

                Toggle("Compartir escuchas", isOn: historyBinding)
                    .toggleStyle(.switch)
                    .tint(colors.accent)
                    .appFont(.caption)
                    .foregroundStyle(colors.text)

                Spacer(minLength: 0)
            }
            .padding(.leading, 38)
        }
        .padding(Theme.Spacing.md)
    }

    private func statusPill(for status: LinkPeer.Status) -> some View {
        let label = Self.statusText(for: status, locale: locale)
        let dotColor: Color = {
            switch status {
            case .online: return colors.accent
            case .connecting: return colors.focus
            case .suspended, .offline: return colors.statusOffline
            }
        }()
        return HStack(spacing: 5) {
            Circle()
                .fill(dotColor)
                .frame(width: 7, height: 7)
                .accessibilityHidden(true)
            Text(label)
                .appFont(.caption2.weight(.semibold))
                .foregroundStyle(status == .online ? colors.accentText : colors.secondaryForeground)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(colors.raised))
    }

    // MARK: - Transfer Progress

    private func transferProgressCard(_ transfer: TransferProgress) -> some View {
        let fraction: Double = {
            if transfer.totalBytes > 0 {
                return min(1, max(0, Double(transfer.bytes) / Double(transfer.totalBytes)))
            }
            if transfer.total > 0 {
                return min(1, max(0, Double(transfer.completed) / Double(transfer.total)))
            }
            return 0
        }()
        let percent = Int((fraction * 100).rounded())

        return SettingsSectionCard("Copia desde tu iPhone") {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                HStack(spacing: Theme.Spacing.sm) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(transfer.paused
                             ? "Copia en pausa · \(Self.importPartTitle(transfer.part, locale: locale))"
                             : "Copiando \(Self.importPartTitle(transfer.part, locale: locale)) (\(percent) %)")
                            .appFont(.rowTitle)
                            .foregroundStyle(colors.text)

                        Text(verbatim: Self.transferDetail(transfer, locale: locale))
                            .appFont(.caption.monospacedDigit())
                            .foregroundStyle(colors.secondaryForeground)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Button("Cancelar copia", role: .destructive) {
                        link.cancelImport()
                    }
                    .buttonStyle(.bordered)
                }

                ProgressView(value: fraction, total: 1)
                    .tint(colors.accent)
                    .accessibilityLabel("Progreso de la copia")
                    .accessibilityValue("\(percent) por ciento")
            }
            .padding(Theme.Spacing.md)
        }
    }

    // MARK: - Pairing Grid (One-tap 4 states, QR with iPhone/Android selector, Local Code with Countdown)

    private var pairingGrid: some View {
        let columns = [GridItem(.adaptive(minimum: 300, maximum: 420), spacing: Theme.Spacing.sm)]
        return LazyVGrid(columns: columns, alignment: .leading, spacing: Theme.Spacing.sm) {
            oneTapPairingCard
            qrCodeCard
            localCodeCard
        }
    }

    private var oneTapPairingCard: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            HStack {
                Text("1. Con un toque")
                    .appFont(.rowTitle.weight(.semibold))
                    .foregroundStyle(colors.text)
                Spacer(minLength: 4)
                pairingStateBadge
            }

            switch link.pairing {
            case .idle:
                if link.announced {
                    Text("Abre Openfy en tu iPhone cerca de esta Mac para iniciar la vinculación con un toque.")
                        .appFont(.caption)
                        .foregroundStyle(colors.secondaryForeground)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Tu iPhone no puede encontrar esta Mac. Permite el acceso de Openfy a la red local, o usa el código QR.")
                        .appFont(.caption)
                        .foregroundStyle(colors.danger)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Abrir Ajustes del Sistema") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .buttonStyle(.bordered)
                }

            case .waiting:
                HStack(spacing: Theme.Spacing.sm) {
                    ProgressView()
                        .controlSize(.small)
                        .tint(colors.accent)
                    Text("Esperando confirmación en el otro equipo…")
                        .appFont(.caption)
                        .foregroundStyle(colors.secondaryForeground)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button("Cancelar") {
                    link.cancelPairing()
                }
                .buttonStyle(.bordered)

            case let .compare(code, name):
                Text("Comprueba este número en \(name):")
                    .appFont(.caption)
                    .foregroundStyle(colors.secondaryForeground)

                Text(verbatim: Self.formatSixDigitCode(code))
                    .font(.system(size: 24, weight: .bold, design: .monospaced))
                    .tracking(2)
                    .foregroundStyle(colors.text)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .openfySurface(.well, cornerRadius: colors.radii.row)
                    .accessibilityLabel("Código de verificación \(code)")

                HStack(spacing: Theme.Spacing.xs) {
                    Button("Aceptar en esta Mac") {
                        link.acceptPairing()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(colors.accent)
                    .accessibilityIdentifier(SettingsIdentifiers.devicesAcceptPairing)

                    Button("Rechazar", role: .destructive) {
                        link.rejectPairing()
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier(SettingsIdentifiers.devicesRejectPairing)
                }

            case .done:
                HStack(spacing: Theme.Spacing.xs) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(colors.accent)
                        .accessibilityHidden(true)
                    Text("Equipo vinculado correctamente.")
                        .appFont(.caption.weight(.medium))
                        .foregroundStyle(colors.text)
                }

            case let .failed(reason):
                Text(Self.linkFailureMessage(reason, locale: locale))
                    .appFont(.caption)
                    .foregroundStyle(colors.danger)
                    .fixedSize(horizontal: false, vertical: true)

                Button("Entendido") {
                    link.cancelPairing()
                }
                .buttonStyle(.bordered)
            }

            Spacer(minLength: 0)
        }
        .padding(Theme.Spacing.md)
        .frame(maxWidth: .infinity, minHeight: 156, alignment: .topLeading)
        .openfySurface(.surface, cornerRadius: colors.radii.card)
    }

    private var pairingStateBadge: some View {
        let label: String
        let accent: Bool
        switch link.pairing {
        case .idle:
            label = "Listo"
            accent = false
        case .waiting:
            label = "Esperando"
            accent = true
        case .compare:
            label = "Solicitud"
            accent = true
        case .done:
            label = "Vinculado"
            accent = true
        case .failed:
            label = "Error"
            accent = false
        }
        return Text(LocalizedStringKey(label))
            .appFont(.caption2.weight(.semibold))
            .foregroundStyle(accent ? colors.accentText : colors.secondaryForeground)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(colors.raised))
    }

    private var qrCodeCard: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.md) {
            Group {
                if let qrImage {
                    Image(nsImage: qrImage)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .padding(6)
                        .background(Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .accessibilityLabel(qrPlatform == .iphone
                                            ? "Código QR para iPhone"
                                            : "Código QR para Android")
                } else {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(colors.raised)
                        Image(systemName: "qrcode")
                            .font(.system(size: 32, weight: .regular))
                            .foregroundStyle(colors.secondaryForeground)
                    }
                    .accessibilityLabel("Código QR no disponible todavía")
                }
            }
            .frame(width: 96, height: 96)

            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Text("2. Código QR")
                    .appFont(.rowTitle.weight(.semibold))
                    .foregroundStyle(colors.text)

                FontAwareSegments(selection: $qrPlatform, values: DevicesQRPlatform.allCases) { $0.rawValue }
                    .frame(maxWidth: 164)
                    .accessibilityLabel("Formato del código QR")
                    .accessibilityIdentifier(SettingsIdentifiers.devicesQRPlatform)

                Text(qrPlatform == .iphone
                     ? "La Cámara del iPhone abre Openfy directamente."
                     : "Compatible con el escáner de Openfy para Android.")
                    .appFont(.caption)
                    .foregroundStyle(colors.secondaryForeground)
                    .fixedSize(horizontal: false, vertical: true)

                if pairingOffer == nil {
                    Text("El código aparecerá al iniciarse el servidor local de Openfy Link.")
                        .appFont(.caption2)
                        .foregroundStyle(colors.secondaryForeground)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(Theme.Spacing.md)
        .frame(maxWidth: .infinity, minHeight: 156, alignment: .topLeading)
        .openfySurface(.surface, cornerRadius: colors.radii.card)
    }

    private var localCodeCard: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            HStack {
                Text("3. Código en red local")
                    .appFont(.rowTitle.weight(.semibold))
                    .foregroundStyle(colors.text)
                Spacer(minLength: 4)
                if let offer = pairingOffer {
                    let expired = offer.remainingSeconds() == 0
                    Text(verbatim: expired ? AppearancePreferences.localized("Caducado", locale: locale) : countdownText)
                        .appFont(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(expired ? colors.danger : colors.accentText)
                }
            }

            if let offer = pairingOffer {
                Text(verbatim: offer.code)
                    .font(.system(size: 20, weight: .bold, design: .monospaced))
                    .tracking(2)
                    .foregroundStyle(colors.text)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .openfySurface(.well, cornerRadius: colors.radii.row)
                    .textSelection(.enabled)

                HStack(spacing: Theme.Spacing.xs) {
                    Text(verbatim: offer.serviceName)
                        .appFont(.caption2)
                        .foregroundStyle(colors.secondaryForeground)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Button("Nuevo código") { link.beginPairing() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            } else {
                Text("Cuando el servidor de Openfy Link esté activo, aquí verás el código temporal de 8 caracteres para vincular tu iPhone o Android.")
                    .appFont(.caption)
                    .foregroundStyle(colors.secondaryForeground)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .padding(Theme.Spacing.md)
        .frame(maxWidth: .infinity, minHeight: 156, alignment: .topLeading)
        .openfySurface(.surface, cornerRadius: colors.radii.card)
    }

    // MARK: - Optional Outbound Windows PC Link (SyncCoordinator)

    private var windowsPCSection: some View {
        SettingsSectionCard(
            "Openfy en tu PC (opcional)",
            footer: "Vincula también un PC con Openfy para Windows en la misma red local. El permiso de historial es independiente para cada vínculo."
        ) {
            if sync.isLinked {
                linkedPCContent
            } else {
                unlinkedPCContent
            }
        }
    }

    private var linkedPCContent: some View {
        VStack(spacing: 0) {
            HStack(spacing: Theme.Spacing.sm) {
                Image(systemName: "desktopcomputer")
                    .font(.title3)
                    .foregroundStyle(colors.accent)
                    .frame(width: 28)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(sync.linkedPCName)
                        .appFont(.rowTitle)
                        .foregroundStyle(colors.text)
                    Text(sync.statusSummary)
                        .appFont(.caption)
                        .foregroundStyle(colors.secondaryForeground)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Button(sync.isSyncing ? "Sincronizando…" : "Sincronizar ahora") {
                    runAction { await sync.syncNow() }
                }
                .buttonStyle(.bordered)
                .disabled(sync.isSyncing)

                Button("Desvincular", role: .destructive) {
                    showUnpairPCConfirmation = true
                }
                .buttonStyle(.bordered)
                .tint(colors.danger)
            }
            .padding(Theme.Spacing.md)

            if let error = sync.lastError {
                errorBanner(error)
                    .padding(.horizontal, Theme.Spacing.md)
                    .padding(.bottom, Theme.Spacing.sm)
            }

            OpenfyDivider()

            Toggle(isOn: Binding(
                get: { sync.librarySyncEnabled },
                set: { enabled in runAction { await sync.setLibrarySyncEnabled(enabled) } }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Sincronizar biblioteca")
                        .appFont(.rowTitle)
                        .foregroundStyle(colors.text)
                    Text("Mantiene tus favoritos y listas al día con tu PC.")
                        .appFont(.caption)
                        .foregroundStyle(colors.secondaryForeground)
                }
            }
            .toggleStyle(.switch)
            .tint(colors.accent)
            .padding(Theme.Spacing.md)

            OpenfyDivider()

            Toggle(isOn: Binding(
                get: { sync.telemetryEnabled },
                set: { enabled in runAction { await sync.setTelemetryEnabled(enabled) } }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Compartir escuchas")
                        .appFont(.rowTitle)
                        .foregroundStyle(colors.text)
                    Text("Desactivado por defecto. Si lo desactivas después, se quitarán de esta Mac las escuchas recibidas de tu PC.")
                        .appFont(.caption)
                        .foregroundStyle(colors.secondaryForeground)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(.switch)
            .tint(colors.accent)
            .padding(Theme.Spacing.md)
        }
    }

    private var unlinkedPCContent: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            if let error = sync.lastError {
                errorBanner(error)
            }

            HStack(spacing: Theme.Spacing.sm) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("PCs en tu red local")
                        .appFont(.rowTitle)
                        .foregroundStyle(colors.text)
                    Text(LocalizedStringKey(sync.localNetworkDenied
                         ? (sync.localNetworkPermissionMessage ?? LanDiscovery.localNetworkDeniedMessage)
                         : (isDiscoveringPCs ? "Buscando tu PC en la red local…" : "Busca un PC con Openfy o escribe su dirección IP y el código de 8 caracteres.")))
                        .appFont(.caption)
                        .foregroundStyle(colors.secondaryForeground)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Button(isDiscoveringPCs ? "Detener búsqueda" : "Buscar en red local") {
                    sync.clearError()
                    if isDiscoveringPCs {
                        sync.stopDiscovery()
                        isDiscoveringPCs = false
                    } else {
                        sync.startDiscovery()
                        isDiscoveringPCs = true
                    }
                }
                .buttonStyle(.bordered)
            }

            if !sync.discoveredPCs.isEmpty {
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    ForEach(sync.discoveredPCs) { pc in
                        discoveredPCRow(pc)
                    }
                }
            }

            OpenfyDivider()

            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Text("Conectar con dirección IP")
                    .appFont(.footnote.weight(.semibold))
                    .foregroundStyle(colors.text)

                HStack(spacing: Theme.Spacing.xs) {
                    TextField("192.168.1.20:37421", text: $manualAddress)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel("Dirección IP del PC")

                    TextField("XXXX-XXXX", text: Binding(
                        get: { manualCode },
                        set: { manualCode = Self.formatCodeInput($0) }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .font(.body.monospaced())
                    .frame(width: 136)
                    .accessibilityLabel("Código de vinculación manual")

                    Button(sync.status == .pairing ? "Vinculando…" : "Vincular") {
                        submitManualPCPairing()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(colors.accent)
                    .disabled(
                        sync.status == .pairing
                            || ManualSyncAddress.parse(manualAddress) == nil
                            || !PairingCode.isValid(manualCode)
                    )
                }
            }
        }
        .padding(Theme.Spacing.md)
    }

    private func discoveredPCRow(_ pc: DiscoveredPC) -> some View {
        let isSelected = selectedServiceId == pc.serviceId
        return VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            Button {
                sync.clearError()
                selectedServiceId = isSelected ? nil : pc.serviceId
                discoveredCode = ""
            } label: {
                HStack(spacing: Theme.Spacing.sm) {
                    Image(systemName: "desktopcomputer")
                        .foregroundStyle(isSelected ? colors.accent : colors.secondaryForeground)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(pc.name)
                            .appFont(.rowTitle)
                            .foregroundStyle(colors.text)
                        Text(verbatim: "\(pc.host):\(pc.port)")
                            .appFont(.caption)
                            .foregroundStyle(colors.secondaryForeground)
                    }
                    Spacer()
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(colors.accent)
                            .accessibilityHidden(true)
                    }
                }
                .padding(Theme.Spacing.xs)
                .openfySurface(.raised, cornerRadius: colors.radii.row)
            }
            .buttonStyle(.plain)

            if isSelected {
                HStack(spacing: Theme.Spacing.xs) {
                    TextField("XXXX-XXXX", text: Binding(
                        get: { discoveredCode },
                        set: { discoveredCode = Self.formatCodeInput($0) }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .font(.body.monospaced())
                    .frame(width: 140)
                    .accessibilityLabel("Código de vinculación")

                    Button(sync.status == .pairing ? "Vinculando…" : "Vincular") {
                        let code = discoveredCode
                        runAction {
                            if await sync.pair(service: pc, code: code) {
                                discoveredCode = ""
                                selectedServiceId = nil
                                isDiscoveringPCs = false
                            }
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(colors.accent)
                    .disabled(sync.status == .pairing || !PairingCode.isValid(discoveredCode))
                }
            }
        }
    }

    // MARK: - Sheets

    private var importPartsSheet: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            Text("Traer todo a tu Mac")
                .appFont(.title3.weight(.bold))
                .foregroundStyle(colors.text)
                .accessibilityAddTraits(.isHeader)

            Text("Elige qué quieres copiar desde tu iPhone por la red local.")
                .appFont(.footnote)
                .foregroundStyle(colors.secondaryForeground)

            VStack(spacing: 0) {
                ForEach(Array(ImportPart.allCases.enumerated()), id: \.element) { index, part in
                    if index > 0 { OpenfyDivider() }
                    Toggle(isOn: Binding(
                        get: { selectedImportParts.contains(part) },
                        set: { enabled in
                            if enabled { selectedImportParts.insert(part) } else { selectedImportParts.remove(part) }
                        }
                    )) {
                        Text(verbatim: Self.importPartTitle(part, locale: locale))
                            .appFont(.rowTitle)
                            .foregroundStyle(colors.text)
                    }
                    .toggleStyle(.checkbox)
                    .padding(.horizontal, Theme.Spacing.md)
                    .padding(.vertical, 8)
                }
            }
            .openfySurface(.surface, cornerRadius: colors.radii.card)

            HStack {
                Spacer()
                Button("Cancelar") { showImportSheet = false }
                    .buttonStyle(.bordered)
                Button("Empezar copia") {
                    let parts = selectedImportParts
                    let phone = importPeer
                    showImportSheet = false
                    runAction {
                        await link.startImport(parts, from: phone)
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(colors.accent)
                .disabled(selectedImportParts.isEmpty)
            }
        }
        .padding(Theme.Spacing.lg)
        .frame(minWidth: 420)
        .background(OpenfyScreenBackground())
    }

    private var pcHistoryChoiceSheet: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            Text("¿Cómo quieres tu historial?")
                .appFont(.title3.weight(.bold))
                .foregroundStyle(colors.text)
                .accessibilityAddTraits(.isHeader)
            Text("Tu PC quedó vinculado. Elige si el PC y esta Mac comparten el historial de escucha.")
                .appFont(.footnote)
                .foregroundStyle(colors.secondaryForeground)

            historyOptionButton(
                title: "Historial conjunto",
                icon: "clock.arrow.circlepath",
                description: "Combina escuchas, Más reproducidas, Escuchado recientemente y Tu resumen en todos tus dispositivos.",
                joint: true
            )
            historyOptionButton(
                title: "Historial independiente",
                icon: "laptopcomputer",
                description: "Solo se sincronizan favoritos y playlists. Cada dispositivo conserva sus estadísticas.",
                joint: false
            )
        }
        .padding(Theme.Spacing.lg)
        .frame(minWidth: 440)
        .background(OpenfyScreenBackground())
        .interactiveDismissDisabled()
    }

    private func historyOptionButton(
        title: LocalizedStringKey,
        icon: String,
        description: LocalizedStringKey,
        joint: Bool
    ) -> some View {
        Button {
            runAction { await sync.setTelemetryEnabled(joint) }
        } label: {
            HStack(spacing: Theme.Spacing.md) {
                Image(systemName: icon)
                    .foregroundStyle(colors.accentText)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .appFont(.rowTitle.weight(.semibold))
                        .foregroundStyle(colors.text)
                    Text(description)
                        .appFont(.caption)
                        .foregroundStyle(colors.secondaryForeground)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(Theme.Spacing.md)
            .openfySurface(.raised, cornerRadius: colors.radii.card)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Helpers

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: Theme.Spacing.xs) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(colors.danger)
                .accessibilityHidden(true)
            Text(message)
                .appFont(.caption)
                .foregroundStyle(colors.danger)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Theme.Spacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .openfySurface(.well, cornerRadius: colors.radii.row)
    }

    private func runAction(_ operation: @escaping @MainActor () async -> Void) {
        // Pairing, unlinking and copying belong to the models: leaving this page must not stop them halfway.
        Task { @MainActor in await operation() }
    }

    private func submitManualPCPairing() {
        let address = manualAddress
        let code = manualCode
        runAction {
            if await sync.pair(address: address, code: code) {
                manualCode = ""
            }
        }
    }

    private func updateQRImage() {
        qrTask?.cancel()
        guard let offer = pairingOffer else {
            qrImage = nil
            return
        }
        let payload = offer.qrContent(for: qrPlatform)
        qrTask = Task { @MainActor in
            let cgImage = await Task.detached(priority: .userInitiated) {
                DevicesQRRenderer.makeCGImage(from: payload)
            }.value
            guard !Task.isCancelled else { return }
            qrImage = cgImage.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
        }
    }

    private func restartCountdown() {
        countdownTask?.cancel()
        countdownTask = nil
        guard let offer = pairingOffer else {
            countdownText = ""
            return
        }
        countdownText = offer.formattedCountdown()
        countdownTask = Task { @MainActor in
            while !Task.isCancelled {
                let remaining = offer.remainingSeconds()
                countdownText = offer.formattedCountdown()
                if remaining <= 0 { break }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    static func formatSixDigitCode(_ raw: String) -> String {
        let digits = raw.filter(\.isNumber)
        guard digits.count == 6 else { return raw }
        let mid = digits.index(digits.startIndex, offsetBy: 3)
        return "\(digits[..<mid]) \(digits[mid...])"
    }

    static func formatCodeInput(_ raw: String) -> String {
        let cleaned = raw
            .uppercased()
            .unicodeScalars
            .filter { ($0.value >= 0x30 && $0.value <= 0x39) || ($0.value >= 0x41 && $0.value <= 0x5A) }
        let limited = String(String.UnicodeScalarView(cleaned.prefix(PairingCode.length)))
        if limited.count > 4 {
            let split = limited.index(limited.startIndex, offsetBy: 4)
            return "\(limited[..<split])-\(limited[split...])"
        }
        return limited
    }

    static func systemIcon(for system: LinkPeer.System) -> String {
        switch system {
        case .iphone: return "iphone"
        case .mac: return "laptopcomputer"
        case .pc: return "desktopcomputer"
        case .android: return "smartphone"
        }
    }

    static func statusText(for status: LinkPeer.Status, locale: Locale = .current) -> String {
        switch status {
        case .online: return AppearancePreferences.localized("Conectado", locale: locale)
        case .connecting: return AppearancePreferences.localized("Conectando…", locale: locale)
        case .suspended: return AppearancePreferences.localized("Abre Openfy en tu iPhone", locale: locale)
        case .offline: return AppearancePreferences.localized("Sin conexión", locale: locale)
        }
    }

    static func peerPreferencesSummary(_ prefs: SyncPreferences, locale: Locale = .current) -> String {
        let libraryPart = prefs.syncLibrary ? "Biblioteca activa" : "Biblioteca pausada"
        let historyPart = prefs.syncTelemetry ? "Historial compartido" : "Historial independiente"
        return "\(AppearancePreferences.localized(libraryPart, locale: locale)) · \(AppearancePreferences.localized(historyPart, locale: locale))"
    }

    static func importPartTitle(_ part: ImportPart, locale: Locale = .current) -> String {
        let key: String
        switch part {
        case .favorites: key = "Favoritas"
        case .playlists: key = "Playlists"
        case .albums: key = "Álbumes"
        case .history: key = "Historial"
        case .downloads: key = "Descargas"
        case .localFiles: key = "Archivos propios"
        case .theme: key = "Tema"
        case .equalizer: key = "Ecualizador"
        }
        return AppearancePreferences.localized(key, locale: locale)
    }

    static func transferDetail(_ transfer: TransferProgress, locale: Locale = .current) -> String {
        let format = AppearancePreferences.localized("%@ de %@", locale: locale)
        var segments: [String] = []
        if transfer.total > 0 {
            segments.append(String(format: format, "\(transfer.completed)", "\(transfer.total)"))
        }
        if transfer.totalBytes > 0 {
            let done = ByteCountFormatter.string(fromByteCount: transfer.bytes, countStyle: .file)
            let total = ByteCountFormatter.string(fromByteCount: transfer.totalBytes, countStyle: .file)
            segments.append(String(format: format, done, total))
        }
        return segments.joined(separator: " · ")
    }

    static func linkFailureMessage(_ failure: LinkFailure, locale: Locale = .current) -> String {
        switch failure {
        case .unavailable: return AppearancePreferences.localized("errors.linkUnavailable", locale: locale)
        case .rejected: return AppearancePreferences.localized("errors.linkRejected", locale: locale)
        case .suspended: return AppearancePreferences.localized("errors.linkSuspended", locale: locale)
        case .fileOnOtherDevice: return AppearancePreferences.localized("errors.fileOnOtherDevice", locale: locale)
        case .noSpace: return AppearancePreferences.localized("errors.linkNoSpace", locale: locale)
        case .staleQueue: return AppearancePreferences.localized("alerts.reasons.conflict", locale: locale)
        case .limit: return AppearancePreferences.localized("alerts.reasons.rateLimited", locale: locale)
        case .invalid: return AppearancePreferences.localized("alerts.reasons.unknown", locale: locale)
        }
    }
}
