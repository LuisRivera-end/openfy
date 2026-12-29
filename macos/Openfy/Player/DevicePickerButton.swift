import SwiftUI

/// Chooses the device that plays (Openfy Link peers and AirPlay). Reused by the shell, player, and menu bar.
struct DevicePickerButton: View {
    private let link: LinkModel
    private let intent: PlaybackIntent
    private let openSettings: (@MainActor () -> Void)?
    private let accessibilityID: String

    @Environment(\.locale) private var locale
    @State private var showPicker = false

    init() {
        self.link = MacServices.shared.link
        self.intent = MacServices.shared.intent
        self.openSettings = { MacServices.shared.windows?.openSettings(.devices) }
        self.accessibilityID = "openfy.player.devicePicker"
    }

    init(
        link: LinkModel,
        intent: PlaybackIntent,
        openSettings: (@MainActor () -> Void)? = nil,
        accessibilityID: String = "openfy.player.devicePicker"
    ) {
        self.link = link
        self.intent = intent
        self.openSettings = openSettings
        self.accessibilityID = accessibilityID
    }

    var body: some View {
        let activePeer = link.target
        let hasOnlinePeer = link.peers.contains(where: \.canControl)
        let helpText = activePeer.map { PlayerText.format("Controlando %@", locale: locale, $0.name) }
            ?? PlayerText.localized("Reproducir en…", locale: locale)
        let a11yText = activePeer.map { PlayerText.format("Reproducir en… · Controlando %@", locale: locale, $0.name) }
            ?? PlayerText.localized("Reproducir en…", locale: locale)

        Button {
            showPicker.toggle()
        } label: {
            DevicePickerButtonLabel(
                activePeer: activePeer,
                hasOnlinePeer: hasOnlinePeer,
                showPicker: showPicker
            )
        }
        .buttonStyle(OpenfyPressButtonStyle())
        .help(helpText)
        .accessibilityLabel(Text(verbatim: a11yText))
        .accessibilityAddTraits(activePeer != nil || showPicker ? .isSelected : [])
        .accessibilityIdentifier(accessibilityID)
        .popover(isPresented: $showPicker, arrowEdge: .top) {
            DevicePicker(
                link: link,
                intent: intent,
                openSettings: openSettings,
                onDismiss: { showPicker = false }
            )
        }
    }
}

private struct DevicePickerButtonLabel: View {
    let activePeer: LinkPeer?
    let hasOnlinePeer: Bool
    let showPicker: Bool

    @Environment(\.openfyColors) private var colors

    var body: some View {
        if let activePeer {
            HStack(spacing: 6) {
                Image(systemName: DevicePickerLogic.iconName(for: activePeer.system))
                    .font(.system(size: 13, weight: .semibold))
                    .accessibilityHidden(true)
                Text(verbatim: activePeer.name)
                    .openfyFont(.labelSmall)
                    .fontWeight(.semibold)
                    .lineLimit(1)
            }
            .foregroundStyle(colors.accentText)
            .padding(.horizontal, 10)
            .frame(minWidth: 32, minHeight: 32)
            .background(colors.accent.opacity(0.16), in: Capsule())
            .overlay(Capsule().strokeBorder(colors.accentText.opacity(0.45), lineWidth: 1))
            .contentShape(Capsule())
        } else {
            Image(systemName: hasOnlinePeer ? "laptopcomputer.and.iphone" : "hifispeaker.2")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(showPicker ? colors.accentText : colors.text.opacity(0.88))
                .frame(width: 32, height: 32)
                .background(
                    Circle().fill(showPicker ? colors.accent.opacity(0.16) : colors.overlay.opacity(0.08))
                )
                .contentShape(Circle())
        }
    }
}
