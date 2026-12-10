# Modelo de memoria del escenario de vídeo en Big Picture (Windows)

> **Categoría:** Plataforma · Windows | **Tipo:** Arquitectura de memoria, invariantes y medición | **Estado:** Vigente (2026-12-08) | **Código:** `desktop/Openfy.Windows/Views/PlayerWindow.Video.cs`, `desktop/Openfy.Windows/Views/Ui.cs`, `desktop/Openfy.Windows/Views/MainWindow.cs`, `desktop/Openfy.Core/VideoScroll.cs`, `desktop/Openfy.Windows/Services/MemoryTrace.cs`

Documenta la fuga de memoria reportada en el modo vídeo de Big Picture en Windows, las correcciones aplicadas en la cola 16:9, las invariantes que deben preservar los cambios futuros y el método de medición con `OPENFY_MEMORY_TRACE=1`.

## Problema original y causa raíz

El 8 de diciembre de 2026 se reportó un crecimiento severo de memoria en el modo vídeo de Big Picture en Windows con una cola de 378 canciones pendientes. En el Administrador de tareas:

- **Inicio:** ~178 MB.
- **Big Picture (modo Canción):** ~195 MB.
- **Big Picture (modo Vídeo):** ~1 264 MB al entrar, creciendo con cada pulsación de «Siguiente».

La inspección del código confirmó dos factores combinados en `desktop/Openfy.Windows/Views/PlayerWindow.Video.cs` y `desktop/Openfy.Windows/Views/Ui.cs`:

1. **Reconstrucción masiva sin virtualización (8–14× por cambio de pista):**
   - La rejilla de cola 16:9 (`videoQueueGrid`) no era virtualizada y `UpdateVideoStage()` llamaba incondicionalmente a `UpdateVideoQueuePanel()`.
   - `model.VideoChanged` estaba suscrito dos veces (`PlayerWindow.cs` vía `SyncVideoStage` y un delegado duplicado en `PlayerWindow.Video.cs`).
   - Cada cambio de pista disparaba `UpdateVideoQueuePanel()` desde `Title`/`Artist`, `VideoChanged` (duplicado), `Current`, `QueueChanged` y cada evento de redimensionado (`DidSizeChange`), multiplicando la creación de controles y descargas/decodificaciones `BitmapImage` (480 px) por cada tarjeta de la cola.
2. **Liberación incompleta de tarjetas descartadas:**
   - Las tarjetas se liberaban con `Ui.ReleaseTree(videoQueueGrid)` usando `permanent: false`, lo que omitía `TrackArtwork.Release()` y `StateBrushes.Release(control)`.
   - `Ui.ReleaseTree` no recorría `Viewbox.Child`, dejando intactos los `TrackArtwork` envueltos en `Viewbox` cuando la cola aún no se había medido.
   - Los `Image` de miniaturas no limpiaban `image.Source = null` al liberarse y los manejadores `MenuFlyoutItem.Click` del menú contextual de tarjeta no se desuscribían al cerrarse.

## Solución aplicada

- **Eliminación de disparos redundantes:** se retiró la suscripción duplicada a `model.VideoChanged` y se añadió el camino rápido por firma (`VideoScroll.QueueSignature`) que redimensiona en sitio los marcos existentes cuando ni las columnas ni las claves de fila han cambiado.
- **Reutilización por clave de fila:** `VideoScroll.PlanQueueReuse` (con desambiguación de ocurrencias) conserva y recoloca en el `Grid` las tarjetas que siguen presentes en la ventana realizada, construyendo únicamente las nuevas y liberando solo las descartadas.
- **Realización incremental por lotes:** la rejilla realiza tarjetas en lotes de **24** (`VideoScroll.QueueBatchSize = 24`) y añade el siguiente lote cuando el desplazamiento se acerca a `1,5` alturas de viewport del final (`VideoScroll.QueuePrefetchViewports`), mostrando siempre el total real en el contador de cabecera.
- **Liberación permanente y completa:** las tarjetas descartadas y el desmontaje en `DisposeVideo()` llaman a `Ui.ReleaseTree(child, permanent: true)`; `Ui.ReleaseTree` y `Ui.ClearDetached` recorren ahora `Viewbox.Child`; `Ui.OnRelease` limpia `image.Source = null`; `ShowVideoQueueItemMenu` desuscribe los `Click` en `menu.Closed`.
- **Iconos y resolución de cola acotados:** `UpdateVideoPlaybackControls` y `UpdateVideoFullscreenButton` solo reconstruyen el icono cuando cambia su `Tag`, y la resolución perezosa de tarjetas visibles («Resolver visibles», ver [music-videos.md](../../system/music-videos.md#cola-de-vídeo-en-big-picture)) omite notificaciones `NotifyVideoChanged` de inicio para tarjetas que no son la pista actual.

## Invariantes que deben conservar los cambios futuros

Cualquier modificación en el escenario de vídeo o en paneles WinUI 3 debe respetar estas seis reglas:

1. **Camino rápido por firma con asignación diferida:** invalidar `videoQueueSignature = null` antes de mutar el `Grid` y asignar la nueva firma solo al completar sin excepciones, para que un error intermedio permita reintentar.
2. **Reutilización por clave sin capturar índices ni filas:** las clausuras de `BuildVideoQueueCard` (clic de reproducción y menú contextual) no deben capturar `upcomingIndex` ni `SongRow`; deben guardar únicamente `QueueId` (y `Key` de respaldo) y resolver el índice vigente en `model.Queue` / `model.Upcoming` en el momento del clic.
3. **Realización incremental en lotes de 24:** no materializar toda la cola de golpe en `videoQueueGrid`. El contador de cabecera refleja siempre `model.Upcoming.Count`.
4. **Liberación permanente de tarjetas descartadas:** usar siempre `Ui.ReleaseTree(child, permanent: true)`, mantener el recorrido de `Viewbox.Child` y limpiar `image.Source = null` al liberar miniaturas.
5. **Nunca llamar a `Ui.ClearDetached` sobre tarjetas con interacción viva:** vaciar el `ResourceDictionary` de los pinceles de estado mientras un botón está en `PointerOver` o `Pressed` lanza `COMException (0x800F0902)` (misma clase de fallo documentada en [performance-and-builds.md](performance-and-builds.md#salida-de-la-ficha-de-artista-en-windows-060-2026-11-21)). Para descartar tarjetas de la cola basta `Ui.ReleaseTree(child, permanent: true)` y retirar el hijo del panel.
6. **Nunca reencolar en `DispatcherQueuePriority.Normal` esperando mediciones de layout:** en WinUI 3, los callbacks de prioridad `Normal` se drenan antes del pase de diseño de XAML; reencolarse mientras `ViewportHeight <= 0` o `ActualHeight <= 0` provoca inanición del layout y deja el hilo de interfaz girando al 100 % de un núcleo lógico. Este fallo se corrigió en `MainWindow.ScrollSideLyricsTo` (bloqueaba la ventana principal ~107 s hasta el siguiente cambio de pista) sustituyendo el bucle `TryEnqueue` por una única suscripción a `LayoutUpdated` que se desuscribe al ejecutarse y en `ClearSideLyrics()`.

## Medición con `OPENFY_MEMORY_TRACE=1`

La instrumentación opcional `MemoryTrace` (`desktop/Openfy.Windows/Services/MemoryTrace.cs`) registra eventos `memory.sample` en `native.jsonl` al cambiar de pista (`track`, tras 3 s), cada 30 s (`timer`) y al entrar/salir del escenario de vídeo (`stage`), incluyendo una recogida completa de GC para separar heap administrado de memoria nativa/GPU. Cuando la variable no está definida tiene coste cero. Ver esquema completo en [session-diagnostics.md](../../system/session-diagnostics.md#traza-de-memoria-openfy_memory_trace1).

```powershell
$env:OPENFY_MEMORY_TRACE = "1"
# Arrancar la instalación o una prueba aislada con --state-dir
```

### Resultados (antes vs. después)

Medición posterior realizada sobre la aplicación instalada con `OPENFY_MEMORY_TRACE=1` a lo largo de **25 cambios de pista** en modo vídeo de Big Picture:

| Métrica / Escenario | Antes (Task Manager, 378 pendientes) | Después (instalada, `OPENFY_MEMORY_TRACE=1`, 25 cambios) |
|---|---|---|
| Inicio / Big Picture Canción | ~178 MB / ~195 MB | — (referencia sin vídeo: ~220–249 MB en sesión previa) |
| Entrada a Big Picture Vídeo | ~1 264 MB | **~454 MB** |
| Evolución tras múltiples «Siguiente» | Crecimiento continuo por cambio de pista | Subió hasta ~700 MB y bajó por sí sola a **~590 MB** |
| Heap administrado tras GC completo (`managedAfterGcMB`) | Crecimiento retenido por `TrackArtwork`/`StateBrushes` | **Plano en ~13 MB** |
| Correlación de saltos de memoria privada | Multiplicación de tarjetas y bitmaps de cola | Coincide con cambios de resolución del vídeo (`1920×816`, `1920×1012`, `1280×720`) |

**Interpretación:** el heap administrado permanece plano (~13 MB) y los incrementos de memoria privada durante los cambios de pista coinciden con cambios de resolución del flujo de vídeo, devolviendo memoria por sí solos (~700 MB → ~590 MB). Corresponde a cachés acotadas del decodificador nativo (Media Foundation) y Direct3D, no a una fuga de la aplicación.

## Optimización futura opcional (no aplicada)

`MusicVideoSurface` recrea su `CanvasRenderTarget` cuando cambia la resolución del vídeo (`1920×816`, `1920×1012`, `1280×720`). Usar un *render target* de tamaño fijo podría reducir los picos transitorios al alternar resoluciones; queda registrada como mejora opcional, no implementada en este ciclo.
