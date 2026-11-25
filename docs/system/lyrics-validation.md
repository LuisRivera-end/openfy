# Verificación del sistema de letras

> **Categoría:** Sistema general · Letras | **Plataformas:** Backend, Windows, Web/PWA, Android (contratos) | **Tipo:** Arquitectura, API y validación | **Estado:** Vigente (pendiente iPhone físico) | **Código:** `server/utils/lyrics.ts`, `shared/utils/lyrics.ts`, `desktop/Openfy.Core/LyricsMatching.cs`

## Comportamiento

La vista de letras comparte el reproductor existente: usa su posición y su seek sin crear otro elemento de audio ni cambiar la pausa. El panel de escritorio alterna con la cola; el reproductor ampliado muestra la letra junto a la canción (a la derecha en pantallas anchas, bajo una cabecera compacta en estrechas) sin ocultar portada ni controles; en Big Picture solo aparece la letra sincronizada (ver [Big Picture](../general/big-picture.md#sin-letra-sincronizada)). El desplazamiento manual suspende el seguimiento hasta pulsar **Seguir reproducción**. Los versos admiten teclado; los cambios de línea no se anuncian continuamente a lectores de pantalla y el desplazamiento respeta movimiento reducido.

El servidor resuelve archivos locales usando la biblioteca y canciones de YouTube mediante datos validados. La prioridad es letra incrustada sincronizada, LRCLIB sincronizado, texto incrustado y texto del proveedor; YouTube.js aporta un respaldo de texto. Las coincidencias mantienen palabras de versión como live o remix y rechazan diferencias de duración mayores de dos segundos. La duración medida del audio puede invalidar la coincidencia anterior.

## Sincronización por palabra (2026-11-25)

Solo se marca la palabra cuando la fuente trae sus tiempos: LRCLIB `lyricsfile` (YAML *Lyricsfile 1.0*, comprobando `hasWordSync` y con tiempos opcionales `end_ms` por palabra y línea), LRC mejorado (marcas `<mm:ss.xx>` dentro del verso, en la letra incrustada o en LRCLIB) o SYLT incrustado por fragmentos. No hay estimación ni alineación con el audio; sin esos tiempos se mantiene la sincronización por verso. Las marcas nunca se muestran como texto. Se descartan los tiempos que retroceden o pasan del límite del verso (permitiendo solapamientos explícitos de `line.end` en `lyricsfile`). La regla de palabra activa (incluido `word.end`) está duplicada en `shared/utils/lyrics.ts` y `Openfy.Core` y fijada por `tests/fixtures/lyrics-contract.json`. Los resultados guardados con un formato anterior (`format < 3`) se vuelven a resolver automáticamente al detectar internet sin migración de esquema (`format: 3`), manteniendo el acceso local intacto sin conexión. El panel lateral de escritorio en Windows usa también `LyricWords` mientras el botón **Reintentar letras** permanece visible únicamente como respaldo ante error o ausencia y desaparece cuando la letra está cargada.

SQLite se actualiza desde versión 1 a 2 sin reemplazar tablas de la biblioteca; las letras y el indicador de extracción se añaden de forma separada. Los archivos ya importados se leen de forma diferida. IndexedDB se actualiza de forma aditiva y conserva snapshots, descargas y eventos. Los resultados positivos caducan a los 30 días y las ausencias a las 24 horas. Las letras guardadas siguen siendo legibles sin conexión aun si caducaron. Los fallos temporales no se convierten en ausencias; una alternativa útil puede mostrarse durante un fallo sin guardarse como resultado fresco del servidor.

LRCLIB recibe las consultas de una en una con separación mínima de 300 ms e identificación de Openfy. Cada solicitud tiene un timeout de 12 segundos. Los estados 429/503 aplican un cooldown basado en `Retry-After` más jitter; durante ese plazo no se contacta de nuevo al proveedor. No se envía audio ni se requiere una clave de API. La documentación del servicio está en [LRCLIB](https://lrclib.net/docs.txt).

Las descargas de audio y las consultas de letras se completan independientemente. Al descargar y al recuperar conexión (`POST /api/lyrics/backfill`) se completan y actualizan las letras de las descargas listas. La ausencia o el fallo de una letra no invalida el audio ni elimina archivos. Consultar letras de YouTube no descarga su audio.

## Validación automatizada

Comprobación original en Windows el 12 de noviembre de 2026 y actualización LRCLIB `lyricsfile` verificada en el worktree aislado `feat/lyricsfile-word-sync` el 25 de noviembre de 2026: revisión TypeScript/Vue (`npm run typecheck`), compilación de producción (`npm run build`), 361 pruebas unitarias en 34 archivos Vitest (`npm test`), 190 pruebas .NET (`Openfy.Tests`), compilación sin advertencias ni errores de `Openfy.Windows`, y 38 escenarios E2E en Playwright (`lyrics.spec.ts` y `downloads.spec.ts`) repartidos entre Chromium y WebKit móvil.

Las pruebas unitarias cubren `parseLyricsfile` (YAML estricto sin alias, claves duplicadas ni etiquetas personalizadas), `word.end`, solapamientos de `line.end`, tiempos LRC, offsets, marcas múltiples, huecos, límites temporales, letras incrustadas, coincidencias, prioridad de fuentes, caché, auto-actualización `format: 2 → 3`, migración desde SQLite v1, errores, instrumental y throttling del proveedor. Las pruebas de navegador utilizan letras y audio sintéticos propios, bases temporales y el servidor independiente en `127.0.0.1:4175`.

Los flujos nuevos comprueban validación del endpoint y acceso privado, letras locales, seek pausado, seguimiento manual/automático, respuestas tardías, duración medida de YouTube y reintento, texto sin tiempos, instrumental, ausencia, guardado con descargas y reapertura offline. Las pruebas de modo offline utilizan el service worker de producción; las pruebas de respuestas simuladas bloquean el service worker para que las interceptaciones sean deterministas en ambos motores.

El contrato añadido es `POST /api/lyrics/resolve`, con `{ entry, duration?, refresh? }`: `entry` usa el tipo compartido de reproducción local/YouTube y `duration` permite aportar los segundos medidos por el audio. La respuesta incluye clave de canción, firma de metadatos, estado (`synced`, `plain`, `instrumental` o `not_found`), texto, líneas con tiempos en segundos, fuente, atribución y fechas de caché. Datos inválidos devuelven 400, una pista local inexistente devuelve 404 y un fallo temporal devuelve 503 con `LYRICS_UNAVAILABLE`; los límites incluyen `Retry-After`.

Capturas: `output/playwright/chromium-lyrics.png` y `output/playwright/mobile-webkit-lyrics.png`.

Se comprobó también el endpoint de producción con una canción obtenida del catálogo real: «I Want to Live», de Borislav Slavov, con duración de catálogo de 234 segundos. LRCLIB entregó letra sincronizada con 47 marcas temporales. En una segunda consulta de diagnóstico, omitiendo los artistas para saltar deliberadamente LRCLIB, YouTube.js devolvió texto y atribución para el mismo identificador. Las comprobaciones se realizaron contra la base temporal del servidor de pruebas, sin importar música ni modificar la biblioteca personal; no se registró el texto de las letras.

## Límites

La disponibilidad y exactitud dependen del catálogo de letras, de sus tiempos y de los metadatos. Los resultados del proveedor externo pueden cambiar. Las pruebas con respuestas simuladas no acreditan cobertura del catálogo real. La sincronización por palabra depende de que la fuente traiga los tiempos (ahora también vía `lyricsfile` de LRCLIB); no se implementa estimación por sílabas, alineación local con el audio, traducción, edición manual ni carga de archivos LRC independientes. Android se planifica aparte en [Fase 2 Android](../superpowers/plans/2026-11-25-android-lyricsfile-phase2.md).

La aceptación física en Safari/PWA del iPhone permanece pendiente, incluyendo modo avión, bloqueo/desbloqueo y tamaño de texto aumentado. Seguir [el protocolo de iPhone](../platforms/web-pwa/iphone-validation.md).
