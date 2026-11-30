# Colorful Openfy (0.7.3) — Lote 2: Lila Clay (Claymorfismo opaco en claro y oscuro)

> **Categoría:** Spec de diseño · General (Temas 0.7.3) | **Plataformas:** Web/PWA, Windows, Android | **Tipo:** Especificación de diseño | **Estado:** En preparación (F0–F1) | **Referencia:** [Temas](../../general/themes.md), [Guía para nuevos temas](../../general/guia-nuevos-temas.md), [Marca y logotipos](../../general/branding.md)

## Contexto y alcance

El Lote 1 ([Colorful Openfy 0.7.0](2026-11-21-colorful-openfy-design.md)) validó el sistema multiplataforma `tema × modo` con **Clásico** y **Lila Glass** (más **Lila Material 3** en Android). En **0.7.1** se añadieron los modos claro/oscuro/sistema para Clásico y la capacidad de superficie `surface` (`ThemeSurface` en `shared/types/theme.ts`), y en **0.7.2** se incorporaron Motion UI completo y el catálogo unificado de marca y fuentes (`shared/branding/logos.json`, `shared/fonts/catalog.json`).

**El Lote 2 incorpora `Lila Clay` (`lilac-clay`) en la versión `0.7.3`**, sobre Web/PWA (incluido iPhone), Windows (WinUI 3) y Android (Compose), manteniendo **Clásico** y **Lila Glass** sin cambios visuales y conservando la política de preferencias locales por dispositivo.

### Qué entra y qué queda fuera

- **Entra en `0.7.3`:**
  - Tema `lilac-clay` («Lila Clay», filosofía `Clay`) en modos **Claro**, **Oscuro** y **Sistema** en Web/PWA, Windows y Android.
  - Superficie declarada `"surface": "clay"` en `shared/themes/lilac-clay.json`, aislada automáticamente de los efectos Liquid Glass (gota arrastrable en móvil y reflejos especulares).
  - Capa visual de claymorfismo táctil opaco por plataforma (`app/assets/themes/lilac-clay.css`, predicado/ayudas en Windows y `LilacClay.kt` en Android).
  - Asociación de `lilac-clay` a la variante de logotipo oficial `"lilac"` existente en `shared/branding/logos.json` (sin crear activos de marca nuevos).
  - Subida de versión a `0.7.3` y entrada correspondiente en `shared/release-notes.json`.
- **No entra en `0.7.3`:**
  - Nuevos temas de Android Material 3 (no hay `Lila Clay Material 3`; Android ya cuenta con `Lila Material 3`).
  - Otros colores o filosofías (gris minimalista, amarillo, azul brutalista).
  - Cambios en los contratos de tintado de álbum/artista (`albumTint`, `artistTheme`), reproductor ampliado, Big Picture o ventanas secundarias del reproductor de Windows.
  - Sincronización de temas entre dispositivos.

---

## Dirección visual de Lila Clay

Lila Clay interpreta la gama lila con **claymorfismo táctil opaco**: superficies acolchadas, redondeadas y mate con volumen construido mediante sombra exterior suave y realce interior superior izquierdo (en claro) o borde superior iluminado y escalón de superficie elevado (en oscuro).

### Principios materiales

1. **Opacidad estricta (sin cristal ni desenfoque):**
   - Ninguna superficie de Lila Clay usa `backdrop-filter`, `AcrylicBrush` ni `RenderEffect` de desenfoque.
   - Los paneles de navegación, barra lateral, barra superior, cápsula/minirreproductor, tarjetas, chips, diálogos y paneles laterales de cola/letras son **sólidos y opacos**, manteniendo legibilidad constante sin depender del contenido subyacente.
   - El ajuste «Efectos de transparencia» sigue existiendo en Ajustes sin romper el tema (al ser opaco de origen, las superficies conservan exactamente su relleno y borde en `default`, `on` y `off`).
2. **Geometría acolchada y jerarquía de relieve:**
   - Contenedores, tarjetas y paneles con radios generosos (`20–24 px` en tarjetas/paneles; cápsulas tipo píldora en chips, botones y minirreproductor/barra inferior).
   - **Modo claro:** base lavanda suave (`#EFEAF7`), tarjetas elevadas (`#F7F3FC`) con sombra exterior lila suave (`drop` ~20 % del acento) y realce interior superior-izquierdo claro (`highlight` ~70 % `#FFFFFF`), rellenos clay en chips/píldoras (`#C9BCE8`) y borde definido donde el contraste lo requiera.
   - **Modo oscuro:** base ciruela profunda (`#1A1526`), tarjetas y superficies escalonadas (`#241E33` / `#2E2740`) con sombra exterior profunda (`#000000` ~45 %) y bisel superior iluminado sutil (`#FFFFFF14`), evitando bordes blancos duros.
   - **Estado pulsado (*pressed*):** hundimiento táctil clay (sombra interior / compresión sutil de escala sin perder el contorno).
   - **Excepción intencional en filas de canciones:** las filas de lista (`TrackList`, `SongRow`, `ListView`) **no** se inflan como bloques clay individuales; permanecen planas y limpias con barra lateral de acento de `3 px` (`3 dp`) y tinte sutil en la pista activa.
3. **Aislamiento de superficie (`surface: "clay"`):**
   - `shared/themes/lilac-clay.json` fija `"surface": "clay"`.
   - En **Web/PWA**, `isLiquidTheme('lilac-clay')` es `false`: no se escribe `data-surface="liquid"`, por lo que no se activan ni `useLiquidDroplet` ni `v-specular`. La pestaña activa usa una píldora clay opaca deslizante.
   - En **Windows**, `Themes.IsLiquid("lilac-clay")` es `false`: `MotionSpecular` permanece desactivado y la navegación/pestañas usan el selector sólido/clay.
   - En **Android**, `resolveTheme` fija `liquid = false` (`OpenfyTheme.isLiquid == false`): se desactiva la gota Liquid Glass en `OpenfyBottomBar`, mientras que `MotionModifiers.kt` debe evitar aplicar el morph *squircle* exclusivo de Material 3 cuando no sea tema Material (`OpenfyTheme.material`).
4. **Páginas teñidas (álbum y artista), reproductor ampliado y Big Picture:**
   - Conservan sus colores propios en todos los modos (oscuros y tintados por la portada o artista).
   - El marco circundante en Lila Clay claro sigue la regla de Lote 1: barra lateral/marco con contraste seguro; dentro de la zona teñida, el texto principal se mantiene fijo claro (`#F4F4F5`) y los botones/controles de acento usan la familia oscura del tema con sombra tipo *scrim* oscuro en lugar de sombras claras.
5. **Accesibilidad (WCAG AA obligatoria):**
   - Contraste mínimo `4,5:1` en todo texto (`text`, `textMuted`, `textSecondary`, `textSubtle`, `textFaint` sobre `bg`/`surface`/`raised`/`glassSolid`, `onAccent` sobre `accent`, `onChipSelected` sobre `chipSelected`, `onText` sobre `text`) y `3:1` en bordes de controles, iconos esenciales, switches, sliders y anillos de foco.
   - En modo claro, los bordes e indicadores de inputs, interruptores, deslizadores y chips no pueden depender únicamente de la sombra clay: deben garantizar límite visible ≥ `3:1`.
   - Anillo de foco visible de `2 px` en `focus` con `2 px` de separación exterior (nunca sustituido por sombra), con ajuste interior (`-2 dp` o similar) en Compose cuando un padre recorta con `clip()`.

---

## Arquitectura e integración en 0.7.2

1. **Contrato de tokens (`shared/themes/lilac-clay.json`):**
   - Mantiene los **47 tokens semánticos** de `THEME_TOKENS` (`shared/types/theme.ts`) en `tokens.dark` y `tokens.light`, validados en F1 y verificados por `tests/unit/themes.test.ts` (y por `Themes.FromJson` en `Openfy.Core` y `ThemesGenerated.kt`).
   - Declara `"id": "lilac-clay"`, `"name": "Lila Clay"`, `"philosophy": "Clay"`, `"modes": ["dark", "light"]`, `"surface": "clay"`. Puede incluir metadatos opcionales de relieve `"clay"` para consumo en mockups o generadores sin romper `THEME_TOKENS`.
   - **Nota de orden en Windows:** `Themes.Ids` ordena los recursos incrustados alfabéticamente (`classic`, `lilac-clay`, `lilac-glass`), mientras que `shared/utils/themes.ts` define el orden explícito de presentación. Se documentará y verificará en pruebas unitarias.
2. **Logotipo oficial (`shared/branding/logos.json`):**
   - Se añade `"lilac-clay"` a `themeIds` de la entrada `"id": "lilac"` (`["lilac-glass", "lilac-material", "lilac-clay"]`), manteniendo el selector de Logotipo y los iconos generados (`npm run icons --check`) intactos sin duplicar variantes.
3. **Locales e i18n:**
   - Se añaden las claves `settings.personalization.themes.lilac-clay.{name,philosophy}` en `shared/locales/es-MX.json` y `en-US.json` (y sincronizadas a `android/app/src/main/assets/locales/` con `scripts/generate-locales.mjs`).
4. **Predicados por filosofía (sin reutilizar `Ui.Themed` ni `isLilacGlass`):**
   - **Web:** hoja dedicada `app/assets/themes/lilac-clay.css` cargada tras `main.css` y limitada estrictamente a `:root[data-theme="lilac-clay"]`, además de actualizar `nuxt.config.ts` (lista de temas aceptados, `theme-color` pre-pintado y `data-surface="liquid"` solo para `"liquid"`) y `app/spa-loading-template.html`.
   - **Windows:** separar en `Views/Ui.cs` el concepto genérico de «no es Clásico» del concepto «es cristal líquido» (`Themes.IsLiquid` / `Ui.IsGlass` / `Ui.IsClay`) para que `MainWindow.Shell.cs`, `MainWindow.Frame.cs`, `MainWindow.Player.cs`, `ThemePicker.cs` y `MainWindow.VisualCheck.cs` apliquen superficies clay opacas y biseladas en `lilac-clay` sin tocar Clásico ni Lila Glass.
   - **Android:** nuevo archivo `android/.../ui/LilacClay.kt` con predicado propio `isLilacClay(colors)` y modificadores `openfyClay(...)` / `clayAtmosphere(...)`; actualizar `Theme.kt` (`ThemeLilacClay`, `normalizeTheme`, `resolveTheme` con `liquid = false`, `LocalOpenfyClay`) y `MotionModifiers.kt` (acotar `applySquircle` a `LocalOpenfyMaterial` en lugar de `!LocalOpenfyLiquid`).

---

## Puertas de aprobación y verificación

- **Puerta 1 (fin de F1):** revisión por el dueño del proyecto de tokens validados (WCAG AA), mockups HTML claro/oscuro en escritorio (`1440×900`) y teléfono (`390×844` + `360 dp` fuente `1.5x`), y crítica de diseño/accesibilidad antes de editar código de producto.
- **Puerta 2 (fin de F6):** QA visual completo en Web/PWA, Windows x64 Release y Android (emulador `Pixel_7_Pro` / API 37), comparación píxel a píxel de **Clásico** contra las líneas base `0.7.2` en las tres plataformas, subida a versión `0.7.3` + `shared/release-notes.json` y actualización de `docs/general/themes.md` y `docs/general/guia-nuevos-temas.md`.

---

## Iteración 2: «Arcilla modelada»

> **Estado:** Aprobada por el dueño el 2026-11-26 · **Versión:** se queda en `0.7.3` (sin entrada nueva de Novedades) · **Plan:** [2026-11-26-lila-clay-iteracion-2.md](../plans/2026-11-26-lila-clay-iteracion-2.md)

Las capturas F4 muestran que la primera versión se reduce a contornos finos sobre un lavado lila. No tiene volumen ni jerarquía, y en oscuro no se distingue de Lila Glass. La iteración 2 redefine el lenguaje visual del tema. Clásico, Lila Glass y Lila Material 3 no cambian, y las zonas de color fijo tampoco.

- **Metáfora:** una plancha de arcilla.
  - Lo accionable va en relieve (nivel **modelado**).
  - Lo que recibe entrada o marca la selección va hundido (nivel **hueco**).
  - El fondo y las filas son planos (nivel **plancha**).
  - El play del reproductor y la acción principal de cada vista son el **guijarro**: el único relleno saturado, con brillo y rebote de acento.
- **Estados:**
  - seleccionado = hueco persistente + acento + peso 600 (no la pastilla casi negra o casi blanca);
  - pulsado = hundimiento transitorio (sin compresión con movimiento reducido);
  - foco = anillo de 2 px separado 3 px por fuera.
- **Límites 3:1:** se dibujan como canto interior de 1,5 px o como salto de relleno, nunca como sombra.
- **Oscuro «arcilla al atardecer»:** la separación viene de la escalera tonal `#211A30 → #2D2442 → #3A2F55`, del canto superior iluminado y de la sombra de contacto.
- **Tokens nuevos en el bloque `clay`:** `radius{shell,card,art,control}` (28/22/14/pastilla), `well`, `shade`, `boundary`, `dropContact`, `dropAmbient` y `pebble`. Windows y Android los leen en lugar de constantes fijas.
- **Tipografía:**
  - Rubik Variable (OFL) solo en display, título y saludo bajo Lila Clay, y solo con el preset de fuente `openfy`. Fredoka queda como alternativa en la Aprobación 1.
  - Se registra en `shared/fonts/catalog.json` y se empaqueta en las tres plataformas con su licencia.
- **Correcciones incluidas:**
  - Windows:
    - `Appearance.cs` deja de aplanar radios y rellenos bajo Clay;
    - el sidebar pasa a flotante;
    - la cápsula ya no tapa contenido;
    - el presupuesto de sombras degrada en lugar de desaparecer.
  - Android:
    - chips recortados;
    - elipsis inicial;
    - contraste del aleatorio del artista;
    - corte del scroll de Ajustes;
    - secundarios rellenos de acento;
    - código clay duplicado.

Las tablas de color y el reparto por fases están en el plan.
