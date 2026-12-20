import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Wrapping Flow Layout (Prevents Horizontal Page Overflow)

/// Left-aligned wrapping flow layout used for album artist links so long or multiple
/// artist names wrap cleanly across lines and never widen the parent container.
struct WrappingFlowLayout: Layout {
    let horizontalSpacing: CGFloat
    let verticalSpacing: CGFloat

    init(horizontalSpacing: CGFloat = 4, verticalSpacing: CGFloat = 4) {
        self.horizontalSpacing = horizontalSpacing
        self.verticalSpacing = verticalSpacing
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        let rows = computeRows(maxWidth: maxWidth, subviews: subviews)
        let totalHeight = rows.reduce(CGFloat(0)) { partial, row in
            partial + row.height
        } + CGFloat(max(0, rows.count - 1)) * verticalSpacing

        let measuredWidth: CGFloat
        if maxWidth.isFinite {
            measuredWidth = maxWidth
        } else {
            measuredWidth = rows.map(\.width).max() ?? 0
        }
        return CGSize(width: measuredWidth, height: totalHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = computeRows(maxWidth: bounds.width, subviews: subviews)
        var currentY = bounds.minY

        for row in rows {
            var currentX = bounds.minX
            for item in row.items {
                let subview = subviews[item.index]
                let itemProposal = ProposedViewSize(
                    width: min(item.size.width, bounds.width),
                    height: item.size.height
                )
                let yOffset = currentY + (row.height - item.size.height) / 2
                subview.place(at: CGPoint(x: currentX, y: yOffset), anchor: .topLeading, proposal: itemProposal)
                currentX += item.size.width + horizontalSpacing
            }
            currentY += row.height + verticalSpacing
        }
    }

    private struct RowItem {
        let index: Int
        let size: CGSize
    }

    private struct Row {
        var items: [RowItem] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func computeRows(maxWidth: CGFloat, subviews: Subviews) -> [Row] {
        let effectiveMax = maxWidth.isFinite ? max(1, maxWidth) : CGFloat.greatestFiniteMagnitude
        var rows: [Row] = []
        var current = Row()

        for index in subviews.indices {
            let constrainedProposal = ProposedViewSize(
                width: effectiveMax.isFinite ? effectiveMax : nil,
                height: nil
            )
            let rawSize = subviews[index].sizeThatFits(constrainedProposal)
            let itemSize = CGSize(
                width: min(rawSize.width, effectiveMax),
                height: rawSize.height
            )

            let spacing = current.items.isEmpty ? 0 : horizontalSpacing
            if !current.items.isEmpty && current.width + spacing + itemSize.width > effectiveMax {
                rows.append(current)
                current = Row()
            }

            let nextSpacing = current.items.isEmpty ? 0 : horizontalSpacing
            current.items.append(RowItem(index: index, size: itemSize))
            current.width += nextSpacing + itemSize.width
            current.height = max(current.height, itemSize.height)
        }

        if !current.items.isEmpty {
            rows.append(current)
        }
        return rows
    }
}

// MARK: - Reserved-Geometry Loading Skeleton

/// Loading skeleton matching the loaded geometry of Artist and Album pages
/// so content never jumps or flashes a different palette during load.
struct DetailLoadingSkeleton: View {
    enum Kind {
        case artist
        case album
    }

    let kind: Kind

    @Environment(\.openfyColors) private var colors

    var body: some View {
        VStack(alignment: .leading, spacing: OpenfyLayout.sectionGap) {
            if kind == .artist {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Último lanzamiento")
                        .openfyFont(.titleLarge)
                        .foregroundStyle(colors.text)
                        .padding(.horizontal, OpenfyLayout.gutter)
                        .redacted(reason: .placeholder)

                    HStack(spacing: 12) {
                        RoundedRectangle(cornerRadius: colors.radii.art, style: .continuous)
                            .fill(colors.raised)
                            .frame(width: 72, height: 72)

                        VStack(alignment: .leading, spacing: 6) {
                            Text("2026")
                                .openfyFont(.bodySmall)
                                .foregroundStyle(colors.textMuted)
                            Text("Título del lanzamiento reciente")
                                .openfyFont(.titleSmall)
                                .foregroundStyle(colors.text)
                            Text("Álbum")
                                .openfyFont(.bodySmall)
                                .foregroundStyle(colors.textMuted)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(12)
                    .openfySurface(.surface, cornerRadius: colors.radii.card)
                    .padding(.horizontal, OpenfyLayout.gutter)
                    .redacted(reason: .placeholder)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                if kind == .artist {
                    Text("Canciones populares")
                        .openfyFont(.titleLarge)
                        .foregroundStyle(colors.text)
                        .padding(.horizontal, OpenfyLayout.gutter)
                        .redacted(reason: .placeholder)
                }

                VStack(spacing: 0) {
                    ForEach(0..<6, id: \.self) { index in
                        HStack(spacing: Theme.Spacing.sm) {
                            if kind == .artist {
                                RoundedRectangle(cornerRadius: colors.radii.art, style: .continuous)
                                    .fill(colors.raised)
                                    .frame(width: Theme.Size.rowArtwork, height: Theme.Size.rowArtwork)
                            } else {
                                Text("\(index + 1)")
                                    .openfyFont(.bodyMedium, monospacedDigits: true)
                                    .foregroundStyle(colors.textMuted)
                                    .frame(width: 28, alignment: .center)
                            }

                            VStack(alignment: .leading, spacing: 6) {
                                Text("Título de canción de ejemplo")
                                    .openfyFont(.bodyLarge)
                                    .foregroundStyle(colors.text)
                                Text("Artista · Álbum")
                                    .openfyFont(.bodyMedium)
                                    .foregroundStyle(colors.textMuted)
                            }

                            Spacer(minLength: 8)

                            Text("3:45")
                                .openfyFont(.bodySmall, monospacedDigits: true)
                                .foregroundStyle(colors.textMuted)
                        }
                        .padding(.horizontal, OpenfyLayout.gutter)
                        .padding(.vertical, Theme.Spacing.xs)
                        .frame(minHeight: Theme.Size.minTouchTarget + Theme.Spacing.sm)
                        .redacted(reason: .placeholder)

                        if index < 5 {
                            OpenfyDivider(
                                leadingInset: OpenfyLayout.gutter
                                    + (kind == .artist ? Theme.Size.rowArtwork : 28)
                                    + Theme.Spacing.sm
                            )
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Cargando contenido")
    }
}

// MARK: - Error & Empty Filter States

/// Shared error block with an explicit retry button for detail pages.
struct DetailErrorState: View {
    let message: String
    let onRetry: () -> Void

    @Environment(\.openfyColors) private var colors

    var body: some View {
        VStack(spacing: OpenfyLayout.itemGap) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.largeTitle)
                .foregroundStyle(colors.danger)
                .accessibilityHidden(true)

            Text(message)
                .openfyFont(.bodyMedium)
                .foregroundStyle(colors.text)
                .multilineTextAlignment(.center)

            OpenfyPill("Reintentar", systemImage: "arrow.clockwise", variant: .primary, action: onRetry)
        }
        .padding(Theme.Spacing.xl)
        .frame(maxWidth: .infinity)
    }
}

/// Shared empty-matches block shown when in-collection search or filters yield zero tracks.
struct DetailEmptyMatchesState: View {
    let onClearFilters: () -> Void

    @Environment(\.openfyColors) private var colors

    var body: some View {
        VStack(spacing: Theme.Spacing.sm) {
            Image(systemName: "magnifyingglass")
                .font(.title)
                .foregroundStyle(colors.secondaryForeground)
                .accessibilityHidden(true)

            Text("Sin coincidencias")
                .openfyFont(.titleMedium)
                .foregroundStyle(colors.text)
                .multilineTextAlignment(.center)

            Text("Prueba con otro término o ajusta el filtro.")
                .openfyFont(.bodyMedium)
                .foregroundStyle(colors.secondaryForeground)
                .multilineTextAlignment(.center)

            OpenfyPill("Limpiar filtros", variant: .secondary, action: onClearFilters)
                .padding(.top, 4)
        }
        .padding(Theme.Spacing.xl)
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Biography / Album Description Sheet

/// Bottom sheet displaying artist biography or album editorial notes with themed tinted chrome.
struct DetailDescriptionSheet: View {
    let heading: String
    let subjectTitle: String
    let artwork: String?
    let isCircularArtwork: Bool
    let text: String
    let attribution: String?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openfyColors) private var colors

    private var sheetBackground: Color {
        switch colors.style {
        case .glass:
            return colors.glassSolid
        case .classic, .clay, .minimal:
            return colors.surface
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: OpenfyLayout.itemGap) {
                    if let artwork {
                        ArtworkView(
                            source: artwork,
                            resolution: .sized(128),
                            cornerRadius: isCircularArtwork ? 0 : colors.radii.card,
                            isCircular: isCircularArtwork
                        )
                        .frame(width: 128, height: 128)
                        .padding(.top, Theme.Spacing.xs)
                    }

                    Text(subjectTitle)
                        .openfyFont(.titleLarge)
                        .foregroundStyle(colors.text)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .accessibilityAddTraits(.isHeader)

                    VStack(alignment: .leading, spacing: 8) {
                        Text(heading)
                            .openfyFont(.titleMedium)
                            .foregroundStyle(colors.text)
                            .accessibilityAddTraits(.isHeader)

                        Text(text)
                            .openfyFont(.bodyLarge)
                            .foregroundStyle(colors.secondaryForeground)
                            .lineSpacing(4)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .multilineTextAlignment(.leading)

                        if let attribution, !attribution.isEmpty {
                            Text(attribution)
                                .openfyFont(.bodySmall)
                                .foregroundStyle(colors.secondaryForeground)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.top, 6)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, OpenfyLayout.gutter)
                .padding(.bottom, Theme.Spacing.xl)
            }
            .background(sheetBackground.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Cerrar") {
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(colors.radii.shell)
        .presentationBackground(sheetBackground)
    }
}

// MARK: - Navigation Bar Chrome

struct DetailOptionsToolbar: ToolbarContent {
    let label: String
    let identifier: String
    let tint: Color
    let isLoading: Bool
    @Binding var isPresented: Bool

    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                isPresented = true
            } label: {
                Image(systemName: "ellipsis")
                    .frame(minWidth: Theme.Size.minTouchTarget, minHeight: Theme.Size.minTouchTarget)
                    .contentShape(Rectangle())
            }
            .tint(tint)
            .disabled(isLoading)
            .accessibilityLabel(label)
            .accessibilityIdentifier(identifier)
        }
    }
}

/// Unified navigation bar modifier for tinted detail pages (always dark) and standard collections
/// (preventing blurred artwork bleed behind the navigation bar).
struct DetailNavigationBarChrome: ViewModifier {
    let colors: OpenfyColors
    let isTransparentHero: Bool
    let isAlwaysDark: Bool
    let reduceTransparency: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        // Keep the scroll view alive when a hero moves behind the navigation bar.
        content
            .toolbarBackground(isTransparentHero ? Color.clear : colors.bg, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(isAlwaysDark || colors.isDark ? .dark : .light, for: .navigationBar)
    }
}

// MARK: - Share Presenter Helper

/// Presents the native iOS share sheet for remote YouTube Music links triggered from `OpenfySheetMenu`.
@MainActor
enum DetailSharePresenter {
    static func present(url: URL) {
#if canImport(UIKit)
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let activeScene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        guard let root = activeScene?.windows.first(where: \.isKeyWindow)?.rootViewController
            ?? activeScene?.windows.first?.rootViewController else {
            return
        }
        var top = root
        while let presented = top.presentedViewController {
            top = presented
        }
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        if let popover = controller.popoverPresentationController {
            popover.sourceView = top.view
            popover.sourceRect = CGRect(
                x: top.view.bounds.midX,
                y: top.view.bounds.midY,
                width: 1,
                height: 1
            )
            popover.permittedArrowDirections = []
        }
        // Delay slightly so a dismissing SwiftUI sheet finishes before presenting the activity sheet.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            var target = root
            while let presented = target.presentedViewController {
                target = presented
            }
            target.present(controller, animated: true)
        }
#endif
    }
}

// MARK: - Collection Song Row Wrapper (Preserves SongRowView Signature)

/// Wraps `SongRowView(..., swipeActions: .none)` inside `CollectionSwipeRow` so collection
/// screens get non-clipping Openfy swipe actions without altering `SongRowView`'s signature.
struct CollectionSongRow: View {
    let target: SongActionTarget
    let isCurrent: Bool
    let isPlaying: Bool
    let leading: SongRowView.Leading
    let playlistContext: PlaylistActionContext?
    let swipeEnabled: Bool
    let onRemoveFromPlaylist: (() -> Void)?
    let onSelect: () -> Void
    let onError: (String) -> Void

    @EnvironmentObject private var library: LibraryRepository
    @EnvironmentObject private var playback: PlaybackController

    private var isFavorite: Bool {
        library.favoriteIds.contains(target.songId)
    }

    private var playableTrack: Track? {
        switch target {
        case let .youtube(song):
            return Track(song: song)
        case let .record(record):
            return record.track
        }
    }

    private var trailingAction: CollectionSwipeTrailingAction {
        if let onRemoveFromPlaylist {
            return .removeFromPlaylist(onRemove: onRemoveFromPlaylist)
        }
        return .favorite(isFavorite: isFavorite, onToggle: toggleFavorite)
    }

    var body: some View {
        CollectionSwipeRow(
            isEnabled: swipeEnabled,
            canEnqueue: playableTrack != nil,
            onEnqueue: enqueueTrack,
            trailingAction: trailingAction
        ) {
            rowView
        }
    }

    @ViewBuilder
    private var rowView: some View {
        switch target {
        case let .youtube(song):
            SongRowView(
                song: song,
                isCurrent: isCurrent,
                isPlaying: isPlaying,
                leading: leading,
                playlistContext: playlistContext,
                swipeActions: .none,
                onSelect: onSelect
            )
        case let .record(record):
            SongRowView(
                record: record,
                isCurrent: isCurrent,
                isPlaying: isPlaying,
                leading: leading,
                playlistContext: playlistContext,
                swipeActions: .none,
                onSelect: onSelect
            )
        }
    }

    private func enqueueTrack() {
        guard let track = playableTrack else { return }
        playback.addToQueue([track])
    }

    private func toggleFavorite() {
        do {
            switch target {
            case let .youtube(song):
                try library.toggleFavorite(song)
            case let .record(record):
                try library.toggleFavorite(id: record.id)
            }
        } catch {
            onError(libraryErrorMessage(error))
        }
    }
}
