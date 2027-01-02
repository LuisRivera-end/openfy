# Temas (Colorful Openfy)

> **Categoría:** General · Temas | **Plataformas:** Web/PWA, Windows, Android e iOS (Amigos) | **Tipo:** Arquitectura y referencia | **Estado:** Vigente · Estilos de Amigos en 1.0.0 pre-release | **Código:** `shared/themes/*.json`, `shared/palette/presets.json`, `shared/utils/palette.ts`, `shared/utils/theme-colors.ts`, `shared/types/theme.ts`, `scripts/generate-themes.mjs`

## Amigos

El panel y los formularios usan el estilo activo en Windows, web/PWA, Android e iOS. En un perfil, los colores vienen de su banner. Clásico usa el degradado del perfil. Glass incorpora cristal tintado con un fondo opaco de reserva cuando el sistema limita la transparencia. Clay usa contornos redondeados y relieve. Minimal usa un fondo liso, bordes finos y controles de radio reducido. Al salir se recuperan los colores del equipo. Ver [Amigos](../system/social.md).

En Social, el fondo que se obtiene del banner determina si conviene texto negro o blanco. Se comparan ambos contrastes mediante luminancia relativa. La web y Windows conservan la base del perfil al calcular el relieve de Clay con `profileClayTint`. El mismo cálculo se ejecuta en la web y en la sesión Node local de Windows. La tinta principal y los iconos siguen el resultado. El texto secundario se ajusta hacia esa tinta y las superficies de los controles se ajustan solo si es necesario. El contrato `friendsPanel.contrast` exige 4,5:1 para texto y 3:1 para el contorno del buscador. En Android e iOS el perfil y el panel usan la misma elección de tinta con la interfaz compartida. El límite de luminancia de 0,08 descrito en la sección de discos y artistas se mantiene en esas páginas.

## Estilo y color (0.9.0, Colorful Lote 4)

Desde la 0.9.0 un tema es un **estilo** más un **color**. Colorful nació de una idea de mile.rodrizz.

| Estilo | Id | Color | Plataformas |
|---|---|---|---|
| **Clásico** (predeterminado) | `classic` | Sin color: zinc y verde | Web/PWA, Windows, Android |
| **Glass** | `glass` | Elegible | Web/PWA, Windows, Android |
| **Clay** | `clay` | Elegible | Web/PWA, Windows, Android |
| **Minimal** | `minimal` | Elegible | Web/PWA, Windows, Android |
| **Material 3** | `material` | Elegible o «Colores del sistema» | Solo Android |

- **Colores:** 12 predefinidos (`shared/palette/presets.json`: Lila, Índigo, Azul, Turquesa, Menta, Verde, Ámbar, Arena, Coral, Rojo, Rosa y Grafito) y **Personalizado** (cualquier `#RRGGBB`). Cada estilo recuerda su color; el predeterminado es Lila.
- **Motor (`shared/utils/palette.ts` ↔ `Openfy.Core/Palette.cs` ↔ `ui/Palette.kt`):** recolorea la paleta Lila hecha a mano de cada estilo (`shared/themes/{glass,clay,minimal}.json`, tokens y bloque `clay`). Cada token conserva su L de OKLCH, gira su tono con la semilla y escala su croma (`min(C1/C0, 1,25)`, tope de 1,5× para tonos de croma bajo y sin superar el croma de Lila en fondos muy oscuros o muy claros). Los acromáticos, `danger` y `statusOffline` no cambian. Después se garantizan los mínimos de contraste (`min(objetivo, contraste del mismo par en Lila)`: 4,5 en texto y 3 en acento, foco y canto clay). Con la semilla Lila devuelve los JSON tal cual. Contrato: `tests/fixtures/palette-contract.json` (±1 por canal); Vitest exige además ΔE OKLab ≥ 5 entre los acentos de los 12 predefinidos en cada estilo y modo.
- **Preferencias (`shared/utils/theme-colors.ts` ↔ `ThemeColors.cs` ↔ `ui/ThemeColors.kt`, contrato `theme-migration-contract.json`):** `themeColors = { glass?: {preset}|{custom}, clay?, minimal?, material? }`. Los ids antiguos `lilac-glass`, `lilac-clay`, `lilac-minimal` y `lilac-material` (Android) migran a su estilo con Lila al leer `localStorage`, `settings.json`, DataStore y las sesiones importadas.
- **Web:** `app/stores/appearance.ts` calcula la paleta y, si el color no es Lila, inyecta `<style id="openfy-palette">` con `:root:root[data-theme][data-mode]` (gana a los bloques Lila generados y pierde ante las reglas descendientes de las capas). Guarda la paleta de ambos modos en `openfy-theme-palette` para que el script de arranque la aplique antes del primer pintado. `paletteCss` serializa igual que `themes.css` (test byte a byte con Lila). La familia de acento oscura de las zonas teñidas son las variables `--tint-*`.
- **Windows:** `Themes.Colors` (de `settings.json`) hace que `Themes.Get`/`Themes.Clay` devuelvan la paleta recoloreada (caché por id, modo y semilla). Cambiar de color reconstruye la ventana como un cambio de tema. En Personalizado, la vista previa es inmediata y la ventana se recolorea tras 700 ms sin cambios o con «Aplicar».
- **Android:** `resolveTheme` construye `OpenfyColors`, los tokens clay y los de estilo (`OpenfyStyleTokens`) con `Palette.derive`. Material genera su `ColorScheme` en tiempo de ejecución con `SchemeTonalSpot` (`com.materialkolor:material-color-utilities`). Los predicados de estilo usan `style`/`dark`, nunca la igualdad de colores.
- **Interfaz:** bajo las tarjetas de estilo hay una fila «Color» con las 12 muestras (con el acento real de ese estilo y modo) y Personalizado. Accesibilidad: grupo de radio, ✓ y anillo como marca no cromática, y objetivos de 44 px (48 dp). El aviso «Ajustamos el tono para que todo se lea bien» solo aparece con colores personalizados.
- **Logotipo:** dentro de la app se tiñe siempre con el color del estilo (`colorLogo(seed)`); en Clásico es verde. No hay selector, y los iconos externos (launcher, accesos directos y manifiesto web) son siempre verdes. Ver [branding.md](branding.md).
- **Novedades 0.9.0:** la presentación animada exclusiva de Colorful que precedía a la lista en la 0.9.0 se retiró en versiones posteriores; el contrato genérico `introFor` / `historyIntroFor` (`release-notes-contract.json`) sigue disponible.

Las secciones siguientes describen el sistema de temas de los lotes 1 a 3; donde dicen `lilac-glass`, `lilac-clay` o `lilac-minimal`, hoy son los estilos `glass`, `clay` y `minimal` con el color Lila.

## Historia (0.7.0–0.8.6)

Desde la 0.7.0, **Ajustes → Personalización** permite elegir el aspecto de Openfy (y desde la 0.7.2, la **Fuente**; el selector de Logotipo de esa versión se retiró en 1.0.0, ver [Marca, logotipo y fuentes personalizadas](branding.md)). Cada tema combina un color con una filosofía visual; el lote lila incluye cristal, Material You, arcilla opaca (`0.7.3`) y minimalismo de líneas finas (`0.7.4`):

| Tema | Filosofía | Modos | Plataformas |
|---|---|---|---|
| **Clásico** (predeterminado) | Minimalista: zinc y verde (`#1ED760` en oscuro, `#117A37` en claro) | Claro, Oscuro, Sistema | Web/PWA, Windows, Android |
| **Lila Glass** | Cristal lila | Claro, Oscuro, Sistema | Web/PWA, Windows, Android |
| **Lila Clay** | Arcilla opaca con relieve táctil (`Clay`) | Claro, Oscuro, Sistema | Web/PWA, Windows, Android |
| **Lila Minimal** | Líneas finas, superficies planas y espacio (`Minimal`) | Claro, Oscuro, Sistema | Web/PWA, Windows, Android |
| **Lila Material 3** | Material You con semilla `#B5A6D6` | Claro, Oscuro, Sistema | Solo Android |

En Android, **Colores del sistema** (Android 12 o posterior) es un interruptor de Lila Material 3 que usa el esquema de tu fondo de pantalla. En Android 10 y 11 el interruptor no aparece.

Para crear otro tema o diseño, sigue la [Guía para nuevos temas y diseños](guia-nuevos-temas.md): incluye la lista de puntos a tocar, el proceso por fases y las lecciones de los lotes lila.

El tema y el modo se guardan **en cada dispositivo**: no se sincronizan ni se guardan en el servidor. Quien no cambia nada sigue viendo Clásico, idéntico al de la 0.6.x.

## Fuente única

- `shared/themes/*.json`: los tokens semánticos de cada tema y modo (`bg`, `surface`, `raised`, `text`, `textMuted`, `accent`, `onAccent`, `focus`, `line`, `glass`, `glassSolid`, `glassBorder`, `frame*`, `sidebarGlass`, `playerGlass`…), las capacidades opcionales `surface` y `style`, la semilla de Material (`seed`) el bloque opcional `clay` por modo (`radius{shell,card,art,control}`, `well`, `boundary`, `dropContact`, `dropAmbient`, `highlight`, `shade`, `pressed` y `pebble{fill,gloss,bounce}`) y, opcionalmente, `displayFont` (`"rubik"` en Lila Clay).
- `npm run themes` (`scripts/generate-themes.mjs`) genera estos archivos, que no se editan a mano:
  - `app/assets/themes.css`: un bloque `:root[data-theme][data-mode]` por modo; cuando el tema define `clay`, emite también `--clay-radius-{shell,card,art,control}`, `--clay-well`, `--clay-boundary`, `--clay-drop-contact`, `--clay-drop-ambient`, `--clay-highlight`, `--clay-shade`, `--clay-pressed`, `--clay-pebble-{fill,gloss,bounce}` y, en ambos modos, la familia oscura `--clay-dark-*` que usan las páginas teñidas en claro (sin alterar los bloques de los demás temas);
  - `android/.../ui/ThemesGenerated.kt`: las paletas `LilacGlass*` y `LilacClay*`, el tipo `@Immutable OpenfyClayTokens` con `LilacClayClayDark`/`LilacClayClayLight`, y los esquemas M3 `LilacMaterial*` calculados con `@material/material-color-utilities` (deduplicando el prefijo cuando varios temas comparten `seed`).

  Con `--check`, el script falla si los generados están desactualizados.
- `Openfy.Core` incrusta los JSON (`Themes.cs`, registros `ThemePalette` y `ClayTokens`, junto con `Themes.Surface`, `Themes.Style`, `Themes.IsLiquid`, `Themes.IsClay` y `Themes.Clay`).
- Los tests de las tres plataformas comprueban paridad y contraste WCAG AA: 4,5:1 en texto y 3:1 en iconos y bordes de componentes (incluido el canto `clay.boundary` frente a `well`, `bg`, `surface` y `raised`, y bordes `glassBorder` sobre superficies opacas).

## Capacidad de superficie (`surface`), `style` y tokens `clay`

Además del color y modo, desde la 0.7.1 cada tema declara su familia de superficie en `ThemeSurface = 'liquid' | 'material' | 'brutalist' | 'clay' | 'minimal'` (`shared/types/theme.ts`), complementada en la 0.7.3 con `style` y el bloque `clay`:

- `shared/themes/classic.json` y `shared/themes/lilac-glass.json` fijan `"surface": "liquid"`.
- `shared/themes/lilac-clay.json` fija `"surface": "clay"`, `"style": "clay"` `"clay"` por modo y `"displayFont": "rubik"`.
- `shared/themes/lilac-minimal.json` (0.7.4) fija `"surface": "minimal"` y `"style": "minimal"`; sus superficies son opacas y `glassShadow` es `none`. Predicados propios: `isMinimalTheme()` en web, `Themes.IsMinimal()` / `Ui.IsMinimal` en Windows y `OpenfyThemeStyle.Minimal` / `OpenfyTheme.isMinimal` en Android (`liquid = false`, `material = false`). Capas: `app/assets/themes/lilac-minimal.css`, `desktop/Openfy.Windows/Views/MinimalVisuals.cs` y `android/.../ui/LilacMinimal.kt`.
- **Web/PWA:** `isLiquidTheme()` en `shared/utils/themes.ts` y `<html data-surface="liquid">` gestionado por `app/stores/appearance.ts` (y restaurado antes de pintar en `nuxt.config.ts`); se retira el atributo cuando `surface !== 'liquid'` (como en `lilac-clay`).
- **Windows:** `Themes.IsLiquid()` en `desktop/Openfy.Core/Themes.cs` (consultado por `MotionUi.IsLiquid` y `Ui.IsLiquid`) devuelve `false` en `lilac-clay`, mientras `Themes.IsClay()` / `Ui.IsClay` habilitan el estilo clay y `Ui.IsGlass` distingue a Lila Glass.
- **Android:** `ResolvedTheme` y `OpenfyTheme` (`android/.../ui/Theme.kt`) exponen `isLiquid` (`LocalOpenfyLiquid`), `style: OpenfyThemeStyle` (`Plain`, `Glass`, `Clay`, `Material` vía `LocalOpenfyStyle`) y `clay: OpenfyClayTokens` (`LocalOpenfyClay`). Para `lilac-clay`, `liquid = false`, `material = false` y `style = OpenfyThemeStyle.Clay`. Asimismo, `applySquircle` en `MotionModifiers.kt` queda acotado a `LocalOpenfyMaterial`.

Esta separación reserva `<html data-surface="liquid">`, la lente y los reflejos especulares Liquid Glass descritos en [Animaciones de interfaz (Motion UI)](motion-ui.md) exclusivamente a los temas `"liquid"`, y los *squircles* a Material 3, de modo que los temas `clay` y `minimal` no hereden cristal líquido ni deformaciones ajenas por accidente. Al mismo tiempo, el indicador deslizante de la barra inferior de Motion UI se adapta a cada superficie en Web/PWA, Windows (`MotionSelectionPill` / entrada escalonada) y Android: cápsula de cristal con lente y destello en `liquid`, hueco de arcilla deslizante (`--lc-well-slim` / `ClayTier.Well`) sin lente ni especular en `clay`, y barra de acento deslizante de `2 px` (`underline`) en `minimal` (conservando sus supresiones estáticas intencionales en tarjetas y corazón y eliminando omisiones artificiales de Motion UI entre plataformas).

## Qué conserva sus colores

Las páginas de álbum y artista teñidas, el reproductor ampliado, Big Picture, las ventanas de reproductor de Windows (mini, widget, pantalla completa) y los fondos ambientales mantienen sus colores oscuros en todos los temas. Solo el marco y los controles del tema que las rodean se adaptan: en Clásico claro y Lila claro esas páginas siguen oscuras; en **Lila Clay** (claro y oscuro), el tinte de la página genera toda la familia de arcilla del cromo que la rodea.

- **Qué toma el tinte:** barra lateral, barra superior, botones, huecos, cápsula, dock, minirreproductor, paneles laterales y márgenes del marco.
- **Cómo se calcula:** una única función pura, `clayTint(tinte)` (`shared/utils/clay-tint.ts` ↔ `Openfy.Core/ClayTint.cs` ↔ `ui/ClayTint.kt`), fijada por `tests/fixtures/clay-tint-contract.json`. Devuelve:
  - `slab`, oscurecido hasta luminancia 0,08 como máximo;
  - `surface`, `raised` y `well`;
  - un `boundary` de al menos 3:1;
  - textos de al menos 4,5:1;
  - un `accent` con el tono del tinte y su tinta `onAccent`;
  - sombras *scrim*.
- **Niveles:** no cambian. El guijarro sigue siendo solo el play.
- **Respaldo:** mientras el tinte se resuelve, en errores y en las ventanas de reproductor se usa la arcilla oscura fija (`--clay-dark-*` / `DarkTokens` / `LilacClayDark`).

En **Lila Minimal** (0.7.4) el marco completo de esas páginas —barra lateral, barra superior, barra del reproductor anclada y, en el teléfono, minirreproductor y barra de pestañas— toma siempre el tinte de la página, liso y opaco, también en modo claro. Usa texto `#F4F4F5`, líneas `#FFFFFF1F`, contornos `#FFFFFF73` y la familia de acento oscura (`Themes.Get("lilac-minimal", "dark")` / `lilacMinimalDarkTheme`). En la web, dentro del shell teñido, `--focus` pasa a `#CDB8FF`.

## Lila Clay · «Arcilla modelada» (v2)

La interfaz es una sola plancha de arcilla: lo que se acciona sobresale, lo que recibe datos o marca la elección actual está hundido y la página es plana. El volumen lleva la jerarquía, no el color ni los contornos.

| Nivel | Dónde | Receta |
|---|---|---|
| Plancha | Fondo, filas de canciones, cabeceras de sección | Sin sombra ni borde |
| Modelado | Barra lateral, barra superior, tarjetas, paneles, diálogos, dock, minirreproductor, botones secundarios | Sombra de contacto + ambiente, luz interior arriba-izquierda y sombra interior abajo-derecha |
| Guijarro | Solo el play/pausa del reproductor | Acento con brillo superior, sombra más honda y luz de rebote de color |
| Hueco | Búsqueda, campos, pistas de deslizadores e interruptores, selectores segmentados y el elemento seleccionado | Relleno `well`, sombra interior y canto de 1,5 px en `boundary` (el límite de 3:1) |

- «Reproducir» de página es una píldora de acento modelada y mate; los secundarios son neutros y los terciarios, texto de acento.
- Seleccionado = hueco + acento + peso 600 + marca no cromática (✓ en chips y segmentos, barra de 3 px en navegación y dock) + semántica. Pulsado = hundido transitorio con escala .97.
- Foco: anillo de 2 px separado 3 px por fuera de la forma; nunca cambia la sombra.
- Radios: marco y barra lateral 28, tarjetas y paneles 22, portadas y campos 14, controles en píldora y guijarro circular.
- Oscuro («arcilla al atardecer»): escalera tonal `bg → surface → raised` con canto superior iluminado; las superficies se distinguen sin sombras.
- Rubik (OFL, incluida en las tres plataformas) solo en títulos, saludos y display, y solo con la fuente predeterminada. En web se precachea para la PWA sin red (unos 90 KB para todos los usuarios), excepción aceptada; con Clásico no se pide en la carga.

## Por plataforma

**Web/PWA**
- `data-theme`, `data-mode` y `data-surface="liquid"` (solo temas `"liquid"`) en `<html>`; Clásico Oscuro no lleva `data-theme` ni `data-mode`.
- Se guarda en las claves de `localStorage` `openfy-theme` y `openfy-theme-mode`.
- El script de arranque de `nuxt.config.ts` lee `shared/themes/*.json` en compilación e inyecta el registro de temas, `liquidThemes` y `themeColors` para restaurar tema, modo, transparencia, `data-surface="liquid"` y `data-motion-ui` antes de pintar. `theme-color`, `color-scheme` y la barra de estado del iPhone siguen al tema.
- Las capas de tema se cargan tras `main.css`: `classic-light.css`, `lilac-glass.css` (cristal con respaldo sólido bajo `.transparency-off` o sin `backdrop-filter`) y `lilac-clay.css`.
- **Lila Clay (`app/assets/themes/lilac-clay.css`):** acotado bajo `:root[data-theme="lilac-clay"]` y 100 % opaco (sin `filter`, `backdrop-filter` ni translucidez). La cabecera define las recetas por nivel y modo (`--lc-molded*`, `--lc-pebble*`, `--lc-well*`, `--lc-rim`, `--lc-pressed`) a partir de los `--clay-*` generados; los componentes solo combinan esas recetas y la escala `--clay-radius-*`. Un único juego de tokens de movimiento (`--lc-press-scale`, `--lc-dur-*`) gobierna el aplastado de .97 y lo anula bajo `.reduce-motion` y `prefers-reduced-motion`. Los títulos usan `var(--clay-font-display)` (`lilac-clay-font.css`). Dentro de `.immersive` solo el play cambia (guijarro).

**Windows**
- El tema se guarda en `settings.json` (`theme`, `themeMode`) y se aplica al momento reconstruyendo la ventana principal dentro del mismo proceso (sin cortar la música, la cola ni Node); el modo «Sistema» sigue los cambios de claro u oscuro de Windows con la app abierta. Si el cambio en caliente falla, Personalización ofrece «Reiniciar ahora» como alternativa.
- Al reconstruir se conservan la página actual (Ajustes vuelve a Personalización), el desplazamiento, los paneles de Cola y Letras, el texto de búsqueda y el historial Atrás/Adelante.
- `ThemeResources` recolorea en su sitio los pinceles de `App.xaml` (restaurando una instantánea inicial al volver a Clásico) y aplica las claves por ventana (`ToggleSwitch*`, `SystemAccentColor` y, en Clay, controles `CheckBox*`, `RadioButton*`, `TextControl*` y `ComboBox*`) en `root.Resources`; `Ui.Themed` protege la atmósfera/acento general mientras `Ui.IsLiquid`, `Ui.IsGlass` y `Ui.IsClay` aíslan cada filosofía.
- En temas de cristal, el logotipo y la atmósfera siguen al acento, la cápsula y el panel lateral llevan `glassBorder` y en claro el panel de cola y letras es sólido.
- **Lila Clay (`desktop/Openfy.Windows/Views/ClayVisuals.cs`):** construye los niveles desde `ClayTokens`: modelado con `DropShadow` de Composition de contacto y ambiente en un `Border` hermano (el `FocusVisual` queda encima, sin recorte) más luz y sombra interiores con degradados recortados; hueco con relleno `Well`, degradados interiores y canto de 1,5 px en `Boundary`; guijarro en el play de la cápsula y de las ventanas de reproductor (también deshabilitado, atenuado al 45 %). `ClayShadowBudget` (`Openfy.Core`, con tests) reparte las sombras, recupera las liberadas y, si se agota, degrada a un canto de contacto; un error de Composition nunca cierra la app. `Appearance` no aplana radios ni rellenos bajo `Ui.IsClay`; la barra lateral flota (margen 12, radio 28) y el contenido reserva espacio para la cápsula. Rubik (`Assets/Fonts/Rubik-wght.ttf` + OFL) se aplica por rol de título con la fuente predeterminada.
- Diferencia conocida: en modos claros (Glass y Clay), una página de álbum o artista tiñe todo el marco, porque en Windows el tinte es el propio marco.

**Android**
- Se guarda en su propio DataStore (`themePreferences`: `theme`, `themeMode`, `themeDynamic`).
- `resolveTheme` decide colores, esquema, modo, `style` (`OpenfyThemeStyle`), `liquid`, `clay` y si es Material. Lo usan tanto `MainActivity` (primer fotograma y barras del sistema) como `OpenfyApp`.
- **Lila Glass (`ui/LilacGlass.kt`):** dock y minirreproductor de cristal, tarjetas con borde y la barra de 3 dp en la fila activa. El desenfoque real es de API 31+; en API 29–30 las superficies son translúcidas sólidas.
- **Lila Clay (`ui/LilacClay.kt` + `OpenfyThemeStyle.Clay`):** `Modifier.clay(tier, shape)` con `Slab`, `Molded`, `Pebble` y `Well` desde `OpenfyClayTokens`: una sola técnica de sombra de dos capas, luz y sombra interiores en `drawWithCache`, canto de 1,5 dp en los huecos y aplastado sobre toda la superficie (desactivado con escala de animación 0). El guijarro solo está en el play de `MiniPlayer` y `FullPlayer`, fuera de `IconButton` para que su brillo no se recorte. Filas de `LazyColumn` sin sombras; seleccionados con hueco, ✓ o barra y `semantics { selected }`; anillo de foco a 3 dp sin recorte; arcilla oscura con sombra *scrim* sobre páginas teñidas. Rubik variable (`res/font/rubik_variable.ttf`, OFL en el `NOTICE` del proveedor) en display y títulos con la fuente predeterminada.
- **Lila Material 3 (`ui/LilacMaterial.kt`):** `NavigationBar`, minirreproductor como tarjeta tonal, y los interruptores, chips y botones estándar de Material 3. Su paleta sale del `ColorScheme` (`materialOpenfyColors`). `isLilacGlass` solo es verdadero para las dos paletas de cristal.

## Accesibilidad

- Todo elemento interactivo tiene un anillo de foco de 2 px con el token `focus` (externo o con compensación interior en Compose donde hay recorte, y por encima de la capa `DropShadow` en Windows).
- Todos los controles y bordes interactivos (campos, interruptores, casillas, deslizadores, tarjetas y chips) cumplen `>= 3:1` sin depender únicamente de sombras.
- La fila activa se marca con algo más que el color: barra de acento (3 px / 3 dp) y peso.
- La pestaña seleccionada lleva píldora y etiqueta.
- Con letra grande y 360 dp (o ancho estrecho en Windows), el selector de modo de Material y Lila Clay pasa a una lista vertical con guiones automáticos en español.

## Verificación

Los registros por fase del Lote 1 están en `docs/superpowers/plans/2026-11-22-colorful-openfy-f3…f5-*.md` (y las capturas en `output/colorful-qa/f6/`). Los del Lote 2 (`0.7.3`, Lila Clay) están en [2026-11-25-lila-clay-design.md](../superpowers/specs/2026-11-25-lila-clay-design.md) y [2026-11-25-colorful-openfy-lote2-lila-clay.md](../superpowers/plans/2026-11-25-colorful-openfy-lote2-lila-clay.md); la iteración 2 («Arcilla modelada»), en [2026-11-26-lila-clay-iteracion-2.md](../superpowers/plans/2026-11-26-lila-clay-iteracion-2.md), con capturas en `output/colorful-qa/batch2-iter2/`.

Pendiente de verificación física:
- revisión en un iPhone físico (barra de estado y cristal), que WebKit emulado no sustituye;
- cambio de fondo de pantalla con la app abierta (Colores del sistema);
- dispositivos Android 10–11 reales.
