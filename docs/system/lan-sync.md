# Sincronización local de Android y iPhone con el PC

> **Categoría:** Sistema general · Sincronización | **Plataformas:** Windows, macOS (beta), Android, iOS, Servidor/Navegador | **Tipo:** Arquitectura, protocolo y seguridad | **Estado:** Sincronización local sin cuenta, separada de las sesiones de Amigos en 1.0.0 | **Código:** `server/utils/device-sync.ts`, `server/api/sync/v1/`, `shared/types/sync.ts`, `shared/utils/lan-sync.ts`, `desktop/Openfy.Windows/Services/`, `android/.../sync/`

Android y iPhone se vinculan con el PC en la misma red Wi-Fi. En Windows y en el navegador del propio PC, **Ajustes → Sincronización local** mantiene la ruta interna `/settings/android`. Permite vincular un teléfono, consultar su última conexión y elegir si se sincronizan la biblioteca y el historial. **Desvincular del PC** retira ese permiso local. Las sesiones de [Amigos](social.md) se administran de forma independiente. Diseño completo en `docs/superpowers/specs/2026-12-07-android-lan-sync-design.md`; contrato y reparto en `docs/superpowers/plans/2026-12-07-android-lan-sync-plan.md`.

La vinculación LAN mantiene su propio protocolo. Los QR de [Amigos](social.md) intercambian una invitación social y nunca autorizan el acceso a la biblioteca del PC. El catálogo privado de la cuenta usa otro servidor y admite solo referencias de música de catálogo. No se comparten archivos, rutas ni la telemetría LAN por ese canal.

## Piezas

- **Nitro sigue en loopback** (`127.0.0.1`). `server/middleware/private.ts` no cambia para la biblioteca, el streaming ni la PWA.
- **Listener TLS dedicado.** Es el único que escucha en la red:
  - Con Windows, lo abre `Openfy.exe` (`SyncLanServer`) antes de arrancar Node y pasa la identidad por variables de entorno.
  - Sin escritorio (`npm start`, Linux), lo abre el propio Node.
- El listener reenvía a `http://127.0.0.1:<puerto de Nitro>` copiando solo `Authorization`, `Content-Type`, `Content-Length` y `Accept`. Nunca añade cabeceras `X-Forwarded-*`. Si Nitro no responde, devuelve `503`.

- **En la Mac no hay Node.** La app abre el mismo servicio con SwiftNIO (`macos/Openfy/Link/`) y responde a estas rutas igual que el PC. Android se vincula con ella sin cambios. El iPhone usa además las rutas de [Openfy Link](openfy-link.md). La Mac también puede vincularse como cliente con un PC.

## Rutas LAN

En el PC, solo tres rutas; cualquier otra devuelve `404`:

- `POST /api/sync/v1/pair`: vinculación con el código.
- `POST /api/sync/v1/exchange` (Bearer): biblioteca, preferencias y telemetría.
- `GET /api/sync/v1/events` (Bearer): SSE; se reenvía en streaming hasta que cierre cualquiera de los dos lados. El servidor envía un primer `: ping` al abrir y otro cada 25 s, porque iOS y macOS pueden retener la respuesta hasta recibir el primer byte del cuerpo.

Límites: 8 MB por cuerpo (16 KB en `pair`), 16 KB de cabeceras, sin `Transfer-Encoding: chunked` (`411`) y 15 s de timeout de lectura.

Las rutas de la interfaz local solo responden a loopback. Si llegan por `OPENFY_ORIGIN`, devuelven `403 errors.syncLoopbackOnly`:

- `POST /api/sync/pairing`: genera código, QR y datos de red.
- `GET /api/sync/devices`, `PATCH /api/sync/devices/:id`, `DELETE /api/sync/devices/:id`.

Los métodos del pipe tienen las mismas formas: `createPairing`, `listSyncDevices`, `updateSyncDevice` y `revokeSyncDevice`.

## Puerto e identidad

- Puerto preferido **37421**. Si está ocupado, el listener usa un puerto libre (`0`) y lo anuncia.
- TLS 1.2 o superior con un certificado autofirmado ECDSA P-256, CN `Openfy`, válido 20 años.
- La identidad la genera y guarda el dueño del socket:
  - Escritorio: `<stateDir>\sync-identity.json`, con la clave privada protegida por DPAPI de usuario.
  - Independiente: `<OPENFY_DATA_DIR>/sync-identity.json`, con permisos 0600.
- El `serviceId` es un UUID permanente de esa biblioteca.

## Pin SPKI

El `pin` es `base64(sha256(DER del SubjectPublicKeyInfo))`: 44 caracteres en Base64 estándar con relleno. Android no confía en la IP. Guarda `serviceId` y `pin`, y solo acepta un certificado cuyo `pin` coincida. Así un cambio de IP por DHCP no rompe la vinculación.

## Descubrimiento

- **Windows:** anuncia `Openfy <equipo>._openfy._tcp.local` con `DnsServiceRegister` de `dnsapi.dll`, en el puerto real, con TXT `v=1`, `id=<serviceId>` y `name=<equipo>`.
- **Android:** busca con `NsdManager`. No necesita permisos de ubicación.
- **macOS:** se anuncia con `NetService` y los mismos datos. Necesita el permiso de red local; sin él, «Tus equipos» lo avisa.
- El modo independiente no anuncia mDNS.

## Vinculación

Hay tres vías en Windows (**Ajustes → Sincronización local**) y el mismo código sirve para las tres:

1. **QR.** Contiene `{"v":1,"id","name","ips","port","pin","code"}`. Lo calcula el servidor (`qrcode`, nivel M) y Windows y la web solo lo dibujan. Es la única vía con pin verificado de antemano.
2. **PC detectado + código.** Android encuentra el PC por mDNS y pide el código `XXXX-XXXX`: 8 caracteres de `23456789ABCDEFGHJKMNPQRSTUVWXYZ`, válido 5 minutos, un solo uso, máximo 10 pendientes. Se normaliza quitando espacios y guiones.
3. **Dirección manual.** `IPv4[:puerto]`, con 37421 por defecto, más el código.

En las vías 2 y 3 Android acepta el certificado que presente el PC la primera vez (TOFU, confianza al primer uso), guarda su `pin` y desde entonces solo confía en ese `pin`.

Los vínculos antiguos por Tailscale no tienen `pin`. Android los borra al arrancar y muestra una vez el aviso `lanSync.legacyNotice`.

## Preferencias y telemetría

- Cada vínculo tiene dos preferencias: `syncLibrary` (biblioteca) y `syncTelemetry` (historial de escucha).
- Cada cambio fija `preferencesUpdatedAt`. Gana el valor con `preferencesUpdatedAt` mayor; en empate se conserva el guardado. Cambiar `syncTelemetry` fija también `telemetryConfirmedAt`.
- Con `syncLibrary: false`, `exchange` devuelve `changes: []` y responde `409 errors.syncLibraryDisabled` si llegan operaciones.
- Con `syncTelemetry: false` no se ingiere ni se devuelve telemetría.
- **Cadencia del historial en Android:** la app guarda la escucha cada 15 s. Con la app visible se envía tras 2 s. En segundo plano y sonando, los envíos se agrupan cada 5 minutos desde el último intercambio. Al pausar o volver a la app se envía lo pendiente. Los cambios de la biblioteca conservan siempre los 2 s. iOS todavía envía cada guardado tras 2 s.
- Las sesiones del teléfono llegan como entradas `portable` (`{ source: 'portable', hash, title, artist, album, durationMs }`), sin ids locales. La clave de reproducción es `portable:<hash>`. Los lectores la resuelven por `tracks.hash` si la pista existe en el PC; si no, usan los metadatos, como con YouTube.
- Desactivar `syncTelemetry` desde cualquier extremo **purga** de forma reversible: el PC borra las sesiones del teléfono y reconstruye `listening_days`; el teléfono borra las remotas y resta sus minutos de `ListeningRow`. Reactivar vuelve a enviar todo desde cero (cursores a 0).
- Cuando una lista entra en conflicto al sincronizarse desde un dispositivo vinculado (Android o iOS), el servidor conserva una copia nombrada `«<lista> (conflicto <dispositivo>)»` usando el nombre real del dispositivo vinculado (en lugar de «Android» fijo).

## Álbumes guardados

Los álbumes guardados completos viajan en el mismo `exchange`, fuera del diario de operaciones:

- El teléfono envía `savedAlbums` (tandas de 10; el PC acepta hasta 50) y `savedAlbumsCursor`, solo con `syncLibrary` activo.
- El PC responde `savedAlbums: { accepted, changes, cursor, hasMore }`. `accepted` repite el `updatedAt` recibido, y el teléfono deja de marcar ese cambio como pendiente si no lo ha vuelto a editar.
- Cada registro lleva el álbum completo: `id`, `title`, `artists`, `artwork`, `year`, `songs`, `savedAt`, `updatedAt` y `deleted`. En cada canción, `album`, `artwork` y `duration` deben aparecer aunque valgan `null`.
- Gana el `updatedAt` mayor; en empate se conserva el guardado. Una edición siempre supera a la versión que ya tenía el dispositivo, aunque su reloj vaya atrasado.
- Quitar un álbum deja una marca de borrado sin canciones, para que los demás dispositivos lo quiten.
- Al vincular de nuevo, el teléfono vuelve a ofrecer todos sus álbumes.
- Un PC con una versión anterior no devuelve `savedAlbums`: los cambios quedan pendientes hasta que se actualice.

Las reglas están fijadas por `tests/fixtures/saved-albums-contract.json`.

## Esquema y migración

- SQLite pasa al **esquema 10** (`PRAGMA user_version`). Añade a `sync_devices` las columnas de preferencias, `telemetry_cursor` y `listening_device_id`, y crea `listening_changes`, que registra cada versión nueva de una sesión. La migración rellena una fila por sesión existente.
- El **esquema 12** añade la tabla `saved_albums`. En Android equivale a Room 8 y en iOS a la migración `v7-saved-albums`.
- El **esquema 14** añade `stamp` a favoritas y playlists, un [reloj por dispositivo](openfy-link.md#cambios-y-conflictos) opcional. En iOS y Mac equivale a la migración `v9-sync-links`.
- `maxLibrarySchema` y `maxSchema` valen 14 en `scripts/package-desktop.ps1`, `server/utils/update-maintenance.ts`, `server/utils/desktop-bridge.ts` y `desktop/Openfy.Setup/Transaction.cs`.

## Variables de entorno

- `OPENFY_SYNC_LAN`: `desktop` (Openfy.exe posee el socket), `off` (no abre el listener) o ausente (Node lo abre si no hay pipe de escritorio).
- Con escritorio, Openfy.exe también pasa `OPENFY_SYNC_SERVICE_ID`, `OPENFY_SYNC_PIN`, `OPENFY_SYNC_PORT` (puerto real) y `OPENFY_SYNC_NAME` (nombre del equipo).
- Todos los arneses de prueba (`tests/helpers/server.mjs`, Vitest y scripts de QA) usan `OPENFY_SYNC_LAN=off`, salvo el host de Android.

## Limitaciones

- El modo independiente no anuncia mDNS: hay que usar QR o dirección manual.
- La vinculación por código es confianza al primer uso. Solo el QR verifica el pin antes de conectar.
- «Más reproducidas» en Android aún no muestra pistas portables sin copia local.
