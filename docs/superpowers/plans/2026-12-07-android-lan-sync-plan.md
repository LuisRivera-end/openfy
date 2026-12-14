# Sincronización LAN sin Tailscale · Plan y contrato

> **Categoría:** Plan de implementación · Sincronización | **Spec:** `docs/superpowers/specs/2026-12-07-android-lan-sync-design.md` | **Rama:** `feat/lan-sync` (worktree `E:\openfy-lan-sync`) | **Versión:** 0.12.0 | **Estado:** En curso (2026-12-07)

Este documento fija el contrato entre las piezas. Cada agente implementa solo su parte y no cambia el contrato; si algo no encaja, lo informa como objeción.

## Decisiones del orquestador (precisan la spec)

1. **Un solo dueño del socket LAN.** Con `Openfy.Windows`, el listener TLS lo abre `Openfy.exe` (`SyncLanServer`) **antes** de arrancar Node y le pasa la identidad por variables de entorno. Sin escritorio (`npm start`), lo abre Node. Nitro sigue en `127.0.0.1`.
2. **Identidad:** el dueño del socket la genera y la guarda. Escritorio: `<stateDir>\sync-identity.json` (PFX protegido con DPAPI de usuario). Independiente: `<OPENFY_DATA_DIR>/sync-identity.json` (permisos 0600).
3. **mDNS:** solo en Windows (`DnsServiceRegister` de `dnsapi.dll`, no requiere `StreamSocketListener`). El modo independiente no anuncia mDNS; funciona con QR o dirección manual.
4. **QR:** lo calcula el servidor (paquete npm `qrcode`, `QRCode.create(payload, { errorCorrectionLevel: 'M' })`) y devuelve la matriz de módulos. Web y Windows solo la dibujan; nada de librerías QR en .NET.
5. **Vinculación por mDNS + código y manual:** confianza al primer uso (TOFU). Android acepta el certificado que presente el PC, guarda su `pin` y, desde entonces, solo confía en ese `pin`. El QR es la vía con pin verificado de antemano.
6. **Telemetría portable:** las sesiones de pistas locales viajan como entrada `portable` (ver contrato). Nunca se convierten al ingerirlas: se resuelven por `hash` al leer.
7. **Separación reversible:** desactivar `syncTelemetry` (desde cualquier extremo) borra en el PC las sesiones del teléfono y reconstruye `listening_days`; el teléfono borra las sesiones remotas y resta sus minutos/reproducciones de `ListeningRow`. Reactivar vuelve a enviar todo desde cero (cursores a 0, sesiones propias marcadas como no enviadas).
8. **Vínculos antiguos de Tailscale:** Android los borra al arrancar si no tienen `pin` y muestra `lanSync.legacyNotice` una vez.
9. **Protocolo del pipe:** sigue en 1 (el backend y el escritorio viajan juntos). Cambian las formas de `createPairing` y `listSyncDevices` y se añade `updateSyncDevice`.
10. **Esquema SQLite 10.** `maxLibrarySchema`/`maxSchema` pasan de 9 a 10.

## Contrato

### Fixture compartido

`tests/fixtures/lan-sync-contract.json` (lo escribe el orquestador; nadie lo edita). Lo cargan Vitest (`tests/unit/lan-sync-contract.test.ts`), xUnit (`desktop/Openfy.Tests/LanSyncTests.cs`, enlazado en el `.csproj` como los otros fixtures) y JUnit (`android/app/src/test/.../LanSyncContractTest.kt`, por classpath). Cubre: alfabeto y normalización del código, cálculo del `pin`, parseo del QR, dirección manual, entrada portable y fusión de preferencias.

Reglas que fija:

- **Código:** 8 caracteres de `23456789ABCDEFGHJKMNPQRSTUVWXYZ`, se muestra `XXXX-XXXX`, se normaliza quitando espacios y guiones y pasando a mayúsculas. Válido 5 minutos, un solo uso, máximo 10 pendientes.
- **Pin:** `base64(sha256(DER del SubjectPublicKeyInfo))`, Base64 estándar con relleno (44 caracteres, 32 bytes).
- **QR:** texto JSON `{"v":1,"id":uuid,"name":string,"ips":[IPv4...],"port":1..65535,"pin":pin,"code":código}`. Se ignoran campos extra. El código se normaliza al parsear.
- **Dirección manual:** `IPv4[:puerto]`, puerto por defecto 37421.
- **Entrada portable:** `{ source: 'portable', hash (hex en minúsculas), title, artist, album|null, durationMs|null }`; clave de reproducción `portable:<hash>`.
- **Preferencias:** gana el `preferencesUpdatedAt` mayor; en empate se conserva lo guardado.

### Listener LAN (Windows y modo independiente)

- Puerto preferido 37421; si está ocupado, uno libre (`0`). HTTPS (TLS 1.2+), certificado autofirmado ECDSA P-256, CN `Openfy`, validez 20 años.
- Acepta solo `POST /api/sync/v1/pair`, `POST /api/sync/v1/exchange` y `GET /api/sync/v1/events`. Todo lo demás: `404`. Cuerpo máximo 8 MB (`pair`: 16 KB), cabeceras máximo 16 KB, sin `Transfer-Encoding: chunked` (`411`), timeout de lectura 15 s.
- Reenvía a `http://127.0.0.1:<puerto de Nitro><misma ruta>` copiando solo `Authorization`, `Content-Type`, `Content-Length` y `Accept`. Nunca añade `X-Forwarded-*`. `events` se reenvía en streaming hasta que cualquiera de los dos lados cierre. Si Nitro no responde: `503`.
- Escritorio → Node, variables de entorno al arrancar el backend:
  - `OPENFY_SYNC_LAN=desktop` (o `off` si el listener no pudo abrirse)
  - `OPENFY_SYNC_SERVICE_ID=<uuid>`, `OPENFY_SYNC_PIN=<pin>`, `OPENFY_SYNC_PORT=<puerto real>`, `OPENFY_SYNC_NAME=<nombre del equipo>`
- Independiente: sin `OPENFY_DESKTOP_PIPE` y sin `OPENFY_SYNC_LAN=off`, Node abre el listener. Todos los arneses de prueba (`tests/helpers/server.mjs`, vitest, scripts de QA) ponen `OPENFY_SYNC_LAN=off` salvo el host de Android.
- mDNS (solo Windows): instancia `Openfy <equipo>._openfy._tcp.local`, puerto real, TXT `v=1`, `id=<serviceId>`, `name=<equipo>`.

### API Nitro

Rutas para el teléfono (las alcanza el listener LAN):

- `POST /api/sync/v1/pair` — `{ code, deviceId: uuid, name }` → `{ token, deviceId, protocol: 1, serviceId, name }`. Ya no exige `OPENFY_ORIGIN`. Código inválido o caducado: `400` con `errors.syncCodeInvalid`.
- `POST /api/sync/v1/exchange` (Bearer). Petición:
  ```ts
  {
    deviceId: uuid, cursor: number, operations: Operation[],   // igual que hoy
    listeningDeviceId?: uuid,          // deviceId de las sesiones del teléfono; se fija en la primera llamada y no puede cambiar
    preferences?: SyncPreferences,     // ver abajo
    telemetryCursor?: number,          // por defecto 0
    sessions?: ListeningSessionWire[]  // máximo 100, todas con deviceId === listeningDeviceId
  }
  ```
  Respuesta:
  ```ts
  {
    acknowledgements, changes, cursor, hasMore,                // igual que hoy
    preferences: SyncPreferences,                              // estado tras fusionar
    telemetry: { accepted: { id: string, sequence: number }[], sessions: ListeningSessionWire[], cursor: number, hasMore: boolean }
  }
  ```
  Orden: 1) fusionar preferencias (si `syncTelemetry` pasa a `false`, purgar); 2) biblioteca: si `syncLibrary` es `false`, `changes: []`, `cursor` sin cambios; si llegan `operations` no se aplican y se responde `acknowledgements: []` (el teléfono vacía su outbox al desactivar la biblioteca). Las preferencias se guardan en su propia transacción antes de este paso; 3) telemetría: si `syncTelemetry` es `false`, no se ingiere ni se devuelve nada (`cursor` = el recibido). Si es `true`, se ingieren `sessions` y se devuelven hasta 200 sesiones de `listening_changes` con `cursor > telemetryCursor` y `device_id != listeningDeviceId`, última versión de cada sesión, con las entradas `local` convertidas a `portable` y sin `context` que contenga ids locales. Si se aceptó alguna sesión: `notifyDesktop('telemetryChanged')`.
- `GET /api/sync/v1/events` (Bearer) — SSE según el fixture. Emite `syncAvailable` ante `libraryChanged` y `telemetryChanged` del emisor de `desktop-events`, agrupando ráfagas de 500 ms.

Rutas para la interfaz local (solo loopback: `Host` de loopback, y rechazo `403 errors.syncLoopbackOnly` si llega por `OPENFY_ORIGIN`):

- `POST /api/sync/pairing` → `PairingInfo`
- `GET /api/sync/devices` → `{ devices: SyncDeviceInfo[] }`
- `PATCH /api/sync/devices/:id` — `{ syncLibrary?: boolean, syncTelemetry?: boolean }` → `SyncDeviceInfo`. Cambiar `syncTelemetry` fija `telemetryConfirmedAt = now`; cualquier cambio fija `preferencesUpdatedAt = now`. Pasar `syncTelemetry` a `false` purga.
- `DELETE /api/sync/devices/:id` → `204`

Métodos del pipe (mismas formas): `createPairing` → `PairingInfo`; `listSyncDevices` → `{ devices: SyncDeviceInfo[] }`; `updateSyncDevice { id, syncLibrary?, syncTelemetry? }` → `SyncDeviceInfo`; `revokeSyncDevice { id }` sin cambios.

Tipos en `shared/types/sync.ts`:

```ts
export interface SyncPreferences { syncLibrary: boolean; syncTelemetry: boolean; telemetryConfirmedAt: number; preferencesUpdatedAt: number }
export interface SyncDeviceInfo extends SyncPreferences { id: string; name: string; createdAt: number; lastSeen: number }
export interface SyncLanInfo { available: boolean; serviceId: string; name: string; ips: string[]; port: number }
export interface PairingInfo {
  code: string            // XXXX-XXXX
  expiresAt: number
  payload: string         // texto JSON del QR
  qr: { size: number; modules: string }   // size×size, filas de arriba abajo, '1' = módulo oscuro
  lan: SyncLanInfo
}
export interface PortableLocalEntry { source: 'portable'; hash: string; title: string; artist: string; album: string | null; durationMs: number | null }
```

`ListeningSessionWire` = `ListeningSession` cuyo `entry` es `{ source: 'youtube', song }` o `PortableLocalEntry` (nunca `local`). `ips`: IPv4 privadas (`10/8`, `172.16/12`, `192.168/16`) de interfaces activas que no sean internas; si no hay, `available: false`. Si `available` es `false`, `createPairing` falla con `errors.syncLanUnavailable`.

### SQLite (esquema 10)

- `sync_devices`: `sync_library INTEGER NOT NULL DEFAULT 1`, `sync_telemetry INTEGER NOT NULL DEFAULT 0`, `telemetry_confirmed_at INTEGER NOT NULL DEFAULT 0`, `preferences_updated_at INTEGER NOT NULL DEFAULT 0`, `telemetry_cursor INTEGER NOT NULL DEFAULT 0`, `listening_device_id TEXT`.
- `listening_changes(cursor INTEGER PRIMARY KEY AUTOINCREMENT, session_id TEXT NOT NULL, device_id TEXT NOT NULL)` con índice `(device_id, cursor)`. Se inserta una fila cada vez que `ingestListening` aplica una versión nueva de una sesión (de cualquier cliente). La migración rellena una fila por cada sesión existente.
- Entradas `portable` en `listening_sessions`: `track_key = portable:<hash>`. Los lectores (Más reproducidas, recientes, Recap) resuelven `portable:<hash>` a la pista local con ese `tracks.hash` si existe; si no, usan los metadatos de la entrada, como ya hacen con YouTube.

### Android

- Room versión 6: tabla `listening_sessions` (`id` PK, `deviceId`, `sequence`, `trackKey`, `entryJson`, `startedAt`, `updatedAt`, `durationMs?`, `listenedMs`, `daysJson`, `qualifiedAt?`, `contextJson?`, `synthetic` bool, `remote` bool, `syncedSequence` int). Esquema exportado `schemas/.../6.json`.
- Días en `America/Mexico_City`, las mismas reglas que valida `listeningSessionSchema` del servidor (suma de `days` = `listenedMs`, `listenedMs <= updatedAt - startedAt + 1000`, `qualifiedAt` solo si `listenedMs >= 0.9 * durationMs`).
- API interna entre la capa de datos (agente A1) y el transporte (agente A2), en `sync/TelemetrySync.kt`:
  ```kotlin
  class TelemetrySync(app: OpenfyApplication) {
      val localChanges: SharedFlow<Unit>                  // emite al guardar una sesión propia
      suspend fun listeningDeviceId(): String
      suspend fun pending(limit: Int = 100): List<JsonObject>       // sesiones propias con sequence > syncedSequence, en formato wire
      suspend fun acknowledge(accepted: List<Pair<String, Int>>)    // id, sequence
      suspend fun applyRemote(sessions: List<JsonObject>)           // idempotente; actualiza ListeningRow con deltas
      suspend fun purgeRemote()                                     // borra remotas y resta sus deltas de ListeningRow
      suspend fun resetSent()                                       // syncedSequence = 0 en todas las propias
  }
  ```
  y en `LibraryDatabase` un `Flow<Int>` del tamaño del outbox (`observeOutboxCount()`), para que A2 dispare `exchange()` al cambiar la biblioteca.
- Metadatos en `SharedPreferences("sync")` (A2): `serviceId`, `pin`, `host`, `port`, `name`, `token` sellado, `device`, `syncLibrary`, `syncTelemetry`, `telemetryConfirmedAt`, `preferencesUpdatedAt`, `telemetryCursor`, `legacyNotice`.

## Reparto

| Pieza | Agente | Archivos (único escritor) |
|---|---|---|
| Contrato, fixture, claves i18n `lanSync.*` y `errors.sync*` | Orquestador | este plan, `tests/fixtures/lan-sync-contract.json`, `shared/locales/*.json` |
| S · Servidor, migración, API, listener independiente, host de pruebas | Gemini Hydrogen | `server/**`, `shared/types/sync.ts`, `shared/types/telemetry.ts`, `shared/utils/lan-sync.ts`, `tests/unit/**`, `tests/helpers/server.mjs`, `scripts/android-sync-host.ts`, `scripts/serve.mjs`, `package.json`/`package-lock.json` (dependencias), `scripts/package-desktop.ps1` (solo `maxLibrarySchema`), `desktop/Openfy.Setup/Transaction.cs` (solo el 9 → 10) |
| W · Windows: `SyncLanServer`, identidad, mDNS, Ajustes → Android | Gemini Hydrogen | `desktop/Openfy.Windows/Services/Sync*.cs` (nuevos), `Services/BackendHost.cs`, `Views/MainWindow.Settings.cs`, `ViewModels/MainViewModel*.cs`, `App.xaml.cs`, `desktop/Openfy.Tests/LanSyncTests.cs`, `desktop/Openfy.Tests/Openfy.Tests.csproj`, `desktop/Openfy.Core/LanSync.cs` (nuevo) |
| A1 · Android datos: Room 6, sesiones, Recap con horas, `TelemetrySync` | Gemini Hydrogen | `data/LibraryDatabase.kt`, `playback/PlaybackService.kt`, `recap/Recap.kt`, `sync/TelemetrySync.kt` (nuevo), `OpenfyApplication.kt` (solo registrar migración y crear `TelemetrySync`), `schemas/`, `androidTest/.../DatabaseMigrationTest.kt`, `src/test/.../TelemetrySyncTest.kt` |
| A2 · Android transporte e interfaz | Gemini Hydrogen (fase 2) | `sync/*.kt` salvo `TelemetrySync.kt`, `ui/SettingsScreen.kt`, `ui/QrScanner.kt` (nuevo), `AndroidManifest.xml`, `build.gradle.kts`, `libs.versions.toml`, `androidTest/.../SyncSmokeTest.kt`, `src/test/.../LanSyncContractTest.kt` |
| B · Navegador: Ajustes → Android | Gemini Hydrogen (fase 2) | `app/components/SettingsView.vue`, `app/components/AndroidSyncSettings.vue` (nuevo), `tests/e2e/lan-sync.spec.ts` (nuevo) |
| Docs y notas de versión | Haiku (fase 3) | `docs/system/*sync*.md`, `docs/README.md`, `shared/release-notes.json`, `package.json` (`version`), `CLAUDE.md` (esquema) |
| QA e2e/capturas | GPT Luna (fase 3) | solo `output/` |
| Revisión en frío | Opus (fase 3) | solo informe |

No tocar: los cambios sin confirmar de `E:\openfy` (otra sesión), `android/.../ui/{Components,MiniPlayer,OpenfyApp,SearchScreen}.kt`, `app/components/{PlayerBar,YouTubeTrackList}.vue`, `desktop/Openfy.Windows/Views/MainWindow.{Player,Search}.cs`.

## Notas de ejecución

- 2026-12-07: GPT terra/sol y Gemini Neon no están disponibles; el código va a Hydrogen, la QA a GPT Luna (`gpt-6-luna`).
- 2026-12-07: fase 1 (S, W, A1) y fase 2 (A2, B) con Hydrogen; docs y notas de versión con Haiku. Revisión en frío (Opus) de servidor/Windows y de Android/web. Correcciones S2 y W2 con Hydrogen.
- 2026-12-07: la build de producción no arrancaba (`@peculiar/x509` exige `reflect-metadata`). Tarea S3 (certificado sin dependencias): Hydrogen agotó los créditos al empezar; el dueño eligió pasar esta y las siguientes correcciones a Claude Sonnet. Correcciones de Android tras la revisión: Sonnet. Arreglo del sondeo del QR web: Haiku.
- 2026-12-07: el servidor responde `acknowledgements: []` en lugar de 409 con la biblioteca desactivada (decisión de S2, contrato actualizado).
