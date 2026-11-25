# Colorful Openfy (0.7.0) — Fase 1: Lila (Glass claro/oscuro + Material 3 en Android)

> **Categoría:** Spec de diseño · General (Temas 0.7.0) | **Plataformas:** Web/PWA, Windows, Android | **Estado:** Implementado (Fase 1 Lila)

## Contexto

"Colorful Openfy" convierte el aspecto único de Openfy (oscuro + verde `#1ED760`) en **temas** que se eligen en **Ajustes → Personalización**. Cada tema combina un color (lila, gris, amarillo, azul…) con la filosofía visual que mejor le siente (minimalista, glass, clay, brutalista…). Android añade una familia exclusiva **Material 3**. Cada tema lo aprueba el usuario y debe verse bien en web/PWA (iPhone), Windows nativo y Android nativo.

**Primer entregable: solo lila.** Sirve para validar el método antes de repetirlo con otros colores.
- **Lila Glass** en modo claro y oscuro, en web/PWA, Windows y Android.
- **Lila Material 3** en Android, más la opción **"Colores del sistema"** (Material You, Android 12+).
- El aspecto actual se queda como tema **"Clásico"** y es el predeterminado: quien no toque nada no ve cambios.

## Punto de partida: la 0.6.x ya está en `dev`

`dev` está en **0.6.4** (`01b2fac`, árbol limpio). **Colorful Openfy sale como 0.7.0 sobre esa base.**

### Lo que ya existe y se reutiliza
- **El marco toma el color de la página** (0.6.0).
  - Web: `app/composables/usePageChrome.ts` publica `{background, surface, muted, edge}`. `app/app.vue:21-31` aplica `.page-chrome` y `--chrome-*`, con estilos en `app/assets/page-chrome.css` y `artist-chrome.css`.
  - Windows: `Views/MainWindow.Frame.cs` (`NeutralFrame` en `:12-15`, `UpdateFrameTint` en `:66`, `ApplyFrameColors` en `:137`).
  - Android: `ui/ArtistPageStyle.kt` y la rama de álbum en `OpenfyApp.kt:274` / `DetailScreen.kt`.
  - **El tema aporta el "marco neutro"**: los colores que usa el marco cuando ninguna página publica los suyos.
- **«Efectos de transparencia»** (0.6.1): `transparency: default|on|off`.
  - Web: `app/stores/appearance.ts`, clase `.transparency-off`.
  - Windows: `DesktopSettings.Transparency` en `Openfy.Core/Contracts.cs:78-98`.
  - Con la transparencia desactivada, Lila Glass usa un respaldo sólido tintado.
- **Cristal ya hecho**: el bloque "Liquid glass" de `page-chrome.css` (~276-303, `--glass-tint`) en web, y `Views/GlassBrush.cs` en Windows.
- **Recoloreado en caliente en Windows**: `Views/StateBrushes.cs` (`Refresh()`) y `Views/Appearance.cs` (`SetStyle`/`Apply`).
- **`settings.json` ya solo se escribe cuando cambia** (corrección W3).
- **Capturas existentes**:
  - Windows: `--visual-check` (incluye `09-player-glass/-solid`, `10-queue-glass/-solid`, `13-settings-transparency`) y `--visual-artists`.
  - Android: `DesignQaTest` (01–15).
  - Web: specs de Playwright.

### Riesgos
- **Colores literales repartidos por todo el código**:
  - Web: ~314 líneas con hex en tres hojas de estilo, y el foco `#6ded9a` fijo.
  - Windows: 244 hex en `Views/*.cs`.
  - Android: ~180 referencias a `Ink/Muted/TextColor/Green/Surface/Raised`.
- **Tintes de álbum y artista pensados solo para fondo oscuro**: `album-tint.ts` y `artist-theme.ts`, más sus gemelos en C# y Kotlin.
  - **Propuesta**: en modo claro, esas páginas siguen oscuras y tintadas, como el reproductor expandido.
  - Solo cambian el fundido final (`main.css:1100`, al `bg` del tema), el verde (a `accent`) y el foco (a `focus`).
- **Oscuro forzado**:
  - Windows: `App.xaml.cs:33` y `MainWindow.Shell.cs:56`.
  - Web: `nuxt.config.ts:22,24` y la comprobación en `mobile.spec.ts:56`.
- **Arranque web**: el script de arranque no restaura la transparencia antes de pintar. Hay que restaurar tema, modo y transparencia juntos.
- **Windows usa dos órdenes de alfa** (`App.xaml` en `#AARRGGBB` y `Ui.Brush` en `#RRGGBBAA`). La paleta del tema guarda los colores como valores, no como cadenas.
- **Versiones de Android**:
  - El APK hereda la versión de `package.json`.
  - "Colores del sistema" necesita API 31 y el APK soporta desde 29, así que se oculta en API 29–30.
- **Linux** recibe los temas web sin trabajo extra.

## Decisiones

- **Modelo**: `tema × modo`.
  - Modo = Claro / Oscuro / Sistema. "Clásico" es solo oscuro.
  - Se guarda por dispositivo, no en el servidor.
- **Fuente única**: `shared/themes/*.json` con tokens semánticos por tema y modo.
  - Tokens: `bg, surface, raised, line, text, text-muted, accent, on-accent, accent-hover, focus, glass-tint, glass-blur, glass-border, shadow, frame-*`.
  - Contrato `tests/fixtures/themes-contract.json`, que leen Vitest, xUnit y un test unitario de Android.
- **Lila M3**: los esquemas claro y oscuro se generan una vez desde la semilla lila.
  - Herramientas: `@material/material-color-utilities` (dependencia de desarrollo) y `scripts/generate-themes.mjs`, que escribe constantes Kotlin.
  - "Colores del sistema" usa `dynamicLight/DarkColorScheme`.
- **Contraste**: un test exige WCAG AA (4,5:1 en texto, 3:1 en componentes) en reposo, hover y foco.
- **Glass en Lila Glass**: también en tarjetas y paneles. Con la transparencia desactivada o sin `backdrop-filter`, sólido.
- **No-objetivos del primer entregable**:
  - Otros colores.
  - Clay y brutalista.
  - El icono de la app.
  - Sincronizar el tema entre dispositivos.
  - Cambiar los contratos `albumTint`/`artistTheme`.

## Modelos disponibles (revisado el 2026-11-21)

**Claude** (herramienta Agent, parámetro `model`): `opus` = Opus 5.5, `sonnet` = Sonnet 5.5, `haiku` = Haiku 5.5, `fable` = Fable 5.2. Todos leen imágenes, usan las skills del proyecto con la herramienta Skill y escriben archivos.

**Gemini** (`agy` 1.5.14, `C:\Users\lelie\AppData\Local\agy\bin\agy.exe`; `agy models`):

| Modelo | Esfuerzos | Comprobado con una consulta de solo lectura |
|---|---|---|
| `gemini-4-neon-*` | low, medium, high, xhigh | Lee y escribe archivos, ejecuta comandos, lee imágenes y genera imágenes con el subagente integrado `image-generator`. |
| `gemini-4-argon-*` | low, medium, high | Mismas herramientas. Es el modelo que `agy` usa para su subagente "pro". |
| `gemini-4-hydrogen-*` | low, medium, high, xhigh | Mismas herramientas. Es el que ejecuta los planes en el modo Orchestrator de `agy`. |
| `gemini-3.8-flash-*` | low, medium, high | Mismas herramientas. Es el rápido (subagente "flash"). |

`agy` también ofrece Claude Opus/Sonnet 5.5 y GPT-OSS 120B, que no usaré (para Claude uso los subagentes nativos). **El changelog no compara la calidad de Neon e Hydrogen** (Argon queda fuera por decisión tuya). Por eso, en F0 los dos hacen la misma pantalla de prueba y elijo con los resultados delante, en vez de adivinar.

**GPT** (`codex-cli 0.171.0-alpha.13` en `C:\Program Files\WindowsApps\OpenAI.Codex_26.1117.4957.0_x64__2p2nqsd0c76g0\app\resources\codex.exe`; `codex debug models`). Todos aceptan texto e imagen y tienen esfuerzos de low a ultra:

| Modelo | Contexto | Descripción del catálogo |
|---|---|---|
| `gpt-6.2-astra` | 272k | El más capaz para código complejo y trabajo profesional. |
| `gpt-6.2-sol` | 500k | Rápido, el de uso general. Es el predeterminado en tu `config.toml`. |
| `gpt-6.1-terra` | 500k | Destaca en comprensión visual y uso del ordenador. |
| `gpt-6-luna` | 272k | Rápido y barato para tareas fáciles. |

La función `image_generation` está activada (`stable`) en tu Codex, así que puede generar imágenes. El catálogo no dice qué modelo de imagen usa. No hice una prueba real para no gastar tu cuota: es la primera llamada de F0.

## Agentes y modelo por tarea

| Agente | Modelo | Cómo se invoca | Skills obligatorias | Tareas |
|---|---|---|---|---|
| **Orquestador** (yo) | Claude **Opus 5.5** | esta sesión | `frontend-design`, `design:design-system`, `superpowers:writing-plans`, `superpowers:verification-before-completion` | Dirige las fases. Escribe el contrato de temas, la paleta y Personalización en Windows y el port de Lila Glass a Windows. Revisa e integra cada entrega y es el único que commitea. |
| **Claude · Web** | Claude **Haiku 5.5** | subagente `general-purpose`, `model: haiku` | `frontend-design`, `tailwind-design-system`, `nuxt` | Tokeniza CSS y componentes, y hace Personalización en web (store, arranque, metas). Recibe una lista exacta de qué literal va a qué token; el Revisor comprueba su diff. |
| **Gemini · Android** | **Gemini 4** (ganador de F0: `neon` o `hydrogen`), esfuerzo `xhigh` | `agy -p "$(cat prompt.md)" --model <ganador> --mode accept-edits --print-timeout 1500s`, con el repositorio como directorio de trabajo | lee y aplica `frontend-design` y `design-system` desde `scratchpad/skills-pack/` | Tokeniza Compose, hace Personalización en Android y porta Lila Glass a Android. **Elegí Gemini y no GPT Terra** porque Gemini tiene cuota completa y Terra ya lleva capturas y QA. Así Android no compite por la cuota de GPT. |
| **GPT · Capturas y QA** | **`gpt-6.1-terra`**, esfuerzo `high` | `codex exec -m gpt-6.1-terra --sandbox workspace-write -C E:\openfy`, con **Playwright** (`npx playwright` y el plugin de navegador de Codex) y **computer use** solo cuando haga falta (por ejemplo, interactuar con la ventana nativa de Windows o con el emulador de Android) | lee y aplica `accessibility-review`, `design-critique` y `frontend-design` desde `skills-pack/` | Capturas base y finales: Playwright en web (escritorio y 390 px), `Openfy.exe --visual-check`/`--visual-artists` aislados, `DesignQaTest` en Android y computer use para lo que esos comandos no cubran. Compara contra la base, audita contraste y hace la crítica y el QA visual. |
| **Claude · Revisor** | Claude **Opus 5.5** | subagente `general-purpose`, `model: opus` | `code-review`, `design:accessibility-review` | Revisa en frío el diff de cada fase antes de integrarlo, incluidos los de Haiku, Gemini y GPT. |
| **Gemini · Diseño** | **Gemini 4** (ganador de F0 entre `neon-high` e `hydrogen-high`; **Argon queda fuera**) | `agy -p "$(cat prompt.md)" --model <ganador> --mode accept-edits --print-timeout 1500s` | lee y aplica `frontend-design`, `tailwind-design-system` y `design-system` desde `scratchpad/skills-pack/` | Mockups HTML de Lila Glass e imágenes de concepto con `image-generator`. |
| **Gemini · CSS** | el mismo ganador de F0, esfuerzo `xhigh` | igual, con el repositorio como directorio de trabajo | igual | La capa CSS `lilac-glass.css` en web. Después reviso que no haya mojibake (`Ã`, `Â`, `â€`). |
| **GPT · Visual** | **`gpt-6.1-terra`**, esfuerzo `high` | `codex exec -m gpt-6.1-terra --sandbox read-only -i <png>… -o <out.md>` | lee y aplica `frontend-design`, `design-system` y `accessibility-review` desde `skills-pack/` | Imágenes de concepto de Lila Glass y de Lila M3 (función `image_generation`) y crítica de los mockups. |
| **GPT · Material 3** | **`gpt-6.2-sol`**, esfuerzo `high` | `codex exec -m gpt-6.2-sol -c model_reasoning_effort="high" --sandbox workspace-write -C E:\openfy` | lee y aplica `frontend-design` y la guía de Material 3 desde `skills-pack/` | Implementa Lila M3 y "Colores del sistema" en Android. |

**Cuota de GPT**: unas 9–11 llamadas en total. Sube respecto al plan anterior porque Terra hace ahora las capturas.
- 1 de prueba de imagen en F0.
- 1 de capturas base en F0.
- 1–2 de concepto y crítica en F1.
- 1 de comparación Clásico antes/después en F2.
- 1–2 de Material 3 en F5.
- 2 de capturas finales y QA en F6.
- 1 de reserva para correcciones.

**Reglas comunes**
- Cada prompt externo (Gemini o GPT) empieza ordenando leer las skills de `skills-pack/` y seguirlas. Sin esa lectura no se acepta la entrega.
- **Cada archivo tiene un solo escritor por fase** (ver la tabla de propiedad de cada fase).
- Después de cada entrega de Gemini busco mojibake (`Ã`, `Â`, `â€`) y lo corrijo.
- Ningún agente usa la biblioteca personal: siempre `OPENFY_DATA_DIR`, `--data-dir` y `--state-dir` temporales.
- Yo reviso cada diff antes de integrarlo. Los agentes no commitean.

## Fases del primer entregable

### F0 · Preparación (sin código de producto)
| Agente | Tarea | Entrega |
|---|---|---|
| Orquestador · Opus 5.5 | Guardar el diseño en `docs/superpowers/specs/2026-11-21-colorful-openfy-design.md` y el plan detallado con writing-plans. Armar `scratchpad/skills-pack/` con las skills de frontend y una guía de Material 3. | Spec, plan y skills-pack |
| Gemini 4 Neon e Hydrogen (`high`; Argon excluido) | **Prueba de modelos**: los dos reciben el mismo prompt y la misma pantalla (reproductor flotante de Lila Glass en oscuro, escritorio y teléfono), en HTML y como imagen con `image-generator`. Comparo la calidad visual, si respetaron los tokens y las skills, el contraste, el tiempo y los acentos. El ganador se queda con todas las tareas de Gemini (diseño, CSS y Android). | 2 pares de mockups y tabla comparativa |
| GPT · `gpt-6.1-terra` | **Prueba de imagen** (1 llamada): una imagen de concepto de esa misma pantalla, para confirmar que `image_generation` funciona en `codex exec`. Si no funciona, GPT solo critica y hace QA, y las imágenes las hace Gemini. | Imagen o diagnóstico |
| GPT · `gpt-6.1-terra` (Playwright y computer use) | Sacar las capturas **base** de Clásico: Playwright (escritorio y 390 px), `Openfy.exe --visual-check` y `--visual-artists` aislados, y `DesignQaTest`. | `scratchpad/baseline/{web,windows,android}` |

### F1 · Exploración visual → **Aprobación 1**
| Agente | Tarea | Entrega |
|---|---|---|
| Orquestador · Opus 5.5 | Proponer los tokens preliminares de Lila Glass claro y oscuro (a partir del lila de los logos, ~`#B5A6D6`) y la semilla de M3, con el contraste ya validado. | `lilac-glass.draft.json` |
| Gemini 4 (ganador de F0) | Mockups HTML con esos tokens, en modo claro y oscuro, escritorio y teléfono: Inicio, Biblioteca, álbum tintado, artista, reproductor flotante y mini, reproductor expandido con cola y letras, y Ajustes → Personalización (tarjetas de tema y selector de modo). Incluye hovers, foco y pulsado. | `scratchpad/mockups/*.html` y sus capturas |
| GPT · `gpt-6.1-terra` | Imágenes de concepto de Lila Glass (claro y oscuro) y de **Lila M3 en Android** (Inicio, reproductor, Ajustes y la opción "Colores del sistema"). Una crítica de los mockups de Gemini. | Imágenes y notas (1–2 llamadas) |
| Orquestador · Opus 5.5 | Publicar un artifact comparativo con todo. | Enlace para que elijas |

**Puerta**: no se implementa nada hasta que apruebes o ajustes. De esa elección salen los JSON finales.

### F2 · Tokenización sin cambio visual
| Agente | Archivos que posee | Tarea |
|---|---|---|
| Claude · Web · Haiku 5.5 | `app/assets/*.css`, `app/components/*.vue` (solo colores) | Pasar los literales a variables semánticas. `:root` queda como Clásico, y los respaldos de `--chrome-*` y `--glass-tint` leen esos tokens. |
| Gemini 4 · Android (ganador de F0) | `android/.../ui/Theme.kt` y las referencias en `ui/*.kt` | Pasar `Ink/Green/Muted…` a `OpenfyColors` mediante `CompositionLocal`. `CoverPalette`, `AlbumTint` y `ArtistTheme` no cambian. |
| Orquestador · Opus 5.5 | `desktop/Openfy.Core/ThemePalette.cs`, `Views/Ui.cs`, `MainWindow.Frame.cs`, `Shell/Artist/Player/TrackLists.cs`, `App.xaml` | Crear `ThemePalette` y derivar de ella los pinceles, `StateBrushes` y los recursos de `App.xaml`. |
| GPT · `gpt-6.1-terra` (Playwright y computer use) | — | Repetir las capturas base y comparar: **Clásico debe salir idéntico**. |

Las tres tokenizaciones corren en paralelo porque no comparten archivos.

### F3 · Contrato de temas y Personalización
| Agente | Archivos que posee | Tarea |
|---|---|---|
| Orquestador · Opus 5.5 | `shared/themes/*.json`, `shared/types/theme.ts`, `scripts/generate-themes.mjs`, `tests/fixtures/themes-contract.json`, `appearance-session.json`, tests en TS, C# y Kotlin | Escribir el contrato, generar M3 y los tests de contraste y paridad. Ampliar la exportación de sesión con `theme` y `themeMode`. |
| Claude · Web · Haiku 5.5 | `app/stores/appearance.ts`, `app/pages/[[...view]].vue` (sección), `nuxt.config.ts` (arranque y metas), `spa-loading-template.html` | Personalización justo después de «Tu biblioteca personal». `data-theme`/`data-mode`. El arranque restaura tema, modo y transparencia antes de pintar. `theme-color` y `color-scheme` siguen al tema. |
| Orquestador · Opus 5.5 | `Contracts.cs` (`Theme`, `ThemeMode`), `MainWindow.Settings.cs`, `App.xaml.cs`/`Shell.cs` (quitar el oscuro forzado) | Personalización en Windows, con cambio en caliente. |
| Gemini 4 · Android (ganador de F0) | `SettingsScreen.kt`, claves DataStore, `OpenfyApp.kt` (selección del tema) | Personalización en Android, antes de «Apariencia». |

### F4 · Lila Glass
| Agente | Archivos que posee | Tarea |
|---|---|---|
| Gemini 4 (ganador de F0) | `app/assets/themes/lilac-glass.css` (nuevo) | La capa `[data-theme="lilac-glass"]` en claro y oscuro, aplicando el mockup aprobado: cristal en marco, tarjetas y paneles, más hovers, foco, pulsado, interruptores, sliders, línea de tiempo, letras y diálogos, y el respaldo con `transparency-off`. |
| Orquestador · Opus 5.5 | Windows: paleta Lila y `GlassBrush` | Portar a Windows. |
| Gemini 4 · Android (ganador de F0) | `ui/theme/LilacGlass.kt` (nuevo) | Portar a Android: desenfoque en API 31+ y translúcido sólido en API 29–30. |
| Orquestador + Claude · Revisor (Opus 5.5) | — | Revisar cada diff, sobre todo el encaje con las páginas de álbum y artista tintadas. |

### F5 · Lila Material 3 (Android)
| Agente | Archivos que posee | Tarea |
|---|---|---|
| GPT · `gpt-6.2-sol` (high) | `ui/theme/LilacMaterial.kt` (nuevo) y la rama M3 de los componentes | Esquemas claro y oscuro generados en F3, componentes M3 de serie (`NavigationBar`, `Switch`, botones, formas) y "Colores del sistema" con `dynamic*ColorScheme` en API 31+ (1–2 llamadas). |
| Orquestador + Claude · Revisor (Opus 5.5) | — | Revisar, compilar en Gradle, pasar los tests unitarios y corregir. |

### F6 · QA, versión y **Aprobación 2**
| Agente | Tarea |
|---|---|
| GPT · `gpt-6.1-terra` (Playwright y computer use) | Capturas finales: 3 plataformas × (Clásico, Lila Glass claro, Lila Glass oscuro), más Lila M3 claro y oscuro y "Colores del sistema" en Android. Auditoría con `design:accessibility-review`. |
| GPT · `gpt-6.1-terra` | QA visual sobre esas capturas: contraste, coherencia y defectos (1 llamada). |
| Orquestador · Opus 5.5 | Corregir lo que salga. Subir `package.json` 0.6.4 → **0.7.0** y añadir la entrada "Colorful Openfy" en `shared/release-notes.json`. Actualizar `docs/general/design.md`, `docs/general/appearance.md` y `docs/platforms/windows/native-design-parity.md`. Correr la verificación completa. Publicar un artifact con las capturas reales para tu aprobación antes del siguiente color. |

## Verificación

- **Web**: `npm test`, `npm run typecheck`, `npm run build` (con el servidor parado) y `npm run test:e2e`.
  - Nuevo `personalization.spec.ts`: cambio de tema, persistencia, sin destello al arrancar, claro y oscuro, `transparency-off`. Corre en chromium y mobile-webkit.
  - Ajustar `mobile.spec.ts:56` para que `color-scheme` siga al tema.
- **Windows**: `dotnet test desktop/Openfy.Tests -c Release`, y `--visual-check` / `--visual-artists` aislados con `OPENFY_MOTION_ART=off`.
- **Android**: tests unitarios, más `DesignQaTest` y `UiSmokeTest` por tema y modo.
- **Fase 0**: Clásico idéntico a las capturas base.
- **Instalación**: el app instalado solo se actualiza con `scripts/package-desktop.ps1` cuando lo pidas.
- **Pendiente honesto**: la revisión en un iPhone físico no se puede afirmar desde WebKit emulado.
