# Big Picture Vídeo: memoria, cola «Resolver visibles» y correcciones colaterales (2026-12-08)

> **Categoría:** Registro técnico y decisiones (`specs/`) | **Plataformas:** Compartido, Web/PWA, Windows y Android | **Tipo:** Diagnóstico, decisiones y verificación | **Estado:** Implementado (pendientes: confirmación en iPhone físico y revisión de trabajo previo del propietario) | **Commits:** `437e2ea`, `ec23067`, `1d36264`, `04ee135`

Registro fechado de la investigación y correcciones realizadas el 8 de diciembre de 2026 sobre el escenario de vídeo de Big Picture, la cola «A continuación» y los fallos colaterales detectados durante la sesión.

## 1. Problemas investigados

1. **Fuga de memoria en Big Picture Vídeo (Windows):** el propietario reportó con una cola de 378 canciones pendientes un consumo en el Administrador de tareas de ~178 MB en Inicio, ~195 MB en Big Picture Canción y ~1 264 MB al entrar a Big Picture Vídeo, creciendo en cada pulsación de «Siguiente».
2. **Tarjetas de la cola marcadas como «Solo audio»:** solo se resolvían la pista actual y la siguiente; el resto de canciones de YouTube aparecían con la insignia «Solo audio» antes de comprobar si tenían videoclip.
3. **Bloqueo del panel de letras (ventana principal de Windows):** al abrir «Letras» durante la reproducción, la ventana principal dejaba de responder (~1 núcleo lógico al 100 %) durante ~107 s hasta el siguiente cambio de pista.
4. **Telemetría de escucha rechazada en Windows:** `POST /api/telemetry/listening` respondía HTTP `400` (`invalid_union`) cada ~10 s, bloqueando la sincronización de todas las sesiones pendientes.
5. **Parpadeo en la cola de vídeo de la PWA (iPhone, escenario girado):** al desplazar la cola en `.picture-turned`, desaparecían simultáneamente la portada y la etiqueta «Solo audio» de tarjetas ya resueltas, dejando visible solo el fondo desenfocado y la pastilla de duración.

## 2. Evidencia recopilada

- **Fuga en Windows:** la inspección de `PlayerWindow.Video.cs` y `Ui.cs` confirmó 8–14 reconstrucciones completas de `videoQueueGrid` por cambio de pista (suscripción duplicada a `VideoChanged` + llamadas incondicionales desde `UpdateVideoStage`, `Title`/`Artist`, `QueueChanged` y cada `DidSizeChange`), liberación con `permanent: false` (reteniendo `TrackArtwork` y `StateBrushes`), omisión de `Viewbox.Child` en `Ui.ReleaseTree` y creación sin caché de `BitmapImage` sin limpiar `image.Source = null`. Tras el arreglo, la medición en la aplicación instalada con `OPENFY_MEMORY_TRACE=1` durante **25 cambios de pista** mostró entrada a vídeo en ~454 MB (antes ~1,26 GB), heap administrado tras GC completo plano en **~13 MB**, y memoria privada subiendo hasta ~700 MB y bajando por sí sola a ~590 MB con saltos correlacionados a cambios de resolución (`1920×816`, `1920×1012`, `1280×720`) — cachés acotadas del decodificador nativo y Direct3D, no una fuga.
- **Letras en ventana principal:** los logs de sesión (`native.jsonl` / `backend.jsonl`) mostraron `POST /api/lyrics/resolve` respondiendo `200` en 17–20 ms seguido de un hueco de 107 s sin actividad HTTP y `Responding = False` (~10,25 s de CPU en 10 s, working set +45 MB/10 s) hasta el cambio de pista. La causa fue `ScrollSideLyricsTo` reencolándose en `DispatcherQueuePriority.Normal` mientras `ViewportHeight <= 0 || target.ActualHeight <= 0`, provocando inanición del pase de diseño de XAML.
- **Telemetría 400:** `backend.jsonl` registró el rechazo de Zod por `context.kind = "video"` emitido por tarjetas de vídeo en `MainWindow.Search.cs`; al validarse el lote atómicamente, las sesiones persistidas en `listening.json` impedían sincronizar cualquier sesión posterior.
- **Parpadeo en PWA (iPhone):** los fotogramas del vídeo del propietario mostraron `.video-queue-backdrop` visible sin `<AlbumCover>` (imposible por plantilla Vue, por tanto oclusión de composición en WebKit). Playwright `mobile-webkit` en `.picture-turned` confirmó que `:root .album-cover` (`position: relative`) pisaba a `.video-queue-audio-cover` (`position: absolute`) y que las capas compartían `z-index: auto` sin `isolation: isolate`.

## 3. Decisiones tomadas

- **«Resolver visibles» en las tres plataformas (elección del propietario, 2026-12-08):** las tarjetas de la cola de vídeo siguen el contrato compartido `tests/fixtures/music-video-contract.json` → `queueCard` (`video` / `pending` / `audio`, 13 casos). `pending` muestra la composición de audio sin la etiqueta «Solo audio», sin spinner ni texto nuevo. La resolución perezosa cubre el viewport más una fila, con cola FIFO, máximo 2 resoluciones concurrentes y descarte de elementos pendientes que salen de vista.
- **Revisión 2 del contrato `queueCard`:** una portada de `i.ytimg.com` por sí sola no clasifica la tarjeta como `video`; la comprobación de miniatura de vídeo se limita estrictamente al host `i.ytimg.com`; un *miss* caducado sigue contando como `resolved` para la presentación (evitando parpadeo `audio` → `pending`) y se reintenta como máximo una vez por TTL de 5 minutos al volver a ser visible. En web, `UGC` deja de tratarse como vídeo propio, alineándose con el servidor y `IsSelfVideo`.
- **Normalización nativa de telemetría:** se mantiene el contrato compartido de cinco contextos (`song`, `favorites`, `playlist`, `album`, `artist`). Las tarjetas de vídeo en búsqueda envían `"song"` y `ListeningContext.Normalize` convierte el valor heredado `"video"` → `"song"` al cargar, acumular y enviar para no perder sesiones encoladas en `listening.json`.
- **Conservación de `loading="lazy"` en la cola web:** decisión del orquestador; como la PWA renderiza todas las tarjetas de la cola, retirar `loading="lazy"` descargaría todas las miniaturas de golpe.
- **Método de trabajo:** orquestación por fases con Haiku para exploración y QA, Gemini Neon (medium) para implementación y Opus para revisiones en frío, con una ronda de corrección por fase.

## 4. Cambios por plataforma

| Commit | Alcance | Resumen de cambios |
|---|---|---|
| `437e2ea` | Compartido y contratos | Contrato `queueCard` (13 casos) en `tests/fixtures/music-video-contract.json`, `video-scroll-contract.json`, `queueCardState` en `shared/utils/music-video.ts`, actualización de `shared/utils/queue-drawer.ts` (sin `UGC` propio, host `i.ytimg.com`), `shared/utils/video-scroll.ts`, búsqueda de vídeo solo por artistas en `server/utils/youtube-video.ts` y documentación de `OPENFY_MEMORY_TRACE=1` en `docs/system/session-diagnostics.md`. |
| `ec23067` | Web / PWA | Resolución perezosa de visibles en `app/stores/player.ts` y `app/components/BigPictureVideoQueue.vue` (`IntersectionObserver` con margen `280px` e histéresis de poda de 1 s, `broken` por `videoId`, `isolation: isolate` y `z-index` explícitos en `.picture-turned`, conservando `loading="lazy"`), pruebas E2E en `tests/e2e/big-picture-queue.spec.ts`; incluye también trabajo previo sin confirmar del propietario (ver sección 6). |
| `1d36264` | Windows nativo | Firma rápida (`VideoScroll.QueueSignature`), reutilización por clave (`PlanQueueReuse`), realización en lotes de 24, liberación con `Ui.ReleaseTree(..., permanent: true)` (sin `ClearDetached` sobre tarjetas vivas), `Viewbox` en `ReleaseTree`/`ClearDetached`, iconos con guarda de `Tag`, «Resolver visibles» y `QueueCardState` en `MusicVideo.cs` / `MainViewModel.Video.cs` / `PlayerWindow.Video.cs`, `MemoryTrace.cs` (`OPENFY_MEMORY_TRACE=1`), corrección de `ScrollSideLyricsTo` con `LayoutUpdated` único en `MainWindow.cs` y normalización `ListeningContext.Normalize` + `"song"` en `MainWindow.Search.cs` / `Listening.cs`. |
| `04ee135` | Android nativo | `MusicVideoSync.queueCardState`, resolución perezosa de visibles (+1 fila, FIFO, máx. 2 concurrentes, manejo seguro de misses caducados y caché de `videoTypeOf`) en `VideoModeStore.kt`, `OpenfyViewModel.kt` y `MusicVideoStage.kt`, más pruebas de contrato y concurrencia en `MusicVideoContractTest.kt` y `VideoScrollContractTest.kt`. |

## 5. Verificación realizada

- **Web / Compartido** (Node privado `v22.22.3` de `.openfy-runtime.json`):
  - `npm run typecheck`: correcto.
  - `npm test`: **911 pruebas superadas** (60 archivos, incluidos los 13 casos de `queueCard` y `queue-drawer`).
  - `npm run build`: compilación de producción Nuxt/Nitro correcta.
  - `npx playwright test tests/e2e/big-picture-queue.spec.ts`: **7 superadas** (`3 chromium`, `4 mobile-webkit`, incluida la prueba de capas y estabilidad en `.picture-turned`), 1 omitida (solo móvil).
- **Windows nativo** (SDK privado de `.NET`):
  - `dotnet build desktop/Openfy.Windows -c Release`: correcto (0 advertencias, 0 errores).
  - `dotnet test desktop/Openfy.Tests -c Release`: **505 superadas**, 0 fallidas, 0 omitidas (cubre `VideoScrollTests`, `MusicVideoTests` con los 13 casos de `queueCard` y 8 de `IsVideoThumbnailUrl`, y `ListeningTests` con normalización de `"video"`).
  - Medición en aplicación instalada con `OPENFY_MEMORY_TRACE=1` a lo largo de 25 cambios de pista (ver [big-picture-video-memoria.md](../../platforms/windows/big-picture-video-memoria.md#resultados-antes-vs-después)).
- **Android nativo** (`ANDROID_HOME=D:\SDK`):
  - `.\gradlew.bat :app:testDebugUnitTest --tests "app.openfy.android.MusicVideoContractTest"`: correcto (13 casos de `queueCard`, concurrencia/FIFO/dedupe/misses caducados y host `i.ytimg.com`).
  - `.\gradlew.bat :app:compileDebugKotlin`: correcto.

## 6. Puntos abiertos

1. **Confirmación en iPhone físico (parpadeo en escenario girado):** pendiente comprobar en un iPhone físico con la PWA instalada que las tarjetas de la cola en `.picture-turned` ya no parpadean al desplazar; las ejecuciones WebKit emuladas no la sustituyen.
2. **Confirmación del propietario sobre cambios previos incluidos en los commits:** los commits integran trabajo previo sin confirmar del propietario que estaba en el espacio de trabajo (avances de modo vídeo, actualización de dependencias `@vite-pwa/nuxt` 2 y `sharp` 0.35, y la retirada de `explicitVideoId`/`hasLocalCopy`, que revierte el commit `fe52dd4` «Local first»). Queda pendiente confirmar si la reversión de «Local first» es intencionada.
3. **Optimización opcional de *render target* en Windows (no aplicada):** usar un *render target* de vídeo de tamaño fijo en `MusicVideoSurface` para evitar recrearlo al cambiar de resolución (`1920×816`, `1920×1012`, `1280×720`).
