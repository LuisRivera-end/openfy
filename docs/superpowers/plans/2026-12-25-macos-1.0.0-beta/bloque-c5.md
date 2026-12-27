# Bloque C5 · Openfy Link en el iPhone

> **Agentes:** GPT 6.3 Astra alto (C5a, conexión) y Gemini Neon alto (C5b, interfaz) | **Rama:** `codex/macos-1.0-c5` | **Depende de:** B2 | **Diseño:** [Openfy Link](../../specs/2026-12-25-openfy-link-design.md)

## Reparto

| C5a · Astra | C5b · Neon |
|---|---|
| `ios/Openfy/Link/Phone/`: `LinkChannelClient`, `PhoneLinkDriver`, `PhoneHandoffDriver`, `FileUploader`, `PairURL`, `PhoneIntents` | `UI/PairingView`, `SyncSettingsView`, `QRScannerView` |
| `Sync/SyncCoordinator`, `SyncClient`, `LanDiscovery`, `SyncEvents`, `PinnedSession` | `UI/MiniPlayerView`, `PlayerView`, `QueueView`, `LyricsView`, `RootView`, `SettingsView` |
| Pruebas | `UI/Shell/Notices` y `UI/Link/`: selector, tarjeta de continuar, control remoto, primera copia |

`PlayerView` tiene 1461 líneas. Neon solo cambia la fuente de datos a `PlaybackIntent` y añade el selector. El aspecto local no cambia: las capturas de iOS de A3 deben coincidir salvo en lo añadido.

## Requisitos de C5a

1. **Varios vínculos:** un `exchange` por vínculo, nunca dos a la vez sobre el mismo. Un PC apagado no retrasa a la Mac.
2. **Canal** abierto con Openfy activo o reproduciendo. Al suspenderse se cierra bien, sin gastar batería en reintentos. Espera entre reintentos: 1, 2, 5, 15 y 30 s.
3. **Descubrimiento:** distingue Mac y PC por `os`. Una dirección nueva solo se acepta si el pin coincide.
4. **`openfy://pair`:** valida tamaño, versión, direcciones privadas y caducidad. Siempre pide confirmación. Otras rutas se ignoran.
5. **Traspaso** en los dos sentidos con `PhoneHandoffDriver`. Al recibir con la app activa, prepara la sesión de audio antes de decir `ready`. Si no puede activar el audio, responde fallo y el origen sigue.
6. **Subida de archivos:** por partes, reanudable, con prioridad para lo que suena. Se detiene con poca batería (menos del 20 % sin cargar), salvo la canción en curso.
7. **Escucha:** cierra con el tiempo medido y pasa `carriedMs`.
8. **Volumen:** no se anuncia. La Mac no muestra control.
9. **App Intents** iguales a los de Mac, más «Continuar en mi Mac».

## Requisitos de C5b

1. «Tus equipos» sustituye a «Openfy en tu PC». Una tarjeta por equipo con sus preferencias; añadir Mac o PC.
2. **Vincular con un toque** es la primera opción. Seis cifras grandes, «¿Ves el mismo número en tu Mac?», «Coincide» y «No coincide». QR, código y dirección debajo.
3. **Primera copia** con partes, canciones, tamaño y progreso. Se puede cancelar sin perder lo copiado.
4. **Tarjeta de continuar** encima del mini. No tapa la lista ni aparece durante una escritura.
5. **Control remoto:** el mini y el reproductor muestran «En tu Mac». Salir devuelve la cola local intacta.
6. **Reintentar** en los errores que no son de reproducción, en las páginas de iOS. Cierra la diferencia pendiente de `alerts.md`.
7. Cuatro temas, claro y oscuro, Dynamic Type grande, VoiceOver y movimiento reducido.

## Pruebas

`SyncClientTests` y `OutboxTests` adaptadas a varios vínculos, `LinkChannelClientTests`, `PairURLTests`, `PhoneHandoffTests`, `LinkIntentsTests`, `CarPlayTests` y `RemotePlaybackTests` sin cambios. Capturas nuevas de cada pantalla.

## Terminado

Filas de C5 cubiertas; un iPhone sin Mac se comporta como la 0.19.5; CarPlay, pantalla de bloqueo y Bluetooth controlan el iPhone, nunca el equipo remoto.
