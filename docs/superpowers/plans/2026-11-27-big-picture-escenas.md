# Tipos de Big Picture · Fase 1 «Escenas» · Plan de orquestación

> **Categoría:** Plan de implementación · General (Big Picture) | **Plataformas:** Web/PWA, Windows, Android | **Tipo:** Plan de ejecución por fases | **Estado:** Aprobado (B0 en curso) | **Spec relacionada:** [2026-11-27-big-picture-escenas-design.md](../specs/2026-11-27-big-picture-escenas-design.md)

## Contexto

Big Picture tiene hoy un único diseño: portada y letra sincronizada en `cover`/`split`/`stacked`, con fondo ambiental reactivo (Windows `PlayerWindow.BigPicture.cs` + `Graphics/ReactiveSurface.cs`; web `ImmersivePlayer.vue` + `app/lib/ambient-gl.ts`; Android `ui/MobileBigPicture.kt` + `AmbientArtwork.kt`). No existe el concepto de «tipo» o estilo. El dueño quiere varios tipos de Big Picture. El primer entregable es el diseño del monitor del video de referencia (`SaveInta…mp4`, 12 s), que llamaremos **«Escenas»**:

- **Escena generativa a pantalla completa que cambia por sección de la canción.** El video muestra tres:
  1. **Aurora:** cielo de aurora verde y violeta sobre un mar de curvas topográficas.
  2. **Relieve:** terreno 3D de puntos y líneas, con viñeta magenta.
  3. **Contornos:** líneas paralelas en escala de grises que fluyen y se deforman.
- **Tipografía cinética palabra a palabra,** en una pila vertical: la palabra anterior pequeña y atenuada arriba, la palabra cantada enorme y en negrita pesada, y la siguiente pequeña abajo. Cada palabra recibe una variante de estilo: relleno de color, caja de resaltado, estrella como prefijo o acento de color. Las palabras entran con un movimiento corto.

**Decisiones del dueño (2026-11-27):**
- F1 = el diseño del monitor (escenas + pila).
- **Tres plataformas** desde F1: Web/PWA, Windows y Android.
- Las letras con tiempo solo por verso **interpolan palabras.**
- El tipo se elige con un **ajuste «Estilo de Big Picture» en Personalización** (por dispositivo), más un botón para alternar dentro del reproductor.

**Fases futuras** (fuera de F1, que solo deja la infraestructura de tipos lista para ellas): «Palabra», la variante del portátil (fondo desenfocado de portada con una sola palabra en 3D), y otros tipos.

## Arquitectura

### Contrato compartido nuevo

Una sola regla en tres gemelos, fijada por `tests/fixtures/kinetic-lyrics-contract.json`, que cargan Vitest, xUnit y JUnit de Android:

- **Gemelos:**
  - `shared/utils/kinetic.ts`
  - `desktop/Openfy.Core/Kinetic.cs`
  - `android/.../lyrics/Kinetic.kt` (junto a `Lyricsfile.kt`, que ya replica `activeLyricsWord`)
- **`bigPictureStyle`:** `'classic' | 'scenes'`. Si el valor es desconocido, se usa `classic` (compatibilidad con estados antiguos).
- **`interpolateWords(line, nextLineTime)`:** si el verso no trae `words`, reparte la duración del verso (`end` o el siguiente verso, con tope) entre sus tokens según el peso por caracteres, con un mínimo de 120 ms por palabra. Si trae `words` reales, los respeta. Se reutilizan `checkWordTiming` y `activeLyricsWord` de `shared/utils/lyrics.ts`.
- **`kineticStack(lines, t)`:** devuelve `{ prev, current, next, progress, lineIndex, wordIndex }`. La pila cruza el límite entre versos. Si el hueco hasta el siguiente verso supera 3,5 s, la pila queda vacía.
- **`wordStyle(trackId, lineIndex, wordIndex)`:** asigna la variante de forma determinista con un hash estable (FNV-1a, sin `Math.random`). Las variantes son `plain`, `box`, `star` y `accent`. `box` no se repite en dos palabras seguidas.
- **`sceneAt(lines, t, trackId)`:** devuelve `{ scene, section }`.
  - Una sección empieza al inicio del tema, tras un hueco de 3,5 s o más entre versos, o cada 8 versos.
  - La escena es `aurora`, `relief` o `contours`, rotando a partir de un desplazamiento derivado del `trackId`.
  - Sin letra sincronizada se usa la escena 0 fija.
- **Tiempos de transición:** entrada de palabra en 180 ms, fundido de escena en 1200 ms. Viven en `BIG_PICTURE_SCENES` / `Immersive.Scenes`, junto a `BIG_PICTURE`.

### Render por plataforma

- **Shaders:**
  - Las tres escenas son shaders de pantalla completa, sin geometría 3D real: un ray-march y un height-field en un único pase.
  - Hay tres gemelos: GLSL web en `app/lib/scenes-gl.ts`, HLSL Windows en `Graphics/SceneSurface.cs`, que reutiliza el device y la swap chain de `ReactiveSurface`, y AGSL Android.
  - Uniforms comunes: tiempo, `bass`/`mid`/`high`, tinte derivado de la portada (con la gradación de `shared/utils/ambient.ts` ↔ `Ambient.cs`), `sceneFrom`/`sceneTo`/`mix`.
- **Reactividad al audio:**
  - Web: `app/lib/audio-reactivity.ts`.
  - Windows: `Audio/AudioAnalyzer.cs`.
  - Android no tiene analizador y `Visualizer` exige el permiso RECORD_AUDIO, así que **el pulso se deriva de los inicios de palabra** del contrato. No se pide ningún permiso.
- **Android API 29–32:** sin AGSL. Usa el degradado de respaldo que ya existe en `AmbientArtwork.kt`, con la pila tipográfica completa encima.
- **Tipografía:**
  - Una fuente OFL pesada y redondeada, empaquetada. Se elige en la Puerta 1; si encaja, se reutiliza la de Lila Clay.
  - Web: DOM y CSS sobre el canvas.
  - Windows: Composition con `CanvasComposition`, con el mismo patrón sin fugas de `LyricGlow`.
  - Android: Compose `Text`.
- **Sin letra sincronizada:** la escena va de fondo y encima se coloca el diseño portada actual (`bigPictureLyrics`), con el dock intacto.
- **Movimiento reducido o efectos desactivados:** la escena queda en un fotograma fijo y las palabras cambian con un fundido simple.
- **Lo que no cambia:** dock, reposo, «A continuación» y expansión siguen igual en ambos tipos. En «Escenas», la región de la tarjeta se compone sobre el shader de escena.

### Ajuste

| Plataforma | Dónde se guarda | Dónde se elige |
|---|---|---|
| Web | `app/stores/appearance.ts`: `bigPictureStyle`, localStorage `openfy-big-picture-style` | Personalización |
| Windows | Sesión de apariencia nativa, compatible con archivos de sesión antiguos | Personalización |
| Android | DataStore existente de apariencia | Personalización |

En las tres plataformas, el botón de alternar va en la barra superior de Big Picture.

## Fases y reparto (skill `orquestacion-agentes`)

El trabajo se hace en esta worktree (`claude/big-picture-agent-orchestration-2ef185`). Se fusiona `dev` antes de B2, B3 y B4. Los prompts y logs van en `output/colorful-qa/big-picture-scenes/prompts/`. Un escritor por archivo y fase. Los commits los hace solo el Orquestador.

| Fase | Trabajo | Agente |
|---|---|---|
| **B0 · Spec y contrato** | Escribir `docs/superpowers/specs/2026-11-27-big-picture-escenas-design.md` (diseño anterior y fotogramas de referencia) y la fixture `kinetic-lyrics-contract.json` con casos: palabras reales, interpolación, hueco, cruce de verso, secciones y estilos | Orquestador (Opus); Haiku extrae datos (fuentes OFL disponibles, DataStore Android, sesión de apariencia nativa) |
| **B1 · Mockups (Puerta 1)** | Prototipo HTML+WebGL autónomo con las 3 escenas y la pila a 1920×1080, 1280×800 y teléfono horizontal; 3 candidatas de fuente | Gemini 4 Neon xhigh |
| | Fotogramas de concepto y comparativa con el video, crítica visual | GPT terra (high) |
| | Validación de contraste AA de la pila sobre cada escena | Haiku |
| **Puerta 1** | El dueño elige fuente, paletas de escena y variantes de estilo (`AskUserQuestion`, con recomendación primero) | Dueño |
| **B2 · Contrato + Web** | `kinetic.ts` con Vitest, ajuste en store y Personalización, `scenes-gl.ts`, componente `BigPictureScenes.vue` montado en `ImmersivePlayer.vue` según el estilo, spec e2e `big-picture-scenes.spec.ts` (chromium + mobile-webkit) | Orquestador: contrato e integración. Gemini Neon: GLSL y CSS de la pila. Haiku: ajuste, store y textos |
| **B3 · Windows** | `Kinetic.cs` con xUnit sobre la fixture, `SceneSurface.cs` (gemelo HLSL), capa tipográfica, ajuste, ampliación de `--big-picture-check` con `--big-picture-style scenes` | Orquestador (Opus); de respaldo, GPT sol si se complica |
| **B4 · Android** | `Kinetic.kt` con JUnit sobre la fixture, escena AGSL con respaldo en API 29–32, pila Compose en `MobileBigPicture.kt`, ajuste | Gemini Neon xhigh (Compose/AGSL); GPT sol si se complica |
| **B5 · QA y revisión** | Capturas reales en las 3 plataformas, QA visual | GPT terra |
| | Revisor en frío con `code-review` y `design:accessibility-review`, en paralelo | Opus |
| | Una sola ronda de correcciones al agente original | Agente original |
| **Puerta 2** | Artifact con capturas reales de web, Windows y Android | Dueño |
| **B6 · Cierre** | Documentación: sección «Tipos» en `docs/general/big-picture.md`, `windows-native.md`, `native-design-parity.md`. Subida de versión (propuesta 0.8.0, se confirma en la Puerta 2) con entrada en `shared/release-notes.json`. Commits por plataforma | Orquestador; Haiku para la documentación |

**Reglas que se aplican en todas las fases:**
- Después de cada entrega de Gemini se busca mojibake: `grep -rn "Ã\|Â\|â€"`.
- Cada prompt externo incluye el Paso 0 de skills, el alcance de escritura exacto, rutas absolutas y el Node privado de `.openfy-runtime.json`.
- Respaldo según la skill: dos fallos seguidos pasan la tarea a Sonnet, luego a terra y luego a Neon, y se anota en las notas de ejecución del plan.

## Archivos críticos

- **Nuevos:**
  - `shared/utils/kinetic.ts`
  - `desktop/Openfy.Core/Kinetic.cs`
  - `android/.../lyrics/Kinetic.kt`
  - `tests/fixtures/kinetic-lyrics-contract.json`
  - `app/lib/scenes-gl.ts`
  - `app/components/BigPictureScenes.vue`
  - `desktop/Openfy.Windows/Graphics/SceneSurface.cs`
  - `tests/e2e/big-picture-scenes.spec.ts`
- **Se modifican:**
  - `shared/utils/immersive.ts` y `Immersive.cs` (constantes)
  - `app/components/ImmersivePlayer.vue`
  - `app/stores/appearance.ts`
  - la página de Personalización
  - `PlayerWindow.BigPicture.cs`
  - `ReactiveSurface.cs` (compartir device y swap chain)
  - `App.xaml.cs` (flag de check)
  - `MobileBigPicture.kt`
  - `AmbientArtwork.kt`
- **Se reutiliza:**
  - `activeLyricsWord` / `checkWordTiming` (`shared/utils/lyrics.ts`)
  - `RenderPolicy.ActiveLyricsWord`
  - `audioBands()`
  - `AudioAnalyzer.At()`
  - gradación de `ambient.ts`
  - patrón `CanvasComposition` de `LyricGlow`
  - `bigPictureLyrics` para el caso sin letra

## Verificación

- **Contrato:**
  - `npx vitest run tests/unit/kinetic.test.ts`
  - `dotnet test desktop/Openfy.Tests --filter "FullyQualifiedName~Kinetic"`
  - JUnit de Android sobre la misma fixture.
- **Web:** `npm run typecheck`, `npm test`, `npm run build` y luego `npx playwright test tests/e2e/big-picture-scenes.spec.ts big-picture.spec.ts immersive.spec.ts`. Se usa el Node privado.
- **Lo que debe cubrir el e2e:**
  - el ajuste persiste
  - pila prev/actual/siguiente con palabras reales e interpoladas
  - cambio de escena por sección
  - sin letra: portada sobre escena
  - movimiento reducido
  - el clásico no cambia
- **Windows aislado:**
  ```powershell
  Openfy.exe --workspace <worktree> --state-dir <tmp> --data-dir <tmp> --port <libre> --visual-players <dir> --visual-fixtures <dir> --big-picture-check --big-picture-style scenes
  ```
  Además, el benchmark `--benchmark-mode animated` de 20 s, con memoria estable.
- **Android:** emulador según `docs/platforms/android/android-emulators.md`, en `Pixel_7_Pro` (AGSL) y `Openfy_API29` (respaldo). Al terminar, el emulador queda en Clásico.
- **Rendimiento:** 60 fps sostenidos con la escena activa en iGPU (web y Windows) y en Pixel 7.
- **Visual:** capturas a 1920×1080, 1280×800 y teléfono horizontal, comparadas con los fotogramas del video en la Puerta 2.
- **Biblioteca personal:** nunca se toca; siempre `OPENFY_DATA_DIR` temporal y puertos propios.

## Notas de ejecución

- **B0 (2026-11-27):**
  - Contrato en `shared/utils/kinetic.ts`, `tests/fixtures/kinetic-lyrics-contract.json` (generado por `scripts/create-kinetic-contract.mts`) y `tests/unit/kinetic.test.ts` (7 pruebas aprobadas).
  - Desviaciones respecto al plan:
    - Las constantes viven en `BIG_PICTURE_SCENES` dentro de `kinetic.ts`, no en `immersive.ts`, para que el contrato quede en un solo módulo.
    - Sin letra, la escena es la del desplazamiento del tema, no la escena 0 fija.
    - `wordStyle` se calcula dentro de `kineticWords`, porque la regla de no repetir `box` depende de la palabra anterior.
  - Haiku confirmó tres hechos:
    - El repositorio no empaqueta ninguna fuente pesada (solo Inter en Android), así que la fuente se decide en la Puerta 1.
    - El ajuste va en `DesktopSettings` (`Contracts.cs:67`) y en `ThemePicker.cs:16` en Windows, en el DataStore `openfy` y `SettingsScreen.kt` en Android, y en `appearance.ts` en web.
    - Android ya carga fixtures desde `tests/fixtures` (`build.gradle.kts:50`, `ContractTests.kt:41`).
- **B1 (2026-11-27), relevo de mockups:**
  - Gemini Neon xhigh trabajó 27 min y entregó el prototipo, las fuentes y una auditoría aprobada.
  - Después ajustó los shaders y se quedó sin cuota (`RESOURCE_EXHAUSTED`, 429) mientras repetía las capturas, así que esas capturas ya no corresponden a los shaders actuales.
  - Por la instrucción de cuota, la tarea pasa a GPT 6.2 Sol (high) con el mismo prompt y el estado en que quedó (`prompts/mockups-sol-prompt.md`).
- **B1 (2026-11-27), entrega:**
  - GPT 6.2 Sol terminó en 13 min: 94 capturas y 3 comparaciones, con `render-audit.json` aprobado. Contraste mínimo: 7,18:1 en la palabra actual, 3,22:1 en las vecinas.
  - **Puerta 1 aprobada:** Nunito Black, palabra al ~20 % de la altura, texto oscuro en las cajas y paletas del video con viñeta y acento desde la portada (ver la spec).
  - Las vecinas suben a AA 4,5:1, a propuesta de la QA.
  - Gemini sigue sin cuota, así que la ronda única de correcciones la hace Sol.
- **B1 (2026-11-27), ronda única de correcciones (Sol, 22 min):**
  - 45 capturas, con `render-audit.json` aprobado y sin solapes.
  - Contraste mínimo: 4,84:1 en la palabra actual, 4,77:1 en las vecinas y 13,86:1 en el texto de la caja.
  - La palabra actual mide el 20,3 % de la altura a 1920×1080, el 20,1 % a 1280×800 y el 22,1 % a 844×390.
  - Hallazgo del Orquestador: con portadas apagadas el acento queda gris. Pasa a la spec como requisito («Acento con saturación mínima») para B2, sin abrir otra ronda de mockups.
  - Los mockups de referencia para B2–B4 están en `output/colorful-qa/big-picture-scenes/mockups/`: `lib/scenes.glsl.mjs` contiene el GLSL que se va a portar.
- **B2 (2026-11-27), web:**
  - **Orquestador:**
    - ajuste `bigPictureStyle` (`openfy-big-picture-style`) con textos es-MX/en-US;
    - selector en Ajustes → «Reproducción y apariencia», junto a Portadas animadas, en lugar de la pantalla de temas: ahí viven los ajustes del reproductor;
    - botón «Cambiar estilo de Big Picture» con icono `scenes` (Sparkles);
    - integración en `ImmersivePlayer.vue`: con letra sincronizada se ocultan portada, título y columna, y el fondo ambiental queda en pausa bajo la escena;
    - `tests/e2e/big-picture-scenes.spec.ts`.
  - **GPT 6.2 Sol (Gemini sin cuota):** `app/lib/scenes-gl.ts`, `app/lib/scenes-palette.ts`, `app/components/BigPictureScenes.vue`, el bloque «Escenas» al final de `main.css` y Nunito Black en `public/fonts/` con su OFL. Agotó la cuota de GPT durante su propia verificación final, así que la verificación la hizo el Orquestador.
  - **Verificación:**
    - `nuxi typecheck` y `nuxi build` correctos;
    - Vitest: 382/383; el único fallo es `branding.test.ts` por CRLF en los iconos de la worktree, ajeno a B2;
    - `big-picture-scenes.spec.ts`: 7/7, y 21/21 con `--repeat-each=3`;
    - regresiones `big-picture.spec.ts` e `immersive.spec.ts` aprobadas en Chromium y WebKit móvil.
  - **Ajuste a las pruebas:** dos fallos iniciales al ejecutar todo junto venían del reposo de 4 s, que deja la barra de posición `inert`. La spec ahora mueve el ratón antes de buscar.
  - **Pendiente:** las pruebas de Escenas son solo de escritorio; Big Picture en teléfono (PWA horizontal) queda para B5.
  - **Entorno:** la worktree usa su propio `node_modules` (`npm ci`), porque el enlace a `E:\openfy\node_modules` rompía el prerender.
- **B3 (2026-11-27), Windows:**
  - **Orquestador:**
    - `Openfy.Core/Kinetic.cs`, con `KineticTests` sobre la fixture (6/6);
    - `DesktopSettings.BigPictureStyle` (un valor desconocido vuelve a `classic`) y selector en Ajustes → «Reproducción y apariencia»;
    - botón con icono `scenes` en la cabecera de la pantalla completa;
    - `Graphics/ScenesPalette.cs`, gemelo de `scenes-palette.ts`;
    - modo escena en `ReactiveSurface`: mismo dispositivo y swap chain, otro pixel shader y límite de 1080p;
    - `Views/PlayerWindow.Scenes.cs`: la pila en XAML con Nunito Black (`Assets/Fonts`, TTF compartido con Android), entrada por Composition y ocultación de las vistas de portada, título y mini progreso de la capa de presentación;
    - nueva comprobación `--scenes-check`.
  - **Subagente Sonnet:** `Graphics/SceneShader.cs`, la traducción HLSL de `SCENES_FRAGMENT`, compilada con fxc ps_5_0 y vs_5_0.
  - **Verificación:**
    - `dotnet test Openfy.Tests`: 208/208;
    - `--scenes-check` aislado aprobado: palabra a 286 px de fuente a 1080p, cambio de escena por sección y vuelta a Clásico con `split`;
    - `--big-picture-check --big-picture-followup` aprobado, sin regresiones en el clásico.
  - **Correcciones durante la verificación:**
    - colapsar los huecos detenía la capa de presentación; ahora solo se ocultan las vistas;
    - el modo escena ya no depende de que el shader esté compilado cuando se activa;
    - la entrada ya no anima la opacidad, que dejaba la caja semitransparente en la captura.
  - **Entorno:** la worktree necesita `.openfy-runtime.json`, copiado desde `E:\openfy` (ignorado por git).
- **B4 (2026-11-27), Android (Gemini Neon xhigh, 16 min):**
  - `lyrics/Kinetic.kt`, `ui/BigPictureScenes.kt` (AGSL en API 33+ y degradado de respaldo), `MobileBigPicture.kt`, `SettingsScreen.kt`, `res/font/nunito_black.ttf`, `third-party/Nunito-OFL.txt` y `KineticContractTest`.
  - **Verificación del agente:** Gradle 78/78 y `assembleDebug`. El Orquestador confirmó `KineticContractTest` 8/8.
  - **Desvíos aceptados:** estrella dibujada como vector y licencia en `android/third-party`.
  - **Fuera de su alcance, aplicado por el Orquestador:** `scripts/build-android-provider.mjs` añade la OFL de Nunito al `NOTICE.txt`.
  - **Pendiente:** QA en emulador (B5).
- **B5 (2026-11-27), QA y revisión:**
  - **Revisión en frío (Opus):** sin errores graves, con 13 hallazgos.
    - **Corregidos por el Orquestador en Windows (`ea3493f`):**
      - vecinas al 90 %;
      - sombreado que cubre las tres palabras;
      - verso para lectores de pantalla;
      - render detenido con la ventana oculta;
      - fundido de 120 ms con movimiento reducido;
      - estado del botón;
      - estrella;
      - escenas sin fundido en pausa.
    - **Corregido por Gemini en Android:** la recomposición de toda la pantalla en cada frame, con lecturas diferidas y `derivedStateOf` sin `progress`. Gradle 78/78 y `assembleDebug`, verificados por el Orquestador.
    - **Requisito para la Puerta 2:** con letra, Escenas oculta título, artista, favorito y mini progreso.
    - **Notas sin corregir:** reglas de movimiento distintas por plataforma; la fixture no cubre espacios Unicode ni letras astrales; etiqueta y `aria-pressed` del botón web.
  - **QA visual de GPT terra:** bloqueada por su entorno (`helper_unknown_error`), sin capturas. Los emuladores 5554 y 5558 ya estaban encendidos y no se tocaron: pueden ser de otra sesión.
  - **Teléfono PWA:** `big-picture-scenes.spec.ts` añade horizontal y girado en vertical (WebKit, 2/2). En el WebKit headless de Playwright la escena `relief` no dibuja el terreno; en Chromium con viewport de teléfono sí. Queda pendiente comprobarlo en un iPhone físico.
- **Coordinación de merges (2026-11-28, sesión «Coordinación de merges a Dev»):**
  - Big Picture Escenas comparte la **0.8.0** con el ecualizador, en una sola entrada de Novedades que añade el coordinador. Esta rama no hace bump ni toca `shared/release-notes.json`.
  - Orden: Lila Minimal 0.7.4 (con Clay v2) → ecualizador → Big Picture.
  - Antes de entregar, fusionar `integracion/dev-local` (`E:\openfy-integracion`) en la rama después del commit de Clay v2, y resolver aquí los conflictos: `app/pages/[[...view]].vue`, `ImmersivePlayer.vue`, `Contracts.cs`, `MainWindow.Settings.cs`, `SettingsScreen.kt`, `scripts/build-android-provider.mjs` y locales.
  - Entregar con la Puerta 2 aprobada, el hash y los tests. Sin push, PR ni release.
- **B5 (2026-11-28), línea compacta y QA en Android:**
  - **Gemini Neon** implementó la línea compacta (`ScenesCompactSongBlock` en `MobileBigPicture.kt`). Agotó su hora porque los emuladores estaban ocupados por scripts de QA de otras sesiones (`m3-android.ps1`, `i4-android-run.ps1`).
  - **Capturas** en `qa/android/` (Pixel 7 Pro, API 37, AGSL): fila de Ajustes, Escenas aurora con dock y en reposo con mini progreso.
  - **Solape detectado por el Orquestador:** la palabra siguiente quedaba sobre el título con el dock visible. Se baja el límite de la palabra actual del 52 % al 42 % del área. Gradle 78/78 y `assembleDebug`; **sin nueva captura en dispositivo**, porque el emulador se apagó y el otro estaba en uso.
  - **Pendiente:** Gemini no devolvió el estilo a Clásico en `emulator-5558` antes de que se apagara. El APK de depuración de esta rama quedó instalado allí con `bigPictureStyle=scenes`. Tampoco hay capturas en API 29 (sin AGSL).
- **Puerta 2 (2026-11-28):** el dueño decidió la línea compacta **centrada en las tres plataformas**. Android cambia de `BottomStart` a `BottomCenter` en `ScenesCompactSongBlock` (Gradle 78/78, sin captura en dispositivo).
- **Integración (2026-11-28), Puerta 2 aprobada por el dueño:**
  - Fusionada `integracion/dev-local` (`442e73e`: `dev` con Lila Clay v2 I3, Lila Minimal 0.7.4 y ecualizador 0.8.0).
  - **Conflictos resueltos:**
    - `app/pages/[[...view]].vue`: se conservan `EqualizerSettings` y la fila «Estilo de Big Picture».
    - `Openfy.Windows.csproj`: `Assets\Fonts\*`, también al publicar, con Rubik y Nunito.
    - `scripts/build-android-provider.mjs`: avisos OFL de Nunito y Rubik.
    - `BigPictureScenes.vue` importa `audioBands` desde `audio-graph.ts`, el nombre que le dio el ecualizador.
  - **Verificación tras el merge:**
    - typecheck correcto;
    - Vitest 441/442 (solo `branding.test.ts` por CRLF de la worktree);
    - build web;
    - e2e de Escenas, Big Picture e inmersivo en Chromium y WebKit: 46 aprobadas, 40 omitidas por plataforma;
    - .NET 256/256 y compilación de Windows;
    - `--scenes-check` y `--big-picture-check --big-picture-followup` aprobados;
    - Android Gradle 124/124 y `assembleDebug`.
  - Sin bump ni cambios en `release-notes.json`: los añade el coordinador en la 0.8.0.
