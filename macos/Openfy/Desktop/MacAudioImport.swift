import AppKit
import Darwin
import UniformTypeIdentifiers

enum MacAudioImport {
    static let extensions = ["mp3", "m4a", "aac", "flac"]

    @MainActor static func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.resolvesAliases = false
        panel.allowedContentTypes = extensions.compactMap { UTType(filenameExtension: $0) }
        panel.begin { response in
            if response == .OK { open(panel.urls) }
        }
    }

    @MainActor static func open(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let mac = MacServices.shared
        mac.windows?.showMain()
        Task {
            let summary = await importFiles(urls, library: mac.services.library)
            if summary.failed.isEmpty && summary.imported > 0 {
                NoticeCenter.shared.show(.imported(summary.imported))
            } else {
                DesktopText.alert(summary.failed.isEmpty ? "Importación completada" : "No se pudo completar",
                                  detail: message(summary))
            }
        }
    }

    @MainActor static func message(_ summary: ImportSummary) -> String {
        func count(_ value: Int, _ one: String, _ many: String) -> String {
            String(format: DesktopText.localized(value == 1 ? one : many), value)
        }
        var parts = [summary.imported == 0 ? DesktopText.localized("No se importaron canciones nuevas.")
            : count(summary.imported, "Se importó 1 canción.", "Se importaron %ld canciones.")]
        if summary.duplicates > 0 {
            parts.append(count(summary.duplicates, "1 duplicada omitida.", "%ld duplicadas omitidas."))
        }
        if !summary.failed.isEmpty {
            parts.append(count(summary.failed.count, "1 archivo falló al importar.", "%ld archivos fallaron al importar."))
        }
        return parts.joined(separator: " ")
    }

    // Stage through an open descriptor. A path swapped after selection cannot redirect the repository's copy.
    static func stage(_ url: URL, in root: URL) throws -> URL {
        guard url.isFileURL, (url.host ?? "").isEmpty, !url.path.utf8.contains(0), extensions.contains(url.pathExtension.lowercased()) else { throw CocoaError(.fileReadUnsupportedScheme) }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let path = url.path.replacingOccurrences(of: "^/(tmp|var|etc)/", with: "/private/$1/", options: .regularExpression)
        let fd = Darwin.open(path, O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw CocoaError(.fileReadNoPermission) }
        let input = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? input.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else { throw CocoaError(.fileReadUnknown) }
        let folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        let dest = folder.appendingPathComponent(url.lastPathComponent)
        guard FileManager.default.createFile(atPath: dest.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        let output = try FileHandle(forWritingTo: dest)
        defer { try? output.close() }
        while let chunk = try input.read(upToCount: 1_048_576), !chunk.isEmpty {
            try output.write(contentsOf: chunk)
        }
        return dest
    }

    @MainActor static func importFiles(_ urls: [URL], library: LibraryRepository) async -> ImportSummary {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        var summary = ImportSummary()
        // In groups: staging a whole collection first would need twice its size on disk.
        for start in stride(from: 0, to: urls.count, by: 20) {
            let group = Array(urls[start..<min(start + 20, urls.count)])
            let staged = await Task.detached(priority: .utility) {
                do {
                    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
                                                            attributes: [.posixPermissions: 0o700])
                } catch { return [URL?](repeating: nil, count: group.count) }
                return group.map { try? stage($0, in: root) }
            }.value
            let files = staged.compactMap { $0 }
            if !files.isEmpty {
                let part = await library.importFiles(files)
                summary.imported += part.imported
                summary.duplicates += part.duplicates
                summary.failed += part.failed
            }
            for (url, file) in zip(group, staged) where file == nil { summary.failed.append(url.lastPathComponent) }
            await Task.detached(priority: .utility) { try? FileManager.default.removeItem(at: root) }.value
        }
        return summary
    }
}
