# Colorful Openfy 0.7.0 · F4 Lila Glass Implementation Plan

> **Categoría:** Plan de implementación · General (Temas 0.7.0) | **Plataformas:** Web/PWA, Windows, Android | **Estado:** Completado (F4)

> **For agentic workers:** execution is by the agents named in the spec (Orquestador Opus 5.5, Gemini 4 Neon xhigh, Claude reviewer Opus 5.5). Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Turn the Lila Glass palette (F3) into the approved Lila Glass look, light and dark, on web/PWA, Windows and Android.

**Architecture:** Tokens stay in `shared/themes/lilac-glass.json`. Each platform adds a theme layer that only applies when Lila Glass is active: a CSS file scoped to `[data-theme="lilac-glass"]` on web, palette-driven glass brushes on Windows, and glass modifiers keyed on the active palette on Android. Clásico must stay pixel-identical.

**Tech Stack:** Nuxt 4 / CSS, WinUI 3 (C#), Jetpack Compose.

**Spec:** `docs/superpowers/specs/2026-11-21-colorful-openfy-design.md` (F4), plus the approved mockups (F1, "Approve with fixes") and the GPT critique items 1, 2, 5, 6 and 7.

## Global Constraints

- Clásico unchanged on all three platforms (pixel diff against `scratchpad/baseline`, known noisy screens excepted).
- Album and artist tinted pages, the expanded/immersive player, Big Picture, player windows and ambient backgrounds keep their fixed colours; only the frame around them follows the theme.
- Transparency off (`.transparency-off` on web, `Transparency = off` on Windows; Android API 29–30) uses the solid tokens (`glassSolid`, `sidebarGlass`, `playerGlass`) with the same border, never a see-through surface.
- Text over glass meets 4.5:1 and essential icons 3:1 against the worst-case backdrop: glass gets a protective fill (`glass` token, ≥ 80 % opaque) under content.
- Glass surfaces on light backgrounds carry a 1 px `glassBorder` and the `glassShadow` (critique 2).
- Every interactive element keeps a visible `:focus-visible` ring: 2 px `focus`, 2 px offset (critique 5).
- The active track row adds a 3 px accent bar besides colour (critique 6).
- The in-app brand mark follows the accent (app icon unchanged: non-goal).
- No invented settings (no "Teñir páginas con la portada"); no "Álbum" eyebrow on album pages.
- Someone else's uncommitted Big Picture work is in the tree (`main.css` lyrics rules, `ImmersivePlayer.vue`, `LyricsPanel.vue`, `PlayerWindow*.cs`, `FullPlayer.kt`, `MobileBigPicture.kt`): do not edit those parts; commit only F4 lines.

## Review Focus

1. Lila light with transparency off: every glass surface must become solid and keep its border.
2. Lila light over a saturated cover (floating player, queue/lyrics panels): text contrast under the protective fill.
3. Tinted album/artist pages in Lila light: the page stays dark; the frame and dock are lilac glass without bleeding into the page.
4. Keyboard focus on glass (player controls, sidebar, cards) in both modes.
5. Phone width (390 px): glass dock, mini player and cards without horizontal scroll.

---

### Task 1: Web Lila Glass layer (Gemini 4 Neon xhigh)

**Files:** Create `app/assets/themes/lilac-glass.css`; Orquestador adds it to `nuxt.config.ts` `css` after `main.css`.

- [x] Layer scoped to `[data-theme="lilac-glass"]` (with `[data-mode="light"|"dark"]` where the modes differ): page atmosphere (soft lilac radial light behind content), glass sidebar, top bar, floating player and mobile dock/mini player, cards and panels (queue, lyrics, dialogs, menus), hovers/pressed, switches, sliders and timeline, chips, focus rings, active row bar, brand mark, green literal leftovers (collection tiles, empty player).
- [x] `.transparency-off` and `@supports not (backdrop-filter: blur(1px))` fallbacks.
- [x] Self-check with the capture script in both modes and phone/desktop; Clásico capture identical.

### Task 2: Windows Lila Glass (Orquestador)

**Files:** `desktop/Openfy.Windows/Views/ThemeResources.cs`, `GlassBrush.cs`, `MainWindow.Shell.cs` and the views that still use literals.

- [x] Sidebar, player capsule and panels use lilac glass (acrylic tint from `sidebarGlass`/`playerGlass`, `glassBorder`), solid with transparency off.
- [x] Brand mark and green leftovers follow the palette in Lila; Clásico identical (`--visual-check` diff).

### Task 3: Android Lila Glass (Gemini 4 Neon xhigh)

**Files:** Create `android/app/src/main/java/app/openfy/android/ui/LilacGlass.kt`; dock, mini player, cards and top bar call sites.

- [x] Glass dock and mini player frame, cards with border, brand and leftovers; real blur on API 31+, translucent solid on API 29–30; Clásico untouched.
- [x] Unit test for the glass colour selection; `DesignQaTest` round in both modes.

### Task 4: Review, verification and commit

- [x] Opus reviewer per platform diff, focused on Review Focus.
- [x] Orquestador fixes, Clásico diffs, Lila captures, commits per platform on `dev`.

## Execution notes (2026-11-22)

- **Web** (Gemini 4 Neon xhigh, 3 self-check rounds): `app/assets/themes/lilac-glass.css`, loaded after `main.css` from `nuxt.config.ts`. Review fixes by the Orquestador: the atmosphere is a fixed `.app-shell::before` layer (no `background-attachment: fixed` repaint), no blur on the Personalización cards, the bare `.active` rule narrowed to `.icon-button.active`, html/body keep the page-chrome tint on album/artist pages (iOS overscroll), and in light mode the accent family switches to the dark values inside tinted album/artist pages (the light accent is ~2.2:1 there). The phone page paints `--bg` under Lila (matches theme-color); `personalization.spec.ts` updated. Deliberate exception: on tinted pages the primary button, search field and filter chip follow the (dark) Lila accent instead of Clásico green.
- **Windows** (Orquestador): `Ui.Themed` guards; lilac brand mark (`Assets/Openfy-lilac.png`, `Openfy-lilac-light.png`, derived from `Openfy.png`), static accent atmosphere hidden on tinted pages, `glassBorder` on the capsule and side panel, accent timeline and slider fill, readable empty player, accent switches. Light themes keep the queue/lyrics panel solid (`PlayerGlass`) so it never takes an album tint. Deviation from Review Focus 3: on Windows the album/artist tint is the frame itself (the page has no own canvas), so in Lila light the whole frame takes the album colour; frame text uses `frameText`/`frameWhite` to stay readable. This also fixes F3's dark album title and sidebar text over tints in Lila light.
- **Android** (Gemini 4 Neon xhigh, 2 capture rounds): `ui/LilacGlass.kt` (glass levels, protective fill, border, plum shadow, atmosphere) applied to the dock, mini player outside tinted pages, top bar buttons, home tiles, cards, settings, sheets; 3 dp active-row bar; focus rings. Review fixes: the mosaic tile kept Clásico's `surface` fallback, dock underlayer 0.90, atmosphere brush cached and the search header offset read in the draw phase. The "Próximamente" placeholders now share one icon in Clásico too (critique 7).
- Verification: web Clásico identical except Ajustes; Windows Clásico identical to F3 outside known noise (queue order, window border); Vitest 351/351, typecheck, xUnit 164/164 (one known intermittent test passed on rerun), Android unit tests and build, personalization + mobile e2e. Android Clásico pixel diff still not repeatable (emulator data changed); the reviewer checked every Android branch.
- For F5/F6: generate `glassBorder`, `glassShadow`, `tile`, `accentSoft` and an `accentOnTint` token instead of literals (LilacGlass.kt, the CSS tinted-page block); replace `isLightPalette` with the resolved dark flag; a lilac web brand asset instead of the `hue-rotate` filter; confirm light `.app-dialog` sheets opened from the expanded player.
