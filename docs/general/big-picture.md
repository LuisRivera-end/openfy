# Big Picture

> **Categoría:** General · Reproductor Big Picture | **Plataformas:** Windows, Web/PWA, Android, iOS y macOS (beta) | **Tipo:** Diseño, interacción y verificación | **Estado:** Vigente. Cruce desde 1 s. Nueve escenas con 22 variantes en 2D y 3D en las cuatro plataformas | **Código:** `app/components/ScenesStudio.vue`, `shared/utils/immersive.ts`, `desktop/Openfy.Core/Immersive.cs`, `android/.../MobileBigPicture.kt`

Windows aplica estas funciones en su ventana `fullscreen`. En escritorio web se activan en una pestaña con puntero preciso y hover. El contexto instalado se captura antes de entrar en pantalla completa, para distinguir la PWA de una pestaña en fullscreen.

## Teléfonos

En Android nativo y en la PWA instalada, el reproductor ampliado entra en Big Picture al pasar a horizontal. La entrada automática vuelve al ampliado al recuperar la orientación vertical. El botón «Abrir Big Picture» solicita orientación horizontal para esa sesión. Si la PWA conserva la orientación vertical, el reproductor y sus paneles giran 90° dentro de la ventana. Las barras y los gestos del sistema conservan su orientación.

El diseño móvil usa portada y letras sincronizadas en dos columnas. Con la portada sola conserva el dock. Un toque recupera el dock después del reposo y «A continuación» se adapta al espacio del teléfono. La pantalla permanece encendida solo con Big Picture visible y la música en marcha. La PWA lo solicita mediante Screen Wake Lock en HTTPS, disponible también en apps de pantalla de inicio desde iOS 18.4. Android nativo usa la ventana del reproductor.

Con el teléfono en vertical, «Abrir Big Picture» gira el escenario 90°. Ahí `vh`/`dvh` siguen midiendo el alto vertical del teléfono, no el del escenario: la portada sin letra sincronizada heredaba `height: 100dvh` del diseño de escritorio y quedaba fuera de pantalla, cortada en el borde y sin título ni controles (solo en canciones sin letra sincronizada). Ahora el contenido mide el 100 % del escenario y el escenario es un contenedor de tamaño: la portada toma su lado de `100cqh` menos cabecera, título, progreso y dock (hasta 260 px), con el título alineado debajo, igual girado que en horizontal. En horizontal la misma fila automática dejaba la portada en 56 px. El ancho de escritorio (`100% - 96px`) también ganaba y, con `margin: 0`, dejaba el contenido pegado al lado de la barra de estado; ahora ocupa el escenario completo y la portada y el título se centran en la pantalla aunque los márgenes seguros sean desiguales (la barra de estado lleva 18 px extra). `big-picture.spec.ts` lo comprueba en ambas orientaciones en WebKit móvil (19 de noviembre de 2026); en un iPhone físico queda pendiente.

## Reposo

Después de cuatro segundos sin actividad dentro del reproductor se ocultan el dock y los botones superiores, conservando su espacio. Bajo los metadatos queda una línea informativa con tiempo transcurrido y duración. También ocurre en pausa. Movimiento real, teclado, rueda y pulsaciones recuperan los controles. Arrastrar o navegar por teclado dentro de los controles suspende la ocultación. Los cambios automáticos de canción y progreso no cuentan como actividad.

En reposo la portada, los metadatos, las letras y el mini progreso crecen hasta un 20 %. La transición reversible dura 320 ms y aprovecha el espacio inferior; ventanas pequeñas limitan el crecimiento para evitar recortes. En dos columnas la portada crece hacia la derecha, pero las letras conservan la separación del modo completo: se desplazan hacia el margen exterior vacío, sin acercarse a menos de 48 px (`sideMargin`) del borde de la ventana, en lugar de estrecharse. Los botones superiores conservan su hueco al ocultarse; la tarjeta siguiente pasa a su versión de esquina (ver «A continuación»). Web usa FLIP sobre elementos separados de los slots del dock; Windows conserva esos slots y presenta el contenido en una capa independiente con transiciones de composición. El movimiento reducido y los efectos desactivados aplican directamente el estado final.

En dos columnas de escritorio, el borde superior de las letras parte al 20 % de la altura de la portada. El verso activo se alinea con el centro de la portada cuando hay espacio. En el teléfono la posición se ajusta a la altura disponible en horizontal. Cada verso se ilumina al llegar a su marca de tiempo; cuando la fuente incluye tiempos por palabra o sílaba, resalta palabra por palabra con barrido luminoso, resplandor focalizado en dos intensidades sobre la palabra cantada (`drop-shadow` en Web, `CanvasComposition` pre-horneado detrás de ClearType en Windows y `SpanStyle.shadow` en Android), elevación sutil y profundidad progresiva. Los versos anteriores pierden intensidad al subir y los siguientes se atenúan progresivamente. Los versos se desvanecen en los bordes, en una franja del 18 % del área de letras (`lyricsEdge`).

Desplazar las letras a mano aumenta su contraste y suspende el seguimiento. Seleccionar un verso busca su posición y vuelve a seguir la letra. También se puede retomar con «Seguir reproducción».

El borde inferior deja 20 px sobre el dock en modo completo y 24 px respecto a la ventana en compacto. Al anunciar la siguiente canción se recorta únicamente ese borde, dejando 16 px antes de la tarjeta. Los cambios de geometría conservan el seguimiento y el desplazamiento manual; una letra nueva se sincroniza antes de revelarse.

Perder el foco al usar otro monitor mantiene el temporizador activo mientras la ventana siga visible. Salir con el puntero libera la retención del foco de teclado; una pulsación de ratón ya liberada fuera se reconcilia con el estado de botones de Windows. Volver a activar la ventana no cuenta como movimiento ni reinicia el reloj.

Las letras nuevas se colocan sin animación antes de revelarse. El desplazamiento suave acompaña el seguimiento dentro de la canción. En escritorio, los saltos de varios versos colocan la letra directamente. Durante la expansión se conserva la letra saliente hasta el cambio de escena.

## Sin letra sincronizada

La columna de letra solo aparece con letra sincronizada. Una letra sin tiempos no tiene nada que seguir y quedaba como un bloque fijo, así que con `plain`, `instrumental`, `not_found` o una carga fallida Big Picture usa el diseño portada: portada, título, artistas y el mismo dock (posición a todo el ancho, transporte, dispositivo y volumen). Mientras la letra se está cargando se conserva el diseño en pantalla, para que un cambio de canción no salte de un diseño a otro; al abrir sin respuesta todavía se parte del dividido y la primera respuesta se aplica sin animación; los cambios posteriores se deslizan. La regla está en `bigPictureLyrics` (`shared/utils/immersive.ts`) e `Immersive.BigPictureLyrics`, fijada por `lyricsCases` en `tests/fixtures/immersive-layout-contract.json`. Durante una expansión retenida el diseño sigue a la escena en pantalla y cambia al terminar. El reproductor ampliado del teléfono no cambia.

La portada centrada usa las mismas filas que el dividido y el mismo tamaño de portada, de modo que el dock no se mueve. Al desaparecer la columna, la letra se desvanece en 250 ms mientras la portada y los metadatos se desplazan al centro en 600 ms (`layoutMs`, con la curva del reposo) y el oscurecido del fondo ambiental tras la letra se retira en el mismo tiempo. Al volver una letra sincronizada el recorrido es el inverso: la letra se coloca y sincroniza sin animación y aparece cuando la portada ya ha llegado a su columna. Ya centrada, la portada queda quieta: el movimiento lo dan el fondo ambiental y la portada animada, que se mantiene. El reposo crece y recentra igual que en el dividido. El movimiento reducido y los efectos desactivados aplican el estado final directamente.

## A continuación

La tarjeta anticipa los últimos diez segundos según la posición del medio, no según un reloj independiente. Muestra la siguiente aparición de la cola efectiva, con su portada, artista, duración y cuenta atrás. No aparece con repetición de una canción, al volver a la misma entrada o al terminar una cola sin repetición. En pausa o buffering conserva el estado real. Buscar hacia atrás fuera de ese intervalo la retira.

En Windows la tarjeta solo aparece cuando la siguiente canción entra por corte: transiciones desactivadas, o AutoMix/Crossfade con el modo vídeo activo y una canción de YouTube (el motor corta sin mezclar). Con AutoMix o Crossfade la sustituye la mezcla de portadas (ver «Mezcla de portadas»), y la portada siguiente se precarga en silencio durante esos diez segundos. Cambiar el modo con la tarjeta visible la retira por la derecha; volver a «Desactivado» la muestra de nuevo si quedan menos de diez segundos. La regla es `MainViewModel.MixesTransitions`, la misma que usa el motor para decidir si mezcla.

Al empezar a mostrarse, la tarjeta y su fondo entran desde el borde derecho y desaceleran durante 320 ms hasta su posición. El movimiento reducido y los efectos desactivados muestran directamente la posición final.

Tiene dos versiones con los mismos datos. Con los controles visibles se coloca a la derecha del contenido, 136 px por encima del dock, con 420 × 120 px. En el modo compacto (reposo) se ancla a la esquina inferior derecha, a 32 px de ambos bordes: es la misma maqueta escalada 4/3 (160 px de alto, portada de 107 px) y más alargada, con el 38 % del ancho de la ventana entre 420 y 640 px. Al entrar o salir del reposo con la tarjeta visible se desplaza entre ambas posiciones en 320 ms, fotograma a fotograma, para que la región del fondo ambiental la siga; con movimiento reducido o efectos desactivados cambia directamente. Las letras terminan 16 px antes de la tarjeta en ambas versiones. Con la portada centrada (sin letra sincronizada), si la tarjeta invade la columna de portada, título y progreso, se estrecha para dejar 24 px (`avoidGap`) y, si no cabe a 420 px, reduce su escala hasta la de la versión acoplada (mínimo 315 px de ancho). La regla está en `nextCardBounds` (`shared/utils/immersive.ts`) e `Immersive.NextCardBounds`, fijada por `cards` en `tests/fixtures/immersive-layout-contract.json` (los casos con `avoid` cubren la columna centrada).

El shader ambiental comparte su fase y bucle de render con la tarjeta; usa una tercera textura de portada y una región redondeada. Al confirmarse el comienzo del tema anunciado, la región se expande durante 1,2 segundos desde la versión de la tarjeta que esté en pantalla y la portada viaja hasta su posición principal. Promover la textura precargada evita un segundo fundido al finalizar. El audio sigue su avance habitual. Las solicitudes tardías se descartan por generación e identidad de entrada.

La web dispone de un fallback CSS. Windows conserva una paleta de respaldo si falla el renderizador. El movimiento reducido y la preferencia de efectos desactivada evitan la expansión. Cerrar cancela timers y animaciones; reabrir restaura los controles completos.

Los tiempos están en `BIG_PICTURE` (`shared/utils/immersive.ts`) y `Immersive` (`desktop/Openfy.Core/Immersive.cs`). Mantenerlos iguales.

## Mezcla de portadas «Cruce» (AutoMix y Crossfade)

Mientras dura una mezcla real del motor (`TransitionPlan.Kind` distinto de `none`), Big Picture muestra las dos canciones como un cruce de platos. En **Ajustes › Personalización › «Diseño de la mezcla»**, cada dispositivo elige entre tres disposiciones —**Par** (por defecto), **Diagonal** y **Apilado**— tanto en horizontal como en vertical:

1. **Entrada:** la portada saliente deja el hueco y se coloca en su posición de reposo; la entrante llega desde el borde derecho de la ventana mientras aparece, cuando la letra (que se retira en 200 ms) ya dejó su columna. El título del reproductor cambia a la canción entrante solo cuando su fundido de salida lleva 220 ms en pantalla, contados desde el primer fotograma de la escena.
2. **Mezcla:** el conjunto se centra en la ventana y ocupa el escenario libre (bajo la cabecera y sobre el dock, o hasta 24 px del borde inferior en el modo compacto), mientras el título, el artista y la barra mini del reproductor se retiran hasta el aterrizaje para que ningún título quede bajo la portada equivocada:
   - **Par (por defecto):** las dos portadas iguales quedan lado a lado (hasta el 66 % del alto en horizontal, con al menos un 6 % de margen lateral y un hueco central de media portada, mínimo 168 px), cada una con su título y artista debajo.
   - **Diagonal:** la portada saliente se coloca arriba a la izquierda y la entrante abajo a la derecha, solapadas un 10 % del lado; los títulos se sitúan en las esquinas libres con las etiquetas «Sale»/«Entra», y el crossfader va debajo a todo el ancho en vertical o a la derecha del par en horizontal. En este modo hay relevo de profundidad: la entrante pasa al frente al llegar al punto medio de la mezcla (ganancias iguales).
   - **Apilado:** columna centrada con la saliente arriba, el crossfader en medio y la entrante abajo; los títulos van bajo cada portada en vertical y a la derecha de cada portada en horizontal (con un crossfader más bajo, mínimo 88 px).
   - **Profundidad:** el tamaño y el brillo de cada portada siguen su ganancia *equal-power* (coseno saliente, seno entrante): la canción que se apaga baja hasta el 88 % y el 55 % de opacidad, la que entra sube al 100 %; a mitad de mezcla quedan iguales. La portada más fuerte late un máximo del 2 % con los graves del analizador, y el latido se apaga con los haces para aterrizar exacta.
   - **Crossfader:** muestra el modo (`AUTOMIX` o `CROSSFADE`), un riel teñido del color de la portada saliente al de la entrante con un cursor de fader que recorre el progreso real de la mezcla, y una cifra: con AutoMix y análisis de ambas pistas, los BPM (`124 → 126 BPM`) y debajo la tonalidad Camelot (`Tono 8A → 9A`) o «Tempo sincronizado»; si no, una cuenta atrás de lo que queda de mezcla («8.6 s» … «0.0 s», con cifras tabulares) con «Fundido cruzado» o «Mezcla automática». La cifra crece con el hueco (de 20 a 44 px) sin partir «124 → 126 BPM».
   - Detrás, un velo oscuro del 30 % y cuatro haces de luz blancos al 12 % que giran despacio.
3. **Salida:** los títulos y el crossfader se desvanecen; la saliente se desliza un poco a la izquierda mientras se desvanece y la entrante crece hasta ocupar el hueco completo. El título, el artista y la barra mini vuelven a mitad de ese crecimiento (55 %) y la letra al 80 %, cuando la portada ya dejó su columna, así que el aterrizaje nunca muestra una portada sola.

Entrada y salida duran el 30 % de la mezcla, con un máximo de 1 s cada una. Un cambio de dividido a portada centrada (o al revés) se aplica al terminar, con el deslizamiento habitual de 600 ms.

**Sincronía, ritmo y aterrizaje.** En todas las plataformas el avance visual usa `StepClock` (`MixScene.StepClock` / `mixStepClock`): parte de cero, recupera retrasos con suavidad sin adelantarse al audio y nunca reinicia una mezcla ya empezada (recuerda la `generation` activa y no arranca si el progreso ya superó la fase de entrada).

- **Windows:** sigue el progreso del hilo de render WASAPI (`DeckMixerProvider.TryGetTransitionProgress`, sin locks ni asignaciones), conducido por `RenderingTime`.
- **Web/PWA:** `app/lib/audio-graph.ts` expone `mixElapsedSec()` sobre el reloj de `AudioContext`, y el store `app/stores/player.ts` publica `mixScene`, `mixSceneElapsedSec()` y `mixesTransitions`.
- **Android:** `playback/MixSceneStore` expone un `StateFlow` que `PlaybackService` alimenta con la misma base `SystemClock.elapsedRealtime()` que usa el job de finalización de la transición, junto con `mixesTransitions`.
- **iOS:** `MixCrossSceneView.swift` (dentro de `PlayerView`) muestrea el progreso sobre el reloj del host (`CMClockGetHostTimeClock`) y ofrece las tres disposiciones tanto en vertical como en horizontal.

Durante la mezcla la tarjeta «A continuación» permanece oculta mientras `mixesTransitions` está activo. El progreso mostrado queda congelado hasta que vuelve la información de la canción entrante (`InfoLands`, 0,98 del crecimiento) y la letra regresa poco después (`LyricsLand`, 0,997). El aterrizaje normal se completa sin fundido; una interrupción (pausa, salto o desactivar efectos) desvanece la escena en 240 ms, o de forma instantánea si no hay movimiento activo.

**Excepciones.** Las mezclas de menos de 1 s, el estilo Escenas, el escenario de vídeo, el movimiento reducido y los efectos desactivados no muestran la escena; usan el fundido de escena de 160 + 240 ms (o el cambio directo sin efectos). La tarjeta «A continuación» tampoco aparece en esos casos, porque sigue habiendo mezcla.

**Contrato compartido.** La geometría y los tiempos viven en `desktop/Openfy.Core/MixScene.cs` con gemelos exactos en `shared/utils/mix-scene.ts`, `android/app/src/main/java/app/openfy/android/ui/MixScene.kt` e `ios/Openfy/Mix/MixScene.swift`, fijados por `tests/fixtures/mix-scene-contract.json` (no forma parte de `Immersive`, que coincide con `BIG_PICTURE`). Incluye `Arrangement`, `Arrange`, `FrameFor`, `IncomingInFront`, `ParseArrangement` y las cajas/alineación de títulos en `Layout`. El fixture se regenera exclusivamente con xUnit `MixSceneContractTests` y `OPENFY_WRITE_MIX_SCENE_FIXTURE=1` —nunca a mano— y lo verifican Vitest (`tests/unit/mix-scene.test.ts`), xUnit, Android (`MixSceneContractTest`) e iOS (`MixSceneContractTests`). La regla de texto del crossfader queda fijada por `tests/fixtures/mix-describe-contract.json` (`mixDescribe` en TypeScript, `MixScene.describe` en Kotlin, `DescribeMix` en Windows y `MixScene.mixDescribe` en Swift), con las claves de idioma `player.mix.*` en `shared/locales`.

### Variante vertical y notas por plataforma

En pantallas verticales de teléfono, `Arrange` selecciona `PortraitPair`, `DiagonalPair(..., portrait: true)` o `StackedPair(..., portrait: true)` según «Diseño de la mezcla». En **Par** (`PortraitPair`), las dos portadas se colocan lado a lado y el crossfader a todo el ancho debajo de ellas (`PortraitPairGap`, `PortraitCaptionSpace`, `PortraitBridgeGap`, `PortraitBridgeHeight`, `PortraitMaxHeightShare`, `PortraitFootRoom` y `PortraitCaptionGap`). Según el escenario, resultan portadas de:

- iPhone `390×844`: ~163 px (`162,6 px`);
- Android `412×915`: ~172 px (`172,28 px`);
- `375×667`: 156 px.

**Dónde aparece:**

- **Windows:** Big Picture (marco horizontal; las tres disposiciones).
- **Web/PWA:** Big Picture en escritorio y en teléfono horizontal (marco horizontal), y el reproductor ampliado en vertical de la PWA en teléfono (marco vertical), con las tres disposiciones.
- **Android:** `MobileBigPicture` en horizontal (marco horizontal) y `FullPlayer` en vertical (marco vertical; en tabletas y pantallas anchas usa el marco horizontal), con las tres disposiciones.
- **iOS:** `MixCrossSceneView.swift` en `PlayerView`, en vertical y en horizontal (la app sigue bloqueada en vertical salvo el reproductor ampliado, que puede girar mediante `OrientationLock.swift`), con las tres disposiciones. Pendiente de validar en iPhone físico.

**Accesibilidad:** una región viva persistente (`aria-live="polite"` en Web, `LiveRegionMode.Polite` en Android) anuncia «Mezclando con {modo}: …» una sola vez al comenzar; en iOS, `MixCrossSceneView` agrupa el anuncio en una única etiqueta accesible (`accessibilityElement(children: .ignore)`). Las portadas de la escena quedan ocultas para las tecnologías de asistencia, y los elementos ocultos del reproductor subyacente reciben `inert` en Web, pierden clics, foco y semántica (`hiddenForMix` con `clearAndSetSemantics`) en Android, y usan `mixHidden` (`allowsHitTesting(false)` + `accessibilityHidden(true)`) en iOS.

En Windows la vista está en `PlayerWindow.Automix.cs` y los haces, hechos solo con Composition, en `Graphics/MixBeams.cs`. La comprobación aislada `--big-picture-automix` (que acepta `--visual-mix-layout pair|diagonal|stacked` dentro de `--visual-players`) cubre la ausencia de tarjeta, el cambio de modo en directo, la escena con Crossfade de 6 s con controles y en compacto (capturas `windows-crossfade-pair.png`, `windows-crossfade-compact.png` y `windows-crossfade-done.png`), el ritmo de fotogramas, la pausa a mitad de mezcla y los efectos desactivados. Una ventana tapada por otra a pantalla completa no recibe fotogramas del compositor: la comprobación mueve entonces la escena con su propio bucle y marca `occludedPacing`. Con los audios sintéticos de prueba, AutoMix planifica mezclas de 1,2 s, por lo que ahí se comprueba la excepción de mezcla corta. Las capturas no incluyen los haces: son visuales de Composition que la captura no compone. En iOS, el arnés de capturas del simulador acepta `-openfyMixScene <modo>:<progreso>`.

## Estilo «Escenas»

En **Ajustes › Reproducción y apariencia › Estilo de Big Picture**, elige **Escenas**. El modo predeterminado sigue siendo **Clásico**. El botón de la cabecera permite alternar los dos modos sin salir de Big Picture. Cada dispositivo conserva su configuración. La web usa las claves `openfy-big-picture-*` y `openfy-scenes-*`. Windows guarda el modo Clásico o Escenas en las preferencias de la aplicación y los ajustes del estudio en el perfil WebView2 de Openfy. Las dos ventanas de Windows comparten los ajustes. El navegador externo conserva su propia selección. En iOS y Android los ajustes del estudio se guardan en el teléfono.

En Ajustes, la vista previa abre en pausa. Usa la portada de la canción actual si existe, una letra de muestra y un reloj independiente. Puedes ver el movimiento, recorrer los fondos y comparar cambios sin reproducir audio ni mover la posición de la canción. En pantallas estrechas con altura suficiente la vista previa permanece visible al desplazarte por los controles. Se suspende al salir de la vista o abrir el reproductor.

Ajustes y el panel **Elegir escena** del reproductor comparten `ScenesStudio.vue` y tres pestañas. El panel reserva espacio junto a la letra. En las aplicaciones móviles, abrirlo oculta temporalmente los controles de transporte. En la PWA girada, los deslizadores siguen el eje del escenario.

- **Escenas** ofrece Aurora, Relieve, Contornos, Nebulosa, Prisma, Horizonte, Cáusticas, Órbita y Terciopelo. **Automático** rota por canción y sección. Al pulsar una miniatura se fija el fondo en **Una escena**. **Mi selección** permite marcar entre uno y nueve fondos para rotar. En este modo las miniaturas son casillas de selección.
- **Color** toma como referencia la portada, una de seis paletas o dos colores propios. Admite armonías en OKLCH, matiz de −60° a +60°, intensidad y atmósfera. Las pruebas de contraste comparan el color de acento con el fondo oscuro de la paleta y el de las etiquetas. El contraste sobre cada píxel de una escena animada depende de la composición.
- **Estilo** permite combinar cuatro distribuciones, cuatro familias tipográficas, cuatro animaciones y tres velocidades. El reproductor superior muestra la portada, el título, el artista, el botón de favorita y una barra que permite cambiar de posición. Se puede ocultar en reposo. Con letra sincronizada, el tamaño de la palabra se ajusta al espacio disponible y el verso opcional sigue la palabra activa. Sin tiempos, la portada y los datos se centran sobre el fondo. Con movimiento reducido o efectos desactivados, el fondo queda quieto y las palabras cambian por opacidad.

### Variantes por escena

Las nueve miniaturas abren un submenú en **Una escena**. Elige **Original** o una de las variantes del fondo. La vista previa sigue visible. En Ajustes, si el contenedor supera los 520 px, las tarjetas se organizan en dos columnas. Cuando hay tres opciones, Original ocupa la fila superior. **Volver** conserva la elección y devuelve el foco a la miniatura. Las flechas recorren las opciones. En la galería, Intro o Espacio abren el submenú. En el reproductor, el primer `Escape` vuelve a la galería y el siguiente cierra el panel.

Hay 22 variantes fijas. Las 17 composiciones nuevas comparten la misma identidad al alternar entre dibujo y cámara. Las cinco variantes anteriores conservan sus ajustes y sus capas.

| Escena | Composiciones nuevas | Variante anterior |
| --- | --- | --- |
| Aurora | Corona boreal · Noche de faroles | — |
| Relieve | Mar de dunas · Valle de tinta | Plata Minimal |
| Contornos | Túnel de pulso · Archipiélago | — |
| Nebulosa | Galaxia espiral · Púlsar | — |
| Prisma | Rosetón · Ciudad de cristal | Neón Líquido |
| Horizonte | Autopista solar · Faro de medianoche | Eclipse Cósmico |
| Cáusticas | Medusas · Laguna de loto | Océano Cristal |
| Órbita | Soles gemelos · Estación orbital | — |
| Terciopelo | Rosa de seda | Cine Noir |

La vista previa y la cabecera del reproductor indican el nombre elegido. El catálogo `SCENES_STUDIO_PRESETS` agrupa las variantes fijas por `singleScene`. Concierto es la configuración predeterminada de **Automático**. Al cambiar de fondo o pasar a una rotación se recuperan los ajustes de Original, compartidos por los fondos base. El color, la letra, el movimiento y el acabado del reproductor se recuerdan por separado para cada variante. La selección de fondos para rotar se conserva. **Restablecer** recupera los valores originales, todas las escenas y el modo automático, y borra las personalizaciones guardadas de las variantes.

El navegador guarda la elección en `openfy-scenes-variant`. Al salir de un diseño conserva sus preferencias en `openfy-scenes-look-<id>`. Al actualizar desde el antiguo editor se reconocen las combinaciones de una escena fija que corresponden al catálogo, conservando sus ajustes visuales. Las combinaciones libres vuelven al fondo base. Una coincidencia de paleta y letra nunca selecciona por sí sola una de las 17 composiciones nuevas. Al retirar Noche de ópera, quien la tenía activa vuelve a Terciopelo Original con sus preferencias de Original. Se retiran las claves `openfy-scenes-blend-*`. El motor solo compone las capas previstas para cada variante. El ajuste independiente **Diseño de la mezcla** sigue controlando las portadas de AutoMix y Crossfade.

### Reproductor y vista previa

En **Estilo › Reproductor superior**, **Liquid Glass** toma los colores de la escena y deja ver el fondo difuminado bajo un borde con reflejos. Un destello sigue la posición de la canción en la barra de progreso. Si «Efectos de transparencia» está desactivado o sigue a un sistema que pide reducirla, el cristal conserva los colores y reflejos sobre una base sólida. Para forzar la transparencia se puede elegir **Activados** en ese ajuste. **Flotante** deja el título y el artista en dos líneas directamente sobre la escena. **Mínimo** conserva esa superficie sin fondo ni borde, reduce la portada y reúne título y artista en una línea. La vista previa usa los mismos acabados. Sin letra sincronizada, el acabado se aplica a la información bajo la portada central.

`BigPictureScenes.vue` utiliza el mismo motor WebGL2 en la vista previa y el reproductor. Mientras enlaza el programa, cuando falta WebGL2 o si se pierde su contexto, se muestra una única imagen del fondo o de su variante. CSS aproxima los colores personalizados. Esta alternativa conserva la letra y los controles, pero los fondos son estáticos. El service worker precarga las 64 imágenes (nueve originales, 22 variantes y Concierto por versión) y la fuente de cartel. La vista previa y el renderizado por software limitan el dibujo a 24 fps.

### Composiciones de estudio

`STUDIO_ARTWORK` asocia cada composición con su escena. El identificador también distingue los programas en las cachés de 2D y 3D, incluso al pasar de un estilo a otro de la misma escena. En ambos modos se carga bajo demanda `app/lib/scenes-studio/artwork.ts` y se compila solo el diseño seleccionado. El dibujo 2D usa coordenadas de pantalla sin cargar Three.js. En 3D, las intersecciones se calculan a partir de los rayos de la cámara y la posición de cada superficie. Los dos modos reciben el color, la velocidad y las bandas musicales del reproductor.

- `vistas.ts` reúne Aurora, Relieve y Horizonte. Por ejemplo, Autopista solar cambia la carretera recta del cartel por una ruta curva con postes que pasan a ambos lados de la cámara.
- `space.ts` reúne Contornos, Nebulosa y Órbita. Galaxia espiral pasa de una vista cenital con brazos dibujados a un disco inclinado con capas de polvo. En Estación orbital los anillos planos dan paso a un observatorio con módulos, antenas y alas solares sobre un planeta con atmósfera.
- `objects.ts` reúne Prisma, Cáusticas y Terciopelo. Ciudad de cristal extiende el espectro de barras en cuatro filas de torres de vidrio con reflejos. Cada torre tiene una base fija y su altura sigue la música.
- En 3D, `spatial.ts` elige el fondo de `skies.ts` o la versión espacial del dibujo y añade las mallas de `models.ts` cuando corresponda. `pass.ts` evalúa una cuadrícula de vértices por instancias y calcula las normales tras la deformación. La pagoda, el faro, las alas solares, las gemas, los pétalos y el papel de los faroles se ocultan entre sí según su profundidad. Las medusas superponen la luz de sus campanas y filamentos. El halo de cada farol se extingue antes del borde de su superficie. En 2D también se limita el halo para que no aparezcan cortes rectangulares.

Las miniaturas y la medición respetan el encuadre de la distribución de letra de cada estilo. El perfil de velocidad del estilo también modula la animación y la respuesta a la música durante la prueba.

### Escenas en 3D

Activa **Escenas en 3D** bajo la vista previa en Ajustes o en la pestaña **Escenas** de **Elegir escena**. El interruptor se aplica a todos los fondos, variantes y modos de rotación. Al cambiar de versión se conservan el fondo, la variante, el color, la tipografía y el reproductor superior. La preferencia local `openfy-scenes-3d` tiene prioridad sobre la del piloto `openfy-scenes-eclipse-3d`. Si no hay preferencia o se restablece el estudio, el 3D queda desactivado.

El módulo `app/lib/scenes-3d/stage.ts` se carga al activar el 3D y usa el contexto WebGL2 y el reloj de `scenes-gl.ts`. El service worker puede precargar los archivos de JavaScript. Three.js calcula las cámaras de perspectiva y las matrices. Las líneas de tiempo pausadas de GSAP se evalúan con el reloj de la escena. El analizador Web Audio existente aporta graves, medios y agudos. La cámara y el fondo dejan de avanzar en pausa, con la pestaña oculta o con movimiento reducido. La letra y los controles conservan su resolución.

- **Aurora** proyecta tres cortinas de luz a distintas distancias. La cámara se desplaza entre dos orillas de bosque y mira hacia tres cordilleras. La superficie del agua refleja las mismas cortinas y montañas con una dirección que cambia con el oleaje.
- **Nebulosa** atraviesa seis planos de gas y polvo alrededor de un cúmulo estelar. Cada plano filtra la luz de los siguientes. Los planos comparten una textura RG de 512 × 512. Las estrellas avanzan con una velocidad propia y constante. La música modula el brillo sin desplazar de golpe las estrellas. Aurora y Nebulosa están en `sky.ts`.
- **Prisma** calcula el recorrido de la luz por un cristal de 32 caras con dispersión por canal, reflexión interna y bordes iluminados en `crystal.ts`. Once fragmentos giran alrededor del cristal y pueden pasar por delante o por detrás. Los destellos se dibujan por instancias sobre un suelo reflectante.
- **Cáusticas** proyecta luz sobre el fondo del mar en `underwater.ts`. Dos bancos de peces a distintas profundidades se dibujan en una llamada instanciada. El movimiento de la cola se calcula en los vértices. Las burbujas se añaden después.
- **Relieve**, **Contornos** y **Terciopelo** usan mallas en `surfaces.ts`. La niebla sigue los valles, los pulsos recorren las curvas de nivel y el reflejo del tejido cambia según la orientación de sus fibras. El detalle de la trama disminuye al alejarse para limitar el parpadeo.
- **Horizonte** y **Órbita** comparten `scenes-eclipse.ts`. Horizonte anima la corona solar, el relieve del lado en sombra, los cabos costeros y el reflejo del eclipse. En Órbita una segunda luna recorre el plano de los anillos. La variante Eclipse Cósmico de Horizonte conserva su composición original en 3D.

La referencia visual de Aurora son las [cortinas polares de la NASA](https://science.nasa.gov/earth/earth-observatory/cruising-past-the-aurora-borealis-147984/). Para Nebulosa se tomó como referencia el [recorrido por nubes de polvo de Carina](https://science.nasa.gov/missions/webb/new-visualization-from-nasas-webb-telescope-explores-cosmic-cliffs/). Prisma usa una aproximación de [dispersión y reflexión interna](https://pbr-book.org/4ed/Reflection_Models/Specular_Reflection_and_Transmission). El motor genera las imágenes localmente sin descargar texturas ni vídeos.

El fondo individual se dibuja directamente salvo cuando incluye sólidos. En ese caso el compositor reserva y reutiliza un único búfer de profundidad de 24 bits, ajustado a la resolución del fondo. Las variantes que usan dos capas las componen en la GPU. En una transición de 1,2 segundos se reutiliza una captura del último fotograma para evitar animar dos composiciones simultáneas. El motor conserva hasta cuatro escenas recientes y descarta las selecciones que terminan de cargar fuera de orden. Si falla la carga del 3D se intenta el motor original, que compila las capas visibles y conserva hasta cuatro programas. Si falta WebGL2 o se pierde su contexto, se muestra la alternativa estática. Las miniaturas con prefijo `3d-` corresponden a los fondos y estilos en 3D.

El límite de dibujo es de 60 fps para escritorio, 30 para la web táctil y 24 para la vista previa o el renderizado por software. En 3D, si más del 20 % de los intervalos de una ventana de 1,5 segundos supera 1,42 veces el intervalo objetivo, se reduce la escala del fondo por pasos de 12,5 puntos porcentuales hasta el 62,5 % de la escala inicial. Tras cuatro ventanas estables con menos del 4 % de intervalos tardíos recupera un paso.

#### Medición de los fondos

Con el Node privado, `node scripts/bench-eclipse.mjs --all` compara las dos versiones en Chromium a 1920 × 1080. Mide los nueve fondos y las 22 variantes fijas durante cuatro segundos por versión tras 1,5 segundos de calentamiento. Concierto rota entre los nueve fondos. Los resultados y capturas están en `output/eclipse/tour/gpu/`. Sin `--all` se alternan tres muestras de ocho segundos por versión de Eclipse Cósmico con dos segundos de calentamiento en `output/eclipse/gpu/`. Añade `--software` para medir SwiftShader en el directorio paralelo `software/`.

El informe `result.json` registra el adaptador, los tamaños reales del búfer, los intervalos de dibujo y, si el navegador lo permite, el tiempo de GPU de uno de cada cinco dibujos. Se usan bandas de audio sintéticas. El inicio se mide con el JavaScript ya cargado. Las cifras corresponden a dibujos enviados por el motor. La presentación del navegador, el reproductor completo y los teléfonos físicos requieren mediciones aparte.

Antes de ampliar el catálogo, el 25 de diciembre de 2026 se midieron las 14 configuraciones iniciales en Chromium 158 con una NVIDIA GeForce RTX 4060 Ti y ANGLE D3D11. Los búferes se mantuvieron en 1920 × 1080 al repetir el recorrido antes y después del rediseño. La referencia anterior en 3D corresponde al commit `258d438e`. Las columnas de GPU indican la mediana de milisegundos por dibujo. Son muestras breves en una GPU dedicada. Falta medir en gráficos integrados y teléfonos físicos.

| Fondo o variante | fps 2D | fps 3D anterior | fps 3D nuevo | GPU 2D (ms) | GPU 3D anterior (ms) | GPU 3D nuevo (ms) |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Aurora | 59,76 | 59,75 | 60,00 | 0,68 | 0,50 | 0,85 |
| Relieve | 59,76 | 59,76 | 59,76 | 1,30 | 0,35 | 0,73 |
| Contornos | 59,75 | 59,74 | 59,99 | 0,55 | 0,18 | 0,21 |
| Nebulosa | 59,76 | 59,74 | 59,99 | 0,78 | 0,52 | 0,72 |
| Prisma | 59,76 | 59,99 | 59,78 | 0,47 | 0,45 | 0,44 |
| Horizonte | 59,99 | 59,76 | 59,76 | 0,38 | 0,29 | 0,65 |
| Cáusticas | 59,75 | 60,00 | 60,00 | 0,31 | 0,20 | 0,49 |
| Órbita | 59,76 | 59,76 | 59,76 | 0,48 | 0,18 | 0,26 |
| Terciopelo | 59,75 | 60,03 | 59,75 | 0,39 | 0,12 | 0,16 |
| Eclipse Cósmico | 60,01 | 60,00 | 60,00 | 0,70 | 0,32 | 0,32 |
| Océano Cristal | 59,74 | 59,99 | 59,75 | 0,90 | 0,73 | 1,37 |
| Cine Noir | 59,73 | 60,02 | 59,76 | 0,83 | 0,33 | 0,39 |
| Neón Líquido | 59,74 | 59,76 | 59,76 | 1,18 | 0,98 | 1,18 |
| Plata Minimal | 59,75 | 59,75 | 59,74 | 1,30 | 0,35 | 0,73 |

#### Medición de los estilos nuevos

El 26 de diciembre de 2026 se midieron las 17 composiciones en la misma RTX 4060 Ti con ANGLE D3D11. Todos los búferes se mantuvieron en 1920 × 1080. Se repitieron Noche de faroles, Faro de medianoche, Medusas y Rosa de seda después de ajustar el brillo bajo la letra y el modelado de los pétalos. La tabla recoge la última medición de cada estilo. Las columnas de GPU muestran la mediana y el percentil 95 de tiempo por dibujo en milisegundos.

| Estilo | fps 2D | fps 3D | GPU 2D (ms) | GPU 3D (ms) | GPU 3D p95 (ms) |
| --- | ---: | ---: | ---: | ---: | ---: |
| Corona boreal | 59,25 | 59,51 | 0,41 | 0,95 | 1,29 |
| Noche de faroles | 59,77 | 59,75 | 0,47 | 0,80 | 0,81 |
| Mar de dunas | 59,73 | 59,76 | 0,14 | 0,93 | 0,93 |
| Valle de tinta | 59,75 | 59,74 | 1,36 | 4,54 | 4,77 |
| Túnel de pulso | 59,76 | 59,73 | 0,06 | 0,67 | 0,67 |
| Archipiélago | 59,75 | 59,74 | 0,13 | 1,47 | 1,88 |
| Galaxia espiral | 60,00 | 59,75 | 0,25 | 0,76 | 0,77 |
| Púlsar | 59,75 | 60,00 | 0,18 | 0,57 | 0,84 |
| Rosetón | 59,76 | 59,73 | 0,08 | 0,12 | 0,13 |
| Ciudad de cristal | 60,00 | 59,75 | 0,13 | 0,21 | 0,22 |
| Autopista solar | 59,74 | 59,98 | 0,34 | 0,67 | 0,67 |
| Faro de medianoche | 59,76 | 60,00 | 0,33 | 1,54 | 1,84 |
| Medusas | 59,74 | 60,00 | 0,69 | 0,43 | 0,43 |
| Laguna de loto | 60,00 | 59,75 | 0,40 | 0,49 | 0,74 |
| Soles gemelos | 59,75 | 60,00 | 0,25 | 0,69 | 0,92 |
| Estación orbital | 59,73 | 59,75 | 0,20 | 0,74 | 0,93 |
| Rosa de seda | 59,73 | 59,75 | 0,05 | 0,19 | 0,20 |

### Integración con Windows

Ajustes y Big Picture cargan dos vistas del paquete local `Assets/ScenesPlayer`. El punto de entrada `scenes-player/SceneHost.vue` monta `ScenesStudio.vue` y `BigPictureScenes.vue` con los mismos materiales, cámaras, tipografías y miniaturas que la web. WinUI mantiene la ventana, la cola, el transporte y el cambio a vídeo. La cabecera de Escenas permite marcar favoritos y mover la reproducción. Con letra sincronizada, la composición reserva el mismo espacio que la web para los controles. Sin ella, el reproductor nativo conserva la portada.

`SceneStudioHost.cs` sirve los archivos mediante un [origen virtual de WebView2](https://learn.microsoft.com/en-us/microsoft-edge/webview2/concepts/working-with-local-content). Solo acepta la página de la vista activa. `Openfy.Core/SceneStudio.cs` limita los mensajes según su origen, la vista, la pista y la duración. La portada se entrega como imagen local reducida. El estudio recibe la letra, los metadatos y la paleta sin rutas del sistema ni credenciales. `BroadcastChannel` intercambia las preferencias entre ventanas.

Durante la reproducción, el reloj del motor y las bandas de graves, medios y agudos llegan a 30 Hz. El adaptador interpola hasta 150 ms entre mensajes. La cadencia de dibujo es independiente y respeta el límite opcional de 24 fps de Windows. Al minimizar se detienen las muestras periódicas. Al cerrar Big Picture, activar vídeo o volver a Clásico se libera el escenario. El renderizador Direct3D anterior queda suspendido mientras se ve el estudio. Si falla el arranque de WebView2, Windows recupera las tres escenas anteriores y permite reintentar desde Ajustes. Si solo falta WebGL2, se mantiene la imagen de la variante seleccionada, igual que en la web.

### Integración con iOS y Android

En el teléfono selecciona **Escenas** en Reproducción y apariencia y pulsa **Personalizar escenas** en iOS o **Elegir escena** en Android. En Big Picture, el botón de deslizadores abre el mismo editor sobre la canción. Mientras esté abierto, la interfaz permanece visible y cede el espacio de los controles al menú. Cierra con la cruz o, en Android, con Atrás. Al volver a Clásico o al vídeo se libera la vista. Cuando falta letra sincronizada se conserva la portada nativa sobre el fondo.

Ambas aplicaciones incluyen el editor, las letras, los materiales y las 62 imágenes de los fondos y variantes seleccionables de `scenes-player/`, además de las dos de Concierto para Automático. El paquete móvil tiene rutas relativas y un único script. Los módulos de Three.js se inicializan al pedir 3D. El escenario y los ajustes arrancan con las preferencias locales de la aplicación. Solo se guardan las claves de Escenas. El reproductor aporta los metadatos, la letra, el estado de favorito y, cuando está disponible, una miniatura de la portada de 128 píxeles. La vista de Ajustes tiene un reloj de muestra propio y no envía órdenes de reproducción.

El reloj nativo entrega la posición y las tres bandas hasta 30 veces por segundo. El análisis usa ventanas Hann de 2048 muestras y separa las bandas en 250 y 2500 Hz. Se copia el audio mono en una cola de tamaño fijo y se calcula la FFT fuera del hilo de audio. Si falta PCM, las bandas permanecen en cero. Pausar, reducir el movimiento o pasar a segundo plano reduce el trabajo de animación. El escenario móvil tiene un límite de 30 fps y la vista previa, de 24 fps. Estos límites no garantizan la cadencia de una GPU concreta.

Si falta WebGL2 o se pierde el contexto se muestra la imagen de la composición elegida. Si la vista web no consigue abrirse o su proceso termina, Big Picture recupera el motor nativo anterior y Ajustes permite reintentar. Consulta la [paridad móvil](platform-parity.md#estudio-de-escenas-en-ios-y-android) para las limitaciones y la validación.

### Integración con macOS

La Mac usa el mismo paquete con `--mac`, a 60 fps y con ratón y teclado. Al elegir una escena en la barra de Big Picture, desde el iPhone o en la ventana de Ajustes, la página la aplica sin recargarse, y la letra y la canción siguen a la vista. Mientras se abre la página se ven la portada y los datos de la canción sobre el fondo oscuro. `node scenes-player/check-mac.mjs <carpeta del paquete>` repite 50 aperturas y cierres en Chromium y comprueba que un cambio de escena conserva el documento y la letra.

### Verificación del estudio

Tras modificar los fondos o los estilos predefinidos, ejecuta `node scripts/render-scenes.mjs` con el Node privado y Chromium de Playwright para regenerar `public/scenes/*.webp`. Comprueba el contrato compartido `tests/fixtures/scenes-studio-contract.json` con `tests/unit/scenes-palette.test.ts` y los recorridos de `tests/e2e/big-picture-scenes.spec.ts` en Chromium y WebKit móvil. Las pruebas comparan el color reducido de las 17 composiciones entre 2D y 3D y verifican la recuperación de Original al retirar una variante, la persistencia entre Ajustes y el reproductor y la selección con el teclado. Incluyen comparación de color entre las imágenes 2D y 3D de Aurora, Nebulosa, Prisma y Cáusticas, avance y pausa de sus fondos, submenús, retorno con teclado, preferencias por variante, migración de combinaciones anteriores, los nueve fondos en 3D, sus miniaturas, una transición en movimiento, vista previa, recuperación ante un fallo de asignación de textura, pérdida de contexto, texto con y sin tiempos, movimiento reducido y ambos giros del teléfono.

La [comprobación de Windows](../platforms/windows/performance-and-builds.md#estudio-de-escenas) recorre el catálogo del contrato y compara el lienzo con la web de producción. En Android, `SceneStudioTest` cubre el contrato y el analizador. `SceneStudioDeviceTest` comprueba el tamaño de las vistas, la selección, el cambio de modo y el menú. `ScenesIconsUiTest` recorre el reproductor con una pista local. En iOS, `SceneStudioTests` verifica recursos, bandas, persistencia y apertura de las vistas con WebKit en el simulador.

## Portada animada

Cuando el álbum tiene motion art, su vídeo en bucle sustituye a la portada en el mismo hueco. Sigue a la escena en pantalla, no al reproductor: durante una expansión retenida se conserva el de la canción saliente. La tarjeta, la portada que viaja y el fondo ambiental usan la imagen fija. Origen, almacenamiento y límites en `docs/system/motion-art.md`.

## Verificación

Las pruebas `big-picture.spec.ts` cubren la portada centrada sin letra sincronizada, reposo, teclado/arrastre, anuncio, búsqueda, repetición, cambio durante expansión, fullscreen, PWA y movimiento reducido. Las regresiones de `immersive.spec.ts` y `mobile.spec.ts` comprueban los diseños existentes.

Para la escena «Cruce» entre plataformas:

```powershell
npx vitest run tests/unit/mix-scene.test.ts tests/unit/mix-describe.test.ts
npx playwright test tests/e2e/mix-cross-scene.spec.ts
.\gradlew testDebugUnitTest --tests "*MixScene*" --tests "*MixDescribe*"
```

La comprobación nativa se ejecuta con datos y estado aislados:

```powershell
Openfy.exe --workspace E:\openfy --state-dir <estado-aislado> --data-dir <datos-aislados> --port <puerto-libre> --visual-players <capturas> --visual-fixtures <audios-de-prueba> --big-picture-check
```

Genera `visual-players.json` y capturas de los estados completo, compacto (con canciones sin letra sincronizada, `windows-cover*.png` y la portada centrada), anuncio (con controles y en la esquina compacta), expansión y siguiente tema. Verifica también continuidad de audio, reapertura y efectos desactivados.

Añadir `--big-picture-followup` y usar los AAC de `scripts/create-big-picture-fixtures.mjs` comprueba letras largas, salto manual y con tarjeta, foco en otra ventana, salida del puntero y liberación de ratón perdida.

Para aplicar a Windows instalado, seguir `docs/platforms/windows/performance-and-builds.md` y usar `scripts/package-desktop.ps1`. Compilar `.output` con Nuxt solamente no actualiza el backend de la instalación.

Verificación del 16 de noviembre de 2026: 48 pruebas de navegador aprobadas (20 omitidas por plataforma), 29 pruebas unitarias web, 20 pruebas de contratos/letras .NET y la comprobación nativa con `--big-picture-followup`. Se revisaron capturas a 1280×800, 1538×750 y 1920×1080, además del desenfoque del compositor en una ventana real de Windows. La instalación se actualizó a **0.5.0+1794823775**, confirmada por `/api/status`. Evidencias en `output/big-picture-design/verification.json` y el informe de arranque del empaquetado en `output/desktop/reports`.

Verificación del 16 de noviembre de 2026 (desenfoque y separación compacta): 220 pruebas unitarias web, 99 pruebas .NET, `big-picture.spec.ts` e `immersive.spec.ts` (18 aprobadas, 12 omitidas por plataforma) y la comprobación nativa con `--big-picture-followup`, que ahora exige la separación compacta y la copia de los versos. Después se sustituyó el desenfoque superior por el mismo desvanecimiento del borde inferior; la comprobación nativa exige que los versos fuera de cualquiera de los bordes queden transparentes.

Verificación del 16 de noviembre de 2026 (tarjeta de esquina en compacto): 221 pruebas unitarias web (con el contrato `cards`), 99 pruebas .NET, `big-picture.spec.ts` e `immersive.spec.ts` en Chromium (15 aprobadas), con capturas `web-next-card-compact-*.png` a 1280×800, 1538×750 y 1920×1080. La comprobación nativa con `--big-picture-followup` aprobó la geometría de esquina, el regreso sobre el dock y el margen de las letras (`output/big-picture-corner-check`). Repetida tras retirar la copia desenfocada de los versos (`output/big-picture-corner-check-2`), las capturas vuelven a medir 1920×1080 y muestran la región del fondo ambiental alineada con la tarjeta en ambas versiones.

Corrección de la barra de posición (16 de noviembre de 2026): en Windows, arrastrar la barra o moverla con el teclado escribía su valor localmente y descartaba el enlace OneWay con `Position`, de modo que la barra y su seguimiento quedaban congelados tras la primera búsqueda. `PlayerControls.Seek` sigue ahora el modelo a mano, salvo mientras se elige la posición o se completa esa búsqueda. La comprobación nativa reproduce el caso (5,0 s frente a 7,0 s antes de la corrección) y exige que la barra siga la reproducción después de buscar.

Portada centrada sin letra sincronizada (16 de noviembre de 2026): 222 pruebas unitarias web (con `lyricsCases`), 99 pruebas .NET, `big-picture.spec.ts`, `immersive.spec.ts`, `lyrics.spec.ts`, `motion-art.spec.ts` y `mobile.spec.ts` en Chromium (40 aprobadas, 7 omitidas) y `immersive.spec.ts`, `mobile.spec.ts` y `big-picture.spec.ts` en WebKit móvil (10 aprobadas, 20 omitidas por plataforma). Las nuevas pruebas cubren `plain`, `instrumental`, `not_found` y error (portada centrada, sin región de letras, dock visible y reposo recentrado), el deslizamiento de 600 ms con el dock inmóvil, la carga pendiente que conserva el diseño, el movimiento reducido y el botón de letra oculto en Big Picture estrecho. Nativo aislado: `--big-picture-check` con canciones sin letra (diseño `cover`, portada centrada y columna de letras oculta en completo y compacto), `--big-picture-check --big-picture-followup` con letras sincronizadas (`split`, sin regresiones) y `--visual-players` con ambas (portada ancha y estrecha, dividido, apilado, mini y widget). El deslizamiento nativo entre diseños durante una sesión no tiene comprobación automática.

Sincronización por palabra, resplandor y corrección de memoria en Windows (25 de noviembre de 2026): Big Picture en Web/PWA, Windows y Android adopta `LyricWords` / barrido por palabra con elevación sutil y resplandor focalizado en dos niveles sobre verso activo y palabra cantada. En Windows, `--big-picture-check --big-picture-followup` (`passed: true`, `split`) y el benchmark `--benchmark-mode animated` durante 20 s a 239,76 Hz (`155,5 → 196,8 MB`) verificaron la reescritura de `LyricGlow` con `CanvasComposition` (`0.7.2+1795648951`) para eliminar la fuga nativa detectada con `TextBlock.GetAlphaMask()`. Detalles completos en [rendimiento y compilaciones de Windows](../platforms/windows/performance-and-builds.md#fuga-de-memoria-por-resplandor-de-letras-en-windows-072-2026-11-25).

Portada invisible al terminar una mezcla AutoMix/Crossfade en Windows (11 de diciembre de 2026): al aterrizar la escena, `SyncPicture()` podía dejar la visual de `artwork` a opacidad 0 mientras su bitmap aún decodificaba, y la reutilización directa del bitmap ya decodificado de la mezcla no volvía a disparar `ImageOpened` sobre `artwork`; el hueco mostraba el placeholder (degradado e icono de disco) durante toda la canción, solo cuando la entrada de la caché de `Ui.Cover` para ese tamaño estaba fría. `FinishMix` restaura ahora la opacidad de la imagen explícitamente tras reutilizar el bitmap. La comprobación `--big-picture-automix` ejecuta la pierna Crossfade primero (canción entrante aún no reproducida, caché fría) y exige fuente asignada y opacidad visual ≈ 1 tras el aterrizaje: antes del fix registraba `opacity=0.00` y fallaba; después, `opacity=1.00` con `"passed": true`. El corte normal y la promoción de la tarjeta no comparten el mecanismo (una sola asignación vía `Ui.Cover`, sin reutilización directa), y `--big-picture-check` pasó sin regresiones (`promotion: true`).
