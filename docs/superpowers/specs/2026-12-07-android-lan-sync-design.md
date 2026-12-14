# Sincronización LAN sin Tailscale, en tiempo real y con telemetría unificada · Diseño

> **Categoría:** Spec de diseño · Sincronización (Windows, Web/Navegador, Android) | **Plataformas:** Windows (`Openfy.Windows`), Servidor/Navegador (`server/`, `app/`), Android (`android/`) | **Tipo:** Arquitectura, protocolo, seguridad y UX | **Estado:** Aprobado (2026-12-07) | **Código afectado:** `server/utils/device-sync.ts`, `server/utils/telemetry.ts`, `server/database/`, `desktop/Openfy.Windows/`, `app/components/SettingsView.vue`, `android/app/src/main/java/app/openfy/android/sync/`

## Por qué

La sincronización actual entre Windows y Android reutiliza la suposición original de la PWA para iPhone sobre Tailscale Serve:

1. El servidor Nitro fuerza `NITRO_HOST=127.0.0.1` (`scripts/serve.mjs`, `BackendHost.cs`).
2. `server/middleware/private.ts` rechaza cualquier `Host` distinto de loopback o `OPENFY_ORIGIN`.
3. `createPairing()` (`server/utils/device-sync.ts`) exige `OPENFY_ORIGIN` con protocolo `https:` antes de generar códigos.
4. `SyncClient.pair()` (`android/.../sync/SyncClient.kt`) rechaza en release cualquier origen que no sea `https://*.ts.net`.
5. `AndroidManifest.xml` fija `android:usesCleartextTraffic="false"`.

En la misma red local, tanto Windows como Android cuentan con servicios nativos de descubrimiento (DNS-SD en WinRT y `NsdManager` en Android) y pilas TLS completas. Además, la aplicación de Android es autónoma (Kotlin, Room, ExoPlayer, QuickJS-KT) y únicamente necesita comunicarse con el equipo para intercambiar datos de sincronización.

Esta especificación elimina por completo el requisito de Tailscale en Android, reemplaza el emparejamiento manual por **descubrimiento automático mDNS + escaneo QR + código corto**, incorpora **sincronización en vivo cuando ambos dispositivos coinciden en la misma red**, habilita la **unificación opcional de telemetría/estadísticas (Recap / Wrapped)** estilo Spotify y cubre también el uso desde el **navegador**.

---

## Sección 1: Transporte seguro y descubrimiento en red local (LAN)

### 1.1 Aislamiento de red (Nitro en loopback, Sync dedicado en LAN)

- **Nitro permanece en `127.0.0.1`:** `NITRO_HOST=127.0.0.1` y `server/middleware/private.ts` se mantienen sin cambios para la biblioteca, archivos locales, streaming y PWA. Nunca se expone el servidor completo en `0.0.0.0`.
- **Listener TLS dedicado a sincronización (`SyncLanServer`):**
  - En la aplicación de escritorio, `Openfy.Windows` (`Openfy.exe`) abre un servidor HTTPS mínimo propio (`TcpListener` + `SslStream` sobre `IPAddress.Any`) en un puerto TCP dedicado (p. ej. `37421` preferido con fallback automático a un puerto libre si está ocupado).
  - **Superficie mínima estricta:** únicamente acepta:
    - `POST /api/sync/v1/pair`
    - `POST /api/sync/v1/exchange`
    - `GET /api/sync/v1/events` (SSE autenticado con `Authorization: Bearer`)
  - Rechaza cualquier otra ruta o método con `404`, limita el tamaño de petición (8 MB para `exchange`) y aplica timeouts de lectura/inactividad.
  - Reenvía `pair` y `exchange` internamente por loopback a `http://127.0.0.1:{Port}/api/sync/v1/...`, preservando la validación Zod y el `Authorization: Bearer` del backend Node sin verse afectado por el límite de 1 MB por línea del *named pipe*.
  - Al abrir el socket desde `Openfy.exe`, Windows Defender Firewall asocia la solicitud de permiso de red **Privada** directamente a **Openfy** (y no a `node.exe`).
- **Modo servidor independiente (navegador sin `Openfy.Windows`):**
  - Cuando Nitro arranca sin `OPENFY_DESKTOP_PIPE` (por ejemplo con `npm start` o en Linux headless), el propio proceso Node levanta el listener TLS equivalente en LAN solo para `/api/sync/v1/*` usando la misma carpeta de identidad. Cuando `Openfy.Windows` está activo, es `Openfy.exe` quien posee el socket LAN y comparte su estado/QR con Nitro.

### 1.2 Identidad estable y TLS autofirmado con *certificate pinning*

- Al primer arranque, el host genera y persiste en `%LOCALAPPDATA%\Openfy\desktop\sync-identity.json` (o bajo `OPENFY_DATA_DIR` en modo independiente):
  - `serviceId`: UUID v4 único y permanente para esa biblioteca/PC.
  - Certificado X.509 autofirmado (ECDSA P-256) cuya clave privada se guarda protegida (DPAPI en Windows / archivo con permisos de usuario en standalone).
  - `certPin`: huella SHA-256 en Base64/hex del `SubjectPublicKeyInfo` (SPKI) del certificado.
- El certificado no depende de la dirección IP del PC en ese momento: la confianza en Android se ancla exclusivamente al `certPin` y al `serviceId`, manteniendo `android:usesCleartextTraffic="false"`.

### 1.3 Descubrimiento automático mDNS / DNS-SD

- **Windows (`Openfy.Windows`):** registra de forma nativa con WinRT (`Windows.Networking.ServiceDiscovery.Dnssd.DnssdServiceInstance`) el servicio `_openfy._tcp.local.` apuntando al puerto de `SyncLanServer`, con registros TXT:
  - `v=1`
  - `id=<serviceId>`
  - `name=<nombre del equipo>`
- **Android:** usa `android.net.nsd.NsdManager` (incluido desde API 16; `minSdk` del proyecto es 29) para descubrir y resolver `_openfy._tcp.local.`. No requiere permisos de ubicación ni `NEARBY_WIFI_DEVICES`, ni dependencias externas para mDNS.
- **Tolerancia a cambios de IP (DHCP):** Android guarda `serviceId` y `certPin`, nunca confía en una IP estática como única identidad. Si el router cambia la IP del PC o el puerto dinámico cambia entre reinicios, `NsdManager` resuelve la IP y puerto vigentes para ese `serviceId` y `OkHttp` verifica el `certPin` antes de enviar el token.

---

## Sección 2: Flujo de vinculación y detección mutua

### 2.1 Generación de código y QR sin `OPENFY_ORIGIN`

- `createPairing()` (`server/utils/device-sync.ts`) deja de requerir `process.env.OPENFY_ORIGIN`: emite un código de un solo uso legible (p. ej. 8 caracteres alfanuméricos sin ambigüedad, formato `XXXX-XXXX`, válido 5 minutos) y devuelve `{ code, expiresAt }`.
- El código QR generado en Windows y en la UI del navegador codifica un JSON compacto (o URI `openfy://pair?...`) con:
  `{ "v": 1, "id": "<serviceId>", "ips": ["192.168.1.x", ...], "port": 37421, "pin": "<certPin>", "code": "<code >" }`.

### 2.2 Vinculación en Android (sin Tailscale)

Se elimina por completo la validación `.ts.net` en `SyncClient.kt` y el flujo centrado en direcciones de Tailscale en `SettingsScreen.kt`:

1. **Detección automática al abrir Ajustes → Sincronizar con tu PC:** `NsdManager` lista en vivo los equipos Openfy encontrados en el Wi-Fi actual.
2. **Tres métodos de vinculación:**
   - **Escanear QR (principal):** usa CameraX + lector QR offline empaquetado en el APK (sin depender de Google Play Services, compatible también con AOSP/emuladores). Lee `ips`, `port`, `pin` y `code`, prueba las IPs locales verificando `certPin` y completa `POST /api/sync/v1/pair`. Funciona incluso si el router bloquea tráfico multicast mDNS.
   - **Tocar el PC detectado + código corto:** si el usuario elige no usar cámara, toca el PC detectado por mDNS e introduce el código corto de 8 caracteres. Durante la petición `pair`, el servidor devuelve/prueba la vinculación con el código de un solo uso (el código corto valida la sesión de emparejamiento contra el servidor TLS y fija el `certPin` observado para ese `serviceId`).
   - **Respaldo manual (`IP:puerto + código`):** sección plegable *"¿No aparece tu PC?"* para redes donde mDNS esté bloqueado y no se use cámara.
3. **Detección mutua automática tras vincular:** cuando la app está abierta o el dispositivo se conecta a Wi-Fi, `NsdManager` busca el `serviceId` vinculado. En cuanto detecta al PC en la misma red, actualiza el endpoint en caché e inicia la sincronización pendiente sin intervención manual.

### 2.3 Integración en el navegador (`app/`)

- Como la versión de navegador (`app/`) utiliza el mismo servidor Nitro y la misma base SQLite que `Openfy.Windows`, toda operación de favoritos, playlists y telemetría hecha desde el navegador participa automáticamente en la sincronización con Android.
- Además, `app/components/SettingsView.vue` añade la subsección **Android** (habilitada únicamente cuando el cliente accede por loopback `127.0.0.1` / `localhost`, protegida en el servidor contra orígenes remotos) para:
  - Mostrar el mismo **código QR + código corto**.
  - Listar y revocar teléfonos vinculados.
  - Configurar las preferencias de sincronización (biblioteca y telemetría unificada).

---

## Sección 3: Sincronización continua en vivo, biblioteca y telemetría unificada (Recap / Wrapped)

### 3.1 Elección en la primera vinculación y modos configurables: «Conjunto» vs. «Independiente»

#### Diálogo emergente en la primera vinculación
Al completar por primera vez la vinculación de un dispositivo (sin depender de un valor oculto por defecto), se presenta un **cuadro emergente (pop-up / diálogo modal)** claro tanto en **Android** (al terminar el emparejamiento por QR, código o manual) como en **Windows / Navegador** (cuando aparece el nuevo dispositivo vinculado si todavía no se ha confirmado su preferencia):

- **Historial conjunto (unificado, estilo Spotify):** combina las sesiones de escucha, *Más reproducidas*, *Escuchado recientemente* y métricas de **Openfy Wrapped / Recap** entre PC, navegador y Android.
- **Historial independiente (por separado):** sincroniza únicamente favoritos y playlists; cada dispositivo mantiene sus propias reproducciones, estadísticas y Recap por separado.

La elección se guarda inmediatamente en el vínculo (`syncTelemetry`) y sincroniza el estado hacia el otro extremo en el primer intercambio (si el usuario aún no responde en un extremo mientras el otro ya eligió en ese vínculo, prevalece la elección confirmada con marca temporal más reciente).

#### Ajustes permanentes por dispositivo
En **Ajustes → Android** (Windows y navegador) y **Ajustes → Sincronizar con tu PC** (Android) permanecen dos interruptores explícitos asociados al vínculo (`sync_devices`) para cambiar de opinión en cualquier momento:

| Ajuste | Valor inicial | Qué controla |
|---|---|---|
| **Sincronizar favoritos y playlists** (`syncLibrary`) | Activado | Mantiene compartidos los favoritos de YouTube y las playlists (conservando pistas locales relativas en cada dispositivo). Si se apaga tras la copia inicial, conserva lo ya sincronizado pero deja de enviar o aplicar cambios futuros de biblioteca. |
| **Historial y estadísticas** (`syncTelemetry`) | Elegido en el diálogo emergente inicial (*Conjunto* / *Independiente*) | En **Conjunto**, combina sesiones de escucha, *Más reproducidas*, *Escuchado recientemente* y **Openfy Wrapped / Recap** entre PC, navegador y Android. En **Independiente**, cada dispositivo conserva su historial y Recap por separado. |

Las preferencias por dispositivo se conservan en `sync_devices` (Windows/SQLite) y en la metadata local de Android (`DataStore` / `sync_meta`), de modo que ambos lados respetan el modo activo en cada intercambio.

### 3.2 Sincronización en vivo cuando ambos están encendidos en la misma red

- **Canal de eventos en vivo (`GET /api/sync/v1/events`):**
  - Mientras Android está en primer plano (o con reproducción activa) y el PC está disponible en LAN, Android mantiene una conexión SSE sobre el mismo canal TLS autenticado (`Authorization: Bearer`).
  - Cuando en Windows o en el navegador cambian favoritos, playlists o entra nueva telemetría (`libraryChanged` / `telemetryChanged`), `SyncLanServer` emite un evento mínimo `{ type: "syncAvailable", revision }` por SSE y Android lanza `exchange()` de inmediato (sin esperar 15 minutos).
  - Cuando en Android cambia un favorito, playlist o termina/avanza una sesión de escucha y `sync` está conectado en LAN, Android dispara `exchange()` inmediato hacia Windows; si hay cambios entrantes, Nitro emite `libraryChanged` / `telemetryChanged` hacia `Openfy.Windows` y el navegador actualiza en el siguiente refresco/evento.
- **Respaldo en segundo plano:** `WorkManager` (`PeriodicWorkRequest` cada 15 min + `OneTimeWorkRequest` al recuperar conectividad) y el disparo al detectar al PC vía `NsdManager` cubren sincronizaciones diferidas cuando uno de los dispositivos estuvo apagado o fuera de casa.

### 3.3 Modelo unificado de telemetría (sin duplicar reproducciones y reversible)

#### Diagnóstico actual
- **Windows / Navegador (`server/utils/telemetry.ts`):** almacena sesiones individuales en `listening_sessions` (`id`, `deviceId`, `sequence`, `entry`, `startedAt`, `updatedAt`, `durationMs`, `listenedMs`, `days`, `qualifiedAt`, `context`) y agregados por día en `listening_days`. El motor de Recap usa estas sesiones para totales, horas favoritas y contextos.
- **Android (`LibraryDatabase.kt`, `PlaybackService.kt`, `Recap.kt`):** hoy solo persiste agregados diarios (`ListeningRow(id, songId, day, listenedMs, plays, lastPlayedAt)`) y contextos recientes (`sync_meta`), sin sesiones individuales ni marcas horarias (`habits.hours`).

#### Cambio de arquitectura de datos
1. **Tabla `listening_sessions` en Android (migración Room `v5 → v6`):**
   - Esquema equivalente a `ListeningSession`: `id` (UUID), `deviceId` (UUID local o remoto), `sequence` (monótono), `trackKey`, `entryJson`, `startedAt`, `updatedAt`, `durationMs`, `listenedMs`, `daysJson`, `qualifiedAt`, `contextJson`, `syncedAt`.
   - `PlaybackService` sigue actualizando `ListeningRow` para compatibilidad inmediata con la UI existente y, en paralelo, registra/actualiza la sesión correspondiente con el `deviceId` local de Android (migrando las filas `ListeningRow` previas de Android como sesiones históricas sintéticas iniciales si aún no tienen sesión).
   - **Beneficio adicional:** al contar con `startedAt` y `qualifiedAt`, el Recap en Android también obtiene desglose horario real (`habits.hours` y `habits.favoriteHour`).
2. **Intercambio bidireccional de telemetría en `POST /api/sync/v1/exchange`:**
   - **Android → PC:** si `syncTelemetry` está activo, Android incluye en `exchange` un lote de sesiones propias nuevas o actualizadas (`sessions` pendientes según su `sequence`). El servidor las ingiere mediante `ingestListening()` (validando reloj, monotonía de `sequence` y deltas idempotentes hacia `listening_days`), por lo que reintentos tras cortes de Wi-Fi **nunca duplican** minutos ni reproducciones.
   - **PC / Navegador → Android:** si `syncTelemetry` está activo, el servidor incluye en `changes` (o campo `telemetryChanges` con cursor incremental propio en `sync_telemetry_cursor`) las sesiones recientes/actualizadas de `listening_sessions` cuyo `deviceId` sea distinto al del teléfono solicitante. Android las almacena en su `listening_sessions` local sin alterar `sequence` local y recalcula las vistas de estadísticas, recientes y Recap combinados.
3. **Canciones de YouTube vs. archivos locales en telemetría:**
   - **YouTube (`youtube:<videoId>`):** se unifica 1:1 en ambos dispositivos sin trabajo extra.
   - **Pistas locales (MP3 / FLAC):** la sesión sincronizada nunca expone rutas del sistema de archivos (`C:\...` o `content://...`). Para pistas locales envía un descriptor portable mínimo (`source: 'portable-local'`, `hash` SHA-256 cuando exista, `title`, `artist`, `album`, `duration`). Si el otro dispositivo tiene un archivo con el mismo `hash` SHA-256, lo asocia a esa pista; si no lo tiene, lo conserva igualmente como entrada de estadísticas/Recap con sus metadatos.
4. **Separación reversible (`syncTelemetry` desactivado):**
   - Cada sesión conserva su `deviceId` de origen.
   - Si el usuario decide separar los servicios después de haberlos tenido unificados, tanto Windows (`listening_sessions` / reconstrucción de `listening_days`) como Android pueden excluir o limpiar las sesiones cuyo `deviceId` pertenezca al dispositivo remoto sin perder ninguna reproducción propia.

---

## Cambios de esquema y compatibilidad

- **SQLite (`server/database/index.ts`):** migración aditiva `v9 → v10`:
  - Columnas en `sync_devices`: `sync_library INTEGER NOT NULL DEFAULT 1`, `sync_telemetry INTEGER NOT NULL DEFAULT 0`, `telemetry_confirmed_at INTEGER NOT NULL DEFAULT 0`, `telemetry_cursor INTEGER NOT NULL DEFAULT 0`.
  - Tabla o índice auxiliar de cambios de telemetría por cursor (`sync_telemetry_log` o índice por secuencia de ingesta sobre `listening_sessions`) para paginar cambios incrementales hacia Android sin releer toda la tabla en cada intercambio.
  - Actualizar `maxLibrarySchema` / `maxSchema` en `scripts/package-desktop.ps1`, `server/utils/update-maintenance.ts`, `server/utils/desktop-bridge.ts` y `desktop/Openfy.Setup/Transaction.cs`, además de los tests de migración.
- **Room en Android (`LibraryDatabase.kt`):** migración `v5 → v6` añadiendo `listening_sessions` y conservando `schemas/` exportado.
- **Dispositivos vinculados previamente con Tailscale:** al migrar, si existe un vínculo previo `.ts.net` sin `serviceId`/`certPin`, Android muestra aviso claro invitando a volver a vincular en la red local (o se limpia el vínculo antiguo en la actualización).

---

## Plan de verificación

1. **Pruebas unitarias (`Vitest`, `xUnit`, `JUnit`):**
   - Contrato de payload QR, validación de `certPin` y normalización de sesiones portables (sin rutas locales).
   - Idempotencia de ingesta bidireccional de telemetría, deduplicación por `(id, sequence)` y reversibilidad al desactivar `syncTelemetry` reconstruyendo totales locales.
   - Migración SQLite `v9 → v10` y migración Room `v5 → v6`.
2. **Pruebas de integración LAN y emulador Android:**
   - Actualizar `scripts/android-sync-host.ts` y `SyncSmokeTest.kt` para probar TLS autofirmado + *certificate pinning*, pairing por código y por payload QR, intercambio de playlists/favoritos + sesiones de escucha y notificaciones SSE en vivo (usando biblioteca temporal aislada, nunca `%LOCALAPPDATA%\Openfy\data`).
   - Verificar en emulador Android (API 29 y API 37) y en dispositivo físico que `NsdManager` descubre `_openfy._tcp.local.`, tolera cambio de IP, escanea QR sin Play Services y actualiza Recap / Más reproducidas / playlists en vivo.
3. **Revisión en Windows (`Openfy.Windows`) y Navegador (`app/`):**
   - Confirmar que el aviso del Firewall de Windows corresponde a `Openfy.exe` en red privada, que la PWA en navegador muestra **Ajustes → Android** solo en loopback y que Nitro sigue escuchando exclusivamente en `127.0.0.1`.
