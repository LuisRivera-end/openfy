# Videos musicales

> **Categoría:** Sistema general · YouTube Music y streaming | **Plataformas:** Backend, Web/PWA, Windows y Android | **Tipo:** Arquitectura, API y validación | **Estado:** Vigente (pendientes: iPhone físico y validación con vídeo real en Windows y Android) | **Código:** `server/utils/youtube-video.ts`, `server/utils/youtube-catalog.ts`, `shared/utils/music-video.ts`, `app/components/MusicVideo.vue`, `app/composables/useMusicVideo.ts`

Openfy puede mostrar el videoclip de una canción de YouTube Music, como el interruptor «Canción | Vídeo» de YouTube Music. Desde la versión 0.10.0 lo usan la PWA, Windows y Android. Hay tres puntos de entrada:

- el interruptor del reproductor expandido;
- la pestaña **Vídeos** del buscador;
- la sección **Vídeos musicales** de la página de artista.

## Qué ofrece YouTube Music sin cuenta

Datos comprobados el 5 de diciembre de 2026 con YouTube.js 18.3.0, en sesión anónima, `lang: es` y `location: MX`.

| Pregunta | Resultado |
|---|---|
| ¿Contraparte oficial canción↔vídeo? | **No llega.** YouTube.js sabe leer `PlaylistPanelVideoWrapper.counterpart`, pero `getUpNext` no devuelve ningún envoltorio en sesiones anónimas. Openfy no intenta eludirlo. |
| ¿Cómo se distingue una canción de un vídeo? | Por `musicVideoType`. `ATV` es una canción, cuyo «vídeo» es la portada estática. `OMV` es un videoclip oficial. `UGC` es un vídeo subido por usuarios. Viaja en el endpoint de reproducción de cada fila de búsqueda o estantería. En `/player` está en `videoDetails.musicVideoType`, pero YouTube.js no lo interpreta, así que el servidor lee la respuesta cruda. |
| ¿Búsqueda de vídeos? | `music.search(q, { type: 'video' })` mezcla OMV y UGC. Cada fila trae su tipo, lo que permite poner primero los oficiales. |
| ¿Vídeos del artista? | `getArtist` incluye la estantería «Vídeos» (10 OMV). Su `more_content` apunta a una lista con todos los vídeos, unos 100. La estantería «Actuaciones en directo» también es de vídeos, así que se toma la primera según el orden de la página. |
| ¿Formatos? | Con el cliente VISIONOS hay vídeo adaptativo **sin audio** (`avc1`, `vp9`, `av01`) de 144p a 1080p. No hay formatos progresivos. Los rangos responden igual que los de audio. |
| ¿Duraciones iguales? | No siempre. Blinding Lights dura 202 s como canción y 263 s como videoclip. |

## Emparejamiento

`resolveMusicVideo(song)` (`server/utils/youtube-video.ts`) sigue este orden:

1. Si la canción ya es un videoclip oficial (`videoType` `OMV`, o `/player` lo confirma), el resultado es `self`. Un `UGC` (vídeo subido por usuarios) nunca cuenta como vídeo propio: el resultado es `NONE`.
2. Si es una canción (ATV), busca solo en la lista «Vídeos» de los artistas acreditados (hasta 3 `artistRefs` válidos, o en su defecto el artista principal buscado por nombre exacto).
3. No usa la búsqueda general de vídeos (`searchYouTubeVideos`) como respaldo: YouTube Music etiqueta subidas de fans reclamadas por Content ID (por ejemplo, vídeos con letra o subtitulados) como `OMV` y sustituye su título y canal por los de la canción oficial.

`matchMusicVideo` (`shared/utils/music-video.ts`) exige tres condiciones:

- **Título normalizado igual.** Se pasa a minúsculas y se quitan acentos, decoraciones como «(Official Video)», «[4K]» o «(Remasterizado 2007)», créditos «ft./feat./con», un artista entre paréntesis y el prefijo «Artista -».
- **Marcas compatibles.** Se descartan «live/en vivo» (y concierto, concert, tour, gira, festival, unplugged, Tiny Desk, session o sesión), «lyric/letra» (y sub español, subtitulada, traducida, tradução o legendado), «audio», «visualizer», «remix», «drumless», «instrumental», «acoustic», «cover», «sped up/slowed» y «fan» (fan made, fanmade, fancam o fan video), salvo que la canción también las lleve. La marca «fan» se rechaza siempre que la canción no la tenga.
- **Duración en `[canción − 10 s, canción + 180 s]`.**

Si hay varios candidatos, gana el que lleva «Official/Oficial» en el título y, después, el que aparece antes en la lista. Se prioriza no mostrar nada antes que mostrar un vídeo equivocado.

En el estante de vídeos del artista, si la coincidencia estricta queda vacía, `allowArtistLive` reintenta quitando las decoraciones «(live|en vivo|en directo|ao vivo)» e ignorando la marca `live`. Solo se usa en ese estante.

El catálogo de vídeos (`server/utils/youtube-catalog.ts`) muestra solo `OMV` en la búsqueda `type=video`, en la página de artista, en las listas de vídeos y en el respaldo de vídeos del artista. Omite los estantes cuyo título cumple `LIVE_VIDEO_SHELF` (conciertos y actuaciones en directo).

Los resultados se guardan en memoria (500 entradas): los aciertos durante 24 h y los fallos durante 6 h. Las resoluciones simultáneas del mismo id se comparten. No se guarda nada en SQLite, así que **no hay cambio de esquema**. Con `OPENFY_MUSIC_VIDEO=off` no se hace ninguna petición al proveedor; las pruebas y las comprobaciones nativas lo usan.

## API

Todos los endpoints son aditivos. Windows ignora los campos nuevos y Android no usa estos endpoints.

| Endpoint | Respuesta |
|---|---|
| `GET /api/music/search?type=video&q=…[&cursor=…]` | `{ videos: YouTubeVideo[], nextCursor }`. Oficiales primero dentro de cada lote del proveedor; 20 iniciales y 10 por continuación. |
| `GET /api/music/artists/:id` | El perfil añade `videos` (hasta 12) y `expandable.videos`. Ambos son opcionales para los clientes. |
| `GET /api/music/artists/:id/releases?kind=videos[&cursor=…]` | `{ videos, nextCursor }`, con la lista completa del artista de 12 en 12. |
| `POST /api/music/video/resolve` `{ song }` | `MusicVideoResult = { videoId, duration, kind: 'self' \| 'counterpart' \| null }` |
| `GET\|HEAD /api/music/youtube/:id/video?q=1080\|360` | Vídeo mudo H.264 (`video/mp4`, `avc1`), la mayor altura que no supere `q`. Usa rangos de hasta 1 MB y `Cache-Control: no-store`. Nunca se redirige a una descarga ni se escribe en disco. |
| `GET /api/music/youtube/:id/stream` | Sin cambios. Sirve también el audio del videoclip. |

`YouTubeVideo` es un `YouTubeSong` con `views` y `videoType` OMV/UGC; su `artwork` es la miniatura 16:9. `YouTubeSong.videoType` es opcional y también se acepta al guardar favoritos y descargas.

## PWA

- **Modo Vídeo (`app/stores/player.ts`).** Es un estado de sesión y se mantiene al pasar de pista dentro de la cola. Una cola nueva de canciones, álbumes o listas empieza como canción; una cola iniciada desde vídeos empieza en modo Vídeo. Mientras el modo está activo, el interruptor sigue visible aunque la canción no tenga vídeo, para poder salir. La posición guardada de la sesión se convierte a la línea de tiempo de la canción. Si la canción tiene contraparte, el deck activo carga el **audio del propio videoclip** en la posición proporcional (`mapPosition`). La cola, el contexto y la escucha siguen siendo los de la canción original. La normalización usa el `loudness_db` del videoclip. Mientras el modo está activo, las transiciones son cortes limpios: no hay crossfade ni AutoMix, y los ajustes guardados no cambian. Con el modo Vídeo activo se resuelve también la siguiente pista de la cola.
- **Respuestas tardías.** Si la coincidencia llega cuando la canción ya empezó, solo cambia al vídeo durante los primeros 5 s.
- **`useMusicVideo`.** Resuelve solo con el reproductor expandido abierto o el modo Vídeo activo. La calidad es 360p si el navegador informa ahorro de datos o red móvil (`useMeteredNetwork`); si no, 1080p.
- **`MusicVideo.vue`.** Un `<video muted playsinline>` que sigue al `<audio>` del deck activo. Comparten línea de tiempo porque suena el mismo vídeo. Corrige el desfase con `videoDrift`: hasta 80 ms no hace nada; entre 80 y 400 ms ajusta `playbackRate` un ±3 %; por encima, salta a la posición del audio. Si el reproductor se pliega o la pestaña se oculta, suelta su `src`.
- **Reintentos.** Un fallo al cargar el vídeo (un 503 de YouTube, un corte de red o 8 s sin fotograma) se reintenta `VIDEO_RETRIES` = 5 veces, con esperas de 1, 2, 4, 6 y 8 s (`VIDEO_RETRY_DELAYS_MS`, `shared/utils/music-video.ts`). Solo después del último se muestra «No se pudo cargar el vídeo. La canción sigue sonando.», y el audio no se interrumpe en ningún momento. Los reintentos esperan solo 4 s al primer fotograma, así que un flujo atascado llega al aviso en menos de un minuto. La resolución (`POST /api/music/video/resolve`) también se reintenta 5 veces ante 408, 425, 502, 503 y 504; un 429 o un 500 no se reintentan.
- **Reproductor de vídeo (`MusicVideoStage.vue`).** En modo Vídeo, cuando la canción tiene clip (o tras su fallo definitivo), el reproductor expandido deja el diseño de canción y pasa a ser un reproductor de vídeo, también en Big Picture y con Escenas activo:
  - **Pantallas anchas y teléfonos en horizontal.** El vídeo ocupa toda la ventana sobre negro, con `object-fit: contain`. Los controles flotan sobre degradados:
    - arriba, cerrar, título y artista, el interruptor centrado y «Más»;
    - abajo, la barra de progreso a todo el ancho y una fila con anterior, reproducir, siguiente, volumen (solo con puntero fino), tiempo «0:01 / 4:10», repetir, subtítulos, cola, favorito y pantalla completa.

    Los controles y el cursor se ocultan tras 3 s de reproducción sin actividad, incluso si el puntero queda inmóvil sobre la barra superior o inferior. No se ocultan en pausa, mientras se mantiene pulsado un control, con un menú o la cola abiertos ni con el foco de teclado dentro. Con ratón, un clic en el vídeo reproduce o pausa y el doble clic cambia la pantalla completa; un toque muestra u oculta los controles.
  - **Teléfonos en vertical** (`orientation: portrait` y hasta 820 px). Como la app de YouTube: cabecera (cerrar, interruptor y «Más»), el vídeo 16:9 a lo ancho, título y artista con favorito, la barra con tiempos, el transporte completo (aleatorio, anterior, reproducir, siguiente y repetir), subtítulos y cola. Estos controles no se ocultan.
  - **Letra.** No hay columna de letra. Con letra sincronizada aparece el botón «Subtítulos», desactivado al empezar. Al activarlo, la línea actual se muestra centrada sobre el vídeo, como los subtítulos de YouTube. Con una contraparte, la posición del videoclip se convierte a la de la canción (`mapPosition`) antes de elegir la línea. La elección dura la sesión (`player.videoCaptions`). El atajo «L» activa o desactiva los subtítulos mientras el reproductor de vídeo está abierto.
  - **Accesibilidad.** Es una región «Reproductor de vídeo». Al cambiar entre canción y vídeo, el foco pasa al interruptor nuevo. Los estados de carga y de fallo se anuncian en una región `status`. Los controles ocultos siguen siendo enfocables y reaparecen al recibir el foco.
  - **Esperando el emparejamiento.** Al pasar a una canción cuyo vídeo aún se está resolviendo, el reproductor de vídeo se queda con la portada y un indicador de carga, en vez de saltar al diseño de canción y volver.
  - **Sin vídeo.** Sin clip, sin conexión o con el modo Canción, el reproductor expandido conserva el diseño de canción de siempre.
  - **Big Picture del teléfono.** Con el teléfono girado («turned»), se usa siempre la disposición con controles flotantes. Si el teléfono tiene Big Picture, el botón de pantalla completa no aparece, igual que en el diseño de canción.
- **Interruptor «Canción | Vídeo».** Va en la cabecera del reproductor expandido y en la del reproductor de vídeo (`role="radiogroup"`, flechas para cambiar). El contrato `immersive.ts` ↔ `Immersive.cs` no cambia: el reproductor de vídeo sustituye el diseño entero, no una ranura.
- **Buscador y artista.** Al tocar un vídeo se reproduce la lista desde ese vídeo en modo Vídeo y se abre directamente el reproductor de vídeo.
- **Service worker.** `/api/music/youtube/*/video` va directo a la red, como `/stream`.
- **Sin conexión.** Sin conexión no hay interruptor y la canción suena como canción, con su descarga si existe.

## Límites conocidos

- No hay contraparte oficial: el emparejamiento es heurístico sobre la lista «Vídeos» de los artistas acreditados. Algunas canciones no tendrán vídeo si el videoclip no aparece en la estantería «Vídeos» de ninguno de ellos.
- En modo Vídeo con contraparte, la letra sincronizada sigue los tiempos de la canción, no los del videoclip.
- Si al cambiar al videoclip (más largo) la canción ya había alcanzado el 90 %, la sesión de escucha pasa a medir la duración del videoclip y puede dejar de contar como reproducida hasta llegar al 90 % de este.
- Si se pierde la conexión con el videoclip en pausa, al reanudar suena la canción en la marca de tiempo del videoclip, sin convertirla.
- En Windows, la latencia de salida es de momento el búfer pedido (100 ms), no el real. La sincronía medida con un clip sintético no sustituye la prueba con un vídeo de YouTube.

## Para Windows y Android

La PWA es la referencia visual y de comportamiento. Windows y Android siguen las mismas reglas que la PWA, salvo lo que se indica en cada plataforma. Lo implementado está en 0.10.0; lo pendiente está al final de esta sección.

### Qué cuenta como vídeo propio

- Solo un videoclip oficial (`OMV`) cuenta como vídeo propio (`self`). Un `UGC` nunca cuenta. El servidor responde `NONE` en ese caso, y Windows y Android siguen esa respuesta.
- Los catálogos de vídeos (búsqueda, página de artista, listas y estantes) muestran solo `OMV`.

### Entrada y escenario

- Al tocar un vídeo en el buscador o en la página de un artista, se abre el reproductor en modo Vídeo: Big Picture en Windows y el reproductor completo en Android. El modo dura la sesión.
- **Windows.** El vídeo sustituye a los diseños de Big Picture (Portada, Dividido, Apilado y Escenas): escenario negro con el vídeo a toda la ventana. El fondo Direct3D y la letra lateral se apagan; al volver a Canción regresa el diseño elegido. Mini y widget siguen mostrando la portada y sueltan el vídeo. En Windows el conmutador «Canción | Vídeo» solo está en Big Picture; la barra de reproducción no lo muestra (decisión del dueño, 2026-12-06). Un doble clic activa la pantalla completa real.
- **Android.** En vertical, el vídeo 16:9 va arriba y los controles debajo. Al girar a horizontal, el vídeo ocupa la pantalla completa sin barras del sistema. Al ir a Inicio sigue solo el audio, sin imagen en imagen; al volver, el vídeo se reanuda sincronizado.
- **Controles.** En ambas plataformas se ocultan a los 3 s de reproducción sin actividad (`VIDEO_HIDE_CONTROLS_MS`). No se ocultan con la cola abierta, con el foco de teclado dentro del reproductor, ni con Narrador o TalkBack activos. Con la cola abierta permanecen fijos. El botón chevron asoma la cola.
- **Subtítulos.** Desactivados por defecto. Muestran la línea sincronizada de la canción, centrada abajo. Con contraparte, la posición del videoclip se convierte con `mapPosition` antes de elegir la línea. En Windows, «L» los activa o desactiva.

### Audio y sincronía

- El audio sale del propio videoclip (la contraparte) en la posición proporcional. El vídeo va mudo. Los dos lados comparten el contrato `tests/fixtures/music-video-contract.json`.
- **Windows.** `MusicVideoSurface` (Win2D) se sincroniza cada 250 ms con `AudioEngine.AudiblePosition`, que resta la latencia de salida.
- **Android.** Un ExoPlayer mudo a nivel de servicio (`MusicVideoController`), coordinado con `MotionPlaybackCoordinator`. La lógica de sincronía está en `MusicVideoSync.kt`.

### Calidad y red

- **Windows.** Con red medida (coste `Fixed` o `Variable`), en itinerancia o con el límite de datos superado, se usa 360p. En otro caso, 1080p.
- **Android.** 360p con red medida o con Ahorro de datos.

### Formato del MP4 (solo Windows)

- El MP4 fragmentado de YouTube trae una lista de edición (`edts/elst`) que Media Foundation no acepta: cada archivo falla con `MF_E_END_OF_STREAM` (0xC00D3E84), que el reproductor muestra como `DecodingError`.
- Windows pide `edits=0` y el servidor renombra `edts` a `free` sin mover ningún byte, así que la longitud y los rangos HTTP no cambian. Solo se reescribe la respuesta que empieza en el byte 0 (`server/utils/mp4-edits.ts`).
- La PWA y Android no piden `edits` y reciben el archivo original.

### Resolución, reintentos y fallos

- `resolve` (`POST /api/music/video/resolve`) reintenta 5 veces con 1,5 s fijos ante 408, 425, 502, 503 y 504. Un fallo de `resolve` se recuerda 5 minutos.
- El vídeo reintenta 5 veces (esperas de 1, 2, 4, 6 y 8 s). Tras el último fallo, se muestra «No se pudo cargar el vídeo. La canción sigue sonando.».
- **Fallo definitivo.** Si sonaba la contraparte, el audio vuelve a la grabación de la canción en la posición proporcional (`mapPosition(pos, clipDur, songDur)`), con corte limpio y conservando la pausa. Si el audio era el propio vídeo (`self`), no cambia.
- **Memoria de sesión.** El clip fallido queda en `failedVideoIds`, dentro del estado de sesión del modo Vídeo. Al volver a esa canción, suena su grabación con portada, sin aviso y sin reintento. No afecta a otras canciones y no se vacía al salir del modo Vídeo.
- **Cambio tardío.** La contraparte solo sustituye al audio si la posición es menor de 5 s (`VIDEO_LATE_SWITCH_S`). Con 5 s o más, el audio no cambia a mitad de canción.

### Modo Vídeo y colas

- Los cambios de pista son cortes limpios: sin crossfade ni AutoMix. Los ajustes guardados no cambian.
- Empezar una cola de canciones sale del modo Vídeo.

### Pendiente

- Medir el búfer real de WASAPI en Windows y sustituir la latencia supuesta.
- Validar con vídeos reales de YouTube en Windows y en Android (emulador o teléfono). Ver [youtube-validation.md](youtube-validation.md).
- Windows: el menú «…» de opciones de canción en el escenario no está implementado. Requiere exponer `SongMenu`.
- iPhone físico, como en la PWA.

## Validación

Ver la sección «Videos musicales» de [youtube-validation.md](youtube-validation.md).
