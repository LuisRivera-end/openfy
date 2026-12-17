# Fase 6 · Big Picture, Escenas y motion art

> **Agentes:** GPT `gpt-6.3-astra` medium (motion art, caché y reproducción) + Gemini 4 Neon medium (Big Picture y Escenas) | **Worktree:** `C:/Users/lelie/.codex/worktrees/openfy-ios-6/openfy` | **Rama:** `codex/ios-paridad-f6` | **QA visual:** GPT `gpt-6.1-terra`

Antes de empezar, aplica las reglas comunes de [README.md](README.md).

## Dependencias
Esta fase abre la ola 3, en paralelo con las fases 7 y 8, sin esperar a ninguna de las dos. Su arranque exige la ola 2 ya integrada: de ella vienen la fase 5 (el botón Big Picture y el fondo ambiente viven en el reproductor nuevo), la 4 con `UI/Detail/ArtistPage.swift` y `AlbumPage.swift` extraídos para las cabeceras, y la 3b con `PlaybackAppearanceView.swift`. La pregunta de abajo, respondida por el dueño, antes de empezar esta fase.

## Paralelismo en la ola 3 (compartidos secuenciales solo al integrar)
Los **módulos nuevos** de esta fase se desarrollan en paralelo con los de las fases 7 y 8. La **integración en archivos compartidos** (`UI/PlayerView.swift`, `UI/Detail/ArtistPage.swift`, `UI/Detail/AlbumPage.swift`, `UI/PlaybackAppearanceView.swift` y `UI/BigPicture/BigPictureView.swift`) es secuencial únicamente al combinar las ramas al cerrar la ola: **los archivos compartidos de esta fase se integran primero y los de la fase 7 después**, sobre esa base ya combinada. Ese orden de integración no bloquea el arranque ni el desarrollo en paralelo de la fase 7.

## Decisión pendiente del dueño (preguntar antes de empezar)
Fuente del motion art en iOS, que no tiene servidor: **(a, recomendada)** el teléfono consulta el mismo endpoint de Apple Music que usa el servidor, portando `server/utils/apple-motion.ts`, con caché propia en disco; o **(b)** solo cuando hay un PC vinculado, pidiéndolo por la LAN a `POST /api/motion/resolve` y `/api/motion/<key>.mp4`.

## Alcance de escritura
| Agente | Archivos |
|---|---|
| GPT Astra | nuevos `ios/Openfy/Motion/AppleMotion.swift`, `MotionArtStore.swift` (caché en `Caches/motion/`, límite 1 GB, se conservan las portadas de canciones descargadas), `LoopingVideoView.swift` (`AVPlayerLayer` en bucle, sin sonido), pruebas en `ios/OpenfyTests/` |
| Gemini Neon | nuevos `ios/Openfy/UI/BigPicture/BigPictureView.swift`, `KineticLyrics.swift`, `BigPictureScenes.swift`; en `ios/Openfy/UI/PlayerView.swift` solo el botón Big Picture y la portada animada; en `ios/Openfy/UI/Detail/ArtistPage.swift` y `AlbumPage.swift` solo la cabecera animada; `ios/Openfy/UI/PlaybackAppearanceView.swift` (activar las opciones «Portada animada» y «Estilo de Big Picture») |

## Referencia
- Android: `android/.../ui/MobileBigPicture.kt` (controles que se ocultan `:169-196`, `:326-330`, con/sin letra `:246-253`, toggle Clásico/Escenas `:257-261`, `:355-387`), `BigPictureScenes.kt` (`:603-713`), `AmbientArtwork.kt`; capturas `android-shots/38-reproductor-horizonte.png`, `39`.
- Contratos: `shared/utils/kinetic.ts` con `tests/fixtures/kinetic-lyrics-contract.json`; `docs/system/motion-art.md`; `server/utils/apple-motion.ts` y `motion-art.ts`.

## Requisitos
1. **Big Picture:** pantalla completa (y horizontal) con fondo ambiente, portada o motion art, título y artistas, y controles que se ocultan a los pocos segundos y vuelven al tocar. Con letra sincronizada muestra letra; sin ella, solo portada y metadatos.
2. **Estilos Clásico y Escenas:** Escenas con letras cinéticas (pila de palabras, Nunito Black, ya empaquetada en Android `res/font/nunito_black.ttf`), siguiendo `kinetic-lyrics-contract.json` (prueba en `ios/OpenfyTests/`).
3. **Motion art** en la portada del reproductor, en la portada de álbum y en la cabecera de artista: vídeo en bucle sin sonido sobre la imagen estática, que aparece solo cuando está listo. Cualquier respuesta inesperada del proveedor deja la portada estática. No se pide con datos móviles, con Modo de datos reducidos ni con la opción «Portada animada» apagada; se pausa al salir de pantalla.
4. Ajustes de «Reproducción y apariencia» activos: «Movimiento ambiente», «Portada animada», «Estilo de Big Picture».
5. Ninguna URL firmada ni consulta en los registros.

## Hecho cuando
- Pruebas del contrato cinético y de la caché (límite, conservar descargadas, fallo → estático) en verde en la CI que lanza el orquestador.
- Capturas de Big Picture en Clásico y Escenas, vertical y horizontal; el dueño lo ve funcionar en el iPhone con un álbum que tenga motion art.
- La rama está entregada (commit del orquestador) y, al combinar la ola 3, sus archivos compartidos quedan integrados antes que los de la fase 7; sin exigir la fusión de un PR por fase para que la 7 haya podido desarrollarse en paralelo.
