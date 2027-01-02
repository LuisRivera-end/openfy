# Alertas

> **Categoría:** General · Reglas multiplataforma | **Plataformas:** Web/PWA, Windows, Android, iOS, macOS (beta) | **Tipo:** Regla y referencia | **Estado:** Implementado. iOS está sin compilar ni probar | **Código:** `shared/utils/alerts.ts`, `desktop/Openfy.Core/Alerts.cs`, `android/.../ui/Alerts.kt`, `ios/Openfy/Shared/Alerts.swift` | **Contrato:** `tests/fixtures/alerts-contract.json`

Cuando algo falla, Openfy dice qué no se pudo hacer, por qué y qué puede hacer la persona. El texto nunca incluye códigos HTTP, nombres de excepciones ni mensajes del proveedor. Ese detalle queda solo en los registros locales.

## Cómo se forma el texto

El texto une dos frases: la operación (`alerts.operations.*`) y el motivo (`alerts.reasons.*`). Por ejemplo: «No se pudo guardar el favorito. El servicio no responde en este momento. Vuelve a intentarlo.»

| Motivo | Cuándo | Acción |
|---|---|---|
| `offline` | El dispositivo no tiene internet | Ninguna |
| `timeout` | La respuesta tardó demasiado | Reintentar |
| `pcUnavailable` | El PC no responde | Reintentar |
| `server` | El servicio falla o YouTube rechaza la dirección del audio | Reintentar |
| `inUse` | El archivo está en uso | Reintentar |
| `unknown` | Cualquier otro fallo | Reintentar |
| `expired` | Los resultados caducaron | Actualizar |
| `unavailable`, `restricted` | El contenido ya no existe o YouTube lo limita | Ninguna |
| `signIn`, `humanCheck`, `rateLimited` | YouTube pide identificarse o esperar | Ninguna |
| `noSpace`, `permission` | Falta espacio o un permiso | Ninguna |
| `invalidFile`, `damagedCopy` | El archivo o la descarga no se pueden abrir | Ninguna |
| `conflict` | Otro dispositivo cambió los datos | Ninguna |

Windows añade `libraryUnavailable` mientras el servidor local se reinicia.

## Reglas comunes

- Solo hay una alerta a la vez. La nueva sustituye a la anterior.
- Las confirmaciones duran 4 s y los errores sin acción, 8 s. Una alerta con acción permanece hasta usarla, cerrarla o sustituirla.
- «Reintentar» repite la misma operación. En la reproducción, reintenta la canción.
- Si la reproducción se detuvo, la alerta permanece mientras siga detenida. No ofrece «Reintentar» mientras la cola ya salta o reconecta, ni sin internet. Esa cola la gobierna `queue-recovery-contract.json`, que no cambia.
- Solo se confirma lo que no se ve en pantalla: añadir a la cola o a una playlist e importar música.
- Los lectores de pantalla anuncian cada alerta. Las animaciones respetan el movimiento reducido.

El detalle técnico que la alerta oculta queda en los registros del dispositivo, que acompañan a los [reportes de error](../system/contact-reports.md).

## Presentación

| Plataforma | Control |
|---|---|
| Web/PWA | `AlertNotice.vue`, también dentro del reproductor ampliado. Se detiene el tiempo al pasar el puntero o enfocarla |
| Windows | `InfoBar` (`Views/AlertBar.cs`) en la ventana principal, pantalla completa, minirreproductor y widget |
| Android | Tarjeta de `RecoveryPanel` para los errores y `Snackbar` para las confirmaciones. Los tiempos se alargan según los ajustes de accesibilidad |
| macOS | Avisos sobre el reproductor con «Reintentar» cuando repetir puede ayudar, y alerta del sistema para importar y crear playlists desde los menús |
| iOS | `PlaybackFailureCard` para la reproducción, avisos breves para las confirmaciones y `.alert` del sistema para los demás errores |

## Diferencias pendientes

- En iOS, los errores que no son de reproducción usan el `.alert` del sistema, que explica el motivo pero no ofrece «Reintentar».
- Las importaciones de Spotify y algunos mensajes de sincronización y descargas conservan sus textos propios, sin detalle técnico.

## Añadir un motivo

Cambia el contrato y las cuatro implementaciones juntas. Añade el texto a `shared/locales/{es-MX,en-US}.json` y a los dos `Localizable.strings` de iOS.
