# Guía para nuevos temas y diseños

> **Categoría:** General · Temas | **Plataformas:** Web/PWA, Windows, Android | **Tipo:** Guía de implementación y QA | **Estado:** Vigente (0.9.0) | **Código:** `shared/themes/`, `shared/types/theme.ts`, `app/assets/themes/`, `desktop/Openfy.Core/Themes.cs`, `android/.../ui/Theme.kt`

Este documento recoge cómo se construyeron **Colorful Openfy 0.7.0** (Lote 1: Lila Glass y Lila Material 3) y **0.7.3** (Lote 2: Lila Clay) y **0.7.4** (Lote 3: Lila Minimal) para repetir el método con otros colores o filosofías visuales (gris minimalista, amarillo, azul brutalista…). La referencia técnica del sistema de temas está en [Temas](themes.md); aquí están el proceso, los puntos que hay que tocar y las lecciones aprendidas en ambos lotes.

> **Desde la 0.9.0 (Lote 4) un color nuevo no necesita un tema nuevo.** Glass, Clay, Minimal y Material aceptan cualquier color: el motor `shared/utils/palette.ts` recolorea la paleta Lila de cada estilo (ver [Temas](themes.md#estilo-y-color-090-colorful-lote-4)). Esta guía sigue valiendo para **filosofías nuevas** (por ejemplo, brutalista): se diseña la referencia Lila a mano, y el motor la lleva a los 12 colores y a Personalizado.
>
> Lecciones del Lote 4:
> - La transferencia OKLCH conserva la escalera de L de la referencia; la semilla solo aporta tono y croma.
> - Con L y croma fijos, el círculo cromático admite unos 10 tonos separados por ΔE ≥ 5. Los neutros (Arena, Grafito) se separan por croma.
> - Cualquier constante de color fuera de los tokens rompe el recoloreado. Antes del lote, busca literales hex en las capas y predicados que comparen colores (Android).
> - Mide las distancias entre acentos y los mínimos de contraste en un test, no a ojo.

## 1. Qué hay ya construido

- **Modelo `tema × modo`.** Modo = Claro, Oscuro o Sistema. Clásico sigue siendo el predeterminado y desde la 0.7.1 incluye modos Claro, Oscuro y Sistema. El tema se guarda por dispositivo; no se sincroniza.
- **Capacidad de superficie (`surface`), `style` y bloque `clay`.** `ThemeSurface = 'liquid' | 'material' | 'brutalist' | 'clay' | 'minimal'` en `shared/types/theme.ts` separa los temas de cristal líquido (`classic.json` y `lilac-glass.json` definen `"surface": "liquid"`) de los demás (`lilac-clay.json` define `"surface": "clay"`, `"style": "clay"` y el bloque `clay` por modo). Solo los temas `"liquid"` activan la gota Liquid Glass y los reflejos especulares (`isLiquidTheme()` en Web, `Themes.IsLiquid()` en Windows y `OpenfyTheme.isLiquid` en Android); los demás estilos (`material`, `clay`, `brutalist`, `minimal`) quedan aislados automáticamente (ver [Animaciones de interfaz (Motion UI)](motion-ui.md)).
- **Fuente única de tokens.**
  - `shared/themes/<id>.json` contiene `surface`, `style` opcional, bloque opcional `clay`, los 47 tokens semánticos por modo (`THEME_TOKENS`) y `seed` opcional para Material.
  - `npm run themes` genera `app/assets/themes.css` (con `--clay-*` cuando hay bloque `clay`) y `android/.../ui/ThemesGenerated.kt` (`OpenfyClayTokens` y esquemas Material deduplicando prefijos repetidos). `--check` falla si están desactualizados.
  - `Openfy.Core` incrusta todos los JSON de esa carpeta (`Openfy.Core.csproj`, `EmbeddedResource`) y expone `Themes.Surface`, `Themes.Style`, `Themes.IsLiquid`, `Themes.IsClay` y `Themes.Clay`.
- **Marca e idiomas compartidos (`0.7.2`).**
  - `shared/branding/logos.json` y `npm run icons` gestionan las variantes oficiales de logotipo y su asociación con `themeIds` (ver [Marca, logotipos y fuentes personalizadas](branding.md)).
  - `shared/locales/{es-MX,en-US}.json` y `node scripts/generate-locales.mjs` mantienen sincronizados los textos entre Web, Windows y `android/app/src/main/assets/locales/`.
- **Las tres plataformas leen los tokens.**
  - Web: variables CSS y capa dedicada bajo `:root[data-theme="<id>"]`.
  - Windows: `ThemePalette`, `ClayTokens` y `ThemeResources`.
  - Android: `OpenfyColors`, `OpenfyClayTokens`, `OpenfyThemeStyle`, `OpenfyTheme.colors` y `resolveTheme`.
- **Ajustes → Personalización existe en las tres plataformas.** Hay tarjetas de tema, tarjetas «Próximamente» (`1` en Web/Windows tras Lote 2; `0` en Android con cuadrícula `2×2`) y un selector de modo.
- **Zonas de color fijo, que ningún tema toca.**
  - Páginas de álbum y artista teñidas.
  - Reproductor ampliado.
  - Big Picture.
  - Ventanas de reproductor de Windows.
  - Fondos ambientales.

  Solo el marco y los controles del tema alrededor siguen al tema (y en temas claros cambian a la familia oscura del tema dentro de páginas teñidas).

## 2. Lista de puntos para registrar un tema nuevo

Sustituye `<id>` por el identificador (por ejemplo `gray-minimal`).

| Plataforma | Archivo | Qué cambiar |
|---|---|---|
| Común | `shared/themes/<id>.json` | Tokens `dark` y `light` (copia la forma de `lilac-glass.json` o `lilac-clay.json`). `modes`, `surface` (`'liquid' \| 'material' \| 'brutalist' \| 'clay' \| 'minimal'`), `style` opcional, `seed` opcional y bloque opcional `clay` (`drop`, `highlight`, `radius`, `pressed`, `fill`). |
| Común | `shared/types/theme.ts`, `shared/utils/themes.ts` | Añadir el id al tipo `ThemeId` y el import a `THEMES`. `isLiquidTheme()` lee `surface === 'liquid'`. |
| Común | `shared/locales/es-MX.json`, `shared/locales/en-US.json`, `scripts/generate-locales.mjs` | Añadir `settings.personalization.themes.<id>.{name,philosophy}` en ambos idiomas y ejecutar `node scripts/generate-locales.mjs` para sincronizar `android/app/src/main/assets/locales/`. |
| Común | `shared/branding/logos.json`, `npm run icons` | Añadir `<id>` a `themeIds` de una variante oficial existente (`classic`, `lilac`…) o definir una variante nueva, ejecutar `npm run icons` (`--check` verifica paridad) y añadir su `<activity-alias>` en `AndroidManifest.xml` si es variante nueva. |
| Común | `npm run themes` | Regenera `app/assets/themes.css` y `android/.../ui/ThemesGenerated.kt`. Nunca se editan a mano. |
| Web | `nuxt.config.ts` | El script de pre-pintado ya lee dinámicamente `shared/themes/*.json` en compilación (`themeRegistry`, `liquidThemes` con `surface === 'liquid'` y `themeColors`, dejando intacto `data-motion-ui`). Normalmente basta con añadir `'~/assets/themes/<id>.css'` al arreglo `css` después de `main.css`. |
| Web | `app/spa-loading-template.html` | Fondo y colores del cargador `html[data-theme="<id>"]` para cada modo del tema. |
| Web | `app/assets/themes/<id>.css` (nuevo) | La capa visual, con todo estrictamente bajo `:root[data-theme="<id>"]`. Clásico y temas existentes no pueden cambiar. |
| Web | `app/components/ThemePicker.vue` | Si el estilo nuevo necesita vista previa específica (como `.theme-preview.is-clay`), añadirla en `ThemePicker.vue` y ajustar `placeholders` (pasó de 2 a `1` en Lote 2; será `0` al llegar a 4 temas en web). |
| Windows | `Branding` / `.csproj` | Si reutiliza un logotipo de `shared/branding/logos.json`, `BrandingCatalog.ResolveWindowsAssets` lo selecciona automáticamente; si introduce un color oficial nuevo, `npm run icons` genera los `.ico`/`.png` y `Openfy.Windows.csproj` los incluye por patrón (`Openfy*.ico`, `Openfy*.png`). |
| Windows | `Views/ThemePicker.cs` | Ajustar `ComingSoonCard()` (`1` tras Lote 2; `0` al completar 4 tarjetas en escritorio), adaptar `ThemeCard` a la miniatura del estilo y comprobar `MaxColumns` del selector `Modo` en anchos estrechos. El tema se aplica en vivo reconstruyendo la ventana principal («Reiniciar ahora» queda como respaldo). |
| Windows | Vistas con `Ui.Themed`, `Ui.IsLiquid`, `Ui.IsGlass`, `Ui.IsClay` | `Ui.Themed` significa «no es Clásico» (atmósfera/acento). Separa cada filosofía con su propio predicado (`Ui.IsLiquid` para cristal líquido y `Ui.IsClay`/`Ui.IsGlass` para estilos concretos), y actualiza `MainWindow.VisualCheck.cs` y `App.AppearanceTest.cs`. |
| Android | `ui/Theme.kt` | Constante del id, `normalizeTheme`, valor en `OpenfyThemeStyle` (`Plain`, `Glass`, `Clay`, `Material`), la rama de `resolveTheme` (`liquid = false` si no es cristal líquido) y `LocalOpenfyStyle` / tokens de estilo. |
| Android | `ui/Branding.kt` | Añadir `<id>` a `FallbackLogos` para que `BrandingCatalog` coincida con `logos.json` en tests sin `Context`. |
| Android | `ui/ThemePicker.kt` | Entrada en `themeOptions` y su miniatura (desde Lote 2 ya es cuadrícula `2×2` con 4 temas y `0` tarjetas «Próximamente»). |
| Android | Predicados y `MotionModifiers.kt` | Cada filosofía nueva usa su propio archivo/predicado (`OpenfyTheme.style == OpenfyThemeStyle.<Estilo>`) y nunca reutiliza `!= ClassicColors` ni `isLilacGlass`. En `MotionModifiers.kt`, `applySquircle` permanece ligado exclusivamente a `LocalOpenfyMaterial`. |
| Tests | `tests/unit/{themes,branding}.test.ts`, `desktop/Openfy.Tests/{ThemesTests,BrandingTests}.cs`, `android/.../{ThemesTest,BrandingTest}.kt` | Paridad, contraste AA (4,5:1 texto, 3:1 iconos, bordes `glassBorder` y rellenos), normalización del id nuevo, resolución de logotipo y resultado de `isLiquidTheme` / `Themes.IsLiquid` / `OpenfyTheme.isLiquid` / `style`. |
| Tests | `tests/e2e/personalization.spec.ts`, `android/.../DesignQaTest.kt` | Colores de fondo esperados (`paints()`), metas `theme-color`, ausencia/presencia de `data-surface="liquid"`, conteo exacto de tarjetas «Próximamente» (`1` tras Lote 2 en Web) y cobertura en `DesignQaTest.kt`. |
| Versión | `package.json`, `shared/release-notes.json` | Subida de versión y su entrada de Novedades en español (las pruebas unitarias y E2E la exigen). |
| Docs | `docs/general/themes.md`, `docs/general/guia-nuevos-temas.md` | Fila en la tabla de temas, capacidades `surface`/`style`/tokens propios, notas por plataforma y lecciones nuevas. |

Un tema **solo de Android** con Material 3 (como Lila Material 3) no necesita JSON propio. Basta con la `seed` de un JSON existente, una constante en `Theme.kt` y su rama en `resolveTheme` (`materialOpenfyColors(scheme, dark)`, `material = true`, `liquid = false` y `style = OpenfyThemeStyle.Material`). Web y Windows no lo ven.

## 3. Proceso por fases

Cada fase termina con revisión, verificación y commits por plataforma en `dev`. Las dos puertas de aprobación las decide el dueño del proyecto.

| Fase | Qué se hace | Resultado Lote 1 (Lila Glass / M3, `0.7.0`) | Resultado Lote 2 (Lila Clay, `0.7.3`) |
|---|---|---|---|
| **F0 Preparación** | Spec y plan; skills (`frontend-design`, `design-system`, `accessibility-review`, `design-critique`); capturas base del estado vigente. | Neon ganó a Hydrogen en diseño (~18 min frente a 5). Las capturas base sirvieron hasta el final. | Auditoría `0.7.2` + spec/plan + líneas base `0.7.2` en Web, Windows y Android (`emulator-5556`). |
| **F1 Exploración → Aprobación 1** | Tokens validados en WCAG AA, mockups HTML claro/oscuro (`1440×900`, `390×844` y `360 px` `1.5×`) y crítica de diseño/accesibilidad. | Aprobado con 7 ajustes (borde/sombra claro, anillo de foco, barra de fila activa…). | 472/472 pares AA validados (`contrast-report.md`); 35 mockups HTML/PNG y crítica con 4 correcciones antes de codificar. |
| **F2 Tokenización / Contrato y registro** | Contrato JSON, generadores, locales/marca, registro en Personalización y arranque sin destello. | Lote 1 separó tokenización (F2) de registro (F3) comprobando Clásico píxel a píxel. | Lote 2 unió contrato + registro (`surface: "clay"`, `style: "clay"`, `clay`, `nuxt.config.ts` dinámico, `Ui.IsClay`, `OpenfyThemeStyle.Clay`). |
| **F3 / F4 Capa visual y revisión en frío** | CSS/WinUI/Compose del estilo nuevo, separación estricto de predicados, revisión en frío y corrección de hallazgos. | F4 (Glass) + F5 (Material 3) ejecutados y auditados en frío por plataforma. | F3 (`lilac-clay.css`, `ClayVisuals.cs`, `LilacClay.kt`) + revisión en frío F4 (2 bloqueantes, 6 mayores, 6 menores resueltos) y docs/versión `0.7.3`. |
| **F6 QA, versión → Aprobación 2** | Capturas finales, diffs píxel a píxel contra la versión previa, pruebas completas y artifact comparativo. | Dos fallos de contraste corregidos antes de aprobar. | Verificación final y diffs `0.7.3` vs `0.7.2` documentados en el plan del Lote 2. |

Planes y notas de ejecución:
- **Lote 1 (`0.7.0`):** `docs/superpowers/specs/2026-11-21-colorful-openfy-design.md` y `docs/superpowers/plans/2026-11-22-colorful-openfy-f3/f4/f5-*.md`.
- **Lote 2 (`0.7.3`):** [2026-11-25-lila-clay-design.md](../superpowers/specs/2026-11-25-lila-clay-design.md) y [2026-11-25-colorful-openfy-lote2-lila-clay.md](../superpowers/plans/2026-11-25-colorful-openfy-lote2-lila-clay.md).

## 4. Agentes y cómo se invocaron

| Rol | Modelo | Invocación |
|---|---|---|
| Orquestador | Claude Opus 5.5 | Esta sesión. Contrato, Windows, integración, revisión de cada diff y todos los commits. |
| Web (tokenización y Personalización) | Claude Haiku 5.5 | Subagente con una lista exacta de literal → token. |
| Diseño, CSS, Android | Gemini 4 Neon (`xhigh`; Argon excluido) | `agy -p "$(cat prompt.md)" --model gemini-4-neon-xhigh --mode accept-edits --add-dir <skills> --print-timeout 3600s`, **desde Bash**. Windows PowerShell 5.1 rompe los prompts largos. |
| Capturas, QA visual, imágenes | GPT `gpt-6.1-terra` (high) | `codex exec -m gpt-6.1-terra --sandbox workspace-write -c sandbox_workspace_write.network_access=true --add-dir <scratchpad> --add-dir E:/openfy/output -C E:/openfy -o last-message.md "<prompt>"` |
| Material 3 | GPT `gpt-6.2-sol` (high) | Igual que el anterior, con `-m gpt-6.2-sol -c model_reasoning_effort="high"`. Puede compilar con Gradle si se le da `--add-dir` a `~/.gradle` y `~/.android`. |
| Revisor | Claude Opus 5.5 | Subagente en frío por fase, con las skills `code-review` y `design:accessibility-review`. |
| Consultas de solo lectura (lote 3) | Claude Haiku 5.5 | Subagente `Explore` para cualquier pregunta sobre código o docs; sus respuestas van ya dentro de los prompts externos. |
| Respaldo (lote 3) | Claude Sonnet 5.5 / GPT `gpt-6.2-sol` | Si Gemini se queda sin cuota (429), la tarea pasa al momento a Sol, sin reintentar. Si un agente falla dos veces o llega a su límite, pasa a Sonnet con el mismo prompt y la nota de lo que falló. |

`codex.exe` no está en el PATH: la carpeta sale de `(Get-AppxPackage OpenAI.Codex).InstallLocation` + `\app\resources\codex.exe`.

Reglas que funcionaron:
- Cada prompt externo empieza ordenando leer las skills y termina pidiendo citar dos reglas aplicadas de cada una.
- Un solo escritor por archivo y fase.
- Los agentes no hacen commits y no tocan el índice de git.
- Después de cada entrega de Gemini, buscar mojibake (`Ã`, `Â`, `â€`).
- Los prompts nombran los archivos de trabajo ajeno sin confirmar que no deben tocarse.
- En fases paralelas (lote 3, F3), cada plataforma tiene su alcance de escritura exacto. El agente web compila en una carpeta propia (`OPENFY_BUILD_DIR` / `OPENFY_BUILD_OUTPUT`) para no pisar el `.output` que usa el `--visual-check` de Windows.

## 5. Herramientas de captura y comparación

Las herramientas están en `output/colorful-qa/toolkit/` (fuera de git):
- `review/`: los scripts;
- `baseline/tmp/`: la biblioteca sintética y los audios de prueba;
- `skills-pack/`: las skills que leen los agentes externos;
- `prompts/`: los prompts y lanzadores de F4–F6, que sirven como plantilla.

Los scripts escriben sus capturas en `toolkit/captures/<nombre>/`. Si se van a mantener, conviene pasarlos a `scripts/qa/`.

- **Web:** `review/capture-web-theme.ps1` levanta `.output` en el puerto 4193 con una copia de la biblioteca sintética de la base y captura 20 pantallas a 1440 × 900 y 390 × 844 (`capture-web-theme.mjs` lee la versión actual de `package.json` para `openfy-release-seen`). El tema se elige con `OF_THEME` y `OF_MODE`.
- **Windows:** `review/visual-windows.ps1 -Name <n> -Theme <id> -Mode <modo>` escribe el `settings.json` aislado y ejecuta `Openfy.exe --visual-check` con `--data-dir`/`--state-dir` temporales en el puerto 4192. Requiere la compilación **x64** (`dotnet build -c Release -p:Platform=x64`).
- **Android:** `output/colorful-qa/android-round.ps1 -Round <n> [-Install] -Theme <id> -Mode <modo>` instala la compilación debug y ejecuta `DesignQaTest#captureScreens`.
  - Para «Colores del sistema», primero `applyDesignTheme` con `-e designDynamic true`, después la ronda sin `-Theme`.
  - Al terminar, **devolver siempre el emulador a Clásico**.
- **Comparación:** `node review/diff.mjs <base> <candidata> <salida>`, con el Node privado de `.openfy-runtime.json`, cuenta los píxeles que difieren más de 2 niveles y dibuja el mapa de diferencias.
  - Ruido conocido en Windows: `03-library-songs`, `10-queue*` y el borde de `09-player*`.
  - Ruido en Android: el reloj y los resultados de búsqueda en vivo.
- **Clásico idéntico en Android:** cuando los datos del emulador cambian, la única comparación válida es la de las dos compilaciones sobre los mismos datos:
  1. Compila HEAD en un worktree temporal: `git worktree add --detach`, una junction a `node_modules` y una copia de `android/local.properties`.
  2. Captura con esa compilación.
  3. Reinstala la actual, captura otra vez y compara.
  4. Antes de borrar el worktree, quita la junction con `rmdir`.

**Lote 3 en su propio worktree:** `output/colorful-qa/batch3/qa/` tiene copias de los scripts con `-Repo`, para apuntar al worktree, y `-Output`, para usar una compilación web aparte. Usan otros puertos: web 4195, Windows 4196 y smoke 4197. `android-round.ps1` va con `-s emulator-5558`. Las líneas base 0.7.3 están en `output/colorful-qa/batch3/baselines/`.

## 6. Verificación antes de cerrar

1. `npm test`, `npm run typecheck`, `node scripts/generate-themes.mjs --check` y `node scripts/create-icons.mjs --check`.
2. `dotnet test desktop/Openfy.Tests -c Release`.
3. Android: `gradlew :app:testDebugUnitTest :app:assembleDebug :app:assembleDebugAndroidTest`.
4. `npm run build` y el e2e completo, que tarda unos 17 min. Si un test falla, repítelo con `--repeat-each` y compáralo con HEAD en un worktree antes de culpar al tema.
5. Clásico comparado píxel a píxel en las tres plataformas.
6. Capturas del tema nuevo en cada modo y plataforma, revisadas a ojo, con el contraste medido en los casos dudosos.
7. Empaquetado e instalación, solo cuando el dueño lo pida: `scripts/package-desktop.ps1`. Ejecútalo con `powershell -File … *> log`; un `2>&1` en PowerShell 5.1 convierte los avisos de nuxt en error.

## 7. Lecciones aprendidas

- **Páginas teñidas y reproductor en modo claro.** Siguen oscuros, así que el acento claro del tema queda ilegible encima (unos 2,2:1).
  - En web, dentro de `.album-page`/`.artist-page` se usa la familia oscura del tema (`#f4f4f5` como texto, sombra *scrim* y sin blur en temas opacos).
  - En Windows, el frame y botones teñidos en claro usan `sideDark` (`Themes.Get(tema, "dark")`) y discos Play con `StyleTintedPlayDisc` (reemplazando discos blancos `#FFFFFF` por `DarkPalette.Accent` + `DarkPalette.OnAccent`).
  - En Android, `pageTheme` en `OpenfyApp.kt` y `FullPlayer` usan la variante oscura propia del estilo cuando aplica (por ejemplo `lilacClayDarkTheme`) en lugar de caer a `ClassicColors`, revisando también `SystemBarAppearance(dark = ...)` y los textos tenues de letras (`clayFaintTextColor`) para el fondo real del reproductor.
- **Windows tiñe el marco entero en las páginas de álbum y artista**, porque la página no tiene lienzo propio. En un tema claro, todo el marco toma el color de la portada.
  - El texto del marco usa `frameText`/`frameWhite`.
  - El panel de cola y letras es sólido en los temas claros y en los opacos (`clay`).
  - Es una diferencia aceptada respecto a la web.
- **Predicados por igualdad de paleta.** `colors != ClassicColors` como sinónimo de «tema de cristal» se rompió al llegar Material 3 y Clay. Cada filosofía debe tener su predicado exacto (`OpenfyTheme.style`, `Ui.IsLiquid`, `Ui.IsGlass`, `Ui.IsClay`).
- **Capacidad de superficie (`surface`), `style`, `clay` y deduplicación de `seed`.** Desde la 0.7.1/0.7.3, declarar `"surface"` (`"liquid"` solo en Clásico y Lila Glass) junto con `"style"` y `"clay"` evita fugas de Liquid Glass. En `generate-themes.mjs`, si dos temas comparten prefijo (`lilac-glass` y `lilac-clay`) y llevan `seed`, hay que deduplicar la emisión de `LilacMaterial*` en Kotlin para no duplicar constantes.
- **`applySquircle` en Compose (`MotionModifiers.kt`).** Nunca gates un efecto exclusivo de Material 3 con `!LocalOpenfyLiquid`: eso deformó botones primarios de Lila Clay hasta que se acotó explícitamente a `LocalOpenfyMaterial`.
- **Controles sin sombra (`>= 3:1` vía `glassBorder`).** En estilos con sombra suave (como Clay), los límites de inputs, selects, interruptores, casillas, deslizadores y tarjetas no pueden fiarse de la sombra ni de un `overlay` tenue al 18%; deben usar `glassBorder` (`var(--glass-border)` / `palette.GlassBorder` / `clayControlBorderColor`), y revisar explícitamente casillas nativas (`input[type="checkbox"]:not([switch])`).
- **Controles marcados en WinUI 3 cuando `Accent` es claro en modo oscuro.** Con acentos claros en oscuro (como `#C9BCE8`), WinUI deja por defecto la palomita de `CheckBox` en blanco (`1,77:1`). En `ThemeResources.Scope` hay que fijar explícitamente `CheckBoxCheckGlyphForegroundChecked*`, `CheckBoxCheckGlyphForegroundIndeterminate*` y `RadioButtonCheckGlyphFill*` con `palette.OnAccent` (`#1E1730` → `9,70:1`).
- **Capas de `DropShadow` y anillo de foco en WinUI 3 (`ClayVisuals.cs`).** No pongas `DropShadow` en filas virtualizadas ni en tarjetas no interactivas, y colócalo siempre en un `Border` hermano detrás del elemento para que el `FocusVisual` de `2 px` quede encima sin recorte. El presupuesto (`ClayShadowBudget`, en `Openfy.Core` con tests) debe recuperar las sombras liberadas y degradar a un canto de contacto, nunca a nada: el primer Clay perdía las sombras en silencio pasadas unas 52 tarjetas.
- **Las sombras no son límites.** Un hueco o un control necesita su 3:1 en el canto o en el relleno, no en la sombra. Mide sobre píxeles reales: un canto de 1,5 px que en el token da 3,03:1 se quedó en 2,7:1 sobre la barra elevada, y una pista aplastada a media altura dejó el canto en 1,4:1.
- **La arcilla oscura es una escalera tonal.** Una sombra negra sobre un fondo casi negro no se ve, y Clay oscuro era indistinguible de Glass. Separa `bg → surface → raised` con pasos visibles y un canto superior iluminado, y comprueba que las superficies se distinguen con las sombras apagadas.
- **Un solo elemento audaz.** Si todo es la misma píldora, nada manda. En Clay v2 solo el play/pausa del reproductor es guijarro brillante; «Reproducir» es mate y los secundarios, neutros. Cuidado con los estados deshabilitados: el play de Windows se volvía un disco gris sin pista cargada.
- **Seleccionado no es pulsado.** Ambos se hunden; el seleccionado añade marca no cromática (✓ o barra), acento, peso 600 y semántica, y nunca es una píldora casi negra o casi blanca.
- **Las zonas de color fijo se rompen por herencia.** El reproductor ampliado vive dentro de `.app-shell`, así que una regla general de `.icon-button.active` lo recoloreó. Excluye `.immersive *` (y sus equivalentes nativos) de las reglas generales.
- **Duplicados de tokens.** Una tabla CSS copiada a mano de los colores oscuros se desfasa al primer cambio. Si una zona necesita la familia de otro modo, emítela desde el generador (`--clay-dark-*`).
- **Fuentes de un tema.** Una `@font-face` global no puede limitarse a un tema; solo se descarga cuando un elemento la usa. Un test que recarga en la misma pestaña puede ver la fuente servida desde la caché de memoria: compruébalo en un contexto nuevo. Incluye la OFL junto a cada copia y verifica que llega al paquete (en Android, `assets` propios no se empaquetan: va en el `NOTICE` del proveedor).
- **Capturas deterministas.** Para probar que Clásico no cambió, apaga el aleatorio y espera al desplazamiento en el fixture, y compara contra `HEAD` además de contra la línea base. En Android, el contenido en vivo y el reloj siempre difieren.
- **Tarjetas deshabilitadas («Próximamente») con `opacity: 1`.** Bajar la opacidad (`Opacity = .6` en Windows o `opacity: 0.78` en mockups) hunde el contraste por debajo de 4,5:1. Déjalas con `opacity: 1` y expón el estado deshabilitado por semántica (`aria-disabled="true"` / `AutomationProperties.ItemStatus`).
- **Movimiento reducido y desenfoques residuales.** Al desactivar animaciones en CSS (`.reduce-motion` / `@media (prefers-reduced-motion: reduce)`), no apliques `transform: none !important` sobre `.switch span::before` porque anula el `translateX` del estado activado; separa `transition: none !important` de la supresión de `:hover`/`:active`. En estilos opacos, verifica también que no queden desenfoques heredados (`PlayerDetailsBlur` al hacer scrub, `<AmbientCanvas>` fuera de Big Picture en escritorio o `filter: drop-shadow` / `brightness`).
- **Rendimiento en Android.** Los fondos con degradado y biseles clay usan `drawWithCache`, y los desplazamientos o pulsaciones se leen en la fase de dibujo (lambdas en `onDrawWithContent`), nunca en la composición ni creando sombras dentro de filas `LazyColumn`.
- **Atmósfera web y recorte de foco.** La atmósfera es `position: fixed` (`.app-shell::before`) y no `background-attachment: fixed`. Evita `overflow: hidden` en contenedores padre como `.library-shortcuts` cuando los hijos llevan `:focus-visible` exterior de `2 px`.
- **Selectores amplios.** Una regla `.active` sin ámbito pintó de acento elementos ajenos. Delimita siempre los selectores de la capa del tema.
- **Arranque sin destello.**
  - Web: el script de `<head>` restaura tema, modo, `data-surface` y transparencia antes de pintar desde el mapa generado con `shared/themes/*.json`.
  - Android: `MainActivity` usa el mismo `resolveTheme` que `OpenfyApp`.
  - Windows: aplica el tema al iniciar.
- **Anillos de foco dentro de `Card`/`Surface` en Compose.** El recorte los oculta: dibújalos hacia dentro (`offset = (-2).dp`) o fuera del recorte.
- **Texto grande a 360 dp y ancho estrecho.** Usa guiones en español (`Hyphens.Auto` con `LocaleList("es")`, `hyphens: auto` en web) y evita anchos fijos como `width(78.dp)` en pestañas (`ModeSelector`). En Material 3 y Lila Clay, el selector `Modo` pasa a lista vertical con `fontScale >= 1.5` (y `MaxColumns = 1` en Windows por debajo de `460 px`).
- **Trabajo ajeno sin confirmar en el árbol.** Prepara solo tus cambios: construye «HEAD + tus ediciones», guárdalo con `git hash-object -w --no-filters` en LF y añádelo con `git update-index --cacheinfo`. Nunca descartes ni confirmes lo ajeno sin permiso.
- **Un tema minimalista no puede ser «Clásico en otro color».** En el lote 3, la primera ronda de mockups se leía como Clásico lila con bordes: misma barra lateral, cápsula flotante y rejillas. Lo que la diferenció fue la composición, con nada flotando:
  - un reproductor anclado a todo el ancho;
  - columnas separadas por líneas;
  - cola y letra como columna que empuja el contenido.

  Haz una comparación lado a lado con Clásico y el mismo contenido antes de la Puerta 1.
- **Marco teñido (regla del dueño).** En álbum y artista, la barra lateral, la barra superior y las barras inferiores siempre toman el tinte de la página, también en temas claros. Hay que comprobarlo en cada tema nuevo: en la web, Lila Clay y Lila Glass no lo hacen en álbum (deuda abierta). En la web, el `--focus` claro del tema debe redefinirse dentro del shell teñido.
- **Líneas finas.** `line` es decorativa (1,2–1,5:1) y nunca puede ser el único límite de un control: los controles usan `glassBorder` (≥3:1). Nada de divisores sobre `raised` (1,1:1). En nativo, 1 px físico: `1/RasterizationScale` en WinUI y `Dp.Hairline` en Compose.
- **Pulsado en Compose.** Un nodo de pulsación que lee los eventos de puntero de la fase `Initial` ilumina la fila padre al tocar un botón hijo, y puede quedarse fijo en filas recicladas. Usa el `interactionSource` del `clickable` (`PressInteraction`).
- **Worktree con `node_modules` enlazado.**
  - Compila con `OPENFY_BUILD_DIR` propio; si no, Nuxt usa la caché compartida y el prerender falla con «protocol e:».
  - Invoca con `E:/` y no con `/e/`.
  - `create-icons --check` falla por CRLF en los SVG: `node scripts/create-icons.mjs` lo normaliza sin cambiar el contenido, y esos archivos no se confirman.
  - El puerto e2e 4175 es compartido con otras sesiones: espera a que quede libre y nunca cierres su proceso.
  - El smoke de Windows necesita `-WorkingDirectory` en el worktree.
- **Ruido de regresión.** Ante una diferencia dudosa, captura la misma compilación dos veces: si el ruido se repite (álbum de baja intensidad, cola, portadas que no cargaron), no es del tema. Una fixture de audio de 8 s se termina durante el ciclo de temas del smoke: usa `output/native-qa/synthetic.m4a`.
- **Comprobación nativa de Big Picture con escritorio remoto.** `--big-picture-check` cuenta fotogramas de `CompositionTarget.Rendering`. Por escritorio remoto o con la pantalla inactiva puede fallar con «No hubo fotogramas de entrada» aunque el código esté bien. Repítela con la pantalla activa.

## 8. Pendiente

- Revisión en un iPhone físico (barra de estado y cristal).
- Cambio de fondo de pantalla con la app abierta (Colores del sistema).
- Un dispositivo real con Android 10 u 11.
- Capturas automáticas de álbum, artista y reproductor ampliado en Android (`08`/`09`/`13` en `DesignQaTest.kt`).
- Deuda técnica:
  - ~~Generar `glassBorder`, `accentPressed`, `artworkFallback`, `glassShadow`, `tile` y `accentSoft` en lugar de las constantes compañeras de `LilacGlass.kt`.~~ **Resuelto en 0.9.0**: Android los toma de `Palette.derive` (`OpenfyStyleTokens`). Lila Clay ya no tiene constantes de color propias (v2) y su bloque de páginas teñidas usa `--clay-dark-*`.
  - ~~Un recurso de marca lila para la web, en lugar del filtro `hue-rotate`.~~ **Resuelto en 0.7.2** con `shared/branding/logos.json` y `npm run icons` (ver [branding.md](branding.md)): al añadir un nuevo color oficial en el futuro, regístralo en `shared/branding/logos.json`, ejecuta `npm run icons` y añade su `<activity-alias>` en `AndroidManifest.xml`; no coloques variantes oficiales dentro de «Personalizado».

- Unificar en Windows el nombre y la filosofía de las tarjetas de tema con las claves i18n (web y Android ya las usan).
- Marco teñido en álbum para Lila Glass y Lila Clay en la web (regla del dueño).

## 9. Material de referencia

- **Lote 1 (`0.7.0`):**
  - Capturas finales y QA: `output/colorful-qa/f6/` (`qa.md` y una carpeta por plataforma y variante).
  - Página de aprobación con capturas: https://claude.ai/artifact/Xjv2VAEToLHgrJcc6a4HBR (privada).
  - Mockups y conceptos aprobados en F1: `output/colorful-qa/mockups/`.
- **Lote 2 (`0.7.3`, Lila Clay):**
  - Tokens validados, mockups HTML/PNG y crítica: `output/colorful-qa/batch2/{lilac-clay.draft.json,contrast-report.md,mockups/,critique/critique.md}`.
  - Líneas base `0.7.2`, capturas y mapas de diferencias: `output/colorful-qa/batch2/{baselines,captures,diffs}/`.
- **Lote 3 (`0.7.4`, Lila Minimal):**
  - Tokens y contraste: `output/colorful-qa/batch3/tokens/`.
  - Mockups aprobados (tres rondas, con copias `mockups-r1/` y `mockups-r2/`) y críticas: `output/colorful-qa/batch3/{mockups,critique}/`.
  - Líneas base `0.7.3`, capturas, diferencias, prompts y scripts del worktree: `output/colorful-qa/batch3/{baselines,captures,diffs,prompts,qa}/`.
  - Página de la Puerta 1: https://claude.ai/artifact/UoeNB5VQoq4pUUFwVpSBn4 (privada).
- Herramientas, biblioteca sintética, skills y prompts: `output/colorful-qa/toolkit/`.
- Capturas Android de todas las rondas: `output/colorful-qa/android/`.

`output/` está fuera de git. Si esta carpeta se borra, las capturas y herramientas se pierden; la guía y los planes en `docs/` siguen siendo válidos.
