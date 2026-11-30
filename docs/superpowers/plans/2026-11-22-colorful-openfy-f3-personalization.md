# Colorful Openfy 0.7.0 · F3 Theme Contract and Personalización Implementation Plan

> **Categoría:** Plan de implementación · General (Temas 0.7.0) | **Plataformas:** Web/PWA, Windows, Android | **Estado:** Completado (F3)

> **For agentic workers:** executed by the agents assigned in the spec: Orquestador Opus 5.5 (contract, generator, Windows), Claude Haiku 5.5 (web), Gemini 4 Neon xhigh (Android), Claude Opus 5.5 reviewer. Steps use checkbox (`- [ ]`) syntax.

**Goal:** the person picks a theme (Clásico or Lila Glass) and a mode (Claro / Oscuro / Sistema) in Ajustes → Personalización on web/PWA, Windows and Android; the choice is saved per device and recolors the app through the F2 tokens.

**Architecture:** one source of truth in `shared/themes/*.json`. `scripts/generate-themes.mjs` turns it into a CSS layer for the web and a Kotlin file for Android, and computes the Lilac Material 3 schemes from the seed; Windows embeds the JSON in `Openfy.Core` and builds `ThemePalette` from it. A Vitest contract test checks AA contrast for every theme and mode and that the generated files are current; xUnit and an Android unit test check their platform reads the same values.

**Tech Stack:** JSON, Node script, `@material/material-color-utilities` (dev dependency), CSS custom properties, Pinia + localStorage, `DesktopSettings` + `settings.json`, DataStore Preferences, Compose `CompositionLocal`.

**Spec:** `docs/superpowers/specs/2026-11-21-colorful-openfy-design.md`; F2 notes in `docs/superpowers/plans/2026-11-22-colorful-openfy-f2-tokens.md` ("Execution notes").

## Global Constraints

- Clásico stays the default and stays pixel-identical (F2 baselines). Clásico is dark only; its Modo control is disabled with the note "Clásico solo tiene modo oscuro".
- Persistence per device, never on the server. Web keys `openfy-theme` (`classic` | `lilac-glass`) and `openfy-theme-mode` (`system` | `light` | `dark`); Windows `DesktopSettings.Theme` / `ThemeMode`; Android DataStore `theme` / `themeMode`. Unknown or missing values fall back to `classic` / `system` (old settings files and sessions keep loading).
- Ids and Spanish names: `classic` "Clásico" (philosophy "Minimalista"), `lilac-glass` "Lila Glass" (philosophy "Cristal"). Placeholders "Próximamente" are disabled, not focusable as actions, `aria-disabled="true"`.
- Album/artist tinted pages, the immersive player, Big Picture, ambient backgrounds and motion art keep their fixed colors in every theme (spec decision); only the frame around them follows the theme.
- Lila Glass glass rules from `tokens/lilac-glass.json` (approved): text-bearing glass at 86 % dark / 80 % light, light glass always with border and shadow, 2 px focus ring with 2 px offset, transparency off uses `glassSolid`.
- AA contrast (4.5:1 text, 3:1 controls/focus) is enforced by test, not by eye.
- Settings order: "Personalización" right after "Tu biblioteca personal" (web, Windows), before "Apariencia" (Android). `tests/e2e/mobile.spec.ts:201-206` must still pass.
- Agents do not commit; one writer per file; grep `Ã|Â|â€` after Gemini.

## Theme file format (`shared/themes/<id>.json`)

```json
{
  "id": "lilac-glass", "name": "Lila Glass", "philosophy": "Cristal", "modes": ["dark", "light"],
  "seed": "#B5A6D6",
  "tokens": { "dark": { "bg": "#110E18", "...": "..." }, "light": { "...": "..." } },
  "platforms": { "web": { "dark": { "textSubtle": "#8F8F99" } }, "windows": { }, "android": { } }
}
```
- Token names are the shared camelCase vocabulary: the Windows `ThemePalette` properties (F2) plus `onText`, `glassBorder`, `glassShadow`, `danger`. Web uses kebab-case (`textMuted` → `--text-muted`).
- `platforms.<p>.<mode>` overrides a token for one platform (Clásico keeps web `textSubtle #8F8F99` and web `frameBackground #1C1C1F` vs native `#9999A2` / `#101012`).
- Colors are `#RRGGBB` or `#RRGGBBAA` (alpha last); shadows are CSS-like strings.

## Review Focus

- Theme flash on load: the web boot script must set `data-theme`, `data-mode` and `transparency-off` before first paint (PWA cold start on iPhone included); Windows applies the palette before the first window; Android before the first frame.
- "Sistema" mode following the OS while the app is open (`matchMedia` change, Windows `UISettings.ColorValuesChanged`, Android configuration change).
- Switching back to Clásico restores exactly the F2 baseline (no stale light values).
- Session import/export with and without the new fields (`appearance-session.json`).
- Tinted pages in Lila light mode: page stays dark-tinted, frame light, no seam where the fade meets the frame.

---

### Task 1: Theme contract and generator (Orquestador)

**Files:** Create `shared/themes/classic.json`, `shared/themes/lilac-glass.json`, `shared/types/theme.ts`, `shared/utils/themes.ts`, `scripts/generate-themes.mjs`, `app/assets/themes.css` (generated), `android/app/src/main/java/app/openfy/android/ui/ThemesGenerated.kt` (generated), `tests/unit/themes.test.ts`, `desktop/Openfy.Core/Themes.cs`, `desktop/Openfy.Tests/ThemesTests.cs`. Modify `desktop/Openfy.Core/Openfy.Core.csproj` (embed `shared/themes/*.json` as `Openfy.Themes.<id>.json`), `package.json` (`"themes": "node scripts/generate-themes.mjs"`, dev dependency `@material/material-color-utilities`).

**Interfaces:**
- `shared/types/theme.ts`: `type ThemeId = 'classic' | 'lilac-glass'`, `type ThemeMode = 'system' | 'light' | 'dark'`, `type ResolvedMode = 'light' | 'dark'`.
- `shared/utils/themes.ts`: `THEMES: readonly ThemeDefinition[]`, `resolveMode(theme: ThemeId, mode: ThemeMode, systemDark: boolean): ResolvedMode` (Clásico → always `dark`), `isThemeId(v: unknown): v is ThemeId`, `isThemeMode(v: unknown): v is ThemeMode`, `themeColor(theme, resolved): string` (value for `<meta name="theme-color">` = token `bg`).
- `themes.css`: for each theme/mode except Clásico (Clásico stays in `main.css :root`), `:root[data-theme="<id>"][data-mode="<mode>"] { --bg: …; … color-scheme: <mode>; }`.
- `ThemesGenerated.kt`: `internal val LilacGlassDark: OpenfyColors`, `LilacGlassLight`, and `internal val LilacMaterialDark/LilacMaterialLight: androidx.compose.material3.ColorScheme` computed from the seed with Material Color Utilities (`SchemeTonalSpot`, contrast 0).
- `Themes.cs`: `public static ThemePalette Get(string id, string mode)` (unknown → `ThemePalette.Classic`), `public static string ResolveMode(string theme, string mode, bool systemDark)`, `public static IReadOnlyList<string> Ids`.

- [ ] Write `shared/themes/classic.json` with the exact F2 Classic values (web overrides as above) and `lilac-glass.json` with the approved dark/light values for every vocabulary token (derive the extra text levels, chip, tile, skeleton, avatar and frame values in the same lilac hue; `overlay` light = `#1C1628`, so translucent tints darken on light surfaces).
- [ ] Write `tests/unit/themes.test.ts`: (a) every theme/mode defines every vocabulary token; (b) AA pairs: `text`, `textMuted`, `textSecondary` on `bg`/`surface`/`raised`/`glassSolid` ≥ 4.5, `onAccent` on `accent` ≥ 4.5, `onText` on `text` ≥ 4.5, `accent` and `focus` on `bg`/`surface` ≥ 3; Clásico checks only `text`/`textMuted` (its known `textFaint` exception is listed explicitly); (c) `resolveMode('classic','light',false) === 'dark'`, `resolveMode('lilac-glass','system',true) === 'dark'`; (d) `generate-themes.mjs --check` reports generated files current.
- [ ] Run: FAIL. Implement JSON, `themes.ts`, generator. Run `npm run themes`, then the test: PASS.
- [ ] `ThemesTests.cs`: `Get("classic","dark") == ThemePalette.Classic`; `Get("lilac-glass","light").Bg == "#F5F2FA"`; unknown id → Classic; `ResolveMode("classic","light",false) == "dark"`. FAIL → implement `Themes.cs` (reads embedded JSON with `Contracts.Json`, applies `platforms.windows` overrides) → PASS.
- [ ] Commit.

### Task 2: Web Personalización (Claude Haiku 5.5)

**Files:** Modify `app/stores/appearance.ts`, `nuxt.config.ts` (boot script + meta), `app/spa-loading-template.html`, `app/pages/[[...view]].vue` (new section), `app/assets/main.css` (`@import './themes.css'` after `:root`, Personalización styles), `app/stores/player.ts:570-577` (session preferences), `tests/fixtures/appearance-session.json`, `tests/e2e/mobile.spec.ts:56`. Create `app/components/ThemePicker.vue`, `tests/e2e/personalization.spec.ts`.

**Interfaces:** consumes `ThemeId`, `ThemeMode`, `THEMES`, `resolveMode`, `themeColor` from Task 1. `useAppearanceStore()` exposes `theme: Ref<ThemeId>`, `themeMode: Ref<ThemeMode>`, `resolvedMode: ComputedRef<ResolvedMode>`.

- [ ] e2e `personalization.spec.ts` (chromium + mobile-webkit): selecting Lila Glass sets `html[data-theme="lilac-glass"]` and body background `rgb(17, 14, 24)` in dark; Claro gives `rgb(245, 242, 250)`; reload keeps it before first paint (assert attribute on `DOMContentLoaded` via `page.addInitScript` probe); Sistema follows `page.emulateMedia({ colorScheme })`; Clásico disables Modo and restores `rgb(9, 9, 11)`; `meta[name=theme-color]` and `color-scheme` follow; transparency off still applies under Lila.
- [ ] Run: FAIL. Implement: store (localStorage with try/catch, defaults), `apply()` sets `data-theme`/`data-mode` on `<html>` and both metas, boot script restores theme, mode and `transparency-off` before paint, `matchMedia('(prefers-color-scheme: dark)')` listener for Sistema; `ThemePicker.vue` per the approved mockups (cards with mini previews, check on the selected card, disabled "Próximamente", segmented Modo with `role="radiogroup"`); section inserted after "Tu biblioteca personal"; session export/import carries `theme` and `themeMode` (old sessions without them load).
- [ ] `npm run typecheck`, `npm test`, `npm run build`, `npx playwright test tests/e2e/personalization.spec.ts tests/e2e/mobile.spec.ts tests/e2e/appearance-migration.spec.ts` (private Node, per memory). PASS.
- [ ] Orquestador: Clásico capture diff vs baseline (identical) and Lila captures for the review.

### Task 3: Android Personalización and fixed artwork colors (Gemini 4 Neon xhigh)

**Files:** Modify `ui/Theme.kt` (`OpenfyTheme(colors: OpenfyColors = ClassicColors, scheme…)` builds the Material scheme in `remember(colors)`), `ui/OpenfyApp.kt` (reads DataStore `theme`/`themeMode`, resolves with `isSystemInDarkTheme()`), `ui/SettingsScreen.kt` (Personalización before Apariencia), `ui/AmbientBackground.kt`, `ui/AmbientArtwork.kt`, `WallpaperScene.kt`, `ui/FullPlayer.kt`, `ui/MobileBigPicture.kt`, `ui/ArtistPageStyle.kt`, `ui/HomeCards.kt`, `ui/DetailScreen.kt`. Create `ui/ThemePicker.kt`, unit test `src/test/.../ThemesTest.kt`.

**Interfaces:** consumes `LilacGlassDark/LilacGlassLight` (Task 1, generated). Produces `ThemeId` / `ThemeMode` string keys identical to web.

- [ ] Unit test: `LilacGlassDark.bg == Color(0xff110e18)`, `LilacGlassLight.bg == Color(0xfff5f2fa)`, `resolve("classic","light",false) == dark`.
- [ ] Fixed artwork colors (F2 review notes 1–4, 7): one `AmbientVeil = Color(0xff09090b)` used by the veil and the contrast solver; player/Big Picture text over artwork, tinted-page fades and the now-playing dot use fixed values; play icon on accent uses `onAccent`.
- [ ] Personalización UI (cards, disabled placeholders, Modo segmented button; Modo disabled for Clásico). Lila Material 3 and "Colores del sistema" are NOT in this task (F5).
- [ ] `gradlew :app:testDebugUnitTest :app:assembleDebug`. Orquestador: DesignQaTest Clásico diff (identical on stable screens) + Lila captures.

### Task 4: Windows Personalización (Orquestador)

**Files:** Modify `desktop/Openfy.Core/Contracts.cs` (`DesktopSettings.Theme`, `ThemeMode` with tolerant converters like `Transparency`), `desktop/Openfy.Windows/App.xaml.cs` (resolve palette from settings before the first window; `RequestedTheme` Light/Dark from the resolved mode; wire `ThemeResources.Apply` in `OnLaunched` before creating the window), `Views/MainWindow.Settings.cs` (section), `Views/MainWindow.Frame.cs` (`frameWhite` white on tinted frames, token on neutral), `Views/Ui.cs` (`OnText`), `Views/MainWindow.Shell.cs:51-56` (title bar colors and forced dark). Create `Views/ThemePicker.cs`.

- [ ] xUnit: settings without `theme` load as `classic`/`system`; unknown values coerce; round-trip keeps them.
- [ ] Apply at startup. On change: save, then show "Reinicia Openfy para aplicar el tema" with a "Reiniciar ahora" button (hot switch is evaluated in F4 once every captured brush recolors in place; restarting avoids the 0x800F0902 brush-replacement crash).
- [ ] Build, tests, `--visual-check` Clásico diff (identical outside known noise) and with an isolated `settings.json` set to `lilac-glass` dark/light for captures.

### Task 5: Review, verification and commit

- [x] Opus reviewer per platform diff (contract values, contrast, flash, persistence, tinted-page rule).
- [x] Orquestador fixes, reruns Clásico diffs and Lila captures, commits per platform on `dev`.

## Execution notes (2026-11-22)

Commits: `fe97a11` contract, `d6d07ed` web, `931b8bc` Windows, `c284ea9` Android. Someone else's uncommitted Big Picture work (lyrics in `ImmersivePlayer.vue`, `LyricsPanel.vue`, `PlayerWindow.Presentation.cs`, `FullPlayer.kt` and `MobileBigPicture.kt`, plus their hunks in `main.css` and `PlayerWindow.cs`) was left out with selective staging and stays in the working tree.

Deviations from the plan:
- **Windows applies the theme on restart**, not live. `ThemeResources.Apply` in the App constructor crashed WinUI (0xC000027B), so it runs in `OnLaunched` and Personalización offers "Reiniciar ahora" (`RestartAsync` with `--after-exit <pid>`).
- **Player windows keep the Clásico palette** (`PlayerWindow.Palette.cs`, optional `palette` on the Ui helpers), like the immersive player on web and Android.
- **Android stores theme and mode in their own DataStore** (`openfy-theme`, with a corruption handler), so the blocking read in `MainActivity` stays tiny. Tinted album and artist pages render their content with the Clásico palette (`OpenfyTheme(ClassicColors, dark = true)` around the list).
- **Android Clásico pixel diff not repeated:** another session changed the emulator data, so the baseline no longer matches. Clásico rests on the review (each fixed constant equals the value it replaced), `ThemesTest` and the F2 diff. To confirm: Settings and the full player on API ≤ 34, where `SystemBarAppearance` now sets the bar colours.

Verification: web Clásico identical to the baseline except Ajustes (new section); Windows identical outside known noise and Ajustes; Vitest 351/351, typecheck, xUnit 164/164, Android compile and unit tests, all on a clean worktree of the commits. Playwright: personalization, mobile and appearance specs pass. The full suite has 7 failures unrelated to F3: 5 in `artist-exit.spec.ts`, which fail the same way on `fe97a11` (no search box on the phone artist page; a 400 from `/api/telemetry/listening`), and 2 in `big-picture.spec.ts`, which belong to the in-progress Big Picture work.

For F4:
- Generate the boot-script theme list and the Android theme list from the JSON instead of repeating them; Kotlin `resolveMode` should read each theme's `modes`.
- Web theme cards as a real radiogroup with Home/End keys; a `storage` listener so other tabs follow.
- Windows card previews closer to the mockups; a generic palette-to-brush converter.
- Android: 2 px focus ring on theme cards; expose `dark` through a CompositionLocal instead of `colors == ClassicColors` checks and luminance guesses; collect only `(theme, themeMode)` with `distinctUntilChanged()`.
- Lila light cold start on Android still shows the dark system splash (`styles.xml`); a fix would need `UiModeManager.setApplicationNightMode`, which clashes with "Sistema".
- Literal leftovers in Lila light (search placeholder, sidebar tiles, brand mark, empty-player green) belong to the Lila Glass layer.
- Pending: check the iPhone status bar style on a physical iPhone (`apple-mobile-web-app-status-bar-style` = `default` in light mode).
