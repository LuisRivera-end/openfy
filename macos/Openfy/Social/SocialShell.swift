import SwiftUI

/// Amigos inside the main window. The page of the section stays mounted underneath and comes back as it was.
struct SocialPageLayer: View {
    let model: SocialModel
    let surfaceStore: ShellDetailSurfaceStore
    @State private var wash = 0.0
    @State private var surfaceId = UUID()
    @Environment(\.openfyShellBottomInset) private var bottomInset
    @Environment(\.openfyColors) private var base

    private var palette: SocialPalette? { model.profileTheme.flatMap { SocialPalette.make($0, base: base) } }

    private var cover: ShellDetailSurfaceStore.Cover {
        guard model.showsPage else { return .none }
        guard model.view?.profile != nil, let palette else { return .plain }
        return .tinted(MacDetailSurface(id: surfaceId, kind: .profile, colors: palette.colors, bottomColor: palette.bottom,
                                        sidebarBleedColor: palette.top, toolbarOverlay: true, toolbarWashOpacity: wash))
    }

    var body: some View {
        ZStack {
            if model.showsPage {
                page
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background { background.ignoresSafeArea() }
                    .environment(\.openfyColors, palette?.colors ?? base)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("social.page")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(model.showsPage)
        .onChange(of: cover, initial: true) { _, next in surfaceStore.cover = next }
        .onChange(of: model.view?.profile?.id) { wash = 0 }
        .onDisappear { surfaceStore.cover = .none }
    }

    @ViewBuilder private var background: some View {
        if let palette { palette.wash } else { Color.clear }
    }

    @ViewBuilder private var page: some View {
        if model.phase == .failed {
            SocialFailure(retry: { model.retry() }, close: { model.close() })
        } else if let view = model.view {
            if let route = view.page, view.drawsForm(route) {
                ScrollView(.vertical) {
                    SocialNativeForm(model: model, view: view, route: route)
                        .padding(24).padding(.bottom, bottomInset).frame(maxWidth: 640).frame(maxWidth: .infinity)
                }
            } else if let person = view.profile, view.showsProfile {
                SocialProfilePage(model: model, view: view, person: person) { value in
                    if abs(value - wash) > 0.04 || value == 0 && wash != 0 { wash = value }
                }
                .id(person.id)
            } else if view.lost {
                VStack(alignment: .leading, spacing: 12) { SocialNotices(model: model, view: view) }.frame(maxWidth: 460).padding(24)
            } else {
                waiting
            }
        } else {
            waiting
        }
    }

    private var waiting: some View {
        ProgressView().controlSize(.small).accessibilityLabel(Text("Abriendo Amigos…"))
    }
}

/// The right panel, over the page and above the floating player, like the queue on a narrow window.
struct SocialPanelLayer: View {
    let model: SocialModel
    let surfaceStore: ShellDetailSurfaceStore
    let navigation: MacNavigation
    let isNarrow: Bool
    let reduceMotion: Bool
    @Environment(\.openfyColors) private var base

    var body: some View {
        let colors = base
        let flat = colors.style == .minimal
        let inset = flat ? 0 : ShellMetrics.sidePanelInset(isNarrow: isNarrow)
        ZStack(alignment: .trailing) {
            if model.showsPanel {
                if model.showsPage {
                    // A click outside gives the page back.
                    Color.black.opacity(0.001).contentShape(Rectangle())
                        .onTapGesture { model.dismissPanel() }
                        .accessibilityHidden(true)
                }
                SocialPanel(model: model)
                    .frame(width: CGFloat(SocialWire.drawerWidth))
                    .padding(.top, inset + (surfaceStore.isToolbarOverlay(navigation: navigation) ? ShellMetrics.toolbarHeight : 0))
                    .padding(.trailing, inset)
                    .padding(.bottom, flat ? 0 : ShellMetrics.sidePanelBottomClearance(isNarrow: isNarrow))
                    .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
        .allowsHitTesting(model.showsPanel)
        .animation(.easeOut(duration: reduceMotion ? ShellMetrics.reducedFadeDuration : ShellMetrics.sidePanelDuration), value: model.showsPanel)
        .onChange(of: model.showsPanel) { _, shown in if shown { navigation.closePanel() } }
        .onChange(of: navigation.panel) { _, panel in if panel != nil, model.showsPanel { model.dismissPanel() } }
    }
}

/// The sheet to share a playlist, over the whole window.
struct SocialSheetLayer: View {
    let model: SocialModel
    let reduceMotion: Bool
    @Environment(\.openfyColors) private var base

    /// The sheet is as tall as what it shows, up to the height of the window.
    @State private var content: CGFloat = 240

    var body: some View {
        GeometryReader { space in
            let limit = min(max(space.size.height - 48, 240), 740)
            ZStack {
                if model.showsSheet, let view = model.view {
                    let palette = model.profileTheme.flatMap { SocialPalette.make($0, base: base) }
                    let colors = palette?.colors ?? base
                    let radius: CGFloat = colors.style == .minimal ? 4 : colors.style == .clay ? ShellMetrics.clayShellRadius : 20
                    Color(openfyHex: "#090B1280").ignoresSafeArea()
                        .onTapGesture { model.command("back") }
                        .accessibilityHidden(true)
                    ScrollView(.vertical) {
                        SocialNativeForm(model: model, view: view, route: "share").padding(24)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { content = $0 }
                    }
                        .scrollBounceBehavior(.basedOnSize)
                        .frame(width: min(620, space.size.width - 48), height: min(max(content, 240), limit))
                        .background(colors.surface)
                        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                        .shadow(color: .black.opacity(0.35), radius: 32, y: 14)
                        .environment(\.openfyColors, colors)
                        .accessibilityAddTraits(.isModal)
                        .accessibilityIdentifier("social.sheet")
                }
            }
            .frame(width: space.size.width, height: space.size.height)
        }
        .allowsHitTesting(model.showsSheet)
        .animation(.easeOut(duration: ShellMetrics.reducedFadeDuration), value: model.showsSheet)
    }
}

/// Takes the page of the section out of sight without taking it down.
struct SocialCovered: ViewModifier {
    let model: SocialModel

    func body(content: Content) -> some View {
        let covered = model.showsPage
        content
            .opacity(covered ? 0 : 1)
            .allowsHitTesting(!covered)
            // Each layer hides itself: `accessibilityHidden(false)` here would show VoiceOver the pages under the top one.
            .environment(\.macPagesCovered, covered)
            .transformEnvironment(\.scenePhase) { if covered { $0 = .inactive } }
    }
}

/// Tells the session when the window is visible and which colours it uses.
struct SocialWindowDriver: View {
    let model: SocialModel
    @Environment(\.openfyColors) private var colors
    @Environment(\.windowVisibility) private var visibility

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onChange(of: ObjectIdentifier(colors), initial: true) { model.updateAppearance(colors) }
            .onChange(of: visibility?.isVisible ?? true, initial: true) { _, visible in model.setForeground(visible) }
            .onDisappear { model.setForeground(false) }
    }
}
