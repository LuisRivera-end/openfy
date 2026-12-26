# Canales de actualización

> **Plataformas:** Windows, Android, iPhone, Web/PWA, Linux y sitio público | **Estado:** 1.0.0 beta en preparación, sin publicar | **Contrato:** `tests/fixtures/update-channel-contract.json`

## Cómo se elige una actualización

`package.json` define `version` (tres números) y `openfyChannel`. Solo `beta` habilita las versiones preliminares. Sin esa propiedad se usa `stable`. Ajustes, Contacto y la entrada actual de Novedades muestran «1.0.0 beta» mientras la compilación sea beta. El historial guarda la versión numérica.

GitHub distingue los canales con `prerelease`. Los buscadores descartan borradores y etiquetas que no cumplan `vM.m.p-build.N`. Comparan los tres números en orden y, en caso de empate, la compilación. Una instalación estable solo recibe finales. Una beta recibe betas y finales posteriores. Para pasar a la final 1.0.0 hay que compilar de nuevo con canal estable y un N mayor que el de todas las betas, y publicar como versión final. Cambiar solo la marca en GitHub dejaría el canal beta dentro del binario.

Windows y Android consultan las últimas 30 publicaciones. iOS consulta hasta tres páginas de 30. Se mantienen las comprobaciones de identidad, origen, tamaño, huella y compatibilidad de cada plataforma. Android exige además que el código de versión aumente incluso cuando cambie la versión principal. El feed local de Windows es explícito y admite una beta verificada desde 0.19.5. En GitHub, quien use una versión estable instala la primera beta manualmente.

## Compatibilidad desde v0.9.0-build.1796449136

Referencias antiguas comprobadas con `git show v0.9.0-build.1796449136:<ruta>`. Las referencias nuevas corresponden al árbol de 1.0.0. Esta revisión del código no sustituye una instalación con los binarios firmados.

- **Windows.** En la etiqueta, `desktop/Openfy.Core/UpdateFeed.cs:52-65,87` excluye borradores y preliminares y verifica ambos digests. `desktop/Openfy.Core/ReleaseInfo.cs:17-30` usa `System.Version` y admite 1.0.0 y el manifiesto de protocolo 1 para win-x64. El campo adicional de canal se ignora (`desktop/Openfy.Core/Contracts.cs:7-8`). `desktop/Openfy.Windows/Services/DesktopUpdates.cs:106-114` prepara el mantenimiento y pasa `--update-request` y `--silent`. El instalador nuevo conserva esa solicitud, comprueba versión, compilación y archivo, espera al proceso y verifica el recibo y el esquema en `desktop/Openfy.Setup/Transaction.cs:144-184`. El protocolo no requiere reenviar el canal. El servidor antiguo usa el rango recibido en `server/utils/desktop-bridge.ts:78` y lo contrasta con la biblioteca en `server/utils/update-maintenance.ts:36-42`.
- **Biblioteca del PC.** La etiqueta termina en SQLite 9 (`server/database/index.ts:134-147`). El manifiesto nuevo permite 1 a 14 (`scripts/package-desktop.ps1:89-91`). Al arrancar, `server/database/index.ts:144-229` aplica sucesivamente 10, 11, 12, 13 y 14. Hay ruta directa a la final sin abrir versiones intermedias. Linux usa el mismo servidor y se reemplaza manualmente.
- **Android.** Rutas relativas a `android/app/src/main/java/app/openfy/android/`. En la etiqueta, `updates/GitHubUpdates.kt:34,63-80,127-134` ignora campos adicionales y preliminares, valida los assets y compara identidad y firma. `updates/AndroidRelease.kt:12-20` admite 1.0.0 con esquema 1, código creciente, mismo certificado, API y ABI compatibles. El descriptor nuevo conserva esos campos (`scripts/package-android.ps1:75-83`). Room parte de 5 (`data/LibraryDatabase.kt:154` antiguo). La versión 9 declara los pasos 5→6→7→8→9 en `data/LibraryDatabase.kt:242,281-335` y los registra en `OpenfyApplication.kt:62-70`. La actualización directa requiere conservar la clave original y el identificador.
- **iPhone y AltStore.** La etiqueta solo ofrece la PWA para iPhone (`README.md:3-11`). El árbol no contiene `ios/` y en `site/scripts/` solo aparece `fetch-media.mjs`. No existían buscador nativo, base nativa ni Source que pudieran actualizarse desde esa etiqueta. La PWA conserva Dexie 4 en ambos extremos (`app/lib/local.ts:16-19`) y sigue al servidor. Instalar la app nativa es una instalación nueva. La Source y el buscador llegaron después en `ace41721` y `dabd8080`. Antes de este cambio, en `c06c799a`, `site/scripts/build-altstore-source.mjs:122` e `ios/Openfy/Updates/GitHubUpdates.swift:153` sí descartaban las preliminares.

### Pruebas con datos sintéticos

En Windows, el inicializador de la etiqueta creó una base SQLite 9. El inicializador nuevo la llevó a 14, conservó una sesión de escucha, creó su registro de cambios y devolvió `ok` en `integrity_check`. Para Android se ejecutó en SQLite en memoria el SQL de las cuatro migraciones sobre el esquema 5 exportado por la etiqueta. En cada paso coincidieron las columnas, tipos, nulabilidad e índices esperados y se conservaron los indicadores de favorita, guardada y disponible sin conexión de una canción sintética. Esta prueba de SQL no ejecuta Room en un dispositivo ni instala un APK.

## Distribución de iPhone y sitio

La descarga principal consulta `/releases/latest`. La Source estable `source.json` solo contiene finales. `source-beta.json` tiene identificador propio y admite también finales para que una compilación posterior sustituya a la beta. Ambas usan el mismo identificador de app. Las entradas antiguas sin canal se consideran estables. No se incorpora una entrada cuyo canal discrepe de GitHub.

El flujo de iOS comprueba el canal del IPA y de la publicación antes de subir archivos. Con `publish=false` no solicita despliegue. Pages despliega un directorio completo desde `main`. En una actualización beta conserva los bytes de la Source estable publicada, si existe, y genera únicamente la beta. Ante errores de lectura distintos de 404 se detiene. Las ejecuciones normales generan los dos archivos.

Antes de publicar la primera beta, la rama que despliega Pages debe disponer de `pages.yml` con la entrada `channel` y del generador de ambas Sources. La referencia local `origin/main` en `1e3b20a2` aún carece de ellos. Coordina la integración de esa infraestructura por separado sin publicar la app beta en la rama estable.
