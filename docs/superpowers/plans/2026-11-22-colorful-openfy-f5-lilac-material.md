# Colorful Openfy 0.7.0 · F5 Lila Material 3 Implementation Plan

> **Categoría:** Plan de implementación · Plataforma (Android · Temas Material 3) | **Plataformas:** Android | **Estado:** Completado (F5)

> **For agentic workers:** execution is by the agents named in the spec (Orquestador Opus 5.5, GPT 6.2 Sol high, Claude reviewer Opus 5.5). Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add the Android-only theme "Lila Material 3" (light, dark, system) and its "Colores del sistema" option (Material You, Android 12+).

**Architecture:** The tonal schemes `LilacMaterialLight`/`LilacMaterialDark` already exist in the generated `ThemesGenerated.kt` (seed `#B5A6D6`). The app keeps painting through `OpenfyColors`, so a Material theme derives its `OpenfyColors` from the active `ColorScheme` and also hands that scheme to `MaterialTheme`. A Material flag in the theme locals switches a few components to stock Material 3 (navigation bar, mini player card, switches, buttons, chips). Glass code only runs for the two Lila Glass palettes.

**Tech Stack:** Jetpack Compose, Material 3, DataStore.

**Spec:** `docs/superpowers/specs/2026-11-21-colorful-openfy-design.md` (F5) and the approved concepts `lila-m3-android-home/player/settings.png` (F1).

## Global Constraints

- Theme id `lilac-material`, Android only; web, Windows and `shared/themes` are untouched. The contract fixture keeps its two themes.
- "Colores del sistema" is a switch stored as `themeDynamic` (boolean) in `themePreferences`. It shows only while Lila Material 3 is selected and only on API 31+. On API 29–30 it is hidden, and a stored `true` falls back to the lilac scheme.
- Modo (Claro / Oscuro / Sistema) applies to Lila Material 3 the same way as to Lila Glass.
- Clásico and Lila Glass render exactly as in F4.
- Tinted album/artist pages, `FullPlayer.kt`, `MobileBigPicture.kt`, ambient and wallpaper code keep their fixed colours. Do not touch `FullPlayer.kt` or `MobileBigPicture.kt`: someone has uncommitted work there.
- Text ≥ 4.5:1 and essential icons ≥ 3:1 in both lilac schemes. Dynamic schemes are trusted as the system builds them.
- `ThemesGenerated.kt` is generated: never edit it by hand.

## Review Focus

1. A Material palette must never take a Lila Glass branch: `isLilacGlass` matches only the two glass palettes.
2. Switching wallpaper while Colores del sistema is on recolours the app on its next composition. The first frame in `MainActivity` uses the same scheme as the app, with no lilac or green flash.
3. Light Material 3 status and navigation bar icons are dark.
4. The navigation bar and mini player stay readable over content, and the selected tab is shown by more than colour (indicator pill and label).
5. Phone width 360 dp with large font: the picker cards and the switch row keep their text.

---

### Task 1: Theme resolution and picker (GPT 6.2 Sol high)

**Files:** `ui/Theme.kt`, `ui/LilacGlass.kt` (`isLilacGlass`), `ui/ThemePicker.kt`, `ui/SettingsScreen.kt`, `ui/OpenfyApp.kt`, `MainActivity.kt`, `androidTest/.../DesignQaTest.kt` (`designDynamic` argument), `test/.../ThemesTest.kt`.

- [x] `normalizeTheme` accepts `lilac-material`. Material palettes come from `materialOpenfyColors(scheme, dark)`. One resolver returns colours, scheme, dark flag and Material flag for both `OpenfyApp` and `MainActivity`; it takes the SDK level and a dynamic-scheme provider so it can be unit-tested.
- [x] Picker: a "Lila Material 3" card takes the place of one "Próximamente" card. The "Colores del sistema" switch row goes below the cards, with the subtitle "Usa los colores de tu fondo de pantalla".
- [x] Unit tests cover:
  - normalisation;
  - mode resolution;
  - the dynamic fallback below API 31;
  - `isLilacGlass` being false for Material palettes;
  - contrast of the generated lilac schemes;
  - the Clásico and Lila Glass values being unchanged.

### Task 2: Material 3 components (GPT 6.2 Sol high)

**Files:** `ui/LilacMaterial.kt` (new), and the dock, mini player, top bar, settings, switch, chip and button call sites.

- [x] When Material: the dock uses `NavigationBar`/`NavigationBarItem` (pill indicator, label always shown). The mini player is a tonal card with a primary progress line.
- [x] Also when Material: stock M3 switches, filter chips and tonal/filled buttons, settings sections on `surfaceContainer`, and Material shapes. The layout, copy and sizes stay Openfy's.
- [x] Capture rounds on the emulator: light, dark and dynamic. Then restore the emulator to Clásico.

### Task 3: Review, verification and commit

- [x] Opus reviewer on the Android diff, using Review Focus.
- [x] Orquestador fixes the findings. Run the Android unit tests and build, the Clásico and Lila Glass capture spot checks and the Material captures, then commit on `dev`.

## Execution notes (2026-11-22)

- **Implementation** (GPT 6.2 Sol high, 3 capture rounds):
  - `resolveTheme` returns `ResolvedTheme` (colours, scheme, dark, material). Both `MainActivity` and `OpenfyApp` use it.
  - `materialOpenfyColors` maps M3 roles to `OpenfyColors`, and `OpenfyTheme.material` is the component flag.
  - `isLilacGlass` matches only the two glass palettes. `isLightPalette` became `isLightGlass`.
  - `ui/LilacMaterial.kt` holds the NavigationBar dock, the tonal icon actions, FilterChip, the switch row and the settings buttons.
  - The picker shows the "Lila Material 3" card next to one "Próximamente" card, and the "Colores del sistema" row (only on API 31+).
  - Dynamic colour follows `WallpaperManager` colour changes and configuration changes.
- **Review fixes** (Orquestador):
  - The Material mini player gets 3 dp elevation and an `outlineVariant` edge over scrolling content.
  - Focus rings are drawn inside the Card/Surface/NavigationBar clips. The tinted-page dock keeps its ring under Material.
  - At ≥ 150 % font, Modo becomes a list of radio rows. Card titles hyphenate in Spanish, and the badge uses a rounded rectangle.
  - Theme rebuilds no longer happen on every resume or every configuration change unless dynamic colour is on.
  - Dock labels stay on one line.
- **Verification:**
  - Android unit tests: 51/51. Debug and test APKs build.
  - Clásico and Lila Glass light captured with a HEAD (F4) build and with this build, on the same emulator data: identical outside the status-bar clock and live search results. This closes the Android Clásico diff left open in F4.
  - Material light, dark and large-font (360 dp, 200 %) captures were reviewed.
- **Still unverified:** a wallpaper change while the app is open, and devices with API 29–30.
