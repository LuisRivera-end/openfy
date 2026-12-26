import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Serializes file work off the main actor. Only the private directory created
/// here is ever removed, even when a save panel is dismissed during a write.
actor RecapTransfer {
    static let limit = 192 * 1024 * 1024
    private var file: URL?
    private var token: String?
    private var closed = false

    func append(id: String, name: String, offset: Int, base64: String, legacy: Bool = false) throws -> URL {
        try Task.checkCancellation()
        guard !closed, offset >= 0, offset < Self.limit,
              name.range(of: "^Openfy-[A-Za-z0-9-]{1,80}\\.(png|gif|mp4)\\z", options: .regularExpression) != nil,
              base64.utf8.count <= (legacy ? 16 * 1024 * 1024 : RecapBridgeConstants.maxChunkBase64),
              let bytes = Data(base64Encoded: base64), !bytes.isEmpty, bytes.count <= Self.limit - offset
        else { throw URLError(.badURL) }
        let key = String(id.prefix { $0 != "-" })
        guard legacy || (UInt64(key) != nil && id == "\(key)-\(offset)") else { throw URLError(.badURL) }
        if legacy {
            guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
                  let type = CGImageSourceGetType(source), type as String == UTType.png.identifier,
                  CGImageSourceGetCount(source) == 1 else { throw URLError(.cannotDecodeContentData) }
        }
        if offset == 0 {
            guard file == nil else { throw URLError(.badURL) }
            let dir = FileManager.default.temporaryDirectory
                .appendingPathComponent("openfy-recap-" + UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
            file = dir.appendingPathComponent(name)
            token = key
            try Data().write(to: dir.appendingPathComponent(name), options: .withoutOverwriting)
        }
        guard let file, file.lastPathComponent == name, token == key else { throw URLError(.badURL) }
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        guard try handle.seekToEnd() == UInt64(offset) else { throw URLError(.cannotWriteToFile) }
        try Task.checkCancellation()
        try handle.write(contentsOf: bytes)
        return file
    }

    func save(to destination: URL) throws {
        guard !closed, let file else { throw CancellationError() }
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        try Task.checkCancellation()
        try data.write(to: destination, options: .atomic)
    }

    func close() {
        closed = true
        if let file { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        file = nil
    }
}

@MainActor
final class RecapExporter: NSObject, NSSharingServicePickerDelegate, NSSharingServiceDelegate {
    private let controller: RecapWebController
    private weak var window: NSWindow?
    private var transfer: RecapTransfer?
    private var work: Task<Void, Never>?
    private var request: String?
    private var panel: NSSavePanel?
    private var picker: NSSharingServicePicker?
    private var service: NSSharingService?
    private var choice: NSAlert?

    init(controller: RecapWebController, window: NSWindow) {
        self.controller = controller
        self.window = window
    }

    func receive(_ id: String, name: String, offset: Int, last: Bool, encoded: String, legacy: Bool = false) {
        guard request == nil, window != nil, id.utf8.count <= 128 else {
            controller.send(.shareResult(requestId: id, ok: false, error: "save"))
            return
        }
        if offset == 0 { discard() }
        let writer = transfer ?? RecapTransfer()
        transfer = writer
        request = id
        work = Task { @MainActor [weak self] in
            var failure = "save"
            do {
                let file = try await writer.append(id: id, name: name, offset: offset, base64: encoded, legacy: legacy)
                guard !Task.isCancelled, self?.transfer === writer else { return }
                if !last {
                    self?.request = nil
                    self?.work = nil
                    self?.controller.send(.shareResult(requestId: id, ok: true))
                    return
                }
                if file.pathExtension == "mp4" {
                    failure = "audio"
                    guard let clips = try self?.controller.soundtrack.take(requestId: id) else { throw CancellationError() }
                    try await RecapMovieExport.addSoundtrack(to: file, clips: clips)
                }
                guard !Task.isCancelled, self?.transfer === writer else { return }
                self?.choose(file)
            } catch {
                guard !Task.isCancelled, self?.transfer === writer else { return }
                self?.finish(failure)
            }
        }
    }

    private func choose(_ file: URL) {
        guard let window else { finish("cancelled"); return }
        let alert = NSAlert()
        choice = alert
        alert.messageText = String(localized: "Tu Recap está listo")
        alert.informativeText = file.lastPathComponent
        alert.addButton(withTitle: String(localized: "Guardar como…"))
        alert.addButton(withTitle: String(localized: "Compartir…"))
        alert.addButton(withTitle: String(localized: "Cancelar"))
        alert.beginSheetModal(for: window) { [weak self, weak alert] response in
            guard let self, let alert, self.choice === alert else { return }
            self.choice = nil
            switch response {
            case .alertFirstButtonReturn: self.save(file)
            case .alertSecondButtonReturn: self.share(file)
            default: self.finish("cancelled")
            }
        }
    }

    private func save(_ file: URL) {
        guard let window else { finish("cancelled"); return }
        let save = NSSavePanel()
        panel = save
        save.nameFieldStringValue = file.lastPathComponent
        save.canCreateDirectories = true
        if let type = UTType(filenameExtension: file.pathExtension) { save.allowedContentTypes = [type] }
        save.beginSheetModal(for: window) { [weak self, weak save] response in
            guard let self, let save, self.panel === save, let writer = self.transfer else { return }
            self.panel = nil
            guard response == .OK, let url = save.url else { self.finish("cancelled"); return }
            self.work = Task { @MainActor [weak self] in
                do {
                    try await writer.save(to: url)
                    if !Task.isCancelled, self?.transfer === writer { self?.finish(nil) }
                } catch {
                    if !Task.isCancelled, self?.transfer === writer { self?.finish("save") }
                }
            }
        }
    }

    private func share(_ file: URL) {
        guard let view = window?.contentView else { finish("cancelled"); return }
        let share = NSSharingServicePicker(items: [file])
        share.delegate = self
        picker = share
        let rect = NSRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
        share.show(relativeTo: rect, of: view, preferredEdge: .minY)
    }

    func sharingServicePicker(_ sharingServicePicker: NSSharingServicePicker,
                              delegateFor sharingService: NSSharingService) -> (any NSSharingServiceDelegate)? {
        guard sharingServicePicker === picker else { return nil }
        service = sharingService
        return self
    }

    func sharingServicePicker(_ sharingServicePicker: NSSharingServicePicker, didChoose selected: NSSharingService?) {
        guard sharingServicePicker === picker else { return }
        if selected == nil { finish("cancelled") }
        else { service = selected }
    }

    func sharingService(_ sender: NSSharingService, didShareItems items: [Any]) {
        if sender === service { finish(nil) }
    }

    func sharingService(_ sender: NSSharingService, didFailToShareItems items: [Any], error: any Error) {
        if sender === service { finish("save") }
    }

    private func finish(_ error: String?) {
        guard let request else { return }
        discard()
        controller.soundtrack.reset()
        controller.send(.shareResult(requestId: request, ok: error == nil, error: error))
    }

    private func discard() {
        request = nil
        work?.cancel()
        work = nil
        picker?.delegate = nil
        picker = nil
        service?.delegate = nil
        service = nil
        let save = panel
        panel = nil
        save?.cancel(nil)
        let sheet = choice?.window
        choice = nil
        if let sheet, let parent = sheet.sheetParent { parent.endSheet(sheet, returnCode: .cancel) }
        if let transfer { Task { await transfer.close() } }
        transfer = nil
    }

    func close() {
        window = nil
        discard()
        controller.soundtrack.reset()
    }
}
