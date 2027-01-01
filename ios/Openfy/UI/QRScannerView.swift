import AVFoundation
import SwiftUI
import UIKit

/// Full-screen QR scanner that decodes a valid `PairURL` (Mac `openfy://pair?d=...` or PC JSON)
/// and delivers it for explicit user confirmation. Handles camera permissions and devices without a camera.
struct QRScannerView: View {
    let onInvitation: (PairURL) -> Void

    @Environment(\.openfyColors) private var colors
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @State private var authorizationStatus: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)
    @State private var cameraAvailable: Bool = AVCaptureDevice.default(for: .video) != nil
    @State private var invalidNotice: String?

    init(onInvitation: @escaping (PairURL) -> Void) {
        self.onInvitation = onInvitation
    }

    var body: some View {
        NavigationStack {
            ZStack {
                OpenfyScreenBackground()

                if !cameraAvailable {
                    noCameraFallback
                } else {
                    switch authorizationStatus {
                    case .authorized:
                        scannerContent
                    case .notDetermined:
                        requestingPermissionView
                    case .denied, .restricted:
                        cameraDeniedView
                    @unknown default:
                        noCameraFallback
                    }
                }
            }
            .navigationTitle("Escanear código QR")
            .background(NavigationTitleFont().frame(width: 0, height: 0))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cerrar") {
                        dismiss()
                    }
                }
            }
            .task {
                cameraAvailable = AVCaptureDevice.default(for: .video) != nil
                guard cameraAvailable else { return }
                let current = AVCaptureDevice.authorizationStatus(for: .video)
                authorizationStatus = current
                if current == .notDetermined {
                    let granted = await AVCaptureDevice.requestAccess(for: .video)
                    authorizationStatus = granted ? .authorized : .denied
                }
            }
            .onChange(of: invalidNotice) { _, message in
                if let message, !message.isEmpty {
                    AccessibilityNotification.Announcement(message).post()
                }
            }
        }
    }

    // MARK: - Authorized Scanner

    private var scannerContent: some View {
        ZStack {
            QRScannerControllerRepresentable(
                onInvitation: { invitation in
                    invalidNotice = nil
                    onInvitation(invitation)
                },
                onInvalidCode: {
                    invalidNotice = AppearancePreferences.localized("Ese código QR no es de Openfy.", locale: locale)
                }
            )
            .ignoresSafeArea()
            .accessibilityLabel(Text("Visor de cámara para escanear el código QR de Openfy"))

            VStack(spacing: Theme.Spacing.lg) {
                Spacer()

                RoundedRectangle(cornerRadius: Theme.Radius.xl, style: .continuous)
                    .strokeBorder(colors.accent, lineWidth: 3)
                    .frame(width: 240, height: 240)
                    .accessibilityHidden(true)

                VStack(spacing: Theme.Spacing.xs) {
                    Text("Apunta al código QR que aparece en Openfy en tu Mac o PC.")
                        .appFont(.rowSubtitle)
                        .foregroundStyle(colors.text)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, Theme.Spacing.md)
                        .padding(.vertical, Theme.Spacing.sm)
                        .openfySurface(.raised)

                    if let invalidNotice {
                        Text(verbatim: invalidNotice)
                            .appFont(.caption)
                            .foregroundStyle(colors.danger)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, Theme.Spacing.md)
                            .padding(.vertical, Theme.Spacing.xs)
                            .openfySurface(.raised)
                            .accessibilityLabel(Text(verbatim: PhoneDevicePickerLogic.formatted("Error: %@", locale: locale, invalidNotice)))
                    }
                }
                .padding(.horizontal, Theme.Spacing.lg)

                Spacer()
            }
        }
    }

    // MARK: - Permission & Fallback States

    private var requestingPermissionView: some View {
        VStack(spacing: Theme.Spacing.md) {
            ProgressView()
                .tint(colors.accent)
            Text("Solicitando permiso de cámara…")
                .appFont(.rowSubtitle)
                .foregroundStyle(colors.textMuted)
        }
        .padding(Theme.Spacing.lg)
    }

    private var cameraDeniedView: some View {
        VStack(spacing: Theme.Spacing.md) {
            Image(systemName: "camera.fill")
                .font(.largeTitle)
                .foregroundStyle(colors.textMuted)
                .accessibilityHidden(true)

            Text("Acceso a la cámara desactivado")
                .appFont(.sectionTitle)
                .foregroundStyle(colors.text)
                .multilineTextAlignment(.center)

            Text("Permite el acceso a la cámara en Ajustes para escanear el código QR de tu Mac o PC, o vuelve atrás para vincular con el código.")
                .appFont(.rowSubtitle)
                .foregroundStyle(colors.textMuted)
                .multilineTextAlignment(.center)

            Button {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    openURL(url)
                }
            } label: {
                Text("Abrir Ajustes")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(AccentPillButtonStyle())
            .padding(.top, Theme.Spacing.xs)
        }
        .padding(Theme.Spacing.lg)
    }

    private var noCameraFallback: some View {
        VStack(spacing: Theme.Spacing.md) {
            Image(systemName: "qrcode")
                .font(.largeTitle)
                .foregroundStyle(colors.textMuted)
                .accessibilityHidden(true)

            Text("Cámara no disponible")
                .appFont(.sectionTitle)
                .foregroundStyle(colors.text)
                .multilineTextAlignment(.center)

            Text("Este dispositivo no tiene cámara disponible para escanear códigos QR. Vuelve atrás para elegir tu Mac o PC en la red local o introducir su dirección IP y código.")
                .appFont(.rowSubtitle)
                .foregroundStyle(colors.textMuted)
                .multilineTextAlignment(.center)

            Button {
                dismiss()
            } label: {
                Text("Volver a vinculación")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(AccentPillButtonStyle())
            .padding(.top, Theme.Spacing.xs)
        }
        .padding(Theme.Spacing.lg)
    }
}

// MARK: - UIKit AVFoundation Bridge

private struct QRScannerControllerRepresentable: UIViewControllerRepresentable {
    let onInvitation: (PairURL) -> Void
    let onInvalidCode: () -> Void

    func makeUIViewController(context: Context) -> QRScannerViewController {
        QRScannerViewController(onInvitation: onInvitation, onInvalidCode: onInvalidCode)
    }

    func updateUIViewController(_ uiViewController: QRScannerViewController, context: Context) {}
}

private final class QRScannerViewController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    private let onInvitation: (PairURL) -> Void
    private let onInvalidCode: () -> Void

    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "app.openfy.ios.sync.qr-scanner")
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var didFinish = false
    private var lastInvalidFeedbackAt: TimeInterval = 0

    init(
        onInvitation: @escaping (PairURL) -> Void,
        onInvalidCode: @escaping () -> Void
    ) {
        self.onInvitation = onInvitation
        self.onInvalidCode = onInvalidCode
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        layer.frame = view.bounds
        view.layer.addSublayer(layer)
        previewLayer = layer

        configureSession()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        didFinish = false
        let captureSession = session
        sessionQueue.async {
            if !captureSession.isRunning {
                captureSession.startRunning()
            }
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        let captureSession = session
        sessionQueue.async {
            if captureSession.isRunning {
                captureSession.stopRunning()
            }
        }
    }

    private func configureSession() {
        let captureSession = session
        let queue = sessionQueue
        queue.async { [weak self] in
            guard let self else { return }
            captureSession.beginConfiguration()
            defer { captureSession.commitConfiguration() }

            guard let device = AVCaptureDevice.default(for: .video),
                  let input = try? AVCaptureDeviceInput(device: device),
                  captureSession.canAddInput(input)
            else {
                return
            }
            captureSession.addInput(input)

            let output = AVCaptureMetadataOutput()
            guard captureSession.canAddOutput(output) else { return }
            captureSession.addOutput(output)
            output.setMetadataObjectsDelegate(self, queue: queue)
            if output.availableMetadataObjectTypes.contains(.qr) {
                output.metadataObjectTypes = [.qr]
            }
        }
    }

    nonisolated func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        guard let readable = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
              readable.type == .qr,
              let raw = readable.stringValue
        else {
            return
        }

        if let invitation = PairURL.scan(raw) {
            Task { @MainActor [weak self] in
                guard let self, !self.didFinish else { return }
                self.didFinish = true
                let captureSession = self.session
                self.sessionQueue.async {
                    if captureSession.isRunning {
                        captureSession.stopRunning()
                    }
                }
                self.onInvitation(invitation)
            }
        } else {
            Task { @MainActor [weak self] in
                guard let self, !self.didFinish else { return }
                let now = Date().timeIntervalSinceReferenceDate
                if now - self.lastInvalidFeedbackAt > 1.5 {
                    self.lastInvalidFeedbackAt = now
                    self.onInvalidCode()
                }
            }
        }
    }
}
