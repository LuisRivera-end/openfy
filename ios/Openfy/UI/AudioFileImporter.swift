import SwiftUI
import UniformTypeIdentifiers

/// File picker, import and result alerts shared by Library and Home.
private struct AudioFileImporter: ViewModifier {
    @Binding var isPresented: Bool
    @Binding var isImporting: Bool

    @EnvironmentObject private var library: LibraryRepository
    @State private var summaryMessage: String?
    @State private var errorMessage: String?

    private static let audioTypes: [UTType] = {
        var types: [UTType] = [.mp3, .mpeg4Audio]
        if let aac = UTType("public.aac-audio") ?? UTType(filenameExtension: "aac") {
            types.append(aac)
        }
        if let flac = UTType(filenameExtension: "flac") {
            types.append(flac)
        }
        return types
    }()

    private var summaryBinding: Binding<Bool> {
        Binding(get: { summaryMessage != nil }, set: { if !$0 { summaryMessage = nil } })
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
    }

    func body(content: Content) -> some View {
        content
            .fileImporter(
                isPresented: $isPresented,
                allowedContentTypes: Self.audioTypes,
                allowsMultipleSelection: true
            ) { result in
                handle(result)
            }
            .alert("Importación completada", isPresented: summaryBinding) {
                Button("Aceptar", role: .cancel) {}
            } message: {
                Text(summaryMessage ?? "")
            }
            .alert("No se pudo completar", isPresented: errorBinding) {
                Button("Aceptar", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
    }

    private func handle(_ result: Result<[URL], Error>) {
        switch result {
        case let .success(urls):
            guard !urls.isEmpty else { return }
            Task { @MainActor in
                isImporting = true
                #if os(macOS)
                let summary = await MacAudioImport.importFiles(urls, library: library)
                #else
                let summary = await library.importFiles(urls)
                #endif
                isImporting = false
                if !summary.failed.isEmpty {
                    errorMessage = Self.message(for: summary)
                } else if summary.imported > 0 {
                    NoticeCenter.shared.show(.imported(summary.imported))
                } else {
                    summaryMessage = Self.message(for: summary)
                }
            }
        case let .failure(error):
            errorMessage = libraryErrorMessage(error)
        }
    }

    private static func message(for summary: ImportSummary) -> String {
        #if os(macOS)
        return MacAudioImport.message(summary)
        #else
        var parts: [String] = []
        if summary.imported == 1 {
            parts.append("Se importó 1 canción.")
        } else if summary.imported > 1 {
            parts.append("Se importaron \(summary.imported) canciones.")
        } else {
            parts.append("No se importaron canciones nuevas.")
        }

        if summary.duplicates == 1 {
            parts.append("1 duplicada omitida.")
        } else if summary.duplicates > 1 {
            parts.append("\(summary.duplicates) duplicadas omitidas.")
        }

        if summary.failed.count == 1 {
            parts.append("1 archivo falló al importar.")
        } else if summary.failed.count > 1 {
            parts.append("\(summary.failed.count) archivos fallaron al importar.")
        }

        return parts.joined(separator: " ")
        #endif
    }
}

extension View {
    func importsAudioFiles(isPresented: Binding<Bool>, isImporting: Binding<Bool>) -> some View {
        modifier(AudioFileImporter(isPresented: isPresented, isImporting: isImporting))
    }
}
