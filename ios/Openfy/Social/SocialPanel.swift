#if os(iOS)
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// Native Friends. Only the temporary forms open a browser, and it ends with them. Twin of FriendsPanel.kt.
struct SocialPanel: View {
    @Bindable var session: SocialSession
    @Environment(\.openfyColors) private var colors

    var body: some View {
        content
            .frame(maxWidth: covers ? .infinity : CGFloat(SocialWire.drawerWidth), maxHeight: .infinity)
            .id(session.visit)
            .backSwipe { session.back() }
            .accessibilityAction(.escape) { session.back() }
            .fullScreenCover(isPresented: $session.scanning) { QRScannerView(invitation: session.scanResult) }
            .fileExporter(isPresented: $session.exporting, document: session.document, contentType: .json,
                          defaultFilename: "Openfy-biblioteca", onCompletion: session.finishExport)
            .accessibilityIdentifier("social.panel")
    }

    private var covers: Bool {
        guard let view = session.view else { return !session.source.isEmpty }
        return !view.page.isEmpty
    }

    @ViewBuilder private var content: some View {
        if let view = session.view {
            let app = FriendsColors(colors)
            let theme = view.profile.flatMap { session.palette?.value ?? $0.theme }
            let lower = (view.profilePage ? FriendsColors(theme: theme) : nil) ?? app
            let layered = !view.base.isEmpty
            let covered = view.drawer || view.route == "share"
            ZStack(alignment: .trailing) {
                if !view.page.isEmpty {
                    ZStack {
                        if view.profilePage { FriendProfile(social: session, view: view, colors: lower) }
                        else {
                            app.bg.ignoresSafeArea()
                            if view.nativeForm(view.page) { FriendsNativeForm(session: session, view: view, route: view.page, colors: app) }
                            else { FriendsForm(session, route: view.page, view: view, colors: app) }
                        }
                    }
                    .id(view.page + "/" + session.under)
                    .allowsHitTesting(!covered).accessibilityHidden(covered)
                }
                if view.route == "share" { FriendsForm(session, route: "share", view: view, colors: lower, profile: theme) }
                if view.drawer {
                    if layered {
                        Color.clear.contentShape(Rectangle()).onTapGesture { session.dismiss() }.accessibilityHidden(true)
                    }
                    FriendsDrawer(session: session, view: view, colors: layered && view.profilePage ? lower.drawer : app,
                                  app: app, theme: layered && view.profilePage ? theme : nil)
                }
            }
        } else {
            ZStack {
                colors.bg.ignoresSafeArea()
                if session.failed {
                    VStack(spacing: 12) {
                        FriendsText("No se pudo abrir Amigos.", colors.text, 16)
                        FriendsButton(label: "Reintentar", colors: FriendsColors(colors), primary: true) { session.retry() }
                        FriendsButton(label: "Cerrar", colors: FriendsColors(colors)) { session.close() }
                    }
                } else { ProgressView().tint(colors.accent) }
            }
        }
    }
}

private struct FriendsDrawer: View {
    let session: SocialSession, view: FriendsView, colors: FriendsColors, app: FriendsColors, theme: [String: String]?
    @Environment(\.openfyColors) private var style
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var entered = false

    var body: some View {
        VStack(spacing: 0) {
            if view.native {
                FriendsHeader(social: session, view: view, colors: colors)
                FriendsNativeForm(session: session, view: view, route: view.route, colors: colors).id(view.route)
            } else if view.form {
                FriendsForm(session, route: view.route, view: view, colors: app, profile: theme.map { FriendsColors.css($0, drawer: true) })
                    .id(view.route)
            } else {
                FriendsHeader(social: session, view: view, colors: colors)
                FriendsPeople(social: session, view: view, colors: colors)
            }
        }
        .frame(maxWidth: CGFloat(SocialWire.drawerWidth), maxHeight: .infinity)
        .background { fill.ignoresSafeArea() }
        .shadow(color: .black.opacity(0.14), radius: 16, x: -4)
        .offset(x: entered || reduceMotion ? 0 : 32).opacity(entered || reduceMotion ? 1 : 0)
        .onAppear { withAnimation(.easeOut(duration: 0.18)) { entered = true } }
        .accessibilityAddTraits(.isModal)
        .accessibilityIdentifier("friends.drawer")
    }

    @ViewBuilder private var fill: some View {
        if theme == nil { colors.surface }
        else if style.style == .minimal { colors.bg }
        else {
            LinearGradient(stops: [.init(color: colors.top, location: 0), .init(color: colors.bg, location: 0.76)], startPoint: .top, endPoint: .bottom)
        }
    }
}

/// One form that the shared session describes.
private struct FriendsNativeForm: View {
    let session: SocialSession, view: FriendsView, route: String, colors: FriendsColors
    @Environment(\.openfyColors) private var app
    @State private var picking = false
    @State private var busy = false
    @State private var chosen: PhotosPickerItem?

    /// The picker waits for the dialog that asked for it to close.
    private func choose() {
        guard session.pick != nil, !picking, session.forms[route]?.sheet == nil else { return }
        busy = true
        picking = true
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let form = session.forms[route] {
                    FriendsButton(label: form.back, colors: colors, icon: "chevron.left") { session.back() }
                    FriendsText(form.title, colors.text, 24, bold: true).accessibilityAddTraits(.isHeader)
                    FriendsNotices(social: session, view: view, colors: colors)
                    FriendsFormNodes(form: form, ink: ink, host: session, waiting: busy, input: { key, value, seq in session.input(route, key, value, seq) },
                                     closed: { choose() })
                } else { ProgressView().tint(colors.accent).frame(maxWidth: .infinity).padding(.top, 60) }
            }
            .padding(.horizontal, 18).padding(.top, 12).padding(.bottom, 28)
            .frame(maxWidth: 640).frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .overlay(alignment: .top) {
            if session.forms[route]?.busy == true {
                ProgressView().progressViewStyle(.linear).tint(colors.accent).accessibilityLabel(Text(verbatim: "Actualizando"))
            }
        }
        .accessibilityIdentifier("friends.form.native")
        .photosPicker(isPresented: $picking, selection: $chosen, matching: session.pick == "banner" ? .any(of: [.images, .videos]) : .images)
        .onChange(of: session.pick) { _, next in
            guard next != nil else { return }
            Task {
                // Long enough for a dialog that is closing, which calls `choose` by itself when it ends.
                try? await Task.sleep(for: .milliseconds(700))
                choose()
            }
        }
        .onChange(of: picking) { _, open in
            guard !open else { return }
            let banner = session.pick == "banner"
            Task {
                try? await Task.sleep(for: .milliseconds(500))
                let item = chosen
                chosen = nil
                session.pick = nil
                busy = false
                guard let item else { return }
                let file = try? await item.loadTransferable(type: PickedFile.self)
                await session.openPicked(route, file?.url, banner: banner)
            }
        }
    }

    private var ink: FormInk {
        FormInk(text: colors.text, muted: colors.muted, lift: colors.lift, hair: colors.hair, accent: colors.accent,
                onAccent: colors.onAccent, danger: colors.danger, surface: colors.surface, minimal: app.style == .minimal)
    }
}

/// The system deletes its copy when the transfer ends, so the form keeps its own until it has been encoded.
private struct PickedFile: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { try copy($0) }
        FileRepresentation(importedContentType: .image) { try copy($0) }
    }
    private static func copy(_ file: ReceivedTransferredFile) throws -> PickedFile {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("friends-" + UUID().uuidString)
            .appendingPathExtension(file.file.pathExtension)
        try FileManager.default.copyItem(at: file.file, to: url)
        return PickedFile(url: url)
    }
}

/// One form inside its own page. Leaving the screen destroys it.
private struct FriendsForm: View {
    let session: SocialSession, route: String, view: FriendsView, colors: FriendsColors, profile: [String: String]?
    @Environment(\.openfyColors) private var app
    @State private var holder: Holder
    @State private var waited = false

    /// Creates the page with the first body, once per identity of the view.
    final class Holder {
        private var page: FriendsPage?
        @MainActor func page(_ session: SocialSession, _ route: String) -> FriendsPage {
            if let page { return page }
            let next = session.openPage(route)
            page = next
            return next
        }
    }

    private struct Look: Equatable { let palette: [String: String], style: String, light: Bool, profile: [String: String]?, height: Double, ready: Bool }
    private struct Turn: Equatable { let top: Bool, ready: Bool }

    init(_ session: SocialSession, route: String, view: FriendsView, colors: FriendsColors, profile: [String: String]? = nil) {
        self.session = session
        self.route = route
        self.view = view
        self.colors = colors
        self.profile = profile
        _holder = State(initialValue: Holder())
    }

    var body: some View {
        let page = holder.page(session, route)
        GeometryReader { area in
            FriendsWeb(page: page) { session.closePage(page) }
                .onChange(of: look(page, area.size.height), initial: true) { _, look in show(page, look) }
        }
        .overlay { if !page.ready { ProgressView().tint(colors.accent) } }
        .onChange(of: Turn(top: view.route == route, ready: page.ready), initial: true) { _, turn in
            // The page kept its draft under the side panel. Ask for what changed meanwhile.
            if !turn.top { waited = true }
            else if waited, turn.ready { waited = false; session.refreshPage(page) }
        }
        .accessibilityIdentifier("friends.form")
    }

    private func look(_ page: FriendsPage, _ height: CGFloat) -> Look {
        let tokens = ["bg": app.bg, "surface": app.surface, "raised": app.raised, "text": app.text, "text-muted": app.textMuted,
                      "accent": app.accent, "on-accent": app.onAccent]
        return Look(palette: tokens.compactMapValues(\.friendsHex), style: app.style.rawValue,
                    light: profile.map { $0["colorScheme"] == "light" } ?? colors.light, profile: profile, height: Double(height), ready: page.ready)
    }

    private func show(_ page: FriendsPage, _ look: Look) {
        guard look.ready else { return }
        var fields: Fields = ["target": route, "visit": page.visit, "height": look.height, "light": look.light,
                              "theme": look.style, "palette": look.palette]
        fields["profile"] = look.profile
        page.send("visibility", fields)
    }
}

private struct FriendsWeb: UIViewRepresentable {
    let page: FriendsPage
    let close: @MainActor () -> Void

    @MainActor final class Coordinator {
        let close: @MainActor () -> Void
        init(_ close: @escaping @MainActor () -> Void) { self.close = close }
    }
    func makeCoordinator() -> Coordinator { Coordinator(close) }
    func makeUIView(context: Context) -> UIView {
        if let web = page.web { return web }
        return UIView()
    }
    func updateUIView(_ view: UIView, context: Context) {}
    static func dismantleUIView(_ view: UIView, coordinator: Coordinator) {
        // Closing changes the session, which must not happen while SwiftUI updates its views.
        let close = coordinator.close
        DispatchQueue.main.async { MainActor.assumeIsolated { close() } }
    }
}
#endif
