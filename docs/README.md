# Documentación de Openfy

> **Propósito:** Índice categorizado para que agentes y desarrolladores encuentren rápidamente la documentación vigente por **plataforma**, por **sistema general** o por **elementos generales** transversales. | **Plataformas:** Web/PWA, Windows, Android, iOS | **Estado:** Vigente para 1.0.0 pre-release con Amigos

## Estructura de carpetas

| Carpeta | Qué contiene | Índice |
|---|---|---|
| `docs/platforms/` | Documentación específica por cliente o plataforma (`windows`, `android`, `ios`, `web-pwa`, `linux`, `site`) | [platforms/README.md](platforms/README.md) |
| `docs/system/` | Sistema general: servidor Node/Nitro, SQLite v14, arranque, diagnósticos, streaming YouTube, descargas, letras, motion art, Mixup/AutoMix y telemetría | [system/README.md](system/README.md) |
| `docs/general/` | Elementos generales transversales: dirección visual, temas, pantallas comunes, iconos, novedades, auditorías e historial | [general/README.md](general/README.md) |
| `docs/superpowers/` | Especificaciones de diseño (`specs/`) y planes de implementación (`plans/`) fechados | [superpowers/README.md](superpowers/README.md) |

---

## Enrutamiento rápido para agentes

| Si necesitas investigar o cambiar… | Empieza por | Código / rutas principales |
|---|---|---|
| Canales estable y beta, actualización desde 0.9.0 | [system/release-channels.md](system/release-channels.md) | `tests/fixtures/update-channel-contract.json` |
| Errores de peticiones, portadas, puente nativo↔Node o arranque | [system/session-diagnostics.md](system/session-diagnostics.md) | `server/plugins/diagnostics.ts`, `desktop/Openfy.Core/SessionLog.cs` |
| Reportes de error, sugerencias y qué registros incluyen | [system/contact-reports.md](system/contact-reports.md) | `shared/utils/contact-report.ts`, `app/components/ContactForm.vue` |
| Ciclo de apertura, timeouts y reintentos | [system/startup.md](system/startup.md) | `shared/utils/startup.ts`, `app/stores/startup.ts`, `desktop/Openfy.Core/StartupCoordinator.cs` |
| App nativa de Windows (WinUI 3, WASAPI, Direct3D, pipe) | [platforms/windows/windows-native.md](platforms/windows/windows-native.md) | `desktop/Openfy.Windows/`, `desktop/Openfy.Core/` |
| Compilar, empaquetar, instalar o limpiar builds de Windows | [platforms/windows/performance-and-builds.md](platforms/windows/performance-and-builds.md) | `scripts/package-desktop.ps1`, `scripts/cleanup-builds.ps1`, `desktop/Openfy.Setup/` |
| Memoria e invariantes del escenario de vídeo de Big Picture en Windows | [platforms/windows/big-picture-video-memoria.md](platforms/windows/big-picture-video-memoria.md) | `desktop/Openfy.Windows/Views/PlayerWindow.Video.cs`, `desktop/Openfy.Core/VideoScroll.cs`, `desktop/Openfy.Windows/Services/MemoryTrace.cs` |
| Inicio automático al iniciar sesión en Windows | [platforms/windows/autostart.md](platforms/windows/autostart.md) | `desktop/Openfy.Windows/Services/StartupEntry.cs` |
| Discord Rich Presence en Windows | [platforms/windows/discord-rich-presence-plan.md](platforms/windows/discord-rich-presence-plan.md) | `desktop/Openfy.Core/DiscordPresence.cs`, `desktop/Openfy.Windows/Services/DiscordRpcTransport.cs` |
| Paridad visual WinUI vs Web CSS | [platforms/windows/native-design-parity.md](platforms/windows/native-design-parity.md) | `desktop/Openfy.Windows/Views/`, `app/assets/main.css` |
| App nativa de Android (Kotlin/Compose, QuickJS-KT, Room, sync) | [platforms/android/android-native.md](platforms/android/android-native.md) | `android/`, `scripts/package-android.ps1` |
| Arrancar, depurar o capturar emuladores Android | [platforms/android/android-emulators.md](platforms/android/android-emulators.md) | `D:\SDK`, `scripts/test-android.ps1` |
| Fondo animado / pantalla de bloqueo en Android | [platforms/android/android-lock-screen.md](platforms/android/android-lock-screen.md) | `OpenfyWallpaperService.kt`, `WallpaperScene.kt` |
| App nativa de iOS (Swift/SwiftUI, GRDB, JavaScriptCore, QuickJS-ng, sync LAN, Mixup, AltStore) | [platforms/ios/ios-native.md](platforms/ios/ios-native.md) | `ios/`, `scripts/build-ios-provider.mjs`, `.github/workflows/ios.yml` |
| App nativa de macOS (ventana, escritorio, CI, DMG e instalación) | [platforms/macos/macos-native.md](platforms/macos/macos-native.md) | `macos/`, `.github/workflows/macos.yml` |
| Probar Openfy en una Mac física | [platforms/macos/macos-validation.md](platforms/macos/macos-validation.md) | Guion manual |
| Probar la app nativa en un iPhone real desde Windows por USB | [platforms/ios/iphone-appium.md](platforms/ios/iphone-appium.md) | Appium, XCUITest, WebDriverAgent y el lanzador local `Probar-Openfy.ps1` |
| UX móvil de la PWA, Safari iOS y áreas seguras | [platforms/web-pwa/mobile-ux.md](platforms/web-pwa/mobile-ux.md) | `app/assets/main.css`, `app/lib/ambient-gl.ts`, `tests/e2e/mobile.spec.ts` |
| Protocolo y pendientes físicos de iPhone | [platforms/web-pwa/iphone-validation.md](platforms/web-pwa/iphone-validation.md) | `app/`, `app/service-worker/` |
| Paquete e instalación systemd en Linux | [platforms/linux/linux.md](platforms/linux/linux.md) | `packaging/linux/`, `scripts/package-linux.sh`, `.github/workflows/release-linux.yml` |
| Landing pública informativa y de descargas | [platforms/site/site.md](platforms/site/site.md) | `site/`, `.github/workflows/pages.yml` |
| Reconocer canciones con el micrófono | [system/music-recognition.md](system/music-recognition.md) | `mobile/recognition/`, `android/`, `ios/` |
| Catálogo y streaming YouTube Music / QuickJS / HTTP Range | [system/youtube-validation.md](system/youtube-validation.md) | `server/utils/youtube-*.ts`, `server/api/music/` |
| Descargas offline, verificación SHA-256 e IndexedDB/SQLite | [system/downloads.md](system/downloads.md) | `server/utils/audio-downloads.ts`, `app/stores/downloads.ts`, `app/service-worker/` |
| Sistema de letras (incrustadas, LRCLIB, palabra por palabra) | [system/lyrics-validation.md](system/lyrics-validation.md) | `server/utils/lyrics.ts`, `shared/utils/lyrics.ts`, `desktop/Openfy.Core/LyricsMatching.cs` |
| Portadas animadas, vídeo de artista y presentación de álbum | [system/motion-art.md](system/motion-art.md) | `server/utils/apple-motion.ts`, `server/utils/motion-art.ts`, `android/.../MotionRepository.kt` |
| Vídeos musicales y cola de vídeo en Big Picture («Resolver visibles») | [system/music-videos.md](system/music-videos.md) | `server/utils/youtube-video.ts`, `shared/utils/music-video.ts`, `tests/fixtures/music-video-contract.json` |
| Telemetría (90 %), recientes por contexto, géneros y recomendaciones | [system/telemetry.md](system/telemetry.md) | `server/utils/telemetry.ts`, `shared/utils/telemetry.ts`, `desktop/Openfy.Core/Listening.cs` |
| Amigos, cuentas, actividad, privacidad, biblioteca y servicio gratuito | [system/social.md](system/social.md) | `social/`, `tests/fixtures/social-contract.json`, `scripts/build-social.mjs` |
| Compartir, continuar y controlar entre iPhone y Mac (Openfy Link) | [system/openfy-link.md](system/openfy-link.md) | `ios/Openfy/Link/`, `macos/Openfy/Link/`, `tests/fixtures/openfy-link-contract.json` |
| Sincronización LAN Android–PC sin Tailscale (QR, código, mDNS, pin TLS, preferencias) | [system/lan-sync.md](system/lan-sync.md) | `server/utils/device-sync.ts`, `server/api/sync/v1/`, `shared/types/sync.ts`, `desktop/Openfy.Windows/Services/`, `android/.../sync/` |
| Tu resumen mensual y anual (reglas, API, historias y estado visto) | [system/recap.md](system/recap.md) | `shared/utils/recap.ts`, `server/utils/recap.ts`, `app/pages/recap/[[period]].vue` |
| Mixup / AutoMix, análisis BPM/Camelot y Aleatorio Inteligente | [system/mixup-automix.md](system/mixup-automix.md) | `shared/utils/mix-analysis.ts`, `server/utils/mix-scan.ts`, `desktop/Openfy.Windows/Audio/DeckMixerProvider.cs` |
| Paridad funcional entre plataformas, excepciones y diferencias pendientes | [general/platform-parity.md](general/platform-parity.md) | `tests/fixtures/*-contract.json`, `shared/utils/` |
| Alertas de error y confirmación | [general/alerts.md](general/alerts.md) | `tests/fixtures/alerts-contract.json`, `shared/utils/alerts.ts` |
| Dirección visual general y estética | [general/design.md](general/design.md) | `app/assets/main.css`, `shared/utils/` |
| Animaciones de interfaz (Motion UI) y superficie `liquid` | [general/motion-ui.md](general/motion-ui.md) | `app/lib/motion.ts`, `desktop/Openfy.Windows/Views/Motion/`, `android/.../ui/MotionUi.kt` |
| Sistema de temas (Colorful Openfy) y cómo crear uno nuevo | [general/themes.md](general/themes.md) y [general/guia-nuevos-temas.md](general/guia-nuevos-temas.md) | `shared/themes/*.json`, `scripts/generate-themes.mjs` |
| Diseño de Inicio, Búsqueda, Colecciones y Big Picture | [general/README.md](general/README.md) | `app/`, `desktop/Openfy.Windows/Views/`, `android/.../ui/` |
| Notas de versión («Novedades») y bump de versión | [general/release-notes.md](general/release-notes.md) | `shared/release-notes.json`, `package.json` |
| Auditoría transversal de memoria y rendimiento | [general/auditoria-memoria-rendimiento-2026-11-19.md](general/auditoria-memoria-rendimiento-2026-11-19.md) | `desktop/`, `server/`, `android/` |

---

## Categorización de elementos del proyecto

### 1. Plataformas y clientes (`docs/platforms/`)

| Elemento / Plataforma | Tecnología y alcance | Carpeta de código | Documentación |
|---|---|---|---|
| **Windows nativo** | .NET 10, WinUI 3, MVVM, NAudio/WASAPI, Direct3D 11, instalador propio | `desktop/` (`Openfy.Core`, `Openfy.Windows`, `Openfy.Setup`) | [platforms/windows/](platforms/windows/README.md) |
| **Android nativo** | Kotlin, Jetpack Compose, Room, DataStore, Media3, QuickJS-KT, `WallpaperService` | `android/` | [platforms/android/](platforms/android/README.md) |
| **iOS nativo** | Swift, SwiftUI (iOS 17+, iPhone), GRDB (SQLite), ZIPFoundation, JavaScriptCore, QuickJS-ng, AVFoundation, sync LAN, Mixup, AltStore Source | `ios/` | [platforms/ios/](platforms/ios/README.md) |
| **macOS nativo (beta)** | SwiftUI, AppKit (macOS 14+), motor compartido con iOS, SwiftNIO, Openfy Link | `macos/`, `ios/Openfy/` | [platforms/macos/](platforms/macos/README.md) |
| **Web / PWA (iPhone)** | Nuxt 4 (`ssr: false`), Pinia, Dexie (IndexedDB v4), Service Worker (Workbox), WebGL2 | `app/`, `app/service-worker/` | [platforms/web-pwa/](platforms/web-pwa/README.md) |
| **Linux (servidor)** | Paquete `.tar.gz` (x64/arm64) con Node, FFmpeg y compilación Nuxt; servicio systemd | `packaging/linux/`, `scripts/package-linux.sh` | [platforms/linux/](platforms/linux/README.md) |
| **Sitio público** | Landing estática independiente (Vite + TypeScript + GSAP + Lenis) en GitHub Pages | `site/` | [platforms/site/](platforms/site/README.md) |

### 2. Elementos del sistema general (`docs/system/`)

| Elemento / Subsistema | Qué resuelve en el proyecto | Código principal | Documentación |
|---|---|---|---|
| **Servidor y SQLite** | Nitro `node-server`, acceso privado (`private.ts`), SQLite WAL `user_version = 13`, lock y worker serial | `server/database/`, `server/middleware/`, `server/utils/workers.ts` | [system/README.md](system/README.md) |
| **Arranque y ciclo de vida** | Secuencia de apertura (30 s esenciales / 5 s opcionales / 3 s offline), reintentos y marcas | `shared/utils/startup.ts`, `desktop/Openfy.Core/StartupCoordinator.cs`, `app/stores/startup.ts` | [system/startup.md](system/startup.md) |
| **Diagnóstico de sesión** | Logs temporales por sesión (`native.jsonl`, `backend.jsonl`), eventos y sanitización de URLs | `server/plugins/diagnostics.ts`, `server/utils/session-diagnostics.ts`, `desktop/Openfy.Core/SessionLog.cs` | [system/session-diagnostics.md](system/session-diagnostics.md) |
| **YouTube Music y streaming** | Adaptador `youtubei.js`, sandbox QuickJS, proxy HTTP Range y reparación MP4 fragmentado | `server/utils/youtube-*.ts`, `server/api/music/`, `desktop/Openfy.Core/FragmentedMp4Stream.cs` | [system/youtube-validation.md](system/youtube-validation.md), [system/youtube-native-fix.md](system/youtube-native-fix.md) |
| **Descargas y recursos locales** | Cola de descargas, verificación tamaño + SHA-256, colecciones offline y política 100 % local | `server/utils/audio-downloads.ts`, `server/utils/stored-audio.ts`, `app/stores/downloads.ts` | [system/downloads.md](system/downloads.md), [system/downloaded-resources-validation.md](system/downloaded-resources-validation.md) |
| **Letras y portadas** | Resolución incrustada/LRCLIB/YouTube, sincronización por palabra, recorte de franjas y caché v3 | `server/utils/lyrics.ts`, `server/utils/artwork-cache.ts`, `shared/utils/lyrics.ts` | [system/lyrics-validation.md](system/lyrics-validation.md), [system/artwork-and-legacy-lyrics.md](system/artwork-and-legacy-lyrics.md) |
| **Motion Art y Apple Music** | Portadas animadas, vídeo editorial de artista, notas/color de álbum y caché `motion-cache/` | `server/utils/apple-motion.ts`, `server/utils/motion-art.ts`, `android/.../MotionRepository.kt` | [system/motion-art.md](system/motion-art.md) |
| **Telemetría y descubrimiento** | Regla del 90 %, recientes por contexto, géneros iTunes y recomendaciones v2 | `server/utils/telemetry.ts`, `server/utils/recommendations.ts`, `shared/utils/telemetry.ts` | [system/telemetry.md](system/telemetry.md) |
| **Openfy Social** | Identidad opcional, perfiles, proximidad, publicaciones, cuotas y recuperación de catálogo | `social/client/`, `social/shared/`, `social/service/` | [system/social.md](system/social.md) |
| **Sincronización LAN** | Vinculación Android–PC sin Tailscale, listener TLS dedicado, mDNS y preferencias de biblioteca y telemetría | `server/utils/device-sync.ts`, `shared/types/sync.ts`, `desktop/Openfy.Windows/Services/` | [system/lan-sync.md](system/lan-sync.md) |
| **Tu resumen** | Resumen mensual y anual de escucha (historias, página y imagen para compartir), calculado sobre sesiones de escucha | `shared/utils/recap.ts`, `server/utils/recap.ts`, `app/components/recap/` | [system/recap.md](system/recap.md) |
| **Importación desde Spotify** | Subida del zip de datos de Spotify en la web y Windows, búsqueda en el servidor, revisión de coincidencias, favoritas y listas | `server/utils/spotify-import.ts`, `server/utils/spotify-export.ts`, `shared/types/spotify-import.ts` | [system/spotify-import.md](system/spotify-import.md) |
| **Contratos compartidos** | Reglas duplicadas entre TypeScript, .NET y Kotlin fijadas por JSON | `shared/utils/`, `desktop/Openfy.Core/`, `tests/fixtures/*-contract.json` | [system/README.md#contratos-compartidos](system/README.md#contratos-compartidos) |

### 3. Elementos generales transversales (`docs/general/`)

| Elemento / Área | Qué cubre | Código principal | Documentación |
|---|---|---|---|
| **Dirección visual y pantallas** | Identidad visual, Inicio, Búsqueda integrada, Colecciones y reproductor Big Picture | `app/`, `desktop/Openfy.Windows/Views/`, `android/.../ui/` | [general/README.md](general/README.md) |
| **Animaciones de interfaz (Motion UI)** | Motores nativos, `effectiveMotionUi`, superficie `"liquid"`, fixes permanentes y QA | `app/assets/motion-ui*.css`, `desktop/Openfy.Windows/Views/Motion/`, `android/.../ui/MotionUi.kt` | [general/motion-ui.md](general/motion-ui.md) |
| **Temas (Colorful Openfy)** | Modelo `tema × modo`, tokens únicos JSON, superficie `"liquid"`, generador CSS/Kotlin y guía | `shared/themes/`, `scripts/generate-themes.mjs` | [general/themes.md](general/themes.md), [general/guia-nuevos-temas.md](general/guia-nuevos-temas.md) |
| **Iconos y Novedades** | Vector fuente SVG, generación de iconos multiplataforma y cuadro de Novedades por versión | `public/icons/openfy.svg`, `shared/release-notes.json` | [general/icons.md](general/icons.md), [general/release-notes.md](general/release-notes.md) |
| **Auditorías e historial** | Auditoría de memoria/rendimiento (Windows, Node, Android) y registros históricos 0.1.0 / 0.3.0 | `desktop/`, `server/`, `android/` | [general/auditoria-memoria-rendimiento-2026-11-19.md](general/auditoria-memoria-rendimiento-2026-11-19.md) |

---

## Convenciones para agentes

- **Idioma:** toda la documentación en `docs/` y los textos de interfaz van en **español**; el código y comentarios van en **inglés**.
- **Cabecera de categorización:** cada documento lleva debajo del título `# H1` una línea `> **Categoría:** ... | **Tipo:** ... | **Estado:** ...` para identificar al instante su ámbito y vigencia.
- **Datos reales:** ninguna prueba automatizada ni revisión visual puede abrir ni modificar la biblioteca personal (`%LOCALAPPDATA%\Openfy\data`); usa siempre directorios temporales (`OPENFY_DATA_DIR`, `--data-dir`, `--state-dir`).
- **Validaciones físicas:** las pruebas con WebKit emulado en Windows o con emuladores Android no sustituyen las comprobaciones pendientes en iPhone físico o teléfono ARM64 físico marcadas en los registros de validación.
