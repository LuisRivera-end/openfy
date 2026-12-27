# Tu resumen

> **Categoría:** Sistema general · Resúmenes de escucha | **Plataformas:** Backend, Web/PWA, Windows, Android, iOS | **Tipo:** Reglas, API y validación | **Estado:** Vigente desde 0.19.0

## Qué es

«Tu resumen» es el resumen anual de la escucha, al estilo de los retrospectivos de fin de año. Muestra cuánto escuchaste, qué canciones, artistas, álbumes y géneros dominaron, a qué hora y qué día de la semana sueles escuchar, tu racha más larga y los descubrimientos del período. Se presenta como una historia de hasta catorce pantallas y como una página de resumen con una imagen para compartir.

Se calcula bajo demanda a partir de `listening_sessions`, así que no añade tablas ni migraciones. La API sigue calculando también los meses, pero la interfaz no los muestra. Web/PWA, Windows, Android e iOS comparten el motor visual unificado `recap-player/` para las historias y la tarjeta PNG, mientras que el cálculo de `RecapSummary`, las tarjetas de Inicio, la vista de lista/resumen y `RecapAudioPlayer` siguen siendo nativos en cada plataforma.

## Reglas

- **Días:** los días naturales se delimitan en `America/Mexico_City`, igual que las estadísticas de [telemetry.md](telemetry.md).
- **Temporada:** `YYYY` cubre del 1 de diciembre de `YYYY-1` al 30 de noviembre de `YYYY`. Está disponible desde el 1 de diciembre de `YYYY`.
- **Excepción de 2026.** Se puede abrir desde el 1 de diciembre y sigue incorporando escuchas hasta el 23 de diciembre de 2026 inclusive, en hora de Ciudad de México. A las 00:00 del día 24 termina el período. La temporada 2027 conserva sus fechas habituales, del 1 de diciembre de 2026 al 30 de noviembre de 2027. Los 23 días compartidos cuentan una vez en cada temporada. El límite también se aplica a quienes empezaron a escuchar en diciembre.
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

- `withArtistPhotos` (`server/utils/recap.ts`) añade a los artistas principales su foto de YouTube Music y, si solo había nombre, su id. Nunca lanza error: si una búsqueda falla, el artista queda sin foto y la historia muestra sus iniciales. Las historias de artistas nunca sustituyen los retratos por portadas.
- Caché en memoria: los aciertos se conservan mientras dura el proceso (hasta 512 entradas); los fallos caducan a la hora.
- `OPENFY_ARTIST_PHOTOS=off` desactiva la búsqueda y devuelve el resumen sin cambios. Las pruebas la usan para no salir a la red.

## Reproductor compartido

El módulo «recap-player» dibuja las historias en Canvas 2D a 1080 × 1920 con GSAP. El reproductor y los archivos descargados comparten escenas y tipografías. La interfaz permite reproducir de principio a fin, saltar a una historia desde la lista, desplazar la barra de tiempo y descargar sin perder la posición. La compilación de esbuild incluye las fuentes Anton, Inter, Nunito y Rubik, además de sus licencias.

### Música y estadísticas

El resumen de cada usuario aporta los temas principales y una selección acotada de canciones escuchadas, con sus artistas, álbumes y géneros. El reproductor no incluye canciones ni datos de demostración.

- Las dos primeras historias usan fragmentos distintos de una canción de apertura. La tercera y cuarta reproducen el tema principal.
- Las historias de artistas eligen otro tema del artista principal cuando hay uno disponible. Las de álbumes usan una pista del álbum destacado. Las siguientes buscan música del género favorito y varían los temas según el historial.
- La historia 13 conserva el identificador `discoveries`. El campo opcional `highlight` lleva la canción ganadora, su portada, el intervalo y los recuentos. Suena esa canción incluso si queda fuera de los cinco primeros puestos. El cierre vuelve a la canción principal desde otro punto.
  - **Tu canción en bucle** tiene prioridad a partir de tres reproducciones válidas seguidas. Se ordenan las sesiones reales por hora de inicio. Si llegó a sonar otro tema, incluso brevemente, la racha termina. Gana la racha más larga y, en empate, la primera en alcanzar el récord. Los totales diarios por sí solos no prueban el orden.
  - **Tu mayor obsesión** compara las reproducciones de siete días con las de los siete anteriores. Las dos semanas deben caber en el historial de la temporada, sin contar días futuros. Gana el mayor aumento positivo. En empate se elige el mayor recuento reciente, luego el final más temprano y por último la clave de la canción. Si la primera sesión registrada duró entre 1 y menos de 30 segundos, fue anterior a la semana ganadora y no contó como reproducción, la animación muestra esa escucha breve.
  - Si no hay una racha ni un aumento comprobable, se mantienen los descubrimientos anuales cuando hay historial previo. En caso contrario se omite la historia.
- Cada cliente usa su reproductor de audio y las reglas locales de conexión y descargas. El mensaje «slideChanged» incluye la posición relativa del fragmento en milésimas y el desplazamiento en milisegundos dentro de la historia.

### Descargas

| Alcance | Archivo | Contenido |
| --- | --- | --- |
| Historia | PNG | Imagen final de 1080 × 1920 sin controles |
| Historia | GIF | Animación en bucle de 324 × 576 a 12 FPS, sin sonido |
| Historia | MP4 | Fragmento completo en 1080p con música |
| Recap | MP4 ligero | 720p a 60 FPS con música |
| Recap | MP4 equilibrado | 1080p a 60 FPS con música |

Con las 14 historias, el vídeo dura 104,75 s. El perfil equilibrado solicita 6,3 Mbps de vídeo y 160 kbps de audio, unos 85 MB estimados. El tamaño final depende del contenido y del codificador. WebCodecs genera fotogramas con tiempos explícitos y prioriza H.264 con AAC. Si el dispositivo no ofrece ese codificador, se intenta VP9 y, para el audio, Opus cuando falta AAC. Si el entorno solo ofrece grabación MP4 con MediaRecorder, se graba en tiempo real y la frecuencia efectiva depende del dispositivo. Si falta la música o el códec, se informa del problema y se mantienen disponibles los formatos de imagen.

El protocolo RecapBridge v1 admite «shareChunk» en bloques de 384 KiB con confirmación «shareResult». Cada bloque ocupa como máximo 524 288 caracteres en base64. Los clientes nativos validan el nombre y la posición de los bloques y limitan el archivo a 192 MiB. Las carátulas y los cortes de audio se solicitan al anfitrión mediante el origen del reproductor.

| Plataforma | Reproductor | Destino de la descarga |
| --- | --- | --- |
| Web/PWA | RecapStoryModal.vue | Descargas del navegador |
| Windows | RecapWebViewHost.cs y WebView2 | Selector de archivo |
| Android | RecapStoryOverlay.kt y WebView | Descargas mediante MediaStore |
| iOS | RecapStoryView.swift y WKWebView | «Guardar en Fotos» o «Compartir…» |

### Peticiones del reproductor en iOS

`RecapSchemeHandler` responde al reproductor en `openfy-recap://app/`: archivos incluidos, carátulas y cortes de audio. WebKit lo libera al cerrar la historia, y entonces se cancelan las descargas de carátulas pendientes.

- `URLSession` retiene su delegado hasta que se invalida. Por eso la sesión de carátulas se crea al abrir la historia y su delegado es un objeto aparte (`ArtworkRedirectGuard`), que solo decide qué redirecciones se siguen. El propio `RecapSchemeHandler` no debe ser el delegado, ni la sesión debe crearse al destruirlo.
- El trabajo en curso guarda su propia petición, no la dirección de memoria de la tarea de WebKit. WebKit puede reutilizar esa dirección, y una respuesta tardía no debe llegar a la petición siguiente.

### Exportación de iOS

Al preparar un MP4, el reproductor envía la clave de la canción, el punto de inicio y la duración de cada historia al origen local de Openfy. La app conserva los cortes de audio en orden y los vincula al identificador de esa exportación. Silenciar la vista previa no afecta a la música del archivo. Para las canciones en línea se mantienen los mismos límites de red que en la reproducción del Recap.

WebKit genera el vídeo y AVFoundation mezcla los cortes con fundidos de entrada y salida. La app incorpora la pista AAC al MP4 sin volver a codificar el vídeo y comprueba la duración y la señal de audio de cada historia. Si falta un corte o hay una historia sin sonido, la exportación avisa del problema antes de ofrecer el archivo.

Después de preparar un PNG, un GIF o un MP4 puedes elegir «Guardar en Fotos» o «Compartir…». Solo al guardar se solicita permiso para añadir contenido a Fotos. Si se deniega el permiso, se puede compartir el mismo archivo sin repetir la exportación.

## Web/PWA

- **`/recap`** lista las temporadas disponibles. **`/recap/<id>`** muestra el resumen de una temporada.
- **Historias:** en este orden, `intro`, `minutes`, `topTrack`, `topTracks`, `topArtist`, `topArtists`, `topAlbum`, `topAlbums`, `topGenres`, `hour`, `weekday`, `streak`, `discoveries` y `summary`. Las historias se abren solas cuando hay un resumen sin ver. Las historias de fuentes (local frente a YouTube) y «De dónde vino tu música» se han quitado.
- **Controles:** tocar el tercio izquierdo retrocede, el derecho avanza. Mantener pulsado o ocultar la pestaña pausa. Con teclado: ← → para moverse, Espacio para pausar, M para silenciar y Esc para cerrar. Las historias duran de 5 a 10,9 s. Con movimiento reducido se presenta la composición estática y se avanza manualmente.
- **Compartir el resumen** conserva la tarjeta de 1080 × 1350 px de la página de estadísticas. Las cinco opciones de descarga están en el reproductor.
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
- `tests/fixtures/recap-scenarios-contract.json`: casos límite comunes. Incluye límites de los períodos y años bisiestos, apertura a medianoche en Ciudad de México, umbrales exactos, cambio de año y de temporada, horario de verano de 2022, empates, carátulas y datos ausentes, totales de más de 32 bits, y bucle u obsesión en sus límites. Web/servidor, Android e iOS calculan cada caso. Windows recibe el resumen del servidor y comprueba con ellos la tarjeta de Inicio y las historias. Lo cargan `tests/unit/recap-scenarios.test.ts`, `RecapScenariosTest.kt`, `RecapScenariosTests.cs` y `RecapScenariosTests.swift`. Para recalcular `expected` tras un cambio de reglas, ejecuta `recap-scenarios.test.ts` con `RECAP_FIXTURE_WRITE=1` y revisa la diferencia.
- `invalidPlayerToHost` y `maxChunkBase64`, en `recap-bridge-contract.json`: mensajes del reproductor que las cuatro plataformas deben ignorar.
- `tests/unit/recap-player.test.ts`: protocolo `RecapBridge` v1 (`recap-bridge-contract.json`), i18n (`es-MX`/`en-US`), anuncios de escena, `buildStorySlides`, `contiguousTrackDwellMs`, mensajes recibidos antes de iniciar y después de cerrar, y salida de `scripts/build-recap-player.mjs`.
- `tests/unit/recap-api.test.ts`: rutas `/api/recap`, historial vacío, sesiones repetidas o atrasadas, canciones retiradas de la biblioteca y caché.
- `tests/unit/recap-audio.test.ts`: fragmento de audio de cada historia (fundidos, pausa y reanudación del reproductor principal).
- `tests/e2e/recap.spec.ts`: recorridos E2E de la experiencia web (Chromium y Mobile WebKit), comprobando el montaje visible de `.recap-cinema-root` y que cerrar varias veces durante la carga deja un solo reproductor.
- `desktop/Openfy.Tests/RecapTests.cs`: xUnit contra `recap-contract.json` y `recap-bridge-contract.json` (`item: null`, opcionales omitidos frente a nulos explícitos y rechazos de tipos/protocolo).
- `--recap-check` (`desktop/Openfy.Windows/Views/MainWindow.RecapCheck.cs`): captura Inicio (nuevo/visto) y diapositivas del `WebView2` con `CapturePreviewPngAsync`, verifica persistencia de `seen` y escribe `recap-check.json`.
- `android/app/src/test/java/app/openfy/android/RecapContractTest.kt`: pruebas unitarias JVM sobre `recap-contract.json`, `recap-bridge-contract.json`, normalización `portable → local`, escaping JS, sanitización PNG y allowlist de hosts/rutas.
- `android/app/src/androidTest/java/app/openfy/android/RecapQaTest.kt`: prueba instrumentada sobre `WebView` (mute, recorrido de 14 diapositivas vía `seekSlide`, capturas, descargas y cierre).
- `ios/OpenfyTests/RecapMovieExportTests.swift` comprueba la asociación de cortes por exportación, un MP4 de una sola historia, la mezcla de dos frecuencias de muestreo el rechazo de una historia silenciosa, los cortes fuera de orden o tardíos, y que una exportación fallida o cancelada conserva el vídeo y borra sus temporales.
- `ios/OpenfyTests/RecapContractTests.swift`: pruebas XCTest sobre `recap-contract.json`, round-trip de `recap-bridge-contract.json`, rechazo de claves nullable faltantes y validación de `RecapSchemeHandler` (ejecución en macOS CI).
- `ios/OpenfyTests/RecapSchemeHandlerTests.swift`: liberación al cerrar con o sin carátulas remotas, cancelaciones, respuestas tardías, peticiones no permitidas, límites del audio, carátulas alternativas y cierre de la historia durante la carga.
- `ios/OpenfyTests/RecapScenariosTests.swift`: además del contrato común, historial vacío, ilegible, dañado, muy grande o sincronizado dos veces.

## Comprobaciones de integración

- Android admite la prueba instrumentada RecapQaTest con los argumentos recapQa=true y recapExports=true en un emulador de pruebas. El segundo activa la comprobación de PNG, GIF y MP4 con una onda de audio generada solo para la prueba.
- En Windows, la opción --recap-check usa una biblioteca de prueba aislada y genera capturas de WebView2 y el informe recap-check.json.
- El flujo de iOS permite comprobar el simulador y las capturas de las historias sin generar un IPA. El audio, los archivos y el comportamiento con pantalla bloqueada en un iPhone físico requieren una prueba en el dispositivo.
