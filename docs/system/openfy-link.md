# Openfy Link: iPhone y Mac

> **Categoría:** Sistema general · Sincronización | **Plataformas:** macOS e iOS. Android y Windows conservan la [sincronización LAN](lan-sync.md) | **Tipo:** Protocolo y reglas | **Estado:** Implementado para la 1.0.0 beta de Mac. Probado con una Mac y un simulador en CI, no con equipos físicos | **Código:** `ios/Openfy/Link/`, `macos/Openfy/Link/`, `tests/fixtures/openfy-link-contract.json`

El iPhone y la Mac comparten biblioteca, continúan la música del otro y se controlan. Todo ocurre en la red local, cifrado y sin cuenta. Handoff de Apple no sirve aquí porque exige el mismo equipo de firma en las dos apps.

## Papeles

| Equipo | Servidor de | Cliente de |
|---|---|---|
| Mac | iPhone y Android | Windows, opcional |
| Windows | Mac, iPhone y Android | Nadie |
| iPhone | Nadie | Mac y Windows a la vez |
| Android | Nadie | Mac o Windows |

El iPhone no abre ningún puerto. La Mac le pide lo que necesita por el canal que el iPhone mantiene abierto. Android no usa Link. Ve la Mac como si fuera un PC.

## Servidor de la Mac

- SwiftNIO con TLS 1.2 o posterior, puerto 37421 o uno libre que se anuncia por Bonjour (`_openfy._tcp`).
- La identidad está en `sync-identity.json` con permisos `0600`. De los dispositivos vinculados solo se guarda la huella SHA-256 de su token.
- Las rutas `sync/v1` responden igual que el servidor de Node. Las propias de Link son:

| Ruta | Uso |
|---|---|
| `POST /api/link/v1/pair/start`, `reveal`, `finish` | Vincular con un toque |
| `GET /api/link/v1/channel` | WebSocket de control y traspaso |
| `HEAD`, `GET`, `PUT /api/link/v1/files/:hash` | Archivos propios por SHA-256 |

Cada cuerpo admite 8 MiB y cada página de cambios, 4 MiB. El cliente acepta respuestas de hasta 64 MiB.

Si macOS no concede el acceso a la red local, la Mac no se anuncia. «Tus equipos» lo explica, ofrece abrir el ajuste y lo vuelve a intentar.

## Vincular

- **Con un toque.** Los dos equipos muestran seis cifras que dependen del certificado que cada uno ve. La persona compara y acepta en ambos. Un intento caduca a los 60 s y tres rechazos seguidos bloquean nuevos intentos durante 5 minutos.
- **Con QR.** El de iPhone usa `openfy://pair`. El de Android conserva el JSON de la sincronización LAN. La pantalla permite elegir cuál mostrar.
- **Con código o dirección.** Igual que con Windows.

Después, el iPhone ofrece la primera copia: favoritas, playlists, álbumes, historial, descargas, archivos propios, tema y ecualizador. El tema y el ecualizador se copian una sola vez.

## Cambios y conflictos

La migración `v9-sync-links` sustituye el vínculo único y su bandeja por un diario. Cada cambio local escribe una fila y cada vínculo recuerda hasta dónde leyó. Un iPhone ya vinculado conserva su vínculo y sus cambios pendientes.

Cada favorita y playlist lleva `stamp`, un reloj por dispositivo que distingue un cambio viejo de dos cambios simultáneos:

| Comparación | Resultado |
|---|---|
| El recibido es posterior | Se aplica |
| El guardado es posterior o igual | Se confirma sin aplicar |
| Simultáneos con el mismo contenido | Se fusionan los relojes |
| Simultáneos, playlist distinta | Se crea una copia con nombre. Todos los equipos crean la misma |
| Simultáneos, favorita distinta | Gana la edición más reciente |

`stamp` es opcional. Sin él se aplica la regla por revisión, así que Android no cambia. Node lo guarda desde el esquema 14.

Cada equipo envía solo sus propias escuchas. El permiso de compartir historial pertenece a cada vínculo.

## Continuar y controlar

1. El origen ofrece la cola y la posición. El destino prepara la canción.
2. El origen confirma la posición y el destino empieza a sonar.
3. **El origen se pausa solo cuando el destino confirma que suena.** Si no responde, el origen sigue sonando.

Al elegir otro equipo, las canciones que se reproducen suenan en él hasta volver al propio. El reproductor muestra siempre su nombre. Se envían como máximo 200 canciones de la lista, alrededor de la elegida.

Una escucha repartida cuenta en el equipo que la termina. El umbral del 90 % suma lo ya escuchado en el otro, pero los minutos no se duplican.

Los archivos propios se buscan por SHA-256. El iPhone los reproduce desde la Mac y la Mac los pide al iPhone. Si no llegan, la canción queda marcada y la reproducción salta a la siguiente.

## Seguridad

El pin del certificado se comprueba en todas las rutas. Revocar un dispositivo cierra su canal, sus eventos y sus transferencias. Nunca se envían rutas ni enlaces firmados de YouTube. Los registros no incluyen títulos, direcciones ni tokens.

## Límites

- iOS suspende Openfy cuando no suena nada. La Mac muestra entonces «Abre Openfy en tu iPhone».
- iOS no permite que una app cambie el volumen del sistema, así que no aparece al controlar el iPhone.
- Una playlist de más de unas 16 000 canciones supera el tamaño de una petición y no se sincroniza.

## Pruebas

`openfy-link-contract.json` y `lan-sync-contract.json` se cargan en iOS y Mac. Vitest comprueba los relojes en el servidor. `SyncLinksMigrationTests` cubre la migración desde `v8`. El trabajo `ecosistema` de `macos.yml` vincula una Mac y un simulador de verdad y recorre copia, traspaso, control, corte y desvinculación.
