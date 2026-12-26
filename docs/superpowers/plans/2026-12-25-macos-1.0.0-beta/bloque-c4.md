# Bloque C4 · Openfy Link en la Mac

> **Agente:** GPT 6.3 Astra alto | **Rama:** `codex/macos-1.0-c4` | **Depende de:** B2 | **Diseño:** [Openfy Link](../../specs/2026-12-25-openfy-link-design.md)

## Archivos

| Archivo en `macos/Openfy/Link/` | Contenido |
|---|---|
| `LinkIdentity.swift` | Certificado, clave y `serviceId` en archivo `0600`; pin |
| `LinkServer.swift` | Escucha, TLS, rutas, límites y cierre |
| `SyncRoutes.swift` | `pair`, `exchange` y `events` sobre `SyncHubStore` |
| `PairingService.swift` | Código, QR, número y aprobación |
| `LinkChannelServer.swift` | WebSocket, latido y envío |
| `LinkFileRoutes.swift`, `FileInbox.swift` | `HEAD`, `GET`, `PUT` y recepción |
| `BonjourAdvertiser.swift` | Anuncio y reanuncio al cambiar de red |
| `MacLinkDriver.swift` | Implementa `LinkDriver` |
| `HandoffDriver.swift` | Une `HandoffMachine` con `PlaybackController` |

## Requisitos

1. **Compatibilidad:** Android 0.19.5 se vincula y sincroniza con la Mac como si fuera un PC. Códigos, textos de error, cabeceras y límites iguales. Se comprueba contra `lan-sync-contract.json`.
2. **El servidor solo arranca** si hay dispositivos vinculados o se abre «Tus equipos». Se detiene al quitar el último.
3. **Validación antes de reservar memoria:** tamaño, método, ruta y token. Un cliente lento no ocupa más de una conexión de las 32 permitidas; máximo 4 por dispositivo.
4. **Hilos:** NIO no toca el hilo principal ni SQLite directamente. El estado del reproductor se copia una vez por cambio.
5. **Canal:** uno por dispositivo; el nuevo sustituye al anterior. Sin latido en 25 s se cierra. La cola de salida tiene tope: `state` antiguo se descarta, las órdenes y el traspaso no.
6. **Órdenes:** validadas, idempotentes y ejecutadas en orden. Límite de 20 por segundo. `playTracks` y `queueAdd` aceptan hasta 500 canciones.
7. **Traspaso:** exactamente el diagrama del diseño. Ante cualquier duda, el origen sigue sonando.
8. **Archivos:** el nombre lo decide la Mac a partir del hash. Escribe en temporal, comprueba tamaño y SHA-256, y mueve. Espacio libre con margen de 500 MB. Reanuda por desplazamiento.
9. **Reproducir un archivo que llega:** `AVAssetResourceLoaderDelegate` sobre la parte recibida, con el límite de `YouTubeResourceLoader`. Si se corta, `queue-recovery`.
10. **Primera copia:** en pausa si la Mac entra en reposo; continúa sola.
11. **Mac como cliente de Windows:** usa el `SyncCoordinator` compartido. La Mac no se vincula consigo misma ni con otra Mac: compara `serviceId` y `os`.
12. **Cambio de red, reposo y despertar:** reanuncia y acepta la reconexión en menos de 3 s.
13. **Cerrar la app:** deja de anunciar, avisa por el canal, cierra transferencias y espera como máximo 2 s.

## Pruebas

`MacSyncServerTests`, `PairingServiceTests` (intermediario con otro certificado, caducidad, bloqueo, dos a la vez), `HandoffTests`, `RemoteControlTests`, `LinkFilesTests` (hash falso, corte, disco lleno, rango inválido, nombre malicioso) y mensajes aleatorios contra el decodificador durante 60 s.

## Terminado

Filas de C4 cubiertas; 50 conexiones y desconexiones sin conexiones ni tareas vivas; Thread Sanitizer limpio.
