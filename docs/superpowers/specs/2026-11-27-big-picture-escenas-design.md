# Big Picture «Escenas» · Diseño

> **Categoría:** Spec de diseño · General (Big Picture) | **Plataformas:** Web/PWA, Windows, Android | **Tipo:** Diseño y contrato | **Estado:** Borrador (B0, antes de la Puerta 1) | **Plan:** [2026-11-27-big-picture-escenas.md](../plans/2026-11-27-big-picture-escenas.md) | **Código:** `shared/utils/kinetic.ts`, `tests/fixtures/kinetic-lyrics-contract.json`

## Por qué

Big Picture tiene un solo diseño (portada y letra en `cover`/`split`/`stacked`, ver [big-picture.md](../../general/big-picture.md)). Esta spec introduce los **tipos de Big Picture** y define el primero nuevo, **Escenas**, a partir del video de referencia del dueño (`output/colorful-qa/big-picture-scenes/reference/`, monitor superior).

El otro estilo del video, el del portátil («Palabra»: fondo de portada desenfocado con una sola palabra enorme en 3D), queda para una fase posterior. Esta fase solo deja preparada la infraestructura de tipos.

## Tipos

| Tipo | Valor guardado | Estado |
|---|---|---|
| Clásico | `classic` | El diseño actual, sin cambios. Es el valor por defecto y el que se usa si el valor guardado es desconocido. |
| Escenas | `scenes` | Esta spec |

Regla: `bigPictureStyle(value)` (`kinetic.ts` ↔ `Kinetic.cs` ↔ `Kinetic.kt`).

**Dónde se elige:**
- En Personalización, con el ajuste «Estilo de Big Picture», guardado por dispositivo:
  - web: localStorage `openfy-big-picture-style`;
  - Windows: `DesktopSettings.BigPictureStyle` en `settings.json`;
  - Android: DataStore `openfy`, clave `bigPictureStyle`.
- En la barra superior de Big Picture, con un botón que alterna Clásico ↔ Escenas y guarda el mismo ajuste.

## Escenas: anatomía

1. **Escena generativa a pantalla completa.** Es un shader de un único pase, sin geometría real. Las tres escenas de F1 salen del video:

   | Escena | Descripción |
   |---|---|
   | `aurora` | Mitad superior: cortinas de aurora verde y violeta. Mitad inferior: un mar oscuro de curvas topográficas claras que se desplazan lentamente hacia el espectador. El horizonte queda al 45 % de la altura. |
   | `relief` | Terreno en perspectiva de 3/4, dibujado con filas de puntos y trazos claros (un height-field con ruido), sobre negro con una viñeta de color en los bordes (magenta en el video). |
   | `contours` | Líneas paralelas casi blancas sobre negro. Se curvan como curvas de nivel y una onda las deforma de derecha a izquierda. |

   - **Tinte:** el color dominante de cada escena se obtiene de la portada, con la gradación de `ambient.ts`. Los valores del video sirven de referencia y de respaldo.
   - **Audio:** el grave modula la amplitud del relieve y del oleaje, y el agudo modula el brillo de los trazos.
   - **Android:** sin analizador de audio. El pulso nace de los inicios de palabra del contrato, sin pedir el permiso de micrófono.

2. **Pila cinética.** Va alineada a la izquierda, en el tercio izquierdo, centrada en vertical, y tiene tres renglones:
   - anterior: pequeño (~0,28 del actual) y atenuado (55 %);
   - **actual: enorme** (~11 % de la altura de la ventana), en una fuente pesada y redondeada;
   - siguiente: pequeño y atenuado.

   **Variantes de la palabra actual**, deterministas (`wordStyle`):

   | Variante | Aspecto |
   |---|---|
   | `plain` | Relleno claro de la escena |
   | `accent` | Relleno en el color de acento (verde lima, rosa o cian según la escena) |
   | `star` | `★` del color de acento antes de la palabra |
   | `box` | Caja rectangular de acento detrás de la palabra, con el texto en el color que contrasta. Nunca aparece en dos palabras seguidas. |

   **Movimiento:**
   - La palabra entra en 180 ms (`wordInMs`): sube unos 12 px y pasa de una escala de 0,92 a 1, mientras la anterior se encoge hacia arriba.
   - El progreso dentro de la palabra (`progress`) puede dar un leve aumento de peso o brillo; no lleva barrido de color.

3. **Cambio de escena por sección.**
   - Una sección empieza tras 3,5 s de silencio entre versos o cada 8 versos.
   - Las escenas rotan a partir de un desplazamiento derivado del `trackId`.
   - El cambio es un fundido de 1200 ms (`sceneFadeMs`) en el shader.

4. **El resto no cambia.** Dock, reposo (a los 4 s), «A continuación» y expansión se mantienen. La región de la tarjeta se compone sobre la escena.

## Contrato (`kinetic-lyrics-contract.json`)

| Regla | Comportamiento |
|---|---|
| `interpolateWords(line, nextTime)` | Respeta los tiempos reales por palabra (los finales siguen `activeLyricsWord`). Sin ellos, reparte la duración del verso entre sus palabras: 120 ms fijos por palabra y el resto según el número de letras. La duración es `end` o el siguiente verso; sin ninguno de los dos, 0,4 s por palabra; como máximo, 0,9 s por palabra. Los valores se redondean a milisegundos. |
| `kineticWords(lines, trackId)` | Lista plana de palabras de la canción, con `line`, `word` y `style`. Los versos vacíos (marcas instrumentales) no aportan palabras. |
| `kineticStack(words, t)` | La palabra actual permanece 1,5 s después de terminar (`linger`). Las vecinas desaparecen si las separa un silencio de 3,5 s o más (`gap`). Si no hay nada en pantalla, la siguiente palabra se anuncia 1 s antes (`lead`). |
| `sceneSections` / `sceneAt` | Secciones con su inicio y su escena. Sin letra hay una sola sección, que usa la escena del desplazamiento del tema. |
| `fnv1a` | FNV-1a de 32 bits sobre los bytes UTF-8. |

El generador `scripts/create-kinetic-contract.mts` regenera la fixture a partir de `kinetic.ts`. Su diff se revisa a mano, porque la fixture fija los gemelos de C# y Kotlin.

## Estados

| Estado | Comportamiento |
|---|---|
| Letra sincronizada (palabras reales o interpoladas) | Escena con la pila |
| Sin letra sincronizada (`plain`, `instrumental`, `not_found`, error) | Escena de fondo con el diseño portada actual (`bigPictureLyrics`) encima |
| Cargando letra | Escena sin pila; la letra aparece sin animación |
| Movimiento reducido o efectos desactivados | Fotograma fijo de la escena; las palabras cambian con un fundido de 120 ms sin desplazamiento; no hay fundido animado entre escenas |
| Android API 29–32 (sin AGSL) | Degradado de respaldo de `AmbientArtwork.kt` con la pila completa encima |
| Teléfono horizontal | La pila ocupa la mitad izquierda; la palabra actual mide ~14 % de la altura |

## Accesibilidad

- **Contraste:** la palabra actual y la variante `box` cumplen AA (4,5:1) sobre el área de la escena que tienen detrás. Para garantizarlo, la escena se oscurece localmente detrás de la pila con un degradado radial. Haiku lo valida en la Puerta 1.
- **Lectores de pantalla:** reciben el verso completo (región `aria-live="off"`, como hoy), no palabra a palabra.
- **Teclado y foco:** el dock conserva el foco y el teclado actuales. El botón de alternar es accesible y lleva la etiqueta «Cambiar estilo de Big Picture».

## Pendiente de la Puerta 1

- Fuente: hoy el repositorio no empaqueta ninguna fuente pesada. Se proponen tres candidatas OFL en los mockups y se empaqueta la elegida en web, Windows y Android.
- Paletas de acento por escena y tinte desde la portada frente a paletas fijas del video.
- Peso relativo de las variantes de estilo (hoy 50 % `plain`, 20 % `accent`, 10 % `star`, 20 % `box`).
