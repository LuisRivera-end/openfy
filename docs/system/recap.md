# Tu resumen

> **Categoría:** Sistema general · Resúmenes de escucha | **Plataformas:** Backend, Web/PWA (Windows y Android pendientes) | **Tipo:** Reglas, API y validación | **Estado:** Vigente (pendiente iPhone físico) | **Código:** `shared/utils/recap.ts`, `server/utils/recap.ts`, `server/api/recap/`, `shared/types/recap.ts`, `app/pages/recap/[[period]].vue`, `app/components/recap/`, `app/stores/recap.ts`, `app/lib/recap-card.ts`, `app/lib/recap-format.ts`, `app/assets/recap.css`

## Qué es

«Tu resumen» es un resumen mensual y anual de la escucha, al estilo de los retrospectivos de fin de año. Muestra cuánto escuchaste, qué canciones, artistas, álbumes y géneros dominaron, a qué hora y qué día de la semana sueles escuchar, tu racha más larga y los descubrimientos del período. Se presenta como una historia de hasta trece pantallas y como una página de resumen con una imagen para compartir.

Se calcula bajo demanda a partir de `listening_sessions`, así que no añade tablas ni migraciones: `PRAGMA user_version` sigue en 9. La primera fase es solo web/PWA; Windows y Android consumirán la misma API más adelante.

## Reglas

- **Días:** los días naturales se delimitan en `America/Mexico_City`, igual que las estadísticas de [telemetry.md](telemetry.md).
- **Disponibilidad:** un mes está disponible cuando ha cerrado. Un año aparece desde el 1 de diciembre (parcial) y pasa a final después del 31 de diciembre.
- **Parcial:** un período es parcial mientras no ha cerrado, y también cuando los datos empiezan después del inicio del período (el historial no cubre todo el período).
- **Umbral:** un período solo tiene resumen si cumple al menos 3 días activos, 30 minutos de escucha y 5 canciones distintas.
- **Reproducciones:** cuentan las sesiones cuya calificación (regla del 90 %) cae dentro del período.
- **Horas:** los minutos de cada sesión dentro del período se acreditan a la hora local en que empezó la sesión. El error queda dentro de una canción.
- **Días de la semana:** 0 es domingo.
- **Racha:** la racha más larga son días activos consecutivos, recortados al período.
- **Descubrimientos:** canciones y artistas cuyo primer día de escucha de todo el historial cae en el período. Se ocultan en el primer mes de historial (cuando `dataFrom` es igual o posterior al inicio del período), porque todo sería «nuevo».
- **Ranking:** empates por minutos, después reproducciones, nombre y clave.
- **Artistas:** en canciones con varios artistas, cada uno se acredita por separado.
- **Álbumes:** se agrupan por `albumId` o, si falta, por `álbum|primer artista`. Cada grupo usa la portada de su mejor canción.

Las fixtures de `tests/fixtures/recap-contract.json` fijan estas reglas. Hoy las ejecuta Vitest; cuando se porten a .NET, las ejecutará también xUnit.

## API

| Ruta | Respuesta |
| --- | --- |
| `GET /api/recap` | `{ periods: [{ id, kind, partial, listenedMs, activeDays }] }`, del período más reciente al más antiguo. |
| `GET /api/recap/:period` | `RecapSummary` (`shared/types/recap.ts`). `period` es `YYYY-MM` o `YYYY`. |

- Un período sin resumen responde 404 con «Aún no hay resumen para este período.».
- Un identificador mal formado responde 400.
- El resultado se guarda en caché en memoria. La clave incluye la generación de escucha (que sube en `ingestListening`), el día local y un tramo de diez minutos. Una escucha nueva invalida el resumen sin esperar al tramo.

## Web/PWA

- **`/recap`** lista los períodos disponibles. **`/recap/<id>`** muestra el resumen de un período.
- **Historias:** las trece pantallas son introducción, minutos, canción principal, cinco canciones principales, artistas, álbumes, géneros, hora favorita, día de la semana, racha y día más intenso, descubrimientos, fuentes (local frente a YouTube) y cierre. Las historias se abren solas cuando hay un resumen sin ver.
- **Controles:** tocar el tercio izquierdo retrocede, el derecho avanza. Mantener pulsado o ocultar la pestaña pausa. Con teclado: ← → para moverse, Espacio para pausar y Esc para cerrar. Cada pantalla dura unos 6 s. Con movimiento reducido no hay avance automático.
- **Compartir:** cada pantalla se dibuja en un canvas 2D de 1080 × 1920 px (el resumen, de 1080 × 1350 px). En iPhone se usa Web Share con archivos; en otros navegadores se descarga el PNG. Si una portada de otro origen no permite dibujarse, se usa un degradado.
- **Accesos:**
  - Una tarjeta en la primera posición de «Sugerencias para ti» en Inicio. Solo aparece para el mes cerrado en los últimos 35 días o para el año (del 1 de diciembre al 31 de enero), y mientras no esté visto. Tiene el tamaño de una tarjeta de sugerencia, no es un banner (ver [home-design.md](../general/home-design.md)).
  - Un enlace «Tu resumen» en la cabecera de «Más escuchadas».
  - No hay elemento en la barra lateral.

## Estado visto y offline

- El estado de «visto» es por dispositivo, en `localStorage` con la clave `openfy-recap-seen`. Un año parcial se guarda como `<año>~partial`, para que el resumen final vuelva a contar como no visto.
- Sin conexión, la PWA conserva en IndexedDB las instantáneas `recap-periods` (lista) y `recap:<id>` (cada resumen visto o consultado).

## Pruebas

- `tests/unit/recap.test.ts`: reglas puras de `shared/utils/recap.ts` y fixture `recap-contract.json`.
- `tests/unit/recap-api.test.ts`: rutas `/api/recap`, códigos 400 y 404, y caché.
- `tests/e2e/recap.spec.ts`: recorridos E2E de la experiencia web.

## Pendientes

- **Windows y Android:** consumirán la misma API en una fase posterior. Hasta entonces no tienen resumen ni accesos.
- **iPhone físico:** la experiencia de compartir con la hoja nativa, la pausa con la pantalla bloqueada y el funcionamiento sin conexión deben comprobarse en un iPhone real. Las pruebas de WebKit emulado no sustituyen esa comprobación.
