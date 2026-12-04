# Plan: Colorful Openfy Lote 4, paleta por estilo (0.9.0)

> **Categoría:** Plan · General (Temas) | **Estado:** En curso | **Spec:** [2026-12-04-colorful-paleta-design.md](../specs/2026-12-04-colorful-paleta-design.md)

## Contexto

Ver la spec. Rama `feat/colorful-paleta`, en el worktree `E:/openfy-colorful-paleta`. Prompts, logs y capturas en `E:/openfy/output/colorful-qa/batch4/`.

## Restricciones globales

- **Modelos:**
  - no se usan modelos GPT, salvo `gpt-6-luna` (codex) para testing, investigación y debug;
  - diseño y código: Gemini 4 Neon/Hydrogen `high` y Claude (Haiku y Opus);
  - Sonnet solo como repuesto;
  - si se agota la cuota de Gemini, el trabajo pasa a Sonnet, porque Sol no está disponible.
- Un solo escritor por archivo y fase. Los agentes no hacen commits.
- Grep de mojibake (`Ã|Â|â€`) después de cada entrega de Gemini.
- Nunca la biblioteca personal. Puertos de este lote: 4211 a 4219.
- Al terminar, el emulador Android queda en Clásico.

## Fases

| Fase | Trabajo | Agente |
|---|---|---|
| F0 | Worktree, spec, plan y capturas base de los temas Lila en las tres plataformas | Orquestador; Luna (capturas) |
| F1 | Motor `palette.ts`, `presets.json`, contrato y tests; mockups de la fila Color, de Personalizado y de las rejillas de 12 tonos × estilos | Orquestador (motor); Gemini Neon (mockups) |
| Puerta 1 | Artifact con mockups, contraste medido y crítica | Dueño |
| F2 | Tipos y migración de preferencias; ports `Palette.cs` (Orquestador) y `Palette.kt` (Hydrogen) contra la fixture; generador emite las referencias completas para Android | Orquestador y Hydrogen |
| F3 | Capa visual: web (CSS a variables, `applyTheme`, picker), Android (picker, Material dinámico, logo) y Windows (picker y `Appearance`) | Neon, Haiku y Orquestador |
| F4 | QA visual (Luna) y revisor en frío (Opus, `code-review` y `design:accessibility-review`) | — |
| F5 | Versión 0.9.0, Novedades y docs | Orquestador |
| F6 | Capturas reales | Luna |
| Puerta 2 | Artifact con capturas reales | Dueño |

## Notas de ejecución

- **2026-12-04, F0:** worktree creado y `npm ci` hecho. Luna lanzado para las capturas base (`batch4/prompts/run-f0-luna.sh`).
- **2026-12-04, F1, motor:**
  - La transferencia OKLCH desde Lila sustituye al `offsets.json` previsto: los desplazamientos se calculan en tiempo de ejecución a partir de los JSON de Lila, que las tres plataformas ya leen.
  - Ganancia de croma limitada a 1,25×, porque con 0,16/C0 el claro de Índigo, Coral y Rojo salía saturado en exceso.
  - Fixture con 138 casos. Pasan los mínimos de contraste en el barrido de 6×6×6.
- 2026-12-04 F2 (adelantada, independiente de la Puerta 1): `theme-colors.ts` + `theme-migration-contract.json` (TS y C#), `ThemeColors.cs`, `Palette.cs` (Orquestador) y `Palette.kt` (Gemini Hydrogen high, primer intento, 138/138 casos). El generador emite `PaletteReferenceTokens`/`PaletteReferenceClay`/`GeneratedPalettePresets` para Android. El renombrado `lilac-*` → estilo se hace cuando Luna termine de compilar las capturas base de Android.
- 2026-12-04 Puerta 1 aprobada (acento real en muestras, Personalizado en vivo). Crítica en frío: Menta/Verde ΔE 2,4 → semillas redistribuidas, test ΔE ≥ 5.
- 2026-12-04 F3: Web UI (Neon), Android (Neon), Windows (Orquestador). Windows aplica Personalizado al soltar el arrastre porque cambiar el color reconstruye la ventana.
- 2026-12-04 F3b (petición aprobada por el dueño vía otra sesión): intro animada «Colorful» antes de Novedades. Campo `intro` + `introFor` en el contrato de release notes (TS/C#/Kotlin). Web GSAP npm (Neon), Android Compose + Novedades nuevas (Neon), Windows Composition (Orquestador). Crédito pedido por el dueño: «Colorful nació de una idea de mile.rodrizz» (resumen de 0.9.0 y fotograma final de la intro).
- 2026-12-04 F4: revisor en frío (Opus) sin bloqueantes; correcciones en una ronda: Android (Neon) A1–A3, Windows A5/A6/A8/A9 y web A4/A7 (Orquestador), regla de contraste de `glassBorder` en los tres motores.
- 2026-12-04 F6: Luna (web y Android; su sandbox no encontró dotnet, así que Windows lo capturó el Orquestador con `--visual-check` aislado). La intro web se volvió a capturar con movimiento (Luna había capturado con reduced motion). F6 encontró en Windows la tesela de favoritas y el logo sin teñir, ambos corregidos sin tocar Lila. Puerta 2 publicada.
