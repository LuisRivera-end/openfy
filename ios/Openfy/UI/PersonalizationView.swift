import SwiftUI
#if os(macOS)
import AppKit
import UniformTypeIdentifiers
#else
import UIKit
#endif

/// Live theme customization screen for selecting visual style, color palette, and appearance mode.
struct PersonalizationView: View {
    @EnvironmentObject private var mixSettings: MixSettings
    @EnvironmentObject private var themeStore: ThemeStore
    @Environment(\.openfyColors) private var colors
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale

    @State private var previewCache = PersonalizationPreviewCache()
    @State private var selectedSection = "Tema"
    @AppStorage("openfy.language") private var language = "system"
    @AppStorage("openfy.font") private var font = "openfy"
    @AppStorage("openfy.logo") private var logo = "auto"
    #if os(macOS)
    @AppStorage(AppearancePreferences.customLogoPathKey) private var customLogoPath = ""
    @State private var isLogoImporterPresented = false
    @State private var isImportingLogo = false
    @State private var logoImportError: String?
    @State private var logoImportTask: Task<Void, Never>?
    #endif

    private var hairline: CGFloat {
        1.0 / max(displayScale, 1.0)
    }

    private var styleGridColumns: [GridItem] {
        if dynamicTypeSize.isAccessibilitySize {
            return [GridItem(.flexible(), spacing: Theme.Spacing.sm)]
        }
        #if os(macOS)
        return [
            GridItem(.adaptive(minimum: 150, maximum: 220), spacing: Theme.Spacing.sm)
        ]
        #else
        return [
            GridItem(.flexible(), spacing: Theme.Spacing.sm),
            GridItem(.flexible(), spacing: Theme.Spacing.sm)
        ]
        #endif
    }

    private var swatchGridColumns: [GridItem] {
        [GridItem(.adaptive(minimum: Theme.Size.minTouchTarget, maximum: 52), spacing: 6)]
    }

    private var activeSelection: ColorSelection {
        themeStore.selection(for: themeStore.style)
    }

    private var isCustomSelected: Bool {
        if case .custom = activeSelection {
            return themeStore.style.supportsColor
        }
        return false
    }

    private var customColorBinding: Binding<Color> {
        Binding(
            get: {
                Color(openfyHex: activeSelection.seed, fallback: colors.accent)
            },
            set: { newColor in
                guard themeStore.style.supportsColor,
                      let hex = Self.hexString(from: newColor) else {
                    return
                }
                themeStore.select(custom: hex, for: themeStore.style, debouncePersist: true)
            }
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.lg) {
                Text("Elige el tema visual y el modo de color de Openfy.")
                    .appFont(.rowSubtitle)
                    .foregroundStyle(colors.secondaryForeground)

                chromePreviewSection

                FontAwareSegments(selection: $selectedSection, values: ["Tema", "Logotipo", "Fuente", "Idioma"]) { $0 }
                    .accessibilityLabel("Personalización")

                if selectedSection == "Tema" {
                    styleSection
                    colorSection
                    modeSection
                } else if selectedSection == "Logotipo" {
                    #if os(macOS)
                    macLogoSection
                    #else
                    preferenceChoices(selection: $logo, choices: [
                        ("auto", "Automático"), ("classic", "Clásico"), ("lilac", "Lila")
                    ])
                    #endif
                } else if selectedSection == "Fuente" {
                    preferenceChoices(selection: $font, choices: [
                        ("openfy", "Openfy"), ("system", "Sistema"),
                        ("condensed", "Condensada"), ("serif", "Serif"),
                        ("mono", "Monoespaciada"), ("typewriter", "Máquina de escribir"),
                        ("casual", "Casual"), ("script", "Manuscrita"),
                        ("smallcaps", "Versalitas")
                    ])
                } else {
                    preferenceChoices(selection: $language, choices: [
                        ("system", "Sistema"), ("es-MX", "Español"), ("en-US", "English")
                    ])
                }

                if selectedSection == "Tema" {
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    Text("settings.playbackAndAppearance.mixLayout")
                        .appFont(.sectionTitle)
                        .foregroundStyle(colors.text)
                        .accessibilityAddTraits(.isHeader)
                    Text("settings.playbackAndAppearance.mixLayoutDesc")
                        .appFont(.caption)
                        .foregroundStyle(colors.secondaryForeground)
                    Picker("settings.playbackAndAppearance.mixLayout", selection: Binding(
                        get: { mixSettings.layout }, set: { mixSettings.setLayout($0) }
                    )) {
                        Text("settings.playbackAndAppearance.mixLayoutPair").tag(MixScene.Arrangement.pair)
                        Text("settings.playbackAndAppearance.mixLayoutDiagonal").tag(MixScene.Arrangement.diagonal)
                        Text("settings.playbackAndAppearance.mixLayoutStacked").tag(MixScene.Arrangement.stacked)
                    }
                    #if os(macOS)
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    #else
                    .pickerStyle(.menu)
                    #endif
                    .frame(minHeight: Theme.Size.minTouchTarget)
                }

                Text("Colorful nació de una idea de Mía Rodriz")
                    .appFont(.caption)
                    .foregroundStyle(colors.textMuted)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, Theme.Spacing.xs)
                }
            }
            .padding(.horizontal, Theme.Spacing.md)
            .padding(.top, Theme.Spacing.xs)
            .padding(.bottom, Theme.Spacing.xl)
        }
        .contentMargins(.bottom, Theme.Spacing.xl, for: .scrollContent)
        .background(OpenfyScreenBackground())
        .navigationTitle("Personalización")
        .background(NavigationTitleFont().frame(width: 0, height: 0))
        .platformTitleMode(.large)
        .openfyNavigationBarBackground(colors: colors, reduceTransparency: reduceTransparency)
        .onDisappear {
            themeStore.flushPendingPersistence()
            #if os(macOS)
            logoImportTask?.cancel()
            logoImportTask = nil
            #endif
        }
        #if os(macOS)
        .onChange(of: logo) { _, _ in syncMacAppIcon() }
        .onChange(of: customLogoPath) { _, _ in syncMacAppIcon() }
        .onChange(of: themeStore.style) { _, _ in syncMacAppIcon() }
        .onChange(of: themeStore.mode) { _, newMode in
            newMode.applyToActiveWindows()
            syncMacAppIcon()
        }
        .onChange(of: colorScheme) { _, _ in syncMacAppIcon() }
        .fileImporter(
            isPresented: $isLogoImporterPresented,
            allowedContentTypes: [.image],
            allowsMultipleSelection: false
        ) { result in
            handleMacLogoImport(result)
        }
        #endif
    }

    private func preferenceChoices(
        selection: Binding<String>,
        choices: [(String, String)]
    ) -> some View {
        VStack(spacing: 0) {
            ForEach(choices, id: \.0) { value, title in
                Button {
                    selection.wrappedValue = value
                } label: {
                    HStack {
                        Text(LocalizedStringKey(title))
                            .appFont(.rowTitle)
                            .foregroundStyle(colors.text)
                        Spacer()
                        if selection.wrappedValue == value {
                            Image(systemName: "checkmark")
                                .foregroundStyle(colors.accentText)
                                .accessibilityHidden(true)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: Theme.Size.minTouchTarget, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection.wrappedValue == value ? [.isButton, .isSelected] : .isButton)
            }
        }
    }

    // MARK: - Live Chrome Preview

    private var chromePreviewSection: some View {
        ThemeChromePreview(
            colors: colors,
            reduceTransparency: reduceTransparency
        )
    }

    // MARK: - Style cards

    private var styleSection: some View {
        LazyVGrid(columns: styleGridColumns, spacing: Theme.Spacing.sm) {
            ForEach(ThemeStyle.allCases) { style in
                let isSelected = themeStore.style == style
                let selection = themeStore.selection(for: style)
                let preview = previewCache.resolve(
                    style: style,
                    mode: themeStore.mode,
                    colorScheme: colorScheme,
                    selection: selection
                )
                let colorTag: (Color, String)? = style.supportsColor
                    ? (preview.accent, colorChoiceLabel(selection, includeHex: false))
                    : nil

                ThemeStyleCard(
                    style: style,
                    preview: preview,
                    colorTag: colorTag,
                    isSelected: isSelected
                ) {
                    if reduceMotion {
                        themeStore.select(style: style)
                    } else {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            themeStore.select(style: style)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Color section

    private var colorSection: some View {
        let supportsColor = themeStore.style.supportsColor
        let previewStyle: ThemeStyle = supportsColor ? themeStore.style : .glass
        let headerDetail = supportsColor
            ? "\(themeStore.style.displayName): \(colorChoiceLabel(activeSelection, includeHex: true))"
            : "Clásico"
        let containerRadius: CGFloat = colors.style == .minimal ? 8 : colors.radii.card

        return VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.xs) {
                Text("Color")
                    .appFont(.sectionTitle)
                    .foregroundStyle(colors.text)
                    .accessibilityAddTraits(.isHeader)

                Spacer(minLength: Theme.Spacing.xs)

                Text(headerDetail)
                    .appFont(.caption.weight(.medium))
                    .foregroundStyle(colors.textMuted)
                    .multilineTextAlignment(.trailing)
            }

            if !supportsColor {
                Text("Clásico usa su paleta fija de zinc y verde. Elige Glass, Clay o Minimal para cambiar el color.")
                    .appFont(.caption)
                    .foregroundStyle(colors.textMuted)
            }

            LazyVGrid(columns: swatchGridColumns, spacing: 6) {
                ForEach(ThemesGenerated.palettePresets) { preset in
                    let resolvedPreset = previewCache.resolve(
                        style: previewStyle,
                        mode: themeStore.mode,
                        colorScheme: colorScheme,
                        selection: .preset(preset.id)
                    )
                    let isSelected: Bool = {
                        guard supportsColor else { return false }
                        if case .preset(let activeId) = activeSelection {
                            return activeId == preset.id
                        }
                        return false
                    }()

                    PresetSwatchButton(
                        accent: resolvedPreset.accent,
                        onAccent: resolvedPreset.onAccent,
                        label: preset.nameEs,
                        isSelected: isSelected,
                        isEnabled: supportsColor
                    ) {
                        themeStore.select(preset: preset.id, for: themeStore.style)
                    }
                }
            }
            .opacity(supportsColor ? 1 : 0.45)
            .disabled(!supportsColor)

            if supportsColor {
                OpenfyDivider()

                ColorPicker(selection: customColorBinding, supportsOpacity: false) {
                    HStack(spacing: Theme.Spacing.sm) {
                        CustomSwatchRing(
                            isSelected: isCustomSelected,
                            activeAccent: colors.accent,
                            activeOnAccent: colors.onAccent,
                            surfaceColor: colors.surface,
                            textColor: colors.text
                        )

                        VStack(alignment: .leading, spacing: 2) {
                            Text("Personalizado")
                                .appFont(.rowTitle)
                                .foregroundStyle(colors.text)

                            Text(isCustomSelected ? activeSelection.seed : "Elige cualquier color")
                                .appFont(.caption)
                                .foregroundStyle(colors.textMuted)
                        }
                    }
                    .frame(minHeight: Theme.Size.minTouchTarget)
                }
                .accessibilityLabel(
                    isCustomSelected
                        ? "Personalizado, \(activeSelection.seed), seleccionado"
                        : "Personalizado"
                )

                if isCustomSelected && colors.adjusted {
                    HStack(spacing: Theme.Spacing.xs) {
                        Image(systemName: "info.circle.fill")
                            .font(.subheadline)
                            .foregroundStyle(colors.accent)
                            .accessibilityHidden(true)

                        Text("Ajustamos el tono para que todo se lea bien")
                            .appFont(.caption)
                            .foregroundStyle(colors.text)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(Theme.Spacing.sm)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(
                            cornerRadius: colors.style == .minimal ? 4 : colors.radii.row,
                            style: .continuous
                        )
                        .fill(colors.raised)
                    )
                    .overlay(
                        RoundedRectangle(
                            cornerRadius: colors.style == .minimal ? 4 : colors.radii.row,
                            style: .continuous
                        )
                        .strokeBorder(colors.line, lineWidth: colors.style == .minimal ? hairline : 1)
                    )
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .padding(Theme.Spacing.md)
        .openfySurface(.surface, cornerRadius: containerRadius)
    }

    // MARK: - Mode section

    private var modeSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            Text("Modo")
                .appFont(.sectionTitle)
                .foregroundStyle(colors.text)
                .accessibilityAddTraits(.isHeader)

            Text("Elige entre claro, oscuro o seguir la configuración del sistema.")
                .appFont(.caption)
                .foregroundStyle(colors.textMuted)
                .padding(.bottom, Theme.Spacing.xxs)

            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: Theme.Spacing.xs) {
                    ForEach(ThemeMode.allCases) { mode in
                        modeSegmentButton(mode, fullWidth: true)
                    }
                }
            } else {
                modeSegmentedBar
            }
        }
    }

    @ViewBuilder
    private var modeSegmentedBar: some View {
        let isClay = colors.style == .clay
        let isMinimal = colors.style == .minimal
        let containerRadius: CGFloat = isMinimal ? 4 : colors.radii.control

        let row = HStack(spacing: 4) {
            ForEach(ThemeMode.allCases) { mode in
                modeSegmentButton(mode, fullWidth: false)
            }
        }
        .padding(4)

        if isClay {
            row.openfySurface(.well, cornerRadius: containerRadius)
        } else if isMinimal {
            row
                .background(RoundedRectangle(cornerRadius: containerRadius, style: .continuous).fill(colors.surface))
                .overlay(
                    RoundedRectangle(cornerRadius: containerRadius, style: .continuous)
                        .strokeBorder(colors.glassBorder, lineWidth: hairline)
                )
        } else {
            row.openfySurface(.surface, cornerRadius: containerRadius)
        }
    }

    @ViewBuilder
    private func modeSegmentButton(_ mode: ThemeMode, fullWidth: Bool) -> some View {
        let isSelected = themeStore.mode == mode
        let isClay = colors.style == .clay
        let isMinimal = colors.style == .minimal
        let segmentRadius: CGFloat = isMinimal ? 4 : colors.radii.control

        let labelColor: Color = {
            if !isSelected { return colors.textMuted }
            if isClay { return colors.accentText }
            if isMinimal { return colors.text }
            return colors.onAccent
        }()

        Button {
            if reduceMotion {
                themeStore.select(mode: mode)
            } else {
                withAnimation(.easeInOut(duration: 0.16)) {
                    themeStore.select(mode: mode)
                }
            }
        } label: {
            HStack(spacing: Theme.Spacing.xxs) {
                if isSelected && (isClay || fullWidth) {
                    Image(systemName: "checkmark")
                        .font(.caption.weight(.bold))
                        .accessibilityHidden(true)
                } else if isSelected && isMinimal {
                    Rectangle()
                        .fill(colors.text)
                        .frame(width: 5, height: 5)
                        .accessibilityHidden(true)
                }

                Text(LocalizedStringKey(mode.displayName))
                    .appFont(.rowSubtitle.weight(isSelected ? .semibold : .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .foregroundStyle(labelColor)
            .frame(maxWidth: .infinity, minHeight: Theme.Size.minTouchTarget)
            .padding(.horizontal, Theme.Spacing.xs)
            .background {
                if isSelected {
                    if isClay {
                        RoundedRectangle(cornerRadius: segmentRadius, style: .continuous)
                            .fill(colors.raised)
                    } else if isMinimal {
                        RoundedRectangle(cornerRadius: segmentRadius, style: .continuous)
                            .fill(colors.surface)
                    } else {
                        RoundedRectangle(cornerRadius: segmentRadius, style: .continuous)
                            .fill(colors.accent)
                    }
                } else if fullWidth {
                    RoundedRectangle(cornerRadius: segmentRadius, style: .continuous)
                        .fill(colors.surface)
                }
            }
            .overlay {
                if isSelected && isMinimal {
                    RoundedRectangle(cornerRadius: segmentRadius, style: .continuous)
                        .strokeBorder(colors.text, lineWidth: 1.5)
                } else if isSelected && isClay, let clay = colors.clay {
                    RoundedRectangle(cornerRadius: segmentRadius, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [clay.highlight, .clear, clay.shade],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1.25
                        )
                } else if fullWidth {
                    RoundedRectangle(cornerRadius: segmentRadius, style: .continuous)
                        .strokeBorder(colors.line, lineWidth: isMinimal ? hairline : 1)
                }
            }
            .shadow(
                color: isSelected && isClay ? (colors.clay?.dropContact ?? .clear) : .clear,
                radius: 2,
                x: 0,
                y: 1.5
            )
            .contentShape(RoundedRectangle(cornerRadius: segmentRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isSelected ? "Modo \(mode.displayName), seleccionado" : "Modo \(mode.displayName)")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    // MARK: - Helpers

    #if os(macOS)
    private var macLogoSection: some View {
        let cards: [(id: String, title: String, subtitle: String)] = [
            ("auto", "Automático", "Sigue el estilo y su color"),
            ("classic", "Clásico", "Verde original"),
            ("lilac", "Color", "Teñido con el color del estilo"),
            ("custom", "Personalizado", "Tu propia imagen"),
        ]
        let columns = [GridItem(.adaptive(minimum: 150, maximum: 220), spacing: Theme.Spacing.sm)]

        return VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            HStack(alignment: .center, spacing: Theme.Spacing.sm) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Logotipo de Openfy")
                        .appFont(.sectionTitle)
                        .foregroundStyle(colors.text)
                        .accessibilityAddTraits(.isHeader)
                    Text("En macOS, el icono alternativo se aplica mientras Openfy está abierto.")
                        .appFont(.caption)
                        .foregroundStyle(colors.secondaryForeground)
                }
                Spacer(minLength: Theme.Spacing.sm)
                Button {
                    logoImportError = nil
                    isLogoImporterPresented = true
                } label: {
                    HStack(spacing: 6) {
                        if isImportingLogo {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "photo.badge.plus").accessibilityHidden(true)
                        }
                        Text("Importar imagen")
                    }
                }
                .buttonStyle(.bordered)
                .disabled(isImportingLogo)
            }

            LazyVGrid(columns: columns, spacing: Theme.Spacing.sm) {
                ForEach(cards, id: \.id) { card in
                    macLogoVariantCard(id: card.id, title: card.title, subtitle: card.subtitle)
                }
            }

            if !customLogoPath.isEmpty {
                HStack(spacing: Theme.Spacing.sm) {
                    Text("Imagen personalizada guardada.")
                        .appFont(.caption)
                        .foregroundStyle(colors.secondaryForeground)
                    Spacer()
                    Button("Quitar imagen", role: .destructive) {
                        clearMacCustomLogo()
                    }
                    .buttonStyle(.link)
                    .appFont(.caption.weight(.semibold))
                }
            }

            if let logoImportError {
                Text(LocalizedStringKey(logoImportError))
                    .appFont(.caption)
                    .foregroundStyle(colors.danger)
            }
        }
        .padding(Theme.Spacing.md)
        .openfySurface(.surface, cornerRadius: colors.radii.card)
    }

    private func macLogoVariantCard(id: String, title: String, subtitle: String) -> some View {
        let isSelected = logo == id || (id == "lilac" && logo == "color")
        let shape = RoundedRectangle(cornerRadius: colors.radii.card, style: .continuous)
        return Button {
            if id == "custom", customLogoPath.isEmpty {
                logoImportError = nil
                isLogoImporterPresented = true
            } else {
                logo = id
            }
        } label: {
            HStack(spacing: Theme.Spacing.sm) {
                macLogoGlyph(for: id)
                    .frame(width: 32, height: 32)

                VStack(alignment: .leading, spacing: 2) {
                    Text(LocalizedStringKey(title))
                        .appFont(.rowTitle.weight(isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected && colors.style == .clay ? colors.accentText : colors.text)
                        .lineLimit(1)
                    Text(LocalizedStringKey(subtitle))
                        .appFont(.caption2)
                        .foregroundStyle(colors.secondaryForeground)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(colors.accent)
                        .accessibilityHidden(true)
                }
            }
            .padding(Theme.Spacing.sm)
            .frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
            .openfySurface(isSelected && colors.style == .clay ? .well : .raised, cornerRadius: colors.radii.card)
            .overlay {
                if isSelected && colors.style != .clay {
                    shape.strokeBorder(colors.style == .minimal ? colors.text : colors.accent, lineWidth: 1.5)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    @ViewBuilder
    private func macLogoGlyph(for id: String) -> some View {
        if id == "custom" {
            if !customLogoPath.isEmpty {
                ArtworkView(source: customLogoPath, resolution: .sized(32), isCircular: true)
                    .frame(width: 32, height: 32)
            } else {
                ZStack {
                    Circle()
                        .strokeBorder(colors.line, style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                    Image(systemName: "plus")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(colors.secondaryForeground)
                }
                .accessibilityHidden(true)
            }
        } else {
            let pair = AppearancePreferences.macLogoPalette(
                logo: id,
                colors: colors,
                themeStore: themeStore,
                colorScheme: colorScheme
            )
            MacLogoDiscGlyph(background: Color(nsColor: pair.bg), accent: Color(nsColor: pair.accent))
                .clipShape(Circle())
                .accessibilityHidden(true)
        }
    }

    private func handleMacLogoImport(_ result: Result<[URL], Error>) {
        switch result {
        case let .success(urls):
            guard let source = urls.first else { return }
            isImportingLogo = true
            logoImportError = nil
            logoImportTask?.cancel()
            logoImportTask = Task { @MainActor in
                defer {
                    isImportingLogo = false
                    logoImportTask = nil
                }
                do {
                    let savedPath = try await Task.detached(priority: .userInitiated) {
                        try AppearancePreferences.importCustomLogo(from: source)
                    }.value
                    guard !Task.isCancelled else { return }
                    customLogoPath = savedPath
                    logo = "custom"
                    syncMacAppIcon()
                } catch is CancellationError {
                } catch {
                    logoImportError = "No se pudo importar la imagen. Elige un archivo PNG o JPEG válido."
                }
            }
        case let .failure(error):
            if (error as NSError).code != NSUserCancelledError {
                logoImportError = "No se pudo abrir el archivo de imagen."
            }
        }
    }

    private func clearMacCustomLogo() {
        let oldPath = customLogoPath
        customLogoPath = ""
        if logo == "custom" {
            logo = "auto"
        }
        syncMacAppIcon()
        if !oldPath.isEmpty {
            Task.detached(priority: .utility) {
                try? FileManager.default.removeItem(atPath: oldPath)
            }
        }
    }

    private func syncMacAppIcon() {
        AppearancePreferences.applyMacAppIcon(
            logo: logo,
            customPath: customLogoPath,
            colors: colors,
            themeStore: themeStore,
            colorScheme: colorScheme
        )
    }
    #endif

    private func colorChoiceLabel(_ selection: ColorSelection, includeHex: Bool) -> String {
        switch selection {
        case .preset(let id):
            return ThemesGenerated.palettePresets.first(where: { $0.id == id })?.nameEs ?? "Lila"
        case .custom(let hex):
            return includeHex ? "Personalizado (\(hex))" : "Personalizado"
        }
    }

    private static func hexString(from color: Color) -> String? {
        #if os(macOS)
        guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        let (r, g, b) = (rgb.redComponent, rgb.greenComponent, rgb.blueComponent)
        #else
        let uiColor = UIColor(color)
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0

        if let srgb = CGColorSpace(name: CGColorSpace.sRGB),
           let converted = uiColor.cgColor.converted(to: srgb, intent: .defaultIntent, options: nil),
           let components = converted.components,
           components.count >= 3 {
            r = components[0]
            g = components[1]
            b = components[2]
        } else if !uiColor.getRed(&r, green: &g, blue: &b, alpha: &a) {
            return nil
        }

        #endif
        let ri = min(255, max(0, Int((r * 255.0).rounded())))
        let gi = min(255, max(0, Int((g * 255.0).rounded())))
        let bi = min(255, max(0, Int((b * 255.0).rounded())))
        return String(format: "#%02X%02X%02X", ri, gi, bi)
    }
}

// MARK: - Live Chrome Preview (Floating Tab Bar + Mini Player)

private struct ThemeChromePreview: View {
    let colors: OpenfyColors
    let reduceTransparency: Bool

    private var containerShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: colors.style == .minimal ? 8 : 16, style: .continuous)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            Text("Vista previa")
                .appFont(.caption.weight(.semibold))
                .foregroundStyle(colors.secondaryForeground)

            VStack(spacing: Theme.Spacing.xs) {
                miniPlayerMock
                tabBarMock
            }
            .padding(Theme.Spacing.sm)
            .background {
                ZStack {
                    containerShape.fill(colors.bg)
                    if colors.style == .glass && !reduceTransparency {
                        containerShape.fill(
                            RadialGradient(
                                colors: [colors.atmosphereGlow, .clear],
                                center: UnitPoint(x: 0.25, y: 0.1),
                                startRadius: 8,
                                endRadius: 180
                            )
                        )
                    }
                }
            }
            .clipShape(containerShape)
            .overlay(
                containerShape.strokeBorder(colors.line, lineWidth: 1)
            )
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Vista previa de la barra y el mini reproductor en \(colors.style.displayName)")
    }

    @ViewBuilder
    private var miniPlayerMock: some View {
        let isMinimal = colors.style == .minimal
        let inner = VStack(spacing: 0) {
            HStack(spacing: Theme.Spacing.xs) {
                RoundedRectangle(cornerRadius: isMinimal ? 4 : 6, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [colors.accent, colors.focus],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 30, height: 30)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Sonando ahora")
                        .appFont(.caption.weight(.semibold))
                        .foregroundStyle(colors.text)
                        .lineLimit(1)
                    Text("Openfy · \(colors.style.displayName)")
                        .appFont(.caption2)
                        .foregroundStyle(colors.secondaryForeground)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)

                Image(systemName: "play.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(colors.text)
                Image(systemName: "forward.fill")
                    .font(.caption2)
                    .foregroundStyle(colors.text)
            }
            .padding(.horizontal, Theme.Spacing.sm)
            .padding(.vertical, 6)

            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(colors.clay?.well ?? colors.line)
                    Capsule().fill(colors.accent).frame(width: proxy.size.width * 0.42)
                }
            }
            .frame(height: 2)
            .padding(.horizontal, colors.usesSystemGlass ? Theme.Spacing.md : 0)
            .padding(.bottom, colors.usesSystemGlass ? 2 : 0)
        }

        if colors.usesSystemGlass {
            inner.openfyGlass(Capsule(), interactive: false)
        } else {
            inner.openfySurface(.raised, cornerRadius: isMinimal ? 6 : colors.radii.player)
        }
    }

    @ViewBuilder
    private var tabBarMock: some View {
        if colors.usesSystemGlass {
            OpenfyGlassGroup(spacing: Theme.Spacing.xs) {
                HStack(spacing: Theme.Spacing.xs) {
                    HStack(spacing: 0) {
                        previewTabItem(icon: "house.fill", title: "Inicio", active: true)
                        previewTabItem(icon: "magnifyingglass", title: "Buscar", active: false)
                        previewTabItem(icon: "books.vertical", title: "Biblioteca", active: false)
                        previewTabItem(icon: "arrow.down.circle", title: "Descargas", active: false)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 6)
                    .openfyGlass(Capsule(), interactive: false)

                }
            }
        } else {
            HStack(spacing: 0) {
                previewTabItem(icon: "house.fill", title: "Inicio", active: true)
                previewTabItem(icon: "magnifyingglass", title: "Buscar", active: false)
                previewTabItem(icon: "books.vertical", title: "Biblioteca", active: false)
                previewTabItem(icon: "arrow.down.circle", title: "Descargas", active: false)
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 6)
            .openfySurface(.raised, cornerRadius: colors.style == .minimal ? 6 : colors.radii.card)
        }
    }

    private func previewTabItem(icon: String, title: String, active: Bool) -> some View {
        VStack(spacing: 2) {
            Image(systemName: icon)
                .font(.caption.weight(active ? .semibold : .regular))
            Text(LocalizedStringKey(title))
                .appFont(.init(size: 9, relativeTo: .caption2, emphasis: active ? .semibold : .regular))
                .lineLimit(1)
        }
        .foregroundStyle(active ? colors.accentText : colors.tabInactiveForeground)
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Style Card

private struct ThemeStyleCard: View {
    let style: ThemeStyle
    let preview: OpenfyColors
    let colorTag: (Color, String)?
    let isSelected: Bool
    let action: () -> Void

    @Environment(\.openfyColors) private var activeColors
    @Environment(\.displayScale) private var displayScale

    private var hairline: CGFloat {
        1.0 / max(displayScale, 1.0)
    }

    var body: some View {
        let isClayActive = activeColors.style == .clay
        let isMinimalActive = activeColors.style == .minimal
        let cardRadius: CGFloat = isMinimalActive ? 8 : activeColors.radii.card

        Button(action: action) {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                ThemeMiniPreview(
                    preview: preview,
                    isSelected: isSelected,
                    showSelectedBadge: !isClayActive
                )

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: Theme.Spacing.xxs) {
                        Text(LocalizedStringKey(style.displayName))
                            .appFont(.rowTitle.weight(.semibold))
                            .foregroundStyle(isClayActive && isSelected ? activeColors.accentText : activeColors.text)
                            .lineLimit(1)

                        Spacer(minLength: 0)

                        if isClayActive && isSelected {
                            Image(systemName: "checkmark")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(activeColors.accent)
                                .accessibilityHidden(true)
                        }
                    }

                    Text(LocalizedStringKey(style.description))
                        .appFont(.caption)
                        .foregroundStyle(activeColors.textMuted)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)

                    if let colorTag {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(colorTag.0)
                                .frame(width: 9, height: 9)
                                .overlay(
                                    Circle()
                                        .strokeBorder(
                                            activeColors.isDark
                                                ? Color.white.opacity(0.28)
                                                : Color.black.opacity(0.18),
                                            lineWidth: 0.75
                                        )
                                )
                            Text(colorTag.1)
                                .appFont(.caption2.weight(.medium))
                                .foregroundStyle(activeColors.textMuted)
                                .lineLimit(1)
                        }
                        .padding(.top, 2)
                    }
                }

                Spacer(minLength: 0)
            }
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .modifier(
                StyleCardSurfaceModifier(
                    isSelected: isSelected,
                    cardRadius: cardRadius,
                    hairline: hairline
                )
            )
            .contentShape(RoundedRectangle(cornerRadius: cardRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isSelected ? "Tema \(style.displayName), seleccionado" : "Tema \(style.displayName)")
        .accessibilityValue(style.description)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

private struct StyleCardSurfaceModifier: ViewModifier {
    let isSelected: Bool
    let cardRadius: CGFloat
    let hairline: CGFloat

    @Environment(\.openfyColors) private var activeColors

    @ViewBuilder
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
        switch activeColors.style {
        case .clay:
            content
                .openfySurface(isSelected ? .well : .surface, cornerRadius: cardRadius)
        case .minimal:
            content
                .background(shape.fill(activeColors.surface))
                .clipShape(shape)
                .overlay(
                    shape.strokeBorder(
                        isSelected ? activeColors.text : activeColors.glassBorder,
                        lineWidth: isSelected ? 1.5 : hairline
                    )
                )
        case .classic, .glass:
            content
                .openfySurface(.surface, cornerRadius: cardRadius)
                .overlay(
                    shape.strokeBorder(
                        isSelected ? activeColors.accent : .clear,
                        lineWidth: 2
                    )
                )
        }
    }
}

// MARK: - Mini Preview Thumbnail

private struct ThemeMiniPreview: View {
    let preview: OpenfyColors
    let isSelected: Bool
    let showSelectedBadge: Bool

    @Environment(\.openfyColors) private var activeColors
    @Environment(\.displayScale) private var displayScale

    private var hairline: CGFloat {
        1.0 / max(displayScale, 1.0)
    }

    var body: some View {
        if preview.style == .minimal {
            minimalThumbnail
        } else {
            standardThumbnail
        }
    }

    private var minimalThumbnail: some View {
        let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
        let rowWidths: [CGFloat] = [0.72, 0.56, 0.44]

        return ZStack(alignment: .topTrailing) {
            VStack(spacing: 0) {
                ForEach(0..<3, id: \.self) { index in
                    if index > 0 {
                        Rectangle()
                            .fill(preview.line)
                            .frame(height: hairline)
                    }
                    GeometryReader { proxy in
                        HStack(spacing: 6) {
                            if index == 0 {
                                Rectangle()
                                    .fill(preview.text)
                                    .frame(width: 2, height: proxy.size.height * 0.56)
                            }
                            Rectangle()
                                .fill(index == 0 ? preview.text : preview.textMuted)
                                .frame(width: proxy.size.width * rowWidths[index], height: 2)
                            Spacer(minLength: 0)
                        }
                        .frame(maxHeight: .infinity)
                        .padding(.horizontal, 8)
                    }
                }

                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        preview.glassBorder
                        preview.accent
                            .frame(width: proxy.size.width * 0.42)
                    }
                }
                .frame(height: 2)
            }
            .frame(height: 74)
            .background(shape.fill(preview.surface))
            .clipShape(shape)
            .overlay(
                shape.strokeBorder(preview.line, lineWidth: hairline)
            )

            if isSelected && showSelectedBadge {
                selectedBadge
                    .padding(4)
            }
        }
        .accessibilityHidden(true)
    }

    private var standardThumbnail: some View {
        let isGlass = preview.style == .glass
        let isClay = preview.style == .clay
        let shape = RoundedRectangle(cornerRadius: isClay ? preview.radii.art : 10, style: .continuous)
        let tileShape = RoundedRectangle(cornerRadius: isClay ? 7 : 5, style: .continuous)
        let outerBorder: Color = {
            if isClay, let clay = preview.clay {
                return preview.isDark ? clay.highlight : clay.boundary.opacity(0.55)
            }
            return preview.line
        }()
        let pillFill = isGlass ? preview.glass : preview.surface
        let pillBorder: Color = {
            if isGlass { return preview.glassBorder }
            if isClay, let clay = preview.clay { return clay.boundary }
            return preview.line
        }()

        return ZStack(alignment: .topTrailing) {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Group {
                        if isGlass {
                            tileShape
                                .fill(
                                    LinearGradient(
                                        colors: [preview.accent, preview.focus],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                        } else if isClay, let clay = preview.clay {
                            tileShape
                                .fill(preview.surface)
                                .overlay(tileShape.strokeBorder(clay.highlight, lineWidth: 1))
                                .shadow(color: clay.dropContact, radius: 2, x: 0, y: 1.5)
                        } else {
                            tileShape
                                .fill(preview.raised)
                                .overlay(tileShape.strokeBorder(preview.line, lineWidth: 0.75))
                        }
                    }
                    .frame(width: 20, height: 20)

                    VStack(alignment: .leading, spacing: 4) {
                        Capsule()
                            .fill(preview.text.opacity(0.74))
                            .frame(maxWidth: 68, maxHeight: 4)
                        Capsule()
                            .fill(preview.textMuted.opacity(0.65))
                            .frame(maxWidth: 46, maxHeight: 3)
                    }

                    Spacer(minLength: 0)
                }

                Spacer(minLength: 0)

                HStack(spacing: 6) {
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(isClay ? (preview.clay?.well ?? preview.line) : preview.textMuted.opacity(0.32))
                            Capsule()
                                .fill(preview.accent)
                                .frame(width: proxy.size.width * 0.45)
                        }
                    }
                    .frame(height: 3)

                    Circle()
                        .fill(preview.accent)
                        .frame(width: 10, height: 10)
                }
                .padding(.horizontal, 7)
                .frame(height: 20)
                .background(Capsule().fill(pillFill))
                .overlay(Capsule().strokeBorder(pillBorder, lineWidth: 1))
                .shadow(
                    color: isClay ? (preview.clay?.dropContact ?? .clear) : .clear,
                    radius: 2,
                    x: 0,
                    y: 1.5
                )
            }
            .padding(8)
            .frame(height: 74)
            .background {
                ZStack {
                    shape.fill(preview.bg)
                    if isGlass {
                        shape.fill(
                            LinearGradient(
                                colors: [
                                    preview.accent.opacity(0.28),
                                    preview.bg.opacity(0.25),
                                    preview.raised.opacity(0.85)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    }
                }
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(outerBorder, lineWidth: 1))

            if isSelected && showSelectedBadge {
                selectedBadge
                    .padding(6)
            }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var selectedBadge: some View {
        let isActiveMinimal = activeColors.style == .minimal
        let badgeBg = isActiveMinimal ? activeColors.text : activeColors.accent
        let badgeInk = isActiveMinimal ? activeColors.surface : activeColors.onAccent

        Image(systemName: "checkmark")
            .font(.caption2.weight(.bold))
            .foregroundStyle(badgeInk)
            .frame(width: 20, height: 20)
            .background {
                if isActiveMinimal {
                    RoundedRectangle(cornerRadius: 4, style: .continuous).fill(badgeBg)
                } else {
                    Circle().fill(badgeBg)
                }
            }
    }
}

// MARK: - Color Swatches

private struct PresetSwatchButton: View {
    let accent: Color
    let onAccent: Color
    let label: String
    let isSelected: Bool
    let isEnabled: Bool
    let action: () -> Void

    @Environment(\.openfyColors) private var colors

    var body: some View {
        let subtleEdge = colors.isDark ? Color.white.opacity(0.22) : Color.black.opacity(0.16)

        Button(action: action) {
            ZStack {
                if isSelected {
                    Circle()
                        .strokeBorder(colors.text, lineWidth: 2)
                        .frame(width: 38, height: 38)

                    Circle()
                        .fill(accent)
                        .frame(width: 30, height: 30)
                        .overlay(Circle().strokeBorder(subtleEdge, lineWidth: 1))

                    Image(systemName: "checkmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(onAccent)
                        .accessibilityHidden(true)
                } else {
                    Circle()
                        .fill(accent)
                        .frame(width: 32, height: 32)
                        .overlay(Circle().strokeBorder(subtleEdge, lineWidth: 1))
                }
            }
            .frame(width: Theme.Size.minTouchTarget, height: Theme.Size.minTouchTarget)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .accessibilityLabel(isSelected ? "\(label), seleccionado" : label)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

private struct CustomSwatchRing: View {
    let isSelected: Bool
    let activeAccent: Color
    let activeOnAccent: Color
    let surfaceColor: Color
    let textColor: Color

    private static let sweepColors: [Color] = [
        Color(openfyHex: "#E68A8C"),
        Color(openfyHex: "#E6BE78"),
        Color(openfyHex: "#A2C98A"),
        Color(openfyHex: "#7CC6C4"),
        Color(openfyHex: "#8DB4E6"),
        Color(openfyHex: "#9EA3EE"),
        Color(openfyHex: "#B5A6D6"),
        Color(openfyHex: "#E6A6C8"),
        Color(openfyHex: "#E68A8C")
    ]

    var body: some View {
        ZStack {
            if isSelected {
                Circle()
                    .strokeBorder(textColor, lineWidth: 2)
                    .frame(width: 36, height: 36)
            }

            Circle()
                .strokeBorder(
                    AngularGradient(gradient: Gradient(colors: Self.sweepColors), center: .center),
                    lineWidth: 3
                )
                .frame(width: isSelected ? 28 : 30, height: isSelected ? 28 : 30)

            Circle()
                .fill(isSelected ? activeAccent : surfaceColor)
                .frame(width: 20, height: 20)

            Image(systemName: isSelected ? "checkmark" : "plus")
                .font(.caption2.weight(.bold))
                .foregroundStyle(isSelected ? activeOnAccent : textColor)
        }
        .frame(width: 36, height: 36)
        .accessibilityHidden(true)
    }
}

// MARK: - Preview Palette Cache

@MainActor
private final class PersonalizationPreviewCache {
    private struct Key: Hashable {
        let style: ThemeStyle
        let isDark: Bool
        let seed: String
    }

    private var entries: [Key: OpenfyColors] = [:]
    private static let maxEntries = 128

    func resolve(
        style: ThemeStyle,
        mode: ThemeMode,
        colorScheme: ColorScheme,
        selection: ColorSelection
    ) -> OpenfyColors {
        let isDark = mode.isDark(for: colorScheme)
        let effectiveSeed = style.supportsColor ? selection.seed : Palette.lilacSeed
        let key = Key(style: style, isDark: isDark, seed: effectiveSeed)
        if let cached = entries[key] {
            return cached
        }
        if entries.count >= Self.maxEntries {
            entries.removeAll(keepingCapacity: true)
        }
        let resolved = OpenfyColors.resolve(
            style: style,
            mode: mode,
            colorScheme: colorScheme,
            selection: selection
        )
        entries[key] = resolved
        return resolved
    }
}

#if os(macOS)
private struct MacLogoDiscGlyph: View {
    let background: Color
    let accent: Color

    var body: some View {
        Canvas { context, canvasSize in
            let s = min(canvasSize.width, canvasSize.height) / 512.0
            let center = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
            context.fill(Path(ellipseIn: CGRect(origin: .zero, size: canvasSize)), with: .color(background))
            let outerR = 155.0 * s
            context.fill(
                Path(ellipseIn: CGRect(x: center.x - outerR, y: center.y - outerR, width: outerR * 2, height: outerR * 2)),
                with: .color(accent)
            )
            let grooveR = 91.0 * s
            context.stroke(
                Path(ellipseIn: CGRect(x: center.x - grooveR, y: center.y - grooveR, width: grooveR * 2, height: grooveR * 2)),
                with: .color(background),
                style: StrokeStyle(lineWidth: 18.0 * s)
            )
            let holeR = 29.0 * s
            context.fill(
                Path(ellipseIn: CGRect(x: center.x - holeR, y: center.y - holeR, width: holeR * 2, height: holeR * 2)),
                with: .color(background)
            )
            var stem = Path()
            let stemX = center.x + (304.0 - 256.0) * s
            let stemTop = center.y + (161.0 - 256.0) * s
            stem.move(to: CGPoint(x: stemX, y: stemTop))
            stem.addLine(to: CGPoint(x: stemX, y: stemTop + 111.0 * s))
            context.stroke(stem, with: .color(accent), style: StrokeStyle(lineWidth: 33.0 * s, lineCap: .round))
        }
    }
}
#endif
