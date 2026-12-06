# Inicio centrado en la música

> **Categoría:** General · Diseño de pantalla (Inicio) | **Plataformas:** Windows, Web/PWA, Android | **Tipo:** Diseño, datos y revisión | **Estado:** Vigente | **Código:** `app/components/HomePage.vue`, `desktop/.../MainWindow.Home.cs`, `android/.../HomeScreen.kt`

## Iteración de descubrimiento

El algoritmo v2 sustituye el radio de tres canciones por seis fuentes de gustos: tres anclas de escucha y tres artistas que rotan entre las siguientes preferencias. Combina canciones relacionadas, artistas similares y sus discografías. Excluye toda la biblioteca y el historial, por ID y por título/artista normalizados para no reintroducir vídeos oficiales, remasterizaciones o ediciones equivalentes.

La selección intenta reservar dos de cada tres lugares a artistas que no figuran en la colección ni el historial, limita cada artista y álbum a dos canciones y prioriza material del año actual o anterior. Para artistas nuevos consulta sus álbumes recientes y rota pistas de esos álbumes; no depende únicamente de sus éxitos principales. Los contadores persistidos de exposición reducen la repetición al pulsar «Actualizar». Si no hay suficientes alternativas, conserva una selección más corta sin rellenarla con música conocida.

«Lanzamientos de [año]» reemplaza «Añadido recientemente». Solo muestra álbumes/singles cuyo año de publicación consta en el catálogo y coincide con el año actual; descarta discos ya conocidos, reediciones identificables, años futuros y datos sin fecha. Un año confirmado no demuestra el día o mes de publicación: la interfaz muestra el año, no afirma que algo haya salido esta semana.

La caché del servidor usa `home-discovery-v2` y dura una hora; se filtra de nuevo contra la biblioteca/historial en cada lectura. Los candidatos y contadores son internos y no se incluyen en la respuesta HTTP. Los clientes usan `listening-discovery-v2`, rechazan versiones antiguas y retiran canciones cuando pasan a estar escuchadas o guardadas. El contrato de recomendaciones añade `releases` y `algorithmVersion` sin migrar SQLite. Las consultas del generador tienen un límite global de veinte segundos; una caída conserva únicamente sugerencias en caché que sigan siendo desconocidas.

La regresión se comprueba con `tests/unit/discovery.test.ts`, además de telemetría y los recorridos de inicio en la apariencia única de Windows y web/PWA. La validación real se realiza sobre una copia consistente de la biblioteca, sin escribir en el historial habitual.

El inicio de Windows y web comparte desde el 14 de noviembre de 2026 una jerarquía inspirada en Apple Music, conservando la identidad de Openfy. La estructura se aplica a la apariencia única de la aplicación.

## Dirección visual

Fondo `#141416`, superficies `#202024`, texto `#F4F4F5`, secundarios `#A1A1AA`, verde `#1ED760` y separadores `#303034`. Segoe UI Variable en Windows y fuentes del sistema en web. Títulos alineados a la izquierda; las portadas aportan el color principal.

La primera fila, «Sugerencias para ti», utiliza tarjetas verticales de 280 × 350 px. La portada se muestra completa y cuadrada en la parte superior; la franja inferior continúa en el color dominante de la portada (oscurecido para mantener contraste AA) y contiene el título y el artista. Así la portada nunca se recorta para llenar una tarjeta vertical. Las siguientes filas utilizan portadas cuadradas de 180 px. En móvil web se reducen a 260 × 325 y 156 px. Cada fila contiene como máximo doce elementos, permite desplazamiento independiente y dispone de botones anterior/siguiente con ratón o trackpad; en pantallas táctiles las filas se deslizan con el dedo, llegan de borde a borde y se ajustan al margen de la página. En el teléfono, «Actualizar» es un icono para que el título de la fila quepa en una línea. Las flechas del teclado y las teclas Inicio/Fin desplazan el foco entre tarjetas.

El resto del inicio muestra lanzamientos del año, «Escuchado recientemente» y «Tus favoritas y playlists». No hay promoción grande de importación, disco decorativo ni pasos de bienvenida. Las métricas, el período de escucha y los avisos de sincronización están en «Más reproducidas». El estado completamente vacío ofrece búsqueda e importación en un bloque breve.

## Datos y acciones

- Las recomendaciones usan `/api/music/recommendations` con el algoritmo v2 descrito arriba. Se usan las portadas reales y no se crean estaciones ficticias.
- `GET /api/telemetry/recent?limit=12` devuelve `{ items: RankedTrack[] }`. Acepta límites enteros de 1 a 24. Ordena canciones únicas con escucha positiva por `lastPlayedAt` descendente y por ID para desempatar. Conserva las referencias de YouTube no guardadas y omite archivos locales eliminados; no exige alcanzar el 90 % de una canción.
- La colección comprende archivos locales y canciones guardadas de YouTube. Los álbumes recomendados se seleccionan por su año de publicación y afinidad; la fecha de guardado no se interpreta como fecha de lanzamiento.
- Seleccionar una canción reproduce esa fila desde la selección. El menú conserva favoritos, cola y playlists. Las tarjetas de colecciones abren sus vistas existentes.
- Los clientes muestran caché antes de actualizar. Un fallo al actualizar sugerencias conserva las portadas disponibles. Las actualizaciones de Windows conservan foco y desplazamiento; una renovación del tiempo escuchado no reconstruye filas idénticas.
- Tu resumen: la única entrada de «Tu resumen» en Inicio es una tarjeta del tamaño de una sugerencia, la primera de «Sugerencias para ti». Solo aparece mientras exista un resumen reciente sin ver (el mes cerrado en los últimos 35 días o el año, de diciembre a enero). No hay banner. Ver [system/recap.md](../system/recap.md).

## Revisión

Las pruebas de `home.spec.ts` cubren una colección de YouTube sin archivos locales, reproducción y cola, navegación a playlists, teclado, desplazamiento horizontal, caché, fallos del proveedor y estado vacío. Se ejecutan con Chromium y WebKit móvil. Las pruebas de telemetría comprueban escucha parcial, deduplicación, límites y archivos eliminados.

La revisión nativa usa `--visual-check <directorio> --visual-home-only` con datos y estado aislados. Genera capturas a 1360, 960 y 780 px y comprueba conservación de foco y desplazamiento tras actualizar el historial. La biblioteca de revisión debe estar poblada. Las capturas no modifican la biblioteca habitual.

## Android

Desde el 17 de noviembre de 2026, el inicio nativo de Android sigue esta jerarquía y añade arriba un acceso rápido al estilo de Spotify. Es exclusivo de Android: Windows y web no lo tienen.

- **Saludo:** «Buenos días», «Buenas tardes» o «Buenas noches» según la hora de America/Mexico_City, como título de la barra superior.
- **Acceso rápido:** dos columnas con hasta ocho mosaicos de 56 dp, sin duplicados. Muestra «Tus favoritas» (corazón verde sobre `#1C3528`), después los contextos recientes (playlist, álbum o artista) y por último las playlists. Se oculta si queda con menos de dos mosaicos.
- **Sugerencias para ti:** tarjetas de 260 × 325 dp con la portada completa y una franja de 65 dp. La franja usa el color dominante mezclado al 32 % sobre `#09090B`, oscurecido hasta lograr contraste AA, con el título en `#F4F4F5` y el artista en `#D4D4D8`. Un botón actualiza la selección. Sin caché se muestra «Buscando sugerencias…»; con caché se conservan las tarjetas mientras se actualizan.
- Le siguen «Lanzamientos de [año]», «Escuchado recientemente» y «Tus favoritas y playlists», con portadas de 156 dp. Los artistas son circulares.
- **Datos:** el proveedor Android `recommendations` filtra los lanzamientos del año en curso antes de limitar a doce. El ViewModel siembra con hasta tres artistas distintos y excluye biblioteca e historial. La selección se guarda una hora en DataStore.
- Las métricas, los períodos y el ranking están en «Más reproducidas».
