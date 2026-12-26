# Canales de actualización

> **Plataformas:** Windows, Android, iPhone, Web/PWA, Linux, macOS y sitio público | **Estado:** 1.0.0 pre-release en preparación | **Contrato:** `tests/fixtures/update-channel-contract.json`

## Canal y nombre visible

Windows, Android, iPhone, web/PWA y Linux usan `version: "1.0.0"`, `openfyChannel: "stable"` y `openfyStage: "pre-release"` de `package.json`. El canal predeterminado es estable. La etapa solo cambia el nombre en Ajustes, Contacto y la entrada actual de Novedades. Para la final deja la etapa vacía o elimina el campo. Los números del paquete y las etiquetas nunca contienen ese texto.

| Distribución | Nombre visible | Canal | GitHub |
|---|---|---|---|
| Cinco plataformas, primera entrega | 1.0.0 pre-release | stable | Publicación normal, `prerelease=false` |
| Cinco plataformas, final | 1.0.0 | stable | Publicación normal con compilación mayor |
| Mac | 1.0.0 beta | beta en `macos/project.yml` | Publicación aparte, `prerelease=true` |

Cada publicación requiere una etiqueta distinta `vM.m.p-build.N`. Los buscadores descartan borradores y etiquetas inválidas. Comparan los tres números en orden y después la compilación. Una instalación estable de 0.9.0 o 0.19.5 puede recibir la primera entrega normal y luego la final con un N superior. La marca de GitHub excluye la publicación de Mac de los clientes estables. El canal beta admite preliminares y publicaciones normales compatibles posteriores.

Windows y Android consultan las últimas 30 publicaciones. iOS consulta hasta tres páginas de 30. Se conservan las validaciones de identidad, origen, tamaño, huella y compatibilidad. Android exige además un código creciente. El feed local de Windows sigue admitiendo paquetes verificados. La PWA sigue al servidor y Linux se actualiza manualmente.

## Novedades al pasar a la final

El historial guarda solo `major.minor.patch`. Quien ya cerró las Novedades de 1.0.0 pre-release podrá instalar la final por compilación, pero no volverá a ver el cuadro automáticamente. Puede consultar el texto actualizado desde Ajustes. Se conserva esta regla.

Para la entrega final se puede actualizar la entrada 1.0.0 y comunicar los cambios en GitHub, o acordar un contrato nuevo que registre también la etapa y migre el estado guardado en cada plataforma. Otra opción, si cambia la numeración prevista, sería publicar una versión numérica posterior. No se debe duplicar la entrada 1.0.0.

## Compatibilidad desde v0.9.0-build.1796449136

Referencias antiguas comprobadas con `git show v0.9.0-build.1796449136:<ruta>`. Las referencias nuevas corresponden al árbol de 1.0.0. Esta revisión del código no sustituye una instalación con los binarios firmados.

- **Windows.** En la etiqueta, `desktop/Openfy.Core/UpdateFeed.cs:52-65,87` excluye borradores y preliminares y verifica ambos digests. `desktop/Openfy.Core/ReleaseInfo.cs:17-30` usa `System.Version` y admite 1.0.0 y el manifiesto de protocolo 1 para win-x64. El campo adicional de canal se ignora (`desktop/Openfy.Core/Contracts.cs:7-8`). `desktop/Openfy.Windows/Services/DesktopUpdates.cs:106-114` prepara el mantenimiento y pasa `--update-request` y `--silent`. El instalador nuevo conserva esa solicitud, comprueba versión, compilación y archivo, espera al proceso y verifica el recibo y el esquema en `desktop/Openfy.Setup/Transaction.cs:144-184`. El protocolo no requiere reenviar el canal. El servidor antiguo usa el rango recibido en `server/utils/desktop-bridge.ts:78` y lo contrasta con la biblioteca en `server/utils/update-maintenance.ts:36-42`.
- **Biblioteca del PC.** La etiqueta termina en SQLite 9 (`server/database/index.ts:134-147`). El manifiesto nuevo permite 1 a 14 (`scripts/package-desktop.ps1:90-92`). Al arrancar, `server/database/index.ts:144-229` aplica sucesivamente 10, 11, 12, 13 y 14. Hay ruta directa a la final sin abrir versiones intermedias. Linux usa el mismo servidor y se reemplaza manualmente.
- **Android.** Rutas relativas a `android/app/src/main/java/app/openfy/android/`. En la etiqueta, `updates/GitHubUpdates.kt:34,63-80,127-134` ignora campos adicionales y preliminares, valida los assets y compara identidad y firma. `updates/AndroidRelease.kt:12-20` admite 1.0.0 con esquema 1, código creciente, mismo certificado, API y ABI compatibles. El descriptor nuevo conserva esos campos (`scripts/package-android.ps1:76-84`). Room parte de 5 (`data/LibraryDatabase.kt:154` antiguo). La versión 9 declara los pasos 5→6→7→8→9 en `data/LibraryDatabase.kt:242,281-335` y los registra en `OpenfyApplication.kt:62-70`. La actualización directa requiere conservar la clave original y el identificador.
- **iPhone y AltStore.** La etiqueta solo ofrece la PWA para iPhone (`README.md:3-11`). El árbol no contiene `ios/` y en `site/scripts/` solo aparece `fetch-media.mjs`. No existían buscador nativo, base nativa ni Source que pudieran actualizarse desde esa etiqueta. La PWA conserva Dexie 4 en ambos extremos (`app/lib/local.ts:16-19`) y sigue al servidor. Instalar la app nativa es una instalación nueva. La Source y el buscador llegaron después en `ace41721` y `dabd8080`. Antes de este cambio, en `c06c799a`, `site/scripts/build-altstore-source.mjs:122` e `ios/Openfy/Updates/GitHubUpdates.swift:153` sí descartaban las preliminares.

### Pruebas con datos sintéticos

En Windows, el inicializador de la etiqueta creó una base SQLite 9. El inicializador nuevo la llevó a 14, conservó una sesión de escucha, creó su registro de cambios y devolvió `ok` en `integrity_check`. Para Android se ejecutó en SQLite en memoria el SQL de las cuatro migraciones sobre el esquema 5 exportado por la etiqueta. En cada paso coincidieron las columnas, tipos, nulabilidad e índices esperados y se conservaron los indicadores de favorita, guardada y disponible sin conexión de una canción sintética. Esta prueba de SQL no ejecuta Room en un dispositivo ni instala un APK.

## Distribución de iPhone y sitio

El sitio consulta `/releases/latest` y omite borradores y preliminares de GitHub. El iPhone usa exclusivamente `source.json` para ambas entregas. El generador excluye publicaciones preliminares, borradores y entradas con canal distinto de estable. Las entradas antiguas sin canal cuentan como estables.

El flujo de iOS verifica la versión, la compilación, `OpenfyChannel` y `OpenfyStage` del IPA. Antes de subir archivos exige un lanzamiento normal y después solicita Pages en `main`. Con `publish=false` no solicita despliegue. La rama de despliegue debe incluir el generador de la Source estable.
