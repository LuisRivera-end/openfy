# Animaciones de interfaz (Motion UI)

> **Categoría:** General · Diseño visual y movimiento | **Plataformas:** Web/PWA, Windows, Android | **Tipo:** Arquitectura, referencia y QA | **Estado:** Vigente (0.8.1) | **Código:** `app/assets/motion-ui*.css`, `app/lib/motion.ts`, `app/composables/useLiquidDroplet.ts`, `desktop/Openfy.Windows/Views/Motion/`, `android/.../ui/MotionUi.kt`, `shared/themes/`

Motion UI dota a Openfy de transiciones físicas, píldoras de selección deslizantes, respuesta táctil, háptica y reflejos Liquid Glass en Web/PWA, Windows y Android, utilizando exclusivamente las APIs nativas de cada plataforma sin dependencias externas en tiempo de ejecución. El registro de ejecución por fases y sus resultados completos figuran en [Plan de ejecución · Motion UI](../superpowers/plans/2026-11-25-motion-ui.md).

## Desambiguación de controles en Ajustes

Bajo **Ajustes → Reproducción y apariencia**, las tres opciones de movimiento son independientes para evitar ambigüedades:

| Interruptor | Clave i18n / estado | Etiqueta (`es-MX` / `en-US`) | Qué controla | Referencia |
|---|---|---|---|---|
| **Animaciones de interfaz** | `settings.playbackAndAppearance.uiMotion` (`motionUi`) | «Animaciones de interfaz» / «Interface animations» | Transiciones de pantallas, controles, píldoras deslizantes, gota Liquid Glass, microinteracciones táctiles y háptica | Este documento |
| **Movimiento ambiental** | `settings.playbackAndAppearance.ambientMotion` (`effects`) | «Movimiento ambiental» / «Ambient motion» | Fondos reactivos WebGL2 / Direct3D / AGSL del reproductor ampliado y movimiento de cabeceras | [Dirección visual](design.md) |
| **Portadas animadas** | `settings.playbackAndAppearance.motionArt` (`motionArt`) | «Portadas animadas» / «Animated artwork» | Vídeos editoriales en bucle de Apple Music en álbumes, cabeceras de artista y reproductor | [Portadas animadas](../system/motion-art.md) |

Desactivar **Animaciones de interfaz** no apaga los fondos ambientales ni las portadas animadas, y viceversa.

## Contrato multiplataforma y persistencia por dispositivo

### Regla de accesibilidad reactiva

Las tres plataformas evalúan en tiempo real:

```text
effectiveMotionUi = motionUi && !osReducedMotion
```

La preferencia guardada del usuario (`motionUi`) **nunca se sobrescribe** cuando el sistema operativo activa o desactiva la reducción de movimiento: al restablecer la configuración del sistema, la preferencia del usuario vuelve a aplicarse automáticamente.

| Plataforma | Señal de movimiento reducido del SO | Evaluación reactiva en vivo |
|---|---|---|
| **Web / PWA** | `matchMedia('(prefers-reduced-motion: reduce)')` | `app/stores/appearance.ts` (`systemReducedMotionQuery`) actualiza `<html data-motion-ui="on"\|"off">` de forma síncrona; las hojas `app/assets/motion-ui.css` y `app/assets/motion-ui-mobile.css` restringen además sus reglas con `@media (prefers-reduced-motion: no-preference)`. |
| **Windows** | `WindowsIntegration.AnimationsEnabled` y evento `WindowsIntegration.AnimationsEnabledChanged` | `MotionUi.RichMotion` (`BaseMotion && (activeModel?.Settings.MotionUi ?? true)`) en `desktop/Openfy.Windows/Views/Motion/MotionUi.cs`, propagado mediante `MotionUi.Changed`. |
| **Android** | `Settings.Global.ANIMATOR_DURATION_SCALE` observado con `ContentObserver` + `ValueAnimator.areAnimatorsEnabled()` | `rememberReducedMotion()` y `LocalReducedMotion` en `android/.../ui/AmbientBackground.kt`, combinados en `MotionUiConfig.active` (`userEnabled && !reducedMotion`) vía `LocalMotionUiConfig` (`android/.../ui/MotionUi.kt`) y `LocalOpenfyMotionUi` (`android/.../ui/Theme.kt`). |

### Persistencia por dispositivo y contrato de sesión v1

Al igual que los temas, **Animaciones de interfaz** es una preferencia por dispositivo (no se sincroniza entre clientes ni se almacena en SQLite):

- **Web / PWA:** clave `localStorage['openfy-motion-ui']` (`'on'` o `'off'`, activa por defecto cuando no vale `'off'`, con respaldo seguro en memoria ante `SecurityError`). El script previo al primer pintado en `nuxt.config.ts` fija `<html data-motion-ui="on"|"off">` antes de la hidratación.
- **Windows:** propiedad `DesktopSettings.MotionUi` (`bool`, predeterminada `true`) persistida de forma atómica en `settings.json` (`desktop/Openfy.Core/Contracts.cs`).
- **Android:** clave DataStore `booleanPreferencesKey("motionUi")` (`MotionUi` en `android/.../ui/SettingsScreen.kt`, predeterminada `true`).
- **Contrato de intercambio de sesión v1:** la exportación e importación de sesión entre Web y Windows (`version: 1`) mantiene intacto el bloque `preferences` de tres claves (`effects`, `theme`, `themeMode`; sin `newDesign`), verificado en `app/stores/player.ts` y `desktop/Openfy.Windows/App.AppearanceTest.cs` (`exportedPreferences.Count == 3`).

## Capacidad de superficie (`surface`) e indicador deslizante por tema

Para distinguir los efectos ópticos propios del cristal líquido de las demás filosofías visuales sin acoplarlos a comparaciones de colores o identificadores individuales, el contrato de temas define el campo opcional `surface`:

- **Definición JSON:** `shared/themes/classic.json` y `shared/themes/lilac-glass.json` declaran `"surface": "liquid"`; `shared/themes/lilac-clay.json` declara `"surface": "clay"` y `shared/themes/lilac-minimal.json`, `"surface": "minimal"`.
- **Tipos y helpers compartidos (Web / PWA):** `ThemeSurface = 'liquid' | 'material' | 'brutalist' | 'clay' | 'minimal'` en `shared/types/theme.ts`; `isLiquidTheme()` e `isMinimalTheme()` en `shared/utils/themes.ts`. El atributo `<html data-surface="liquid">` es **exclusivo** de los temas `"liquid"` (fijado antes de pintar en `nuxt.config.ts` y actualizado en vivo por `app/stores/appearance.ts`): **Clay y Minimal siguen omitiendo `data-surface` en `<html>`**.
- **Windows:** `Themes.IsLiquid()` en `desktop/Openfy.Core/Themes.cs` (comparación sin distinción de mayúsculas sobre `Surface == "liquid"`, con respaldo a `classic` para identificadores desconocidos), expuesto en `MotionUi.IsLiquid`.
- **Android:** `ResolvedTheme.liquid` y `OpenfyTheme.isLiquid` (`LocalOpenfyLiquid`) en `android/.../ui/Theme.kt` (`true` para `classic` y `lilac-glass`; `false` para `lilac-clay`, `lilac-minimal` y `lilac-material`), propagados a `MotionUiConfig.isLiquid`.

Aunque `<html data-surface="liquid">` y los reflejos especulares líquidos (`v-specular`, `MotionSpecular`) siguen reservados exclusivamente a los temas `"liquid"`, el **indicador deslizante de la barra inferior** ya no es exclusivo de `"surface": "liquid"` y ahora se adapta a la superficie de cada tema en Web/PWA, Windows (en lo aplicable: `MotionSelectionPill` y entrada escalonada) y Android:

| Superficie (`surface`) | Indicador deslizante de barra inferior | Reglas y aislamiento por filosofía |
|---|---|---|
| **`liquid`** (`classic`, `lilac-glass`) | Cápsula de gota de cristal esmerilado con lente, borde y destello especular (`data-surface="liquid"`, `data-droplet-variant="liquid"`). | Mantiene `v-specular` en Web/PWA, `MotionSpecular` en Windows y los reflejos líquidos en Android. |
| **`clay`** (`lilac-clay`) | Hueco de arcilla modelada deslizante (`--lc-well-slim` en Web/PWA / `ClayTier.Well` en Android, `data-droplet-variant="clay"`). | Sin lente de cristal ni borde/destello especular; `<html data-surface>` permanece ausente. |
| **`minimal`** (`lilac-minimal`) | Barra de acento deslizante de `2 px` (`underline`, `data-droplet-variant="minimal"`). | Conserva las supresiones CSS estáticas intencionales de Minimal (elevación de tarjetas al pasar el cursor y *heart pop*) y elimina omisiones artificiales de Motion UI en las tres plataformas; `<html data-surface>` permanece ausente. |

Ver [Temas (Colorful Openfy)](themes.md) y [Guía para nuevos temas y diseños](guia-nuevos-temas.md).

## Mapa de los tres motores nativos

| Plataforma | Módulos principales | Estrategia técnica y detalle por plataforma |
|---|---|---|
| **Web / PWA** | `app/assets/motion-ui.css` (21 640 B / 4 306 B gzip), `app/assets/motion-ui-mobile.css` (14 432 B / 2 698 B gzip), `app/lib/motion.ts` (4 286 B / 1 693 B gzip), `app/composables/useMotionUi.ts` (8 476 B / 2 629 B gzip), `app/composables/useLiquidDroplet.ts` (12 249 B / 3 518 B gzip), `app/composables/useMiniPlayerGesture.ts` (6 671 B / 2 016 B gzip), `app/components/MotionToast.vue`, `app/components/MobileTabBar.vue` | Cero dependencias externas. Resortes CSS `linear()` (`--spring-snappy`, `--spring-bouncy`, `--spring-gentle`), WAAPI FLIP (`flipIndicatorPill`, `morphCoverClone`), directiva `v-specular` acotada a 1 `rAF` bajo `effectiveMotionUi && isLiquid`, HUD `MotionToast`, indicador deslizante en `MobileTabBar.vue` adaptado por superficie (`liquid` con lente y `--spec-x`, `clay` con hueco `--lc-well-slim`, `minimal` con barra `2 px` `underline` manteniendo supresiones estáticas de tarjeta/corazón) y gesto bidireccional del minirreproductor. Detalle móvil e iOS en [Experiencia móvil](../platforms/web-pwa/mobile-ux.md). |
| **Windows (WinUI 3)** | `desktop/Openfy.Windows/Views/Motion/` (`MotionUi.cs`, `MotionTokens.cs`, `MotionSpecular.cs`, `MotionSelectionPill.cs`) + `Ui.ReleaseTree` en `desktop/Openfy.Windows/Views/Ui.cs` | Ejecución exclusiva en el hilo compositor DWM mediante Composition API (nunca `XAML *Transition`). Estado por elemento en `MotionUi.AttachmentProperty` resistente al reciclado de wrappers CsWinRT; resortes nativos en `MotionTokens`; foco especular GPU vía `GetPointerPositionPropertySet` bajo `RichMotion && IsLiquid`; píldora `MotionSelectionPill` y entrada escalonada activas también en `clay` y `minimal` (sin omisiones artificiales por tema); letras Big Picture en XAML ClearType directo (`UpdateLyricsDepth` + `LyricLineButton` + `CenterIsLeft` en `SetLyricEmphasis`) y limpieza determinista con `MotionUi.TrackRelease` y `Ui.ReleaseTree`. Detalle en [Openfy nativo para Windows 11](../platforms/windows/windows-native.md) y [Fidelidad visual](../platforms/windows/native-design-parity.md). |
| **Android (Compose)** | `android/.../ui/MotionUi.kt`, `android/.../ui/MotionModifiers.kt`, `android/.../ui/MotionIcons.kt` | Curvas de resorte `OpenfyMotionSpecs` (`fastSpatial`/`defaultSpatial`/`slowSpatial` y `fastEffects`/`defaultEffects`/`slowEffects`), `MotionUiConfig`, `PlayerSharedTransition`, `MotionPressScaleNode` sobre `Modifier.Node`, háptica en `MotionHaptics` (`CLOCK_TICK`, `CONFIRM`, `LONG_PRESS`, `GESTURE_THRESHOLD_ACTIVATE`), `ChoreographerFrameTicker` (paso de 28 ms con pausa automática fuera de `Lifecycle.State.STARTED`), indicador deslizante de barra inferior adaptado por superficie (`liquid`, `clay` con `ClayTier.Well`, `minimal` con barra de acento `2 dp` y sin omisiones artificiales de Motion UI), `motionShimmer`, `motionStaggeredEntrance` (tope 6 elementos) e iconos en fase de dibujo (`MotionPlayPauseIcon`, `MotionFavoriteIcon`, `MotionEqualizer`). Detalle en [Openfy nativo para Android](../platforms/android/android-native.md). |

## Separación Fase 2 (correcciones permanentes) vs Fase 3 (Motion UI activable)

Para evitar que correcciones de estabilidad, accesibilidad o rendimiento dependan de una preferencia visual, el trabajo se dividió estrictamente en dos capas:

### Fase 2 — Correcciones permanentes (siempre activas)

Se mantienen operativas incluso con **Animaciones de interfaz** desactivado o con movimiento reducido del sistema operativo:

- **Web / PWA:** cierres simétricos con limpieza de temporizadores y restauración de foco en diálogos y hojas móviles (`AppDialog.vue`); eliminación de `backdrop-filter` anidado en el popover compacto de volumen mediante `Teleport to="body"` (`PlayerBar.vue`); tope de 60 FPS en escritorio para el renderizado WebGL2 ambiental en `app/lib/ambient-gl.ts` (conservando el tope de 30 FPS de `PHONE_AMBIENT` en táctiles); bloqueo de eje, detección de scroll interior, velocidad de liberación y limpieza en `app/composables/useGestures.ts`; y compatibilidad con el gesto Atrás nativo de iOS.
- **Windows:** corrección de 7 cierres asimétricos, 6 condiciones de carrera (`race conditions`), preservación de 8 estados visuales (`VisualStateManager` comprobado en `MainWindow.SectionsCheck.cs`) y endurecimiento del ciclo de vida y suscripciones en `ReactiveSurface.cs`.
- **Android:** corrección de la colisión visual entre la barra de navegación y el `MiniPlayer`; cierre ordenado de hojas modales invocando `sheetState.hide()` antes de `dismiss()` (`Sheets.kt`); eliminación de recomposición innecesaria en Big Picture (`MobileBigPicture.kt`); gestión de overlays en ventana y retorno progresivo mediante `PredictiveBackHandler` (`OpenfyApp.kt`, `FullPlayer.kt`, `SettingsScreen.kt`, `SpotifyImportScreen.kt`); y paridad completa de cadenas `es-MX` / `en-US` (`shared/locales/` y `android/.../assets/locales/`).

### Fase 3 — Capa Motion UI (activable y desactivable)

Agrupa toda la coreografía expresiva supeditada a `effectiveMotionUi` (y, en el caso de la lente/destello especular Liquid Glass y `v-specular` / `MotionSpecular`, además a `"surface": "liquid"`): resortes CSS/WAAPI, indicador deslizante de barra inferior adaptado por superficie (`liquid`, `clay` y `minimal`), píldoras deslizantes, `MotionToast`, `MotionSpecular`, `MotionSelectionPill`, `MotionPressScaleNode`, `MotionHaptics`, `MotionPlayPauseIcon`, `MotionFavoriteIcon`, `MotionEqualizer` y `PlayerSharedTransition`.

## Verificación QA Fase 3 y artefactos empaquetados

Todas las comprobaciones automatizadas y en emulador se ejecutaron sobre compilaciones aisladas y bibliotecas sintéticas temporales (sin tocar la biblioteca personal):

| Ámbito | Verificaciones ejecutadas y resultados | Artefactos / notas |
|---|---|---|
| **Web / PWA** (Node `v22.22.3`) | `node scripts/generate-themes.mjs --check`: correcto.<br>`vitest` (`npm test`): **34/34** archivos, **357/357** pruebas.<br>`nuxt typecheck`: **0** errores.<br>`npm run build`: correcto.<br>Playwright E2E: **303 passed, 0 failed, 59 skipped** sobre **362** totales (**162/162** `chromium`, **141/141** `mobile-webkit`, **13/13** en `tests/e2e/motion-ui.spec.ts`). | Motor CSS+TS sin dependencias externas. |
| **Windows** | Barrido Fase 3 (`0.7.1+1795597648`): `--smoke-test` (`MotionUi=true`: `retainedOldWindows: 0`, `handleDelta: 2`, `threadDelta: 2`, `privateDeltaMiB: 10.83`; `MotionUi=false`: `privateDeltaMiB: 11.16`), `--visual-check` (**31/31** ON/OFF), `--big-picture-check`, `--motion-check` (**236** fotogramas) y `--sections-check` (**6.24–7.00 ms**).<br>Post-ajuste ClearType / Big Picture (`0.7.1+1795600558`): `Openfy.Tests` (**191/191**), compilación `Openfy.Windows` Release (`x64`: **0** advertencias, **0** errores), `--big-picture-check --big-picture-followup` y `scripts/package-desktop.ps1` (`--startup-check` e instalación sin fallos en `native.jsonl`). | Instalación local verificada: **0.7.1+1795600558**.<br>Instalador: `output/desktop/Openfy-Setup-0.7.1-1795600558-x64.exe` (228 207 909 bytes, SHA-256 `ccbd2980826937968efa06340d88086cfb98943e575e262beb3006d722a17dc0`). |
| **Android** | `:app:testDebugUnitTest`: **56/56** pruebas.<br>`:app:lintDebug`: **0** errores.<br>Emulador `Pixel_7_Pro` (`API 37`): `NativeSmokeTest`, `ProviderThreadingTest`, `UiSmokeTest`, `ArtistExitQaTest` (**6/6** pasadas, **4** gated). | `WallpaperSmokeTest` se omitió en la corrida final porque aserta la etiqueta `"Fondo animado de Openfy"` en español sobre un emulador configurado en `en-US`.<br>APK Release firmado: `output/android/0.7.1-1795595754-release-f7120e84/Openfy-0.7.1-1795595754-release.apk` (8.94 MiB / 9 374 699 bytes, `apksigner` v2 RSA 4096 + `zipalign` 16 KiB, SHA-256 `d74aaa239a78b873b26d624e7d5570318240868327b52f0fc0ff98bfd01b49d1`). |

### Validación física pendiente

Las pruebas en WebKit emulado y en el emulador `Pixel_7_Pro` (`API 37`) no sustituyen la aceptación física en dispositivos reales:

- **iPhone físico con iOS 27:** convivencia real con el gesto Atrás de Safari, fluidez 60/120 Hz y comportamiento térmico de la gota Liquid Glass, háptica y barra de estado (ver [Validación física en iPhone](../platforms/web-pwa/iphone-validation.md)).
- **Teléfono Android ARM64 físico:** respuesta háptica real (`MotionHaptics`), comportamiento en pantallas de 90/120 Hz, `PredictiveBackHandler` gestual y uso prolongado (ver [Validación de Android nativo](../platforms/android/android-validation.md)).
