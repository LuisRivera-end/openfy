import SwiftUI
import UIKit

/// Remote or local square/circular artwork with surface placeholder and one-time ytimg fallback.
struct ArtworkView: View {
    enum Resolution: Equatable {
        /// Request a rendition sized for `points * displayScale` pixels.
        case sized(CGFloat)
        /// Request the largest available rendition via `ArtworkUrls.large`.
        case large
    }

    private static let filesRoot: URL? = try? LibraryDatabase.filesRoot()

    let source: String?
    let resolution: Resolution
    let cornerRadius: CGFloat?
    let isCircular: Bool

    @Environment(\.openfyColors) private var colors
    @Environment(\.displayScale) private var displayScale
    @State private var attemptedPrimary: String?
    @State private var fallbackURLString: String?
    @State private var localImage: UIImage?

    init(
        source: String?,
        resolution: Resolution,
        cornerRadius: CGFloat? = nil,
        isCircular: Bool = false
    ) {
        self.source = source
        self.resolution = resolution
        self.cornerRadius = cornerRadius
        self.isCircular = isCircular
    }

    private var effectiveCornerRadius: CGFloat {
        cornerRadius ?? colors.radii.art
    }

    private var borderWidth: CGFloat {
        colors.style == .minimal ? 1.0 / max(displayScale, 1.0) : 0.5
    }

    private var isRemoteSource: Bool {
        guard let source, !source.isEmpty else { return false }
        return source.hasPrefix("https://") || source.hasPrefix("http://")
    }

    private var primaryURLString: String? {
        guard isRemoteSource, let source else { return nil }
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

    private var localFileURL: URL? {
        guard let source, !source.isEmpty, !isRemoteSource else { return nil }
        if source.hasPrefix("file://"), let url = URL(string: source) {
            return url
        }
        if source.hasPrefix("/") {
            return URL(fileURLWithPath: source)
        }
        return Self.filesRoot?.appendingPathComponent(source)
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
                            .strokeBorder(colors.line, lineWidth: borderWidth)
                    )
            } else {
                content
                    .clipShape(RoundedRectangle(cornerRadius: effectiveCornerRadius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: effectiveCornerRadius, style: .continuous)
                            .strokeBorder(colors.line, lineWidth: borderWidth)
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
        } else if let fileURL = localFileURL {
            Group {
                if let localImage {
                    Image(uiImage: localImage)
                        .resizable()
                        .scaledToFill()
                } else {
                    placeholder
                }
            }
            .task(id: fileURL) {
                let data: Data? = await Task.detached(priority: .utility) {
                    try? Data(contentsOf: fileURL)
                }.value
                localImage = data.flatMap(UIImage.init(data:))
            }
        } else {
            placeholder
        }
    }

    private var placeholder: some View {
        ZStack {
            colors.artworkFallback
            Image(systemName: "music.note")
                .font(placeholderIconFont)
                .foregroundStyle(colors.textMuted)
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
