# Fase 8 · Recap anual y Más reproducidas completas

> **Agentes:** GPT `gpt-6.3-astra` medium (agregados, contrato y datos) + Gemini 4 Neon medium (historia visual) | **Worktree:** `C:/Users/lelie/.codex/worktrees/openfy-ios-8/openfy` | **Rama:** `codex/ios-paridad-f8` | **QA visual:** GPT `gpt-6.1-terra`

Antes de empezar, aplica las reglas comunes de [README.md](README.md).

## Dependencias
Esta fase abre la ola 3, en paralelo con las fases 6 y 7, sin esperar a ninguna de las dos. Su arranque exige la ola 2 ya integrada: la fase 4 aporta la cabecera de colección de Más reproducidas y la 3b dejó `HomeView.swift` reestructurada con el punto de inserción de «Sugerencias para ti», sobre lo que se integra la tarjeta de Recap en Inicio; la ola 1 integrada aporta la fila de acciones de la fase 1 y los componentes de la 3a.

## Alcance de escritura
| Agente | Archivos |
|---|---|
| GPT Astra | nuevos `ios/Openfy/Recap/Recap.swift` (port de `shared/utils/recap.ts`), `RecapRepository.swift` (consultas sobre el historial local), `RecapShare.swift` (imagen para compartir), `ios/Openfy/Library/LibraryQuery.swift` (solo agregados de escucha), `ios/OpenfyTests/RecapContractTests.swift` |
| Gemini Neon | nuevos `ios/Openfy/Recap/RecapStoryView.swift`, `RecapHomeCard.swift`, `RecapSpotlight.swift`; `ios/Openfy/UI/MostPlayedView.swift` (cuerpo: periodos, estadísticas, facetas y orden); `ios/Openfy/Home/HomeView.swift` (solo insertar `RecapHomeCard` en «Sugerencias para ti», sin tocar el resto de la pantalla de la 3b) |

## Referencia
- Regla compartida: `shared/utils/recap.ts` con `tests/fixtures/recap-contract.json`.
- Android: `android/.../recap/` (`Recap.kt`, `RecapStoryOverlay.kt`, `RecapSpotlight.kt`, `RecapHomeCard.kt`, `RecapArtistPhotos.kt`, `RecapAudioPlayer.kt`, `RecapShareRenderer.kt`); Más reproducidas `DetailScreen.kt:540-618`; captura `android-shots/16-mas-reproducidas.png`. Windows: `desktop/Openfy.Windows/Views/MainWindow.Recap.cs` y `MainWindow.Listening.cs`.
- Datos de iOS: `ios/Openfy/Library/ListeningClock.swift` (regla del 90 %, `listening-contract.json`) y la migración `v5-listening-index` de `LibraryDatabase`.

## Requisitos
1. **Más reproducidas:** periodos 7 días, 30 días, Este año y Todo; minutos y reproducciones del periodo; facetas (canciones, artistas, álbumes) y orden por reproducciones o minutos; «Cargar 50 más»; mosaico de portadas en la cabecera.
2. **Recap anual:** historia a pantalla completa con las mismas tarjetas y reglas que Android (minutos totales, canción, artista y álbum principales, géneros, momentos destacados), avance por toque y por tiempo, pausa al mantener pulsado, fragmentos de audio como Android y botón Compartir con imagen generada.
3. **Tarjeta de Recap** en Inicio, primera de «Sugerencias para ti» cuando haya Recap del año, integrada en `HomeView.swift` sobre la estructura que dejó la fase 3b, y enlace desde Más reproducidas.
4. **Datos:** el historial local de iOS; si hay un PC vinculado con sincronización de historial activa, se suma el historial sincronizado sin contar dos veces la misma escucha.
5. Sin historial suficiente, estado vacío con el progreso («Escucha N minutos más para tu Recap»).

## Hecho cuando
- `RecapContractTests` en verde contra `recap-contract.json`, con datos de prueba en memoria, en la CI que lanza el orquestador.
- Capturas de Más reproducidas por periodo y de cada tarjeta del Recap; sus rutas se preparan en esta rama y las añade al recorrido de la fase 2, como única escritora de ese cambio, quien integra la rama.
- La tarjeta de Recap aparece en Inicio integrándose en `HomeView.swift`, sin rehacer la pantalla de la fase 3b.
- La rama está entregada al terminar la fase (commit del orquestador) para combinarla al cerrar la ola 3 en el orden de integración.
- El dueño abre su Recap en el iPhone y lo comparte.
