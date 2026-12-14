# Fases de la paridad iOS · encargos por fase

> **Plan:** [`../2026-12-13-ios-paridad-openfy.md`](../2026-12-13-ios-paridad-openfy.md) | **Orquestación:** skill `orquestacion-agentes` | **Actualizado:** 14/12/2026

Cada archivo es un encargo autosuficiente: se entrega tal cual al agente indicado, junto con las reglas comunes de abajo. El orquestador (Claude o, sin Claude, GPT Astra con el dueño haciendo los commits) crea el worktree, revisa el diff, lanza la CI de iOS y hace el commit.

| Fase | Archivo | Agente | Depende de | Estado |
|---|---|---|---|---|
| 0 · Fallos del vídeo | [fase-0-fallos.md](fase-0-fallos.md) | GPT Astra medium | — | Lista |
| 1 · Descargas completas | [fase-1-descargas.md](fase-1-descargas.md) | GPT Astra medium | — | Lista |
| 2 · Cáscara de Openfy | [fase-2-cascara.md](fase-2-cascara.md) | Gemini Neon medium | — («Cruce» ya está en `dev`) | Lista |
| 3 · Componentes y pantallas | [fase-3-componentes-y-pantallas.md](fase-3-componentes-y-pantallas.md) | 3a Neon · 3b reparto | 3b tras 1, 2 y 3a | 3a lista |
| 4 · Álbum, artista y colecciones | [fase-4-detalle.md](fase-4-detalle.md) | Gemini Neon medium | 0, 1, 3a | Bloqueada |
| 5 · Reproductor de Openfy | [fase-5-reproductor.md](fase-5-reproductor.md) | GPT Astra + Neon | 3a | Bloqueada |
| 6 · Big Picture, Escenas y motion art | [fase-6-big-picture.md](fase-6-big-picture.md) | GPT Astra + Neon | 5 | Bloqueada |
| 7 · Vídeos musicales | [fase-7-videos.md](fase-7-videos.md) | GPT Astra medium | 5 | Bloqueada |
| 8 · Recap y Más reproducidas | [fase-8-recap.md](fase-8-recap.md) | Neon + GPT Astra | 1, 3a | Bloqueada |
| 9 · Integración, QA y versión | [fase-9-integracion.md](fase-9-integracion.md) | Orquestador + GPT terra | Todas | Al final |
| A · Android y Windows reciben lo de iOS | [fase-A-android-windows.md](fase-A-android-windows.md) | Sesión aparte | — | En curso |

Olas: **1** = 0, 1, 2, 3a (archivos disjuntos, en paralelo) · **2** = 4, 5, 3b · **3** = 6, 7, 8 · **4** = 9.

## Reglas comunes (se pegan al principio de cada encargo)

- **Paso 0:** lee las skills de `E:/openfy/output/colorful-qa/toolkit/skills-pack/` (`frontend-design`, `design-system`, `accessibility-review`, `design-critique`). En el mensaje final cita dos reglas aplicadas de cada una.
- **Plan y evidencia:** plan en `E:/openfy/docs/superpowers/plans/2026-12-13-ios-paridad-openfy.md`. Evidencia (solo en el PC del dueño) en `E:/openfy/output/ios-parity/`: vídeos y fotogramas del iPhone (`video/`, `video2/`), análisis (`inventory/video-ios.md`, `inventory/video2-ios.md`), inventarios de código (`inventory/ios.md`, `inventory/android-windows.md`) y 75 capturas de Android (`android-shots/`, hojas en `android-shots/sheets/`).
- **Dónde trabajar:** en el worktree que crea el orquestador: `git worktree add -b feat/ios-paridad-fN E:/openfy-ios-fN dev`. No toques `E:/openfy` ni otros worktrees.
- **Git:** los agentes no hacen commits ni tocan el índice.
- **Un escritor por archivo:** solo puedes editar los archivos de «Alcance de escritura» de tu fase. Si necesitas otro, dilo en el mensaje final; no lo edites.
- **Idiomas:** textos de interfaz en español (es-MX, como el resto de la app iOS); código y comentarios en inglés. UTF-8 sin mojibake (el orquestador busca `Ã`, `Â`, `â€`).
- **Compilación:** Swift no compila en Windows. No intentes `xcodebuild`. Escribe código para Xcode 26 con objetivo iOS 17 (`if #available` para APIs de iOS 18/26). Revisa a mano imports, firmas y opcionales.
- **Archivos nuevos:** dentro de `ios/Openfy/` (XcodeGen incluye la carpeta entera; `ios/project.yml` solo se toca si la fase lo dice).
- **Pruebas:** unitarias en `ios/OpenfyTests/` con el estilo de las existentes. Las pantallas nuevas se añaden al recorrido de capturas (`ios/Openfy/App/ScreenshotFixtures.swift` y `ios/OpenfyUITests/ScreenshotTests.swift`) solo en la fase que tenga esos archivos en su alcance.
- **Verificación en CI (la hace el orquestador):** `gh workflow run ios.yml --ref feat/ios-paridad-fN`, luego `gh run download <id> -n capturas-ios -D output/ios-parity/fN/capturas` y comparar con `android-shots/`.
- **Temas:** todo debe verse bien en Clásico, Glass, Clay y Minimal, claro y oscuro, con movimiento reducido y Dynamic Type grande. Colores solo desde `@Environment(\.openfyColors)` y radios desde `Theme/ThemeTokens.swift`; nunca literales. `Theme/ThemesGenerated.swift` es generado: no se edita.
- **Cuota:** si te quedas sin cuota, detente y dilo; el orquestador pausa la fase y avisa al dueño (no se cambia de modelo sin su permiso).
- **Mensaje final:** archivos creados o cambiados con un resumen por archivo, pruebas añadidas, cómo verificarlo, objeciones (solo informadas, sin aplicarlas) y las reglas de las skills.
