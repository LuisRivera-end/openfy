# Colorful Openfy 0.7.0 · F0–F1 Implementation Plan

> **Categoría:** Plan de implementación · General (Temas 0.7.0) | **Plataformas:** Web/PWA, Windows, Android | **Estado:** Completado (F0–F1)

> **For agentic workers:** execution is by the agents named in the spec (Orquestador Opus 5.5, Gemini 4, GPT Terra). Steps use checkbox (`- [ ]`) syntax for tracking. F0–F1 write no product code: everything except the spec and this plan lives in the session scratchpad.

**Goal:** choose the Gemini model, confirm GPT image generation, capture the Classic baselines and put Lilac Glass (light/dark) and Lilac M3 mockups in front of the user for approval gate 1.

**Architecture:** draft tokens in a JSON validated by a contrast script; external agents read a skills pack before producing anything; their outputs are compared and published in one artifact.

**Tech Stack:** `agy` 1.5.14 (Gemini 4 Neon/Hydrogen), `codex-cli` 0.171 (`gpt-6.1-terra`), Playwright, `Openfy.exe --visual-check`, Android `DesignQaTest`.

**Spec:** `docs/superpowers/specs/2026-11-21-colorful-openfy-design.md`

## Global Constraints

- Scratchpad root `S` = `C:\Users\lelie\AppData\Local\Temp\claude\1066f49c725c02a5\66b0883e-d886-4386-b071-2ee8c945c825\scratchpad`.
- Skills pack: `S\skills-pack\{frontend-design,tailwind-design-system,design-system,accessibility-review,design-critique}`; every external prompt starts by ordering the agent to read them and to cite which rules it applied.
- Gemini models: `gemini-4-neon-high`, `gemini-4-hydrogen-high` only (Argon excluded).
- GPT models: `gpt-6.1-terra` (visual, captures, QA), `gpt-6.2-sol` high (M3, F5). GPT calls in F0–F1: at most 4.
- UI copy in Spanish; tokens from `S\tokens\lilac-glass.draft.json` (contrast checked by `S\tokens\contrast.mjs`).
- Never touch the personal library: temp `OPENFY_DATA_DIR`, `--data-dir`, `--state-dir`; port 4191 for isolated `Openfy.exe` (4190 is refused by fetch).
- Playwright and anything loading `sharp` runs with the private Node from `.openfy-runtime.json`.
- After any external agent output, grep for `Ã|Â|â€` (mojibake).

## Review Focus

- Mockups that ignore the draft tokens (invented colors): the trial scores token fidelity by grepping hex values not present in the draft.
- Light mode glass unreadable over a busy album cover: each mockup set must include the player over a saturated artwork.
- Tinted album/artist pages in light mode: mockups must show them staying dark-tinted per the spec, with the light frame around them.
- Transparency off: each set includes the solid `glassSolid` fallback.
- Baseline captures polluted by animation or motion art: captures run with `OPENFY_MOTION_ART=off` and reduced motion.

---

### Task 1: Draft tokens and skills pack (Orquestador) — done

- [x] Copy skills into `S\skills-pack`.
- [x] Write `S\tokens\lilac-glass.draft.json` (dark + light) and `contrast.mjs`; run it: all 28 checks pass.

### Task 2: Gemini model trial (Neon vs Hydrogen)

**Files:** Create `S\trial\prompt.md`, outputs in `S\trial\<model>\{player-desktop.html,player-phone.html,concept.png,notes.md}`.

- [ ] Write one prompt: dark Lilac Glass floating player (desktop 1440×900) and expanded player (phone 390×844), tokens embedded from the draft, Openfy structure described (pill player, timeline thin line, queue/lyrics glass panels), concept image via `image-generator`.
- [ ] Run both models in parallel: `agy -p "$(cat prompt.md)" --model <m> --mode accept-edits --print-timeout 1500s` from `S\trial\<model>`.
- [ ] Render each HTML with Playwright to PNG at the stated sizes.
- [ ] Score in `S\trial\scorecard.md`: visual quality, token fidelity (foreign hex count), skills cited, contrast (run axe or the contrast script on computed colors), runtime, mojibake. Pick the winner.

### Task 3: GPT image test

- [ ] One `codex exec -m gpt-6.1-terra --sandbox workspace-write -C S\trial\gpt` call asking for the same concept image with `image_generation`, saved to `S\trial\gpt\concept.png`.
- [ ] Record success or the exact failure in the scorecard. If it fails, GPT keeps critique/QA only.

### Task 4: Classic baselines (GPT Terra)

**Files:** outputs in `S\baseline\{web,windows,android}`.

- [ ] Web: build is current (`.output/` present); Terra writes `S\baseline\capture-web.mjs` that starts `tests/helpers/server.mjs`-style server with a temp library and captures Inicio, Biblioteca, álbum, artista, búsqueda, Ajustes, reproductor ampliado at 1440×900 and 390×844.
- [ ] Windows: `Openfy.exe --workspace E:\openfy --data-dir <tmp> --state-dir <tmp> --port 4191 --visual-check S\baseline\windows` with `OPENFY_MOTION_ART=off`.
- [ ] Android: `DesignQaTest` on the emulator if one is available; otherwise record that it was skipped.
- [ ] Each capture set lists file names in `S\baseline\README.md`; anything not captured is stated, not hidden.

### Task 5: F1 mockups (winner + GPT)

**Files:** `S\mockups\{light,dark}\{home,library,album,artist,player-desktop,player-mini,player-expanded,queue-lyrics,personalization}-{desktop,phone}.html`, PNG renders, `S\mockups\gpt\*.png`, `S\mockups\critique.md`.

- [ ] Winner produces the full HTML set with hover/focus/pressed states shown side by side and the `glassSolid` variant of the player.
- [ ] GPT Terra: concept images for Lilac Glass light/dark and Lilac M3 Android (home, player, settings with "Colores del sistema"), plus a critique of the Gemini renders (1–2 calls).
- [ ] Orquestador renders, checks mojibake and contrast, fixes token drift.

### Task 6: Approval gate 1 artifact

- [ ] Publish one artifact comparing Classic baseline vs Lilac Glass light/dark vs Lilac M3, with the token table and contrast results.
- [ ] Stop. Final token JSON values come from the user's choice; F2 starts only after approval.
