import SwiftUI

/// Unlinked component catalog displaying every Openfy UI building block and its states
/// for visual inspection and automated screenshot parity checks across all themes.
struct ComponentsGallery: View {
    @Environment(\.openfyColors) private var colors
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var playlistSearchText = ""
    @State private var albumSearchText = ""
    @State private var favoritesSearchText = ""
    @State private var isPlayingDemo = false
    @State private var selectedChip = "Todo"
    @State private var showSheetMenu = false
    @State private var isReloadingDemo = false

    init() {}

    private var demoAlbumTintSeed: String {
        Palette.presets.first(where: { $0.id == "blue" })?.seed ?? Palette.lilacSeed
    }

    private var tileColumns: [GridItem] {
        let count = dynamicTypeSize.isAccessibilitySize ? 1 : 2
        return Array(repeating: GridItem(.flexible(), spacing: 10), count: count)
    }

    private var sampleSheetHeader: OpenfySheetMenuHeader {
        OpenfySheetMenuHeader(
            title: "Brisa de Medianoche",
            subtitle: "Estudio Norte · Sesiones de invierno",
            artwork: .symbol("music.note")
        )
    }

    private var sampleSheetItems: [OpenfySheetMenuItem] {
        [
            OpenfySheetMenuItem(
                id: "favorite",
                title: "Quitar de favoritas",
                systemImage: "heart.fill",
                role: .accent
            ) {},
            OpenfySheetMenuItem(
                id: "play-next",
                title: "Reproducir a continuación",
                systemImage: "text.insert"
            ) {},
            OpenfySheetMenuItem(
                id: "queue",
                title: "Añadir a la cola",
                systemImage: "text.badge.plus"
            ) {},
            OpenfySheetMenuItem(
                id: "keep-offline",
                title: "Mantener descargada",
                subtitle: "Sincronización automática",
                systemImage: "arrow.down.circle",
                isChecked: true
            ) {},
            OpenfySheetMenuItem(
                id: "playlist",
                title: "Añadir a playlist",
                systemImage: "plus.rectangle.on.folder",
                hasSubmenu: true
            ) {},
            OpenfySheetMenuItem(
                id: "equalizer",
                title: "Ecualizador",
                systemImage: "slider.vertical.3",
                hasSubmenu: true
            ) {},
            OpenfySheetMenuItem(
                id: "remove-download",
                title: "Eliminar descarga",
                systemImage: "trash",
                role: .destructive
            ) {},
        ]
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: OpenfyLayout.sectionGap) {
                galleryTitleSection
                typographySection
                sectionHeadersSection
                tilesSection
                cardsSection
                buttonsSection
                downloadStatesSection
                collectionHeadersSection
                sheetMenuSection
            }
            .containerRelativeFrame(.horizontal, alignment: .leading)
            .padding(.top, 16)
            .padding(.bottom, 48)
        }
        .background(OpenfyScreenBackground())
        .openfySheetMenu(
            isPresented: $showSheetMenu,
            header: sampleSheetHeader,
            items: sampleSheetItems
        )
        .navigationTitle("Componentes")
        .background(NavigationTitleFont().frame(width: 0, height: 0))
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - Sections

    private var galleryTitleSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Galería de componentes")
                .openfyFont(.headlineMedium)
                .foregroundStyle(colors.text)
                .accessibilityAddTraits(.isHeader)

            Text("\(colors.style.displayName) · \(colors.isDark ? "Oscuro" : "Claro")")
                .openfyFont(.bodyMedium)
                .foregroundStyle(colors.secondaryForeground)
        }
        .padding(.horizontal, OpenfyLayout.gutter)
    }

    private var typographySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            OpenfySectionHeader("Tipografía")

            VStack(alignment: .leading, spacing: 8) {
                typographyRow(.headlineMedium, sample: "Título principal · 30/28")
                typographyRow(.titleLarge, sample: "Encabezado de sección · 22/20")
                typographyRow(.titleMedium, sample: "Título de hoja o tarjeta · 20/18")
                typographyRow(.titleSmall, sample: "Título de pista o mosaico · 15")
                typographyRow(.bodyLarge, sample: "Cuerpo principal legible · 16")
                typographyRow(.bodyMedium, sample: "Descripción secundaria · 14")
                typographyRow(.bodySmall, sample: "Metadatos y subtítulos · 12")
                typographyRow(.labelLarge, sample: "Etiqueta de botón · 14")
                typographyRow(.labelMedium, sample: "Chip o filtro · 13")
                typographyRow(.labelSmall, sample: "Indicador compacto · 11")
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .openfySurface(.surface, cornerRadius: colors.radii.card)
        }
        .padding(.horizontal, OpenfyLayout.gutter)
    }

    private func typographyRow(_ role: OpenfyTextRole, sample: String) -> some View {
        Text(sample)
            .openfyFont(role)
            .foregroundStyle(
                role == .bodySmall || role == .labelSmall
                    ? colors.secondaryForeground
                    : colors.text
            )
            .fixedSize(horizontal: false, vertical: true)
    }

    private var sectionHeadersSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            OpenfySectionHeader("Cabeceras de sección")

            VStack(alignment: .leading, spacing: 12) {
                OpenfySectionHeader("Escuchado recientemente")
                OpenfyDivider()
                OpenfySectionHeader("Lanzamientos recientes", action: .seeAll {})
                OpenfyDivider()
                OpenfySectionHeader(
                    "Sugerencias para ti",
                    action: .reload(isLoading: isReloadingDemo) {
                        isReloadingDemo.toggle()
                    }
                )
            }
            .padding(16)
            .openfySurface(.surface, cornerRadius: colors.radii.card)
        }
        .padding(.horizontal, OpenfyLayout.gutter)
    }

    private var tilesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            OpenfySectionHeader("Acceso rápido")

            LazyVGrid(columns: tileColumns, spacing: 10) {
                OpenfyTile(
                    artwork: .favorites,
                    title: "Tus favoritas",
                    subtitle: "24 canciones"
                ) {}

                OpenfyTile(
                    artwork: .symbol("waveform"),
                    title: "Más reproducidas",
                    subtitle: "Tu resumen"
                ) {}

                OpenfyTile(
                    artwork: .mosaic([]),
                    title: "Sesión nocturna de estudio",
                    subtitle: "Playlist"
                ) {}

                OpenfyTile(
                    artwork: .symbol("sparkles"),
                    title: "Descubrimiento",
                    subtitle: "Mix diario"
                ) {}
            }
        }
        .padding(.horizontal, OpenfyLayout.gutter)
    }

    private var cardsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            OpenfySectionHeader("Tarjetas", action: .seeAll {})
                .padding(.horizontal, OpenfyLayout.gutter)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: OpenfyLayout.itemGap) {
                    OpenfyCard(
                        artwork: .favorites,
                        title: "Tus favoritas",
                        subtitle: "Playlist · 24 canciones"
                    ) {}

                    OpenfyCard(
                        artwork: .symbol("music.note.list"),
                        title: "Horizonte Acústico (Edición Extendida)",
                        subtitle: "Estudio Norte"
                    ) {}

                    OpenfyCard(
                        artwork: .mosaic([]),
                        title: "Noches de lluvia",
                        subtitle: "Playlist · 14 canciones"
                    ) {}

                    OpenfyCard(
                        artwork: .symbol("person.wave.2"),
                        title: "Colectivo Sur",
                        subtitle: "Artista",
                        isCircular: true
                    ) {}
                }
                .padding(.horizontal, OpenfyLayout.gutter)
                .padding(.vertical, colors.style == .clay ? 8 : 2)
            }
        }
    }

    private var buttonsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            OpenfySectionHeader("Controles y píldoras")

            VStack(alignment: .leading, spacing: 16) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 56), spacing: 12)], spacing: 12) {
                    PlayCircleButton(isPlaying: isPlayingDemo) {
                        isPlayingDemo.toggle()
                    }
                    PlayCircleButton(isPlaying: true, size: 48, useClayPebble: true) {}
                    PlayCircleButton(isPlaying: false, size: 48) {}
                        .disabled(true)

                    IconCircleButton(
                        systemImage: "shuffle",
                        accessibilityLabel: "Aleatorio",
                        style: .normal
                    ) {}
                    IconCircleButton(
                        systemImage: "info",
                        accessibilityLabel: "Acerca del artista",
                        style: .glass
                    ) {}
                    IconCircleButton(
                        systemImage: "line.3.horizontal.decrease",
                        accessibilityLabel: "Filtros activos",
                        style: .normal,
                        isSelected: true,
                        badgeVisible: true
                    ) {}
                }

                HStack(spacing: 10) {
                    OpenfyPill("Aleatorio", systemImage: "shuffle", variant: .secondary) {}
                    OpenfyPill("Reproducir", systemImage: "play.fill", variant: .primary) {}
                    // Compact container demonstrating automatic icon-only fallback without wrapping.
                    OpenfyPill("Aleatorio", systemImage: "shuffle", variant: .glass) {}
                        .frame(maxWidth: 48)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(["Todo", "Canciones", "Artistas", "Álbumes"], id: \.self) { label in
                            OpenfyPill(
                                label,
                                variant: .filter(isSelected: selectedChip == label)
                            ) {
                                selectedChip = label
                            }
                        }
                    }
                }
            }
            .padding(16)
            .openfySurface(.surface, cornerRadius: colors.radii.card)
        }
        .padding(.horizontal, OpenfyLayout.gutter)
    }

    private var downloadStatesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            OpenfySectionHeader("Estados de descarga")

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 76), spacing: 12)], spacing: 12) {
                downloadStateSample(label: "Descargar", state: .idle)
                downloadStateSample(label: "En cola", state: .queued)
                downloadStateSample(label: "62 %", state: .downloading(progress: 0.62))
                downloadStateSample(label: "Lista", state: .downloaded)
                downloadStateSample(label: "Mantener", state: .keptDownloaded())
            }
            .frame(maxWidth: .infinity)
            .padding(16)
            .openfySurface(.surface, cornerRadius: colors.radii.card)
        }
        .padding(.horizontal, OpenfyLayout.gutter)
    }

    private func downloadStateSample(label: String, state: CollectionDownloadState) -> some View {
        VStack(spacing: 6) {
            CollectionDownloadButton(state: state, style: .normal) {}
            Text(label)
                .openfyFont(.labelSmall)
                .foregroundStyle(colors.secondaryForeground)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
    }

    private var collectionHeadersSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            OpenfySectionHeader("Cabeceras de colección")
                .padding(.horizontal, OpenfyLayout.gutter)

            // Standard playlist header following the active theme light/dark mode.
            CollectionHeader(
                artwork: .mosaic([]),
                title: "Noches de lluvia",
                meta: "Playlist · 14 canciones",
                appearance: .standard,
                isPlaying: isPlayingDemo,
                downloadState: .downloading(progress: 0.45),
                searchText: $playlistSearchText,
                hasActiveFilters: true,
                filteredCount: playlistSearchText.isEmpty ? nil : 3,
                onPlay: { isPlayingDemo.toggle() },
                onShuffle: {},
                onDownload: {},
                onMore: { showSheetMenu = true },
                onFilter: {}
            )
            .clipShape(RoundedRectangle(cornerRadius: colors.radii.card, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: colors.radii.card, style: .continuous)
                    .strokeBorder(colors.line, lineWidth: 0.75)
            )
            .padding(.horizontal, OpenfyLayout.gutter)

            // Tinted album header (always dark across all themes and light/dark modes).
            CollectionHeader(
                artwork: .symbol("opticaldisc"),
                title: "Eco Solar",
                meta: "Estudio Norte · 2026 · 12 canciones",
                description: "Grabación de estudio con sintetizadores analógicos y percusión acústica.",
                appearance: .tinted(tintHex: demoAlbumTintSeed),
                isPlaying: false,
                downloadState: .keptDownloaded(),
                searchText: $albumSearchText,
                onPlay: {},
                onShuffle: {},
                onDownload: {},
                onMore: { showSheetMenu = true },
                onFilter: {}
            )
            .clipShape(RoundedRectangle(cornerRadius: colors.radii.card, style: .continuous))
            .padding(.horizontal, OpenfyLayout.gutter)

            // Tinted Favorites header (always dark across all themes and light/dark modes).
            CollectionHeader(
                artwork: .favorites,
                title: "Tus favoritas",
                meta: "Playlist · 24 canciones",
                appearance: .tinted(),
                isPlaying: false,
                downloadState: .downloaded,
                searchText: $favoritesSearchText,
                onPlay: {},
                onShuffle: {},
                onDownload: {},
                onFilter: {}
            )
            .clipShape(RoundedRectangle(cornerRadius: colors.radii.card, style: .continuous))
            .padding(.horizontal, OpenfyLayout.gutter)
        }
    }

    private var sheetMenuSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            OpenfySectionHeader(
                "Hoja de menú",
                action: .custom(title: "Abrir hoja", systemImage: "rectangle.bottomhalf.inset.filled") {
                    showSheetMenu = true
                }
            )

            OpenfySheetMenu(
                header: sampleSheetHeader,
                items: sampleSheetItems,
                dismissesSheet: false,
                scrollable: false
            )
            .clipShape(RoundedRectangle(cornerRadius: colors.radii.shell, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: colors.radii.shell, style: .continuous)
                    .strokeBorder(colors.style == .classic ? colors.line : colors.cardBorder, lineWidth: 1)
            )
        }
        .padding(.horizontal, OpenfyLayout.gutter)
    }
}
