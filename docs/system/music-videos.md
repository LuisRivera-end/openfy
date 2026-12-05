# Videos musicales

> **Categoría:** Sistema general · YouTube Music y streaming | **Plataformas:** Backend, Web/PWA (Windows y Android: pendientes) | **Tipo:** Arquitectura, API y validación | **Estado:** Vigente (pendiente iPhone físico) | **Código:** `server/utils/youtube-video.ts`, `server/utils/youtube-catalog.ts`, `shared/utils/music-video.ts`, `app/components/MusicVideo.vue`, `app/composables/useMusicVideo.ts`

Openfy puede mostrar el videoclip de una canción de YouTube Music, como el interruptor «Canción | Vídeo» de YouTube Music. Desde la versión 0.10.0 lo usa la PWA. Hay tres puntos de entrada:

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

1. Si la canción ya es un vídeo (`videoType` OMV/UGC, o `/player` lo confirma), el resultado es `self`.
2. Si es una canción (ATV), busca en la lista de vídeos del artista principal. El id del artista sale de `artistRefs` o de una búsqueda por nombre exacto.
3. Si no lo encuentra, busca vídeos `«artista título»`. Solo cuentan los OMV cuyo canal coincide con el artista principal.

`matchMusicVideo` (`shared/utils/music-video.ts`) exige tres condiciones:

- **Título normalizado igual.** Se pasa a minúsculas y se quitan acentos, decoraciones como «(Official Video)», «[4K]» o «(Remasterizado 2007)», créditos «ft./feat./con», un artista entre paréntesis y el prefijo «Artista -».
- **Marcas compatibles.** Se descartan «live/en vivo», «lyric/letra», «audio», «visualizer», «remix», «drumless», «instrumental», «acoustic», «cover» y «sped up/slowed», salvo que la canción también las lleve.
- **Duración en `[canción − 10 s, canción + 180 s]`.**

Si hay varios candidatos, gana el que lleva «Official/Oficial» en el título y, después, el que aparece antes en la lista. Se prioriza no mostrar nada antes que mostrar un vídeo equivocado.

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
- **`MusicVideo.vue`.** Un `<video muted playsinline>` que sigue al `<audio>` del deck activo. Comparten línea de tiempo porque suena el mismo vídeo. Corrige el desfase con `videoDrift`: hasta 80 ms no hace nada; entre 80 y 400 ms ajusta `playbackRate` un ±3 %; por encima, salta a la posición del audio. Si el reproductor se pliega o la pestaña se oculta, suelta su `src`. Si hay error o pasan 8 s sin fotograma, la portada vuelve, se muestra «No se pudo cargar el vídeo» y el audio sigue.
- **Interruptor «Canción | Vídeo».** Va en la cabecera del reproductor expandido (`role="radiogroup"`). El marco 16:9 vive dentro de la ranura de la portada, así que el contrato `immersive.ts` ↔ `Immersive.cs` no cambia. El vídeo no se muestra en Escenas ni en la vista de letra del teléfono (portada de 56 px). Si se elige «Vídeo» desde esa vista, el reproductor vuelve a la portada para que se vea.
- **Buscador y artista.** Al tocar un vídeo se reproduce la lista desde ese vídeo en modo Vídeo, sin abrir el reproductor expandido.
- **Service worker.** `/api/music/youtube/*/video` va directo a la red, como `/stream`.
- **Sin conexión.** Sin conexión no hay interruptor y la canción suena como canción, con su descarga si existe.

## Límites conocidos

- No hay contraparte oficial: el emparejamiento es heurístico. Algunas canciones no tendrán vídeo, por ejemplo cuando el videoclip está en el canal de otro artista acreditado.
- En modo Vídeo con contraparte, la letra sincronizada sigue los tiempos de la canción, no los del videoclip.
- Si al cambiar al videoclip (más largo) la canción ya había alcanzado el 90 %, la sesión de escucha pasa a medir la duración del videoclip y puede dejar de contar como reproducida hasta llegar al 90 % de este.
- Si se pierde la conexión con el videoclip en pausa, al reanudar suena la canción en la marca de tiempo del videoclip, sin convertirla.
- Windows y Android aún no muestran vídeos. Pueden adoptarlos con los endpoints de arriba.

## Validación

Ver la sección «Videos musicales» de [youtube-validation.md](youtube-validation.md).
