# Verificación de YouTube Music

> **Categoría:** Sistema general · YouTube Music y streaming | **Plataformas:** Backend, Web/PWA | **Tipo:** Arquitectura y validación | **Estado:** Vigente (pendiente iPhone físico) | **Código:** `server/utils/youtube-*.ts`, `server/api/music/`

La corrección del 13 de noviembre para respuestas 503 y reproducción nativa de “Bad Romance” está documentada en [el informe de la pista reportada](youtube-native-fix.md).

Comprobaciones realizadas en Windows el 12 de noviembre de 2026 con Node 22.22.3, YouTube.js 18.3.0 y QuickJS 0.32.0.

## Implementación

El catálogo se consulta con el cliente de música del SDK, en español y región México. La resolución de audio usa el cliente VISIONOS del mismo SDK: durante la verificación, los clientes de música y TV permitían leer el inicio de la canción pero rechazaban rangos posteriores. La integración permanece encapsulada en el servidor y no requiere cuentas ni una API intermediaria.

El proxy transmite AAC/M4A mediante rangos de hasta 1 MB hacia YouTube y presenta al navegador una respuesta HTTP continua. Valida los rangos recibidos, conserva la contrapresión y cancela el flujo al desconectarse el dispositivo. HEAD comprueba un byte mediante GET porque algunos servidores de video rechazan HEAD directamente. Las URLs temporales y el código de resolución no se envían al navegador. QuickJS limita memoria y ejecución y no recibe APIs del sistema o de red.

## Resultados

| Comprobación | Resultado |
| --- | --- |
| TypeScript / Vue | Correcto |
| Compilación Nuxt de producción | Correcta |
| Pruebas unitarias e integración local | 58 correctas |
| Flujos de navegador con proveedor simulado | 54 correctos: 27 Chromium y 27 WebKit móvil |
| Restauración local en WebKit, repetida por una carrera detectada durante seek | 3 repeticiones consecutivas correctas |
| Búsqueda real «Daft Punk Get Lucky» | 20 canciones |
| HEAD de audio real mediante Openfy | HTTP 200 |
| Rangos inicial y a mitad de canción | HTTP 206, 1024 bytes cada uno |
| Transmisión completa de la canción comprobada | HTTP 206, 5 983 881 bytes recibidos de 5 983 881 anunciados |
| Reproducción real en Chromium | El tiempo avanza; salto al segundo 120 y continuidad confirmados |
| Caché de descargas tras reproducción real en Chromium | Sin entradas de `/api/music/` |
| Diseño en escritorio y móvil | Capturas revisadas, sin desbordamiento horizontal |
| Reproducción real en el motor WebKit de Windows | No aceptada como validación: el decodificador anuncia el final sin iniciar reproducción sostenida. Openfy conserva la canción y permite reintentar |
| Safari/PWA en un iPhone físico, controles y pantalla bloqueada | Pendiente |

Los flujos simulados usan audio AAC sintético servido por un servidor HTTP exclusivo de pruebas. Ese servidor permite que el motor multimedia nativo de WebKit reciba audio real por HTTP, ya que evita las interceptaciones de red de Playwright. La aplicación de producción no contiene los endpoints de fixtures. Las pruebas originales de descarga y reapertura offline siguen utilizando el service worker real.

Las capturas se encuentran en `output/playwright`, incluido `chromium-youtube-live.png`. No se confunden los resultados con audio sintético, las pruebas del catálogo real ni la aceptación física en iPhone.

## Repetir la comprobación real

La búsqueda también devuelve artistas en solicitudes independientes (`type=artist`). Se comprobó el perfil real de Daft Punk: cinco canciones populares, seis álbumes y seis singles/EPs iniciales; ampliación a 20 canciones y después 10 más; once álbumes en la primera carga ampliada; y doce singles/EPs con continuación. El álbum «Random Access Memories (Drumless Edition)» entregó sus trece pistas, con artistas, portada y referencia al álbum heredados incluso cuando YouTube las etiqueta como vídeos.

Los diez nuevos casos de navegador (cinco por motor) cubren búsqueda combinada, ampliaciones, errores independientes, recuperación de consultas caducadas, artistas sin catálogo, imágenes ausentes, desconexión, reproducción de álbumes y regreso a la búsqueda conservando sus resultados y posición. Las capturas de artista y álbum de ambos motores están en `output/playwright`.

Con Openfy iniciado:

```powershell
npm run test:youtube
```

Comprueba artistas, perfil, continuaciones de canciones, discografía, apertura de álbum, búsqueda de canciones, HEAD y rangos al principio y a mitad de una canción, sin guardar audio en archivos. Se puede cambiar dirección y consulta:

```powershell
npm run test:youtube -- http://127.0.0.1:3187 "Daft Punk Get Lucky"
```

Un tercer argumento permite cambiar la consulta de artistas: `npm run test:youtube -- http://127.0.0.1:3187 "Daft Punk Get Lucky" "Daft Punk"`.

Los bloqueos o cambios del proveedor pueden hacer fallar estas comprobaciones aunque los tests con fixtures sigan pasando. Para la nueva fuente debe completarse también el protocolo de iPhone; la validación anterior de archivos locales no confirma la reproducción de YouTube.

## Scroll continuo y diagnóstico de fallos intermitentes

La búsqueda devuelve 20 canciones inicialmente y bloques de 10 al acercarse al final de la lista. Las continuaciones originales de YouTube y los resultados sobrantes se conservan en el servidor; el navegador recibe un cursor opaco. Repetir un cursor devuelve el mismo bloque, también después de un fallo temporal. La caché conserva hasta 100 búsquedas y caduca tras 15 minutos sin uso. El final se determina por la continuación del proveedor. Los duplicados se eliminan en orden y las respuestas tardías de otra consulta se descartan.

La comprobación real con «The Neighbourhood» entregó 20, 10 y 10 canciones: 40 identificadores únicos. Las pruebas de navegador cubren scroll, continuidad de reproducción, error y reintento sin perder resultados, cambio de consulta durante una continuación y actualización tras caducidad.

El usuario reportó que «A Little Death» fallaba mientras «Sweater Weather» funcionaba, y después confirmó que la primera volvió a reproducirse. En las comprobaciones posteriores, los identificadores `474DkoBg4q8` y `cULQhvuq1Zc` respondieron con HEAD 200 y rangos 206. Se recibieron completos 3 395 416 y 3 892 329 bytes, respectivamente. Ambas pistas se reprodujeron en Chromium y permitieron saltar hasta su mitad. La causa original no pudo reproducirse y no hay evidencia que permita atribuirla a anuncios.

Los registros anteriores no conservaban el detalle de estos fallos. Ahora las incidencias incluyen la canción, etapa, código, estado HTTP y rango cuando corresponde, con URLs y tokens excluidos. Si un fragmento posterior recibe 401, 403, 410 o determinados errores 5xx, se renueva la dirección y se reintenta ese fragmento una vez. Se comprueba que el tamaño y el formato coincidan para conservar los bytes ya enviados. Las pruebas cubren un 403 en un fragmento posterior y la continuación correcta sin repetir audio anterior.

## Versiones de álbum y duraciones

Se reprodujo la diferencia reportada con «Lo Siento BB:/». La página de DATA entregaba el video oficial `NO7EtdR3Dyw` (251 segundos) con la duración de la pista del álbum (207 segundos). La lista canónica del mismo álbum devuelve el audio `RGXHqQR9XrQ`. Los álbumes ahora usan esa lista oficial, con todas sus continuaciones, conservando orden, créditos y referencias; no se buscan coincidencias por título. Las respuestas antiguas sin lista canónica conservan su tratamiento anterior.

Las canciones populares del perfil de Tainy llegaban sin duración. Se completan por identificador desde la lista de canciones del artista, compartiendo su caché con «Ver todas las canciones». La comprobación real devolvió 4:31, 4:11, 3:53, 2:38 y 3:27 para sus cinco canciones iniciales. Si falla esa consulta complementaria, el perfil sigue disponible y no se inventan duraciones.

El reproductor escucha `loadedmetadata` y `durationchange`, conserva únicamente duraciones finitas positivas y comparte la duración medida con las listas y la cola guardada. Chromium reprodujo el audio correcto desde DATA: 206.343741 segundos reales, que se muestran como 3:26 tanto en la lista como en el reproductor. Se comprobó un salto al segundo 100 y la continuación del audio sin errores. El segundo de diferencia respecto al catálogo corresponde a su redondeo.

### Duraciones al doble

El sistema de audio de Apple puede dar cerca del doble de la duración real en los MP4 fragmentados de YouTube. La web en Safari guardaba ese número en la canción y, al marcarla como favorita, llegaba a la biblioteca y a los teléfonos: «De las 2» aparecía con 8:40 y dura 4:20. La regla está en `shared/utils/song-length.ts` y la fija `tests/fixtures/song-length-contract.json`: una duración que es el doble de otra ya conocida de la misma grabación, con 3 segundos de tolerancia, es ese error.

- **Web:** el reproductor usa la duración conocida para la cola, la barra, las mezclas y la telemetría, y termina la canción 1,5 s después de su final real. Sin una duración conocida no puede saber que el dato está mal.
- **Servidor:** no acepta el doble al guardar ni al sincronizar. Al arrancar y al terminar una descarga compara lo guardado con el archivo descargado al PC, corrige la canción y envía el cambio a los teléfonos.
- **iPhone:** mide el archivo descargado, corrige la biblioteca y termina la canción a tiempo. Tampoco acepta el doble al sincronizar.
- **Windows y Android:** sus reproductores miden bien. Reciben la corrección con la biblioteca del PC.

Las escuchas antiguas conservan la duración con la que se registraron. La duración doble se simuló en Chromium y WebKit de pruebas; falta comprobarla en Safari de un iPhone.

Validación de la corrección de duraciones de catálogo: 66 pruebas unitarias correctas, revisión de tipos y compilación de producción correctas, y 36 pruebas de catálogo y YouTube correctas en Chromium y WebKit móvil. La regresión nueva comprueba una duración de catálogo incorrecta, su corrección al cargar el audio, el rango de seek y la duración al restaurar la cola pausada. WebKit utiliza audio de prueba; esta comprobación no sustituye la validación física de YouTube en iPhone.

Capturas de la comprobación real en `output/playwright/tainy-popular-durations.png` y `output/playwright/lo-siento-audio-player.png`. Para aplicar el cambio a una cola antigua hay que volver a elegir la canción desde la página actualizada; sus identificadores guardados no se sustituyen a ciegas.

## Videos musicales

Comprobación del 5 de diciembre de 2026 contra un servidor aislado (biblioteca temporal, puerto propio) con la compilación de producción de la versión 0.10.0. Diseño y API en [music-videos.md](music-videos.md).

`npm run test:youtube -- http://127.0.0.1:4312 "The Weeknd Blinding Lights"` añade tres comprobaciones a las anteriores, y las tres pasaron:

- La búsqueda de vídeos devolvió 20 resultados para «The Weeknd Blinding Lights», con los 6 oficiales primero.
- «Blinding Lights» se resolvió como `counterpart` al videoclip `4NRXx6U8ABQ`.
- El vídeo de 360p respondió HEAD 200 (8 678 833 bytes) y rangos 206 al inicio y a la mitad, sin caché.

Otras comprobaciones reales:

- «Ella Baila Sola» (Eslabon Armado y Peso Pluma), cuyo título lleva al artista acreditado entre paréntesis, ahora se empareja con `lZiaYpD9ZrI`.
- El perfil de The Weeknd trae 10 vídeos en «Vídeos musicales» y `expandable.videos`.
- Antes de la implementación se comprobaron estos emparejamientos con el mismo algoritmo: «DtMF» con `v9T_MGfzq7I`, «Lo Siento BB:/» con `ve9aSy6IJwU`, «Hips Don't Lie» con `DUT5rEU6pqM`, «Anti-Hero» con `b1kbLwvqugk` y «De Música Ligera» con `T_FkEw27XJ0`.

En Chromium real, al cambiar «Blinding Lights» a Vídeo a mitad de la canción:

- El deck pasó al audio del videoclip (262,6 s) en la posición proporcional.
- El `<video>` cargó 1920×1080 y la portada se desvaneció.
- Durante 5 s de reproducción el desfase entre vídeo y audio fue de 54 ms como máximo (50 ms de media). Tras saltar a la mitad del videoclip bajó a 11 ms como máximo, por debajo del objetivo de 150 ms.

Capturas en `output/playwright/music-videos/` (`real-chromium-song-mode.jpg`, `real-chromium-video-mode.jpg` y las de Playwright).

Pruebas automáticas:

- `tests/unit/music-video.test.ts` y `tests/unit/music-video-server.test.ts`: normalización, emparejamiento, orden, mapeo de posición, desfase, proxy de vídeo y normalizador.
- `tests/e2e/music-video.spec.ts`, en Chromium y WebKit móvil, con un MP4 H.264 sintético:
  - sin coincidencia no hay interruptor;
  - con contraparte, el cambio es proporcional y sigue la pausa y los saltos;
  - al plegar, el vídeo suelta su `src`;
  - la vuelta a Canción funciona;
  - un fallo muestra el aviso;
  - los vídeos del buscador se reproducen en modo Vídeo;
  - el radiogroup funciona con teclado.
- `tests/e2e/artist-videos.spec.ts`: la sección aparece con vídeos, desaparece sin ellos y «Ver todo» carga `releases?kind=videos`.

Resultados con la compilación de producción (Node privado, servidor de pruebas en un puerto propio):

- Vitest: 709 de 710. La que falla es `create-icons.mjs --check` (iconos lila desactualizados); ya fallaba antes de esta rama y no tiene relación con ella.
- `nuxt typecheck` sin errores.
- `music-video`, `artist-videos` y `search` en Chromium y WebKit móvil: 25 correctas y 1 omitida (la captura solo para móvil).
- `youtube`, `immersive`, `motion-art`, `mixup-playback`, `catalog`, `artist-identity`, `colorful-intro` y `release-notes`: todas correctas salvo dos.
  - `catalog.spec.ts:41` («explores artists, expands releases…») falla igual en `dev` sin estos cambios, en los dos navegadores.
  - En WebKit, la prueba de `mixup-playback` «aborts active beatmatch crossfade» falló una vez y pasó al repetirla.

Pendiente del dueño en un iPhone físico: el vídeo de 1080p con wifi y el de 360p con datos móviles, la pantalla bloqueada con el modo Vídeo activo (el audio debe seguir y el vídeo debe soltarse) y la PWA instalada. WebKit emulado no sustituye esa comprobación.

## Validación nativa (Windows y Android)

Windows (versión 0.10.0, sin publicar): `Openfy.exe --video-check <dir> <clip.mp4> [--video-audio <audio>]` reproduce un clip AVC local. No llama a los endpoints de vídeo de YouTube. Con un clip sintético de 30 s que lleva su propio audio:

- el primer fotograma apareció a los 254 ms;
- el desfase entre el audio audible y el vídeo fue de 44 a 52 ms (media de 48 ms), con una latencia de salida supuesta de 100 ms.

Esa latencia es el búfer pedido, no el real. Hasta medir el búfer WASAPI, la cifra no es definitiva.

Con vídeos reales de YouTube (`pCPYb7KPoUc`, `i4A0vjvcYCc` y `cswfR85D7jM`, en 1080p y 360p), todos fallaban antes del cambio, también descargados en local: Media Foundation rechazaba la lista de edición del MP4 fragmentado (`edts`). Con `edits=0`, a través del servidor y con resolución en frío, el primer fotograma apareció en 0,6–1,9 s sin reintentos (cuatro pruebas); el mismo archivo con `edts` renombrada a `free` lo muestra en unos 190 ms desde disco. Media Foundation abre siempre con `bytes=0-`; una respuesta que no empiece en el byte 0 no se reescribe.

Pendiente:

- Windows: comprobar un vídeo real de YouTube en la app instalada (el arreglo está probado con el flujo de desarrollo) y medir el búfer WASAPI real.
- Android: validar con un vídeo real en un emulador o un teléfono. Todavía no hay resultados medidos.
- iPhone físico: sigue pendiente, como en la sección anterior.
