# Fase 5 · Reproductor de Openfy

> **Agentes:** GPT `gpt-6.3-astra` medium (fondo ambiente Metal, contratos y lógica) + Gemini 4 Neon medium (layout) | **Worktree:** `C:/Users/lelie/.codex/worktrees/openfy-ios-5/openfy` | **Rama:** `codex/ios-paridad-f5` | **QA visual:** GPT `gpt-6.1-terra`

Antes de empezar, aplica las reglas comunes de [README.md](README.md).

## Dependencias
Esta fase abre la ola 2, en paralelo con las fases 4 y 3b, sin esperar a ninguna de las dos. Su arranque exige la ola 1 ya integrada (entre ella, la 3a con `OpenfySheetMenu` e `IconCircleButton`) y la **Puerta 1 aprobada**; no exige la fase 4. «Cruce» ya está en `dev`: su escena (`ios/Openfy/Mix/MixScene.swift` y su uso dentro de `PlayerView`) se conserva y se recoloca, no se reescribe.

## Decisión del dueño (13/12/2026, literal)
«Reproductor de Openfy»: el layout de Android, con fondo ambiente, título a la izquierda, barra de progreso ondulada y una fila de iconos (Letras, Big Picture, Cola). Interruptor Canción/Vídeo. AirPlay pasa al menú ⋯ (o a un icono pequeño). Sin deslizador de volumen.

## Alcance de escritura
| Agente | Archivos |
|---|---|
| GPT Astra | nuevos `ios/Openfy/UI/Player/AmbientBackground.swift` y `AmbientShader.metal`, `ios/Openfy/Shared/Ambient.swift` (port de `shared/utils/ambient.ts`), `ios/Openfy/Shared/ImmersiveLayout.swift` (port de `shared/utils/immersive.ts`), `ios/OpenfyTests/AmbientContractTests.swift`, `ImmersiveLayoutContractTests.swift`, y el registro de esas fixtures en `ios/project.yml` si las pruebas las cargan como recurso |
| Gemini Neon | `ios/Openfy/UI/PlayerView.swift`, `ios/Openfy/UI/LyricsView.swift`, `ios/Openfy/UI/QueueView.swift`, `ios/Openfy/UI/AirPlayButton.swift`, nuevo `ios/Openfy/UI/Player/WavyProgress.swift` |

## Referencia
- Android: `android-shots/40-reproductor.png` a `47-menu-reproductor-junior.png`, `53`, `55`, `57`, `59`, `61`, `63`, `65`, `67`, `69`, `71` (reproductor en cada tema). Código: `android/.../ui/FullPlayer.kt` (cabecera `:592-620`, metadatos `:532-563`, transporte `:1134-1231`, onda `:1338-1346`, letras `TimedLyrics` `:1548-1583` y `:1718-1776`, cola `:1946-2134`), `AmbientBackground.kt`, `Ambient.kt`.
- Contratos: `shared/utils/ambient.ts` + GLSL de `app/lib/ambient-gl.ts` (gemelo HLSL en `desktop/Openfy.Windows/Graphics/ReactiveSurface.cs`), fixture `tests/fixtures/ambient-contract.json`; `shared/utils/immersive.ts` con `tests/fixtures/immersive-layout-contract.json`; letras `lyrics-contract.json` (ya portado en `ios/Openfy/Lyrics/`).
- iOS hoy: `output/ios-parity/inventory/ios.md` §7; capturas `video2/capturas/08-11.png` (letras sin resaltado en pausa, cola, menú del sistema que tapa la portada).

## Requisitos
1. **Fondo ambiente** en todos los temas, siempre oscuro como las demás zonas tintadas: shader Metal gemelo del GLSL (muestreo 64×64 de la portada, dos capas girando en sentidos opuestos, sin base negra, luminancia mínima 0,04 y oscurecimiento por luminancia media). Se congela al pausar, se detiene con la app en segundo plano y respeta movimiento reducido (imagen estática). La CPU calcula los parámetros con `Ambient.swift` y la prueba los compara con `ambient-contract.json`.
2. **Layout de `immersive.ts`:** portada, título y corazón a la izquierda, artistas enlazados por separado («Junior H › , Gael Valenzuela ›»), barra ondulada mientras suena y recta en pausa, tiempos, transporte (aleatorio inteligente, anterior, play/pausa en círculo blanco, siguiente, repetir) y fila de iconos **Letras · Big Picture · Cola** (Big Picture se activa en la fase 6). «Cambiar a vídeo» aparece cuando la fase 7 lo habilite.
3. **Sin deslizador de volumen.** AirPlay va como icono pequeño en la fila de iconos y también en el ⋯.
4. **⋯ en `OpenfySheetMenu`** (no menú del sistema): favorita, Reproducir a continuación, Añadir a la cola, descarga, Ir al álbum, Ir al artista, Añadir a playlist, Compartir, Temporizador (submenú), AirPlay y Ecualizador. Se conservan las opciones que solo tiene iOS.
5. **Letras:** líneas grandes en negrita alineadas a la izquierda, palabra activa resaltada y línea actual resaltada **también en pausa**, toque en una línea para saltar, desplazamiento automático que se detiene si el usuario desplaza.
6. **Cola:** «Ahora suena», «A continuación» con origen, «Siguiente vuelta»; reordenar por arrastre; ⋯ por fila; accesos Aleatorio, Repetir y Mixup con un único estilo de indicador activo.
7. Gesto de deslizar hacia abajo para cerrar; la escena «Cruce» sigue apareciendo en el mismo hueco que hoy.

## Hecho cuando
- Pruebas `AmbientContractTests` e `ImmersiveLayoutContractTests` en verde contra las fixtures compartidas en la CI que lanza el orquestador.
- Capturas del reproductor (portada, letras, cola, ⋯) en los cuatro temas comparadas con Android, sin errores de implementación abiertos; sus rutas se preparan en esta rama y las añade al recorrido de la fase 2, como única escritora de ese cambio, quien integra la rama.
- La rama está entregada al terminar la fase (commit del orquestador) para combinarla al cerrar la ola 2 en el orden de integración.
- El dueño comprueba en el iPhone: fondo animado que se congela al pausar, letras con línea activa en pausa, AirPlay accesible.
