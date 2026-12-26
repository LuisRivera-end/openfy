# Plataforma · Android nativo

> **Categoría:** Índice de plataforma · Android | **Plataformas:** Android | **Estado:** Vigente con el estudio de Escenas | **Código:** `android/`, `scripts/package-android.ps1`, `scripts/test-android.ps1`, `scripts/android-sync-host.ts`, `scripts/android-design-host.ts`

Aplicación nativa autónoma en Kotlin y Jetpack Compose (`app.openfy.android` en producción, `app.openfy.android.debug` en desarrollo). Ejecuta `youtubei.js` dentro del APK mediante QuickJS-KT sin requerir Node ni PC para buscar o reproducir, conserva su propia base Room y DataStore, importa exportaciones de Spotify, opcionalmente sincroniza favoritos/playlists de YouTube con Windows (SQLite v6) e incluye fondo de pantalla animado propio (`OpenfyWallpaperService`).

## Elementos principales en el código

| Elemento | Ubicación | Qué contiene |
|---|---|---|
| **[Estudio de Escenas](../../general/big-picture.md#integración-con-ios-y-android)** | `ui/SceneStudio.kt`, `playback/SceneSpectrum.kt` | Editor y fondos 2D/3D locales, letra y análisis del audio nativo |
| **Entrada y fondo animado** | `android/app/src/main/java/app/openfy/android/` | `MainActivity.kt`, `OpenfyApplication.kt`, `OpenfyWallpaperService.kt`, `WallpaperPolicy.kt`, `WallpaperScene.kt` |
| **Proveedor QuickJS-KT** | `android/.../provider/`, `android/provider-smoke/` | `YouTubeRuntime.kt`, `BoundedRead.kt` y prueba JVM independiente `:provider-smoke:run` |
| **Datos, descargas y sync** | `android/.../data/`, `downloads/`, `lyrics/`, `sync/`, `spotify/` | `LibraryDatabase.kt` (Room), `LibraryRepository.kt`, `Downloads.kt`, `LyricsRepository.kt`, `SyncClient.kt`, `SpotifyImportWorker.kt` |
| **Audio y reproducción** | `android/.../playback/` | `PlaybackService.kt` (Media3 `MediaSessionService`), `YouTubeDataSource.kt`, `AudioResource.kt`, `ListeningClock.kt` |
| **Interfaz y temas Compose** | `android/.../ui/` | Pantallas (`*Screen.kt`, `FullPlayer.kt`, `MiniPlayer.kt`, `MobileBigPicture.kt`), Motion UI (`MotionUi.kt`, `MotionModifiers.kt`, `MotionIcons.kt`), `Theme.kt`, `ThemesGenerated.kt`, `LilacGlass.kt`, `LilacMaterial.kt`, `MotionRepository.kt`, `AmbientArtwork.kt`, `AlbumTint.kt`, `ArtistTheme.kt` |
| **Actualizaciones GitHub** | `android/.../updates/` | `GitHubUpdates.kt`, `AndroidRelease.kt`, `ApkIdentity.kt` |
| **Herramientas y QA** | `scripts/package-android.ps1`, `scripts/test-android.ps1`, `scripts/android-design-host.ts`, `scripts/android-sync-host.ts` | Firma APK, pruebas instrumentadas (`DesignQaTest`, `WallpaperQaTest`) y hosts aislados |

## Documentos de Android

| Documento | Tipo | Alcance y contenido |
|---|---|---|
| [android-native.md](android-native.md) | Arquitectura y guía | Compilación, QuickJS-KT, Room/DataStore, UI/temas, Motion UI y gestos táctiles, importación Spotify, sincronización privada con Windows, firma APK y actualizaciones por GitHub |
| [android-emulators.md](android-emulators.md) | Guía operativa para agentes | Rutas de SDK (`D:\SDK`), los 3 AVD (`Openfy_API29`, `Medium_Phone_API_37.0`, `Pixel_7_Pro`), lanzamiento desacoplado, espera de arranque, `adb` y diagnóstico paso a paso |
| [android-lock-screen.md](android-lock-screen.md) | Investigación y prototipo | Limitaciones de Android en bloqueo y prototipo `OpenfyWallpaperService` sin Compose (`HardwareRenderer`, video Motion, energía y diagnóstico) |
| [android-validation.md](android-validation.md) | Validación fechada | Entregas APK, pruebas JVM/instrumentadas en API 29 y API 37, rediseño visual, fondo animado y pendientes físicos ARM64 |

## Documentos transversales, specs y auditorías relevantes para Android

- **Specs y planes específicos de Android:** [2026-11-17-android-ui-redesign-design.md](../../superpowers/specs/2026-11-17-android-ui-redesign-design.md), [2026-11-22-colorful-openfy-f5-lilac-material.md](../../superpowers/plans/2026-11-22-colorful-openfy-f5-lilac-material.md)
- **Diseño, movimiento y temas compartidos:** [motion-ui.md](../../general/motion-ui.md), [themes.md](../../general/themes.md), [guia-nuevos-temas.md](../../general/guia-nuevos-temas.md), [home-design.md](../../general/home-design.md#android), [big-picture.md](../../general/big-picture.md), [design.md](../../general/design.md)
- **Sistemas y auditoría:** [motion-art.md](../../system/motion-art.md) (`MotionRepository` local), [auditoria-memoria-rendimiento-2026-11-19.md](../../general/auditoria-memoria-rendimiento-2026-11-19.md#android-nativo)
