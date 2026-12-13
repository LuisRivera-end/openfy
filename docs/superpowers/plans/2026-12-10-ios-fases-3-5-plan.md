# iOS nativo: fases 3–5

> **Categoría:** Plan · iOS | **Estado:** En curso | **Rama:** `claude/openfy-ios-fases-3-5-ad06ec` (parte de `claude/openfy-ios-independent-77d41b`, PR #11)

Referencia de comportamiento: cliente Android (`android/app/src/main/java/app/openfy/android/**`). Cada regla compartida con fixture en `tests/fixtures/*-contract.json` tiene su gemelo Swift con una prueba XCTest que carga el fixture (el bundle de pruebas ya copia `tests/fixtures/`).

## Decisiones del dueño (2026-12-10)

| Tema | Decisión |
|---|---|
| Almacenamiento | SQLite con **GRDB** (paquete SPM), mismas tablas que Room en Android |
| Descargas | **M4A tal cual** (AAC `mp4a.40.2` que ya devuelve `resolve`), **sin límite**; Ajustes muestra el espacio y «Borrar todas» |
| Importar archivos | **Sí**: mp3, m4a, aac y flac desde Archivos; copia al contenedor, deduplicado por SHA-256 |
| Letras | **LRCLIB directo + YouTube** (proveedor `lyrics`), regla de `lyrics-contract.json`, caché en SQLite |
| Temas | **Los cuatro con color**: Clásico, Glass, Clay y Minimal; modo claro/oscuro/sistema; colores predefinidos y personalizado |
| Vinculación | **QR + Bonjour + código**, como Android (red local `_openfy._tcp`, cámara, token en el Llavero) |
| Spotify | **Igual que Android** (ZIP/JSON de «Datos de la cuenta», `spotifyMatch`, reanudable, revisión) |
| Mixup | **Paridad completa con Android**: fundido y AutoMix también en streaming |
| CI | Se puede subir esta rama a origin para lanzar `ios.yml`; el PR hacia `dev` se pregunta al final |
| Conflictos de sincronización | El servidor usa el nombre del dispositivo vinculado: «<lista> (conflicto <dispositivo>)» |
| Versión | 0.14.0 al cerrar, con una entrada de Novedades |

Reglas fijas heredadas: el audio en streaming nunca se escribe a disco; no se modifica `android/provider-js/**`; Gemini siempre `gemini-4-neon-medium` y, si se agota la cuota, se pausa y se avisa; los agentes no hacen commits; búsqueda de mojibake tras cada entrega.

## Verificación

No hay compilador Swift en Windows: cada fase se verifica en `.github/workflows/ios.yml` (macOS, XCTest en simulador). Al cerrar cada fase: ejecución de prueba sin publicar (`-f tag=v<versión>-build.<epoch> -f publish=false`) para comprobar también el paquete `.ipa`. `npm test` local con el Node privado para las piezas JS (`generate-themes.mjs`, contratos).

## Fase 3: biblioteca, favoritos, descargas e importación

### Contrato

- `ios/project.yml`: paquete `GRDB` (`https://github.com/groue/GRDB.swift`, `from: 7.0.0`) como dependencia del destino `Openfy`.
- Ids: `youtube:<videoId>` (11 caracteres `[A-Za-z0-9_-]`) para YouTube; UUID en minúsculas para archivos locales y listas.
- `ios/Openfy/Library/LibraryDatabase.swift`: `DatabasePool` en `Application Support/Openfy/library.sqlite` (excluido de la copia de iCloud), `DatabaseMigrator` con migraciones nombradas (`v1-library`). Tablas `songs`, `playlists`, `downloads`, `listening`, `listening_sessions`, `sync_meta` con las columnas de Android (`LibraryDatabase.kt`), duraciones en milisegundos. `outbox`, letras y columnas de mezcla llegan en migraciones de las fases 4 y 5.
- `LibraryRepository` (`@MainActor`, `ObservableObject`, observa con `ValueObservation`): `saveRemote(_:)`, `toggleFavorite(_:)`, `createPlaylist(name:)`, `renamePlaylist`, `addToPlaylist`, `removeFromPlaylist`, `movePlaylistEntry`, `deletePlaylist`, `importFiles(_ urls:)`, y publicados `songs`, `favorites`, `playlists`, `downloads`, `recentSongs`.
- `CollectionRules.swift`: gemelo de `CollectionRules.kt` (`entries`, `encode`, `portable`, `applyPortable`).
- `ListeningClock.swift`: gemelo de `ListeningClock.kt` / `shared/utils/telemetry.ts` (zona `America/Mexico_City`, 90 %, gracia de 250 ms), probado con `listening-contract.json`. `PlaybackController` lo muestrea cada segundo y vuelca en `listening` y `listening_sessions`.
- `Track` gana `songId` (por defecto `youtube:<videoId>`) y `source` (`youtube` | `local`). `videoId` sigue siendo obligatorio para YouTube; las pistas locales usan `localPath` relativo al contenedor. Sesiones guardadas con la versión anterior siguen decodificando.
- Reproducción: canción local o descarga `ready` → `AVURLAsset` de archivo; si no, `openfy-yt://`. El modo de streaming no cambia.
- `ios/Openfy/Downloads/DownloadManager.swift`: resuelve con `Catalog.resolve`, descarga por rangos de 4 MiB a `Application Support/Openfy/downloads/<videoId>.m4a.partial`, renueva la URL una vez si caduca, verifica tamaño, SHA-256 y duración legible (`AVURLAsset`), renombra y marca `ready`; 2 descargas en paralelo; estados de Android (`queued/downloading/paused/verifying/ready/error`). Al arrancar reconcilia las filas con los archivos. Sin límite de espacio; `usedBytes()` y `removeAll()`.
- Importación: `.fileImporter` con UTTypes mp3/mpeg4Audio/aac/flac, copia con SHA-256 y deduplicado, etiquetas y carátula con `AVAsset.load(.commonMetadata)`, carátula en `Application Support/Openfy/artwork/<hash>.jpg`.
- UI: `TabView` con Buscar, Biblioteca, Descargas y Ajustes (Inicio se añade en la fase 4). Biblioteca con chips Canciones / Álbumes / Artistas / Listas y «Añadir» (importar o crear lista). Menú contextual en cada fila: favorita, añadir a lista, descargar o quitar descarga, ir al artista o al álbum. Botón de favorita en el reproductor. Detalle de lista con reordenar y borrar. Ajustes: espacio usado y «Borrar todas las descargas». Todo en español, con Dynamic Type y VoiceOver.

### Reparto

| Tarea | Agente | Archivos (escritor único) |
|---|---|---|
| 3a Datos | Gemini Neon Medium | `ios/project.yml`, `ios/Openfy/Library/**`, `ios/OpenfyTests/Library*Tests.swift`, `ios/OpenfyTests/ListeningContractTests.swift` |
| 3b Descargas, importación y reproducción | Gemini Neon Medium (después de 3a) | `ios/Openfy/Downloads/**`, `ios/Openfy/Playback/**`, `ios/Openfy/Provider/ProviderModels.swift`, `ios/OpenfyTests/Download*Tests.swift` |
| 3c UI | Gemini Neon Medium (en paralelo con 3b) | `ios/Openfy/UI/**`, `ios/Openfy/App/OpenfyApp.swift` |
| Revisión en frío | Opus | — |

## Fase 4: letras, temas e Inicio

- **Letras** (`ios/Openfy/Lyrics/**`): parser LRC y palabra a palabra, Lyricsfile, `activeLyricsWord`, `parseTitleMetadata`, `matchesLyrics` y `scoreLyricsCandidate` (gemelos de `shared/utils/lyrics.ts` y `LyricsRepository.kt`), probados con todas las secciones de `lyrics-contract.json`. Orden: caché → incrustadas (ID3 `USLT`/`SYLT`, `©lyr`, Vorbis) → LRCLIB `/get` y `/search` → proveedor `lyrics`. Cabecera `User-Agent: Openfy/<versión> (https://github.com/LuisRivera-end/openfy)`. LRCLIB no pasa por la lista de hosts del proveedor: usa su propia `URLSession` limitada a `lrclib.net`. Tabla `lyrics` en la migración `v2-lyrics`. Vista de letras en el reproductor con resaltado por línea y palabra; toca una línea para saltar.
- **Temas** (`ios/Openfy/UI/Theme*.swift`, `Palette.swift`, `ClayTint.swift`): `scripts/generate-themes.mjs` también escribe `ios/Openfy/UI/ThemesGenerated.swift` (con `--check`). Motor de paleta gemelo de `shared/utils/palette.ts` (`palette-contract.json`) y tinte Clay gemelo de `shared/utils/clay-tint.ts` (`clay-tint-contract.json`). `ThemeStore` en `@AppStorage` (`theme`, `themeMode`, `themeColors` con el JSON de Android). Glass usa materiales de SwiftUI. Selector en Ajustes → Personalización con miniaturas. Toda la UI lee los tokens del entorno, no `Theme.Colors` fijos.
- **Inicio** (`ios/Openfy/Home/**`): secciones de `HomeScreen.kt` (acceso rápido, «Sugerencias para ti» con el proveedor `recommendations`, «Lanzamientos de <año>», «Escuchado recientemente», «Tus favoritas y playlists», estado vacío). Las reglas de `shared/utils/discovery.ts` y `recent.ts` tienen su gemelo. La caché de descubrimiento dura 1 hora y los contextos recientes se guardan en `sync_meta` (`recent:<kind>:<id>`). El resumen anual (Recap) queda fuera.

| Tarea | Agente | Archivos |
|---|---|---|
| 4a Letras | Gemini Neon Medium | `ios/Openfy/Lyrics/**`, `ios/Openfy/UI/LyricsView.swift`, pruebas `Lyrics*` |
| 4b Temas | Gemini Neon Medium | `scripts/generate-themes.mjs`, `ios/Openfy/UI/Theme*.swift`, `Palette.swift`, `ClayTint.swift`, pruebas `Palette*`/`ClayTint*`, restyling de `ios/Openfy/UI/**` |
| 4c Inicio | Gemini Neon Medium (después de 4b) | `ios/Openfy/Home/**`, pruebas `Home*` |

## Fase 5: vinculación con Windows, Spotify y Mixup

- **Vinculación** (`ios/Openfy/Sync/**`): `PairingPayload` (QR `{v,id,name,ips,port,pin,code}`, código `XXXX-XXXX`, dirección manual `IPv4[:37421]`), pin SPKI `base64(sha256(SPKI DER))` comprobado en `URLSessionDelegate` (TLS 1.2+, sin redirecciones), `NWBrowser` para `_openfy._tcp`, escáner QR con `AVCaptureMetadataOutput`, `SyncClient` con `POST /api/sync/v1/pair`, `exchange` y `events`, tabla `outbox`, cursores y token en el Llavero. Favoritos y listas en ambos sentidos; escuchas opcionales (desactivadas por defecto). Probado con `lan-sync-contract.json`. `Info.plist`: `NSLocalNetworkUsageDescription`, `NSBonjourServices: [_openfy._tcp]` y `NSCameraUsageDescription`.
- **Spotify** (`ios/Openfy/Spotify/**`): lector de ZIP (`ZIPFoundation` por SPM, con los límites de Android: 50 MB por entrada, 200 MB en total y 1024 entradas) y de JSON, deduplicado, proveedor `spotifyMatch` espaciado 700 ms, puntos de control en `Application Support/Openfy/spotify-import/`, pestañas Importadas / Por revisar / No encontradas.
- **Mixup** (`ios/Openfy/Playback/Mix*.swift`): gemelo de `MixAnalysis.kt` probado con `mix-contract.json`; doble reproductor con fundido y AutoMix. En streaming, el análisis se hace **en memoria**: se piden por rangos el inicio y el final de la pista, se separan los marcos AAC del MP4 fragmentado y se decodifican con `AVAudioConverter` a PCM de 22 050 Hz. Nada se escribe a disco. Ajustes → Transiciones como `TransitionsSettings.kt`.

| Tarea | Agente | Archivos |
|---|---|---|
| 5a Vinculación | Gemini Neon Medium | `ios/Openfy/Sync/**`, pruebas `Sync*`/`LanSync*` |
| 5b Spotify | Gemini Neon Medium | `ios/Openfy/Spotify/**`, pruebas `Spotify*` |
| 5c Mixup | Gemini Neon Medium | `ios/Openfy/Playback/Mix*.swift`, `PlaybackController.swift`, pruebas `Mix*` |

Riesgos: el análisis en streaming gasta batería y datos (se limita a la siguiente pista de la cola, y solo con Wi-Fi o si el usuario lo permite con datos móviles). El nombre de la copia en conflicto del servidor pasa de «(conflicto Android)» fijo al nombre del dispositivo (`server/utils/device-sync.ts`, con su prueba); obliga a reinstalar Windows con `package-desktop.ps1`.

## Notas de ejecución

Todo el código de producto lo escribió Gemini Neon Medium (`agy`); Opus hizo una revisión en frío por fase y los mismos agentes corrigieron en una ronda. Cada fase se compiló y probó en `ios.yml` (macOS) desde ramas `ci-scratch/*` antes de confirmarse.

| Fase | Tareas (agente) | Incidencias |
|---|---|---|
| 3 | 3a datos, 3b reproducción y descargas, 3c pantallas (Gemini) | CI: `await` en lecturas async de GRDB. Revisión: `ListeningClock` contaba dos veces tras un salto (`rebase()` como Android), índices crudos de listas, contrato de sesiones, sesión de descarga efímera y `Content-Range`. 61 pruebas. |
| 4 | 4a letras, 4b temas, 4c Inicio (Gemini); lógica 4a/4b compilada antes de la UI | Pausa el 2026-12-10 por cuota de Gemini (regla del dueño), reanudada el 2026-12-12. CI: una prueba colgada agotaba los 45 min; `ios.yml` gana límite por prueba (60 s) y por paso. Causa: el mock de `URLProtocol` no terminaba tras una redirección rechazada. Revisión: profundidad del YAML, puerta de LRCLIB reentrante, cancelación, texto de LRC, `accentText` ≥ 4,5:1, modo del sistema. 110 pruebas. |
| 5 | 5a-1/5c-1 lógica, 5a-2 vinculación, 5b Spotify, 5c-2 Mixup (Gemini) | CI: métodos opcionales de `SyncStore` solo en la extensión (despacho estático; pasan a requisitos del protocolo); `MixSettings()` como argumento por defecto fuera del actor principal. Revisión: nombre de conflicto > 100 caracteres en el servidor, carreras al desvincular, acuses y `baseRevision`, cancelación del análisis en streaming, listas de Spotify atómicas. |

Código del Orquestador: cableado en `OpenfyApp.swift`, `RootView`, `SettingsView`, `PlayerView` (botón de letras), registro de recientes en las vistas de detalle, migraciones `v3-sync`/`v4-mix`, claves de `Info.plist` y paquete ZIPFoundation en `project.yml` (contratos previos a las tareas en paralelo), las dos correcciones de CI anteriores y el límite de tiempo de `ios.yml`.
