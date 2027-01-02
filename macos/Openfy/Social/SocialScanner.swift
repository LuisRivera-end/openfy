import AVFoundation
import AppKit
import CoreImage
import SwiftUI
import UniformTypeIdentifiers

/// Reads the invitation of another person with the camera of the Mac or from a picture. Nothing is stored or sent.
struct SocialScanner: View {
    let model: SocialModel
    @State private var access = AVCaptureDevice.authorizationStatus(for: .video)
    @State private var invalid = false
    @Environment(\.openfyColors) private var colors

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Escanear código QR").appFont(.social(19, .bold)).foregroundStyle(colors.text).accessibilityAddTraits(.isHeader)
            ZStack {
                Color.black
                if AVCaptureDevice.default(for: .video) == nil { note("No se encontró una cámara. Puedes elegir una imagen del código.") }
                else if access == .authorized { SocialCamera { read($0) } }
                else if access == .notDetermined { ProgressView().controlSize(.small) }
                else { note("Permite la cámara en Ajustes del Sistema o elige una imagen del código.") }
            }
            .frame(width: 440, height: 300)
            .clipShape(RoundedRectangle(cornerRadius: colors.style == .minimal ? 4 : 14, style: .continuous))
            Text(invalid ? "Escanea una invitación de Amigos." : "Apunta al código de la otra persona en Conectar cerca.")
                .appFont(.social(13)).foregroundStyle(invalid ? colors.danger : colors.secondaryForeground)
            HStack {
                MacActionPill("Elegir una imagen", systemImage: "photo") { choose() }
                Spacer()
                Button("Cerrar") { model.scanning = false }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .background(colors.surface)
        .accessibilityIdentifier("social.scanner")
        .task {
            guard access == .notDetermined, AVCaptureDevice.default(for: .video) != nil else { return }
            access = await AVCaptureDevice.requestAccess(for: .video) ? .authorized : .denied
        }
    }

    private func note(_ text: LocalizedStringKey) -> some View {
        Text(text).appFont(.social(13)).foregroundStyle(.white).multilineTextAlignment(.center).padding(24)
    }

    private func read(_ value: String) {
        if SocialWire.invitation(value) { model.scanned(value) } else { invalid = true }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        Task {
            guard await panel.begin() == .OK, let url = panel.url else { return }
            read(await Task.detached { Self.code(in: url) }.value ?? "")
        }
    }

    nonisolated static func code(in url: URL) -> String? {
        guard let image = CIImage(contentsOf: url) else { return nil }
        let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
        return detector?.features(in: image).lazy.compactMap { ($0 as? CIQRCodeFeature)?.messageString }.first
    }
}

private struct SocialCamera: NSViewRepresentable {
    let found: @MainActor (String) -> Void

    func makeNSView(context: Context) -> SocialCameraView { SocialCameraView(found: found) }
    func updateNSView(_ view: SocialCameraView, context: Context) {}
    static func dismantleNSView(_ view: SocialCameraView, coordinator: ()) { view.stop() }
}

/// The capture session is configured and stopped on its own queue, because both block.
private final class SocialCameraReader: @unchecked Sendable {
    let session = AVCaptureSession()
    let queue = DispatchQueue(label: "app.openfy.social.camera")

    func start(_ delegate: any AVCaptureMetadataOutputObjectsDelegate) {
        nonisolated(unsafe) let delegate = delegate
        queue.async { [self] in
            guard let camera = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: camera) else { return }
            let output = AVCaptureMetadataOutput()
            session.beginConfiguration()
            if session.canAddInput(input), session.canAddOutput(output) {
                session.addInput(input)
                session.addOutput(output)
                output.setMetadataObjectsDelegate(delegate, queue: .main)
                if output.availableMetadataObjectTypes.contains(.qr) { output.metadataObjectTypes = [.qr] }
            }
            session.commitConfiguration()
            session.startRunning()
        }
    }

    func stop() { queue.async { [self] in if session.isRunning { session.stopRunning() } } }
}

private final class SocialCameraView: NSView, AVCaptureMetadataOutputObjectsDelegate {
    private let reader = SocialCameraReader()
    private let found: @MainActor (String) -> Void

    init(found: @escaping @MainActor (String) -> Void) {
        self.found = found
        super.init(frame: .zero)
        let preview = AVCaptureVideoPreviewLayer(session: reader.session)
        preview.videoGravity = .resizeAspectFill
        layer = preview
        wantsLayer = true
        reader.start(self)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    func stop() { reader.stop() }

    nonisolated func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
        guard let text = objects.lazy.compactMap({ ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }).first else { return }
        // The output delivers on the main queue.
        MainActor.assumeIsolated { found(text) }
    }
}
