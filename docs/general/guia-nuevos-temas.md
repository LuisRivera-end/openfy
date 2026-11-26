# Guía para nuevos temas y diseños

> **Categoría:** General · Temas | **Plataformas:** Web/PWA, Windows, Android | **Tipo:** Guía de implementación y QA | **Estado:** Vigente (0.7.1) | **Código:** `shared/themes/`, `shared/types/theme.ts`, `app/assets/themes/`, `desktop/Openfy.Core/Themes.cs`, `android/.../ui/Theme.kt`

Este documento recoge cómo se hizo **Colorful Openfy 0.7.0** (el lote lila: Lila Glass y Lila Material 3) para repetir el método con otros colores o filosofías visuales (gris minimalista, amarillo clay, azul brutalista…). La referencia técnica del sistema de temas está en [Temas](themes.md); aquí están el proceso, los puntos que hay que tocar y los errores que ya se pagaron una vez.

## 1. Qué hay ya construido

- **Modelo `tema × modo`.** Modo = Claro, Oscuro o Sistema. Clásico sigue siendo el predeterminado y desde la 0.7.1 incluye modos Claro, Oscuro y Sistema. El tema se guarda por dispositivo; no se sincroniza.
- **Capacidad de superficie (`surface`).** `ThemeSurface = 'liquid' | 'material' | 'brutalist' | 'clay' | 'minimal'` en `shared/types/theme.ts` separa los temas de cristal líquido (`classic.json` y `lilac-glass.json` definen `"surface": "liquid"`) de los demás. Solo los temas `"liquid"` activan la gota Liquid Glass y los reflejos especulares (`isLiquidTheme()` en Web, `Themes.IsLiquid()` en Windows y `OpenfyTheme.isLiquid` en Android); los futuros temas (`brutalist`, `clay`, `minimal`) quedan aislados automáticamente (ver [Animaciones de interfaz (Motion UI)](motion-ui.md)).
- **Fuente única de tokens.**
  - `shared/themes/<id>.json` contiene `surface`, los tokens semánticos por modo y una `seed` para Material.
  - `npm run themes` genera `app/assets/themes.css` y `android/.../ui/ThemesGenerated.kt`. `--check` falla si están desactualizados.
  - `Openfy.Core` incrusta todos los JSON de esa carpeta (`Openfy.Core.csproj`, `EmbeddedResource`).
- **Las tres plataformas leen los tokens.**
  - Web: variables CSS.
  - Windows: `ThemePalette` y `ThemeResources`.
  - Android: `OpenfyColors`, `OpenfyTheme.colors` y `resolveTheme`.
- **Ajustes → Personalización existe en las tres plataformas.** Hay tarjetas de tema, tarjetas «Próximamente» y un selector de modo.
- **Zonas de color fijo, que ningún tema toca.**
  - Páginas de álbum y artista teñidas.
  - Reproductor ampliado.
  - Big Picture.
  - Ventanas de reproductor de Windows.
  - Fondos ambientales.

  Solo el marco que las rodea sigue al tema.

## 2. Lista de puntos para registrar un tema nuevo

Sustituye `<id>` por el identificador (por ejemplo `gray-minimal`).

| Plataforma | Archivo | Qué cambiar |
|---|---|---|
| Común | `shared/themes/<id>.json` | Tokens `dark` y `light` (copia la forma de `lilac-glass.json`). `modes`, `surface` (`'liquid' \| 'material' \| 'brutalist' \| 'clay' \| 'minimal'`), `seed`, `name`, `philosophy`. |
| Común | `shared/types/theme.ts`, `shared/utils/themes.ts` | Añadir el id al tipo `ThemeId` y el import a `THEMES`. `isLiquidTheme()` lee `surface === 'liquid'`. |
| Común | `npm run themes` | Regenera `themes.css` y `ThemesGenerated.kt`. Nunca se editan a mano. |
| Web | `nuxt.config.ts` | El script de arranque compara el tema en `<head>`: añade el id, su resolución de modo, su `theme-color` de cada modo y fija `root.dataset.surface = 'liquid'` **solo** si `surface === 'liquid'` (deja intacto `data-motion-ui`). Añade la capa al array `css` después de `main.css`. |
| Web | `app/spa-loading-template.html` | Fondo y colores del cargador para cada modo del tema. |
| Web | `app/assets/themes/<id>.css` (nuevo) | La capa visual, con todo bajo `:root[data-theme="<id>"]`. Clásico no puede cambiar. |
| Web | `app/pages/[[...view]].vue` | Tarjeta del tema. Una tarjeta «Próximamente» menos (`personalization.spec.ts` cuenta 2). |
| Windows | Assets y `.csproj` | Si el logotipo cambia de color: PNG nuevos y una entrada `Content` en `Openfy.Windows.csproj`. `MainWindow.Shell.cs` elige el logotipo según el tema. |
| Windows | `Views/ThemePicker.cs` | Tarjeta del tema. Desde la 0.7.1 se aplica en vivo reconstruyendo la ventana principal («Reiniciar ahora» queda como respaldo si falla). |
| Windows | Vistas con `Ui.Themed` / `Themes.IsLiquid` | `Ui.Themed` hoy significa «no es Clásico». Si el tema nuevo no es de cristal, crea un predicado propio (por ejemplo `Ui.Glass`) y fija un `surface` distinto de `"liquid"` para que `Themes.IsLiquid()` / `MotionUi.IsLiquid` omitan reflejos especulares. |
| Android | `ui/Theme.kt` | Constante del id, `normalizeTheme` y la rama de `resolveTheme` (fija `liquid = false` si no usa cristal líquido para propagar `OpenfyTheme.isLiquid` / `LocalOpenfyLiquid` y `MotionUiConfig.isLiquid`). |
| Android | `ui/ThemePicker.kt` | Entrada en `themeOptions` y su miniatura. |
| Android | Predicados de estilo | `isLilacGlass(colors)` solo es cierto para las dos paletas Lila Glass; `OpenfyTheme.isLiquid` controla las capacidades Liquid Glass de Motion UI. Cada filosofía nueva necesita su propio predicado (`isClay`, `isBrutalist`…) y nunca debe reutilizar `!= ClassicColors`. |
| Tests | `tests/unit/themes.test.ts`, `desktop/Openfy.Tests/ThemesTests.cs`, `android/.../ThemesTest.kt` | Paridad, contraste AA (4,5:1 texto, 3:1 iconos y bordes), normalización del id nuevo y resultado esperado de `isLiquidTheme` / `Themes.IsLiquid` / `liquid`. |
| Tests | `tests/e2e/personalization.spec.ts` | Colores de fondo esperados (`paints()`), metas `theme-color` y número de tarjetas «Próximamente». |
| Versión | `package.json`, `shared/release-notes.json` | Subida de versión y su entrada de Novedades (las pruebas la exigen). |
| Docs | `docs/general/themes.md` | Fila en la tabla de temas, valor de `surface` y notas por plataforma. |

Un tema **solo de Android** con Material 3 (como Lila Material 3) no necesita JSON propio. Basta con la `seed` de un JSON existente, una constante en `Theme.kt` y su rama en `resolveTheme` (`materialOpenfyColors(scheme, dark)`, `material = true` y `liquid = false`). Web y Windows no lo ven.

## 3. Proceso por fases

Cada fase termina con revisión, verificación y commits por plataforma en `dev`. Las dos puertas de aprobación las decide el dueño del proyecto.

| Fase | Qué se hace | Resultado del lote lila |
|---|---|---|
| **F0 Preparación** | Spec y plan; paquete de skills (`frontend-design`, `design-system`, `accessibility-review`, guía de Material 3); prueba de modelos; capturas base de Clásico. | Neon ganó a Hydrogen en calidad de diseño, aunque tardó más (unos 18 min frente a 5). Las capturas base sirvieron hasta el final. |
| **F1 Exploración → Aprobación 1** | Tokens preliminares con contraste validado. Mockups HTML claro/oscuro, escritorio/teléfono (Inicio, Biblioteca, álbum, artista, reproductores, Personalización). Imágenes de concepto de Material 3. Crítica de los mockups. Artifact comparativo. | Aprobado con correcciones. La crítica dejó 7 puntos: dos eran errores del mockup y cinco pasaron a requisitos (borde y sombra del cristal claro, anillo de foco, barra de fila activa, icono «Próximamente»…). |
| **F2 Tokenización** | Sustituir literales por tokens sin cambio visual en las tres plataformas, en paralelo, porque no comparten archivos. | Clásico idéntico, comprobado píxel a píxel. |
| **F3 Contrato y Personalización** | JSON, generador, tests de contraste y paridad, Personalización, arranque sin destello, sesiones con `theme`/`themeMode`. | El tema funciona en todas partes con la paleta, todavía sin estilo propio. |
| **F4 Capa visual** | La filosofía del tema: cristal, tarjetas, foco, estados. Revisión en frío por plataforma. | Ver notas de ejecución del plan F4. |
| **F5 Variante exclusiva** | Material 3 y «Colores del sistema» en Android. | Ver notas del plan F5. |
| **F6 QA, versión → Aprobación 2** | Capturas finales y QA visual, corrección de hallazgos, versión y Novedades, docs, verificación completa, artifact con capturas reales. | Dos fallos de contraste corregidos antes de aprobar. |

Planes y notas de ejecución: `docs/superpowers/specs/2026-11-21-colorful-openfy-design.md` y `docs/superpowers/plans/2026-11-22-colorful-openfy-f3/f4/f5-*.md`.

## 4. Agentes y cómo se invocaron

| Rol | Modelo | Invocación |
|---|---|---|
| Orquestador | Claude Opus 5.5 | Esta sesión. Contrato, Windows, integración, revisión de cada diff y todos los commits. |
| Web (tokenización y Personalización) | Claude Haiku 5.5 | Subagente con una lista exacta de literal → token. |
| Diseño, CSS, Android | Gemini 4 Neon (`xhigh`; Argon excluido) | `agy -p "$(cat prompt.md)" --model gemini-4-neon-xhigh --mode accept-edits --add-dir <skills> --print-timeout 3600s`, **desde Bash**. Windows PowerShell 5.1 rompe los prompts largos. |
| Capturas, QA visual, imágenes | GPT `gpt-6.1-terra` (high) | `codex exec -m gpt-6.1-terra --sandbox workspace-write -c sandbox_workspace_write.network_access=true --add-dir <scratchpad> --add-dir E:/openfy/output -C E:/openfy -o last-message.md "<prompt>"` |
| Material 3 | GPT `gpt-6.2-sol` (high) | Igual que el anterior, con `-m gpt-6.2-sol -c model_reasoning_effort="high"`. Puede compilar con Gradle si se le da `--add-dir` a `~/.gradle` y `~/.android`. |
| Revisor | Claude Opus 5.5 | Subagente en frío por fase, con las skills `code-review` y `design:accessibility-review`. |

`codex.exe` no está en el PATH: la carpeta sale de `(Get-AppxPackage OpenAI.Codex).InstallLocation` + `\app\resources\codex.exe`.

Reglas que funcionaron:
- Cada prompt externo empieza ordenando leer las skills y termina pidiendo citar dos reglas aplicadas de cada una.
- Un solo escritor por archivo y fase.
- Los agentes no hacen commits y no tocan el índice de git.
- Después de cada entrega de Gemini, buscar mojibake (`Ã`, `Â`, `â€`).
- Los prompts nombran los archivos de trabajo ajeno sin confirmar que no deben tocarse.

## 5. Herramientas de captura y comparación

Las herramientas están en `output/colorful-qa/toolkit/` (fuera de git):
- `review/`: los scripts;
- `baseline/tmp/`: la biblioteca sintética y los audios de prueba;
- `skills-pack/`: las skills que leen los agentes externos;
- `prompts/`: los prompts y lanzadores de F4–F6, que sirven como plantilla.

Los scripts escriben sus capturas en `toolkit/captures/<nombre>/`. Si se van a mantener, conviene pasarlos a `scripts/qa/`.

- **Web:** `review/capture-web-theme.ps1` levanta `.output` en el puerto 4193 con una copia de la biblioteca sintética de la base y captura 20 pantallas a 1440 × 900 y 390 × 844. El tema se elige con `OF_THEME` y `OF_MODE`.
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

## 6. Verificación antes de cerrar

1. `npm test`, `npm run typecheck` y `node scripts/generate-themes.mjs --check`.
2. `dotnet test desktop/Openfy.Tests -c Release`.
3. Android: `gradlew :app:testDebugUnitTest :app:assembleDebug :app:assembleDebugAndroidTest`.
4. `npm run build` y el e2e completo, que tarda unos 17 min. Si un test falla, repítelo con `--repeat-each` y compáralo con HEAD en un worktree antes de culpar al tema.
5. Clásico comparado píxel a píxel en las tres plataformas.
6. Capturas del tema nuevo en cada modo y plataforma, revisadas a ojo, con el contraste medido en los casos dudosos.
7. Empaquetado e instalación, solo cuando el dueño lo pida: `scripts/package-desktop.ps1`. Ejecútalo con `powershell -File … *> log`; un `2>&1` en PowerShell 5.1 convierte los avisos de nuxt en error.

## 7. Lecciones aprendidas

- **Páginas teñidas en modo claro.** Siguen oscuras, así que el acento claro del tema queda ilegible encima (unos 2,2:1).
  - En web, dentro de `.album-page`/`.artist-page` se usa la familia de acento del modo oscuro.
  - En Windows, el botón Reproducir de álbum usa `Themes.Get(tema, "dark")`.
  - El texto de esas páginas es fijo (`#f4f4f5`) y no `--on-accent`, que dentro de ellas es oscuro.
- **Windows tiñe el marco entero en las páginas de álbum y artista**, porque la página no tiene lienzo propio. En un tema claro, todo el marco toma el color de la portada.
  - El texto del marco usa `frameText`/`frameWhite`.
  - El panel de cola y letras es sólido en los temas claros.
  - Es una diferencia aceptada respecto a la web.
- **Predicados por igualdad de paleta.** `colors != ClassicColors` como sinónimo de «tema de cristal» se rompió al llegar Material 3. Cada filosofía debe tener su predicado exacto.
- **Capacidad de superficie (`surface`).** Desde la 0.7.1, declarar `"surface"` en `shared/themes/*.json` (`"liquid"` en Clásico y Lila Glass; distinto en `material`, `brutalist`, `clay`, `minimal`) evita que los futuros temas hereden la gota Liquid Glass y los reflejos especulares de [Animaciones de interfaz (Motion UI)](motion-ui.md).
- **Rendimiento en Android.** Los fondos con degradado usan `drawWithCache`, y los desplazamientos se leen en la fase de dibujo (lambda con `floatValue`), no en la composición.
- **Atmósfera web.** Es una capa `position: fixed` (`.app-shell::before`) y no `background-attachment: fixed`, que repinta en cada scroll. No pongas `backdrop-filter` en elementos que no lo necesitan.
- **Selectores amplios.** Una regla `.active` sin ámbito pintó de acento elementos ajenos. Delimita siempre los selectores de la capa del tema.
- **Arranque sin destello.**
  - Web: el script de `<head>` restaura tema, modo y transparencia antes de pintar.
  - Android: `MainActivity` usa el mismo `resolveTheme` que `OpenfyApp`.
  - Windows: aplica el tema al iniciar.
- **Anillos de foco dentro de `Card`/`Surface` en Compose.** El recorte los oculta: dibújalos hacia dentro (`offset = (-2).dp`) o fuera del recorte.
- **Texto grande a 360 dp.** Usa guiones en español (`Hyphens.Auto` con `LocaleList("es")`). En Material 3, el selector de modo pasa a una lista de opciones con `fontScale >= 1.5`.
- **Trabajo ajeno sin confirmar en el árbol.** Prepara solo tus cambios: construye «HEAD + tus ediciones», guárdalo con `git hash-object -w --no-filters` en LF y añádelo con `git update-index --cacheinfo`. Nunca descartes ni confirmes lo ajeno sin permiso.
- **Comprobación nativa de Big Picture con escritorio remoto.** `--big-picture-check` cuenta fotogramas de `CompositionTarget.Rendering`. Por escritorio remoto o con la pantalla inactiva puede fallar con «No hubo fotogramas de entrada» aunque el código esté bien. Repítela con la pantalla activa.

## 8. Pendiente del lote lila

- Revisión en un iPhone físico (barra de estado y cristal).
- Cambio de fondo de pantalla con la app abierta (Colores del sistema).
- Un dispositivo real con Android 10 u 11.
- Capturas automáticas de álbum, artista y reproductor ampliado en Android: `DesignQaTest` no las genera.
- Deuda técnica:
  - Generar `glassBorder`, `glassShadow`, `tile`, `accentSoft` y un token `accentOnTint` en lugar de los literales de `LilacGlass.kt` y del bloque CSS de páginas teñidas.
  - ~~Un recurso de marca lila para la web, en lugar del filtro `hue-rotate`.~~ **Resuelto en 0.7.2** con `shared/branding/logos.json` y `npm run icons` (ver [branding.md](branding.md)): al añadir un nuevo color oficial en el futuro, regístralo en `shared/branding/logos.json`, ejecuta `npm run icons` y añade su `<activity-alias>` en `AndroidManifest.xml`; no coloques variantes oficiales dentro de «Personalizado».

## 9. Material de referencia

- Capturas finales y QA: `output/colorful-qa/f6/` (`qa.md` y una carpeta por plataforma y variante).
- Página de aprobación con capturas: https://claude.ai/artifact/Xjv2VAEToLHgrJcc6a4HBR (privada).
- Mockups y conceptos aprobados en F1: `output/colorful-qa/mockups/`.
  - `dark-*` y `light-*`: capturas de los mockups HTML.
  - `gpt/`: imágenes de concepto, entre ellas las de Material 3.
  - `critique/critique.md`: la crítica.
- Herramientas, biblioteca sintética, skills y prompts: `output/colorful-qa/toolkit/`.
- Capturas Android de todas las rondas: `output/colorful-qa/android/`.

`output/` está fuera de git. Si esta carpeta se borra, las capturas y herramientas se pierden; la guía y los planes en `docs/` siguen siendo válidos.
