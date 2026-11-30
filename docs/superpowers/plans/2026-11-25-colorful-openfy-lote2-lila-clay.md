# Colorful Openfy 0.7.3 · Plan de implementación del Lote 2 (Lila Clay)

> **Categoría:** Plan de implementación · General (Temas 0.7.3) | **Plataformas:** Web/PWA, Windows, Android | **Tipo:** Plan de ejecución por fases | **Estado:** F0–F4 completadas (QA final F6 pendiente) | **Spec relacionada:** [2026-11-25-lila-clay-design.md](../specs/2026-11-25-lila-clay-design.md)

**Objetivo:** Incorporar el segundo lote visual de Colorful Openfy —**Lila Clay** (`lilac-clay`), claymorfismo táctil opaco en modos claro y oscuro— en Web/PWA, Windows (WinUI 3) y Android (Compose) bajo la versión **0.7.3**, manteniendo **Clásico** y **Lila Glass** intactos y aprovechando las capacidades construidas en `0.7.1` (`surface: "clay"`) y `0.7.2` (`shared/branding/logos.json`, `shared/fonts/catalog.json` y Motion UI).

**Referencias base vigentes:**
- Arquitectura general de temas: [docs/general/themes.md](../../general/themes.md)
- Guía de implementación y lecciones de Lote 1: [docs/general/guia-nuevos-temas.md](../../general/guia-nuevos-temas.md)
- Catálogo de logotipos y fuentes (`0.7.2`): [docs/general/branding.md](../../general/branding.md)
- Motion UI y aislamiento por `surface`: [docs/general/motion-ui.md](../../general/motion-ui.md)

---

## Restricciones globales y base 0.7.2

1. **Sin cambios visuales en temas existentes:** Clásico (claro/oscuro) y Lila Glass (claro/oscuro) deben coincidir con las líneas base capturadas sobre `0.7.2` (fuera del nuevo card en Ajustes → Personalización y las diferencias de ruido documentadas).
2. **Aislamiento estricto por filosofía (`surface: "clay"`):**
   - `shared/types/theme.ts` ya define `ThemeSurface = 'liquid' | 'material' | 'brutalist' | 'clay' | 'minimal'`.
   - `lilac-clay` declara `"surface": "clay"`, por lo que `isLiquidTheme()`, `Themes.IsLiquid()` y `OpenfyTheme.isLiquid` devuelven `false` de fábrica.
   - Nunca reutilizar predicados genéricos de «no es Clásico» (`Ui.Themed`, `Ui.CustomPalette` o `isLilacGlass`) para efectos de cristal ni squircles de Material 3: separar predicados explícitos de cristal líquido frente a clay (`Ui.IsGlass` / `Ui.IsClay` en Windows; `isLilacClay` / `LocalOpenfyMaterial` en Android).
3. **Opacidad total de Lila Clay:** cero `backdrop-filter`, cero `AcrylicBrush`/`GlassBrush` en paneles/barra/reproductor (excepto el backdrop de página de artista si aplica el flujo fijo de artista) y cero desenfoque de portada en minirreproductor Android. El volumen proviene de relleno opaco, sombra exterior (`drop`) y realce/bisel (`highlight`), más estado pulsado hundido.
4. **Páginas teñidas y zonas de color fijo:** las páginas de álbum/artista teñidas, reproductor ampliado, Big Picture y ventanas de reproductor de Windows mantienen su esquema oscuro/teñido; solo el marco y controles del tema se adaptan (en modo claro usando la familia de acento oscuro y texto `#F4F4F5` sobre tintes).
5. **Logotipo oficial reutilizado (0.7.2):** `shared/branding/logos.json` ya define la variante `"lilac"`. Bastará agregar `"lilac-clay"` a `themeIds` de `"lilac"` sin crear archivos SVG/PNG/ICO nuevos ni otro `<activity-alias>`.
6. **Datos reales protegidos:** todas las capturas y pruebas usan directorios aislados (`OPENFY_DATA_DIR`, `--data-dir`, `--state-dir`) sin tocar `%LOCALAPPDATA%\Openfy\data`.
7. **Reglas de enjambre y git:** un único escritor por archivo en cada fase; los subagentes/trabajadores no hacen commits ni modifican el índice de git; tras ediciones de Gemini se revisa mojibake (`Ã|Â|â€`).

---

## Desglose por fases

### F0 · Preparación, líneas base 0.7.2 y auditoría de código
- **Entregables:**
  - Spec [2026-11-25-lila-clay-design.md](../specs/2026-11-25-lila-clay-design.md), este plan actualizado y registro en [docs/superpowers/README.md](../README.md).
  - Directorio de trabajo `output/colorful-qa/batch2/{mockups,critique,baselines,captures}` (fuera de git).
  - Auditoría de solo lectura de todos los archivos afectados en Web, Windows y Android sobre `HEAD` (`0.7.2`).
  - Compilación Web (`.output`) y Windows `x64 Release` sobre `0.7.2`.
  - Capturas base en `0.7.2` de **Clásico** (claro/oscuro) y **Lila Glass** (claro/oscuro) en Web (`output/colorful-qa/batch2/baselines/web/`) y Windows (`output/colorful-qa/batch2/baselines/windows/` + `toolkit/captures/b2-base-win-*`), verificando `capture-errors.json` limpio (`[]`) y `visual-check.json` con `passed: true`.

### F1 · Exploración visual, tokens validados y mockups → **Puerta de aprobación 1**
- **Paso 1 (`@token-analyst`):**
  - Construir `output/colorful-qa/batch2/lilac-clay.draft.json` con los 47 tokens de `THEME_TOKENS` (`dark` y `light`), `"surface": "clay"`, `"seed": "#B5A6D6"` y bloque de apoyo `"clay"`.
  - Validar por script (Node privado de `.openfy-runtime.json`) todos los pares WCAG AA de `tests/unit/themes.test.ts` más comprobaciones específicas de clay: rellenos clay (`#C9BCE8` / `#3A3150`) frente a texto, límites `3:1` de inputs/switches/sliders sin sombra, contraste en páginas teñidas y anillo de foco `3:1`.
  - Documentar tabla de ratios y ajustes mínimos en `output/colorful-qa/batch2/contrast-report.md`.
- **Pasos 2–3 (`@mockup-designer`):**
  - Construir mockups HTML interactivos (claro y oscuro; escritorio `1440×900`, teléfono `390×844` y variante `360 px` con fuente `1.5×`) cubriendo Inicio, Biblioteca, página de álbum teñida, página de artista, reproductor flotante y mini, panel cola/letras y Ajustes → Personalización (mostrando Clásico, Lila Glass, Lila Clay y 1 tarjeta «Próximamente» en Web/escritorio), incluyendo estados `hover`, `focus`, `pressed` y `disabled`.
  - Renderizar capturas con Playwright en `output/colorful-qa/batch2/mockups/` y redactar crítica (`design-critique` + `accessibility-review`) en `output/colorful-qa/batch2/critique/critique.md`.
- **Puerta 1:** el coordinador presenta tokens validados, capturas de mockups y hallazgos de crítica al dueño del proyecto. Ningún código del repositorio se edita hasta aprobar F1.

### F2 · Contrato compartido, tokens y Personalización
- **Contrato y generadores:**
  - Crear `shared/themes/lilac-clay.json` con los valores aprobados en F1 (47 tokens por modo + `"surface": "clay"`).
  - Actualizar `shared/types/theme.ts` (`ThemeId = 'classic' | 'lilac-glass' | 'lilac-clay'`) y `shared/utils/themes.ts` (registrar `lilacClay` en `THEMES`).
  - Actualizar `shared/branding/logos.json` añadiendo `"lilac-clay"` a `themeIds` de `"lilac"`.
  - Ejecutar `npm run themes` para regenerar `app/assets/themes.css` y `android/.../ui/ThemesGenerated.kt`, y verificar `npm run icons -- --check`.
  - Añadir claves `settings.personalization.themes.lilac-clay.{name,philosophy}` en `shared/locales/es-MX.json` y `shared/locales/en-US.json` (y sincronizar `android/app/src/main/assets/locales/` con `node scripts/generate-locales.mjs`).
- **Web (Personalización y arranque sin destello):**
  - `nuxt.config.ts`: ampliar el script pre-pintado en `<head>` para aceptar `'lilac-clay'` (preferiblemente inyectando el mapa `{ id, surface, modes, bg }` desde `shared/themes/*.json` para evitar listas duplicadas), fijar `data-surface="liquid"` **únicamente** cuando `surface === 'liquid'` (dejarlo ausente en `lilac-clay`), resolver `theme-color`, y añadir `'~/assets/themes/lilac-clay.css'` al arreglo `css` después de `main.css`.
  - `app/spa-loading-template.html`: añadir reglas de carga sin destello para `html[data-theme="lilac-clay"]` (oscuro y claro).
  - `app/components/ThemePicker.vue`: reducir `placeholders` a 1 (`[0]`, o `Math.max(0, 4 - THEMES.length)`) y asegurar que la vista previa de tarjeta para `surface === 'clay'` represente bloques opacos clay en lugar de cristal.
  - Pruebas Web: ampliar `tests/unit/themes.test.ts` (`isThemeId('lilac-clay')`, `isLiquidTheme('lilac-clay') === false`, `themeColor`) y `tests/e2e/personalization.spec.ts` (cambiar `soon` a `1`, añadir cobertura de cambio a Lila Clay claro/oscuro, ausencia de `data-surface`, recarga sin destello e importación de sesión, manteniendo la aserción de panel translúcido exclusiva para temas `"liquid"`).
- **Windows (Personalización y separación de predicados):**
  - `desktop/Openfy.Core/Themes.cs`: verificar carga automática de `Openfy.Themes.lilac-clay.json` (`Themes.Ids` pasa a `["classic", "lilac-clay", "lilac-glass"]`); exponer `Surface(string? id)` e `IsClay(string? id)` junto a `IsLiquid(string? id)`.
  - `desktop/Openfy.Windows/Views/Ui.cs`: conservar `Ui.Themed` (no es Clásico) pero introducir `Ui.IsLiquid` (`Themes.IsLiquid(ThemeStartup.Theme)`) / `Ui.IsClay` (`Themes.IsClay(ThemeStartup.Theme)`) para evitar que las ramas de cristal de `MainWindow.Frame.cs`, `MainWindow.Shell.cs` y `MainWindow.Player.cs` apliquen translucidez por error a Clay.
  - `desktop/Openfy.Windows/Views/ThemePicker.cs`: ajustar `ComingSoonCard()` de 2 a 1 en `items` (manteniendo fila de 4 en escritorio), adaptar `ThemeCard` para miniaturas clay cuando `Themes.IsClay(id)` y corregir `Name`/`Philosophy` para respetar `I18n` si procede (manteniendo paridad con `LocaleTests.cs`).
  - Pruebas Windows: actualizar `desktop/Openfy.Tests/ThemesTests.cs` (`Themes.Ids`, `Themes.Get("lilac-clay", ...)`, `IsLiquid("lilac-clay") == false`, `IsClay("lilac-clay") == true`) y `desktop/Openfy.Windows/App.AppearanceTest.cs` (`ThemeSwitchSmokeAsync` con ciclos para `lilac-clay`).
- **Android (Personalización y aislamiento):**
  - `android/.../ui/Theme.kt`: añadir `ThemeLilacClay = "lilac-clay"`, incluirlo en `normalizeTheme`, añadir rama en `resolveTheme` (`colors = if (dark) LilacClayDark else LilacClayLight`, `material = false`, `liquid = false`, `clay = true`) y exponer `LocalOpenfyClay` / `OpenfyTheme.isClay` (manteniendo `LocalOpenfyLiquid` en `false` en ambos `OpenfyTheme` sobreloads cuando aplique).
  - `android/.../ui/MotionModifiers.kt`: corregir línea `223` para que `applySquircle` dependa de `LocalOpenfyMaterial` en vez de `!currentValueOf(LocalOpenfyLiquid)` (evitando deformar botones primarios en Clay).
  - `android/.../ui/Branding.kt`: añadir `"lilac-clay"` a `FallbackLogos` (`"lilac"`) para mantener coherencia en pruebas unitarias sin `Context`.
  - `android/.../ui/ThemePicker.kt`: incorporar `ThemeLilacClay` en `themeOptions` (evaluando diseño en cuadrícula `2×2` para los 4 temas o fila adicional si se conserva placeholder, documentado según aprobación de F1), actualizar miniaturas para mostrar estilo clay sin brillo líquido y habilitar `Hyphens.Auto` en tarjetas si el texto lo necesita en `360 dp`.
  - Pruebas Android: actualizar `ThemesTest.kt` (`normalizeTheme("lilac-clay")`, `LilacClayDark/Light`, `liquid == false`, `isLilacGlass` falso para Clay, `BrandingTest.kt`) y `DesignQaTest.kt` (`captureSettings()` habilitado también para `ThemeLilacClay`).

### F3 · Capa visual Lila Clay por plataforma
- **Web (`app/assets/themes/lilac-clay.css`):**
  - Implementar estilo clay opaco estrictamente bajo `:root[data-theme="lilac-clay"][data-mode="light"|"dark"]`:
    - Fondo, barra lateral, barra superior, cápsula del reproductor flotante, dock móvil y minirreproductor, tarjetas de Inicio/Biblioteca/Búsqueda, paneles laterales de Cola/Letras, diálogos, chips, switches, sliders, línea de tiempo y formularios.
    - Sin `backdrop-filter`; sombras suaves y realce interior (`box-shadow` combinado); estado `:active` hundido; anillo `:focus-visible` exterior `2 px` con `offset: 2 px`; filas de canciones planas con barra activa de `3 px`; variante oscura de acento y sombra tipo *scrim* en `.album-page`/`.artist-page`/`.artist-chrome`.
    - En móviles, píldora de navegación activa clay opaca (sin gota `nav-droplet`, al faltar `data-surface="liquid"`).
- **Windows (`Views/MainWindow.Frame.cs`, `MainWindow.Shell.cs`, `MainWindow.Player.cs`, `Views/ThemeResources.cs`, `Views/MainWindow.VisualCheck.cs`):**
  - Reemplazar usos de `AcrylicBrush`/`GlassBrush` por pinceles sólidos clay cuando `Ui.IsClay` (conservando `GlassBrush`/`AcrylicBrush` en páginas de artista si aplica o usando base opaca clay en el marco neutro).
  - Ajustar `MainWindow.VisualCheck.cs` (`VerifyLightModeAppearanceAsync`) para verificar `SolidColorBrush` (no `GlassBrush`) en la cola cuando `Ui.IsClay`, incluso con `Transparency == "on"`.
  - Aplicar radios clay (`20–24 px` en tarjetas/paneles donde aplique en WinUI, bordes/biseles sutiles según paleta, estado presionado y foco visible).
- **Android (`android/.../ui/LilacClay.kt` + sitios de UI):**
  - Crear `LilacClay.kt` con tokens derivados mínimos (o generados), `isLilacClay(colors)`, `Modifier.openfyClay(...)` (sombra suave + fondo opaco + borde sutil superior/contorno `3:1` en controles, sin `RenderEffect` ni transparencia) y `clayAtmosphere`.
  - Integrar ramas explícitas `isLilacClay(colors)` junto a `isLilacGlass(colors)` y `OpenfyTheme.material` en `Components.kt`, `DetailScreen.kt`, `HomeCards.kt`, `MiniPlayer.kt`, `OpenfyApp.kt`, `SearchScreen.kt`, `SettingsScreen.kt`, `Sheets.kt`, `SpotifyImportScreen.kt`, `WallpaperSettings.kt` y `BrandingPicker.kt`.
  - Verificar que `SongRow` en Clay mantenga fila plana con barra lateral de `3 dp` y foco interior/exterior visible sin recortarse.

### F4 · Revisión en frío y pruebas de paridad
- Revisión independiente del diff de cada plataforma (Web, Windows, Android) comprobando:
  - Cero fugas de estilo hacia **Clásico** y **Lila Glass**.
  - Cero `backdrop-filter` / `GlassBrush` / `lilacArtworkBlur` en **Lila Clay**.
  - Contraste AA, foco con teclado, `360 dp` con fuente grande y encaje con páginas teñidas.
  - Cero mojibake (`Ã|Â|â€`).

### F5 · Versión 0.7.3, Novedades y Documentación
- Subir `"version"` en `package.json` de `0.7.2` → `0.7.3`.
- Añadir entrada `"0.7.3"` en `shared/release-notes.json` describiendo **Lila Clay** en español (cumpliendo `tests/unit/release-notes.test.ts` y `tests/e2e/release-notes.spec.ts`).
- Actualizar [docs/general/themes.md](../../general/themes.md) (tabla de temas con Lila Clay y fila `surface: "clay"`), [docs/general/guia-nuevos-temas.md](../../general/guia-nuevos-temas.md) (actualizar ruta `ThemePicker.vue` y lecciones de Lote 2) y [docs/superpowers/README.md](../README.md) (marcar estado completado).

### F6 · QA visual final, diffs contra 0.7.2 → **Puerta de aprobación 2**
- Ejecutar suite completa de pruebas:
  - `node scripts/generate-themes.mjs --check`, `node scripts/create-icons.mjs --check`, `npm test`, `npm run typecheck`, `npm run build` y `npm run test:e2e`.
  - `dotnet test desktop/Openfy.Tests -c Release` y compilación `x64 Release` + `--smoke-test` + `--visual-check`.
  - `./gradlew :app:testDebugUnitTest :app:assembleDebug :app:assembleDebugAndroidTest` y `DesignQaTest` en emulador (`Pixel_7_Pro`, API 37), **devolviendo el emulador a Clásico al finalizar**.
- Capturar `classic` y `lilac-glass` sobre `0.7.3` y comparar píxel a píxel (`output/colorful-qa/toolkit/review/diff.mjs`) contra las líneas base `0.7.2` en `output/colorful-qa/batch2/baselines/`.
- Capturar `lilac-clay` (claro/oscuro) en Web, Windows y Android bajo `output/colorful-qa/batch2/captures/`, ejecutar QA visual y contraste, corregir hallazgos y presentar artifact final al dueño del proyecto.


---

## Notas de ejecución (F0–F4)

- **F0 · Preparación y líneas base `0.7.2`:**
  - Spec [2026-11-25-lila-clay-design.md](../specs/2026-11-25-lila-clay-design.md), plan e índice en [docs/superpowers/README.md](../README.md) junto con `output/colorful-qa/batch2/{mockups,critique,baselines,captures}`.
  - Auditoría de `0.7.2` (detectando `app/components/ThemePicker.vue`, `App.AppearanceTest.cs`, orden alfabético en `Themes.cs`, `nuxt.config.ts` acoplado a `lilac-glass`, `MainWindow.VisualCheck.cs` y `applySquircle` en `MotionModifiers.kt`).
  - Líneas base `0.7.2` capturadas en Web (`b2-base-web-*`, 20 PNGs por variante con `capture-errors.json: []` tras configurar `openfy-locale` y `openfy-release-seen` en `capture-web-theme.mjs`), Windows x64 Release (`b2-base-win-*`, 32 PNGs por variante, `passed: true`) y Android (`b2-base-*` en `Medium_Phone_API_37.0`, 10–11 PNGs por variante; en `0.7.2`, `DesignQaTest.kt` fallaba en `17-settings-mode.png` al desplazar `"Claro"` fuera de pantalla tras añadir los selectores de marca/fuente).
- **F1 · Tokens validados y mockups → Puerta 1:**
  - `output/colorful-qa/batch2/lilac-clay.draft.json` y `output/colorful-qa/batch2/contrast-report.md`: 472/472 comprobaciones WCAG AA aprobadas tras ajustar `light.textMuted` (`#544A69`), `light.glassBorder` (`#2A214099`), `light.accentSoft` (`#775CBD`), `dark.glassBorder` (`#FFFFFF6E`) y `dark.accentPressed` (`#B9ABE0`).
  - 35 mockups HTML + capturas PNG (`dark-desktop`, `light-desktop`, `dark-phone`, `light-phone`, `phone-360-large`) y crítica en `output/colorful-qa/batch2/critique/critique.md` (corrigiendo `opacity: 1` en «Próximamente», `--text-faint` en letras pasadas, jerarquía de `Repetir` frente a Play y escalado `rem` / objetivos de `46 px`).
- **F2 · Contrato, generadores y registro por plataforma (`2a92fab`, `1f0fc0f`, `4adae2a`, `8967bdb`):**
  - Contrato compartido: `shared/themes/lilac-clay.json`, `shared/types/theme.ts` (`ClayTokens`, `style`), `shared/utils/themes.ts`, `scripts/generate-themes.mjs` (`--clay-*` en `app/assets/themes.css`, `OpenfyClayTokens` / `LilacClay*` y deduplicación de `LilacMaterial*` en `ThemesGenerated.kt`), `shared/branding/logos.json`, `shared/locales/{es-MX,en-US}.json` + `android/app/src/main/assets/locales/` y `desktop/Openfy.Core/Themes.cs` (`ClayTokens`, `Surface`, `Style`, `IsClay`, `Clay`).
  - Registro: mapa dinámico desde `shared/themes/*.json` en `nuxt.config.ts`, `app/spa-loading-template.html`, `app/components/ThemePicker.vue` (`placeholders = [0]`), `Ui.IsLiquid` / `Ui.IsGlass` / `Ui.IsClay` y `ThemePicker.cs` (con `ComingSoonCard()` en `Opacity = 1` y semántica no disponible tras la revisión F2) en Windows, y `Theme.kt` (`OpenfyThemeStyle`, `LocalOpenfyStyle`, `LocalOpenfyClay`), `MotionModifiers.kt` (`applySquircle` acotado a `LocalOpenfyMaterial`), `Branding.kt` y `ThemePicker.kt` (`2×2`) en Android.
  - Verificación de paridad con `diff.mjs` sin regresiones en Clásico ni Lila Glass / Material 3.
- **F3 · Capa visual Lila Clay por plataforma (`bc9ac94`, `d271bd3`, `eb2bd87`):**
  - **Web:** `app/assets/themes/lilac-clay.css` (2617 líneas bajo `:root[data-theme="lilac-clay"]`) y cobertura ampliada en `tests/e2e/personalization.spec.ts`.
  - **Windows:** `desktop/Openfy.Windows/Views/ClayVisuals.cs` (`AttachSiblingShadow` detrás del elemento, límite `MaxTotalShadows = 64` / `ReservedChromeSlots = 12`, realce interior y estado pulsado) y vistas/pruebas (`ThemeResources.cs`, `MainWindow.*.cs`, `ThemePicker.cs`, `Appearance.cs`, `MainWindow.VisualCheck.cs` con `VerifyClayAppearance`).
  - **Android:** `android/app/src/main/java/app/openfy/android/ui/LilacClay.kt` (`Modifier.clay`, `clayPressFeedback`, `activeTrackAccentBar`, `TopBarClayAction`, `ClayIconPillButton`, `ClayPrimaryButton`, `ClaySecondaryButton`, `ClaySwitchRow`, `clayTextFieldColors`, `lilacClayDarkTheme`) y aplicación acotada a `OpenfyThemeStyle.Clay` en las pantallas de UI + `ThemesTest.kt`.
  - Verificación de capturas y `diff.mjs` en Web, Windows y Android (`emulator-5556`).
- **F4 · Revisión en frío, correcciones, versión `0.7.3` y documentación:**
  - Corrección de 2 bloqueantes, 6 hallazgos mayores y 6 menores tras la revisión en frío de F3 (`.switch` bajo movimiento reducido, `.immersive` opaco en escritorio, foco en `.library-shortcuts`, checkboxes y `filter`/`box-shadow` residuales en Web; `CheckBoxCheckGlyphForegroundChecked*` / `RadioButtonCheckGlyphFill*` con `OnAccent`, `MaxColumns = 1` estrecho, `StyleTintedPlayDisc`, barra activa de `3 px`, `ComingSoonCard` plana y desactivación de `PlayerDetailsBlur` en Windows; `clayFaintTextColor`, `SystemBarAppearance` acorde a `isDark`, `ModeSelector` flexible en `360 dp`/`1.5x` y objetivos de `48 dp` + `.openfyFocusRing` en Android).
  - Subida de versión en `package.json` (`0.7.2` → `0.7.3`), entrada `"0.7.3"` en `shared/release-notes.json` y actualización de [docs/general/themes.md](../../general/themes.md) y [docs/general/guia-nuevos-temas.md](../../general/guia-nuevos-temas.md); se confirmó además que `output/colorful-qa/toolkit/review/capture-web-theme.mjs` ya lee dinámicamente `package.json` para `openfy-release-seen`.
