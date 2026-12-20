# Tu resumen

> **Categoría:** Sistema general · Resúmenes de escucha | **Plataformas:** Backend, Web/PWA, Windows, Android, iOS | **Tipo:** Reglas, API y validación | **Estado:** Vigente (pendiente CI macOS/Xcode, iPhone físico y validación Android en dispositivo/emulador) | **Código:** `recap-player/`, `scripts/build-recap-player.mjs`, `tests/fixtures/recap-bridge-contract.json`, `shared/utils/recap.ts`, `server/utils/recap.ts`, `server/api/recap/`, `shared/types/recap.ts`, `app/pages/recap/[[period]].vue`, `app/components/recap/RecapStoryModal.vue`, `app/components/recap/RecapSummaryView.vue`, `app/composables/useRecapAudio.ts`, `app/stores/recap.ts`, `app/lib/recap-format.ts`, `app/assets/recap.css`, `desktop/Openfy.Core/Recap.cs`, `desktop/Openfy.Core/RecapBridge.cs`, `desktop/Openfy.Windows/Views/RecapWebViewHost.cs`, `desktop/Openfy.Windows/Views/MainWindow.Recap.cs`, `desktop/Openfy.Windows/Views/MainWindow.RecapCheck.cs`, `desktop/Openfy.Windows/Audio/RecapAudioPlayer.cs`, `android/app/src/main/java/app/openfy/android/recap/`, `android/app/src/main/java/app/openfy/android/ui/RecapStoryOverlay.kt`, `ios/Openfy/Recap/`

## Qué es

«Tu resumen» es el resumen anual de la escucha, al estilo de los retrospectivos de fin de año. Muestra cuánto escuchaste, qué canciones, artistas, álbumes y géneros dominaron, a qué hora y qué día de la semana sueles escuchar, tu racha más larga y los descubrimientos del período. Se presenta como una historia de hasta catorce pantallas y como una página de resumen con una imagen para compartir.

Se calcula bajo demanda a partir de `listening_sessions`, así que no añade tablas ni migraciones: `PRAGMA user_version` sigue en 9. La API sigue calculando también los meses, pero la interfaz no los muestra. Web/PWA, Windows, Android e iOS comparten el motor visual unificado `recap-player/` para las historias y la tarjeta PNG, mientras que el cálculo de `RecapSummary`, las tarjetas de Inicio, la vista de lista/resumen y `RecapAudioPlayer` siguen siendo nativos en cada plataforma.

## Reglas

- **Días:** los días naturales se delimitan en `America/Mexico_City`, igual que las estadísticas de [telemetry.md](telemetry.md).
- **Temporada:** `YYYY` cubre del 1 de diciembre de `YYYY-1` al 30 de noviembre de `YYYY`. Está disponible desde el 1 de diciembre de `YYYY`.
- **Meses:** `YYYY-MM` se sigue calculando y responde en la API, pero la lista y las historias de la interfaz solo ofrecen temporadas anuales.
- **Parcial:** un período es `partial` solo cuando los datos empiezan después de su inicio (el historial no cubre toda la temporada). Que la temporada siga en curso no la marca como parcial.
- **Umbral:** un período solo tiene resumen si cumple al menos 3 días activos, 30 minutos de escucha y 5 canciones distintas.
- **Reproducciones:** cuentan las sesiones cuya calificación (regla del 90 %) cae dentro del período.
- **Horas:** los minutos de cada sesión dentro del período se acreditan a la hora local en que empezó la sesión. El error queda dentro de una canción.
- **Días de la semana:** 0 es domingo.
- **Racha:** la racha más larga son días activos consecutivos, recortados al período.
- **Descubrimientos:** canciones y artistas cuyo primer día de escucha de todo el historial cae en el período. Se ocultan en el primer período de historial (cuando `dataFrom` es igual o posterior al inicio del período), porque todo sería «nuevo».
- **Ranking:** empates por minutos, después reproducciones, nombre y clave.
- **Artistas:** en canciones con varios artistas, cada uno se acredita por separado.
- **Álbumes:** se agrupan por `albumId` o, si falta, por `álbum|primer artista`. Cada grupo usa la portada de su mejor canción.
- **`RecapGroup.trackKey`:** clave de la canción mejor posicionada de cada artista o álbum. Permite al cliente reproducir esa canción desde la historia.

Las fixtures de `tests/fixtures/recap-contract.json` fijan estas reglas en Vitest, xUnit, JUnit y XCTest. El contrato del reproductor compartido se fija aparte en `tests/fixtures/recap-bridge-contract.json`.

## API

| Ruta | Respuesta |
| --- | --- |
| `GET /api/recap` | `{ periods: [{ id, kind, partial, listenedMs, activeDays }] }`, del período más reciente al más antiguo. |
| `GET /api/recap/:period` | `RecapSummary` (`shared/types/recap.ts`). `period` es `YYYY-MM` o `YYYY`. |

- Un período sin resumen responde 404 con «Aún no hay resumen para este período.».
- Un identificador mal formado responde 400.
- El resultado se guarda en caché en memoria. La clave incluye la generación de escucha (que sube en `ingestListening`), el día local y un tramo de diez minutos. Una escucha nueva invalida el resumen sin esperar al tramo.

### Fotos de artista

- `withArtistPhotos` (`server/utils/recap.ts`) añade a los artistas principales su foto de YouTube Music y, si solo había nombre, su id. Nunca lanza error: si una búsqueda falla, el artista queda sin foto y la historia usa la portada.
- Caché en memoria: los aciertos se conservan mientras dura el proceso (hasta 512 entradas); los fallos caducan a la hora.
- `OPENFY_ARTIST_PHOTOS=off` desactiva la búsqueda y devuelve el resumen sin cambios. Las pruebas la usan para no salir a la red.

## Motor unificado (`recap-player/`)

Las historias cinematográficas («Recap Cinema 2026») se ejecutan en un motor compartido ubicado en `recap-player/` (HTML, CSS, **GSAP 3.15.1**, fondo WebGL2 y Canvas2D). Empaqueta tres tipografías locales para no depender de CDNs ni red externa: `Rubik` (`Rubik[wght].ttf`, variable 300–900), `Inter` (`inter_regular.ttf`, `inter_medium.ttf`, `inter_semibold.ttf`, `inter_bold.ttf`) y `Nunito` (`nunito-900-latin.woff2`, `nunito-900-latin-ext.woff2`).

- **Empaquetado (`scripts/build-recap-player.mjs`, `npm run build:recap`):** genera con esbuild un bundle IIFE minificado con `index.html`, `recap-player.js`, `recap-player.css`, `NOTICE-recap.txt` y `fonts/` (7 archivos). Valida tamaños no vacíos y rechaza URLs externas salvo namespaces W3C (`http://www.w3.org/2000/svg`, `http://www.w3.org/1999/xhtml`), `https://recap.openfy.local` y el literal estático `https://gsap.com` del aviso interno de GSAP.
- **Protocolo `RecapBridge` v1 (`RECAP_BRIDGE_PROTOCOL = 1`):** definido en `recap-player/src/bridge/protocol.ts` y fijado por `tests/fixtures/recap-bridge-contract.json` (`protocolVersion: 1`, `summary` completo de 14 escenas, 13 mensajes `hostToPlayer` y 9 `playerToHost`). Exige nulos explícitos en campos nullable (`item: null` en C#, `encodeNil` en Swift y `compactNumber` en `safeArea` en Kotlin).
- **Portadas de mismo origen sin *CORS taint*:** los clientes nativos proxifican las portadas desde el propio origen virtual del reproductor (`/artwork?src=...&size=...` bajo `https://recap.openfy.local/` en Windows y Android, o `openfy-recap://app/` en iOS), validando rutas locales contra *path traversal* y aplicando allowlist HTTPS para hosts remotos (`ytimg.com`, `googleusercontent.com`, `ggpht.com`; `img.youtube.com` también en iOS). Así el canvas de compartir puede leer píxeles sin contaminación CORS.
- **Renderizador PNG compartido (`recap-player/src/share/card-renderer.ts`):** dibuja las historias en `1080 × 1920` px y el resumen en `1080 × 1350` px usando las fuentes embebidas y una sonda anti-taint que recurre a un degradado si una portada falla.

### Integración por plataforma

| Plataforma | Anfitrión de historias | Origen / bundle | Notas nativas |
| --- | --- | --- | --- |
| **Web/PWA** | `app/components/recap/RecapStoryModal.vue` (464 líneas) | *Inline* con `mountRecapPlayer` (sin `iframe`) | `RecapSummaryView.vue` reutiliza `recap-player/src/share/card-renderer.ts`; `app/lib/recap-format.ts` reexporta `recap-player/src/core/format.ts`. Eliminados `RecapSpotlight.vue` y `app/lib/recap-card.ts`. |
| **Windows** | `desktop/Openfy.Windows/Views/RecapWebViewHost.cs` (`MainWindow.Recap.cs`, 106 líneas) | `WebView2` efímero (Windows App SDK 2.6.5), `Assets/RecapPlayer/`, `https://recap.openfy.local/` | Instanciado solo al abrir Recap (`webView.Close()` al cerrar), carpeta de datos aislada `<stateDir>/recap-webview`, `Openfy.Core/RecapBridge.cs`, `/motion` por loopback con `Range`, `FileSavePicker` para PNG, `MainWindow.RecapCheck.cs` (`--recap-check`) y `Audio/RecapAudioPlayer.cs`. |
| **Android** | `android/app/src/main/java/app/openfy/android/ui/RecapStoryOverlay.kt` (450 líneas) | `WebView` (`LAYER_TYPE_HARDWARE`), `assets/recap-player/` (`:app:buildRecapPlayer`), `https://recap.openfy.local/` | Servido por `recap/RecapWebAssetHandler.kt` sin red externa directa; `RecapBridge.kt`, `RecapShareSheet.kt` (`FileProvider` reutilizando `${applicationId}.updates`) y `RecapAudioPlayer.kt`. Eliminados `RecapSpotlight.kt` y `RecapShareRenderer.kt`. |
| **iOS** | `ios/Openfy/Recap/RecapStoryView.swift` (467 líneas) | `WKWebView` (`RecapWebView.swift`) + `WKURLSchemeHandler` (`RecapSchemeHandler.swift`), `ios/build/recap-player/`, `openfy-recap://app/` | Bundle generado en `.github/workflows/ios.yml` con `scripts/build-recap-player.mjs`; `RecapBridge.swift`, `UIActivityViewController` para PNG y `RecapAudioPlayer.swift`. Eliminados `RecapSpotlight.swift` y `RecapShare.swift`. |

En las cuatro plataformas el cálculo de `RecapSummary`, las tarjetas de Inicio, las pantallas de lista/resumen y `RecapAudioPlayer` permanecen nativos.

## Web/PWA

- **`/recap`** lista las temporadas disponibles. **`/recap/<id>`** muestra el resumen de una temporada.
- **Historias:** en este orden, `intro`, `minutes`, `topTrack`, `topTracks`, `topArtist`, `topArtists`, `topAlbum`, `topAlbums`, `topGenres`, `hour`, `weekday`, `streak`, `discoveries` y `summary`. Las historias se abren solas cuando hay un resumen sin ver. Las historias de fuentes (local frente a YouTube) y «De dónde vino tu música» se han quitado.
- **Controles:** tocar el tercio izquierdo retrocede, el derecho avanza. Mantener pulsado o ocultar la pestaña pausa. Con teclado: ← → para moverse, Espacio para pausar, M para silenciar y Esc para cerrar. Cada pantalla dura unos 6 s. Con movimiento reducido no hay avance automático.
- **Audio por historia:** `app/composables/useRecapAudio.ts` reproduce unos 20 s de la canción de cada historia, desde el 35 % de su duración, con fundidos de entrada (600 ms) y salida (400 ms). Al abrir una historia pausa el reproductor principal y, al cerrar, lo reanuda (fundido de 200 ms). El botón silencia; el estado se guarda en `localStorage` con la clave `openfy-recap-muted`. Esta reproducción nunca se registra en la telemetría.
- **Escenas y movimiento:** `RecapStoryModal.vue` monta `recap-player/src/engine/director.ts` (GSAP con `gsap.matchMedia`, fondo WebGL2 con respaldo CSS y estados finales deterministas con movimiento reducido). La portada animada (motion art) solo se solicita en `topTrack` y `topAlbum` cuando está permitida por el anfitrión y sin movimiento reducido.
- **Compartir:** usa `recap-player/src/share/card-renderer.ts` (1080 × 1920 px para pantallas, 1080 × 1350 px para el resumen). En iPhone se usa Web Share con archivos; en otros navegadores se descarga el PNG. Si una portada de otro origen no permite dibujarse, se usa un degradado.
- **Accesos:**
  - Una tarjeta en la primera posición de «Sugerencias para ti» en Inicio. Aparece durante todo diciembre para la temporada del año en curso (días de escucha en `America/Mexico_City`). Tiene el tamaño de una tarjeta de sugerencia, no es un banner (ver [home-design.md](../general/home-design.md)).
  - El estado «visto» solo cambia la variante de la tarjeta («Volver a ver»); la tarjeta no desaparece.
  - Un enlace «Tu resumen» en la cabecera de «Más escuchadas».
  - No hay elemento en la barra lateral.

## Estado visto y offline

- El estado «visto» es por dispositivo, en `localStorage` con la clave `openfy-recap-seen`. Guarda solo los ids de período (por ejemplo `2026`). Las entradas antiguas con `~partial` no coinciden con ningún período y se ignoran.
- Sin conexión, la PWA conserva en IndexedDB las instantáneas `recap-periods` (lista) y `recap:<id>` (cada resumen visto o consultado).

## Pruebas

- `tests/unit/recap.test.ts`: reglas puras de `shared/utils/recap.ts` y fixture `recap-contract.json`.
- `tests/unit/recap-player.test.ts`: protocolo `RecapBridge` v1 (`recap-bridge-contract.json`), i18n (`es-MX`/`en-US`), anuncios de escena, `buildStorySlides`, `contiguousTrackDwellMs` y salida de `scripts/build-recap-player.mjs`.
- `tests/unit/recap-api.test.ts`: rutas `/api/recap`, códigos 400 y 404, caché y fotos de artista.
- `tests/unit/recap-audio.test.ts`: fragmento de audio de cada historia (fundidos, pausa y reanudación del reproductor principal).
- `tests/e2e/recap.spec.ts`: recorridos E2E de la experiencia web (Chromium y Mobile WebKit), comprobando el montaje visible de `.recap-cinema-root`.
- `desktop/Openfy.Tests/RecapTests.cs`: xUnit contra `recap-contract.json` y `recap-bridge-contract.json` (`item: null`, opcionales omitidos frente a nulos explícitos y rechazos de tipos/protocolo).
- `--recap-check` (`desktop/Openfy.Windows/Views/MainWindow.RecapCheck.cs`): captura Inicio (nuevo/visto) y diapositivas del `WebView2` con `CapturePreviewPngAsync`, verifica persistencia de `seen` y escribe `recap-check.json`.
- `android/app/src/test/java/app/openfy/android/RecapContractTest.kt`: pruebas unitarias JVM sobre `recap-contract.json`, `recap-bridge-contract.json`, normalización `portable → local`, escaping JS, sanitización PNG y allowlist de hosts/rutas.
- `android/app/src/androidTest/java/app/openfy/android/RecapQaTest.kt`: prueba instrumentada sobre `WebView` (mute, recorrido de 13 diapositivas vía `seekSlide`, capturas y cierre).
- `ios/OpenfyTests/RecapContractTests.swift`: pruebas XCTest sobre `recap-contract.json`, round-trip de `recap-bridge-contract.json`, rechazo de claves nullable faltantes y validación de `RecapSchemeHandler` (ejecución en macOS CI).

## Pendientes

- **Compilación y pruebas Xcode en CI macOS:** validar Swift (`SWIFT_STRICT_CONCURRENCY: targeted`), `RecapContractTests` y las capturas de `RecapStoryView` mediante `.github/workflows/ios.yml`.
- **iPhone físico:** comprobar `WKWebView`, la hoja nativa de compartir PNG, la pausa con la pantalla bloqueada y el funcionamiento sin conexión en hardware real. Las pruebas de simulador y WebKit emulado no sustituyen esa comprobación.
- **Android en emulador/teléfono ARM64:** ejecutar `RecapQaTest` y validar `WebView` acelerado por hardware, audio y compartir PNG en dispositivo real (la tarea `:app:buildRecapPlayer` ya empaqueta `assets/recap-player/` en `app-debug.apk`).
- **Windows `--recap-check` en vivo:** ejecutar la captura automatizada sobre `WebView2` con una biblioteca temporal sembrada para la temporada 2026.
- **Motion Art en Android e iOS:** en Android `MotionRepository` almacena HLS (`.m3u8`/spans `.v3.exo`) en Media3 `SimpleCache` y no archivos MP4 independientes, por lo que `/motion?key=...` y `requestMotionArt` responden `404`/`url = null` cuando no hay archivo suelto en caché; en iOS `capabilities.motionArt` está fijado en `false` y `requestMotionArt` responde `url: nil`.
