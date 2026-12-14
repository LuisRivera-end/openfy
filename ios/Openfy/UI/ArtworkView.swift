import SwiftUI

/// Remote square or circular artwork with surface placeholder and one-time ytimg fallback.
struct ArtworkView: View {
    enum Resolution: Equatable {
        /// Request a rendition sized for `points * displayScale` pixels.
        case sized(CGFloat)
        /// Request the largest available rendition via `ArtworkUrls.large`.
        case large
    }

    let source: String?
    let resolution: Resolution
    let cornerRadius: CGFloat
    let isCircular: Bool

    @Environment(\.displayScale) private var displayScale
    @State private var attemptedPrimary: String?
    @State private var fallbackURLString: String?

    init(
        source: String?,
        resolution: Resolution,
        cornerRadius: CGFloat = Theme.Radius.sm,
        isCircular: Bool = false
    ) {
        self.source = source
        self.resolution = resolution
        self.cornerRadius = cornerRadius
        self.isCircular = isCircular
    }

    private var primaryURLString: String? {
        guard let source, !source.isEmpty else { return nil }
        switch resolution {
        case let .sized(points):
            let pixels = max(1, Int((points * displayScale).rounded()))
            return ArtworkUrls.sized(source, px: pixels)
        case .large:
            return ArtworkUrls.large(source)
        }
    }

    private var activeURLString: String? {
        if let primary = primaryURLString, attemptedPrimary == primary, let fallback = fallbackURLString {
            return fallback
        }
        return primaryURLString
    }

    var body: some View {
        let content = Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                artworkContent
            }
            .clipped()

        Group {
            if isCircular {
                content
                    .clipShape(Circle())
                    .overlay(
                        Circle()
                            .strokeBorder(Theme.Colors.border, lineWidth: 0.5)
                    )
            } else {
                content
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(Theme.Colors.border, lineWidth: 0.5)
                    )
            }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var artworkContent: some View {
        if let urlString = activeURLString, let url = URL(string: urlString) {
            AsyncImage(url: url) { phase in
                switch phase {
                case .empty:
                    placeholder
                case let .success(image):
                    image
                        .resizable()
                        .scaledToFill()
                case .failure:
                    if let primary = primaryURLString,
                       attemptedPrimary != primary,
                       let next = ArtworkUrls.fallback(primary),
                       next != primary {
                        placeholder
                            .task(id: primary) {
                                attemptedPrimary = primary
                                fallbackURLString = next
                            }
                    } else {
                        placeholder
                    }
                @unknown default:
                    placeholder
                }
            }
            .id(urlString)
        } else {
            placeholder
        }
    }

    private var placeholder: some View {
        ZStack {
            Theme.Colors.surface
            Image(systemName: "music.note")
                .font(placeholderIconFont)
                .foregroundStyle(Theme.Colors.textSecondary)
        }
    }

    private var placeholderIconFont: Font {
        switch resolution {
        case .sized:
            return .body
        case .large:
            return .largeTitle
        }
    }
}
