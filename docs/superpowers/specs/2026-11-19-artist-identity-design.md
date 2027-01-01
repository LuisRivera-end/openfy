# Identidad visual de artista

> **Categoría:** Spec de diseño · General (Diseño UI) | **Plataformas:** Windows, Web/PWA, Android, iOS | **Estado:** Implementado con degradado fijo en Windows y web/PWA

Fecha: 19 de noviembre de 2026. Alcance: Windows nativo, web/PWA y Android nativo.

## Problema

La página de artista era una tarjeta oscura con el banner y una sombra negra, seguida del catálogo sobre el gris de siempre. Todos los artistas se veían iguales. El «Resultado más relevante» de la búsqueda era una tarjeta neutra de 180 px.

## Idea

El banner o, en su ausencia, el retrato proporciona la paleta. La foto y el vídeo editorial comparten el mismo fundido. El nombre y las acciones se centran sobre la parte inferior de la cabecera en escritorio.

## Tokens

La regla `artistTheme` (más abajo) devuelve:

| Token | Uso |
| --- | --- |
| `base` | Tono superior del fondo y de la barra compacta. |
| `secondary` | Tono intermedio del degradado. |
| `deep` | Tono inferior e icono del botón de reproducir. |
| `surface` | Filas de la tabla en hover/selección y botones de cristal. |
| `neutral` | `true` cuando la imagen es casi gris (por ejemplo, retratos en blanco y negro). |

- El texto principal es blanco y el secundario usa `#D4D4DC`. Los límites de luminancia de la paleta se describen en la regla de color.
- En Windows y web/PWA, el borde inferior conserva `deep` en los perfiles del catálogo. Android termina con una transición al fondo de la aplicación.

## Composición

El degradado se mide sobre el alto visible de la ventana. Al desplazar el catálogo, una misma fila pasa del tono profundo al secundario y después al color base. Al regresar, recorre esos tonos en orden inverso.

- La cabecera ocupa todo el ancho del área de contenido. En la web, la foto o vídeo se extiende desde el buscador y la barra de regreso hasta el nombre y los controles. El fundido protege la lectura sobre fotogramas claros y conecta la cabecera con las canciones. La navegación lateral, el buscador, el perfil y el reproductor toman tonos del mismo artista mientras la ficha está abierta.
- El botón circular de información de la cabecera abre un diálogo con el retrato y la biografía, en la web, Windows y Android. Desde el 2026-11-20 no hay sección «Acerca de» en el cuerpo de la página (como en Apple Music): la biografía solo se repite en ese diálogo. Los controles y la biografía conservan su propio foco y destino al cerrar.
- En escritorio el último lanzamiento queda a la izquierda y las canciones populares a la derecha. En paneles compactos se apilan con el lanzamiento arriba.
- Sin banner se muestra el retrato redondo sobre un resplandor tenue del color del artista.
- En Windows y web/PWA el degradado vertical se fija a la ventana según `tests/fixtures/artist-viewport-contract.json`. Sigue a iOS Clásico y Glass (`ArtistPage.swift`), con `base` hasta el 42 %, `secondary` al 72 % y `deep` al 100 %. La cabecera se funde con el color visible y la barra compacta toma `base`. Android conserva las transiciones entre secciones.
- Botón de reproducir: un disco blanco de 56 px con el icono en `deep`. «Aleatorio» y «Volver a buscar» usan una superficie con blanco al 12 % sobre `deep`, y al 18 % al pasar el puntero.
- El foco de teclado es un anillo blanco de 2 px con un separador de 2 px de `base`.

## Vídeo de la cabecera

- Fuente: el vídeo editorial del artista en Apple Music (`motionArtistWide16x9`, y si no existe `motionArtistFullscreen16x9`). Se usa el mismo endpoint no oficial que las portadas animadas (`docs/system/motion-art.md`).
- Se resuelve en el servidor (web y Windows) con `POST /api/motion/resolve` y `{ entry: { source: 'artist', artistId, name, albums } }`. Android lo resuelve en el teléfono con `MotionRepository`.
- Coincidencia estricta: el mismo nombre de artista (`metadataKey`) y al menos uno de los títulos de álbumes o singles que ofrece YouTube Music en el catálogo de ese artista en Apple. Si hay duda, no se muestra vídeo.
- Se reproduce silenciado y en bucle, con un fundido al primer fotograma, y se pausa al salir de la vista o al ocultar la ventana.
- Respaldo: el banner fijo de YouTube Music, sin mensajes de error.
- Lo desactivan «Portadas animadas» apagado, «Movimiento ambiental» apagado, el movimiento reducido del sistema, el ahorro de datos o la red medida, y `OPENFY_MOTION_ART=off`.
- Caché: `motion-cache/` usa una clave SHA-256 que incluye el identificador de origen, el nombre normalizado y los lanzamientos que respaldan la coincidencia. Nunca se fija y entra en la expulsión por encima de 1 GB. La variante elegida es H.264 de hasta 1920 px de ancho.

## «Resultado más relevante»

```
┌───────────────────────────────┐
│ ◯ retrato 120 px              │  degradado base → deep
│                               │  de la paleta del resultado
│ Rauw Alejandro (32 px bold)   │
│ Artista                (●▶)   │  ← el botón aparece con hover o foco;
└───────────────────────────────┘    siempre visible en táctil
```

- Ocupa toda la columna de 1 fr; el límite de 180 px se elimina.
- La paleta se calcula con la misma regla sobre la imagen del resultado: el retrato del artista, la portada del álbum o la miniatura de la canción. Si el artista ya se abrió en esta sesión, se reutiliza la paleta de su página (caché en memoria por `youtube:<id>`) para que la búsqueda y la página coincidan.
- La línea de tipo dice «Artista», «Canción · <artista>» o «Álbum · <artista>».
- Pulsar la tarjeta abre el artista o el álbum, o reproduce la canción. El botón de reproducir reproduce las canciones populares del artista, el álbum o la canción.

## Artista de la biblioteca

«Artista en tu biblioteca» usa la misma regla sobre su retrato: la cabecera y el fondo toman `base` y `deep`. No lleva vídeo.

## Regla `artistTheme`

Las implementaciones gemelas son `shared/utils/artist-theme.ts`, `desktop/Openfy.Core/ArtistTheme.cs`, `ios/Openfy/UI/Detail/DetailTint.swift` y `android/app/src/main/java/app/openfy/android/ui/ArtistTheme.kt`. La fijación es `tests/fixtures/artist-theme-contract.json`, con una tolerancia de ±2 por canal en las salidas hex.

Entrada: una muestra de 16 × 16 píxeles RGB de la imagen (256 píxeles). Cada plataforma reduce la imagen con su API y convierte a RGB. Si falta la imagen, se devuelve el tema neutro.

1. Para cada píxel con canales en 0..1: `max`, `min` y `croma = max − min`. Se calcula también el tono HSL en grados.
2. Los píxeles con `max < 0.08` o `min > 0.92` (casi negros o casi blancos) no votan tono, pero sí cuentan para el croma medio.
3. Hay 12 cubetas de tono de 30° (la cubeta 0 cubre [0°, 30°)). Cada píxel que vota suma su `croma` como peso y suma `croma × (r, g, b)` al color de la cubeta.
4. `cromaMedio` es la media de los cromas de los 256 píxeles. Si `cromaMedio < 0.08` o el peso total votado es 0, el tema es **neutro**: `base` = HSL(220°, 0.08, 0.12), `secondary` = HSL(225°, 0.06, 0.10) y `neutral = true`.
5. Si no, la cubeta de mayor peso es la dominante (con empate gana el índice menor). Su color medio ponderado se pasa a HSL; la saturación se ajusta a [0.28, 0.58] y la luminosidad HSL a [0.12, 0.20]. El resultado es `base`.
6. `secondary`: la cubeta de mayor peso cuya distancia circular a la dominante sea ≥ 2 cubetas y cuyo peso sea ≥ 0.15 × el peso de la dominante (con empate gana el índice menor). Se le aplican los mismos ajustes que a `base`. Si no existe, es `base` con el tono girado +20°.
7. Si la luminancia relativa supera 0.040 para `base` o 0.032 para `secondary`, se reduce la luminosidad HSL por bisección en 24 iteraciones hasta cumplir el límite.
8. `deep` = HSL(base.h, base.s × 0.85, base.l × 0.55).
9. `surface` mezcla `base` con blanco al 7 % si la luminancia se mantiene en 0.068 o menos. Cuando la mezcla supera ese valor, multiplica cada canal de la base por 1.18 y lo limita a 1.
10. Las salidas son `#rrggbb` en minúsculas, con cada canal redondeado (`Math.round`, *round half away from zero* en C# y Kotlin, `MidpointRounding.AwayFromZero`).

La luminancia relativa WCAG: cada canal sRGB se linealiza con `c ≤ 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ^ 2.4`, y luego `0.2126 R + 0.7152 G + 0.0722 B`.

## Revisión editorial v2 (25 de noviembre de 2026)

Para equiparar la calidad visual de escritorio (web y Windows nativo) con la experiencia móvil y el estándar editorial de Apple Music —llevando las mejoras también a PWA y Android— se aplicaron los siguientes ajustes transversales:

- **Paleta profunda `artistTheme` v2:** el techo de luminancia baja de `0.14` a `0.040` (`0.032` para `secondary`, `0.068` para `surface`), la saturación se acota a `[0.28, 0.58]` y la luminosidad base a `[0.12, 0.20]`. El tema neutro pasa de gris azulado lavado (`#3f4a5a`) a carbón profundo (`#1c1e21` / `#18191b` / `#101012` / `#2c2e31`). El texto secundario usa `#D4D4DC` (contraste ≥ 7:1 sobre cualquier superficie).
- **Hero editorial alto y centrado:** en escritorio y móvil, el banner o vídeo se encuadra estrictamente dentro del área de contenido (sin invadir la barra lateral), con recorte superior al `22 %`, altura generosa (`420–600 px` en escritorio), título display centrado sin etiqueta «Artista» en perfiles remotos y controles simétricos `[i] (▶) [🔀]` integrados dentro del degradado inferior. En Windows, la detección de bitmaps cacheados ya decodificados garantiza que los scrims siempre se dibujen y el contenedor exterior recortado 1:1 al scroll impide cualquier fuga del banner detrás de la barra superior o la lista al desplazarse.
- **Barra superior de alto contraste y estado compacto al hacer scroll:** controles en cristal oscuro legible sobre fotografías claras y barra superior reactiva con fondo profundo + título compacto + botón rápido de reproducción al superar el título del hero.
- **Bloque «Último lanzamiento» + «Canciones populares»:** tarjeta horizontal compacta de «Último lanzamiento» a la **izquierda** en escritorio (arriba en móvil/Android) y «Canciones populares ›» a la **derecha** en rejilla limpia de 2–3 columnas (hasta 9 canciones sin cabeceras de tabla, sin repetir el nombre del artista ni scrollbars anidados en Windows; se rellenan hasta 9 desde la playlist suplementaria cuando ya se consulta).
- **Carruseles horizontales limpios:** «Álbumes ›», «Singles y EPs ›» (expandibles desde el encabezado, con hasta 12 lanzamientos iniciales y solo el año como subtítulo) y «Fans también escuchan» en una sola fila horizontal con retratos circulares centrados sin texto «Artista».

## Calidad mínima

- Movimiento reducido: no hay vídeo y la barra cambia de color sin transición.
- El foco de teclado es visible sobre cualquier color.
- El contraste AA lo garantiza la regla.
- El diseño se adapta hasta 360 px de ancho.
- Ningún log incluye URL firmadas ni consultas del proveedor.
