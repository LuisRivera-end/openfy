# Openfy Link: iPhone y Mac como un solo Openfy · diseño

> **Categoría:** Sistema general · Sincronización | **Plataformas:** macOS, iOS; Windows y servidor (reloj por entidad); Android (compatible sin cambios) | **Tipo:** Diseño y protocolo | **Estado:** Implementado para la 1.0.0 beta. Lo vigente está en [Openfy Link](../../system/openfy-link.md) | **Plan:** [`2026-12-25-macos-1.0.0-beta.md`](../plans/2026-12-25-macos-1.0.0-beta.md) | **Base:** [Sincronización LAN](../../system/lan-sync.md)

## Objetivo

Que pasar del iPhone a la Mac no requiera pensar: la música continúa, la biblioteca es la misma y cualquiera de los dos controla al otro. Todo ocurre en la red local, cifrado y sin cuenta.

Handoff de Apple exige que ambas apps compartan Team ID. La Mac no tiene equipo y cada iPhone se firma con el Apple ID de su dueño, así que no puede usarse.

## Papeles

| Equipo | Servidor | Cliente |
|---|---|---|
| Mac | De iPhone y Android | De Windows, opcional |
| Windows | De Mac, iPhone y Android | No |
| iPhone | No | De Mac y Windows a la vez |
| Android | No | De Mac **o** Windows, con su código actual |

El iPhone nunca abre un puerto. Cuando la Mac necesita algo de él, lo pide por el canal que el iPhone mantiene abierto.

## Transporte

- **Servidor de Mac:** SwiftNIO sobre `NIOTransportServices`, con TLS de `swift-nio-ssl`. El certificado P-256 se genera con `swift-certificates`.
- **Motivo:** en macOS 14, importar una identidad con las API de Apple la escribe en el Llavero, y una app ad-hoc que cambia de firma volvería a pedir permiso. NIOSSL lee la clave desde un archivo. `NIOTransportServices` conserva la opción de conexión directa.
- **Identidad:** `~/Library/Application Support/Openfy/sync-identity.json`, permisos `0600`, mismo formato que el servidor independiente. Los tokens de los dispositivos se guardan solo como SHA-256.
- **Puerto:** 37421; si está ocupado, uno libre que se anuncia.
- **Bonjour:** `Openfy <equipo>._openfy._tcp`, con TXT `v=1`, `id`, `name`, y los campos nuevos `os=mac` y `link=1`. Las versiones anteriores ignoran los nuevos.
- **Cliente iPhone:** `URLSession` con pin para HTTP y `NWConnection` con WebSocket y el mismo pin para el canal. Si la dirección de red local no responde, intenta `includePeerToPeer`. Esa vía es de mejor esfuerzo.
- **Límites:** los de `lan-sync.md` (8 MB por cuerpo, 16 KB de cabeceras, 15 s de lectura). El canal admite mensajes de 256 KB y 20 por segundo. Los archivos usan su propia ruta por partes de 1 MB.

## Rutas de la Mac

| Ruta | Uso |
|---|---|
| `POST /api/sync/v1/pair` | Vincular con código. Igual que el servidor actual |
| `POST /api/sync/v1/exchange` | Biblioteca, preferencias, álbumes e historial. Igual, con campos opcionales nuevos |
| `GET /api/sync/v1/events` | Avisos SSE. Igual |
| `POST /api/link/v1/pair/start` · `reveal` · `finish` | Vincular con un toque |
| `GET /api/link/v1/channel` | WebSocket de control y traspaso (Bearer) |
| `HEAD` · `GET /api/link/v1/files/:hash` | Archivo de la Mac, con `Range` |
| `PUT /api/link/v1/files/:hash` | Archivo que la Mac pidió, con `Content-Range` |

Cualquier otra ruta devuelve `404`. Las de `sync/v1` responden byte a byte como el servidor de Node para que Android no distinga una Mac de un PC. Lo fija `lan-sync-contract.json`, ampliado con respuestas completas.

## Vincular

### Con un toque

Ninguno de los dos equipos se conoce todavía, así que un intermediario podría suplantar a la Mac. El número lo evita, porque depende del certificado que cada uno ve.

1. El iPhone descubre la Mac y abre TLS sin pin, anotando el que presenta.
2. `start`: envía `deviceId`, `name` y `commit = SHA-256(nonceA)`. La Mac responde con `requestId` y `nonceB`.
3. `reveal`: el iPhone envía `nonceA`. La Mac comprueba el compromiso.
4. Ambos calculan `HMAC-SHA256(nonceA ‖ nonceB, "openfy-link-v1" ‖ pin ‖ deviceId)` y muestran seis cifras: los primeros 4 bytes, sin signo y en orden de red, módulo 1 000 000, con ceros a la izquierda.
5. La persona compara y acepta en los dos. `finish` espera hasta 60 s y devuelve el token.

Un solo intento abierto a la vez, caduca a los 60 s, y tras tres rechazos seguidos la Mac bloquea nuevos intentos durante 5 minutos. La Mac solo muestra la petición; nunca acepta sola.

### Con QR

- **iPhone:** la Mac muestra `openfy://pair?d=<base64url del JSON actual>`. La Cámara del sistema abre Openfy. El escáner de la app acepta los dos formatos.
- **Android:** su escáner solo entiende el JSON actual. La pantalla de la Mac tiene un selector «iPhone» / «Android» que cambia el QR.
- Openfy registra el esquema `openfy` en iOS. Un enlace `pair` siempre pide confirmación antes de conectar.

### Con código o dirección

Igual que hoy con Windows.

## Primera copia

Después de vincular, el iPhone ofrece «Traer todo a tu Mac» con cada parte marcada: favoritas, playlists, álbumes, historial, descargas, archivos propios, tema y ecualizador. Muestra canciones y tamaño antes de empezar.

- Biblioteca e historial usan `exchange`.
- Tema y ecualizador se copian **una vez** (`settingsSnapshot`). Después cada equipo conserva los suyos, como en el resto de plataformas.
- Los archivos se copian de uno en uno. Si se corta, continúa por la parte que faltaba.
- Una playlist que contiene archivos propios se ofrece completa solo entre iPhone y Mac, si ambos anuncian la capacidad `localTracks`. Windows y Android siguen recibiendo la parte de YouTube.

## Datos: un diario para los dos papeles

El iPhone guarda hoy un único vínculo y una bandeja `outbox` única. La Mac necesita además ser servidor. En vez de dos mecanismos hay uno: cada cambio local escribe **una** fila en un diario, y cada vínculo o dispositivo recuerda hasta dónde leyó.

Migración `v9-sync-links`, compartida por iOS y Mac:

| Tabla | Contenido |
|---|---|
| `sync_links` | Vínculos salientes: `serviceId`, `kind` (`mac`, `pc`), pin, dirección, nombre, `deviceId`, cursores, preferencias, `sentCursor`, `lastSequence` |
| `sync_devices` | Dispositivos que se conectan a este equipo. Solo se llena en Mac. Mismas columnas que el servidor |
| `sync_entities` | Revisión, contenido, borrado y reloj vigentes de cada favorita o playlist |
| `sync_journal` | Cambios con cursor: tipo, entidad, revisión, contenido, reloj y origen |
| `sync_sent` | `operationId` y `sequence` asignados a cada fila por vínculo. Hace que un reintento sea idéntico |
| `sync_operations` | Operaciones ya aplicadas por dispositivo y su respuesta. Solo en Mac |
| `listening_journal` | Versiones de sesiones de escucha con cursor |

**Migrar un iPhone ya vinculado:** el vínculo pasa a `sync_links`. Cada fila de `outbox` pasa al diario y a `sync_sent` con su `operationId` y su `sequence` originales, porque Windows rechaza una secuencia menor que la última. `outbox` se elimina al final de la misma transacción. Los tokens pasan a una entrada del Llavero por `serviceId` en iOS y a un archivo `0600` en Mac.

### Tres equipos sin ecos ni copias falsas

Si el iPhone edita una lista dos veces y la Mac reenvía al PC la primera versión después de la segunda, el PC vería una revisión vieja y crearía «Lista (conflicto …)». Para distinguir «viejo» de «simultáneo» cada entidad lleva un reloj por dispositivo:

```json
{ "stamp": { "clock": { "<deviceId>": 7 }, "editedAt": 1798329600000, "by": "<deviceId>" } }
```

| Comparación | Resultado |
|---|---|
| El recibido domina | Se aplica |
| El guardado domina o es igual | Se confirma sin aplicar ni crear copia |
| Simultáneos, mismo contenido | Se fusionan los relojes |
| Simultáneos, playlist distinta | Copia con nombre, como hoy. Su id es un UUID v5 de la entidad y los dos relojes, para que todos creen la misma |
| Simultáneos, favorita distinta | Gana `editedAt` mayor; en empate, `by` mayor |

- `stamp` es opcional en operaciones y cambios. Sin él se aplica la regla actual por `baseRevision`, y el servidor que recibe la operación le asigna el reloj. Android no cambia.
- El servidor de Node sube un esquema para guardar `stamp`. Obliga a actualizar los límites `maxLibrarySchema` y `maxSchema` y las pruebas de migración.
- Los relojes con más de 32 dispositivos eliminan primero los revocados.

### Historial

- Cada equipo envía a sus servidores **solo sus propias** sesiones, como hoy. La Mac no reenvía al PC las del iPhone: el permiso de compartir historial es de cada vínculo.
- La Mac sí entrega al iPhone las suyas y las de los demás equipos que ella conoce. El `id` de sesión evita duplicados.
- **Diferencia obligada con el servidor actual:** Node rechaza un `listeningDeviceId` que ya aparece en sus sesiones. La Mac puede haber recibido antes esas sesiones desde el PC. Las que llegaron por un vínculo saliente no cuentan como identidad ocupada.
- Las zonas y el umbral del 90 % son los de `ListeningClock`.

## Canal en tiempo real

JSON con `{ "v": 1, "id", "type", "body" }`. Un tipo desconocido se ignora. La lista completa y sus campos están en `openfy-link-contract.json`.

| Tipo | Sentido | Contenido |
|---|---|---|
| `hello` | Ambos | Nombre, sistema, versión, capacidades |
| `ping` · `pong` | Ambos | Cada 10 s. Calcula el desfase de relojes con la mediana de cinco muestras |
| `state` | Ambos | Canción, estado, posición, momento de la muestra, duración, aleatorio, repetición, favorita, volumen si se puede cambiar, modo vídeo, revisión de la cola |
| `queue` | Ambos | Hasta 200 entradas alrededor de la actual, con revisión |
| `command` | Ambos | Orden con `commandId` y revisión esperada de la cola |
| `result` | Ambos | Aceptada o motivo |
| `lyrics` | Ambos | Líneas de la canción actual, una vez por canción |
| `handoff.*` | Ambos | Traspaso |
| `file.request` · `file.cancel` | Mac → iPhone | Pide un archivo por SHA-256 |
| `library.changed` | Ambos | Avisa de cambios para sincronizar ya |

`state` se envía al cambiar algo y cada 5 s mientras suena, nunca por cada avance. Quien lo recibe calcula la posición.

### Órdenes

`play`, `pause`, `toggle`, `next`, `previous`, `seek`, `shuffle`, `repeat`, `favorite`, `jump`, `queue.move`, `queue.remove`, `queue.playNext`, `queue.add`, `volume`, `mute`, `video`, `bigPicture.open`, `bigPicture.close`, `bigPicture.scene`.

- Repetir un `commandId` devuelve el resultado anterior.
- Si la revisión de la cola no coincide, responde `staleQueue` y envía la cola vigente.
- **Volumen:** solo de la Mac. iOS no permite que una app cambie el volumen del sistema; al controlar el iPhone, el control de volumen no aparece.

## Continuar en el otro equipo

```text
Origen                               Destino
  │ handoff.offer (cola, posición)      │
  ├────────────────────────────────────►│ resuelve la canción y precarga
  │                      handoff.ready  │
  │◄────────────────────────────────────┤
  │ handoff.commit (posición actual)    │
  ├────────────────────────────────────►│ empieza a sonar
  │                    handoff.started  │
  │◄────────────────────────────────────┤
  │ pausa y cierra su sesión            │
```

- **El origen solo se pausa con `handoff.started`.** Si pasan 8 s sin `ready` o 4 s sin `started`, cancela y sigue sonando.
- Si `started` se pierde, el destino avisa en su siguiente `state` con el `handoffId`, y el origen se pausa entonces.
- `commit` lleva la posición y su hora. El destino suma lo transcurrido según el desfase calculado. Error admitido: 500 ms.
- El traspaso envía `PlaybackSession` completa: cola, índice, claves, orden original, manuales, añadidas, contexto, origen, aleatorio, repetición y modo vídeo. Las colas mayores de 200 canciones viajan en partes antes de `offer`.
- Durante una mezcla se traspasa la canción entrante si ya es la actual; si no, se espera al final de la mezcla o se corta a los 3 s.
- El temporizador de apagado viaja con la hora de fin. «Al terminar la canción» también.
- Dos ofertas simultáneas: gana el `handoffId` menor.
- Si el origen estaba en pausa, el destino abre la canción en pausa.

### Archivos propios

Se identifican por SHA-256. Si el destino no lo tiene:

- **Mac → iPhone:** el iPhone lo reproduce con `Range` desde la Mac.
- **iPhone → Mac:** la Mac envía `file.request` con prioridad; el iPhone lo sube y la Mac empieza cuando tiene suficiente. Solo funciona con Openfy activo o reproduciendo en el iPhone.
- Si no se consigue, la entrada queda en la cola marcada como «Está en tu iPhone» y la reproducción salta según `queue-recovery`.
- Un archivo solo entra en la biblioteca tras comprobar tamaño y SHA-256. Se rechazan nombres y rutas recibidos: el destino elige el nombre.

### Una sola escucha

El origen cierra su sesión con el tiempo que él midió. El destino abre la suya con `carriedMs` y `carriedQualified`.

- `carriedMs` se suma **solo** para decidir el 90 %. No se guarda como tiempo del destino, así que los minutos no se duplican.
- Si el origen ya contó la canción, el destino no la vuelve a contar.
- La reproducción repartida cuenta en el equipo que la termina. Al sincronizar viaja solo con sus minutos: la 1.0.0 de Windows, Android e iOS rechaza el intercambio entero si una escucha contada no alcanza el 90 % por sí sola.
- `ListeningClock` recibe esos dos valores al reiniciarse; con cero y falso se comporta igual que hoy. `listening-contract.json` añade los casos.

## Interfaz

| Lugar | iPhone | Mac |
|---|---|---|
| Ajustes | «Tus equipos»: Mac y PC, cada uno con estado, preferencias y desvincular | «Tus equipos»: dispositivos, QR, código y vínculo con el PC |
| Reproductor | Botón de dispositivo junto a AirPlay | Igual, en el mini, el ampliado y la barra de menús |
| Aviso | Tarjeta sobre el mini: «Sonando en tu Mac · Continuar aquí» | Igual, y en la barra de menús |
| Control | El mini muestra lo que suena en la Mac y su nombre | Igual con el iPhone |

- Al controlar otro equipo, el reproductor lo dice siempre con su nombre. Reproducir una canción mientras se controla la envía a ese equipo.
- El aviso para continuar aparece si el otro equipo suena y este no. Descartarlo lo oculta hasta la siguiente canción que empiece allí.
- «Openfy en tu PC» pasa a ser «Tus equipos» en iOS. Los textos de Android no cambian.

## Límites de iOS

- En segundo plano el canal vive mientras el iPhone reproduce. Pausado y suspendido, no responde. La Mac muestra «Abre Openfy en tu iPhone».
- Al volver a primer plano, reconecta en menos de 2 s si la Mac está en la red.
- Las copias grandes piden mantener Openfy abierto y continúan al volver.

## Seguridad

- TLS 1.2 o superior y pin SPKI en todas las rutas. Token de 256 bits por dispositivo, revocable en el momento: cierra canal, eventos y transferencias.
- Comparación en tiempo constante, límite de intentos y tamaños máximos antes de leer el cuerpo.
- `GET files` solo sirve canciones de la biblioteca por su hash; nunca rutas.
- Los enlaces firmados de YouTube no se envían: cada equipo resuelve el suyo.
- Registros sin títulos, tokens, direcciones ni contenido.

## Errores visibles

Usan `alerts-contract.json`. Se añaden `errors.linkUnavailable`, `errors.linkRejected`, `errors.linkSuspended`, `errors.handoffFailed` y `errors.fileOnOtherDevice` en español e inglés.

## Pruebas

- `openfy-link-contract.json`: mensajes, número de comprobación, comparación de relojes, traspaso con pérdidas y duplicados, y órdenes. Lo cargan iOS y Mac. Vitest y xUnit cargan la parte de relojes.
- Simulación de tres equipos con entregas desordenadas, repetidas y perdidas: 1000 semillas fijas; todos acaban iguales y sin copias falsas.
- Migración desde una base `v8` con vínculo y bandeja pendiente.
- Mac y simulador reales en el mismo runner.
- El cliente de Android contra la Mac, con las respuestas grabadas del contrato.
