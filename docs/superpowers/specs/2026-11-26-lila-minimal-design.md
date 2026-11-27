# Colorful Openfy (0.7.4) — Lote 3: Lila Minimal (minimalismo de líneas finas en claro y oscuro)

> **Categoría:** Spec de diseño · General (Temas 0.7.4) | **Plataformas:** Web/PWA, Windows, Android | **Tipo:** Especificación de diseño | **Estado:** Aprobada (pendiente F0–F1) | **Referencia:** [Temas](../../general/themes.md), [Guía para nuevos temas](../../general/guia-nuevos-temas.md), [Marca y logotipos](../../general/branding.md), [Plan](../plans/2026-11-26-colorful-openfy-lote3-lila-minimal.md)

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
| Línea decorativa (`line`, `frameEdge`) | `#E7E4EE` | `#2B2934` |
| `glassShadow` | `none` | `none` |

La F1 completa los 47 `THEME_TOKENS` por modo, partiendo de estas anclas, y los valida por script antes de la Puerta 1.

## Principios

1. **Un solo plano opaco.**
   - Sin cristal, desenfoque, sombras ni degradados.
   - Barra lateral, barra superior, cápsula del reproductor, dock, minirreproductor, hojas y paneles de cola/letras se separan del contenido con una línea de 1 px, no con elevación.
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
7. **Páginas teñidas.** En modo claro se usa la familia de acento oscura y texto fijo `#F4F4F5` sobre los tintes, como en Glass y Clay.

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
