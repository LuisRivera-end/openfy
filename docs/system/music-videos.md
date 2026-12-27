# Videos musicales

> **Categoría:** Sistema general · YouTube Music y streaming | **Plataformas:** Backend, Web/PWA, Windows, Android e iOS | **Tipo:** Arquitectura, API y validación | **Estado:** Vigente (pendientes: iPhone físico y validación con vídeo real en Windows y Android) | **Código:** `server/utils/youtube-video.ts`, `server/utils/youtube-catalog.ts`, `shared/utils/music-video.ts`, `shared/utils/queue-drawer.ts`, `tests/fixtures/music-video-contract.json`, `app/components/MusicVideo.vue`, `app/components/BigPictureVideoQueue.vue`, `app/composables/useMusicVideo.ts`, `desktop/Openfy.Windows/Views/PlayerWindow.Video.cs`, `android/app/src/main/java/app/openfy/android/ui/MusicVideoStage.kt`

Openfy puede mostrar el videoclip de una canción de YouTube Music, como el interruptor «Canción | Vídeo» de YouTube Music. Desde la versión 0.10.0 lo usan la PWA, Windows y Android, y también [iOS](../platforms/ios/ios-native.md#vídeos-musicales). Hay tres puntos de entrada:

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
2. Si es una canción (ATV), reúne los candidatos de la lista «Vídeos» de todos los artistas acreditados (hasta 3 `artistRefs` válidos, o hasta 3 artistas resueltos por nombre exacto) antes de elegir, de modo que un videoclip oficial estricto de un colaborador gana siempre a un respaldo «En Vivo» del primer artista.
3. No usa la búsqueda general de vídeos (`searchYouTubeVideos`) como respaldo: YouTube Music etiqueta subidas de fans reclamadas por Content ID (por ejemplo, vídeos con letra o subtitulados) como `OMV` y sustituye su título y canal por los de la canción oficial.

`matchMusicVideo` (`shared/utils/music-video.ts`) exige tres condiciones:

- **Título normalizado igual.** Se pasa a minúsculas y se quitan acentos, decoraciones como «(Official Video)», «[4K]» o «(Remasterizado 2007)», créditos «ft./feat./con», un artista entre paréntesis y el prefijo «Artista -».
- **Marcas compatibles.** Se descartan «live/en vivo» (y concierto, concert, tour, gira, festival, unplugged, Tiny Desk, session o sesión), «lyric/letra» (y sub español, subtitulada, traducida, tradução o legendado), «audio», «visualizer», «remix», «drumless», «instrumental», «acoustic», «cover», «sped up/slowed» y «fan» (fan made, fanmade, fancam o fan video), salvo que la canción también las lleve. La marca «fan» se rechaza siempre que la canción no la tenga.
- **Duración en `[canción − 10 s, canción + 180 s]`.**

Si hay varios candidatos, gana el que lleva «Official/Oficial» en el título y, después, el que aparece antes en la lista. Se prioriza no mostrar nada antes que mostrar un vídeo equivocado.

En el estante de vídeos del artista, si la coincidencia estricta queda vacía, `allowArtistLive` reintenta quitando las decoraciones «(live|en vivo|en directo|ao vivo)» e ignorando la marca `live`. Solo se usa en ese estante.

El catálogo de vídeos (`server/utils/youtube-catalog.ts`) muestra solo `OMV` en la búsqueda `type=video`, en la página de artista, en las listas de vídeos y en el respaldo de vídeos del artista. Omite los estantes cuyo título cumple `LIVE_VIDEO_SHELF` (conciertos y actuaciones en directo) y excluye de «Vídeos» cualquier `videoId` que aparezca también en uno de esos estantes de directos del mismo artista.

Los resultados se guardan en memoria (500 entradas): los aciertos durante 24 h y los fallos durante 6 h. Las resoluciones simultáneas del mismo id se comparten. No se guarda nada en SQLite, así que **no hay cambio de esquema**. Con `OPENFY_MUSIC_VIDEO=off` no se hace ninguna petición al proveedor; las pruebas y las comprobaciones nativas lo usan.

## API

Todos los endpoints son aditivos. Windows ignora los campos nuevos y Android no usa estos endpoints.

| Endpoint | Respuesta |
|---|---|
| `GET /api/music/search?type=video&q=…[&cursor=…]` | `{ videos: YouTubeVideo[], nextCursor }`. Oficiales primero dentro de cada lote del proveedor; 20 iniciales y 10 por continuación. |
| `GET /api/music/artists/:id` | El perfil añade `videos` (hasta 12) y `expandable.videos`. Ambos son opcionales para los clientes. |
| `GET /api/music/artists/:id/releases?kind=videos[&cursor=…]` | `{ videos, nextCursor }`, con la lista completa del artista de 12 en 12. |
| `POST /api/music/video/resolve` `{ song }` | `MusicVideoResult = { videoId, duration, kind: 'self' \| 'counterpart' \| null }` |
| `POST /api/music/video/prepare[?videoId=…]` | Preparación opcional de la web. Sin identificador inicia la sesión de reproducción. Con identificador prepara los formatos de audio y vídeo de hasta 1080p. Devuelve 204 sin exponer las URL del proveedor. |
| `GET\|HEAD /api/music/youtube/:id/video?q=1080\|360` | Vídeo mudo H.264 (`video/mp4`, `avc1`), la mayor altura que no supere `q`. Usa rangos de hasta 1 MB y `Cache-Control: no-store`. Nunca se redirige a una descarga ni se escribe en disco. |
| `GET /api/music/youtube/:id/stream` | Sin cambios. Sirve también el audio del videoclip. |

`YouTubeVideo` es un `YouTubeSong` con `views` y `videoType` OMV/UGC; su `artwork` es la miniatura 16:9. `YouTubeSong.videoType` es opcional y también se acepta al guardar favoritos y descargas.

## PWA

Al abrir la pestaña Vídeos o expandir la colección de vídeos de un artista, la web adelanta el inicio de la sesión de reproducción. Si se mantiene el puntero sobre una tarjeta o se le da el foco durante 180 ms, prepara los formatos de ese clip. También lo hace al señalar el interruptor Vídeo. Un clic inmediato inicia la preparación sin bloquear la reproducción. Se omite en redes móviles detectadas, con ahorro de datos, sin conexión o con la pestaña oculta.

La preparación reutiliza las cachés en memoria de los formatos. No descarga fragmentos de audio ni de vídeo. El servidor comparte la consulta simultánea de audio e imagen para el mismo identificador y sesión. Una renovación solicita datos nuevos. Si falla la preparación, la reproducción conserva sus reintentos habituales.

**Arranque sincronizado en web.** Al cargar una grabación nueva con el vídeo visible, el reproductor prepara el audio dentro del gesto del usuario y lo pausa de inmediato. Ambas pistas se cargan en paralelo y esperan en la posición inicial o en el punto proporcional al cambiar desde Canción. Cuando las dos pueden reproducirse y terminan los saltos de posición, se inicia el audio y se muestra el vídeo sin fundido en la misma actualización. El audio que ya estaba sonando continúa si solo se vuelve a abrir el reproductor.

Una vez listo el audio, espera hasta 800 ms por la imagen. Si el navegador limita la precarga en pausa y no avisa de que el audio está listo en 3 s, se solicita la reproducción normal. Un error de vídeo, cerrar el reproductor o esconder la pestaña libera la espera. Si el usuario pausa o cambia de pista, se cancela el arranque pendiente. Después de arrancar, el audio sigue siendo la referencia para corregir el desfase.

**Cortes durante la transferencia.** Una vez abierta la respuesta de vídeo, el servidor conserva la conexión con el navegador y vuelve a pedir únicamente los bytes que faltan. Cada fragmento de hasta 1 MiB admite cuatro reintentos ante cortes, respuestas incompletas o errores temporales del proveedor, con esperas de 50, 100, 200 y 400 ms. Si una lectura activa o la petición del siguiente fragmento se queda 2,5 s sin responder, se interrumpe ese intento. El tiempo en que el navegador no solicita datos no cuenta como espera.

El servidor renueva la dirección una vez por fragmento al segundo fallo o de inmediato si la dirección caducó. Comprueba el formato, el tamaño total y el intervalo devuelto antes de continuar. Un 429 no se reintenta dentro de la transferencia. Cerrar la conexión cancela la espera. Si se agotan los intentos, el navegador conserva su recuperación habitual. El arranque conjunto no tiene una espera adicional.

- **Modo Vídeo (`app/stores/player.ts`).** Es un estado de sesión y se mantiene al pasar de pista dentro de la cola. Una cola nueva de canciones, álbumes o listas empieza como canción; una cola iniciada desde vídeos empieza en modo Vídeo. Mientras el modo está activo, el interruptor sigue visible aunque la canción no tenga vídeo, para poder salir. La posición guardada de la sesión se convierte a la línea de tiempo de la canción. Si la canción tiene contraparte, el deck activo carga el **audio del propio videoclip** en la posición proporcional (`mapPosition`). La cola, el contexto y la escucha siguen siendo los de la canción original. La normalización usa el `loudness_db` del videoclip. Mientras el modo está activo, las transiciones son cortes limpios: no hay crossfade ni AutoMix, y los ajustes guardados no cambian. Con el modo Vídeo activo se resuelve la pista siguiente y, cuando el usuario desplaza la cola de Big Picture, se resuelven de forma perezosa las tarjetas visibles (ver [Cola de vídeo en Big Picture](#cola-de-vídeo-en-big-picture)). Los vídeos `UGC` ya no se tratan como vídeo propio en web, alineando la PWA con el servidor y `IsSelfVideo`.
- **Respuestas tardías.** Si la coincidencia llega cuando la canción ya empezó, solo cambia al vídeo durante los primeros 5 s.
- **`useMusicVideo`.** Resuelve solo con el reproductor expandido abierto o el modo Vídeo activo. Si el navegador informa de red móvil, pide permiso y usa 360p; con ahorro de datos no ofrece el vídeo (ver [Calidad y red](#calidad-y-red)). En otro caso, 1080p.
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
- **Interruptor «Canción | Vídeo».** Va en la cabecera del reproductor expandido y en la del reproductor de vídeo (`role="radiogroup"`, flechas para cambiar). El contrato `immersive.ts` ↔ `Immersive.cs` no cambia: el reproductor de vídeo sustituye el diseño entero, no una ranura. En Android no hay interruptor en ninguno de los dos modos: el modo Canción muestra un chip «Cambiar a vídeo» bajo los controles y el reproductor de vídeo, en vertical y en pantalla completa, un chip «Cambiar a canción» (`PlayerModeChip`). `PlaybackModeSwitch` solo queda en Big Picture.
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

En Android, al buscar vídeos o abrir la sección de vídeos de un artista, se puede adelantar la sesión de reproducción si la red está validada, sin medición ni ahorro de datos y el reproductor está inactivo. Al elegir un clip, QuickJS prepara los formatos de imagen y sonido en paralelo y comparte la consulta de formatos. Se mantiene la calidad de la red activa.

El servicio de Android espera a que el reproductor de vídeo esté listo y haya renderizado el primer fotograma. El límite de 800 ms empieza cuando el audio está listo. Si se oculta la superficie, el audio puede continuar. Pausar, detener o perder el foco cancela el arranque pendiente. Tras una interrupción, cada rango de 1 MiB admite cuatro reintentos desde el primer byte pendiente, con esperas de 50, 100, 200 y 400 ms. Una URL rechazada se renueva de inmediato. En otros fallos transitorios se renueva al segundo intento, como máximo una vez por rango.

Para medir Android en un perfil de depuración aislado, instala los APK de `assembleDebug` y `assembleDebugAndroidTest` y ejecuta `adb shell am instrument -w -e class app.openfy.android.VideoStartupBenchmark -e videoPerf true -e videoIds 4NRXx6U8ABQ -e durationMs 7000 app.openfy.android.debug.test/androidx.test.runner.AndroidJUnitRunner`. Admite varios identificadores separados por comas. La prueba cambia la cola y guarda metadatos en el perfil. El archivo interno `files/video-startup.jsonl` contiene tiempos desde la selección, el primer fotograma, la visibilidad al 50 % de opacidad y los primeros avances de ambos relojes. Cada muestra incluye los milisegundos desde el inicio de audio, las dos posiciones y tres indicadores de reproducción de audio, reproducción de vídeo y fotograma renderizado. La prueba se detiene si YouTube exige verificación. Estas medidas internas no acreditan la sincronía física entre pantalla y altavoces.

En Windows, la búsqueda y el estante del artista adelantan la sesión de YouTube al abrir la sección de vídeos. Después de 180 ms de puntero o foco sobre una tarjeta o el selector de vídeo, se preparan los formatos en el servidor. Las conexiones medidas omiten esta preparación. Elegir un clip abre Big Picture mientras se prepara el audio. Si el MP4 fragmentado tiene un índice `sidx` plano compatible, el lector puede pedir hasta cuatro páginas de metadatos en paralelo para construir la tabla AAC. El índice solo aporta sugerencias. El lector sigue comprobando las cajas reales del archivo.

Al iniciar una selección con el vídeo visible, `VideoStartGate` coordina el primer fotograma con el búfer de WASAPI. El audio espera como máximo 800 ms desde que tiene datos suficientes. Mientras tanto la portada cubre la imagen en pausa. Al arrancar el audio se avisa al escenario de inmediato. Ocultar la ventana, pausar o perder el vídeo libera la espera. El servidor compartido recupera los fragmentos interrumpidos antes de recurrir a una recarga de Media Foundation.

Para medir en un perfil aislado, inicia el ejecutable con `--video-benchmark --state-dir <perfil> --data-dir <datos> --port <puerto libre>`. En desarrollo añade `--workspace <repositorio>`. El archivo `cases.json` del perfil contiene una lista de objetos con `videoId`, `title`, `artist`, `hoverMs` y, opcionalmente, `sampleMs` (5000 por defecto). Se usan el servidor real, el audio de WASAPI a volumen cero y la cadena de presentación de Win2D. Cada línea de `video-benchmark.jsonl` recoge el primer avance estimado del audio, la primera posición positiva de Media Foundation, la primera imagen lista y el arranque conjunto en milisegundos. Cada muestra guarda tiempo transcurrido, posición de audio, posición de vídeo, imagen lista y espera de audio. El decodificador puede adelantar su posición al primer fotograma aún en pausa. Las mediciones internas no acreditan la latencia física de pantalla y altavoces.

### Calidad y red

La regla es común y está en el grupo `access` de `tests/fixtures/music-video-contract.json`: sin red medida se transmite a 1080p; con red medida se pregunta una vez («¿Permitir el uso de datos móviles para los vídeos?») y, tras aceptar, se usa 360p; con ahorro de datos el vídeo queda bloqueado. El permiso se guarda en el dispositivo. Antes de aceptar no se pide ni se prepara ningún vídeo; solo se consulta si la canción tiene videoclip.

- **Windows.** Es medida una conexión de coste `Fixed` o `Variable`, en itinerancia o con el límite de datos superado. Windows no tiene un estado equivalente al ahorro de datos.
- **Android.** `VideoNetwork.kt` distingue red medida y Ahorro de datos, que solo cuenta en una red medida.
- **Web.** Usa `navigator.connection` (`type: cellular` y `saveData`). Safari no informa de la red, así que en iPhone no hay pregunta y se conserva 1080p.

### Formato del MP4 (solo Windows)

- El MP4 fragmentado de YouTube trae una lista de edición (`edts/elst`) que Media Foundation no acepta: cada archivo falla con `MF_E_END_OF_STREAM` (0xC00D3E84), que el reproductor muestra como `DecodingError`.
- Windows pide `edits=0` y el servidor renombra `edts` a `free` sin mover ningún byte, así que la longitud y los rangos HTTP no cambian. Solo se reescribe la respuesta que empieza en el byte 0 (`server/utils/mp4-edits.ts`).
- La PWA y Android no piden `edits` y reciben el archivo original.

### Resolución, reintentos y fallos

- `resolve` (`POST /api/music/video/resolve`) reintenta 5 veces con 1,5 s fijos ante 408, 425, 502, 503 y 504. Un fallo de `resolve` se recuerda 5 minutos.
- El vídeo reintenta 5 veces (esperas de 1, 2, 4, 6 y 8 s). En Windows, si el primer fallo llega mientras se prepara el arranque conjunto, el primer reintento se adelanta a 100 ms. Se descarta el fotograma anterior y se conserva el límite original de 800 ms para el audio. Tras el último fallo, se muestra «No se pudo cargar el vídeo. La canción sigue sonando.».
- **Fallo definitivo.** Si sonaba la contraparte, el audio vuelve a la grabación de la canción en la posición proporcional (`mapPosition(pos, clipDur, songDur)`), con corte limpio y conservando la pausa. Si el audio era el propio vídeo (`self`), no cambia.
- **Memoria de sesión.** El clip fallido queda en `failedVideoIds`, dentro del estado de sesión del modo Vídeo. Al volver a esa canción, suena su grabación con portada, sin aviso y sin reintento. No afecta a otras canciones y no se vacía al salir del modo Vídeo.
- **Cambio tardío.** La contraparte solo sustituye al audio si la posición es menor de 5 s (`VIDEO_LATE_SWITCH_S`). Con 5 s o más, el audio no cambia a mitad de canción.

### Modo Vídeo y colas

- Los cambios de pista son cortes limpios: sin crossfade ni AutoMix. Los ajustes guardados no cambian.
- Empezar una cola de canciones sale del modo Vídeo.

## Cola de vídeo en Big Picture

Al abrir la sección «A continuación» dentro del escenario de vídeo de Big Picture, las tarjetas 16:9 ya no marcan como «Solo audio» las canciones de YouTube cuya resolución aún no ha corrido. Las tres plataformas (Web/PWA, Windows y Android) siguen el mismo contrato compartido (`tests/fixtures/music-video-contract.json` → `queueCard`, 13 casos) y la política **«Resolver visibles»** (decisión del propietario, 2026-12-08).

### Estados de tarjeta (`queueCard`)

Dadas las entradas `source`, `videoType`, `songVideoId`, `artworkIsVideoThumbnail`, `resolved`, `matchVideoId` y `failed` (ids fallidos en la sesión), la función pura (`queueCardState` en TypeScript/Kotlin, `MusicVideo.QueueCardState` en .NET) evalúa en orden estricto y devuelve `{ kind: "video" | "pending" | "audio", videoId }`:

1. `source != "youtube"` → `audio`.
2. `matchVideoId != null` y `matchVideoId ∉ failed` → `video(matchVideoId)`.
3. `videoType == "OMV"` y `songVideoId ∉ failed` → `video(songVideoId)`. Un `UGC` nunca cuenta como vídeo propio.
4. `!resolved` → `pending`.
5. En cualquier otro caso → `audio`.

Reglas de la revisión 2 del contrato:
- Una portada de `i.ytimg.com` por sí sola **no** promueve la tarjeta a `video`; `artworkIsVideoThumbnail` se conserva como parámetro de entrada (puede usarse para pintar la portada a sangre en `pending`/`audio`), y la detección comprueba estrictamente el host `i.ytimg.com` en las tres plataformas.
- `resolved` es verdadero ante cualquier respuesta en caché (con o sin clip) o cualquier *miss* registrado, **aunque haya caducado** su TTL de 5 minutos. El TTL solo decide si se vuelve a solicitar la resolución cuando la tarjeta entra en vista; mientras la nueva petición está en vuelo se conserva el estado previo para evitar parpadeos `audio` → `pending`.

Presentación por estado:
- **`video`**: miniatura `https://i.ytimg.com/vi/{videoId}/hqdefault.jpg` a sangre 16:9.
- **`pending`**: misma composición que la tarjeta de audio (portada de la canción sobre fondo desenfocado) **sin la etiqueta «Solo audio»**, sin spinner ni textos nuevos.
- **`audio`**: composición de audio con la etiqueta «Solo audio» (`player.audioOnly`).

### Resolución perezosa («Resolver visibles»)

- Solo actúa mientras el escenario de vídeo de Big Picture está activo y hay conexión. Sin conexión o con `OPENFY_MUSIC_VIDEO=off`, las tarjetas sin resolver permanecen en `pending`.
- Resuelve únicamente las tarjetas **visibles en el viewport más una fila** (no toda la cola ni todo el lote realizado).
- Cola **FIFO** con concurrencia máxima de **2** resoluciones simultáneas; si una tarjeta sale de vista antes de empezar, se descarta de la cola pendiente (nunca se cancelan peticiones ya en vuelo).
- Reutiliza el flujo de resolución existente (deduplicación en vuelo, TTL de *misses* de 5 minutos y reintentos) sin crear endpoints nuevos.
- Al llegar un resultado, solo se actualiza la tarjeta afectada sin reconstruir la cola completa.

### Archivos por plataforma y notas específicas

| Plataforma | Contrato y estado | Vista y observación de visibles | Pruebas |
|---|---|---|---|
| **Compartido / Web (PWA)** | `shared/utils/music-video.ts`, `shared/utils/queue-drawer.ts`, `shared/utils/video-scroll.ts`, `app/stores/player.ts` | `app/components/BigPictureVideoQueue.vue` (`IntersectionObserver` con margen `280px` en ambos ejes e histéresis de poda de `1000 ms`) | `tests/unit/music-video-contract.test.ts`, `tests/unit/queue-drawer.test.ts`, `tests/e2e/big-picture-queue.spec.ts` |
| **Windows** | `desktop/Openfy.Core/MusicVideo.cs`, `desktop/Openfy.Core/VideoScroll.cs`, `desktop/Openfy.Windows/ViewModels/MainViewModel.Video.cs` | `desktop/Openfy.Windows/Views/PlayerWindow.Video.cs` (throttle de `250 ms`, corte temprano por fila, realización en lotes de 24 y reutilización por clave; ver [big-picture-video-memoria.md](../platforms/windows/big-picture-video-memoria.md)) | `desktop/Openfy.Tests/MusicVideoTests.cs`, `desktop/Openfy.Tests/VideoScrollTests.cs` |
| **Android** | `android/.../playback/MusicVideoSync.kt`, `android/.../playback/VideoModeStore.kt`, `android/.../playback/VideoScroll.kt`, `android/.../ui/OpenfyViewModel.kt` | `android/.../ui/MusicVideoStage.kt` (`ObserveVisibleQueueVideoResolution` sobre `LazyVerticalGrid` con `snapshotFlow`, debounce `120 ms` y recomposición por tarjeta) | `android/.../MusicVideoContractTest.kt`, `android/.../VideoScrollContractTest.kt` |

**Composición en PWA (iPhone, escenario girado `.picture-turned`):** en WebKit móvil, la capa desenfocada `.video-queue-backdrop` podía ocluir la portada y la etiqueta «Solo audio» porque `:root .album-cover` (`position: relative`) ganaba en especificidad a `.video-queue-audio-cover` y las capas compartían `z-index: auto`. `BigPictureVideoQueue.vue` aísla cada tarjeta con `isolation: isolate`, fija el orden explícito de capas (`backdrop` 0, `scrim` 1, `cover` 2 con `position: absolute`, `badge`/`duration` 3), indexa `broken` por `videoId` del clip y aplica histéresis de poda de 1 s. Se conserva `loading="lazy"` en las imágenes de la cola web porque renderiza todas las tarjetas y quitarlo descargaría todas las miniaturas a la vez. Queda pendiente confirmar la ausencia de parpadeo en un iPhone físico (las ejecuciones WebKit emuladas no la sustituyen).

### Pendiente

- Medir el búfer real de WASAPI en Windows y sustituir la latencia supuesta.
- Validar con vídeos reales de YouTube en Windows y en Android (emulador o teléfono). Ver [youtube-validation.md](youtube-validation.md).
- Windows: el menú «…» de opciones de canción en el escenario no está implementado. Requiere exponer `SongMenu`.
- iPhone físico, como en la PWA.

## Validación

Ver la sección «Videos musicales» de [youtube-validation.md](youtube-validation.md).
