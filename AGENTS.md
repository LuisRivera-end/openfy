# Documentación del proyecto

La documentación está organizada por categoría en [docs/README.md](docs/README.md):

- [docs/platforms/](docs/platforms/README.md): documentación específica por plataforma (`windows`, `android`, `ios`, `web-pwa`, `linux`, `site`).
- [docs/system/](docs/system/README.md): sistema general (servidor Node/Nitro, SQLite, arranque, diagnóstico, YouTube Music, descargas, letras, motion art y telemetría).
- [docs/general/](docs/general/README.md): elementos generales transversales (dirección visual, temas, pantallas comunes, iconos, novedades, auditorías e historial).
- [docs/superpowers/](docs/superpowers/README.md): especificaciones de diseño (`specs/`) y planes de implementación (`plans/`).

# Reglas obligatorias

Se aplican a todos los cambios, en todas las plataformas. Un cambio que incumpla cualquiera de las dos no está terminado.

## 1. La misma lógica funcional en todas las plataformas

Web/PWA, Windows, Android e iOS deben comportarse igual: reglas, orden, límites, estados, valores predeterminados, errores y casos límite.

- Antes de implementar o corregir algo en una plataforma, lee cómo lo hacen las demás e iguala su comportamiento. No inventes una variante.
- Si cambias el comportamiento, cámbialo en todas las plataformas que tengan esa función. Si alguna queda fuera, indica cuál y qué falta.
- Solo pueden diferir la presentación con controles nativos y las excepciones reales de la plataforma: una restricción del sistema o una integración que solo existe allí. «Aún no se ha portado» es una diferencia pendiente, no una excepción.
- Registra las excepciones y las diferencias pendientes en [docs/general/platform-parity.md](docs/general/platform-parity.md).
- Fija las reglas compartidas con un contrato en `tests/fixtures/*-contract.json` y pruébalo en cada plataforma que implemente la función.

## 2. La documentación se actualiza con el cambio

- Actualiza en el mismo cambio las páginas de `docs/` afectadas: comportamiento, arquitectura, comandos, versiones de esquema, plataformas, limitaciones y la cabecera («Plataformas» y «Estado»).
- Busca en `docs/` las afirmaciones que el cambio deja obsoletas y corrígelas.
- Si creas una página, añádela a [docs/README.md](docs/README.md) y al README de su categoría.
- Actualiza [CLAUDE.md](CLAUDE.md) y este archivo si cambian los comandos, la arquitectura o los contratos.
- En la entrega, indica qué documentos actualizaste o que no hacía falta ninguno.

# Perfiles de artista

Conserva la paleta compartida en `tests/fixtures/artist-theme-contract.json`. El degradado de los perfiles del catálogo en Windows y web/PWA sigue la referencia de iOS en `ArtistPage.swift`. Verifica las posiciones de `tests/fixtures/artist-viewport-contract.json` con `ArtistThemeTests`, `tests/e2e/artist-identity.spec.ts` y el [recorrido nativo](docs/platforms/windows/native-design-parity.md). La longitud de la discografía y la presencia de artistas similares no determinan los colores visibles.

# Canales de actualización

Usa `version` numérica y `openfyChannel` en `package.json` (estable si falta). Conserva `tests/fixtures/update-channel-contract.json` en TypeScript, C#, Kotlin y Swift. La final requiere una compilación mayor. La etapa `openfyStage` solo afecta al nombre. Publica 1.0.0 pre-release como estable y reserva la beta para macOS. Comprueba la Source estable de AltStore con `tests/unit/altstore-source.test.ts` y consulta [canales de actualización](docs/system/release-channels.md).

# Openfy Social

En `scripts/configure-social.mjs`, `--check` y `--write` son locales. Solo `--verify` consulta una instancia ya configurada. La variante de prueba `scripts/test-social-d1.mjs <miniflare> --browser` simula a los proveedores de identidad. Prueba también con `--firebase-google --browser` para el modo gestionado del piloto (`GOOGLE_AUTH_MODE = "firebase"`). Conserva el correo público de asistencia separado del UID verificado de moderación. No uses el servicio público en las pruebas locales.

En Windows conserva la sesión única de Amigos en el Node existente y la navegación en WinUI. Genera `Assets/Social` con `scripts/build-social.mjs` y ejecuta `node scripts/test-windows-social.mjs` para comprobar las reaperturas. En Android la misma sesión corre en QuickJS (`social/android/`, `SocialRuntime.kt`) y la interfaz en Compose. Tras cambiar `social/windows/`, `social/android/` o el motor ejecuta también `node scripts/test-android-social.mjs`. En iOS `AppServices.social` posee la única sesión, `SocialRuntime.swift` ejecuta `social/ios/session.ts` en JavaScriptCore con las funciones de `social/android/platform.js`. Ningún formulario abre una página web. `social/native/main.ts` solo traslada, una vez y sin mostrarse, los registros de versiones anteriores. Si la cambias, ejecuta `tests/e2e/social-records.spec.ts`. Las reglas de los formularios nativos están en `social/native/forms/`. Cada app declara en `init.forms` los que dibuja. Al cambiar un control o el recorte, actualiza las cuatro apps y `tests/fixtures/social-crop-contract.json`. Mantén iguales ambos anfitriones y comprueba `FriendsTests`. El [recorrido de Windows](docs/platforms/windows/performance-and-builds.md) incluye `--social-banner`, `--social-layout`, `--social-resume` y `--social-measure`. No registres los mensajes de la canalización ni los registros protegidos.

En macOS, compila `node scripts/build-social.mjs macos/build/social`, inicia `node scripts/social-local.mjs --test --memory` y ejecuta `MacSocialTests`. Tras cambiar vistas o formularios, lanza también el grupo de estabilidad `amigos` de `macos.yml`. Las pruebas del Mac nunca deben usar el servicio público.

En Windows, `--social-check --social-test-port 4188` con directorios aislados y el servidor local de pruebas comprueba también los accesos del perfil lateral y el cierre de sesión. Añade `--social-capture` para guardar las dos vistas en el directorio de estado de prueba. Usa un `--port` libre para el backend si la app instalada está abierta.

Después de compilar la web, `node scripts/preview-social.mjs --test --check` comprueba dos bibliotecas temporales y la actualización de una lista seguida. Sin `--check` abre el recorrido interactivo con dos cuentas ficticias. Para probar una compilación aislada con este recorrido o con `bench-social.mjs`, apunta `OPENFY_TEST_SERVER` al archivo `server/index.mjs` generado.

El canal de eventos comparte `social/client/live.ts`, `social/service/live.ts` y el contrato `events`. No añadas sondeo HTTP de respaldo. Verifica `node scripts/test-social-d1.mjs <miniflare> --firebase-google --events --playlists` y `--events --day --media --hours=1` con D1 y SocialLive SQLite locales. Añade `--previous-client` para comprobar las aplicaciones anteriores y `--extended` para medir vueltas a la aplicación, biblioteca y fotos. Mantén `text/plain` con la sesión en el cuerpo para evitar OPTIONS y no registres cuerpos. Aplica `schema.sql` antes de desplegar un Worker que use `social_usage`. Conserva la migración SQLite y el enlace LIVE de Wrangler. No expongas credenciales en URLs ni en mensajes entre pestañas.

`node scripts/bench-social.mjs --test` mide el recorrido de alta, edición y publicación con datos ficticios. `node scripts/test-social-d1.mjs <miniflare> --playlists` mide las solicitudes, los cuerpos JSON, el espacio y las filas D1 de las playlists. Conserva `sharing` y `playlistCache` en el contrato de las cuatro plataformas. Revalida el acceso al abrir, volver, reproducir y copiar. La caché solo contiene metadatos y el catálogo común solo admite canciones de listas publicadas.

Conserva `friendsPanel` del contrato social en los cuatro clientes. Comprueba los acabados de `friendsPanel.styles` en Clásico, Glass, Clay y Minimal. Verifica `friendsPanel.contrast` con perfiles claros y oscuros. El marco Clay de Social usa `profileClayTint` y conserva el fondo del perfil. El acceso a Amigos muestra el panel derecho y **Compartir playlist** abre un diálogo sobre el perfil. Comprueba `friendsPanel.keepsPage` y `friendsPanel.profilePalette` con el perfil, el borrador del editor y los atajos fuera de campos y diálogos. Mantén separadas la sincronización local del PC y las sesiones de la cuenta.

En el contrato social, `profileSong` solo admite canciones de catálogo y fragmentos manuales de hasta 30 s. Conserva el inicio entero `anthem.start`, la cola de la píldora y la prioridad del control manual. Prueba `searchSongs`, `preview`, `scrubPreview`, `previewProgress` y `stopPreview` en los puentes nativos. Al modificar el perfil comprueba los colores del marco completo y su restauración al salir con `tests/e2e/social.spec.ts` y `--social-check --social-capture` en Windows.

Consulta [Amigos](docs/system/social.md) y `tests/fixtures/social-contract.json`. Las cuatro plataformas usan `social/client/` y `social/shared/`. El Worker de `social/service/` y su D1 son independientes de la biblioteca de reproducción. Preserva el modo local sin cuenta, el filtrado de archivos importados, las comprobaciones de audiencia en servidor y los planes gratuitos sin facturación. Usa solo identidades ficticias en `node scripts/social-local.mjs --test --memory`.

Verifica `vue-tsc -p social --noEmit`, los tests de Social y `tests/e2e/social.spec.ts`. Antes de una compilación .NET directa ejecuta también `node scripts/build-social.mjs desktop/Openfy.Windows/Assets/Social` y antes de XcodeGen `node scripts/build-social.mjs ios/build/social`. Gradle prepara `:app:buildSocial`. `OPENFY_SOCIAL_ORIGIN` y `NUXT_PUBLIC_SOCIAL_ORIGIN` son direcciones HTTPS públicas. No incluyas credenciales ni configuraciones privadas en los paquetes. La [guía de operación](docs/system/social.md#desarrollo-y-verificación) incluye las pruebas del Worker y el ensayo de carga.

# Escenas de Big Picture

Web/PWA, Windows, iOS y Android comparten el estudio de nueve fondos. Consulta [Big Picture](docs/general/big-picture.md#estilo-escenas) y `tests/fixtures/scenes-studio-contract.json`. Si cambias el aspecto de los fondos o de los estilos predefinidos, regenera las imágenes de `public/scenes/` con `node scripts/render-scenes.mjs` usando el Node privado y Chromium de Playwright. Comprueba `tests/unit/scenes-palette.test.ts` y `tests/e2e/big-picture-scenes.spec.ts`. El contrato cinético compartido sigue en `kinetic-lyrics-contract.json`.

En Windows, `scenes-player/` adapta el mismo editor y el mismo renderizador al reloj y al analizador nativos mediante WebView2 local. Antes de compilar directamente con .NET, ejecuta `node scripts/build-scenes-player.mjs desktop/Openfy.Windows/Assets/ScenesPlayer` con el Node privado. Los scripts de preparación, inicio y empaquetado ya generan el estudio. Verifica `vue-tsc -p scenes-player/tsconfig.json --noEmit`, el contrato en `tests/unit/scenes-host.test.ts` y `SceneStudioTests.cs`, y el [recorrido nativo de los 62 fondos](docs/platforms/windows/performance-and-builds.md#estudio-de-escenas). Mantén los mensajes acotados a la ventana y a la canción actual.

En iOS y Android, `scenes-player/` se empaqueta con `--mobile` y se conecta a los relojes y analizadores nativos. Antes de XcodeGen, ejecuta `node scripts/build-scenes-player.mjs ios/build/scenes-player --mobile`. El flujo de iOS ya lo hace. En Android lo genera `:app:buildScenesPlayer` antes de compilar. Conserva la carga local, la separación entre el editor y el reproductor y el contrato de mensajes de `native.mobile`. Comprueba `SceneStudioTests` en iOS y `SceneStudioTest`, `SceneStudioDeviceTest` y `ScenesIconsUiTest` en Android.

En las cuatro plataformas, Ajustes y el reproductor comparten las pestañas Escenas, Color y Estilo. Añade variantes fijas por `singleScene` en `SCENES_STUDIO_PRESETS`. Las capas son internas a la variante. Para una composición propia, registra su identificador en `STUDIO_ARTWORK`, su ficha en `scenes-palette.ts` y sus dos versiones en `app/lib/scenes-studio/`. Para las mallas instanciadas usa `models.ts` y añade primero los sólidos y después las luces aditivas. El formulario y el reproductor comparten la elección. Los ajustes antiguos de capas nunca se migran a una composición nueva. Los materiales de Aurora y Nebulosa están en `scenes-3d/sky.ts`, los de Prisma en `scenes-3d/crystal.ts` y los de Cáusticas en `scenes-3d/underwater.ts`. Conserva el reloj compartido para las partículas y las mallas instanciadas. Concierto corresponde al modo automático. Los nueve fondos y sus variantes admiten 3D opcional. `app/lib/scenes-3d/stage.ts` comparte el contexto y el reloj de `scenes-gl.ts`. Mantén el contrato en `tests/fixtures/scenes-studio-contract.json` y regenera las dos series de miniaturas con `node scripts/render-scenes.mjs`. Con el Node privado, `node scripts/bench-eclipse.mjs --all` compara los nueve fondos y las 22 variantes fijas. Sin `--all` repite la medición de Eclipse Cósmico. Comprueba en el informe qué GPU y resolución se usaron. El modo `--software` mide SwiftShader por separado.

# Diagnóstico de Openfy

Para investigar errores de peticiones, portadas, comunicación con Node o arranque, lee primero [docs/system/session-diagnostics.md](docs/system/session-diagnostics.md).

Los logs adicionales contienen la sesión actual y la anterior (`*.previous.jsonl`); cada arranque real sustituye la anterior. Durante una investigación, conserva una copia si necesitas esa evidencia. La guía explica su ubicación, eventos, campos y límites; no atribuyas una causa que los registros no demuestren.

# Compilación y aplicación de cambios

Antes de indicar cómo aplicar cambios, distingue la instalación de Windows del modo de desarrollo. Comprueba la ruta y los argumentos del proceso activo cuando sea necesario.

- `npm run build` compila la web y el backend del repositorio en `.output`; sirve para desarrollo, `npm start`, pruebas y el cliente iniciado con `scripts/start-desktop.ps1` (`--workspace`).
- Para aplicar cambios a la aplicación de Windows instalada, usa `scripts/package-desktop.ps1`. Con el canal local habitual, genera y verifica el instalador, actualiza y reabre la instalación existente, confirma el número de compilación del backend y limpia los empaquetados anteriores.
- La instalación usa su propio `backend/.output`. No indiques que reiniciar la app instalada después de `npm run build` incorpora los cambios del repositorio.
- Para paquetes de prueba utiliza un `-FeedRoot` aislado junto con `-NoInstall`. Conserva la separación entre las salidas de compilaciones concurrentes; no elimines las de otro proceso ni atribuyas su eliminación sin evidencia.

Consulta [docs/platforms/windows/performance-and-builds.md](docs/platforms/windows/performance-and-builds.md) para el flujo de empaquetado, limpieza y verificaciones.

# Ramas y pull requests

El repositorio de GitHub (`LuisRivera-end/openfy`, público) usa dos ramas permanentes, protegidas con rulesets del repositorio:

- `dev` es la rama por defecto y donde se integra todo el trabajo. Los pull requests siempre apuntan a `dev`. El administrador del repositorio puede hacer push directo; el resto entra solo por pull request. No se puede borrar ni forzar el push.
- `main` solo recibe las versiones aceptadas, mediante un pull request de `dev` hacia `main` que fusiona el propietario. Nadie hace push directo, tampoco el administrador, y no se puede borrar ni forzar el push. El check obligatorio `Solo dev hacia main` lo produce [.github/workflows/pr-base.yml](.github/workflows/pr-base.yml): un workflow `pull_request_target` que nunca descarga el código del PR y cierra, con un comentario, cualquier PR a `main` que no venga de la rama `dev` de este repositorio.

Trabaja localmente en `dev` (siguiendo `origin/dev`) y nunca hagas push a `main`. Para publicar una versión usa `gh pr create --base main --head dev`. No modifiques los rulesets, la rama por defecto ni ese workflow salvo que el usuario lo pida.

Si trabajas en una rama o worktree diferente, al terminar tus pruebas, capturas, implementaciones, etc. Implementa el commit en Dev, no termines tu trabajo solamente en una rama aislada, hay que realizar el merge correspondiente en `dev` local o push directamente al repositorio dependiendo lo que el administrado u orquestador te diga

# Pruebas obligatorias tras cada cambio

Al editar o modificar cualquier elemento (componente, estilo, store, servidor, script, dependencia de npm o código nativo), ejecuta las pruebas que lo cubren y confirma que todo funciona antes de entregar.

- Actualiza en el mismo cambio los tests que dependan de lo que modificaste: selectores, textos, etiquetas `aria-label`, flujos y contratos. Un test que falla por un cambio intencionado se corrige; no se omite ni se borra.
- Web y servidor: `npm run typecheck` y `npm test`. Si el cambio se ve en la interfaz o toca el service worker, ejecuta también `npm run build` y `npx playwright test` sobre las specs afectadas, con el Node privado de `.openfy-runtime.json`.
- Dependencias de npm: después de cambiar `package.json` o `package-lock.json`, compila y ejecuta la suite e2e completa de Chromium (`npx playwright test --project=chromium`).
- Nativo .NET: `dotnet test desktop/Openfy.Tests -c Release` con el SDK privado. En los contratos compartidos, cambia TypeScript, .NET, Android, iOS y el fixture juntos, y pasa las pruebas de cada plataforma.
- Android: las pruebas unitarias de Gradle del módulo afectado.
- iOS: ejecuta las pruebas de Xcode en el simulador de macOS mediante [GitHub Actions](.github/workflows/ios.yml), también cuando trabajes desde Windows. La falta de Xcode local no impide validar los cambios.
  - Si ya hay una ejecución para el mismo commit en `dev` o en un PR, comprueba su resultado. Para probar cambios locales antes de integrarlos, prepara una rama temporal `codex/...` con solo los cambios necesarios, súbela a `origin` y ejecuta `gh workflow run ios.yml --ref <rama> -f publish=false` sin indicar `tag`. El flujo manual ejecuta las pruebas y genera capturas sin crear ni publicar un IPA.
  - Confirma el commit con `gh run view <id> --json headSha`, espera con `gh run watch <id> --exit-status` e incluye el enlace y el resultado en la entrega. Si falla, revisa `gh run view <id> --log-failed`, corrige el problema y repite la verificación.
  - Solo realiza los tests de capturas si es que es necesario (Suite completa) y ojo solamente realiza los tests de capturas si es que tocas algo del diseño (Cambios individuales), Si solamente tocas un solo elemento que solo afecta a una vista no reproduzcas todo el test de capturas ya que lleva al rededor de hora y media realizarlo, solo reproduce los cambios que aplicaste para reducir el tiempo del test de capturas
- macOS: se compila y prueba con [GitHub Actions](.github/workflows/macos.yml). Un cambio en `ios/Openfy` afecta a las dos apps, así que ejecuta `ios.yml` y `macos.yml`.
  - Tras cambiar una vista o un recurso de `macos/Openfy`, lanza también su grupo: `gh workflow run macos.yml --ref <rama> -f estabilidad=true -f grupos=<grupo>`. Usa `capturas` si cambia el diseño, `ecosistema` si cambia [Openfy Link](docs/system/openfy-link.md) y `paquete` si cambia el empaquetado.
  - No hay Mac física. Lo que falta por comprobar está en la [validación](docs/platforms/macos/macos-validation.md) y no se da por probado.
- Si un test ya fallaba antes de tu cambio, demuéstralo ejecutándolo en una línea base limpia (un worktree de `HEAD`, no `git stash`) y dilo en la entrega. No atribuyas un fallo a otro sin esa comparación.
- La entrega incluye los comandos ejecutados y su resultado (pasan, fallan, omitidos). No declares que algo funciona sin haberlo ejecutado.

# iPhone real desde Windows

Para probar la app nativa en un iPhone o diagnosticar su conexión, consulta [la guía de Appium y WebDriverAgent](docs/platforms/ios/iphone-appium.md). En el PC configurado, el lanzador local `%LOCALAPPDATA%\Openfy\ios-automation\Probar-Openfy.ps1` abre Openfy y comprueba la accesibilidad por USB. Verifica la compilación instalada y distingue esta prueba de los recorridos de reproducción y de las pruebas de Xcode en GitHub Actions.

# Emuladores Android

Antes de usar o declarar inaccesible un emulador Android, sigue [docs/platforms/android/android-emulators.md](docs/platforms/android/android-emulators.md): rutas del SDK (`D:\SDK`), los tres AVD (API 29 y 37), cómo lanzarlos desacoplados, esperar a `sys.boot_completed`, capturas e interacción por adb y el diagnóstico paso a paso. No informes de que «el emulador no se conectó» sin la salida del paso que falló.

# Codificación de archivos

Los textos de interfaz, mensajes y `docs/` están en español; el código y sus comentarios, en inglés.

- **`.ps1`: UTF-8 con BOM y CRLF** (`.editorconfig` y `.gitattributes`). Windows PowerShell 5.1 lee un `.ps1` sin BOM como ANSI y rompe las cadenas con acentos (`válida` → `vÃ¡lida`). Al crear un `.ps1`, o al reescribirlo con una herramienta que pierda el BOM (`sed`, `cat >`, un editor de agente), vuelve a ponerlo y compruébalo: `head -c3 archivo.ps1 | xxd -p` debe dar `efbbbf`. Valida la sintaxis con `[System.Management.Automation.Language.Parser]::ParseFile`.
- El resto de archivos de texto va en UTF-8 sin BOM. Después de editar texto en español, busca mojibake (`grep -rn "Ã\|Â\|â€"`) y corrígelo antes de entregar.
- No cambies la codificación ni los finales de línea de archivos que no forman parte de tu tarea.

## Cruce de Mixup

El umbral visual de 1 s y las fases proporcionales se comprueban en `tests/fixtures/mix-scene-contract.json`. Regenera el contrato con `OPENFY_WRITE_MIX_SCENE_FIXTURE=1` al ejecutar `MixSceneContractTests` en .NET.
