import MessageUI
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Form that prepares an email to report a bug or suggest an improvement.
struct ContactView: View {
    let bug: Bool

    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var themeStore: ThemeStore
    @Environment(\.openfyColors) private var colors
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.locale) private var locale
    @Environment(\.openURL) private var openURL
    @FocusState private var mainFocused: Bool
    @State private var area = "other"
    @State private var main = ""
    @State private var detail = ""
    @State private var frequency = ""
    @State private var includeLogs = true
    @State private var missing = false
    @State private var busy = false
    @State private var status = ""
    @State private var preview: Preview?
    @State private var mail: MailDraft?
    @State private var shared: SharedReport?

    private static let maxAnswer = 4000

    private struct Preview: Identifiable {
        let id = UUID()
        let lines: [String]
    }

    private struct SharedReport: Identifiable {
        let url: URL
        var id: URL { url }
    }

    private struct Prepared {
        let subject, message, report: String
        let technical: [ContactLine]
        let errors: [String]
        let attach: Bool
    }

    private func t(_ key: String) -> String { AppearancePreferences.localized("contact.\(key)", locale: locale) }
    private func t(_ key: String, _ argument: String) -> String { String(format: t(key), argument) }

    var body: some View {
        Form {
            Section {
                if bug {
                    Picker(selection: $area) {
                        ForEach(ContactReport.areas, id: \.id) { Text(verbatim: t("areas.\($0.id)")).tag($0.id) }
                    } label: { Text(verbatim: t("area")) }
                    .frame(minHeight: 44)
                }
            } header: {
                Text(verbatim: t(bug ? "reportIntro" : "ideaIntro"))
                    .textCase(nil).appFont(.subheadline).foregroundStyle(colors.text)
            }
            .listRowBackground(colors.surface)

            Section {
                answer(t(bug ? "whatPlaceholder" : "ideaPlaceholder"), label: t(bug ? "what" : "idea"), text: $main)
                    .focused($mainFocused)
                    .accessibilityIdentifier("openfy.contact.main")
            } header: {
                question(t(bug ? "what" : "idea"))
            } footer: {
                if missing { Text(verbatim: t("required")).foregroundStyle(colors.danger) }
            }
            .listRowBackground(colors.surface)

            Section {
                answer(t(bug ? "stepsPlaceholder" : "purposePlaceholder"), label: t(bug ? "steps" : "purpose"), text: $detail)
            } header: {
                question(t(bug ? "steps" : "purpose"))
            }
            .listRowBackground(colors.surface)

            if bug {
                Section {
                    Picker(selection: $frequency) {
                        Text(verbatim: t("unset")).tag("")
                        ForEach(ContactReport.frequencies, id: \.self) { Text(verbatim: t("frequencies.\($0)")).tag($0) }
                    } label: { Text(verbatim: t("frequency")) }
                    .frame(minHeight: 44)
                }
                .listRowBackground(colors.surface)

                Section {
                    Toggle(isOn: $includeLogs) { Text(verbatim: t("logs")) }.frame(minHeight: 44)
                } footer: {
                    Text(verbatim: t("logsDescription"))
                }
                .listRowBackground(colors.surface)
            }

            Section {
                Button { send() } label: {
                    Text(verbatim: t(busy ? "preparing" : "open")).frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .tint(colors.accent)
                .foregroundStyle(colors.onAccent)
                .accessibilityIdentifier("openfy.contact.send")
                Button { run { preview = Preview(lines: await prepare().report.components(separatedBy: .newlines)) } } label: {
                    Text(verbatim: t("preview")).frame(minHeight: 44)
                }
                Button {
                    UIPasteboard.general.string = ContactReport.address
                    announce(t("copied"))
                } label: {
                    Text(verbatim: t("copyAddress")).frame(minHeight: 44)
                }
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    if !status.isEmpty { Text(verbatim: status) }
                    Text(verbatim: ContactReport.address).textSelection(.enabled)
                }
            }
            .disabled(busy)
            .listRowBackground(colors.surface)
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background(colors.bg)
        .foregroundStyle(colors.text)
        .tint(colors.accentText)
        .navigationTitle(Text(verbatim: t(bug ? "reportTitle" : "ideaTitle")))
        .background(NavigationTitleFont().frame(width: 0, height: 0))
        .platformTitleMode(.inline)
        .openfyNavigationBarBackground(colors: colors, reduceTransparency: opaque)
        .sheet(item: $preview) { content in previewSheet(content.lines) }
        .sheet(item: $mail) { draft in
            MailComposer(draft: draft) { mail = nil }.ignoresSafeArea()
        }
        .sheet(item: $shared) { ActivitySheet(items: [$0.url]) }
    }

    private func question(_ text: String) -> some View {
        Text(verbatim: text).textCase(nil).appFont(.subheadline).foregroundStyle(colors.text)
    }

    private func answer(_ placeholder: String, label: String, text: Binding<String>) -> some View {
        TextField("", text: text, prompt: Text(verbatim: placeholder), axis: .vertical)
            .lineLimit(3...8)
            .accessibilityLabel(Text(verbatim: label))
            .onChange(of: text.wrappedValue) { _, value in
                if value.count > Self.maxAnswer { text.wrappedValue = String(value.prefix(Self.maxAnswer)) }
                missing = false
            }
    }

    /// Split by line: one huge Text with every log would block the interface.
    private func previewSheet(_ lines: [String]) -> some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(lines.indices, id: \.self) { index in
                        Text(verbatim: lines[index]).font(.caption.monospaced()).textSelection(.enabled)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }
            .background(colors.bg)
            .foregroundStyle(colors.text)
            .navigationTitle(Text(verbatim: t("previewTitle")))
            .platformTitleMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Cerrar") { preview = nil } }
            }
        }
    }

    private func announce(_ text: String) {
        status = text
        UIAccessibility.post(notification: .announcement, argument: text)
    }

    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do { try await action() } catch {
                DiagnosticsLog.warn("Contact", "Could not prepare the report: \((error as NSError).domain) \((error as NSError).code)")
                announce(t("prepareFailed"))
            }
        }
    }

    private func send() {
        guard !main.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            missing = true
            mainFocused = true
            UIAccessibility.post(notification: .announcement, argument: t("required"))
            return
        }
        run {
            let contact = await prepare()
            let file = contact.attach ? try Self.write(contact.report) : nil
            if MFMailComposeViewController.canSendMail() {
                mail = MailDraft(
                    subject: contact.subject,
                    body: ContactReport.body(message: contact.message, technical: contact.technical, errors: contact.errors),
                    file: file
                )
                announce(t("prepared"))
            } else if let file {
                announce(t("shareHint", ContactReport.address))
                shared = SharedReport(url: file)
            } else {
                // Another email app can still receive a link, although without attachments.
                let link = ContactReport.mailto(subject: contact.subject, message: contact.message, technical: contact.technical, errors: contact.errors)
                guard let url = URL(string: link.url) else { return }
                openURL(url) { accepted in announce(accepted ? t("prepared") : t("openFailed", ContactReport.address)) }
            }
        }
    }

    private static func write(_ report: String) throws -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("openfy-reporte-\(formatter.string(from: Date())).txt")
        try Data(report.utf8).write(to: file, options: .atomic)
        return file
    }

    /// One object feeds the preview, the file and the email, so what is shown is what is sent.
    @MainActor
    private func prepare() async -> Prepared {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        let subject = ContactReport.subject(bug: bug, area: area, platform: "iOS", version: version, build: build)
        let message = ContactReport.message(bug
            ? [(t("what"), main), (t("steps"), detail), (t("frequency"), frequency.isEmpty ? "" : t("frequencies.\(frequency)"))]
            : [(t("idea"), main), (t("purpose"), detail)])
        var technical: [ContactLine] = [(t("tech.app"), "\(version) (\(build))"), (t("tech.platform"), "iOS")]
        if bug { technical += deviceLines() }
        var logs: [ContactLine] = []
        if bug && includeLogs {
            let events = await DiagnosticsLog.events()
            let crash = CrashDiagnostics.last()
            let titles = (t("logTitles.events"), t("logTitles.crash"))
            // Cleaning a full log takes long enough to be noticed on the main thread.
            logs = await Task.detached(priority: .userInitiated) { () -> [ContactLine] in
                [(titles.0, ContactReport.tail(ContactReport.redact(events))), (titles.1, ContactReport.tail(ContactReport.redact(crash)))]
            }.value
        }
        let errors = logs.first.map { ContactReport.recentErrors($0.value) } ?? []
        // Mail accepts any length; only the link used without Mail needs the file when it does not fit.
        let long = !MFMailComposeViewController.canSendMail()
            && ContactReport.mailto(subject: subject, message: message, technical: technical, errors: []).truncated
        return Prepared(subject: subject, message: message,
                        report: ContactReport.report(subject: subject, message: message, technical: technical, logs: logs),
                        technical: technical, errors: errors, attach: !logs.isEmpty || long)
    }

    @MainActor
    private func deviceLines() -> [ContactLine] {
        var system = utsname()
        uname(&system)
        let model = withUnsafeBytes(of: &system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let free = (try? URL(fileURLWithPath: NSHomeDirectory())
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage
        let process = ProcessInfo.processInfo
        let screen = UIScreen.main
        let downloads = Dictionary(grouping: library.downloads.values, by: \.state).map { "\($0.key)=\($0.value.count)" }.sorted()
        return [
            (t("tech.system"), "iOS \(UIDevice.current.systemVersion)"),
            (t("tech.device"), model),
            (t("tech.processor"), "\(process.processorCount) × arm64"),
            (t("tech.memory"), ByteCountFormatter.string(fromByteCount: Int64(process.physicalMemory), countStyle: .memory)),
            (t("tech.storage"), free.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? ""),
            (t("tech.screen"), "\(Int(screen.bounds.width)) × \(Int(screen.bounds.height)) @\(Int(screen.scale))"),
            (t("tech.theme"), "\(themeStore.style.rawValue) · \(themeStore.mode.rawValue)"),
            (t("tech.language"), locale.identifier),
            (t("tech.network"), t(NetworkReachability.shared.isOnline ? "network.online" : "network.offline")),
            (t("areas.downloads"), downloads.joined(separator: ", ")),
        ]
    }
}

struct MailDraft: Identifiable {
    let id = UUID()
    let subject, body: String
    let file: URL?
}

private struct MailComposer: UIViewControllerRepresentable {
    let draft: MailDraft
    let finish: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(finish: finish) }

    func makeUIViewController(context: Context) -> MFMailComposeViewController {
        let controller = MFMailComposeViewController()
        controller.mailComposeDelegate = context.coordinator
        controller.setToRecipients([ContactReport.address])
        controller.setSubject(draft.subject)
        controller.setMessageBody(draft.body, isHTML: false)
        if let file = draft.file, let data = try? Data(contentsOf: file) {
            controller.addAttachmentData(data, mimeType: "text/plain", fileName: file.lastPathComponent)
        }
        return controller
    }

    func updateUIViewController(_ controller: MFMailComposeViewController, context: Context) {}

    final class Coordinator: NSObject, MFMailComposeViewControllerDelegate {
        private let finish: () -> Void
        init(finish: @escaping () -> Void) { self.finish = finish }

        func mailComposeController(_ controller: MFMailComposeViewController, didFinishWith result: MFMailComposeResult, error: Error?) {
            finish()
        }
    }
}
