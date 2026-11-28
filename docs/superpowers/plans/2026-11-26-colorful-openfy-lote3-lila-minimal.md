# Colorful Openfy 0.7.4 · Plan de implementación del Lote 3 (Lila Minimal)

> **Categoría:** Plan de implementación · General (Temas 0.7.4) | **Plataformas:** Web/PWA, Windows, Android | **Tipo:** Plan de ejecución por fases | **Estado:** Completado (Puerta 2 aprobada el 2026-11-28) | **Spec relacionada:** [2026-11-26-lila-minimal-design.md](../specs/2026-11-26-lila-minimal-design.md)
## Contexto

Colorful Openfy ya tiene Clásico (claro/oscuro, `surface: liquid`), Lila Glass (`liquid`), Lila Material 3 (solo Android) y, en curso en otra sesión, Lila Clay 0.7.3 (`clay`). El dueño eligió **minimalismo** para el lote 3. Problema a evitar: la tarjeta de Clásico ya dice «Minimalista» y Clásico es cristal líquido con rellenos suaves; Lila Minimal tiene que leerse como otra filosofía, no como Clásico en lila.

**Decisiones del dueño (2026-11-26):**
- Color y nombre: **Lila Minimal**, id `lilac-minimal`, `"surface": "minimal"`, `"philosophy": "Minimal"`.
- Filosofía (las cuatro): planas y opacas sin sombras; líneas finas en lugar de rellenos; acento solo para estado; tipografía contenida y más espacio.
- Línea de la tarjeta: «Líneas finas, superficies planas y espacio» / en-US «Hairlines, flat surfaces and space». El texto de Clásico no cambia.
- Versión **0.7.4**, después de Lila Clay 0.7.3, con su entrada de Novedades.
- Fuente: **ninguna**; la fuente sigue siendo el ajuste por dispositivo de 0.7.2.

**Decisiones del Orquestador (corregibles):**
- Logotipo: se reutiliza la variante oficial `lilac` (añadir `"lilac-minimal"` a sus `themeIds`); sin SVG/PNG/ICO ni `<activity-alias>` nuevos.
- Android: sin variante exclusiva (ya existe Lila Material 3).
- «Próximamente»: con 4 temas la fila de 4 se llena; la tarjeta desaparece en las tres plataformas (`personalization.spec.ts` cuenta 0). Si el dueño prefiere conservarla, se ve en la Puerta 1.
- Modos: Claro, Oscuro y Sistema, como los demás.

## Restricciones globales

1. **Worktree propio, separado de Lila Clay.** Todo el lote 3 se trabaja en el worktree `E:\openfy-lila-minimal`, rama `feat/lila-minimal`, cortada de `dev` (decisión del dueño, 2026-11-26). El checkout `E:\openfy` y sus cambios sin confirmar de Clay no se tocan, ni se confirman ni se descartan.
   - F0 (spec/plan) y F1 (tokens y mockups en `output/colorful-qa/batch3/` del checkout principal, fuera de git) pueden hacerse ya.
   - **Antes de F2:** cuando Lila Clay 0.7.3 esté terminado y confirmado en `dev` (comprobar `git log dev` y la sesión [colorful-batch-2](#local_95aae236-609e-4b83-8540-3ab0f84cdf2d)), fusionar `dev` en `feat/lila-minimal` para partir de Clay completo; las líneas base 0.7.3 se capturan desde ese punto. Así los archivos compartidos con Clay (`ThemePicker.*`, `Ui.cs`, `Theme.kt`, `nuxt.config.ts`…) no chocan.
   - El worktree necesita sus propios `node_modules` (junction a `E:\openfy\node_modules` o `npm ci`), `.env` aislado, `.openfy-runtime.json` copiado y `android/local.properties` copiado; puertos distintos de los de la otra sesión.
   - Los commits van a `feat/lila-minimal`. Al terminar F6 y con la Puerta 2 aprobada, se fusiona en `dev` (solo con el OK del dueño). Nunca push ni `main`.
2. **Temas existentes idénticos:** Clásico (claro/oscuro), Lila Glass (claro/oscuro), Lila Clay (claro/oscuro) y Lila Material 3 coinciden píxel a píxel con las líneas base 0.7.3, salvo la tarjeta nueva en Personalización (y la «Próximamente» retirada) y el ruido documentado.
3. **Aislamiento por `surface: "minimal"`:** predicados propios en cada plataforma (`isMinimalTheme()` Web, `Themes.IsMinimal()`/`Ui.IsMinimal` Windows, `OpenfyThemeStyle.Minimal`/`OpenfyTheme.isMinimal` Android). Nunca `Ui.Themed`, «no es Clásico», `isLilacGlass`, `isLilacClay` ni igualdad con `ClassicColors`.
   - Android: hoy `resolveTheme` tiene `liquid = style != OpenfyThemeStyle.Clay` (`Theme.kt:306`) y detecta el estilo por igualdad de paleta (`Theme.kt:296`). Minimal añade su rama explícita con `liquid = false`; revisar que esa línea no le dé `liquid = true`.
4. **Opacidad total:** cero `backdrop-filter`, `box-shadow` decorativa, degradados, `AcrylicBrush`/`GlassBrush`, `RenderEffect` o desenfoque de portada en Lila Minimal. «Efectos de transparencia» activado o no: mismo resultado.
5. **Zonas de color fijo** sin cambios: páginas de álbum/artista teñidas, reproductor ampliado, Big Picture, ventanas de reproductor de Windows y fondos ambientales. En álbum y artista el marco completo (barra lateral, barra superior y barras inferiores) **siempre** toma el tinte de la página en las tres plataformas (regla del dueño; spec, principio 9), con la familia de acento oscura y texto `#F4F4F5`, también en modo claro.
6. **Datos:** nunca `%LOCALAPPDATA%\Openfy\data`; `--data-dir`/`--state-dir`/`OPENFY_DATA_DIR` aislados, Node privado de `.openfy-runtime.json`.
7. **Git:** rama `feat/lila-minimal` en su worktree, fusionada a `dev` al final; nunca push ni `main`. Commits por plataforma los hace el Orquestador. Agentes no confirman ni tocan el índice. Un escritor por archivo y fase. Tras cada entrega de Gemini: `grep -rn "Ã\|Â\|â€"` en lo tocado.
8. **Skills obligatorias** para todo agente: `frontend-design`, `design-system`, `accessibility-review` (+ `tailwind-design-system` donde aplique). Los prompts externos ordenan leerlas desde `output/colorful-qa/toolkit/skills-pack/` y citar dos reglas aplicadas de cada una.
9. Emulador Android: devolverlo a Clásico al terminar (`docs/platforms/android/android-emulators.md`).

## Spec (dirección visual de Lila Minimal)

Paleta ancla (validada en la conversación; F1 completa los 47 tokens):

| | Claro | Oscuro |
|---|---|---|
| `bg` | `#FBFAFD` | `#121117` |
| `surface` | `#FFFFFF` | `#17161D` |
| `text` | `#1D1A24` (16,5:1) | `#EEECF3` (16,0:1) |
| `textMuted` | `#5D5868` (6,6:1) | `#A9A4B5` (7,8:1) |
| `accent` | `#5B45A0` (7,2:1; `onAccent #FFFFFF` 7,5:1) | `#C3B2EE` (9,8:1; `onAccent #1B1430` 9,2:1) |
| borde de control (`glassBorder`) | `#8C8698` (3,4:1) | `#6E697A` (3,6:1) |
| línea fina decorativa (`line`/`frameEdge`) | `#DEDAE6` | `#353240` |
| `glassShadow` | `none` | `none` |
| `seed` | `#B5A6D6` | |

Principios:
1. **Un solo plano.** Barra lateral, barra superior, barra del reproductor anclada, dock móvil, minirreproductor, hojas y paneles de cola/letras son del mismo `bg`/`surface` opaco; se separan con una línea de 1 px, no con elevación ni sombra.
2. **Líneas, no rellenos.** Tarjetas de Inicio/Biblioteca/Búsqueda sin fondo ni borde (portada + texto); chips y botones secundarios con contorno de 1 px (≥3:1) en reposo; seleccionado = contorno de 1 px en tinta + peso 600 (sin depender del color). Las líneas finas decorativas pueden quedar por debajo de 3:1 **solo** si no son el único límite de un control.
3. **Acento solo para estado:** fila activa (barra de 2 px + texto en acento + peso 600 + icono de ecualizador), pestaña seleccionada (subrayado de 2 px), progreso y volumen, anillo de foco y el botón Reproducir principal. Nada decorativo en lila.
4. **Geometría y tipo contenidos:** radios 4 px (controles) / 8 px (portadas y paneles), sin píldoras; dos pesos (400/600); escala de 4 px con más aire en cabeceras y secciones; títulos sin negrita extra.
5. **Movimiento quieto:** sin gota Liquid Glass ni especulares (lo da `surface`); transiciones de 120–160 ms de opacidad; pulsado = cambio de fondo a `raised`, sin escala.
6. **Composición anclada (decisión del dueño, 2026-11-27):** el reproductor de escritorio es una barra de ancho completo anclada abajo; barra lateral, contenido y cola/letras son columnas de altura completa separadas por líneas; en el teléfono el minirreproductor va anclado sobre la barra de pestañas. Nada flota. Detalle en la spec, principio 8.
7. **Foco sin sombra:** anillo sólido de 2 px en `focus` con separación de 2 px; en Compose dibujado hacia dentro (`-2 dp`) cuando el padre recorta.

## Fases

### F0 · Preparación y líneas base 0.7.3
- Guardar spec y plan en `docs/superpowers/` del worktree, registrar en `docs/superpowers/README.md`, confirmar en `feat/lila-minimal`.
- Carpeta `output/colorful-qa/batch3/{tokens,mockups,critique,baselines,captures,diffs,prompts}`; prompts nuevos a partir de `output/colorful-qa/toolkit/prompts/` y `batch2/`.
- Auditoría de solo lectura de los sitios que usan `Ui.IsClay`/`Ui.IsLiquid`, `OpenfyThemeStyle`, `isLilacClay`, `theme.surface === 'clay'` (lista de puntos para F2–F3).
- **Cuando Clay esté en `dev`:** `npm run build`, `dotnet build -c Release -p:Platform=x64`, `gradlew :app:assembleDebug`; capturar líneas base **0.7.3** de Clásico, Lila Glass y Lila Clay (claro/oscuro) en Web (`toolkit/review/capture-web-theme.ps1`), Windows (`visual-windows.ps1`) y Android (`android-round.ps1`, + Lila Material 3) en `batch3/baselines/`; `capture-errors.json` = `[]`, `visual-check.json` `passed: true`.

### F1 · Tokens, mockups y crítica → **Puerta 1**
- **Tokens (Orquestador):** `batch3/tokens/lilac-minimal.draft.json` con los 47 `THEME_TOKENS` por modo partiendo de las anclas; validar con `output/colorful-qa/batch2/contrast-check.mjs` (adaptado) todos los pares de `tests/unit/themes.test.ts` + extras de minimal: contorno de chip/input/switch/slider ≥3:1 sin relleno, anillo de foco ≥3:1 sobre `bg` y `surface`, acento oscuro sobre tintes, `chipSelected`/`onChipSelected`. Informe en `batch3/tokens/contrast-report.md`.
- **Mockups (Gemini 4 Neon xhigh):** HTML claro/oscuro a 1440×900, 390×844 y 360 px con fuente 1,5×: Inicio, Biblioteca, álbum teñido, artista, reproductor flotante y mini, cola/letras y Personalización (Clásico, Glass, Clay, Minimal; sin «Próximamente»), con estados hover/focus/pressed/disabled y transparencia on/off. Mockups lado a lado con Clásico para demostrar la diferencia.
- **Concepto y capturas (GPT terra):** capturas Playwright de los mockups en `batch3/mockups/`; imágenes de concepto opcionales.
- **Crítica (subagente Opus en frío,** `design-critique` + `accessibility-review`): `batch3/critique/critique.md` con el Review Focus de abajo.
- **Puerta 1:** artifact con tokens, ratios, mockups y crítica. Nada del repo se edita hasta aprobarla.

### F2 · Contrato, registro y Personalización (tras Puerta 1 y Clay en `dev`)
Escritores: Orquestador (común + Windows), Haiku (Web), Gemini Neon (Android). Archivos disjuntos.
- **Común (Orquestador):**
  - `shared/themes/lilac-minimal.json`: 47 tokens × 2 modos, `id`, `name: "Lila Minimal"`, `philosophy: "Minimal"`, `modes`, `surface: "minimal"`, `style: "minimal"`, `seed`.
  - `shared/types/theme.ts`: `ThemeId` + `'lilac-minimal'`. `shared/utils/themes.ts`: import y entrada en `THEMES` (orden: Clásico, Glass, Clay, Minimal) + `isMinimalTheme()`.
  - `npm run themes` (regenera `app/assets/themes.css` y `ThemesGenerated.kt`), `--check`.
  - `shared/branding/logos.json`: `"lilac-minimal"` en `themeIds` de `lilac`; `npm run icons -- --check`.
  - `shared/locales/es-MX.json`/`en-US.json`: `settings.personalization.themes.lilac-minimal.{name,philosophy}`; `node scripts/generate-locales.mjs`.
- **Web (Haiku, lista exacta):**
  - `nuxt.config.ts`: el arranque ya deriva `liquidThemes` de los JSON (línea 25), solo añadir `'~/assets/themes/lilac-minimal.css'` al array `css` y confirmar que el mapa de temas/`theme-color` incluye el id; `data-surface` sigue ausente.
  - `app/spa-loading-template.html`: fondo y color del cargador para `lilac-minimal` claro/oscuro.
  - `app/components/ThemePicker.vue`: `placeholders = []` (o `Math.max(0, 4 - THEMES.length)`), miniatura `is-minimal` (líneas, sin relleno).
  - `app/assets/themes/lilac-minimal.css` vacío con el ámbito `:root[data-theme="lilac-minimal"]` (se llena en F3).
  - Tests: `tests/unit/themes.test.ts` (`isThemeId`, `isLiquidTheme === false`, `isMinimalTheme`, `themeColor`, AA), `tests/unit/branding*.test.ts` si existe, `tests/e2e/personalization.spec.ts` (`soon` → 0, Lila Minimal claro/oscuro en `paints()`, `theme-color`, sin `data-surface`, recarga sin destello, importar sesión).
- **Windows (Orquestador):** `Openfy.Core/Themes.cs` `IsMinimal()`; `Views/Ui.cs` `Ui.IsMinimal`; `Views/ThemePicker.cs` sin `ComingSoonCard()` cuando hay 4 temas, miniatura minimal, `Name`/`Philosophy` por `I18n`; `Openfy.Tests/ThemesTests.cs` (`Ids` = classic, lilac-clay, lilac-glass, lilac-minimal; `IsLiquid` false, `IsMinimal` true, AA), `LocaleTests.cs`, `App.AppearanceTest.cs` (ciclo con `lilac-minimal`).
- **Android (Gemini Neon):** `ui/Theme.kt` (`ThemeLilacMinimal`, `normalizeTheme`, rama en `resolveTheme` con `liquid = false`, `material = false`, `style = OpenfyThemeStyle.Minimal`, detección de estilo en `Theme.kt:296`, `OpenfyTheme.isMinimal`); `ui/Branding.kt` `FallbackLogos`; `ui/ThemePicker.kt` (`themeOptions` en 2×2, sin «Próximamente», miniatura); tests `ThemesTest.kt`, `BrandingTest.kt`, `DesignQaTest.kt` (`captureSettings` para Minimal).
- Revisión en frío del diff (Opus) y commits por plataforma: `0.7.4 F2: …`.

### F3 · Capa visual por plataforma
> Incluye la **composición anclada** (spec, principio 8) y los «Requisitos derivados de la crítica de F1» de la spec. Es la parte más cara del lote: en Windows, una rama de diseño para la barra del reproductor y la columna de cola/letras (`MainWindow.Player.cs`, `MainWindow.Frame.cs`); en Android, el minirreproductor anclado sobre la barra de pestañas (`MiniPlayer.kt`, `OpenfyApp.kt`). Si la rama de Windows se complica, pasa a GPT `gpt-6.2-sol`.
- **Web (Gemini Neon, solo `app/assets/themes/lilac-minimal.css`):** todo bajo `:root[data-theme="lilac-minimal"]`: superficies planas con líneas de 1 px, tarjetas sin fondo, chips/botones de contorno, fila activa con barra 2 px, pestaña con subrayado, radios 4/8 px, foco 2 px + offset 2 px, `.album-page`/`.artist-page`/`.artist-chrome` con acento oscuro y texto fijo, dock móvil con indicador de subrayado (sin gota). Selectores siempre con ámbito.
- **Windows (Orquestador o GPT sol si se complica):** ramas `Ui.IsMinimal` en `MainWindow.Frame.cs`, `MainWindow.Shell.cs`, `MainWindow.Player.cs`, `Views/ThemeResources.cs`, `Views/Ui.cs` (pinceles sólidos, `BorderThickness=1`, sin sombras ni `GlassBrush`), `MainWindow.VisualCheck.cs` (cola con `SolidColorBrush` aun con transparencia `on`).
- **Android (Gemini Neon):** `ui/LilacMinimal.kt` (`Modifier.openfyHairline(...)`, foco interior, divisores) y ramas `OpenfyTheme.isMinimal` en `Components.kt`, `HomeCards.kt`, `MiniPlayer.kt`, `OpenfyApp.kt` (bottom bar con subrayado), `DetailScreen.kt`, `SearchScreen.kt`, `SettingsScreen.kt`, `Sheets.kt`, `LibraryScreen.kt`, `DownloadsScreen.kt`, `SongRow`. `Hyphens.Auto` + `LocaleList("es")` en textos largos a 360 dp.
- Cada plataforma: revisión en frío (Opus, `code-review` + `design:accessibility-review`), mojibake, commit `0.7.4 F3: …`.

**Pendientes de F2 para F3** (revisión en frío de F2):
- Web: en páginas teñidas, `artist-chrome.css` deja la barra del reproductor y la navegación móvil translúcidas al 80 % con la transparencia activada. Minimal ya no las desenfoca, así que en F3 deben pasar a opacas (`chrome-surface`). Además, la regla sin desenfoque y la prueba e2e se amplían a `body *`, para cubrir lo teletransportado fuera de `.app-shell`.
- Windows: las tarjetas de tema muestran `Name`/`Philosophy` del JSON en todos los temas, no la clave i18n que usan web y Android. Unificarlo cambia también el texto de las tarjetas de Glass y Clay, así que queda como tarea aparte para todos los temas, no para Minimal sola.

### F4 · Revisión cruzada y paridad
Diff completo frente a la base: cero fugas hacia Clásico/Glass/Clay/Material 3, cero sombras/blur en Minimal, predicados exactos, Review Focus.

### F5 · Versión, Novedades y docs
`package.json` 0.7.3 → **0.7.4**; entrada `"0.7.4"` en `shared/release-notes.json` (español, primero); `docs/general/themes.md` (fila de Lila Minimal, `surface: minimal`), `docs/general/guia-nuevos-temas.md` (lecciones del lote 3, «Próximamente» retirada), `docs/general/branding.md` (themeIds), `docs/superpowers/README.md`.

### F6 · QA final → **Puerta 2**
- `node scripts/generate-themes.mjs --check`, `node scripts/create-icons.mjs --check`, `npm test`, `npm run typecheck`, `npm run build`, `npm run test:e2e` (≈17 min, en segundo plano; si falla, `--repeat-each` y comparar con HEAD en worktree).
- `dotnet test desktop/Openfy.Tests -c Release`; build x64 + `--smoke-test` + `--visual-check` con `--data-dir`/`--state-dir`/`--port` aislados.
- `gradlew :app:testDebugUnitTest :app:assembleDebug :app:assembleDebugAndroidTest` + `DesignQaTest` en `Pixel_7_Pro` (API 37); emulador de vuelta a Clásico.
- Capturar Clásico, Lila Glass, Lila Clay (y Material 3 en Android) sobre 0.7.4 y comparar con `toolkit/review/diff.mjs` contra `batch3/baselines/` (método de dos compilaciones en Android si cambian los datos).
- Capturar Lila Minimal claro/oscuro en las 3 plataformas (GPT terra), QA visual + contraste medido, corregir y presentar **artifact con capturas reales**. Empaquetado/instalación solo si el dueño lo pide.

## Review Focus específico del minimalismo
- **Líneas que desaparecen a 1 px en claro:** `#E7E4EE` sobre `#FFFFFF`/`#FBFAFD` es decorativa; ningún control (input, chip, switch, slider, botón secundario, casilla) puede depender solo de ella: su límite ≥3:1. Medir también a escala 125–150 % en Windows y en pantallas con DPI fraccionario (líneas borrosas).
- **Foco sin sombras:** anillo sólido visible en todos los controles, también dentro de `Card`/`Surface` recortados (Compose) y sobre páginas teñidas.
- **Páginas teñidas de álbum/artista:** el acento claro no puede ir sobre tintes oscuros; acento oscuro y texto `#F4F4F5`; el marco completo (barra lateral, barra superior, barra del reproductor, minirreproductor y barra de pestañas) va teñido en las tres plataformas, también en claro; revisar las líneas `#FFFFFF1F`, los contornos `#FFFFFF73` y el texto secundario `chrome-muted` sobre cada tinte.
- **Transparencia on/off:** idéntico; `VisualCheck` sin `GlassBrush`.
- **360 dp con fuente 1,5×:** sin cortes en tarjetas de Personalización 2×2, chips de contorno y bottom bar; guiones en español.
- **Estados sin depender solo del color:** activo = barra + peso + icono; seleccionado = contorno/subrayado + peso; deshabilitado con opacidad y texto, no solo gris.
- **No parecer Clásico en lila:** comparación lado a lado en la Puerta 1 y 2.
- **Superficies del mismo plano:** que el minirreproductor y las hojas se distingan del contenido (línea de 1 px ≥ visible, no sombra).

## Agentes (preferencias del dueño; la aprobación del plan las confirma)
| Rol | Modelo | Cómo |
|---|---|---|
| Orquestador, contrato, Windows, integración, commits | Claude Opus | Esta sesión |
| Web (Personalización, arranque, tests) | Claude Haiku | Subagente con lista exacta |
| Mockups, capa CSS, Android | Gemini 4 Neon `xhigh` (nunca Argon); sin cuota → GPT `gpt-6.2-sol` high | `agy -p "$(cat prompt.md)" --model gemini-4-neon-xhigh --mode accept-edits --add-dir <skills> --print-timeout 3600s`, desde Bash |
| Capturas Playwright, conceptos, QA visual | GPT `gpt-6.1-terra` (high) | `codex exec -m gpt-6.1-terra --sandbox workspace-write -c sandbox_workspace_write.network_access=true …` |
| Nativo complejo si hace falta | GPT `gpt-6.2-sol` (high) | `codex exec -m gpt-6.2-sol -c model_reasoning_effort="high" …` |
| Revisor en frío por fase | Claude Opus | Subagente con `code-review` + `design:accessibility-review` |

| Consultas de solo lectura (documentación, ubicar código, resumir archivos) | Claude Haiku | Subagente `Explore`/`general-purpose` con `model: haiku`, solo lectura (sin Edit/Write ni comandos que cambien nada). Lo lanza el Orquestador cuando él o un agente externo necesita información; devuelve un resumen corto con rutas y líneas, nunca volcados de archivos. |

`codex.exe`: `(Get-AppxPackage OpenAI.Codex).InstallLocation\app\resources\codex.exe`.

**Haiku como buscador.** Toda pregunta de información (qué hace un archivo, dónde se usa un predicado, qué dice un doc, el estado de Clay) va primero a un subagente Haiku de solo lectura, no al contexto del Orquestador ni a un modelo caro. Los prompts de Gemini/GPT incluyen ya las respuestas que necesitan, para que no exploren el repo por su cuenta.

**Cuota de Gemini agotada** (regla del Orquestador principal, 2026-11-27): si `agy` responde que no quedan créditos o cuota (429, `RESOURCE_EXHAUSTED`), no se espera ni se reintenta. La tarea pasa al momento a GPT `gpt-6.2-sol` con razonamiento alto (`codex exec -m gpt-6.2-sol -c model_reasoning_effort="high" …`), con el mismo prompt.

**Modelo de respaldo.** Si Haiku se atasca (agota tiempo, no termina) o se equivoca **dos veces seguidas** en la misma tarea (diff incorrecto, tests que no pasan, lista de cambios incompleta), el Orquestador le quita la tarea y la reasigna a un respaldo elegido por la probabilidad de terminarla al menor coste de tokens:
1. **Claude Sonnet** (subagente `model: sonnet`): primera opción para cambios de código acotados y búsquedas que Haiku no resolvió.
2. **GPT `gpt-6.1-terra`**: si la tarea necesita ejecutar herramientas, navegador o capturas.
3. **Gemini 4 Neon `xhigh`**: si es diseño/CSS/Compose.

El respaldo recibe la misma lista exacta y lo que falló, no un prompt nuevo desde cero. El cambio de modelo se anota en las notas de ejecución del plan (tarea, motivo y modelo final). La misma regla vale para cualquier agente externo que falle dos veces: se pasa al siguiente de la lista que no sea él mismo.

## Verificación (resumen)
Contraste AA por script en F1 y por tests en F2; tests unitarios de las 3 plataformas; e2e completo; diffs píxel a píxel de los 4 temas existentes contra baselines 0.7.3; capturas de Lila Minimal revisadas a ojo y medidas; artifact de la Puerta 2.

**Primer paso tras aprobar:** spec y plan en `docs/superpowers/` del worktree, confirmados en `feat/lila-minimal`; después F1 (tokens + mockups) mientras Clay termina. Las líneas base y F2 esperan a que Clay esté en `dev` y se fusione en la rama.

## Notas de ejecución

### F0–F1 (2026-11-27)
- **Tokens:** 481 pares AA, sin fallos. `dark.accentPressed` subió a `#BBAAEA` por los tintes. Las líneas pasaron a `#DEDAE6` / `#353240` y el foco oscuro a `#CDB8FF` tras la crítica. Las páginas teñidas usan el contorno fijo `#FFFFFF73`.
- **Mockups:** tres rondas de Gemini Neon.
  - R1: rechazada. El texto a 1,5× no estaba ampliado, el reproductor flotaba y se leía como «Clásico lila».
  - R2: composición anclada.
  - R3: marco teñido en álbum y artista.
- **Crítica:** QA visual de GPT terra y revisión en frío de Opus. La Puerta 1 se aprobó el 2026-11-27.

### F2 (2026-11-27), commits d23583b, a0cbc6a, dc60fb1 y 02886f1
- **Modelos:** Gemini se quedó sin créditos (429) al empezar el Android. El reparto final:
  - Android, a Claude Sonnet;
  - Web, a Haiku;
  - común y Windows, el Orquestador.

  Desde entonces rige la regla de cuota (pasar la tarea a Sol).
- **Entorno del worktree:**
  - `node_modules` es una unión a `E:\openfy\node_modules`, así que hay que compilar con `OPENFY_BUILD_DIR=E:/openfy-lila-minimal/.nuxt`. Si no, Nuxt usa la caché compartida y el prerender falla con «protocol 'e:'».
  - Hay que invocar con `E:/`, no con `/e/`.
  - `create-icons --check` falla en el worktree por CRLF en los SVG; `node scripts/create-icons.mjs` lo normaliza sin cambiar el contenido. Esos tres archivos no se confirman.
- **Líneas base 0.7.3** en `output/colorful-qa/batch3/baselines/{web,windows,android}`: Clásico, Glass y Clay en claro y oscuro, más Material 3 en Android.
- **Regresión:** las diferencias de Clásico, Glass, Clay y Material 3 son ruido. Se comprobó con un control de la misma compilación ejecutada dos veces.
  - Windows: álbum, cola, favoritos y búsqueda.
  - Android: datos en vivo.
  - Web: el álbum de Clay oscuro, cuya base se capturó antes de calcular el tinte.

  «Ajustes» cambia por la tarjeta nueva, como se esperaba. `--visual-check` de `classic-light` falló una vez («El cristal de la cola perdió el tinte del álbum») y pasó al repetirlo. El emulador se cerró a mitad de una ronda; se relanzó y quedó en Clásico.
- **Verificación:**
  - Vitest: 381/381.
  - typecheck: correcto.
  - `personalization.spec`: 31/31 en Chromium y WebKit.
  - `Openfy.Tests`: 207/207.
  - `--smoke-test` con `output/native-qa/synthetic.m4a`: pasa, con 0 ventanas retenidas. La pista de 8 s de las fixtures termina antes que el ciclo de temas.
  - `--visual-check` de Lila Minimal y Clay: pasa.
  - Gradle (test, assemble y androidTest): correcto.
- **Para F3:** la miniatura de Minimal en Android apenas se ve en oscuro (solo la barra de tinta). Ver también «Pendientes de F2 para F3».

### F3 (2026-11-27), commits 621ae8c (Windows), 842dff4 (Web) y 1184886 (Android)
- **Modelos:**
  - Web y Android: Gemini 4 Neon, con cuota disponible.
  - Windows: empezó GPT 6.2 Sol, que llegó a su límite de uso con unas 940 líneas sin compilar. Lo terminó y corrigió Claude Sonnet.
  - QA visual: GPT terra. Revisión en frío: Opus.
  - Correcciones: Windows con Sonnet, Android con Gemini y Web con el Orquestador.
- **Hallazgos corregidos:**
  - Foco con 3:1 en páginas teñidas en claro: `--focus` se redefine en el shell teñido.
  - Escala al pulsar en los botones de icono de Windows.
  - Pulsado de Android fijo o heredado por la fila padre: ahora usa `PressInteraction`.
  - Recomposición por fotograma del color del marco en Android.
  - Segmento «Modo» con relleno.
  - Hueco inferior para las barras ancladas.
  - Pinceles de estado de Windows huérfanos.
  - Mojibake en `VisualCheck`.
  - Pulgar del deslizador demasiado pesado.
  - Prueba e2e dependiente del orden (interruptores por nombre accesible y transparencia restaurada).
  - Nueva prueba del marco teñido en `album-page.spec.ts`.
- **Falso positivo de QA:** «Importar música» en la búsqueda de Windows Clásico también está en la base 0.7.3.
- **Verificación:**
  - Vitest: 381/381.
  - typecheck: correcto.
  - e2e `personalization` + `album-page`: 48 pasan y 2 se omiten, en Chromium y WebKit.
  - `Openfy.Tests`: 207/207.
  - `--visual-check` de Minimal (claro y oscuro), Clásico claro y Clay oscuro: pasa.
  - `--smoke-test` (con `-WorkingDirectory` en el worktree): pasa.
  - Gradle (test, assemble y androidTest): correcto.
  - Capturas de Android en claro y oscuro. El emulador quedó en Clásico.
- **Regresión:** solo ruido conocido y la tarjeta nueva en Ajustes, en las tres plataformas.
- **Pendientes (deuda):**
  - Generar `accentPressed`/`artworkFallback` y el borde de control en `ThemesGenerated.kt`, en lugar de las constantes de `LilacMinimal.kt`/`Theme.kt`.
  - Capturas automáticas de la hoja, de 360 dp a 1,5× y de Windows al 125–150 %, que irán en F6.
  - Unificar los textos i18n de las tarjetas de tema en Windows (todos los temas).
- **Entorno:** el puerto e2e 4175 puede estar ocupado por otra sesión (worktree `audio-effects`); hay que esperar a que quede libre y no cerrar su proceso.

### F5–F6 (2026-11-27), commits 073b585 (fusión de `dev` con Clay iteración 2 hasta I2) y 56c4b50 (0.7.4, Novedades y docs)
- **Fusión de `dev`:**
  - Conflictos resueltos en `nuxt.config.ts` (las dos capas CSS), `spa-loading-template.html` (colores de Clay v2 y de Minimal) y las expectativas de `themes.test.ts` y `personalization.spec.ts`.
  - Clay sigue en 0.7.3, sin conflicto de versión.
- **Verificación a 0.7.4:**
  - Vitest: 385/385.
  - typecheck: correcto.
  - Windows: `Openfy.Tests` 207/207.
  - Gradle (test, assemble y androidTest): correcto.
  - e2e completo: 322 pasan, 60 se omiten y 4 fallan (`catalog.spec.ts:41` y `recent-context.spec.ts:46`, en los dos navegadores). Los mismos 4 fallan en una compilación limpia de `dev` (9c00bd0) en un worktree temporal, así que son previos al tema.
- **Capturas finales:**
  - Web y Windows: 4 temas en claro y oscuro.
  - Android: 5 temas en claro y oscuro, más Minimal con `font_scale` 1,5, que se devolvió a 1,0 con el emulador en Clásico.
  - `--visual-check` de Glass oscuro falló una vez («La pista no volvió al reposo al perder el foco») y pasó 2 de 2 al repetirlo.
- **Regresión de Clásico, Glass y Material 3** frente a 0.7.3: solo la tarjeta de Ajustes y el ruido conocido.
- **Página de la Puerta 2:** https://claude.ai/artifact/RKwvzkUEdyp6v7ZDuj9UZz (privada).
- **Sin verificar:** iPhone físico, Windows al 125–150 % y la letra grande del sistema en la web.

- **Puerta 2 aprobada** por el dueño el 2026-11-28 («Approve and merge»). La fusión en `dev` la hace la sesión «Coordinación de merges a Dev». Sin push, PR ni release.
