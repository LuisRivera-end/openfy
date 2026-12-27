# Cajón de cola deslizable en Big Picture (Web/PWA) · Diseño

> **Categoría:** Spec de diseño · Web/PWA (Big Picture y reproductor expandido) | **Plataformas:** Web/PWA (escritorio y móvil) | **Tipo:** Diseño e interacción | **Estado:** Aprobado (2026-12-05) | **Código:** `shared/utils/queue-drawer.ts`, `app/composables/useQueueDrawerGestures.ts`, `app/components/BigPictureQueueDrawer.vue`, `app/components/BigPictureVideoQueue.vue`, `app/components/ImmersivePlayer.vue`, `app/components/MusicVideoStage.vue`

## Por qué

En la PWA (`app/components/ImmersivePlayer.vue`), pulsar el botón de cola de reproducción dentro del reproductor expandido en pantallas anchas ejecutaba `player.expanded = false; player.queueOpen = true`. En modo Big Picture (tanto en modo Video como en modo Canción), eso cerraba el reproductor expandido y devolvía al usuario a la vista principal de la aplicación con el panel lateral de cola, rompiendo la experiencia de pantalla completa.

Esta especificación corrige el problema reemplazando ese cierre por un **cajón deslizable superpuesto sobre Big Picture**, inspirado en el cajón inferior de YouTube a pantalla completa:

- Permanece dentro del reproductor expandido (`.picture-stage`) sin salir nunca de Big Picture ni de pantalla completa.
- Se abre con una **flechita circular `^`** centrada en la barra inferior, con el **botón de cola existente**, con **scroll en escritorio** y con **gesto hacia arriba en móvil/PWA**.
- Adapta su contenido al modo activo: **lista de cola** (`PlaybackQueue`) en modo Canción y **cuadrícula 16:9** estilo YouTube en modo Video, con adaptación visual para canciones sin video en la cola.

## Estados del cajón y disparadores

### 1. Máquina de estados (`QueueDrawerState`)

El cajón maneja tres estados: `'closed' | 'peek' | 'open'`.

| Estado | Apariencia | Uso |
|---|---|---|
| `closed` | Oculto bajo el borde inferior (`translateY(100%)`, inerte y sin eventos). | Estado inicial y al cerrar. En la barra inferior del reproductor se muestra la flechita `^`. |
| `peek` | Asomado desde abajo (~32 % de la altura) sobre un degradado oscuro, dejando el reproductor visible arriba y la primera fila/elementos pendientes a la vista. | Escritorio tras un primer impulso de scroll hacia abajo. Muestra la flechita `^` en el borde superior del cajón para expandir del todo. |
| `open` | Expandido (~84 % de la altura) sobre fondo oscuro translúcido con desenfoque de fondo y zona superior clicable para cerrar. | Estado completo en escritorio y móvil. En escritorio muestra la flechita invertida `v` arriba al centro; en móvil/PWA usa la barra horizontal deslizable (pill) junto a la cabecera «Cola de reproducción» y el botón `×`. |

### 2. Transiciones y entradas

- **Botón de cola (`expandedQueue`):** alterna `closed ↔ open` en escritorio y móvil (nunca cierra `player.expanded`).
- **Botón inferior de flechita `^`:** desde `closed` pasa a `open`; desde `peek` pasa a `open`.
- **Encabezado del cajón:** en escritorio muestra el botón circular centrado (`^` en `peek` para subir a `open`, `v` en `open` para volver a `closed`); en móvil/PWA omite la flecha hacia abajo y muestra la barra horizontal deslizable tradicional sobre la cabecera «Cola de reproducción» con cierre `×`.
- **Rueda de ratón / trackpad (`wheel`, escritorio):**
  - En modo Video: activo sobre toda la escena del reproductor cuando el cajón está cerrado o asomado.
  - En modo Canción: activo fuera de contenedores con scroll vertical interno (p. ej. la columna de letras), o cuando dicho contenedor ya está al final del desplazamiento y el usuario sigue bajando.
  - `deltaY > umbral` desde `closed` → `peek`; desde `peek` → `open`.
  - `deltaY < -umbral` desde `peek` → `closed`; desde `open`, solo cuando el contenedor interno del cajón está arriba del todo (`scrollTop <= 1`), baja a `closed`.
  - Enfriamiento breve (`380 ms`) tras cada transición por rueda para evitar que un giro inercial de trackpad salte dos estados o rebote inmediatamente.
- **Gesto táctil vertical (`swipe up` / `swipe down`, móvil y PWA):**
  - En estado `closed`, deslizar hacia arriba desde la escena (modo Video) o desde la portada/barra inferior (modo Canción, fuera de la lista de letras desplazada) arrastra y abre el cajón a `open`.
  - En estado `open` o `peek`, deslizar hacia abajo sobre el encabezado o cuando el contenido desplazable está en el tope (`scrollTop <= 1`) cierra el cajón a `closed`.
  - No interfiere con el gesto existente de `useSheetDrag` (deslizar hacia abajo desde la cabecera/portada para cerrar el reproductor expandido).
  - En Big Picture móvil girado 90° (`picture-turned`), el eje del gesto se mapea automáticamente al eje rotado de `.picture-stage` (`-clientX`).
- **Teclado, backdrop y selección:**
  - Pulsar `Escape` cierra el cajón primero (`closed`) sin cerrar Big Picture ni salir de pantalla completa.
  - Hacer clic en el área superior semitransparente sobre el cajón lo cierra.
  - Elegir una canción o video de la cola salta a ese elemento (`player.jump`) y cierra el cajón para regresar a la reproducción en Big Picture.
  - Mientras el cajón esté en `peek` u `open`, se bloquea el auto-ocultamiento por inactividad (`idle`) tanto en `useBigPicture` como en `MusicVideoStage`.

## Presentación visual dual

### 1. Modo Canción (`!videoStage`) — Lista tradicional en Big Picture

- Reutiliza `PlaybackQueue` (`variant="sheet"`) dentro de `BigPictureQueueDrawer`, manteniendo intactas las funciones existentes: tarjeta de «Ahora suena», contador de canciones pendientes, filas con portada cuadrada, arrastre para reordenar (`⠿` y `Alt+↑/↓`) y menú `...` (subir, bajar, quitar de la cola).
- En escritorio el listado se centra con ancho máximo cómodo (`760px`) para evitar filas excesivamente anchas; en móvil ocupa el ancho completo.
- En estado `peek` deja visibles el contador y las primeras filas pendientes asomando desde el borde inferior.

### 2. Modo Video (`videoStage`) — Cuadrícula 16:9 estilo YouTube

- Renderizada por `BigPictureVideoQueue.vue` sobre los elementos de `player.upcoming`.
- **Rejilla responsiva:** 3 columnas en escritorio ancho (`>= 960px`), 2 columnas en ventanas medianas (`>= 560px`) y 1 columna en móvil vertical (2 en horizontal/girado).
- En estado `peek`, la primera fila de tarjetas asoma limpiamente en el borde inferior; en `open`, la cuadrícula completa es desplazable verticalmente.
- **Tarjetas con video (16:9):**
  - Muestran la miniatura en formato `16:9` sin recorte cuadrado (`object-fit: cover`).
  - Resolución de miniatura (`videoQueuePresentation`):
    1. Si `track.artwork` es una miniatura de YouTube (`isVideoThumbnail`), se usa directamente.
    2. Si el elemento es de YouTube y `player.videoMatches[videoId]?.videoId` ya está resuelto en caché, se usa `https://i.ytimg.com/vi/<videoId>/hqdefault.jpg`.
    3. No se disparan peticiones masivas a `/api/music/video/resolve` al abrir la cola.
  - Pastilla de duración en la esquina inferior derecha del fotograma; debajo, título (máx. 2 líneas), artista y botón `...` con acciones de cola (mover arriba, mover abajo, quitar de la cola).
- **Adaptación para canciones sin video en la cola:**
  - Para pistas locales o canciones de YouTube sin video ni miniatura 16:9 (o si la miniatura `ytimg` falla al cargar), la tarjeta conserva exactamente el marco `16:9` para mantener la cuadrícula uniforme:
    - Fondo `16:9` construido con la portada ampliada y difuminada + velo oscuro (o degradado de la paleta de la canción si no hay portada).
    - En el centro del marco, la portada cuadrada `1:1` nítida con bordes redondeados y sombra.
    - Insignia discreta en la esquina superior izquierda («Solo audio» con icono musical) y duración en la esquina inferior derecha.
  - Al pulsar una canción sin video, `player.jump` inicia su reproducción y cierra el cajón; el reproductor cambia al modo Canción automáticamente si la pista no tiene video disponible.

## Arquitectura y archivos

- **`shared/utils/queue-drawer.ts`**:
  - Tipos `QueueDrawerState` (`'closed' | 'peek' | 'open'`) y `VideoQueueCardPresentation`.
  - Funciones puras: `nextQueueDrawerState(...)`, `stepQueueDrawerFromWheel(...)` y `videoQueuePresentation(...)`.
- **`app/composables/useQueueDrawerGestures.ts`**:
  - Manejadores de rueda (`wheel`) y arrastre vertical (`pointerdown` / `pointermove` / `pointerup`) coordinados con `turned`, `scrollContainer` y `prefersReducedMotion`.
- **`app/components/BigPictureQueueDrawer.vue`**:
  - Contenedor del cajón dentro de `.picture-stage` con `role="dialog"` y `aria-label="Cola de reproducción"` cuando está visible, backdrop clicable, botón centrado `^`/`v`, cierre por `Escape` y restauración de foco.
- **`app/components/BigPictureVideoQueue.vue`**:
  - Cuadrícula 16:9 de siguientes videos/canciones con estado vacío, fallback por error de imagen y menú contextual de cola por tarjeta.
- **`app/components/PlaybackQueue.vue`**:
  - Emite evento `select` al pulsar una canción para que el cajón pueda cerrarse tras saltar a la pista.
- **`app/components/ImmersivePlayer.vue` y `app/components/MusicVideoStage.vue`**:
  - Eliminación de `player.expanded = false; player.queueOpen = true` y del antiguo `<AppDialog class="queue-sheet">`.
  - Incorporación del botón circular centrado `^` en la barra inferior de ambos modos (oculto en `idle` / `is-chrome-hidden`).
  - Bloqueo de `idle` mientras `queueDrawer !== 'closed'`.
- **`app/components/OIcon.vue` y `shared/locales/{es-MX,en-US}.json`**:
  - Nuevo icono `up` (`ChevronUp`) y cadenas de interfaz en español e inglés.
- **`app/assets/main.css`**:
  - Estilos del botón `^`, el cajón deslizable (`peek` y `open`), la cuadrícula 16:9, las tarjetas con adaptación «Solo audio», soporte `picture-turned` y modo de movimiento reducido.

## Casos límite y accesibilidad

- **Cola vacía:** el cajón abre normalmente en ambos modos y muestra el aviso de cola vacía (`player.queueEmptyHint`).
- **Cambio de modo «Canción | Video» con el cajón abierto:** el contenido alterna en vivo entre lista y cuadrícula 16:9 sin cerrar el reproductor.
- **Big Picture móvil girado (`picture-turned`):** al montarse dentro de `.picture-stage`, el cajón hereda la rotación automáticamente sin requerir transformaciones duplicadas.
- **Movimiento reducido (`prefers-reduced-motion` / `effectiveMotionUi === false`):** las transiciones del cajón son instantáneas.
- **Accesibilidad:** cuando está cerrado usa `inert` y `aria-hidden="true"`; al abrir expone `role="dialog"` con `aria-label="Cola de reproducción"` y botones accesibles para expandir y cerrar.

## Verificación

1. **Vitest (`tests/unit/queue-drawer.test.ts`):** transiciones de estado (`toggle`, `chevron`, `wheel` con enfriamiento, `escape`, `select`), y clasificación de tarjetas 16:9 vs. adaptación «Solo audio» (incluyendo fallback por imagen rota).
2. **Typecheck:** `npm run typecheck` sin errores.
3. **Playwright E2E (`chromium` y `mobile-webkit`):**
   - Big Picture escritorio (modo Canción y modo Video): abrir con botón de cola, flechita `^` y scroll (`closed` → `peek` → `open`) comprobando que `dialog.immersive` permanece abierto; comprobar tarjetas 16:9 y adaptación de canción sin video en modo Video; saltar a una canción sin salir de Big Picture; cerrar con `v` y con `Escape`.
   - Móvil / PWA: apertura por botón/flechita y gesto vertical, y compatibilidad con Big Picture girado (`tests/e2e/big-picture.spec.ts` y `tests/e2e/appearance-queue.spec.ts`).
