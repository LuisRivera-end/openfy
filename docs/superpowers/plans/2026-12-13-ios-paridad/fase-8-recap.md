# Fase 8 · Recap anual y Más reproducidas completas

> **Agentes:** GPT `gpt-6.3-astra` medium (agregados, contrato y datos) + Gemini 4 Neon medium (historia visual) | **Worktree:** `E:/openfy-ios-f8` | **Rama:** `feat/ios-paridad-f8` | **QA visual:** GPT `gpt-6.1-terra`

Antes de empezar, aplica las reglas comunes de [README.md](README.md).

## Dependencias
Fase 1 (fila de acciones de Más reproducidas) y 3a (componentes). Fase 3b para la tarjeta de Recap en Inicio; si aún no está, la tarjeta se integra en la fase 9.

## Alcance de escritura
| Agente | Archivos |
|---|---|
| GPT Astra | nuevos `ios/Openfy/Recap/Recap.swift` (port de `shared/utils/recap.ts`), `RecapRepository.swift` (consultas sobre el historial local), `RecapShare.swift` (imagen para compartir), `ios/Openfy/Library/LibraryQuery.swift` (solo agregados de escucha), `ios/OpenfyTests/RecapContractTests.swift` |
| Gemini Neon | nuevos `ios/Openfy/Recap/RecapStoryView.swift`, `RecapHomeCard.swift`, `RecapSpotlight.swift`; `ios/Openfy/UI/MostPlayedView.swift` (cuerpo: periodos, estadísticas, facetas y orden) |

## Referencia
- Regla compartida: `shared/utils/recap.ts` con `tests/fixtures/recap-contract.json`.
- Android: `android/.../recap/` (`Recap.kt`, `RecapStoryOverlay.kt`, `RecapSpotlight.kt`, `RecapHomeCard.kt`, `RecapArtistPhotos.kt`, `RecapAudioPlayer.kt`, `RecapShareRenderer.kt`); Más reproducidas `DetailScreen.kt:540-618`; captura `android-shots/16-mas-reproducidas.png`. Windows: `desktop/Openfy.Windows/Views/MainWindow.Recap.cs` y `MainWindow.Listening.cs`.
- Datos de iOS: `ios/Openfy/Library/ListeningClock.swift` (regla del 90 %, `listening-contract.json`) y la migración `v5-listening-index` de `LibraryDatabase`.

## Requisitos
1. **Más reproducidas:** periodos 7 días, 30 días, Este año y Todo; minutos y reproducciones del periodo; facetas (canciones, artistas, álbumes) y orden por reproducciones o minutos; «Cargar 50 más»; mosaico de portadas en la cabecera.
2. **Recap anual:** historia a pantalla completa con las mismas tarjetas y reglas que Android (minutos totales, canción, artista y álbum principales, géneros, momentos destacados), avance por toque y por tiempo, pausa al mantener pulsado, fragmentos de audio como Android y botón Compartir con imagen generada.
3. **Tarjeta de Recap** en Inicio, primera de «Sugerencias para ti» cuando haya Recap del año, y enlace desde Más reproducidas.
4. **Datos:** el historial local de iOS; si hay un PC vinculado con sincronización de historial activa, se suma el historial sincronizado sin contar dos veces la misma escucha.
5. Sin historial suficiente, estado vacío con el progreso («Escucha N minutos más para tu Recap»).

## Hecho cuando
- `RecapContractTests` en verde contra `recap-contract.json`, con datos de prueba en memoria.
- Capturas de Más reproducidas por periodo y de cada tarjeta del Recap.
- El dueño abre su Recap en el iPhone y lo comparte.
