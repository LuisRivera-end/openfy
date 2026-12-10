# Plataforma · iOS nativo

> **Categoría:** Índice de plataforma · iOS | **Código:** `ios/`, `scripts/build-ios-provider.mjs`, `ios/scripts/source-entry.mjs`, `site/scripts/build-altstore-source.mjs`, `.github/workflows/ios.yml`

Aplicación nativa independiente para iPhone en Swift y SwiftUI (`app.openfy.ios`, iOS 17+). Reutiliza el mismo paquete JavaScript del proveedor de YouTube Music que Android (`android/provider-js`) ejecutado en `JavaScriptCore` con un sandbox QuickJS-ng v0.18.0 vendorizado para `__decipher`, sin requerir PC ni servidor Node. Reproduce audio en streaming mediante `AVAssetResourceLoaderDelegate` sin escribir audio en disco, con controles en pantalla de bloqueo, Centro de control, audífonos y gestión de llamadas. Se distribuye mediante una Source de AltStore compatible con AltStore Classic, SideStore y LiveContainer.

## Elementos principales en el código

| Elemento | Ubicación | Qué contiene |
|---|---|---|
| **Proyecto y entrada** | `ios/project.yml`, `ios/Openfy/App/` | Especificación XcodeGen (el `.xcodeproj` no se versiona) y `OpenfyApp.swift` |
| **Proveedor JS y sandbox** | `ios/Openfy/Provider/`, `ios/Native/`, `ios/third-party/quickjs-ng/` | `ProviderRuntime.swift` (`JavaScriptCore`), `ProviderHTTP.swift`, `DecipherSandbox.swift`, puente C `OpenfyQuickJS.c` y QuickJS-ng v0.18.0 (MIT) |
| **Empaquetado del proveedor** | `scripts/build-ios-provider.mjs` | Empaqueta `android/provider-js` (sin modificarlo) en `ios/build/provider/` |
| **Audio y reproducción** | `ios/Openfy/Playback/` | `YouTubeResourceLoader.swift` (`openfy-yt://<videoId>`), `PlaybackController.swift`, `AudioSessionCoordinator.swift`, `NowPlaying.swift` |
| **Búsqueda, modelos e interfaz** | `ios/Openfy/Search/`, `ios/Openfy/Shared/`, `ios/Openfy/UI/` | `SearchModel.swift`, `ArtworkUrls.swift`, `RootView.swift`, `SearchView.swift`, `DetailView.swift`, `MiniPlayerView.swift`, `PlayerView.swift`, `SongRowView.swift`, `ArtworkView.swift`, `Theme.swift` |
| **Distribución AltStore y CI** | `.github/workflows/ios.yml`, `ios/scripts/source-entry.mjs`, `site/scripts/build-altstore-source.mjs` | Compilación y pruebas en simulador macOS, empaquetado de `.ipa` sin certificado (firma ad-hoc), validación, `openfy-ios-source-entry.json` y generación de `source.json` en GitHub Pages |
| **Pruebas** | `ios/OpenfyTests/`, `tests/unit/altstore-source.test.ts`, `tests/unit/ios-provider-bundle.test.ts` | Pruebas unitarias XCTest (contrato de portadas, reglas del proveedor, runtime y lector de recursos) y pruebas Vitest en Windows |

## Documentos de iOS

| Documento | Tipo | Alcance y contenido |
|---|---|---|
| [ios-native.md](ios-native.md) | Arquitectura y guía | Arquitectura Swift/SwiftUI, `JavaScriptCore` + QuickJS-ng, audio por `AVAssetResourceLoaderDelegate`, CI en macOS, publicación de `.ipa` y Source de AltStore, instalación paso a paso, limitaciones y fases futuras |
| [ios-validation.md](ios-validation.md) | Validación física | Protocolo de pruebas pendientes en iPhone físico: Source y descarga, SideStore, LiveContainer, reproducción de 10 minutos con pantalla bloqueada, controles, llamadas y Bluetooth |

## Documentos transversales relevantes para iOS

- **PWA en iPhone (referencia de experiencia móvil anterior):** [web-pwa/README.md](../web-pwa/README.md), [web-pwa/iphone-validation.md](../web-pwa/iphone-validation.md)
- **Proveedor YouTube Music y contrato de portadas:** [system/youtube-validation.md](../../system/youtube-validation.md), `tests/fixtures/artwork-contract.json`
- **Sitio público y GitHub Pages (`source.json`):** [site/site.md](../site/site.md)
- **Novedades y lanzamientos:** [general/release-notes.md](../../general/release-notes.md)
