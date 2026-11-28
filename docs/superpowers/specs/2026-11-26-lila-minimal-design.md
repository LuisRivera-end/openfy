# Colorful Openfy (0.7.4) — Lote 3: Lila Minimal (minimalismo de líneas finas en claro y oscuro)

> **Categoría:** Spec de diseño · General (Temas 0.7.4) | **Plataformas:** Web/PWA, Windows, Android | **Tipo:** Especificación de diseño | **Estado:** Implementada en 0.7.4 (Puerta 2 aprobada el 2026-11-28) | **Referencia:** [Temas](../../general/themes.md), [Guía para nuevos temas](../../general/guia-nuevos-temas.md), [Marca y logotipos](../../general/branding.md), [Plan](../plans/2026-11-26-colorful-openfy-lote3-lila-minimal.md)

## Contexto y alcance

Tras Lila Glass (0.7.0) y Lila Clay (0.7.3), el dueño eligió **minimalismo** para el tercer lote. Clásico ya se presenta como «Minimalista», pero desde 0.7.1 es cristal líquido (`surface: "liquid"`) con rellenos suaves. Lila Minimal tiene que leerse como otra filosofía, no como Clásico pintado de lila.

- **Entra en 0.7.4:**
  - Tema `lilac-minimal` («Lila Minimal», filosofía `Minimal`) en modos Claro, Oscuro y Sistema, en Web/PWA, Windows y Android.
  - `"surface": "minimal"` y predicados propios en cada plataforma.
  - Línea de la tarjeta de Personalización: «Líneas finas, superficies planas y espacio» (en-US «Hairlines, flat surfaces and space»).
  - Logotipo oficial `lilac` reutilizado (`"lilac-minimal"` en sus `themeIds`).
  - Retirada de la tarjeta «Próximamente» (con 4 temas se llena la fila).
  - Versión 0.7.4 y su entrada de Novedades.
- **No entra:**
  - Variante exclusiva de Android.
  - Cambio de fuente: la tipografía sigue siendo el ajuste por dispositivo de 0.7.2.
  - Cambios en el texto o el aspecto de Clásico, Lila Glass, Lila Clay o Lila Material 3.
  - Cambios en las zonas de color fijo: páginas teñidas, reproductor ampliado, Big Picture, ventanas de reproductor de Windows y fondos ambientales.

## Paleta ancla (WCAG AA validado)

| Token | Claro | Oscuro |
|---|---|---|
| `bg` | `#FBFAFD` | `#121117` |
| `surface` | `#FFFFFF` | `#17161D` |
| `text` | `#1D1A24` (16,5:1) | `#EEECF3` (16,0:1) |
| `textMuted` | `#5D5868` (6,6:1) | `#A9A4B5` (7,8:1) |
| `accent` / `onAccent` | `#5B45A0` / `#FFFFFF` (7,2:1 · 7,5:1) | `#C3B2EE` / `#1B1430` (9,8:1 · 9,2:1) |
| Borde de control (`glassBorder`) | `#8C8698` (3,4:1) | `#6E697A` (3,6:1) |
| Línea decorativa (`line`, `frameEdge`) | `#DEDAE6` | `#353240` |
| `glassShadow` | `none` | `none` |

La F1 completa los 47 `THEME_TOKENS` por modo, partiendo de estas anclas, y los valida por script antes de la Puerta 1.

## Principios

1. **Un solo plano opaco.**
   - Sin cristal, desenfoque, sombras ni degradados.
   - Barra lateral, barra superior, barra del reproductor anclada, dock, minirreproductor, hojas y paneles de cola/letras se separan del contenido con una línea de 1 px, no con elevación.
   - «Efectos de transparencia» no cambia nada.
2. **Líneas, no rellenos.**
   - Las tarjetas de contenido no tienen fondo ni borde: solo portada y texto.
   - Chips y botones secundarios llevan un contorno de 1 px, con un límite ≥3:1.
   - Lo seleccionado se marca con contorno en tinta y peso 600.
   - Las líneas decorativas pueden quedar por debajo de 3:1, pero nunca pueden ser el único límite de un control.
3. **Acento solo para estado:**
   - fila activa (barra de 2 px, texto en acento, peso 600 e icono);
   - pestaña seleccionada (subrayado de 2 px);
   - progreso y volumen;
   - foco;
   - botón Reproducir principal.
4. **Tipografía contenida y espacio.**
   - Radios de 4 px en controles y de 8 px en portadas y paneles, sin píldoras.
   - Solo dos pesos: 400 y 600.
   - Escala de espaciado de 4 px, con más aire en cabeceras y secciones.
5. **Movimiento quieto.**
   - Sin gota Liquid Glass ni reflejos especulares (no es `liquid`).
   - Las transiciones son fundidos de opacidad de 120–160 ms.
   - Al pulsar cambia el fondo a `raised`, sin escala.
6. **Foco sin sombra.** Anillo sólido de 2 px con 2 px de separación. En Compose se dibuja hacia dentro cuando el padre recorta.
7. **Páginas teñidas.** En modo claro se usa la familia de acento oscura y texto fijo `#F4F4F5` sobre los tintes, como en Glass y Clay. Los contornos de control dentro de los tintes usan la constante fija `#FFFFFF73` (3,27–4,51:1 en los fondos peor caso), igual en las tres plataformas.
8. **Composición anclada: nada flota** (decisión del dueño, 2026-11-27, Puerta 1).
   - En escritorio, el reproductor es una barra de ancho completo anclada abajo. Va sobre `surface`, con una línea superior y el raíl de progreso de 2 px en su borde superior (`glassBorder` con relleno de acento). No tiene radio ni margen.
   - Barra lateral, contenido y panel de cola/letras son columnas de altura completa, separadas por líneas verticales. El panel empuja el contenido, no lo cubre.
   - En el teléfono, el minirreproductor va anclado justo encima de la barra de pestañas, a ancho completo, con el raíl de progreso arriba. La barra de pestañas tiene una línea superior. La pestaña seleccionada lleva una barra de 2 px en acento y peso 600.
   - El rasgo expresivo es la tipografía y el aire: título de página de 28–32 px, sección de 20 px y márgenes de 32–48 px en escritorio.
   - Hojas y menús que cubren contenido llevan un contorno `glassBorder`, con velo `scrim` opaco o sin velo.

9. **Marco teñido en álbum y artista** (regla del dueño, 2026-11-27: los colores **siempre** cambian en la barra lateral y en las barras inferiores al entrar en esas páginas, para la inmersión).
   - En las páginas de álbum y de artista, también en modo claro, el marco completo toma el tinte de la página con el mecanismo que ya existe: `--chrome-background/surface/muted/edge` en web (`app.vue`, `page-chrome.css`), `UpdateFrameTint` en Windows (`MainWindow.Frame.cs`) y `targetChrome` en Android (`OpenfyApp.kt`). El marco completo es la barra lateral, la barra superior, la barra del reproductor anclada y, en el teléfono, el minirreproductor y la barra de pestañas.
   - Versión Minimal, plana:
     - barra lateral y barra superior en `chrome-background` liso, sin mezclas con `raised` ni degradados;
     - barra del reproductor, minirreproductor y barra de pestañas en `chrome-surface` liso;
     - líneas de región en `#FFFFFF1F`;
     - contornos de control en `#FFFFFF73`;
     - texto `#F4F4F5` y secundario `chrome-muted`;
     - estado con la familia de acento oscura (barra de 2 px, riel de progreso y botón Reproducir).
   - Elemento de navegación seleccionado: barra de 2 px en acento oscuro, texto blanco y peso 600, sin relleno.
   - La transición de color dura 240 ms, como hoy en las tres plataformas.
   - Para la implementación:
     - Contorno pulsado: sobre la superficie pulsada (+14 % de blanco), el contorno `#FFFFFF73` queda en el límite de 3:1, así que en `:active` pasa a `#F4F4F5`.
     - Artista en web: Minimal desactiva el sangrado de la cabecera bajo el marco (`.artist-sidebar-bleed` y el `--artist-cover-offset` negativo de `artist-chrome.css`), porque su marco es opaco.
     - Texto secundario teñido: `chrome-muted` sale de la fórmula actual de `album-tint.ts`. Sobre tintes rojos queda rosado (`#F0AABD` sobre `#4F0917`, 6,68:1). Se acepta tal cual, para que coincida con los demás temas; limitar su croma sería un cambio aparte.

## Requisitos derivados de la crítica de F1

- **Foco:** en filas, celdas de rejilla y elementos de navegación se dibuja hacia dentro (`outline-offset: -2px` / `-2 dp`), para que `ListView`/`LazyColumn` no lo recorten. En botones y chips sueltos, hacia fuera.
- **Selección:** en Lila Minimal, `chipSelected` se usa como color de **borde**, no de relleno. Hace falta una prueba visual del chip seleccionado en las tres plataformas.
- **Elevación nativa:**
  - Compose: `tonalElevation = 0.dp` y `shadowElevation = 0.dp` en la rama Minimal (`Surface`, `NavigationBar`, `ModalBottomSheet`, `Card`).
  - WinUI: sin `ThemeShadow`, `Translation` ni fondo de ventana Mica/Acrylic, y con plantillas propias para interruptor (4 px), deslizador y selector.
- **Líneas de 1 px físico:** en WinUI, `UseLayoutRounding` y `1/RasterizationScale`; en Compose, `Dp.Hairline` o `1.px.toDp()`, nunca `0.5.dp`. Se verifica al 150 % en la Puerta 2.
- **Personalización:**
  - Rejilla de 2×2 cuando cada tarjeta tiene ≥160 dp y la escala de fuente es ≤1,3; si no, una columna. El selector de Modo pasa a lista vertical con la misma regla.
  - La miniatura de Minimal son filas separadas por líneas con una barra de tinta, sin rectángulos.
- **Transparencia:** en F6 se alterna el ajuste real y se comparan píxel a píxel capturas completas, con el reproductor y la cola abiertos. La diferencia esperada es cero.
- **Minirreproductor:** Reproducir/Pausar no es un conmutador (sin `aria-pressed`, cambia la etiqueta). Favorita usa icono relleno y `aria-pressed`, sin contorno en tinta.

## Integración

- **Común:**
  - `shared/themes/lilac-minimal.json`;
  - `ThemeId` y `THEMES`;
  - `isMinimalTheme()`;
  - `npm run themes`;
  - claves en `shared/locales/*.json` y `scripts/generate-locales.mjs`;
  - `shared/branding/logos.json`.
- **Web:**
  - `app/assets/themes/lilac-minimal.css`, con todo bajo `:root[data-theme="lilac-minimal"]`;
  - entrada en el array `css` de `nuxt.config.ts` (el arranque ya deriva la lista de temas de cristal de los JSON);
  - `app/spa-loading-template.html`;
  - `app/components/ThemePicker.vue`, sin «Próximamente».
- **Windows:**
  - `Themes.IsMinimal()` y `Ui.IsMinimal`;
  - ramas sólidas con líneas finas en `MainWindow.Frame/Shell/Player.cs`, `ThemeResources.cs` y `Ui.cs`;
  - `ThemePicker.cs`;
  - `MainWindow.VisualCheck.cs`.
- **Android:**
  - en `Theme.kt`: `ThemeLilacMinimal`, `OpenfyThemeStyle.Minimal`, `liquid = false` y `OpenfyTheme.isMinimal`;
  - `LilacMinimal.kt`, con los modificadores de línea fina y foco;
  - `ThemePicker.kt` en una cuadrícula de 2×2;
  - `Branding.kt` (`FallbackLogos`).

## Puertas de aprobación

- **Puerta 1 (fin de F1):** el dueño revisa:
  - los tokens validados;
  - los mockups en claro y oscuro (1440×900, 390×844 y 360 px con fuente 1,5×), comparados lado a lado con Clásico;
  - la crítica de diseño y accesibilidad.
- **Puerta 2 (fin de F6):** el dueño revisa:
  - el artifact con capturas reales de las tres plataformas;
  - la comparación píxel a píxel de Clásico, Lila Glass, Lila Clay y Lila Material 3 contra las líneas base 0.7.3;
  - la versión 0.7.4 con su entrada de Novedades y la documentación.
