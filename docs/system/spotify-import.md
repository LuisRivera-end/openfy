# Importación desde Spotify

> **Categoría:** Sistema general · Importación de Spotify | **Plataformas:** Web/PWA y Windows (servidor) | **Tipo:** Arquitectura, API y uso | **Estado:** Vigente | **Código:** `server/utils/spotify-import.ts`, `server/utils/spotify-export.ts`, `shared/types/spotify-import.ts`

La importación de Spotify en la web y en el escritorio (Windows) permite subir el «zip» de los datos exportados de Spotify desde Ajustes y deja el trabajo en manos del servidor: Openfy busca tus canciones en YouTube Music una a una, guarda las coincidencias en tu biblioteca, marca como favoritas las de tu biblioteca de Spotify y crea tus listas. La subida solo crea una vista previa (totales de canciones, guardadas y listas) sin buscar nada; la búsqueda empieza al iniciar el trabajo y las canciones dudosas o no encontradas quedan para revisarlas al terminar. Solo hay un trabajo en curso a la vez: una segunda subida mientras corre devuelve un conflicto, y cancelar descarta el trabajo, aunque las canciones y listas ya guardadas permanecen.

## Qué lee del archivo

El lector (`server/utils/spotify-export.ts`) lee únicamente dos tipos de archivo del zip, comparando solo el nombre base de cada entrada (nunca se usan como rutas del sistema de archivos):

- `YourLibrary.json` (sin distinguir mayúsculas): sus `tracks` son las canciones guardadas de tu biblioteca de Spotify.
- `PlaylistN.json` (`Playlist.json`, `Playlist1.json`, …; sin distinguir mayúsculas): las listas con su nombre y sus canciones, en el orden de la lista.

También se acepta un único JSON suelto con el mismo contenido, sin envolver en zip. De cada canción solo se extraen el título, los artistas, el álbum, la duración, el ISRC y, si viene, el URI `spotify:track:…`; las pistas locales y los episodios se ignoran. Las canciones repetidas entre la biblioteca y las listas se unifican en una sola ficha (por URI de Spotify o por título y artistas), recordando si estaba guardada.

Límites del archivo, antes de leer nada: **50 MB por entrada, 200 MB en total y 1024 entradas**. Superarlos devuelve `TOO_LARGE` (413) e incluso las entradas ignoradas o malformadas cuentan para los límites; un archivo irreconocible devuelve `UNSUPPORTED` (415) y un zip dañado, un error de lectura.

## Ejecución en el servidor y estado

El trabajo corre en el servidor (Node/Nitro), dentro del trabajador serial, de una búsqueda en una búsqueda; el cliente solo sube el archivo y consulta el resumen. El estado del trabajo se guarda como JSON en `<datos>/spotify-import/` — `plan.json` con la exportación ya leída y el estado de ejecución, y un punto de control por canción en `<id>/<index>.json` (escritura atómica) — **sin cambiar SQLite**: no hay cambio de esquema; las canciones coincidentes y las listas se guardan en las tablas que ya existen cuando quedan resueltas. Al reiniciar, el trabajo se reanuda desde esos puntos de control sin repetir las búsquedas ya resueltas, y si el estado está dañado el trabajo se descarta.

Ritmo y reintentos:

- **Espaciado de 700 ms** entre búsquedas: cada búsqueda espera 700 ms desde que volvió la anterior, para no golpear a YouTube Music.
- **5 fallos seguidos con espera exponencial desde 10 s**: si la búsqueda falla, se reintenta tras 10 s, 20 s, 40 s y 80 s; cada búsqueda correcta pone el contador a cero, y solo al quinto fallo seguido el trabajo pasa a `failed` con un mensaje genérico en español y se puede reanudar más tarde con un presupuesto nuevo.
- **Pausa mientras se reproduce**: el trabajador no avanza la importación mientras hay reproducción activa en algún cliente; el resumen muestra entonces la fase `paused` (derivada de la actividad, no guardada).

## Estados de cada canción

Cada canción termina en uno de estos estados:

- `matched`: coincidencia segura. Se guarda en la biblioteca como `youtube:<videoId>` y entra en las listas de Spotify que la contengan.
- `review`: hay candidatos dudosos (de 1 a 3). Quedan pendientes de la revisión posterior: elegir uno de los candidatos propuestos la convierte en `matched` y la inserta en su posición en cada lista; enviar `videoId: null` la descarta.
- `missing`: no se encontró ninguna coincidencia. Se muestra en la revisión como no encontrada y no se guarda nada.
- `omitted`: descartada por quien importa al resolver una propuesta de `review` con `videoId: null`. No se guarda ni entra en ninguna lista.

Las canciones de `YourLibrary.json` se guardan como **favoritas**: si la canción ya estaba en la biblioteca, se marca favorita sin tocar sus metadatos; las canciones que solo venían de una lista no se marcan. Al crear las listas, si el nombre ya existe (sin distinguir mayúsculas), se añade el sufijo **« (Spotify)»** y, si también existe, « (Spotify 2)», « (Spotify 3)», etc., ajustando el nombre a 100 caracteres.

## API

Contrato en `shared/types/spotify-import.ts`:

```
HTTP API (all under /api/spotify-import, one job at a time):
 POST   /api/spotify-import            body: raw zip or JSON (application/octet-stream) → SpotifyImportJob (phase 'preview'); 413 TOO_LARGE, 415 UNSUPPORTED, 409 if a job is running
 GET    /api/spotify-import            → SpotifyImportJob | null (current job)
 POST   /api/spotify-import/:id/start  → SpotifyImportJob ('running')
 GET    /api/spotify-import/:id/review → SpotifyReviewItem[] (only when complete)
 POST   /api/spotify-import/:id/review body: { index: number, videoId: string | null } → SpotifyTrackResult (null = omit)
 DELETE /api/spotify-import/:id        → cancels and discards the job (already saved songs and playlists stay)
```

El resumen (`SpotifyImportJob`) que devuelve cada endpoint solo incluye el identificador, la fase, la fecha, los totales y el progreso por estado (más el mensaje de error en español si falló): nunca incluye los datos personales de la exportación.

## Privacidad

Nunca se leen ni registran datos personales. El lector solo compara el nombre base de las entradas y solo extrae título, artistas, álbum, duración, ISRC y URI de las canciones y los nombres y el orden de las listas; el resto del zip (datos de la cuenta, historial de escucha y cualquier otro archivo) ni se lee. La exportación se procesa en memoria y nunca se registra en los logs: ni los resúmenes ni los mensajes de error incluyen su contenido, y ante un estado dañado solo se anota un aviso genérico sin volcar la exportación.
