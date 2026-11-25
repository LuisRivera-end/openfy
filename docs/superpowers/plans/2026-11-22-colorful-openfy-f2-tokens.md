# Colorful Openfy 0.7.0 · F2 Tokenization Implementation Plan

> **Categoría:** Plan de implementación · General (Temas 0.7.0) | **Plataformas:** Web/PWA, Windows, Android | **Estado:** Completado (F2)

> **For agentic workers:** executed by the agents assigned in the spec: Claude Haiku 5.5 (web), Gemini 4 Neon xhigh (Android), Orquestador Opus 5.5 (Windows), Claude Opus 5.5 reviewer. Steps use checkbox (`- [ ]`) syntax.

**Goal:** every theme-able color on web, Windows and Android reads from one semantic token set whose "Clásico" values reproduce today's look exactly, so F3 can switch themes by swapping values.

**Architecture:** one shared vocabulary of token names; each platform holds the Clásico palette in one place (CSS custom properties on `:root`, `ThemePalette` in `Openfy.Core`, `OpenfyColors` via `CompositionLocal`). Colors that come from artwork or from the album/artist tint contracts are not theme tokens and stay as they are.

**Tech Stack:** CSS custom properties + `color-mix()`, C# record in `Openfy.Core`, Jetpack Compose `staticCompositionLocalOf`.

**Spec:** `docs/superpowers/specs/2026-11-21-colorful-openfy-design.md` (approved 2026-11-22 with the critique fixes; final Lila Glass values in the scratchpad `tokens/lilac-glass.json`, moved into `shared/themes/` in F3).

## Global Constraints

- No visible change: Clásico must match the F0 baselines (`scratchpad/baseline/{web,windows}`, Android captured before this phase). Tolerance per screen: ≤ 0.5 % of pixels differing by more than 2 levels per channel.
- Do not touch `shared/utils/album-tint.ts`, `shared/utils/artist-theme.ts`, their C#/Kotlin twins, `tests/fixtures/*-contract.json`, or the ambient/immersive grading code.
- One writer per file. Web: `app/assets/*.css`, `app/components/*.vue`, `app/pages/**/*.vue`, `app/app.vue`. Android: `android/app/src/main/java/app/openfy/android/**`. Windows: `desktop/Openfy.Windows/**`, `desktop/Openfy.Core/ThemePalette.cs`, `desktop/Openfy.Tests/ThemePaletteTests.cs`.
- Code and comments in English; no user-facing copy changes.
- Agents do not commit; the Orquestador commits each platform after review.
- `.ps1`, `.cs`, `.kt`, `.css` keep their existing line endings; after any Gemini edit grep for `Ã|Â|â€`.

## Token vocabulary (shared names, Clásico values)

| Token (CSS `--name` · C# / Kotlin `name`) | Clásico | Role |
|---|---|---|
| `bg` / `bg` | `#09090B` | app background |
| `surface` | `#151518` | panels, sheets |
| `surface-alt` / `surfaceAlt` | `#18181B` | hero blocks, secondary panels |
| `raised` | `#202024` | menus, hover fills, dialogs |
| `raised-alt` / `raisedAlt` | `#1C1C1F` | chrome defaults (page-chrome fallbacks) |
| `text` | `#F4F4F5` | primary text and icons |
| `text-strong` / `textStrong` | `#FFFFFF` | headings and active labels **on theme surfaces** |
| `text-muted` / `textMuted` | `#A1A1AA` | secondary text |
| `text-subtle` / `textSubtle` | `#8F8F99` (web), `#9999A2` (Windows) | tertiary text; each platform keeps its current value |
| `accent` | `#1ED760` | primary action, active state |
| `accent-hover` / `accentHover` | `#4AE37F` | hover |
| `accent-pressed` / `accentPressed` | `#19BD54` | pressed |
| `on-accent` / `onAccent` | `#07160B` | text/icon on accent (`#061C0E` at `main.css:94` becomes this token only if the diff stays inside tolerance; otherwise `on-accent-alt`) |
| `focus` | `#6DED9A` | focus ring |
| `line` | `#FFFFFF12` | dividers |
| `overlay` | `#FFFFFF` | base for translucent tints over theme surfaces |
| `scrim` | `#000000` | base for shadows and scrims |
| `glass` | `#202024D9` | `.glass` surfaces |
| `glass-solid` / `glassSolid` | `#202024` | transparency off |
| `frame-background`, `frame-surface`, `frame-muted`, `frame-edge` | web: today's `--chrome-*` fallbacks; Windows: `NeutralFrame` `#101012`, `#202024`, `#A1A1AA`, `#FFFFFF0B` | neutral frame when no page publishes colors |

**Mapping rules (apply by role, not by value):**
1. A literal used as a theme surface/text/line/accent maps to its token.
2. White/black with alpha over a theme surface → `color-mix(in srgb, var(--overlay) N%, transparent)` / `var(--scrim)`, with `N = alpha/255×100` rounded to one decimal (C#: `Palette.Overlay.WithAlpha(0xNN)`, Kotlin: `colors.overlay.copy(alpha = …)`).
3. **Stays literal:** anything drawn on artwork or on an album/artist tinted page (`artist-chrome.css`, `.album-page`, `.artist-*`, immersive/big picture, ambient canvas, motion art overlays), brand marks (startup logo), Spotify-import brand colors, and `Color.White`/`Color.Black` in Android (handled per screen in F4).
4. When unsure whether a literal is theme or artwork, leave it literal and list it in the task report.

## Review Focus

- Hover/pressed/focus states that only appear on interaction: compare the states sheets and hover captures, not just resting screens.
- Transparency off (`.transparency-off`, `Transparency = "off"`): captures `09-player-solid`, `10-queue-solid` must stay identical.
- Page chrome while an album/artist is open: frame colors still come from the page, not from the new tokens.
- Windows hot paths: `StateBrushes` recoloring must keep working (no brush replacement; 0x800F0902).
- Android API 29 (no blur) and API 37 render the same colors.

---

### Task 1: Android Clásico baseline (Orquestador)

- [ ] Build debug: `.\android\gradlew.bat -p android :app:assembleDebug` with `ANDROID_HOME=D:\SDK`.
- [ ] Boot `Medium_Phone_API_37.0`, start `scripts/android-design-host.ts` (bundled per its header) with **source = `scratchpad/baseline/tmp/web-data`** (synthetic) and a temp copy dir; never the personal library.
- [ ] Run `DesignQaTest`; pull `filesDir/qa` PNGs into `scratchpad/baseline/android`. Record anything not captured in `baseline/README.md`.

### Task 2: Web tokens (Claude Haiku 5.5)

**Files:** Modify `app/assets/main.css`, `app/assets/page-chrome.css`, `app/components/*.vue` and `app/pages/**/*.vue` color literals (skip `artist-chrome.css` except its non-artwork chrome rules), `app/app.vue:23-31` fallback `#EDEDF0` stays literal (artist chrome).

**Interfaces:** Produces the CSS custom properties named in the vocabulary, defined once on `:root` in `main.css`, consumed by F3's `[data-theme]` blocks.

- [ ] Add the vocabulary to the `:root` block at `main.css:4` (keep `--muted`, `--green`, `--line`, `--surface`, `--glass` as aliases of the new names so nothing breaks).
- [ ] Replace literals file by file following the mapping rules; one commit-sized chunk per file, report each literal left literal and why.
- [ ] `npm run typecheck`, `npm test`, `npm run build` (server stopped).
- [ ] Orquestador runs `scratchpad/baseline/capture-web.mjs` against the new build and diffs with `scratchpad/review/diff.mjs` (to write: per-image pixel diff with the tolerance above). Expected: every screen within tolerance.

### Task 3: Windows palette (Orquestador)

**Files:** Create `desktop/Openfy.Core/ThemePalette.cs`, `desktop/Openfy.Tests/ThemePaletteTests.cs`. Modify `Views/Ui.cs`, `Views/MainWindow.Frame.cs`, `Views/MainWindow.Shell.cs`, `Views/MainWindow.Artist.cs` (chrome parts only), `Views/MainWindow.Player.cs`, `Views/MainWindow.TrackLists.cs`, `Views/StateBrushes.cs`, `App.xaml`, plus remaining views with theme literals.

**Interfaces:**
- Produces `public sealed record ThemePalette(uint Bg, uint Surface, uint SurfaceAlt, uint Raised, uint RaisedAlt, uint Text, uint TextStrong, uint TextMuted, uint TextSubtle, uint Accent, uint AccentHover, uint AccentPressed, uint OnAccent, uint Focus, uint Line, uint Overlay, uint Scrim, uint Glass, uint GlassSolid, uint FrameBackground, uint FrameSurface, uint FrameMuted, uint FrameEdge)` with ARGB `uint` values, `public static ThemePalette Classic { get; }`, `public static ThemePalette Current { get; set; } = Classic;` and `public static uint WithAlpha(uint argb, byte alpha)`.
- `Ui.Brush(uint argb)` overload; `Ui.Text`, `Ui.Muted` and button helpers read `ThemePalette.Current`.

- [ ] Write `ThemePaletteTests.Classic_matches_current_literals`: asserts each Classic value equals the literal it replaces (e.g. `Accent == 0xFF1ED760`, `OnAccent == 0xFF07160B`, `FrameBackground == 0xFF101012`, `Line == 0x12FFFFFF`).
- [ ] Run it: FAIL (type missing). Implement `ThemePalette`. Run: PASS.
- [ ] Replace theme literals in the views (artwork, tint and contract colors stay literal); `App.xaml` resources set from the palette at startup in `App.xaml.cs` before the first window.
- [ ] `dotnet test desktop/Openfy.Tests -c Release`; Release build; `--visual-check` with isolated `--data-dir/--state-dir --port 4192 --visual-fixtures` into `scratchpad/f2/windows`; diff against `baseline/windows`. Expected: within tolerance, `visual-check.json` `passed: true`.

### Task 4: Android colors (Gemini 4 Neon, xhigh)

**Files:** Modify `ui/Theme.kt` and every file using `Ink`, `Surface`, `Raised`, `Hairline`, `TextColor`, `Muted`, `Green` (see the inventory: 238 references in ~19 files, including `OpenfyWallpaperService.kt`, `WallpaperScene.kt`).

**Interfaces:** Produces `@Immutable data class OpenfyColors(val bg: Color, val surface: Color, val raised: Color, val line: Color, val text: Color, val textMuted: Color, val accent: Color, val onAccent: Color, val focus: Color, val overlay: Color, val scrim: Color, val glass: Color, val glassSolid: Color)`, `val ClassicColors`, `val LocalOpenfyColors = staticCompositionLocalOf { ClassicColors }`, and `object OpenfyTheme { val colors: OpenfyColors @Composable @ReadOnlyComposable get() = LocalOpenfyColors.current }`. `OpenfyTheme(content)` provides it and keeps the current `darkColorScheme` built from the palette.

- [ ] Gemini replaces composable reads with `OpenfyTheme.colors.*`; non-composable code (wallpaper service, scene) reads `ClassicColors` directly and is listed for F4.
- [ ] Leaves `Color.White`, `Color.Black`, `CoverPalette`, `AlbumTint.kt`, `ArtistTheme.kt` untouched.
- [ ] Orquestador: `gradlew :app:testDebugUnitTest :app:assembleDebug`, grep mojibake, rerun `DesignQaTest`, diff with the Task 1 baseline. Expected: within tolerance.

### Execution notes (2026-11-22)

- **Windows palette uses strings, not `uint`.** The views build every brush from `"#RRGGBB[AA]"` strings (`Ui.Brush`), so `ThemePalette` keeps that convention (alpha last) and `Ui.Xaml(...)` converts it for runtime-parsed XAML templates. Opus added 17 role properties (text levels, chip, tile, skeleton, focus/accent soft, avatar) with their exact Classic literals.
- **`ThemeResources.Apply` is written but not wired.** Calling it from the `App` constructor crashed WinUI (stowed exception 0xC000027B in `Microsoft.UI.Xaml.dll`) before any window existed. Classic equals the `App.xaml` values, so F2 does not need it; F3 wires it after `OnLaunched` creates the window and verifies hot switching.
- **Baselines and noise.** Web: 20/20 identical. Windows: 24/30 identical; `03-library-songs` and the five `10-queue*` captures differ between two runs of the same build (shuffled queue, row rendering), so they are compared by eye. Android: 9/15 screens stable between two Classic rounds; `02/03-home-*`, `04-search`, `05-library`, `06-favorites`, `08-album` vary with scroll and network content.
- **Android QA needs the screen awake** (`svc power stayon true`, `wm dismiss-keyguard`); a minimized, sleeping emulator produced black captures. The design host serves a read-only copy of the owner's library (approved 2026-11-22), copy under `output/colorful-qa/data`.
- **F3 notes from the review:** add an `on-text` token (play button glyph on a text-colored disc: `Ui.PlayButton`, web `.play-button`/`.skip-link` use `#111`); `frameWhite` must be white on tinted frames and the token on the neutral frame; recolor in place the brushes captured once (`Shell.NavigationHover/Pressed`, `TrackLists.defaultTrack*`, `TrackLink.hover`, runtime XAML templates, `Queue` ListViewItem dictionaries, title-bar colors); web `[data-theme]` goes on `<html>` so the `--muted/--green` aliases resolve; token values differ per platform (web `--text-subtle #8f8f99` = native `TextMeta`; web frame `#1c1c1f` vs native `#101012`), so theme JSON carries per-platform values where needed; plain chrome still literal (pill player `#26262bcc`, mobile nav `#1f1f23b8`, mini player `#26262bd9`, phone sheet `#1d1d21f5`, queue lift `#2c2c33`, greys `#888894 #8c8c95 #c1c1cc #e4e4e7 #eee`, Windows error `#FFA3A3`); native `TextFaint #757581` on 11 px track numbers is below AA (4.18:1) in Classic already — add a contrast floor test before more palettes.

- **Android F3/F4 notes from the review:** (1) the ambient veil must stay fixed dark: introduce one `AmbientVeil = Color(0xff09090b)` used by `AmbientBackground.kt:121`, the contrast solver in `AmbientArtwork.kt:125-151` and `WallpaperScene.kt:96` (today the drawn veil follows the theme while the solver uses `ClassicColors`); (2) player and Big Picture text over artwork (`FullPlayer.kt`, `MobileBigPicture.kt`) currently reads theme tokens and must become fixed values; (3) tinted pages mix the fixed `ClassicColors.bg` fade (`ArtistPageStyle.kt:29`) with theme fallbacks (`OpenfyApp.kt:291-312`, `DetailScreen.kt:289, 433-444, 848-951`); (4) `HomeCards.kt:134` now-playing dot sits on artwork; (5) `OpenfyTheme` must take `colors` and build the Material scheme in `remember(colors)`; (6) `secondaryContainer 0xff1c3528` duplicates `FavoriteArtworkColor`; (7) `Color.Black` play icon on the accent button (`DetailScreen.kt:720, 1021`) becomes `onAccent`; (8) remaining non-composable `ClassicColors`: `OpenfyWallpaperService.kt:275-276`, `WallpaperScene.kt:96`, `AmbientArtwork.kt:125-151`, `ArtistPageStyle.kt:29`.

### Task 5: Review and commit (Claude Opus 5.5 reviewer + Orquestador)

- [ ] Reviewer reads each platform diff against this plan (role mapping, exceptions, no contract changes) and reports findings.
- [ ] Orquestador fixes findings, reruns the diffs, and commits one commit per platform on `dev`.
