# Experiencia móvil (iPhone, PWA)

> **Categoría:** Plataforma · Web/PWA (iPhone) | **Tipo:** Diseño UX, rendimiento y validación | **Estado:** Vigente (Motion UI agregado; pendiente validación física iOS 27) | **Código:** `app/assets/main.css`, `app/assets/motion-ui-mobile.css`, `app/assets/artist-chrome.css`, `app/components/MobileTabBar.vue`, `app/composables/useLiquidDroplet.ts`, `app/composables/useMiniPlayerGesture.ts`, `app/composables/useGestures.ts`, `app/lib/ambient-gl.ts`, `tests/e2e/mobile.spec.ts`, `tests/e2e/motion-ui.spec.ts`

La búsqueda actual sigue [Búsqueda integrada](../../general/search-design.md): campo compartido en la cabecera, cuatro categorías y scroll automático. Sustituye el buscador interior y sus pestañas de fuente descritos en esta revisión anterior; Buscar permanece en la barra inferior.

Revisión del 15 de noviembre de 2026 (versión 0.4.0). La PWA se recorrió en una vista de iPhone de 390 × 844 px, contra una biblioteca aislada. El objetivo es un iPhone con iOS 27, usado como app instalada en la pantalla de inicio.

## Alcance

Todo vive en la sección «Teléfono» de `app/assets/main.css`, que se aplica en dos casos:

- `max-width: 760px`;
- pantallas táctiles en horizontal: `(pointer: coarse) and (max-height: 500px)`.

La ventana nativa de Windows mide al menos 780 px, así que no cambia. La regla compartida del reproductor ampliado (`shared/utils/immersive.ts`) y su contrato siguen iguales: en el teléfono el componente deja de forzar la letra y usa el diseño `cover`, que ya existía.

## Decisiones

- **Geometría:** los tokens `--safe-top/right/bottom/left` (`env(safe-area-inset-*)`) y `--gutter` (20 px) rigen toda la sección. Las pruebas los sobrescriben para simular la Dynamic Island, porque los emuladores informan 0 px.
- **Cabecera:** solo logo (enlace a Inicio) y ajustes, con área táctil de 44 px, bajo `--safe-top`. «Importar música» se mueve a Tu biblioteca (icono de subir) y a Ajustes.
- **Barra de estado en iOS 26/27:** `.status-backdrop` es una franja fija y sólida de `max(6px, --safe-top)` en la parte superior. Una prueba independiente indica que así iOS pinta la barra de estado opaca en lugar del difuminado de las apps instaladas; Apple no lo documenta. Se conservan `black-translucent` y `viewport-fit=cover`.
  - Con el reproductor ampliado abierto (también en Big Picture) la franja se oculta: aunque el `<dialog>` está en la capa superior, iOS seguía tiñendo la barra de estado con el color de la página o del artista.
  - En la página de artista, arriba del todo, la franja es transparente (la sombra superior del banner mantiene legible la barra) para que el banner o el vídeo lleguen al borde; al desplazarse (140–280 px, animación vinculada al scroll) recupera el color del artista. Sin animaciones vinculadas al scroll queda sólida. En esa página el campo de búsqueda de la cabecera se oculta en el teléfono; Buscar sigue en la barra inferior.
- **Barra de pestañas:** cápsula flotante de cristal (estilo de iOS 26/27, componente `MobileTabBar.vue`), con el mini reproductor acoplado encima.
  - Al desplazarse hacia abajo se reduce a la pestaña actual y el mini reproductor pasa a su lado; al subir vuelve a su tamaño.
  - La pestaña activa se recuerda en las páginas de detalle, como las pilas de navegación de iOS.
  - Tocar otra vez la pestaña activa sube al inicio de la página.
  - Con `Motion UI` y superficie líquida activos (`classic` y `lilac-glass`), la cápsula incluye una gota Liquid Glass arrastrable entre pestañas (ver abajo).
- **Mini reproductor:** solo aparece con música en la cola. Tiene una línea de progreso, toda su superficie abre el reproductor ampliado, deslizarlo hacia arriba también lo abre y deslizarlo horizontalmente cambia a la pista anterior o siguiente (`useMiniPlayerGesture.ts`).
- **Filas:** tocar cualquier parte de la fila reproduce la canción. Duración, favorito y «+ cola» pasan al menú de opciones. La reproducción o los minutos solo aparecen al ordenar por ellos.
- **Menús y diálogos:** en el teléfono, todos los `AppDialog` son hojas inferiores con asa, que se cierran arrastrando hacia abajo desde el asa, la cabecera o el tope de `.sheet-body` (`scrollTop <= 2`). Un toque en el relleno del diálogo ya no lo cierra, y `:root:has(dialog[open])` bloquea el scroll trasero del documento.
- **Opciones de canción:** `SongActionsSheet` es el único menú de canción para listas, tarjetas y reproductor, siempre con el mismo orden: Favoritos, Cola, Descarga, Ir al álbum, Ir al artista, acciones de la playlist y Añadir a playlist. También se abre con una pulsación larga.
- **Reproductor ampliado (pantallas estrechas):** abre con la portada. El botón de letra cambia a la vista con letra y la elección queda guardada en `openfy-immersive-lyrics`.
  - Tiene botón «…» con las opciones de la canción.
  - La cola se abre como hoja encima del reproductor, con «Sonando ahora».
  - Se cierra arrastrando la cabecera o la portada hacia abajo.
  - Tiene su propia entrada de historial (`?overlay=player`), así que el gesto Atrás lo cierra sin salir de la página. Navegar desde sus opciones sustituye esa entrada.
  - Las pantallas anchas no cambian.
- **Navegación:** `DetailBar` vuelve con el historial propio de Openfy, o a la raíz de la pestaña tras un arranque en frío. En el teléfono es una barra fija cuyo título compacto aparece al desplazarse (animación vinculada al scroll, si el navegador la admite).
- **Transiciones:** View Transitions entre páginas. Al avanzar, la página nueva entra desde la derecha; al volver, sale hacia la derecha; entre pestañas hay un fundido. En escritorio el cambio es instantáneo. Si iOS ya anima el gesto Atrás, Nuxt omite la transición propia.
- **Biblioteca:** pestaña Playlists, accesos a Tus favoritas y Más reproducidas, y una hoja «Ordenar». En el teléfono no había forma de ordenar.
- **Colecciones:** héroe centrado y una fila de acciones (aleatorio, descarga, «…» y reproducir). La fila de búsqueda y filtros se mantiene también en colecciones cortas: «Solo descargadas» es lo más útil sin conexión, y ocultarla hacía desaparecer el campo al borrar la búsqueda.
- **Buscar:** el campo va arriba y queda fijo. Después vienen las cinco primeras canciones, los carruseles de artistas y álbumes, y el resto de canciones con carga continua. No se enfoca solo: iOS no abre el teclado si el foco no viene de un toque.
- **Búsquedas recientes** (`shared/utils/recent-searches.ts`, por dispositivo): hasta 20 términos, del más reciente al más antiguo, sin repetir por mayúsculas ni acentos. Se guardan al enviar la búsqueda, elegir una sugerencia o abrir un resultado, y aparecen con el campo vacío, con opción de quitar uno o borrarlos todos. No se sincronizan ni se escriben en los registros. Regla fijada por `tests/fixtures/recent-searches-contract.json`.
- **Temporizador de apagado:** en «…» del reproductor ampliado, con 5, 15, 30, 45 o 60 min y «Al terminar la canción» (`shared/utils/sleep-timer.ts`). Al llegar a cero baja el volumen en 3 s y pausa. «Al terminar la canción» deja la siguiente seleccionada y en pausa, también con «Repetir una», y ninguna transición cruza la parada. El navegador puede retrasar los temporizadores de una página oculta: queda pendiente comprobarlo en un iPhone con la pantalla bloqueada.
- **Recuperación ante errores** (`shared/utils/queue-recovery.ts`): Regla compartida con Android y Windows, fijada por `tests/fixtures/queue-recovery-contract.json`: una restricción de la canción (no disponible, privada, edad, formato) pasa a la siguiente a los 750 ms, con un máximo de tres seguidas, sin volver al inicio de la cola ni saltarse «Repetir una»; un fallo de conexión reintenta la misma canción dos veces (1 s y 2 s) en la misma posición; sin internet lo avisa y espera. Tres segundos de reproducción ponen el contador a cero y cualquier acción del usuario cancela lo pendiente.
- **Campos:** todos tienen al menos 16 px en pantallas táctiles, para que iOS no amplíe la página. La búsqueda desactiva mayúsculas y autocorrección, y la tecla Buscar cierra el teclado.
- **Ajustes:** el orden es Actualizaciones, Biblioteca, Reproducción, Aplicación para Windows y Diagnóstico, este último plegado. «Movimiento ambiental» usa el interruptor nativo de iOS (`<input type="checkbox" switch>`).
- **Descargas:** borrar una descarga terminada pide confirmación. La tarjeta de almacenamiento indica si el sistema protege las descargas.

## Rendimiento y temperatura (0.4.1)

En el iPhone, el fondo ambiental del reproductor ampliado redibujaba a la frecuencia de la pantalla, a 1,5 píxeles por píxel CSS, y el análisis de audio escribía tres variables CSS en `<html>` en cada fotograma, lo que obligaba a recalcular el estilo de toda la página. El teléfono se notaba tibio.

- En pantallas táctiles: 30 FPS como máximo, con una cadencia uniforme en 60 y 120 Hz (24 FPS se alternaría entre 2 y 3 refrescos). El movimiento va al 70 % para que el ritmo menor no se sienta trabado, y se renderiza a 0,75 píxeles por píxel CSS. Ver `PHONE_AMBIENT` en `app/lib/ambient-gl.ts`.
- El análisis de audio también muestrea a 30 FPS en táctiles. Sus variables CSS solo se escriben en el fondo CSS de respaldo, nunca en `<html>`.
- El escritorio conserva la frecuencia completa. La app de Windows ya limita su Direct3D a 24 FPS.
- Pendiente en el dispositivo: comprobar la temperatura tras 10–15 minutos con el reproductor ampliado abierto.
- Validación (15 de noviembre de 2026):
  - `tests/e2e/mobile.spec.ts` cuenta los dibujos WebGL: en WebKit iPhone 13, como máximo 66 en 2 s.
  - `immersive.spec.ts` comprueba que nada de la columna de letra llegue a la barra de posición.
  - Suite completa: 166 correctas. Las 2 de Novedades fallaron porque otra sesión añadió su arreglo a la 0.4.1 después de compilar, y pasan tras recompilar.
  - Vitest: 194/194.

## iOS 27 y Safari 27

- `overflow-anchor: none` en la letra y la cola, porque Safari 27 activa el anclaje de desplazamiento por defecto.
- `<meta name="color-scheme" content="dark">`: Openfy ya es oscuro y debe quedar fuera del modo oscuro adaptativo (Safari 27.3 beta).
- Media Session envía portadas de 512 y 1024 px con `sizes` y `type`.
- El service worker registra rutas estáticas (`InstallEvent.addRoutes`, Safari 27.0 y Chromium) para que el audio en streaming no despierte al worker. Sin soporte, todo sigue como antes.
- El umbral 701–760 px, donde el mini reproductor se montaba sobre la barra de pestañas (iPad en Split View y pantallas plegables), ahora usa el diseño del teléfono.
- El diagnóstico exportado incluye `startupMs` y la geometría de la pantalla, para medir en el iPhone si el arranque necesita una pantalla de carga más ligera. La pantalla de arranque no se ha cambiado.

## Validación (15 de noviembre de 2026)

- `nuxt typecheck` sin errores, Vitest 194/194 y `nuxt build` correctos.
- Suite Playwright completa (Chromium a 1440 px y WebKit iPhone 13): 166 correctas, 9 omitidas por proyecto y 1 fallo. El fallo era la propia prueba, que esperaba la cola lateral de escritorio en el teléfono. Tras corregirla, las specs afectadas pasan (31 en WebKit móvil y `youtube.spec` en Chromium). La suite no se volvió a ejecutar entera después de esa corrección.
- Una primera pasada detectó dos problemas del teléfono, ya corregidos. Primero, con `content-visibility: auto` en las filas, en la suite completa algunos toques en WebKit sobre filas recién desplazadas no tenían efecto; sin esa propiedad pasan. No se aisló la causa exacta, así que se retiró. Segundo, la fila de filtros oculta en colecciones cortas: desaparecía al borrar la búsqueda, así que se mantiene.
- Playwright: `tests/e2e/mobile.spec.ts` comprueba en WebKit móvil:
  - la franja de estado, la cabecera bajo una Dynamic Island simulada, la ausencia de desbordamiento horizontal, los campos de 16 px y las áreas táctiles de 44 px;
  - la hoja inferior, la pulsación larga, el arrastre para cerrar y la hoja de ordenar;
  - los accesos de la biblioteca, el botón Atrás y la pestaña activa;
  - el reproductor con la portada primero, la letra recordada, la cola encima y el cierre con Atrás;
  - el orden de Ajustes.
  
  En Chromium a 740 px comprueba que el mini reproductor queda por encima de la barra de pestañas. Las pruebas existentes se ajustaron donde el teléfono cambió de camino.
- Recorrido manual en el navegador integrado a 390 × 844 con insets simulados: Inicio, Biblioteca, playlist, Buscar, reproductor ampliado, opciones, «Ir al álbum» y Atrás.

## Motion UI móvil y gota Liquid Glass

La arquitectura transversal de **Motion UI**, el contrato del toggle **Animaciones de interfaz** (`data-motion-ui="on"` / `"off"` con respaldo ante `prefers-reduced-motion`) y la puerta de superficie `"surface": "liquid"` (`data-surface="liquid"` en `shared/themes/classic.json` y `shared/themes/lilac-glass.json` aplicada por `app/stores/appearance.ts`) viven en [Motion UI](../../general/motion-ui.md). En móvil (`app/assets/motion-ui-mobile.css`), toda la coreografía táctil se limita a `:root[data-motion-ui="on"]` con `@media (prefers-reduced-motion: no-preference)`.

### Barra inferior Liquid Glass (`MobileTabBar.vue` + `useLiquidDroplet.ts`)

- **Puerta estricta de superficie:** `dropletEnabled` exige `appearance.effectiveMotionUi && appearance.isLiquid`, activando `.nav-droplet` solo bajo `:root[data-motion-ui="on"][data-surface="liquid"]` cuando `.app-shell` no está en `.dock-compact` (temas **Clásico** y **Lila Glass** únicamente). Si Motion UI está apagado, la gota se oculta (`display: none`) y la navegación regresa a la píldora estática.
- **Arquitectura óptica GPU de 3 capas (sin `backdrop-filter` anidado):** `.nav-droplet` contiene `.nav-droplet-lens` (gradiente vítreo según Clásico oscuro/claro, Lila Glass oscuro/claro, página de artista/álbum o respaldo sólido `.transparency-off`), `.nav-droplet-rim` (bordes biselados por `box-shadow` que se elevan en `.is-dragging`) y `.nav-droplet-specular` (reflejo radial controlado en vivo por `--spec-x`). Ninguna capa de `.nav-droplet` usa `backdrop-filter` ni `-webkit-backdrop-filter` anidados dentro de `.mobile-nav`, evitando artefactos y sobrecosto en WebKit a 60/120 Hz.
- **Resorte Euler y cero reflows:** `useLiquidDroplet.ts` ejecuta un integrador Euler semi-implícito en `requestAnimationFrame` (`dt` acotado a `1–32 ms`, constantes `620/36/1` durante el arrastre y `380/27/0.9` al soltar) que se auto-termina al estabilizarse (`|Δx| < 0.25 px`, `|vx| < 2 px/s`). Las posiciones de pestañas (`tabBoxes`, `navLeft`) se cachean en `measureTabs()` al montar, en `ResizeObserver`, `orientationchange`, `transitionend` y `pointerdown` — **cero lecturas de geometría DOM dentro de `pointermove` o `rAF`**.
- **Ergonomía táctil y View Transitions:**
  - **Escape vertical:** si `|dy| > 16` y `|dy| > |dx| * 1.4` antes de iniciar arrastre horizontal (`|dx| > 6`), aborta limpiamente sin capturar el puntero para no interferir con el scroll vertical de la página.
  - **Física e inercia:** estiramiento proporcional a la velocidad en `scaleX` (hasta `+0.18`) con compresión complementaria en `scaleY`, amortiguación *rubber-band* en los bordes (`limit = 14`), proyección de destino en ventana de `80 ms` (`flickOffset` cuando `|fingerVx| > 380`), magnificación de la pestaña bajo el dedo (`.is-hovered` con `scale(1.03)` y vibración `navigator.vibrate?.(5)` al cruzar pestañas) y bloqueo del clic sintético al soltar (`onClickCapture`).
  - **Exclusión `data-nav="tab-drag"`:** al confirmar una navegación por arrastre, `markTabDragNavigation()` / `consumeTabDragNavigation()` marcan `data-nav="tab-drag"` en `app/plugins/navigation-direction.client.ts`, suprimiendo `::view-transition-old/new(root)` y el `view-transition-name` de `.mobile-nav`, `.player-bar` y `.status-backdrop` durante el relevo en vivo.

### Gestos del mini reproductor, `ImmersivePlayer`, `AppDialog` y superficies

- **Mini reproductor bidimensional (`useMiniPlayerGesture.ts` en `PlayerBar.vue`):** tras superar `10 px` bloquea el eje: en horizontal traslada `.now-playing` con `translate3d(dx * 0.82, 0, 0)` y atenuación de opacidad, cambiando de pista al superar `±68 px` o un *flick* (`|vx| > 0.45 && |dx| > 24`); hacia arriba eleva `.player-bar` (`dy * 0.35` y escala sutil) y abre `ImmersivePlayer` pasado `-40 px` o `vy < -0.45 && -dy > 20`. Excluye `.transport button`, verifica `isPrimary` / `button === 0` y limpia captura en `pointercancel` y `lostpointercapture`.
- **Reproductor ampliado (`ImmersivePlayer.vue` + `app/assets/motion-ui-mobile.css`):**
  - **FLIP `Portada ↔ Letras`:** en teléfono, al alternar entre `cover` y `stacked`, los nodos `artworkSlotRef` e `infoSlotRef` animan su geometría vía WAAPI (`360 ms`, `MOTION_EASE_SPRING`) cancelando animaciones previas si el usuario cambia rápido.
  - **Escala respiratoria y scrub expansivo:** al pausar, `.immersive-content.is-cover-paused .immersive-artwork` encoge a `scale(0.88)` con `--spring-gentle` (`400 ms`); al arrastrar la barra de posición (`.immersive-seek.is-seeking`), la pista se expande verticalmente (`scaleY(2.25)`, de `4 px` a `9 px`) y el pulgar crece a `scale(1.16)`, mientras los botones de transporte comprimen a `scale(0.9)` al presionar.
- **Hojas inferiores y gestos compartidos (`AppDialog.vue` + `useGestures.ts`):**
  - `useSheetDrag` calcula la velocidad sobre una ventana de `80 ms` (`VELOCITY_WINDOW_MS = 80`), cierra al superar `DISMISS_DISTANCE = 80` px o `DISMISS_VELOCITY = 0.6` px/ms (`distance > 24`), aplica bloqueo de eje (`axisLocked` tras `6 px`), guarda `isPrimary` / `button === 0`, limpieza en `lostpointercapture`, exclusión de elementos interactivos y `.queue-grip` (`useSwipeUp` excluye `.transport button`), relevo desde el tope de scroll en `.sheet-body` (`scrollTop <= 2`), resistencia *rubber-band* hacia arriba y actualización en vivo de `--sheet-progress` para atenuar `::backdrop` en sincronía con el dedo.
  - `useLongPress` agrega anticipación visual progresiva (`.is-pressing` a los `120 ms` con `scale(0.965)` y `opacity: 0.9`) antes de abrir las opciones a los `500 ms` (con vibración `10 ms` si Motion UI está activo).
- **Bloqueo de scroll trasero y translucidez en páginas de artista:** en `app/assets/main.css`, `:root:has(dialog[open]), :root:has(dialog[open]) body` fija `overflow: hidden; overscroll-behavior: none` y las vistas internas (`.immersive`, `.app-dialog`, `.lyrics-scroll`, `.queue-scroll`) mantienen `overscroll-behavior: contain`. En páginas de artista (`app/assets/artist-chrome.css` y `app/assets/themes/lilac-glass.css`), `.player-bar.glass` y `.mobile-nav.glass` conservan `backdrop-filter: blur(24px) saturate(1.7)` mezclado al `78 %` con la paleta del artista (degradando a sólido con `.transparency-off`), junto con botones circulares `.artist-glass-button`.

### Cobertura automatizada frente a validación física pendiente

- **Automatizado (`tests/e2e/motion-ui.spec.ts` en `chromium` y `mobile-webkit`):** verifica estado inicial previo a hidratación (`data-motion-ui="on"`, `data-surface="liquid"`), persistencia y respaldo ante `SecurityError` de `localStorage`, respeto a `prefers-reduced-motion: reduce`, conservación de `data-surface="liquid"` en Clásico y Lila Glass, arquitectura de 3 capas de `.nav-droplet` con cero `backdrop-filter` anidado, aborto en gesto vertical (`dy > 16`), arrastre horizontal de pestaña con `.is-dragging`, `.is-hovered` y `data-nav="tab-drag"`, tap directo, desactivación completa con Motion UI apagado, arrastre de `.sheet-body` con `--sheet-progress`, *swipe up* del mini reproductor, `.is-seeking` y `.is-cover-paused` en `ImmersivePlayer`, y cierres animados en escritorio.
- **Pendiente en dispositivo real:** la suite `mobile-webkit` en Windows no reproduce la física táctil de pantalla a 60/120 Hz, la respuesta háptica ni los gestos de borde reales en un iPhone físico con iOS 27 (checklist abajo y en [iphone-validation.md](iphone-validation.md)).

## Pendiente en un iPhone físico con iOS 27

Ni la vista de dispositivo de Edge ni WebKit emulado reproducen estos puntos:

- [ ] Barra de estado sólida, sin difuminado sobre el contenido, y fondo ambiental visible bajo la barra en el reproductor ampliado.
- [ ] Página de artista: la foto o el vídeo bajo la barra de estado sin velo de iOS arriba del todo, y la franja de color al desplazarse.
- [ ] Cabecera, barra de pestañas y mini reproductor dentro de las zonas seguras reales, en vertical y en horizontal.
- [ ] Ningún campo amplía la página al tocarlo.
- [ ] Gota Liquid Glass en la barra de pestañas: arrastre fluido a 60/120 Hz en Clásico y Lila Glass, sin parpadeos por composición ni doble animación al soltar, y aborto limpio al iniciar scroll vertical.
- [ ] Mini reproductor: swipe horizontal fluido para cambiar de pista (anterior/siguiente) y swipe hacia arriba para abrir `ImmersivePlayer` sin bloquear botones de transporte.
- [ ] Arrastrar hacia abajo (`AppDialog` con atenuación de fondo `--sheet-progress` e `ImmersivePlayer` con FLIP `Portada ↔ Letras` y `.immersive-seek` expansivo) y la pulsación larga, sin conflicto con el gesto Atrás desde el borde.
- [ ] Interruptor **Animaciones de interfaz** en Ajustes: apagado/encendido inmediato y subordinación a *Reducir movimiento* de iOS.
- [ ] El gesto Atrás cierra el reproductor ampliado.
- [ ] Transiciones de página fluidas, sin doble animación con el gesto Atrás de iOS.
- [ ] Respuesta háptica del interruptor de «Movimiento ambiental».
- [ ] Portada y controles en la pantalla de bloqueo y en el Centro de control.
- [ ] La letra sincronizada no salta con el anclaje de desplazamiento.
- [ ] Estado de almacenamiento protegido en Descargas tras la primera descarga.
- [ ] `startupMs` del diagnóstico en arranques en frío.
