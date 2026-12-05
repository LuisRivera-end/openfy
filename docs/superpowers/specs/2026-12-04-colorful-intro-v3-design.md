# Intro Colorful v3: vista fiel por dispositivo, bilingüe y con audio (18 s)

Fecha: 2026-12-04. Evoluciona [2026-12-04-colorful-intro-v2.md](2026-12-04-colorful-intro-v2.md) sustituyendo las tarjetas abstractas de estilos por una vista fiel de la interfaz de Openfy adaptada al dispositivo, acortando la duración a **18 segundos**, añadiendo **audio sincronizado a 80 BPM**, soporte **bilingüe (español e inglés)** y controles ocultos hasta detectar interacción en pantalla.

Las tres plataformas —Web/PWA (`app/components/ColorfulIntro.vue`), Windows (`desktop/Openfy.Windows/Views/MainWindow.ColorfulIntro.cs`) y Android (`android/app/src/main/java/app/openfy/android/ui/ColorfulIntro.kt`)— comparten la misma línea de tiempo de 18.0 s, el mismo motor de paletas y la misma pista de audio.

## Principios y restricciones de portabilidad

- **Animaciones portables:** se animan únicamente transformaciones (`translate`, `scale`, rotación 2D, `rotateX`/`rotateY` con perspectiva), opacidad, interpolación de colores de paleta y posiciones de gradiente. No se animan `filter: blur()` ni propiedades de layout por fotograma.
- **Un solo reloj de tiempo:** GSAP en Web, `CompositionTarget.Rendering` en Windows y `withFrameNanos` en Android (lectura en `graphicsLayer` y trazado de `Canvas`, sin recomposiciones por fotograma).
- **Paletas reales:** todos los colores salen de `PALETTE_PRESETS` y `themePalette` / `Palette` de cada plataforma (y `materialColorSchemeFromSeed` para `Material` en Android). No se definen hex inventados para los temas.
- **Accesibilidad y movimiento reducido:** si el sistema o la preferencia de Openfy tienen movimiento reducido activo, se salta directo al fotograma final estático, sin partículas, sin bucles, sin audio y con el botón principal interactivo desde el primer instante.

## Controles ocultos hasta interacción

- Durante la reproducción normal del tráiler, la pantalla se muestra completamente limpia (sin botón «Saltar» / «Skip» ni controles de audio visibles).
- **Detección de toque/interacción:** un toque o clic en la pantalla (o navegación por teclado con `Tab`) revela con un fundido suave en la esquina superior derecha la barra flotante de controles:
  1. Botón de audio (silenciar / activar sonido).
  2. Botón **`Saltar`** (ES) / **`Skip`** (EN).
- El primer toque en pantalla **solo muestra los controles**; no cierra la intro por accidente. Si pasan **3.0 s** sin nueva interacción mientras sigue corriendo la línea de tiempo principal, los controles vuelven a ocultarse suavemente.
- **Cierre inmediato:** pulsar `Saltar`/`Skip`, pulsar `Escape` (o `Enter` cuando el foco esté en un botón de acción) o el botón **Atrás** del sistema en Android cierra la intro y abre Novedades.
- En el fotograma final interactivo (desde los 16.9 s o con movimiento reducido), el botón `Explorar Colorful` / `Explore Colorful` es visible e interactivo directamente.

## Idioma bilingüe (ES / EN)

Todo el texto visible y accesible del tráiler sigue el idioma activo de la aplicación (`es-MX` o `en-US`, resuelto por `useI18n()` en Web, `Locales.T` en Windows y los recursos localizados / `OpenfyStrings` en Android):

| Elemento | Español (`es-MX`) | Inglés (`en-US`) |
|---|---|---|
| Nombre accesible del diálogo | `Novedades: Colorful` | `What's new: Colorful` |
| Kicker superior | `Novedades · Openfy {version}` | `What's new · Openfy {version}` |
| Título principal | `Colorful` | `Colorful` |
| Subtítulo bajo `Colorful` | `Actualización` | `Update` |
| Botón saltar | `Saltar` | `Skip` |
| Control de audio (aria) | `Silenciar sonido` / `Activar sonido` | `Mute sound` / `Unmute sound` |
| Nombres de colores | `PALETTE_PRESETS[i].name.es` | `PALETTE_PRESETS[i].name.en` |
| Descripciones de estilo | `settings.personalization.themes.<id>.philosophy` | `settings.personalization.themes.<id>.philosophy` |
| Interfaz simulada de Openfy | Claves existentes (`home.title`, `home.suggestionsTitle`, `home.releasesOfYear`, `nav.*`, `common.refresh`, `search.placeholder`, `home.importMusic`, etc.) | Mismas claves en `en-US.json` / recursos Android `values-en` |
| Botón final (CTA) | `Explorar Colorful` | `Explore Colorful` |
| Crédito final | `Colorful nació de una idea de mile.rodrizz` | `Colorful started from an idea by mile.rodrizz` |

Las claves nuevas de la intro se colocan bajo `colorfulIntro.*` en `shared/locales/es-MX.json` y `shared/locales/en-US.json` (consumidas por Web y Windows) y su equivalente en Android (`values/strings.xml`, `values-en/strings.xml` y `OpenfyStrings`). Las 3 tarjetas de novedades del cierre leen los 3 primeros elementos `new` de la entrada `0.9.0` cuando el idioma es español, o las 3 claves localizadas `colorfulIntro.highlights.0..2` cuando el idioma es inglés (sin alterar el formato de `shared/release-notes.json` ni los contratos de `release-notes-contract.json`).

## Vista fiel de Openfy por dispositivo

La sección central reemplaza las tarjetas en abanico por una maqueta fiel de la pantalla **Inicio** de Openfy, acompañada en la parte superior por una píldora indicadora (`HUD`) con los estilos del dispositivo y la ficha del color activo (punto de color + nombre localizado):

- **Modo escritorio** (Windows nativo y Web con ancho ≥ 761 px):
  - Barra lateral real: logotipo `openfy.` teñido con el acento, `Inicio` activo, `Tu biblioteca`, `Tu colección` (`Más reproducidas`, `Tus favoritas` con mosaico de acento, `Descargas`), bloque `Crear playlist` y pie con `Ajustes` y `Conectado a tu PC`.
  - Barra superior real: campo `¿Qué quieres escuchar?`, botón `+ Importar música` e icono de ajustes.
  - Cuerpo de `Inicio`: título `Inicio`, fila `Sugerencias para ti` con 4 tarjetas verticales 4:5 (portada completa arriba, franja inferior teñida del color de la portada, botón de reproducción con el acento en la esquina superior derecha y menú `⋯`), y fila `Lanzamientos de 2026` con portadas cuadradas.
  - Reproductor inferior fiel a cada estilo:
    - **`Glass`:** píldora flotante translúcida con halo ambiental suave y borde cristalino.
    - **`Clay`:** barra lateral y barra superior separadas en islas redondeadas con relieve táctil (realce superior, sombra interior inferior y sombra de contacto), buscador e ítem activo en hueco hundido (`well`), reproductor flotante de arcilla y botón de reproducción *pebble*.
    - **`Minimal`:** sin sombras ni desenfoque, separadores de 1 px, controles con contorno fino y reproductor anclado de lado a lado en la base (pista a la izquierda, 5 controles al centro y herramientas + volumen a la derecha).
- **Modo móvil** (Android nativo y Web con ancho < 761 px):
  - Marco de teléfono compacto con cabecera `openfy.` + botón de ajustes, buscador `¿Qué quieres escuchar?`, título `Inicio`, fila `Sugerencias para ti` (con icono de refresco `↻` y tarjetas verticales 4:5 asomándose por el borde derecho), fila `Lanzamientos de 2026` asomándose al borde derecho, minirreproductor real y barra de 4 pestañas (`Inicio`, `Buscar`, `Biblioteca`, `Descargas`).
  - Mutación real por estilo:
    - **`Glass`:** minirreproductor y barra de pestañas flotantes en píldora con burbuja *Liquid Glass* en `Inicio`.
    - **`Clay`:** tarjetas y contenedores esculpidos en arcilla, buscador e indicador de pestaña en hueco hundido (`well`) y botón *pebble*.
    - **`Minimal`:** superficies planas con bordes de 1 px, minirreproductor anclado de lado a lado pegado sobre la barra de pestañas anclada y barra superior de acento de 2 px en `Inicio`.
    - **`Material` (solo Android):** contenedores tonales de Material 3 generados con `materialColorSchemeFromSeed`, indicador en cápsula tonal sobre la pestaña activa y elevación tonal propia de Material You.

## Tabla de tiempos (18.0 s totales · pulso de 80 BPM = 0.75 s)

| Inicio (s) | Fin (s) | Fase | Qué ocurre |
|---|---|---|---|
| 0.00 | 0.94 | Ignición y órbita | Chispa blanca central y 12 partículas ordenadas por tono salen en anillo, giran 120° y convergen al centro. |
| 0.95 | 18.0 | Ambiente | Las 4 manchas radiales se reparten y derivan suavemente en bucle hasta el cierre (detenidas en movimiento reducido). |
| 0.98 | 1.55 | Logo y ondas | El logo de Openfy entra con rebote (`back.out(2.2)`), halo radial y dos anillos de choque. |
| 1.55 | 2.05 | El logo sube | El logo escala a `0.4` y sube `-28 vh`. |
| 1.75 | 2.65 | Título 3D y subtítulo | Las letras de `Colorful` convergen en 3D desde el centro; el kicker entra a 2.20 s y el subtítulo `Actualización`/`Update` aparece debajo del título a 2.30 s (`y +10→0`, opacidad `0→0.88`). |
| 2.62 | 3.18 | Destello | Banda diagonal blanca barre las letras de izquierda a derecha. |
| 3.05 | 3.85 | Ola de color | Las letras se pintan una a una con salto vertical y 2 chispas ascendentes por letra. |
| 4.05 | 4.85 | Cortina diagonal | 8 franjas sesgadas `-12°` suben desde el centro, ocultan logo/kicker/título/subtítulo a las 4.45 s y despejan hacia arriba. |
| 4.55 | 5.05 | Entrada de Openfy | Entran la píldora HUD superior y la vista de Openfy del dispositivo en `Glass · Lila`. |
| 5.00 | 14.00 | Recorrido de estilos y colores | Ventana exacta de **9.0 s** sobre la rejilla estricta de 80 BPM (`5.00 + k × 0.75 s`, `k = 0..11`, fundido de color de **0.30 s**):<br>• **Web y Windows (3 estilos × 4 colores):** `Glass` (5.00–8.00), morph en 8.00, `Clay` (8.00–11.00), morph en 11.00, `Minimal` (11.00–14.00). Colores por estilo: `Lila`, `Azul`, `Menta`, `Rosa`.<br>• **Android (4 estilos × 3 colores):** `Glass` (5.00–7.25), morph en 7.25, `Clay` (7.25–9.50), morph en 9.50, `Minimal` (9.50–11.75), morph en 11.75, `Material` (11.75–14.00). Colores por estilo: `Lila`, `Azul`, `Rosa`.<br>Cada transición entre estilos cae sobre un pulso exacto y aplica un pulso elástico (`scale 1→0.964→1`) con barrido de brillo diagonal sobre el marco. |
| 14.00 | 14.55 | Salida de Openfy | La vista de Openfy y el HUD ascienden y se desvanecen. |
| 14.68 | 16.50 | Novedades | Entran las 3 tarjetas (`x -36→0`, stagger 0.12 s) con barra lateral de 2 px y pop de icono, más un pulso cromático suave a 15.4 s y regreso a 16.2 s. |
| 15.55 | 16.70 | Llamada a la acción | Entra `Explorar Colorful` / `Explore Colorful` (`back.out(2)`), ráfaga de 16 partículas a 15.95 s y destello diagonal en bucle desde 16.55 s. |
| 16.35 | 16.90 | Crédito e interactividad | Entra el crédito. A los **16.90 s** el escenario final queda interactivo; la línea de tiempo concluye a los **18.00 s**. |

## Audio sincronizado (Opción 1: electrónica luminosa a 80 BPM)

- **Archivo único compartido y offline:** pista estéreo original de 18.0 s sintetizada a partir del guion determinista de 80 BPM (electrónica luminosa / synth-pop suave: *swell* de ignición, golpe y acorde al aparecer el logo, arpegio en «Colorful», *whoosh* en la cortina, brillo cristalino en `Glass`, marimba y filtro cálido en `Clay`, pulsos limpios en `Minimal` y acorde abierto `EbMaj9` en la ráfaga de «Explorar Colorful»).
- **Distribución en las 3 plataformas:**
  - Web/PWA: `public/audio/colorful-intro.m4a` (AAC ~192 kbps o ~128 kbps, ~280 KB, precargado por el service worker para funcionar sin conexión).
  - Windows: recurso incrustado en `Openfy.Windows` (`Resources/colorful-intro.m4a`) reproducido con `Windows.Media.Playback.MediaPlayer` (ligero, decodificación nativa de Media Foundation, sin afectar el motor NAudio de la biblioteca).
  - Android: `android/app/src/main/res/raw/colorful_intro.m4a` reproducido con `android.media.MediaPlayer` y liberado en `DisposableEffect`.
- **Reglas de reproducción de audio:**
  - **Nunca pisar música activa:** si Openfy ya está reproduciendo una canción (p. ej. al repetir la intro desde Ajustes), la intro arranca silenciada por defecto (el usuario puede activarla manualmente desde el botón de audio).
  - **Movimiento reducido:** sin audio.
  - **Autoplay web:** se intenta reproducir al arrancar la línea de tiempo; si el navegador rechaza `play()` por política de autoplay, la intro sigue normal en silencio y el primer toque o clic en el botón de audio intenta reanudar sincronizado a `timeline.time()`.
  - **Cierre / Saltar:** detiene y libera el reproductor de audio inmediatamente (con *fade* corto de ≤ 60 ms o parada limpia sin chasquidos).

## Verificación y pruebas

- **Web/PWA (`tests/e2e/colorful-intro.spec.ts`):**
  - Verificar que al abrir la intro normal el botón `Saltar` está oculto hasta tocar/hacer clic en la pantalla; tras tocar aparece `Saltar` y al pulsarlo abre Novedades.
  - Verificar en idioma `en-US` que aparecen `What's new · Openfy 0.9.0`, `Update`, `Skip`, `Explore Colorful` y el crédito en inglés.
  - Verificar que el movimiento reducido sigue mostrando el fotograma final estático y el crédito sin audio ni desbordamiento horizontal.
  - Verificar `Escape` cerrando la intro directamente.
- **Windows:** `dotnet test desktop/Openfy.Tests -c Release` y `--intro-check <dir>` actualizado a los tiempos de 18 s (muestreando apertura con `Actualización`, `Glass`, `Clay`, `Minimal` y fotograma final).
- **Android:** pruebas unitarias existentes (`ReleaseNotesTest` y compilación Gradle `:app:assembleDebug`) más comprobación visual en emulador siguiendo `docs/platforms/android/android-emulators.md`.
