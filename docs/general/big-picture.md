# Big Picture

> **Categoría:** General · Reproductor Big Picture | **Plataformas:** Windows, Web/PWA, Android | **Tipo:** Diseño, interacción y verificación | **Estado:** Vigente | **Código:** `shared/utils/immersive.ts`, `desktop/Openfy.Core/Immersive.cs`, `android/.../MobileBigPicture.kt`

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

## Mezcla de portadas (AutoMix y Crossfade, solo Windows)

Mientras dura una mezcla real del motor (`TransitionPlan.Kind` distinto de `none`), Big Picture muestra las dos canciones:

1. **Entrada:** la portada saliente se encoge hacia la izquierda y la entrante llega desde el borde derecho de la ventana.
2. **Mezcla:** las dos portadas quedan juntas y centradas en el hueco de la portada, cada una al 45 % de su lado y separadas un 5 %. Detrás, un velo oscuro del 30 % y cuatro haces de luz blancos al 10 % que giran despacio.
3. **Salida:** la saliente sale por la izquierda y se desvanece; la entrante crece hasta ocupar el hueco completo.

Entrada y salida duran el 30 % de la mezcla, con un máximo de 1 s cada una. Al empezar, el título y el artista pasan a la canción entrante con un fundido cruzado (160 + 240 ms), igual que la barra de progreso; en el diseño dividido la letra saliente se desvanece y la nueva aparece al terminar. Un cambio de dividido a portada centrada (o al revés) se aplica al terminar, con el deslizamiento habitual de 600 ms.

**Sincronía con el audio.** La escena no usa un reloj propio: cada fotograma lee el progreso que publica el hilo de render WASAPI (`DeckMixerProvider.TryGetTransitionProgress`, sin locks ni asignaciones), así que dura lo mismo que la mezcla. Pausar, saltar, cancelar o un final anticipado de la pista saliente retiran ese progreso y la escena termina al momento, con un fundido de 240 ms hacia la canción actual. Si el reposo o un cambio de tamaño mueven el hueco, el par lo sigue en 320 ms.

**Excepciones.** Las mezclas de menos de 1,5 s, el estilo Escenas, el escenario de vídeo, el movimiento reducido y los efectos desactivados no muestran la escena; usan el fundido de escena de 160 + 240 ms (o el cambio directo sin efectos). La tarjeta «A continuación» tampoco aparece en esos casos, porque sigue habiendo mezcla.

La geometría está en `desktop/Openfy.Core/MixScene.cs` (solo Windows por ahora; no forma parte de `Immersive`, que debe coincidir con `BIG_PICTURE`). La vista está en `PlayerWindow.Automix.cs` y los haces, hechos solo con Composition, en `Graphics/MixBeams.cs`. La comprobación aislada `--big-picture-automix` cubre la ausencia de tarjeta, el cambio de modo en directo, la escena con Crossfade de 6 s (capturas `windows-crossfade-pair.png` y `windows-crossfade-done.png`), la pausa a mitad de mezcla y los efectos desactivados. Con los audios sintéticos de prueba, AutoMix planifica mezclas de 1,2 s, por lo que ahí se comprueba la excepción de mezcla corta. Las capturas no incluyen los haces: son visuales de Composition que la captura no compone.

## Portada animada

Cuando el álbum tiene motion art, su vídeo en bucle sustituye a la portada en el mismo hueco. Sigue a la escena en pantalla, no al reproductor: durante una expansión retenida se conserva el de la canción saliente. La tarjeta, la portada que viaja y el fondo ambiental usan la imagen fija. Origen, almacenamiento y límites en `docs/system/motion-art.md`.

## Verificación

Las pruebas `big-picture.spec.ts` cubren la portada centrada sin letra sincronizada, reposo, teclado/arrastre, anuncio, búsqueda, repetición, cambio durante expansión, fullscreen, PWA y movimiento reducido. Las regresiones de `immersive.spec.ts` y `mobile.spec.ts` comprueban los diseños existentes.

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
