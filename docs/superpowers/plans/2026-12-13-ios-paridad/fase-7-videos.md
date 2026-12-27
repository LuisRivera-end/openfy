# Fase 7 · Vídeos musicales

> **Agente:** GPT `gpt-6.3-astra` medium | **Worktree:** `C:/Users/lelie/.codex/worktrees/openfy-ios-7/openfy` | **Rama:** `codex/ios-paridad-f7` | **Respaldo:** Gemini Neon medium | **QA visual:** GPT `gpt-6.1-terra`

Antes de empezar, aplica las reglas comunes de [README.md](README.md).

## Dependencias
Esta fase abre la ola 3, en paralelo con las fases 6 y 8, sin esperar a ninguna de las dos para desarrollar sus módulos nuevos. Su arranque exige la ola 2 ya integrada: de ella vienen la fase 5 (interruptor «Cambiar a vídeo» en el reproductor), la 3b (categoría Vídeos preparada en Buscar) y la 4 (`UI/Detail/ArtistPage.swift` extraído para la sección Vídeos). Solo la integración en archivos compartidos es secuencial **6 primero, 7 después**: al combinar la ola 3, los cambios de esta fase en `UI/PlayerView.swift`, `UI/Detail/ArtistPage.swift`, `UI/SearchView.swift` y `UI/BigPicture/BigPictureView.swift` se integran sobre la base ya combinada de la fase 6, sin que esa integración condicione el arranque ni el desarrollo en paralelo de esta fase.

## Alcance de escritura
Nuevos `ios/Openfy/Playback/MusicVideoSync.swift` (port de `shared/utils/music-video.ts`), `ios/Openfy/Playback/MusicVideoPlayer.swift`, `ios/Openfy/UI/Player/MusicVideoStage.swift`; en `ios/Openfy/Provider/` solo las llamadas nuevas a funciones que el paquete ya expone; en la integración de la ola 3, después de integrar los archivos compartidos de la fase 6, en `ios/Openfy/UI/PlayerView.swift` (interruptor), `ios/Openfy/UI/BigPicture/BigPictureView.swift` (interruptor en Big Picture), `ios/Openfy/UI/SearchView.swift` (categoría Vídeos), `ios/Openfy/UI/Detail/ArtistPage.swift` (sección Vídeos); `ios/OpenfyTests/MusicVideoContractTests.swift`. No se modifica `android/provider-js` (iOS lo reutiliza tal cual).

## Referencia
- El proveedor ya expone `searchVideos`, `getYouTubeArtistVideos`, `resolveMusicVideo` y `resolveYouTubeVideo` (`android/provider-js/index.ts:6-43`); iOS lo empaqueta con `scripts/build-ios-provider.mjs` y lo ejecuta en `ios/Openfy/Provider/ProviderRuntime.swift`.
- Contrato de sincronía: `shared/utils/music-video.ts` ↔ `desktop/Openfy.Core/MusicVideo.cs` ↔ `android/.../playback/MusicVideoSync.kt`, fixture `tests/fixtures/music-video-contract.json`.
- Android: `android/.../ui/MusicVideoStage.kt` (`:209`), interruptor en `FullPlayer.kt:197-211`, `:638-645`; captura `android-shots/57-glass-oscuro-reproductor.png` («Switch to video»).

## Requisitos
1. **Interruptor Canción/Vídeo** en el reproductor y en Big Picture: al pasar a vídeo, el vídeo sustituye a la portada y se sincroniza con el audio según el contrato (desfase, corrección, reanudación); al volver, el audio sigue sin cortes.
2. **Streaming solamente:** el vídeo nunca se escribe en disco ni se descarga; misma lista de hosts permitidos, límites y tiempos que el audio.
3. **Buscar:** categoría Vídeos con paginación. **Artista:** sección Vídeos con carrusel.
4. Tocar un vídeo desde Buscar o Artista abre el reproductor directamente en modo vídeo (como Android `OpenfyApp.kt:210-217`).
5. Con datos móviles se pregunta una vez antes de reproducir vídeo; con Modo de datos reducidos, vídeo desactivado.
6. Pantalla bloqueada y segundo plano: sigue el audio, el vídeo se pausa y se resincroniza al volver.

## Hecho cuando
- `MusicVideoContractTests` en verde contra la fixture compartida en la CI que lanza el orquestador.
- Capturas de la categoría Vídeos, la sección de artista y el reproductor en vídeo; sus rutas se preparan en esta rama y las añade al recorrido de la fase 2, como única escritora de ese cambio, quien integra la rama.
- La rama está entregada al terminar la fase (commit del orquestador); sus archivos compartidos se integran al cerrar la ola 3 después de los de la fase 6, sin que ese orden haya condicionado el desarrollo en paralelo.
- El dueño reproduce un vídeo en el iPhone, bloquea la pantalla y vuelve, sin perder la sincronía.
