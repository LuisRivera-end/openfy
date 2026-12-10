# Openfy en iOS nativo

> **Categoría:** Plataforma · iOS | **Tipo:** Arquitectura y guía | **Estado:** Vigente | **Código:** `ios/`, `scripts/build-ios-provider.mjs`, `ios/scripts/source-entry.mjs`, `site/scripts/build-altstore-source.mjs`, `.github/workflows/ios.yml`

Openfy para iOS es una aplicación nativa en Swift y SwiftUI para iPhone (`app.openfy.ios`, iOS 17 o posterior, solo familia iPhone). Funciona de manera independiente sin el PC: busca canciones, artistas y álbumes en YouTube Music y reproduce audio en streaming directamente desde el teléfono, manteniendo la reproducción con la pantalla bloqueada y controles del sistema (pantalla de bloqueo, Centro de control, audífonos e interrupciones por llamada).

En esta primera entrega el alcance se limita a búsqueda y reproducción de YouTube Music; todavía no incluye biblioteca local, descargas sin conexión, letras ni vídeos musicales.

## Arquitectura

### Proveedor de YouTube Music y sandbox

- **Paquete compartido con Android:** iOS reutiliza exactamente el mismo paquete JavaScript del proveedor que Android (`android/provider-js`, sin cambios). El script `scripts/build-ios-provider.mjs` lo empaqueta en `ios/build/provider/`, que se incrusta como recurso dentro del bundle de la app.
- **Ejecución en `JavaScriptCore`:** `ios/Openfy/Provider/ProviderRuntime.swift` carga y ejecuta el paquete JS sobre `JavaScriptCore` con un adaptador HTTP nativo (`ProviderHTTP.swift`).
- **Sandbox `__decipher` en QuickJS-ng:** la evaluación de funciones de descifrado de YouTube corre aislada en QuickJS-ng v0.18.0 vendorizado en `ios/third-party/quickjs-ng/` (licencia MIT, suma SHA-256 registrada en `ios/third-party/quickjs-ng/VERSION`), enlazado mediante la librería estática `QuickJS` (`ios/Native/OpenfyQuickJS.c` y `DecipherSandbox.swift`) con un límite de ejecución de **1 segundo**.
- **Reglas de red y tiempos (idénticas a Android):**
  - Solo conexiones HTTPS a hosts permitidos de YouTube.
  - Límite de **16 MiB** por respuesta HTTP.
  - Tiempo máximo de **60 segundos** por llamada al proveedor (**15 segundos** para `resolveMusicVideo` y para resolver el audio de una pista).
  - Conjunto de métodos permitidos idéntico al del proveedor de Android.

### Audio y reproducción

- **Streaming sin disco:** `ios/Openfy/Playback/YouTubeResourceLoader.swift` implementa `AVAssetResourceLoaderDelegate` sobre el esquema personalizado `openfy-yt://<videoId>`.
- **Lectura por rangos y renovación:** solicita bloques de como máximo **1 MiB** (`≤ 1 MiB`) y realiza como máximo **una sola renovación de URL** si el enlace firmado expira durante la sesión. El audio nunca se escribe ni se guarda en disco.
- **Sesión de audio y controles:** `AudioSessionCoordinator.swift` y `NowPlaying.swift` configuran la sesión de audio en segundo plano (`UIBackgroundModes: [audio]`), los controles de pantalla de bloqueo/Centro de control, los comandos de audífonos y la pausa limpia ante llamadas o desconexión de salida de audio.
- **Restauración al abrir:** si había una pista en curso, la app restaura la sesión pausada al volver a abrirse sin consultar a YouTube ni reanudar la música automáticamente.

## Archivos clave

| Ruta | Responsabilidad |
|---|---|
| `ios/project.yml` | Especificación de XcodeGen (`QuickJS`, `Openfy`, `OpenfyTests` e `Info.plist`) |
| `scripts/build-ios-provider.mjs` | Empaquetado de `android/provider-js` hacia `ios/build/provider/` |
| `ios/Openfy/Provider/ProviderRuntime.swift` | Arranque de `JavaScriptCore`, puente nativo y llamadas al proveedor |
| `ios/Openfy/Provider/ProviderHTTP.swift` | Reglas de hosts HTTPS, límite de 16 MiB y tiempos de espera |
| `ios/Openfy/Provider/DecipherSandbox.swift` | Invocación de `__decipher` en QuickJS-ng con límite de 1 s |
| `ios/third-party/quickjs-ng/` | Código fuente vendorizado de QuickJS-ng v0.18.0 (`LICENSE`, `VERSION`) |
| `ios/Openfy/Playback/YouTubeResourceLoader.swift` | `AVAssetResourceLoaderDelegate` (`openfy-yt://<videoId>`, bloques ≤ 1 MiB, 1 renovación) |
| `ios/Openfy/Playback/PlaybackController.swift` | Cola de reproducción, estado y restauración pausada |
| `ios/Openfy/Playback/AudioSessionCoordinator.swift` | Categoría de audio en segundo plano, interrupciones y rutas |
| `ios/Openfy/Playback/NowPlaying.swift` | Metadatos de pantalla de bloqueo y comandos remotos |
| `ios/Openfy/Shared/ArtworkUrls.swift` | Normalización de portadas alineada con `tests/fixtures/artwork-contract.json` |
| `ios/scripts/source-entry.mjs` | Genera `openfy-ios-source-entry.json` a partir del `.ipa` validado |
| `site/scripts/build-altstore-source.mjs` | Construye `source.json` para GitHub Pages a partir de los lanzamientos |
| `.github/workflows/ios.yml` | Compilación, pruebas XCTest en simulador y publicación del `.ipa` |

## Compilación en CI y pruebas

El proyecto Xcode (`ios/Openfy.xcodeproj`) se genera con **XcodeGen** desde `ios/project.yml` y no se versiona en el repositorio. Como Swift/iOS solo compila en macOS, toda la compilación y las pruebas nativas se ejecutan en GitHub Actions (`.github/workflows/ios.yml`):

- **En cada `push` o PR hacia `dev`** que toque `ios/`, `android/provider-js/`, `scripts/build-ios-provider.mjs` o el propio workflow: genera el paquete JS, crea el `.xcodeproj` con XcodeGen, compila la app para el simulador de iOS y ejecuta `ios/OpenfyTests`.
- **Cobertura de `ios/OpenfyTests`:**
  - `ArtworkContractTests.swift`: valida el contrato compartido `tests/fixtures/artwork-contract.json`.
  - `ProviderHostTests.swift`: valida lista blanca de hosts HTTPS, límite de 16 MiB y timeout del sandbox QuickJS-ng (`≤ 1,5 s`).
  - `ProviderRuntimeTests.swift`: valida `ProviderRuntime` con un paquete JS falso.
  - `ResourceLoaderTests.swift`: valida `YouTubeResourceLoader` contra un servidor HTTP local falso.
- **Pruebas locales en Windows (sin macOS):** las piezas de empaquetado y generación de la Source de AltStore se verifican con Vitest usando el Node privado:

```powershell
npx vitest run tests/unit/altstore-source.test.ts tests/unit/ios-provider-bundle.test.ts
```

## Publicación y Source de AltStore

La distribución se realiza a través de una **Source de AltStore** publicada en GitHub Pages:

```text
https://luisrivera-end.github.io/openfy/source.json
```

`site/scripts/build-altstore-source.mjs` genera `source.json` dentro de `.github/workflows/pages.yml` (la Source permanece vacía hasta que exista la primera release con un `.ipa` publicado). Cada entrada declara `entitlements: []` y extrae la sección `privacy` directamente del `Info.plist` del `.ipa`.

### Pasos de publicación de una versión

1. Crear y publicar la release del proyecto (por ejemplo `v0.13.0`) siguiendo el flujo habitual de versiones.
2. Lanzar el workflow de iOS en GitHub Actions para compilar, validar y adjuntar el `.ipa` a esa release:

```bash
gh workflow run ios.yml --ref dev -f tag=<tag> -f publish=true
```

Al ejecutarse con `workflow_dispatch`, `tag` y `publish=true`, el workflow:

1. Genera el `.ipa` para `arm64` sin certificado ni cuenta de Apple, con firma ad-hoc (`codesign -s -`) y los entitlements vacíos de `ios/Openfy/Openfy.entitlements`: AltStore, SideStore y LiveContainer leen esa firma antes de volver a firmar con tu Apple ID (sin ella, AltServer falla con el error 2005).
2. Valida el paquete: bundle id (`app.openfy.ios`), versiones (`MARKETING_VERSION` y `CURRENT_PROJECT_VERSION`), `UIBackgroundModes: audio`, arquitectura `arm64`, firma ad-hoc válida sin certificado, entitlements legibles y ausencia de perfil de aprovisionamiento.
3. Crea `openfy-ios-source-entry.json` con `ios/scripts/source-entry.mjs`.
4. Sube el `.ipa`, `openfy-ios-source-entry.json` y `SHA256SUMS.txt` a la release de GitHub indicada por `tag`.
5. Relanza `pages.yml` para actualizar `source.json` en GitHub Pages.

## Instalación paso a paso

La Source `https://luisrivera-end.github.io/openfy/source.json` es compatible con **SideStore**, **AltStore Classic** y **LiveContainer**.

### Opción recomendada: SideStore (iloader + LocalDevVPN)

1. Instala **SideStore** en el iPhone usando **iloader** desde el PC y activa el perfil de desarrollador en **Ajustes → General → Gestión de VPN y dispositivos**.
2. Instala y configura **LocalDevVPN** en el iPhone (necesaria para que SideStore firme y renueve apps en el propio teléfono sin volver a conectarlo al PC).
3. Abre **SideStore**, ve a la pestaña **Sources**, pulsa **+** y añade la URL:
   `https://luisrivera-end.github.io/openfy/source.json`
4. Abre la Source de Openfy, selecciona **Openfy** y pulsa **Install** (con LocalDevVPN activo).
5. Cuando haya una nueva versión, SideStore la mostrará en **My Apps** para actualizarla desde la misma Source.

### Opción alternativa: AltStore Classic

1. Con AltServer ejecutándose en el PC y el iPhone conectado, abre **AltStore** en el teléfono.
2. En **Sources**, añade `https://luisrivera-end.github.io/openfy/source.json`.
3. Instala **Openfy** desde la Source.

### Opción alternativa: LiveContainer

Útil si ya ocupaste las ranuras de aplicaciones permitidas por una cuenta gratuita de Apple:

1. Instala **LiveContainer** mediante SideStore o AltStore.
2. Dentro de LiveContainer, añade la Source `https://luisrivera-end.github.io/openfy/source.json` (o descarga el `.ipa` desde la release de GitHub e impórtalo).
3. Instala y abre **Openfy** dentro de LiveContainer.

## Limitaciones actuales

- **Firma gratuita de 7 días:** las cuentas gratuitas de Apple firman las apps por 7 días. SideStore permite renovar la firma desde el propio iPhone sin PC mientras LocalDevVPN esté activo.
- **Una sola VPN activa en iOS:** iOS no permite mantener dos túneles VPN activos al mismo tiempo. Si usas **Tailscale** para otros servicios, tendrás que desactivarlo brevemente al activar **LocalDevVPN** para firmar o renovar con SideStore.
- **Audio en segundo plano dentro de LiveContainer:** el soporte de audio con pantalla bloqueada dentro de LiveContainer depende de las claves declaradas en el `Info.plist` de LiveContainer. Si el audio se detiene al bloquear el iPhone dentro de LiveContainer, instala Openfy directamente con **SideStore**.
- **Alcance de la versión 0.13.0:** solo búsqueda y reproducción en streaming de YouTube Music; aún no hay biblioteca local, descargas offline, letras ni vídeos.

## Fases futuras

- **Fase 3:** biblioteca local en el dispositivo, favoritos y descargas sin conexión.
- **Fase 4:** letras sincronizadas, sistema de temas y pantalla de Inicio.
- **Fase 5:** vinculación con Openfy en Windows, importación de Spotify y Mixup.
