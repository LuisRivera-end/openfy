# Tu resumen

> **Categoría:** Sistema general · Resúmenes de escucha | **Plataformas:** Backend, Web/PWA (Windows y Android pendientes) | **Tipo:** Reglas, API y validación | **Estado:** Vigente (pendiente iPhone físico) | **Código:** `shared/utils/recap.ts`, `server/utils/recap.ts`, `server/api/recap/`, `shared/types/recap.ts`, `app/pages/recap/[[period]].vue`, `app/components/recap/`, `app/composables/useRecapAudio.ts`, `app/stores/recap.ts`, `app/lib/recap-card.ts`, `app/lib/recap-format.ts`, `app/assets/recap.css`

## Qué es

«Tu resumen» es el resumen anual de la escucha, al estilo de los retrospectivos de fin de año. Muestra cuánto escuchaste, qué canciones, artistas, álbumes y géneros dominaron, a qué hora y qué día de la semana sueles escuchar, tu racha más larga y los descubrimientos del período. Se presenta como una historia de hasta catorce pantallas y como una página de resumen con una imagen para compartir.

Se calcula bajo demanda a partir de `listening_sessions`, así que no añade tablas ni migraciones: `PRAGMA user_version` sigue en 9. La API sigue calculando también los meses, pero la interfaz no los muestra. La primera fase es solo web/PWA; Windows y Android consumirán la misma API más adelante.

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

Las fixtures de `tests/fixtures/recap-contract.json` fijan estas reglas. Hoy las ejecuta Vitest; cuando se porten a .NET, las ejecutará también xUnit.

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

## Web/PWA

- **`/recap`** lista las temporadas disponibles. **`/recap/<id>`** muestra el resumen de una temporada.
- **Historias:** en este orden, `intro`, `minutes`, `topTrack`, `topTracks`, `topArtist`, `topArtists`, `topAlbum`, `topAlbums`, `topGenres`, `hour`, `weekday`, `streak`, `discoveries` y `summary`. Las historias se abren solas cuando hay un resumen sin ver. Las historias de fuentes (local frente a YouTube) y «De dónde vino tu música» se han quitado.
- **Controles:** tocar el tercio izquierdo retrocede, el derecho avanza. Mantener pulsado o ocultar la pestaña pausa. Con teclado: ← → para moverse, Espacio para pausar y Esc para cerrar. Cada pantalla dura unos 6 s. Con movimiento reducido no hay avance automático.
- **Audio por historia:** `app/composables/useRecapAudio.ts` reproduce unos 20 s de la canción de cada historia, desde el 35 % de su duración, con fundidos de entrada (600 ms) y salida (400 ms). Al abrir una historia pausa el reproductor principal y, al cerrar, lo reanuda (fundido de 200 ms). El botón silencia; el estado se guarda en `localStorage` con la clave `openfy-recap-muted`. Esta reproducción nunca se registra en la telemetría.
- **Historia final (`RecapSpotlight`):** animada con GSAP (`gsap.matchMedia`). La portada animada (motion art) y el fondo `AmbientCanvas` de Big Picture solo se activan en la pantalla final, cuando la animación ha terminado. Con movimiento reducido se muestra directamente el estado final.
- **Compartir:** cada pantalla se dibuja en un canvas 2D de 1080 × 1920 px (el resumen, de 1080 × 1350 px). En iPhone se usa Web Share con archivos; en otros navegadores se descarga el PNG. Si una portada de otro origen no permite dibujarse, se usa un degradado.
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
- `tests/unit/recap-api.test.ts`: rutas `/api/recap`, códigos 400 y 404, caché y fotos de artista.
- `tests/unit/recap-audio.test.ts`: fragmento de audio de cada historia (fundidos, pausa y reanudación del reproductor principal).
- `tests/e2e/recap.spec.ts`: recorridos E2E de la experiencia web.

## Pendientes

- **Windows y Android:** consumirán la misma API en una fase posterior. Hasta entonces no tienen resumen ni accesos.
- **iPhone físico:** la experiencia de compartir con la hoja nativa, la pausa con la pantalla bloqueada y el funcionamiento sin conexión deben comprobarse en un iPhone real. Las pruebas de WebKit emulado no sustituyen esa comprobación.
