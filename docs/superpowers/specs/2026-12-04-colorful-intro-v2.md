# Intro Colorful v2: coreografía enriquecida

Fecha: 2026-12-04. Sustituye la coreografía de la intro 0.9.0 (copia directa de `output/colorful-intro-demo.html`), que el dueño considera demasiado sencilla. Las tres plataformas (web `app/components/ColorfulIntro.vue`, Windows `Views/MainWindow.ColorfulIntro.cs`, Android `ui/ColorfulIntro.kt`) siguen **esta misma tabla de tiempos**. La web con GSAP es la referencia visual.

## Restricciones de portabilidad

- Solo se animan **transformaciones** (traslación, escala, rotación 2D y `rotateY`/`rotateX` con perspectiva), **opacidad** y **posiciones de gradiente**. No se usan `filter: blur()` animado, `clip-path` animado ni propiedades de layout: Windows lo ejecuta todo en un único reloj (`CompositionTarget.Rendering`) sobre `RenderTransform`/`Opacity`, y Compose sobre `graphicsLayer`.
- Las manchas de fondo pueden llevar un desenfoque **estático** (ya existe).
- Las partículas son elementos pequeños (círculos de 4 a 10 px) con transform y opacidad. Hay como máximo 24 a la vez.
- Los colores salen de `PALETTE_PRESETS` (`spectrum`) y de los tokens de cada estilo, como ahora. No se escriben hex nuevos.
- Se conservan sin cambios: el rol `dialog` con el nombre accesible «Novedades: Colorful», el botón «Saltar», Escape/Enter, la trampa de foco, el botón «Explorar», el crédito, el fotograma final con movimiento reducido (`setFinalFrame`) y el evento `done`.

## Tabla de tiempos (segundos desde 0; duración total ≈ 13 s)

| # | Inicio | Fin | Fase | Qué ocurre |
|---|---|---|---|---|
| 1 | 0.00 | 0.90 | Ignición | Aparece un punto de luz blanco en el centro (escala 0→1, `power4.out`). Desde él salen **12 partículas**, una por color de `spectrum`, en anillo radial (radio 0→22 vmin, `expo.out`, stagger 0.03, ordenadas por tono). |
| 2 | 0.60 | 1.70 | Órbita y fusión | Las partículas giran 120° alrededor del centro y convergen al centro (radio→0, escala→0.4, `power3.in`). Al llegar (1.50), el logo entra: escala 0→1.15→1 y rotación −120°→0 (`back.out(2.2)`). |
| 3 | 1.50 | 2.30 | Onda de choque | Dos anillos (borde de 2 px, color `spectrum[9]` y `spectrum[3]`) escalan de 0.3 a 3.2 y se desvanecen (opacidad 0.9→0, `expo.out`; el segundo 0.12 s después). El logo hace un pulso de brillo: un halo radial detrás pasa de opacidad 0 a 0.8 y vuelve a 0. |
| 4 | 1.40 | 13.0 | Ambiente | Las 4 manchas se reparten (como ahora) y luego **derivan en bucle** durante toda la intro: ±6 vw/vh y rotación ±8° con `sine.inOut`, periodo de 5 a 7 s distinto por mancha, yoyo. Se detienen en el fotograma final. |
| 5 | 2.40 | 3.10 | El logo se aparta | Escala 0.4, sube −28 vh (`power2.inOut`), como ahora. |
| 6 | 2.70 | 3.90 | Título 3D | Las letras entran desde posiciones dispersas: y ±120 px, x ±60 px, `rotateX` −100°, `rotateY` ±40° y escala 0.6, con stagger **desde el centro** (`stagger: { each: 0.05, from: 'center' }`) y `back.out(1.6)`. El kicker entra a 3.40 (opacidad y y). |
| 7 | 4.00 | 4.70 | Destello | Una banda de brillo diagonal (gradiente blanco transparente→0.85→transparente, a −20°) recorre el título de izquierda a derecha, sobre la capa base de las letras. |
| 8 | 4.60 | 5.60 | Ola de color | Las letras se pintan de una en una (stagger 0.06 desde la izquierda), igual que el fundido base→pintura actual. A la vez, cada letra hace una **ola**: y 0→−18 px→0 con escala 1→1.12→1 (`sine.inOut`, 0.45 s). Cuando se pinta cada letra, saltan 2 partículas de su color hacia arriba (y −40 px, x ±20 px, opacidad 1→0, 0.6 s). |
| 9 | 6.00 | 7.10 | Cortina diagonal | La cortina pasa de 4 a **8 franjas** (colores de `spectrum` repartidos por el círculo de tono), sesgadas −12° y algo más anchas que la pantalla para que no queden huecos. Entran `scaleY` 0→1 desde abajo con stagger desde el centro (0.05, `power3.in`). A 6.55 se ocultan logo, kicker y título, y las franjas salen `scaleY` 1→0 hacia arriba con el mismo stagger (`power3.out`). |
| 10 | 6.90 | 8.60 | Reparto de estilos | Las tarjetas de estilo entran como una mano de cartas: desde y +60 vh, `rotateY` 180°→0 (se voltean, con perspectiva de 900 px, ocultando la cara trasera), rotación de abanico (i−centro)×6°, stagger 0.12, `back.out(1.3)`. A 7.90 la tarjeta destacada sube −24 px y escala 1.12, con su borde de acento a opacidad 1 y un halo de acento detrás (0→0.6). Las demás bajan a escala 0.94 y opacidad 0.7. |
| 11 | 8.70 | 9.20 | Barrido de salida | Las tarjetas salen hacia arriba (y −80 px, opacidad 0, stagger 0.05, `power2.in`). |
| 12 | 9.20 | 10.6 | Novedades | Cada tarjeta entra con un desplazamiento x −40→0 y opacidad, y además: su icono hace pop (escala 0→1.2→1, `back.out(3)`, 0.15 s después) y una línea de acento de 2 px en el borde izquierdo crece `scaleY` 0→1. Stagger 0.18. |
| 13 | 10.5 | 11.2 | Llamada a la acción | «Explorar» entra (y 20→0, escala 0.9→1, `back.out(2)`). Al llegar, una **ráfaga de 16 partículas** de `spectrum` sale radial desde el botón (distancia 60 a 120 px, opacidad 1→0, 0.8 s, `expo.out`). Después, un brillo cruza el botón cada 2.5 s (bucle, banda diagonal) mientras la intro siga abierta. |
| 14 | 11.0 | 11.5 | Crédito | El crédito entra como ahora. Aquí termina la línea de tiempo principal y el escenario final se vuelve interactivo. Solo siguen los bucles de ambiente (fase 4) y del brillo del botón (fase 13). |

## Reglas

- **Saltar** lleva al fotograma final (como ahora); los bucles de ambiente se detienen.
- **Movimiento reducido** (sistema o preferencia de Openfy): fotograma final directo, sin partículas, sin bucles y sin destellos.
- **Rendimiento:** usar `will-change`/`force3D` solo durante la animación. Las partículas se crean una vez y se reciclan, y los bucles se matan en `finish()` y al desmontar.
- La paleta mostrada sigue el color activo del usuario (tarjeta destacada = estilo activo), como ahora.

## Revisión de 30 s (2026-12-04, pedido del dueño)

La intro dura ahora 30 s. Cada elemento tiene una animación corta y usa un fundido de color como transición. Cada estilo muestra un color distinto cada segundo. Los tiempos son los mismos en web (`ColorfulIntro.vue`), Windows (`MainWindow.ColorfulIntro.cs`) y Android (`ColorfulIntro.kt`).

| Inicio (s) | Fase |
|---|---|
| 0.0–5.6 | Fases 1–8 sin cambios: chispa, logo, título y ola de color. |
| 6.0, 7.0, 8.0 | Cada letra pintada pasa, con un fundido de 0.4 s, al color de la letra vecina. |
| 8.6 | Cortina de 8 franjas; el título desaparece a las 9.15. |
| 9.5 | Las tarjetas de estilo entran en abanico. |
| 10.5–22.5 | Foco: cada estilo pasa al frente por turno (12 s ÷ número de estilos) y muestra un preset nuevo cada segundo, con un fundido de 0.4 s y un pulso de escala. En total aparecen los 12 presets. La tarjeta muestra el nombre del color. |
| 22.5, 23.5 | Coro: todas las tarjetas cambian de color a la vez, cada una a un preset distinto. |
| 24.5–24.6 | Las tarjetas vuelven al color del usuario y el estilo activo se eleva con su anillo y su halo. |
| 25.4 | Las tarjetas salen hacia arriba. |
| 25.9 | Entran las novedades. Sus colores cambian a las 26.9 y a las 27.9, y a las 28.9 vuelven a su color propio. |
| 27.2 / 27.75 | Entra «Explorar Colorful» y estallan las partículas. El brillo en bucle empieza a las 28.3. |
| 28.8 | Crédito. El escenario final se vuelve interactivo a las 29.5 y la línea de tiempo termina a las 30.0. |
