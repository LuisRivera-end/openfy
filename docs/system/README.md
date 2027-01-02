# Sistema general de Openfy

> **Categoría:** Índice del sistema general | **Plataformas:** Web/PWA, Windows, Android, iOS | **Estado:** Vigente con eventos sociales activos en el piloto y catálogo de playlists por versión | **Código:** `server/`, `shared/`, `tests/fixtures/`, `app/lib/local.ts`

Documentación de la arquitectura compartida, el servidor central Node/Nitro, las bases de datos y los subsistemas funcionales transversales (arranque, diagnóstico, YouTube Music, descargas, letras, portadas animadas y telemetría).

[Canales de actualización y compatibilidad desde 0.9.0](release-channels.md)

## Arquitectura del núcleo del sistema

### 1. Servidor central (`server/`)

| Pieza | Ubicación | Función en el sistema |
|---|---|---|
| **Base SQLite** | `server/database/index.ts`, `schema.ts` | SQLite en modo WAL con migraciones idempotentes (`PRAGMA user_version = 13`), protegida por `.openfy-library.lock` (`library-lock.ts`) |
| **Control de acceso** | `server/middleware/private.ts` | Única barrera de acceso: restringe a loopback (`127.0.0.1`) o al origen privado explícito `OPENFY_ORIGIN` (Tailscale Serve); verifica origen en mutaciones |
| **Plugins y diagnóstico** | `server/plugins/library.ts`, `diagnostics.ts` | Inicia worker serial y puente de escritorio, emite `libraryChanged` y registra `backend.jsonl` |
| **Worker serial** | `server/utils/workers.ts` | Cola dirigida por eventos (`wakeWorkers()`): importaciones → descargas YouTube → conversiones FLAC→AAC (pausadas durante reproducción activa vía `POST /api/activity`) → escaneo de géneros/loudness/mix (`mix-scan.ts`)/letras/motion |
| **Puente de escritorio** | `server/utils/desktop-bridge.ts`, `desktop-events.ts` | Canal JSON por named pipe exclusivo para Windows nativo (rutas absolutas, importaciones de disco, portadas, eventos y mantenimiento de actualizaciones) |
| **Endpoints HTTP** | `server/api/` | Biblioteca (`/api/library`, `/api/status`), streaming/búsqueda (`/api/music/*`), descargas (`/api/music/downloads`, `/api/offline/collections`), letras (`/api/lyrics/resolve`), motion (`/api/motion/*`, `/api/albums/presentation`), telemetría (`/api/telemetry/*`), sincronización Android (`/api/sync/v1/{pair,exchange}`) |

### 2. Almacenamiento persistente y cachés

| Almacén | Dónde vive | Qué guarda |
|---|---|---|
| **SQLite + carpetas del PC** | `%LOCALAPPDATA%\Openfy\data` (o `OPENFY_DATA_DIR`, o XDG en Linux) | `openfy.sqlite` (v8), `originals/` (originales y descargas YouTube), `mobile/` (AAC 256 kbps), `artwork/`, `staging/`, `motion-cache/` (hasta 1 GB evictable + álbumes fijados) |
| **IndexedDB (PWA)** | `app/lib/local.ts` (Dexie `openfy` v4) | Tablas `snapshots`, `downloads`, `events`, `lyrics`, `listening`, `offlineCollections`, `downloadExclusions` |
| **Estado de Windows nativo** | `%LOCALAPPDATA%\Openfy\desktop` | `playback.json`, `settings.json`, `listening.json`, `release-notes.json` y logs temporales `session-logs/{native,backend}.jsonl` |
| **Android nativo** | `android/.../data/` | Base Room local (canciones, playlists, descargas, letras, estadísticas, operaciones pendientes) + DataStore (sesión, efectos, filtros, tema) + caché Media3 (300 MB para motion art) |

### 3. Contratos compartidos (`shared/` ↔ `Openfy.Core/` ↔ `android/`)

Varios algoritmos y reglas críticas están implementados en paralelo y fijados por fixtures en `tests/fixtures/` que ejecutan Vitest, xUnit y JUnit:

| Contrato (`tests/fixtures/`) | TypeScript (`shared/`) | .NET (`desktop/Openfy.Core/`) | Kotlin (`android/.../`) |
|---|---|---|---|
| `desktop-contract.json` | `types/desktop.ts`, `utils/playback.ts`, `utils/queue.ts` | `Contracts.cs`, `CollectionQueue.cs` | — |
| `desktop-catalog-contract.json` | `types/music.ts`, `utils/collections.ts` | `Contracts.cs`, `CollectionUpdates.cs` | — |
| `mix-contract.json` | `types/music.ts`, `utils/mix-analysis.ts` | `Contracts.cs`, `MixAnalysis.cs`, `CollectionQueue.cs` | — |
| `listening-contract.json` | `utils/telemetry.ts` | `Listening.cs` | `playback/ListeningClock.kt`, `data/CollectionRules.kt` |
| `lyrics-contract.json` | `utils/lyrics.ts` | `LyricsMatching.cs` | `lyrics/LyricsRepository.kt` |
| `artwork-contract.json` | `utils/artwork.ts` | — | `ui/ArtworkUrls.kt` |
| `ambient-contract.json` | `utils/ambient.ts` | `Ambient.cs` | `ui/Ambient.kt` |
| `album-tint-contract.json` | `utils/album-tint.ts` | `AlbumTint.cs` | `ui/AlbumTint.kt` |
| `artist-theme-contract.json` | `utils/artist-theme.ts` | `ArtistTheme.cs` | `ui/ArtistTheme.kt` |
| `immersive-layout-contract.json` | `utils/immersive.ts` | `Immersive.cs` | — |
| `release-notes-contract.json` | `utils/release-notes.ts` | `ReleaseNotes.cs` | `ui/ReleaseNotes.kt` |
| `song-length-contract.json` | `utils/song-length.ts` | — | — |
| `queue-recovery-contract.json` | `utils/queue-recovery.ts` | `QueueRecovery.cs` | `playback/QueueRecovery.kt` |
| `recent-searches-contract.json` | `utils/recent-searches.ts` | `RecentSearches.cs` | `ui/RecentSearches.kt` |
| `shortcuts-contract.json` (en Mac, además `macos/Openfy/Desktop/ShortcutRouter.swift`) | `utils/shortcuts.ts` | `Shortcuts.cs` | — |
| `music-video-contract.json` | `utils/music-video.ts`, `utils/queue-drawer.ts` | `MusicVideo.cs` | `playback/MusicVideoSync.kt` |
| `video-scroll-contract.json` | `utils/video-scroll.ts` | `VideoScroll.cs` | `playback/VideoScroll.kt` |
| `appearance-session.json` | `app/stores/player.ts` (sesión v1) | `Contracts.cs` | — |

---

## Documentos del sistema general por subsistema

### Amigos y biblioteca de la cuenta

| Documento | Tipo | Qué explica |
|---|---|---|
| [social.md](social.md) | Arquitectura, operación y validación | Privacidad, sesiones, editor de perfil, enlaces, WebSocket, caché por versión, catálogo común, recuperación, BLE, moderación y mediciones del Worker gratuito |

### iPhone y Mac

| Documento | Tipo | Qué explica |
|---|---|---|
| [openfy-link.md](openfy-link.md) | Protocolo y reglas | Vincular, sincronizar, continuar, controlar y copiar archivos entre iPhone y Mac |

### Arranque y diagnóstico

| Documento | Tipo | Qué explica |
|---|---|---|
| [startup.md](startup.md) | Arquitectura y validación | Secuencia de arranque (30 s esenciales, 5 s opcionales, 3 s timeout offline en web), cancelación, reconexión y marcas de rendimiento |
| [session-diagnostics.md](session-diagnostics.md) | Guía operativa para agentes | Ubicación y ciclo de vida de `native.jsonl` y `backend.jsonl`, esquema de eventos, sanitización y pasos de investigación |

### YouTube Music y streaming

| Documento | Tipo | Qué explica |
|---|---|---|
| [music-recognition.md](music-recognition.md) | Android e iOS | Huella Rust, micrófono, privacidad y búsqueda en YouTube Music |
| [youtube-validation.md](youtube-validation.md) | Arquitectura y validación | Cliente SDK + VISIONOS, sandbox QuickJS, proxy HTTP Range, scroll continuo con cursores, listas canónicas de álbum y duraciones |
| [youtube-native-fix.md](youtube-native-fix.md) | Corrección y verificación | Caso «Bad Romance»: renovación tras 503/fallos de red en el proxy y `FragmentedMp4Stream` en Windows |

### Descargas y recursos locales

| Documento | Tipo | Qué explica |
|---|---|---|
| [downloads.md](downloads.md) | Arquitectura, API y uso | Descargas YouTube Music en PC y PWA, colecciones «Mantener descargado», verificación SHA-256, SQLite v5 e IndexedDB v4 |
| [downloads-validation.md](downloads-validation.md) | Validación fechada | Resultados de pruebas (Vitest, Playwright, .NET, descarga real, instalador) y pendientes físicos en iPhone |
| [downloaded-resources-validation.md](downloaded-resources-validation.md) | Política y validación | Política de 0 peticiones externas para canciones descargadas (audio, portada y letra local) y cambio fluido desde streaming |

### Letras y portadas

| Documento | Tipo | Qué explica |
|---|---|---|
| [lyrics-validation.md](lyrics-validation.md) | Arquitectura, API y validación | Prioridad incrustada/LRCLIB/YouTube, sincronización por palabra (`lyrics-contract.json`), `POST /api/lyrics/resolve`, caché 30d/24h y límites |
| [artwork-and-legacy-lyrics.md](artwork-and-legacy-lyrics.md) | Corrección y verificación | Recorte estricto de franjas negras en miniaturas, caché v3 y relleno en segundo plano de letras faltantes en descargas antiguas |

### Portadas animadas y enriquecimiento Apple Music

| Documento | Tipo | Qué explica |
|---|---|---|
| [motion-art.md](motion-art.md) | Arquitectura, API y verificación | Resolución no oficial de portadas animadas, vídeo de cabecera de artista, presentación de álbum (`/api/albums/presentation`), `motion-cache/` y clientes Web/Windows/Android |

### Videos musicales

| Documento | Tipo | Qué explica |
|---|---|---|
| [music-videos.md](music-videos.md) | Arquitectura, API y validación | Interruptor «Canción \| Vídeo», pestaña Vídeos, vídeos del artista y cola de vídeo en Big Picture («Resolver visibles», contrato `queueCard`, Web/PWA, Windows y Android) |

### Telemetría, recientes y descubrimiento

| Documento | Tipo | Qué explica |
|---|---|---|
| [telemetry.md](telemetry.md) | Arquitectura, API y validación | Regla del 90 %, checkpoints cada 10 s, escuchado recientemente por contexto (`listening-recent-v2`), relleno de géneros iTunes, recomendaciones y ranking |

### Tu resumen

| Documento | Tipo | Qué explica |
|---|---|---|
| [recap.md](recap.md) | Reglas, API y validación | Resumen mensual y anual de escucha, umbral de disponibilidad, API `/api/recap`, historias, imagen para compartir y estado visto offline |

### Contacto

| Documento | Tipo | Qué explica |
|---|---|---|
| [contact-reports.md](contact-reports.md) | Funcionalidad y reglas | Formularios de error y sugerencia, datos y registros que incluyen, envío por plataforma y limpieza de datos privados |

### Mixup / AutoMix y Aleatorio Inteligente

| Documento | Tipo | Qué explica |
|---|---|---|
| [mixup-automix.md](mixup-automix.md) | Arquitectura, contratos y verificación | Contratos `mix-contract.json`, analizador PCM (`mix-scan.ts`) y SQLite v8, gemelo `Openfy.Core`, motor doble deck WASAPI y controles WinUI 3 de 3 estados |

> **Specs y planes del sistema general:** ver [2026-11-15-recientes-por-contexto-design.md](../superpowers/specs/2026-11-15-recientes-por-contexto-design.md) y [su plan y resultados](../superpowers/plans/2026-11-15-recientes-por-contexto.md).
