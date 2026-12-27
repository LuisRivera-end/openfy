# Bloque C2 · Reproductor, Big Picture, Escenas y Recap

> **Agentes:** Gemini Neon alto (C2a, interfaz) y GPT 6.3 Astra alto (C2b, ventanas, vídeo y ciclo de vida) | **Rama:** `codex/macos-1.0-c2` | **Depende de:** B

## Reparto

| | C2a · Neon | C2b · Astra |
|---|---|---|
| `macos/Openfy/Player/` | `ExpandedPlayer`, `QueuePanel`, `LyricsPanel`, `DevicePicker`, `VolumeControl` | `VideoStage`, `AirPlayPicker` |
| `macos/Openfy/BigPicture/` | `BigPictureClassic`, `BigPictureDock` | `BigPictureWindow`, `ScenesHost`, `RecapWindow` |
| Compartidos | `MixCrossSceneView`, `TimedLyricsText`, `WavyProgress`, `AmbientBackground`, `KineticLyrics` | `SceneStudio`, `BigPictureScenes`, `LoopingVideoView`, `RecapWebView`, `RecapAudioPlayer`, `RecapMovieExport` |

Ningún archivo tiene dos autores. `MusicVideoQueue` y `PlayerGestures` de iOS no se tocan: su función pasa a `QueuePanel` y `ExpandedPlayer`.

## Requisitos de C2a

1. Todo pasa por `PlaybackIntent`, para que controlar el iPhone use la misma interfaz. Cuando el destino es otro equipo, su nombre está siempre visible y lo que no puede hacer desaparece.
2. `ImmersiveLayout` decide la composición. No se inventan puntos de cambio.
3. **Cola:** mismas secciones y textos que iOS. Reordenar con arrastre y con ⌥↑ ⌥↓.
4. **Letras:** seguimiento, palabra activa y «Seguir reproducción». Un clic en una línea salta. El desplazamiento de la persona detiene el seguimiento.
5. **Progreso:** arrastrar, flechas con foco y valor accesible en minutos y segundos.
6. **Cruce:** las tres disposiciones en marco horizontal según `mix-scene-contract`.
7. **Reposo de Big Picture:** tiempos y posiciones de `big-picture.md`; el puntero se oculta y vuelve al moverlo.
8. Lee la posición solo donde se dibuja. Ninguna vista grande observa `PlaybackClock.position`.

## Requisitos de C2b

1. **Una sola** ventana de Big Picture y una de Recap. Volver a abrir la trae al frente. Al cerrar se libera la ventana entera y se comprueba con una referencia débil.
2. **Pantalla completa** en el monitor donde estaba la ventana. Si se desconecta, pasa a la pantalla principal sin cerrarse.
3. **Pantalla despierta** solo con Big Picture visible y música en marcha.
4. **Escenas:** `#stage-mac` y `#settings-mac`, reloj a 60 Hz solo mientras se ve y suena, mensajes con un envío pendiente como máximo. Si el proceso web cae, entra el respaldo nativo y el siguiente intento es a petición de la persona.
5. `WKWebView`: mensajes, delegado, tareas y carga se retiran al cerrar. Un retenedor débil para el manejador, porque `WKUserContentController` retiene.
6. **Vídeo:** el escenario se mueve entre ampliado, pantalla completa y Big Picture sin crear otro reproductor ni reiniciar. Una sola instancia de `MusicVideoPlayer`.
7. **Recap:** teclado (← → Espacio Esc), exportar con `NSSavePanel` y compartir. Conserva el arreglo de `RecapSchemeHandler`: ninguna sesión de red se crea en `deinit`.
8. Ventana tapada, minimizada o en otro espacio (`occlusionState`): se detienen dibujo, vídeo decorativo y analizador.

## Pruebas

`MacVolumeTests`, `BigPictureWindowTests`, `SceneStudioTests` en Mac, `RecapSchemeHandlerTests`, `RecapScenariosTests`, `MusicVideoContractTests`. Prueba de 50 aperturas y cierres de cada ventana con referencia débil a `nil`.

## Terminado

Filas de C2 cubiertas; memoria estable tras 50 ciclos con Escenas en 3D, vídeo y Recap; ningún dibujo con la ventana oculta.

## Paridad de diseño

Cumple todas las filas de [paridad-diseno.md](paridad-diseno.md): estructura y funciones de escritorio de Windows, vistas de iOS con controles de macOS. Compara cada pantalla con su captura de iOS y de Windows antes de entregar.
