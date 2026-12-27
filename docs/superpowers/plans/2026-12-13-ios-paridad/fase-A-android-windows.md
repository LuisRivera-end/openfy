# Fase A · Android y Windows reciben lo de iOS

> **Sesión:** «Funciones de iOS en Android y Windows» | **Rama:** `claude/ios-funciones-android-650848` | **Versión:** 0.18.0 | **Estado (14/12/2026):** seis funciones hechas; búsqueda de Windows en corrección; pendiente de PR a `dev`

Esta fase va en sentido contrario a las demás: lleva a Android, y a Windows donde aplica, seis funciones que iOS ya tenía. No toca `ios/`. La aprobó el dueño el 13/12/2026 y se trabaja en una sesión aparte, orquestada con la skill `orquestacion-agentes`.

## Alcance

| # | Función | Android | Windows | Commits |
|---|---|---|---|---|
| 1 | Temporizador de apagado (5/15/30/45/60 min y «Al terminar la canción») | Sí | Sí | `c6395a2`, `3191ad3` |
| 2 | «Reproducir a continuación» en el ⋯ de canción | Sí | Sí | `08908b8`, `fe9f75e` |
| 3 | Compartir canción (enlace de YouTube Music; en Windows «Copiar enlace») | Sí | Sí | `08908b8`, `fe9f75e` |
| 4 | Gestos de deslizar en filas (cola, favorita, quitar de playlist) | Sí | — | `d2c9f39`, `b6cbed0`, `c8070f0`, `440bb78` |
| 5 | Sugerencias mientras escribes en Buscar (endpoint del servidor + regla compartida con fixture) | Sí | Sí | `c6eb7c7`, `08908b8`, `fe9f75e`, `bca385f`, `bd8ad5a`, `c629772` |
| 6 | Menú ⋯ de álbum (reproducir, aleatorio, a continuación, a la cola, descargar, acerca de) | Sí | Sí | `a669d24`, `fe9f75e` |

Textos en `9f85329`; Novedades 0.18.0 y documentación en `6aac556`; correcciones de la revisión en `59d48cd`, `92ff698`, `f4881c9`; `dev` (con «Cruce» 0.17.0 y las fases iOS 3-5) fusionado en `a823b2d`.

## Restricciones que se respetaron
- El temporizador de Android vive en `playback/SleepTimer.kt`, `PlaybackService` y `ui/Sheets.kt`, sin tocar `FullPlayer.kt`, `MobileBigPicture.kt` ni `SettingsScreen.kt` (archivos de «Cruce»).
- GPT se quedó sin cuota el 13/12; por decisión del dueño se esperó a que volviera, sin pasar sus piezas a Gemini.

## QA
- Windows: QA de uso con computer use sobre el exe instalado, abierto con `--data-dir`, `--state-dir` y `--port 4191` temporales: 14 pasos bien, 0 fallos (`output/cu-qa/2026-12-14-0.18.0-aislada/informe.md`).
- La app instalada del dueño tiene 0.18.0 de esta rama (el dueño pidió instalarla).
- **Defecto abierto:** en Windows, la primera búsqueda no mostraba sugerencias ni resultados y la segunda sí. Hay tres commits de corrección (`bca385f`, `bd8ad5a`, `c629772`); falta confirmarlo con el dueño en su app.

## Pendiente para cerrar
1. Confirmar en la app del dueño que la primera búsqueda de Windows funciona.
2. Capturas de Android en el emulador de las seis funciones (dejarlo en Clásico).
3. Tests (`npm test`, `dotnet test desktop/Openfy.Tests`, `testDebugUnitTest`) en verde sobre la rama ya fusionada con `dev`.
4. PR a `dev` solo con el visto bueno del dueño.

## Relación con las fases de iOS
- La regla de sugerencias (servidor y fixture) puede reutilizarla iOS en la fase 3b para las sugerencias de Buscar.
- El estilo de los gestos de deslizar en Android (fila que no se encoge, chip opaco) es la referencia para corregir los de iOS en la fase 4.
