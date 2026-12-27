# Plataforma · iOS nativo

> **Categoría:** Índice de plataforma · iOS | **Plataformas:** iOS | **Estado:** Vigente con el estudio de Escenas | **Código:** `ios/`, `scripts/build-ios-provider.mjs`, `ios/scripts/source-entry.mjs`, `site/scripts/build-altstore-source.mjs`, `.github/workflows/ios.yml`

Aplicación nativa independiente para iPhone en Swift y SwiftUI (`app.openfy.ios`, iOS 17+). Reutiliza el mismo paquete JavaScript del proveedor de YouTube Music que Android (`android/provider-js`) ejecutado en `JavaScriptCore` con un sandbox QuickJS-ng v0.18.0 vendorizado para `__decipher`, sin requerir PC ni servidor Node. Incluye biblioteca local SQLite con GRDB, favoritas y listas, descargas sin conexión en M4A sin límite, importación de archivos locales (`mp3`, `m4a`, `aac`, `flac`), telemetría de escucha, letras sincronizadas palabra a palabra, los cuatro temas Colorful (Clásico, Glass, Clay y Minimal), pantalla de Inicio, vinculación con Openfy en Windows por red local, importación desde Spotify (`ZIPFoundation`) y Mixup (fundido, AutoMix también en streaming con análisis en memoria y aleatorio inteligente). Se distribuye mediante una Source de AltStore compatible con AltStore Classic, SideStore y LiveContainer.

## Elementos principales en el código

| Elemento | Ubicación | Qué contiene |
|---|---|---|
| **[Estudio de Escenas](../../general/big-picture.md#integración-con-ios-y-android)** | `UI/BigPicture/SceneStudio.swift`, `Playback/SceneSpectrum.swift` | Editor y fondos 2D/3D locales, letra y análisis del audio nativo |
| **Proyecto y entrada** | `ios/project.yml`, `ios/Openfy/App/` | Especificación XcodeGen (GRDB y ZIPFoundation por SPM; el `.xcodeproj` no se versiona) y `OpenfyApp.swift` |
| **Proveedor JS y sandbox** | `ios/Openfy/Provider/`, `ios/Native/`, `ios/third-party/quickjs-ng/` | `ProviderRuntime.swift` (`JavaScriptCore`), `ProviderHTTP.swift`, `DecipherSandbox.swift`, `Catalog.swift`, puente C `OpenfyQuickJS.c` y QuickJS-ng v0.18.0 (MIT) |
| **Empaquetado del proveedor** | `scripts/build-ios-provider.mjs` | Empaqueta `android/provider-js` (sin modificarlo) en `ios/build/provider/` |
| **Biblioteca, descargas e importación** | `ios/Openfy/Library/`, `ios/Openfy/Downloads/` | `LibraryDatabase.swift` (GRDB, migraciones `v1-library`…`v4-mix`), `LibraryRepository.swift`, `CollectionRules.swift`, `ListeningClock.swift`, `SQLiteLyricsCache.swift` y `DownloadManager.swift` |
| **Letras** | `ios/Openfy/Lyrics/` | `LyricsRepository.swift`, `EmbeddedLyrics.swift`, `LrclibClient.swift`, `LrcParser.swift`, `Lyricsfile.swift`, `LyricsMatching.swift`, `LyricsActive.swift` |
| **Temas e Inicio** | `ios/Openfy/Theme/`, `ios/Openfy/Home/`, `scripts/generate-themes.mjs` | `ThemesGenerated.swift`, `ThemeStore.swift`, `ThemeTokens.swift`, `ThemeSurfaces.swift`, `Palette.swift`, `ClayTint.swift`, `HomeModel.swift`, `HomeView.swift`, `Discovery.swift`, `RecentContexts.swift` |
| **Audio, reproducción y Mixup** | `ios/Openfy/Playback/`, `ios/Openfy/Mix/` | `YouTubeResourceLoader.swift` (`openfy-yt://<videoId>`), `PlaybackController.swift`, `AudioSessionCoordinator.swift`, `NowPlaying.swift`, `MixEngine.swift`, `MixSettings.swift`, `MixStore.swift`, `MixAnalysis.swift`, `StreamMixAnalyzer.swift` (análisis en memoria sin disco), `FragmentedAAC.swift` |
| **Sincronización LAN y Spotify** | `ios/Openfy/Sync/`, `ios/Openfy/Spotify/` | `SyncCoordinator.swift`, `SyncClient.swift`, `LanDiscovery.swift` (Bonjour `_openfy._tcp`), `PairingPayload.swift`, `SpkiPin.swift`, `PinnedSession.swift`, `SQLiteSyncStore.swift`, `SpotifyExport.swift`, `SpotifyImporter.swift`, `SpotifyImportStore.swift` |
| **Búsqueda, portadas e interfaz** | `ios/Openfy/Search/`, `ios/Openfy/Shared/`, `ios/Openfy/UI/` | `SearchModel.swift`, `ArtworkUrls.swift`, `RootView.swift` (Inicio, Buscar, Biblioteca, Descargas, Ajustes), `PlayerView.swift`, `LyricsView.swift`, `LibraryView.swift`, `DownloadsView.swift`, `SettingsView.swift`, `PersonalizationView.swift`, `TransitionsSettingsView.swift`, `SyncSettingsView.swift`, `PairingView.swift`, `QRScannerView.swift`, `SpotifyImportView.swift` |
| **Distribución AltStore y CI** | `.github/workflows/ios.yml`, `ios/scripts/source-entry.mjs`, `site/scripts/build-altstore-source.mjs` | Compilación y pruebas en simulador macOS, empaquetado de `.ipa` sin certificado (firma ad-hoc), validación, `openfy-ios-source-entry.json` y generación de `source.json` en GitHub Pages |
| **Pruebas** | `ios/OpenfyTests/`, `tests/unit/altstore-source.test.ts`, `tests/unit/ios-provider-bundle.test.ts` | Pruebas unitarias XCTest (contratos de portadas, escucha, letras, paleta, Clay, sincronización LAN y Mixup; biblioteca, descargas, proveedor, sincronización y Spotify) y pruebas Vitest en Windows |

## Documentos de iOS

| Documento | Tipo | Alcance y contenido |
|---|---|---|
| [video-startup.md](video-startup.md) | Reproducción | Inicio de vídeos musicales, recuperación ante cortes y medición de sincronización |
| [ios-native.md](ios-native.md) | Arquitectura y guía | Arquitectura Swift/SwiftUI, `JavaScriptCore` + QuickJS-ng, SQLite con GRDB, descargas, letras, temas, Inicio, sincronización LAN, Spotify, Mixup (en memoria para streaming), CI en macOS, publicación de `.ipa` y Source de AltStore, instalación y limitaciones |
| [iphone-appium.md](iphone-appium.md) | Automatización por USB | Probar la app nativa en iPhone real desde Windows con Appium y WebDriverAgent, verificar la compilación y diagnosticar la conexión |
| [ios-validation.md](ios-validation.md) | Validación física | Protocolo de pruebas pendientes en iPhone físico: Source/SideStore/LiveContainer, reproducción prolongada, descargas sin red, letras, temas, vinculación LAN real con PC, permisos de red local y cámara, importación desde Spotify y Mixup en segundo plano y con pantalla bloqueada |

## Documentos transversales relevantes para iOS

- [CarPlay Audio y Android Auto](../car-audio.md) incluye los requisitos de firma de Apple y la comprobación de la escena de CarPlay.
- **PWA en iPhone (referencia de experiencia móvil anterior):** [web-pwa/README.md](../web-pwa/README.md), [web-pwa/iphone-validation.md](../web-pwa/iphone-validation.md)
- **Proveedor YouTube Music y contrato de portadas:** [system/youtube-validation.md](../../system/youtube-validation.md), `tests/fixtures/artwork-contract.json`
- **Letras, sincronización LAN y Mixup:** [system/lyrics-validation.md](../../system/lyrics-validation.md), [system/lan-sync.md](../../system/lan-sync.md), [system/mixup-automix.md](../../system/mixup-automix.md)
- **Sistema de temas (Colorful Openfy):** [general/themes.md](../../general/themes.md)
- **Sitio público y GitHub Pages (`source.json`):** [site/site.md](../site/site.md)
- **Novedades y lanzamientos:** [general/release-notes.md](../../general/release-notes.md)
