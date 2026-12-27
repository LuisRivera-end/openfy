# Vídeos de GitHub y análisis de Astra

> **Graba:** Sonnet medio | **Analiza:** GPT 6.3 Astra alto, en una sesión que no escribió código | **Recibe:** Orquestador, y Opus alto si hay fugas, tirones o cierres

## Recorridos

Cada uno dura de 1 a 4 minutos y corre en Mac. La columna iPhone indica los que se graban también en el simulador.

| ID | Recorrido | iPhone |
|---|---|---|
| V01 | Primer arranque, biblioteca vacía, vincular con un toque, con QR y con código, y primera copia | Sí |
| V02 | Inicio, buscar con recientes y sugerencias, filtros y reproducir | Sí |
| V03 | Biblioteca de 5000: desplazar rápido, filtrar, ordenar, seleccionar varias; Más reproducidas | No |
| V04 | Álbum, artista, discografía y playlist: reordenar, arrastrar, menú y volver | Sí |
| V05 | Mini, ampliado, letras por palabra, cola, volumen y progreso | Sí |
| V06 | Crossfade y AutoMix con «Cruce» en sus tres disposiciones | Sí |
| V07 | Vídeo: activar, pantalla completa, subtítulos, cola y solo audio | Sí |
| V08 | Big Picture clásico: letra, reposo, A continuación y salir | Sí |
| V09 | Escenas: las 9 y sus 22 variantes, 2D y 3D; editor con Escenas, Color y Estilo. En partes | Solo las 9 |
| V10 | Recap completo, retroceder, exportar y salir | Sí |
| V11 | Todos los Ajustes; cuatro temas en claro y oscuro; idioma | Sí |
| V12 | Contacto con vista previa; una alerta de cada tipo con su acción | Sí |
| V13 | Redimensionar en cada página, mínimo, máximo y pantalla completa | No |
| V14 | Barra de menús, atajos, minirreproductor, icono y arrastrar archivos | No |
| V15 | Continuar iPhone → Mac y Mac → iPhone, control remoto y cola. **Los dos en un solo vídeo** | Sí |
| V16 | Cortes de red en cada pantalla, reconexión y traspaso fallido | Sí |

V05, V08 y V11 se graban en los cuatro temas. El resto, en Clásico oscuro y Glass claro.

## Grabación

- XCUITest conduce la app. La vía de captura es la elegida en A4. 1440 × 900 en Mac, H.264 y 30 fps como mínimo.
- Datos de `ScreenshotFixtures`. Nunca la biblioteca del dueño.
- Una etiqueta en la esquina muestra `V05 · paso 07 · 00:42`. Solo existe con `-openfyTour`.
- `pasos.json` acompaña a cada vídeo: paso, acción, resultado esperado, segundo de inicio y filas de la matriz.
- Un paso que falla deja marca y continúa si es posible.
- Para V15, `video.mjs` pone los dos vídeos lado a lado con el mismo reloj.

**Vídeo válido:** se abre, dura lo que dice `pasos.json` con 1 s de margen, no está en negro y tiene todas las marcas. Uno inválido se repite; no se envía a Astra.

Los originales quedan como artefacto de GitHub durante 14 días y en `output/macos-1.0/videos/<commit>/`.

## Encargo para Astra

Se envía con las reglas comunes, los vídeos, `pasos.json`, los mockups de B4 y las capturas de iOS.

> Eres quien revisa los vídeos de Openfy para macOS y iPhone. No escribiste este código y no vas a corregirlo.
>
> Mira **cada vídeo completo**, de principio a fin, y vuelve a mirar a velocidad lenta las transiciones, los desplazamientos y los cambios de tamaño. Extrae fotogramas cuando necesites confirmar algo. No des por bueno un vídeo por su primer y último fotograma.
>
> Busca:
> - **Movimiento:** saltos, parpadeos, fotogramas repetidos, animaciones cortadas o que terminan en otro sitio, desplazamiento a tirones.
> - **Congelaciones:** interfaz quieta mientras el reloj de la etiqueta avanza. Indica cuánto dura.
> - **Composición:** elementos fuera de lugar, cortados, superpuestos, descentrados, huecos, texto que no cabe y contraste bajo.
> - **Estado:** botón que dice lo contrario de lo que ocurre, canción o portada equivocada, progreso que retrocede, letra desfasada respecto a la posición, cola que no coincide.
> - **Comparación:** diferencias con el mockup y con la misma pantalla de iOS que no sean propias de escritorio.
> - **Textos:** faltas, inglés en la versión en español, claves sin traducir.
> - **Ausencias:** pasos cuyo resultado esperado no se ve.
>
> Escribe solo lo que se ve. Si propones una causa, ponla en su campo como suposición. El vídeo no tiene sonido: no opines sobre el audio. Una limitación de la máquina virtual es posible en Escenas 3D; dilo como duda y no la descartes.

## Plantilla de `informe-video.md`

```markdown
# Informe de vídeo · <commit> · <fecha>

Vídeos vistos completos: <n> de <n>. No vistos: <lista y motivo>.
Altos: <n> · Medios: <n> · Bajos: <n>

## Hallazgos

### H01 · Alta · V05 · 01:12.4–01:13.1 · paso 07
- **Se ve:**
- **Se esperaba:** (mockup, captura de iOS o paso)
- **Fotogramas:** fotogramas/H01-a.png, H01-b.png
- **Repetir:** tema, tamaño y acciones
- **Matriz:** F0xx
- **Aparece también en:**
- **Causa supuesta:** o «sin datos»

## Recorridos correctos
| Vídeo | Qué se comprobó |

## Dudas
Lo que no se puede decidir mirando.
```

Gravedad según [bloque-d.md](bloque-d.md#d4-clasificar--orquestador).

## Después

1. El Orquestador comprueba **cada hallazgo alto o medio** en su fotograma antes de asignarlo.
2. Fugas, tirones y cierres van a Opus alto con el informe de estabilidad del mismo minuto.
3. Tras corregir, se graba de nuevo el recorrido entero y Astra confirma cada hallazgo por su número.
4. La versión candidata se graba y se revisa completa una última vez.
