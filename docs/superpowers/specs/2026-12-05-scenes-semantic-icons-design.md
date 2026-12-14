# Iconografía semántica en Big Picture «Escenas» · Diseño

> **Categoría:** Spec de diseño · General (Big Picture) | **Plataformas:** Web/PWA, Windows, Android | **Tipo:** Diseño y contrato | **Estado:** Borrador aprobado en diseño (2026-12-05) | **Spec base:** [2026-11-27-big-picture-escenas-design.md](2026-11-27-big-picture-escenas-design.md) | **Código:** `shared/utils/kinetic.ts`, `shared/lyric-icons.json`, `tests/fixtures/kinetic-lyrics-contract.json`

## Por qué

En el diseño inicial de Big Picture «Escenas» ([2026-11-27-big-picture-escenas-design.md](2026-11-27-big-picture-escenas-design.md)), la variante `star` (`★`) se asignaba de forma determinista pero arbitraria al 10 % de las palabras mediante el hash FNV-1a. Eso provoca que palabras sin relación visual —como *«missing»*— muestren una estrella delante, mientras que palabras como *«star»* o *«stars»* pueden salir sin ella.

Esta especificación sustituye el icono aleatorio por **iconografía semántica bilingüe (español / inglés)**: cada icono aparece únicamente cuando la palabra cantada coincide con un concepto visual reconocible, utilizando siluetas vectoriales sólidas compartidas entre Web/PWA, Windows y Android.

## Modelo y contrato (`kinetic-lyrics-contract.json`)

### 1. Estilos de palabra (`WordStyle`) y campo `icon`

- `WORD_STYLES` pasa a `['plain', 'accent', 'icon', 'box']` (sustituye `'star'` por `'icon'`).
- `KineticWord` incorpora el campo opcional `icon`:
  - TypeScript: `icon?: LyricIcon` (omitido cuando `style !== 'icon'`).
  - C# (`Openfy.Core`): `string? Icon = null`.
  - Kotlin (`app.openfy.android.lyrics`): `val icon: LyricIcon? = null`.
- **Reparto base sin iconos aleatorios:** la tabla de pesos FNV-1a (`fnv1a("${trackId}:${lineIndex}:${wordIndex}") % 10`) reparte únicamente entre `plain` (50 %, índice `0`), `accent` (30 %, índice `1`) y `box` (20 %, índice `3`): `[0, 0, 0, 0, 0, 1, 1, 1, 3, 3]`. Se mantiene la regla de que un `box` nunca sigue a otro `box` (se convierte en `accent`).

### 2. Normalización y coincidencia semántica

Antes de consultar el diccionario de iconos, cada palabra se normaliza de forma idéntica en TypeScript, C# y Kotlin:

1. Descomposición Unicode `NFD` y eliminación de marcas combinadas (`\p{Mn}` / `NonSpacingMark`) para quitar tildes (`corazón` → `corazon`, `relámpago` → `relampago`).
2. Conversión a minúsculas invariantes (`toLowerCase()` / `ToLowerInvariant()` / `lowercase(Locale.ROOT)`).
3. Recorte de signos de puntuación y símbolos exteriores (todo carácter inicial o final fuera de `[\p{L}\p{N}]`, p. ej. `«Stars!»` → `stars`, `(amor)` → `amor`).
4. Eliminación del posesivo inglés final `'s` o `’s` seguido de un segundo recorte exterior (p. ej. `"Star's,"` → `star`).

### 3. Precedencia y regla anti-repetición

- Si la palabra normalizada coincide con una entrada del diccionario:
  - Si la palabra anterior (`result[result.length - 1]`) **no** tenía `style === 'icon'`, la palabra actual recibe `style = 'icon'` e `icon = <clave>`.
  - Si la palabra anterior ya tenía `style === 'icon'` (p. ej. *«love, love»* o *«star, stars»*), la palabra actual **no** muestra icono y pasa a `style = 'accent'` para evitar saturar estribillos repetitivos.
- La coincidencia semántica tiene prioridad sobre el estilo base del hash (`plain`/`accent`/`box`), de modo que palabras clave nunca pierdan su icono por haber caído en `plain` o `box`.
- La regla anti-repetición es local a la palabra inmediatamente anterior en la secuencia plana `kineticWords`; si hay otra palabra en medio (*«count the stars»* / *«under the stars»*), ambas mantienen su icono.

## Catálogo semántico (33 siluetas sólidas)

### Core y elementos naturales (18)

| Clave | Inclinación | Palabras clave (normalizadas, ES / EN) |
|---|---|---|
| `star` | `-11°` | `star`, `stars`, `starlight`, `starry`, `superstar`, `estrella`, `estrellas`, `estelar`, `lucero` |
| `sparkle` | `-8°` | `magic`, `shine`, `shining`, `glow`, `sparkle`, `sparkles`, `magia`, `brillar`, `brillo`, `destello`, `destellos` |
| `heart` | `0°` | `heart`, `hearts`, `heartbeat`, `love`, `loves`, `loved`, `lover`, `lovers`, `loving`, `corazon`, `corazones`, `amor`, `amores`, `latido`, `latidos` |
| `brokenHeart` | `0°` | `heartbreak`, `heartbroken`, `heartache`, `desamor` |
| `moon` | `-8°` | `moon`, `moonlight`, `moonbeam`, `luna`, `lunar`, `lunita` |
| `sun` | `0°` | `sun`, `sunshine`, `sunlight`, `sunrise`, `sunset`, `sol`, `soleado`, `amanecer`, `atardecer` |
| `fire` | `0°` | `fire`, `fires`, `flame`, `flames`, `burn`, `burning`, `fuego`, `llama`, `llamas`, `ardiendo` |
| `bolt` | `-10°` | `lightning`, `thunder`, `electric`, `spark`, `sparks`, `rayo`, `rayos`, `trueno`, `truenos`, `relampago`, `chispa`, `chispas` |
| `drop` | `0°` | `rain`, `raining`, `rainy`, `raindrop`, `raindrops`, `tear`, `tears`, `teardrop`, `lluvia`, `llover`, `gota`, `gotas`, `lagrima`, `lagrimas` |
| `cloud` | `0°` | `cloud`, `clouds`, `cloudy`, `nube`, `nubes`, `nublado` |
| `snow` | `0°` | `snow`, `snowing`, `ice`, `frozen`, `winter`, `nieve`, `hielo`, `congelado`, `invierno` |
| `wave` | `0°` | `wave`, `waves`, `ocean`, `sea`, `tide`, `ola`, `olas`, `oceano`, `mar`, `marea` |
| `leaf` | `-8°` | `leaf`, `leaves`, `tree`, `forest`, `autumn`, `hoja`, `hojas`, `arbol`, `bosque`, `otono` |
| `flower` | `0°` | `flower`, `flowers`, `rose`, `roses`, `flor`, `flores`, `rosa`, `rosas` |
| `butterfly` | `0°` | `butterfly`, `butterflies`, `mariposa`, `mariposas` |
| `planet` | `-11°` | `planet`, `planets`, `universe`, `galaxy`, `space`, `cosmos`, `orbit`, `planeta`, `planetas`, `universo`, `galaxia`, `espacio`, `orbita` |
| `globe` | `0°` | `world`, `earth`, `globe`, `mundo`, `tierra` |
| `wing` | `-8°` | `wing`, `wings`, `angel`, `angels`, `fly`, `flying`, `ala`, `alas`, `angeles`, `volar`, `vuelo` |

### Emoción, fantasía y símbolos (15)

| Clave | Inclinación | Palabras clave (normalizadas, ES / EN) |
|---|---|---|
| `eye` | `0°` | `eye`, `eyes`, `gaze`, `ojo`, `ojos`, `mirada` |
| `lips` | `0°` | `kiss`, `kisses`, `kissing`, `lips`, `beso`, `besos`, `besar`, `labios` |
| `ghost` | `0°` | `ghost`, `ghosts`, `phantom`, `spirit`, `fantasma`, `fantasmas`, `espectro` |
| `skull` | `0°` | `skull`, `skulls`, `bones`, `calavera`, `huesos` |
| `crown` | `0°` | `crown`, `king`, `queen`, `corona`, `rey`, `reina` |
| `diamond` | `0°` | `diamond`, `diamonds`, `gem`, `diamante`, `diamantes`, `joya` |
| `infinity` | `0°` | `infinity`, `infinite`, `forever`, `endless`, `eternal`, `eternity`, `infinito`, `siempre`, `eterno`, `eternidad` |
| `hourglass` | `0°` | `midnight`, `clock`, `hourglass`, `medianoche`, `reloj` |
| `key` | `-10°` | `key`, `keys`, `unlock`, `llave`, `llaves`, `clave` |
| `lock` | `0°` | `lock`, `locked`, `cage`, `chain`, `chains`, `candado`, `jaula`, `cadena`, `cadenas` |
| `music` | `-6°` | `music`, `song`, `songs`, `melody`, `sing`, `singing`, `musica`, `cancion`, `canciones`, `melodia`, `cantar`, `ritmo`, `rhythm` |
| `vinyl` | `0°` | `vinyl`, `record`, `stereo`, `radio`, `vinilo`, `disco` |
| `mic` | `-8°` | `mic`, `microphone`, `voice`, `scream`, `microfono`, `voz`, `grito`, `gritar` |
| `wine` | `0°` | `wine`, `champagne`, `cheers`, `toast`, `vino`, `copa`, `brindis`, `brindar` |
| `home` | `0°` | `home`, `house`, `casa`, `hogar` |

> Se excluyen de forma deliberada términos demasiado genéricos (`time`/`tiempo`, `night`/`noche`, `day`/`dia`, `sky`/`cielo`) para mantener los iconos como acentos visuales de alto impacto.

## Renderizado vectorial multiplataforma

- **Fuente única de geometría:** `shared/lyric-icons.json` almacena para cada una de las 33 claves un objeto `{ "paths": string[], "tilt": number }` en sistema de coordenadas `0 0 24 24`, usando sintaxis SVG estándar compatible simultáneamente con:
  - Web (`<svg viewBox="0 0 24 24" fill="currentColor" fill-rule="evenodd">`),
  - Windows WinUI (`XamlReader.Load` sobre `Path` con `FillRule="EvenOdd"` y espacios explícitos alrededor de comandos),
  - Android Jetpack Compose (`PathParser().parsePathString(d).toPath()` con `PathFillType.EvenOdd`).
- **Estilo y proporciones:** todos los iconos son siluetas sólidas rellenas con el color de acento activo de la escena (`--scenes-accent` / `accentColor`), sin depender de fuentes del sistema ni emojis de color. Se colocan delante de la palabra actual (`0.72em` de tamaño, separación `0.17em`, rotación `tilt` en grados).
- **Alcance en la pila:** solo la palabra actual (`role === 'current'`) renderiza el icono; las palabras vecinas (`prev`, `next`) continúan mostrando únicamente texto atenuado.
- **Scrim, ajuste de ancho y pulso:**
  - En Web (`BigPictureScenes.vue`), `lyricScrim()` usa el techo `0.32` tanto para `'accent'` como para `'icon'`.
  - En Windows (`PlayerWindow.Scenes.cs`), `scenesCurrent` contiene un `InlineUIContainer` (o un `StackPanel` horizontal junto a `scenesCurrent`) dimensionado a `0.72 * fontSize` con `0.17 * fontSize` de separación para que `Measure` y el ajuste a `available` tengan en cuenta el ancho del icono igual que en Web y Android.
  - En Android (`BigPictureScenes.kt`), `fitWordPx`, `CurrentWord` y `wordOnsetPulse` (énfasis `1.38`) sustituyen `WordStyle.Star` por `WordStyle.Icon` y dibujan el icono desde la geometría vectorial compartida (sin caracteres Unicode).

## Verificación y contrato

1. Actualizar `scripts/create-kinetic-contract.mts` incluyendo canciones de prueba con palabras temáticas (p. ej. *«stars»*, *«corazón»*, *«love, love»*, signos de puntuación y posesivos `'s`) y regenerar `tests/fixtures/kinetic-lyrics-contract.json`.
2. Verificar en los tres suites unitarios que todas las implementaciones (`kinetic.ts`, `Kinetic.cs`, `Kinetic.kt`) producen exactamente los mismos estilos e iconos, y que nunca hay dos `'icon'` ni dos `'box'` seguidos:
   - `npx vitest run tests/unit/kinetic.test.ts`
   - `dotnet test desktop/Openfy.Tests -c Release --filter "FullyQualifiedName~KineticTests"`
   - `KineticContractTest` en Android (`./gradlew testDebugUnitTest --tests "app.openfy.android.KineticContractTest"`).
3. Validar compilación y pruebas visuales/E2E (`npm run typecheck`, `tests/e2e/big-picture-scenes.spec.ts`).
