#if os(iOS)
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Native Friends, forms included. Twin of FriendsPanel.kt.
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
                            FriendsNativeForm(session: session, view: view, route: view.page, colors: app)
                        }
                    }
                    .id(view.page + "/" + session.under)
                    .allowsHitTesting(!covered).accessibilityHidden(covered)
                }
                if view.route == "share" { FriendsShare(session: session, view: view, colors: lower) }
                if view.drawer {
                    if layered {
                        Color.clear.contentShape(Rectangle()).onTapGesture { session.dismiss() }.accessibilityHidden(true)
                    }
                    FriendsDrawer(session: session, view: view, colors: layered && view.profilePage ? lower.drawer : app,
                                  theme: layered && view.profilePage ? theme : nil)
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
    let session: SocialSession, view: FriendsView, colors: FriendsColors, theme: [String: String]?
    @Environment(\.openfyColors) private var style
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var entered = false

    var body: some View {
        VStack(spacing: 0) {
            if view.native {
                FriendsHeader(social: session, view: view, colors: colors)
                FriendsNativeForm(session: session, view: view, route: view.route, colors: colors).id(view.route)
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

/// The library over the profile, to choose what to share.
private struct FriendsShare: View {
    let session: SocialSession, view: FriendsView, colors: FriendsColors

    var body: some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24, style: .continuous)
        ZStack(alignment: .bottom) {
            Color.black.opacity(0.6).ignoresSafeArea().onTapGesture { session.back() }.accessibilityHidden(true)
            FriendsNativeForm(session: session, view: view, route: "share", colors: colors)
                .frame(maxWidth: 640, maxHeight: .infinity).clipShape(shape)
                .background { shape.fill(colors.surface).ignoresSafeArea(edges: .bottom) }
                .padding(.top, 28)
                .accessibilityAddTraits(.isModal)
                .accessibilityIdentifier("friends.share")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
#endif
