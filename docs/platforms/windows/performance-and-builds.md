# Rendimiento y mantenimiento de compilaciones

> **Categoría:** Plataforma · Windows | **Plataformas:** Windows | **Tipo:** Rendimiento y empaquetado | **Estado:** Vigente para 1.0.0 pre-release con Escenas y Amigos nativo con navegación integrada y formularios de WinUI | **Código:** `desktop/`, `desktop/Openfy.Windows/Views/LyricGlow.cs`, `scripts/package-desktop.ps1`, `scripts/cleanup-builds.ps1`

`package-desktop.ps1` añade `channel` a `openfy-update.json` y a la copia local `latest.json`. Se mantienen el protocolo 1 y los esquemas 1 a 14. Para una comprobación aislada usa `-FeedRoot` con `-NoInstall`. El manifiesto usa `channel: stable` tanto en la etapa pre-release como en la final. Consulta los [canales de actualización](../../system/release-channels.md).

Validación del 15 de noviembre de 2026, zona America/Mexico_City.

## Interfaz y audio

La pantalla de Descargas construía todas las filas y cada notificación de progreso recorría la lista completa. Ahora usa un ListView con viewport acotado, actualizaciones por trabajo y conservación del desplazamiento. Los snapshots HTTP no sustituyen progresos más recientes recibidos por la pipe.

El procesamiento de mensajes de Node, la serialización HTTP y la transición completa de Media Foundation/WASAPI se ejecutan fuera de WinUI. El monitor de audio tampoco depende de su contexto. Las comprobaciones de archivos de los snapshots HTTP usan disco asíncrono en lotes de 16 y una consulta conjunta, en lugar de consultas por canción con stat síncrono.

La cola elimina su primera entrada una vez al avanzar; no mueve todas las restantes. La colección inicial de canciones publica una sola notificación en bloque. Los snapshots equivalentes conservan sus filas aunque la deserialización produzca arrays distintos.

Inicio y Favoritas conservan una vista cada uno y la reutilizan al volver mientras los datos coincidan. Los cambios de biblioteca, estadísticas y filtros invalidan Favoritas; el contenido de Inicio tiene su propia firma. Las filas de biblioteca se describen una vez por snapshot, la búsqueda vacía no normaliza cada título, y navegar entre filtros existentes no vuelve a guardar toda la cola. Los estilos se aplican al contenido que cambia.

Las mediciones de navegación usan 500 favoritas y una cola de 500, doce sugerencias sintéticas sin portadas y cuatro ciclos Inicio → Favoritas → Inicio. En la instalación final los cambios posteriores a la primera apertura rondaron 6–7 ms de trabajo síncrono, incluido UpdateLayout. La primera apertura todavía incluye construir los controles y fue de unos 71 ms en esa ejecución. No son mediciones de latencia de red, decodificación de portadas ni una garantía de cada frame en el equipo del usuario.

## Estudio de Escenas

El [estudio compartido](../../general/big-picture.md#integración-con-windows) se genera con Vite desde `scenes-player/` y los componentes de `app/`. Usa el Node de `.openfy-runtime.json`. En una copia sin `.nuxt/tsconfig.app.json`, el script ejecuta `nuxt prepare` antes de generar los recursos. En preparación y empaquetado se genera `desktop/Openfy.Windows/Assets/ScenesPlayer/` antes de evaluar el proyecto .NET. `start-desktop.ps1` actualiza directamente los archivos junto al ejecutable de desarrollo. El instalador lleva su propia copia. La publicación comprueba la entrada HTML y el empaquetado exige además una miniatura 3D. El perfil de WebView2 queda en `<estado>/scenes-webview`.

El paquete de [Amigos](../../system/social.md) se genera también antes de evaluar el proyecto de escritorio. Los scripts de preparación, inicio y empaquetado ejecutan `scripts/build-social.mjs` con el Node privado. Para sustituir el servicio oficial, el operador define `OPENFY_SOCIAL_ORIGIN` antes de compilar. La aplicación resuelve el origen sin ofrecer un campo de servidor. Para `--social-check --social-test-port 4188`, compilar sin origen fijado y usar el servicio ficticio de bucle local con datos y estado de prueba separados. Al comprobar manualmente una instalación, verificar `index.html`, `pipe.mjs` y `session.mjs` en `Assets/Social/`. Si existe `<estado>/social-webview` de una versión anterior, la primera apertura traslada sus registros. Crear esa carpeta vacía en el estado de prueba permite comprobar ese paso. La sesión y la caché protegidas se guardan en `<estado>/social-native`.

Tras generar los recursos, `node scripts/test-windows-social.mjs` comprueba dos cuentas ficticias, navegación, seguimiento, privacidad, una única conexión y diez reaperturas sin nuevas solicitudes HTTP. Usa un servidor efímero local. El recorrido con cuenta ficticia comprueba también el panel encima del perfil, la cola, volver y avanzar en la búsqueda, el atajo de sonido fuera de un campo y la conservación del borrador del editor. Con `--social-capture` guarda `friends-over-profile.png` y `friends-search.png`. Comprueba los pinceles del fondo, la pestaña activa, los controles y el campo de búsqueda. Repite con `--social-banner` para verificar el contraste de la variante clara. Para recorrer los estilos, prepara un directorio de estado nuevo por ejecución y escribe en su `settings.json` el campo `theme` con `classic`, `glass`, `clay` o `minimal`. El recorrido comprueba el material del panel y el estilo comunicado a Conectar cerca. En Clay verifica el fondo del buscador y de los botones Volver, Importar música, Amigos y Ajustes al entrar al perfil, al abrir Amigos encima y al regresar a Inicio. Comprueba también que la barra deje ver el banner entre los controles, que aparezca un fondo con el nombre tras desplazar el perfil y que se retire al volver arriba. Compara `profile.png` con `profile-compact.png`. Repite con `themeMode` en `light` y en `dark` y el mismo GIF claro. El color base de Clay debe coincidir con el perfil y el buscador debe usar tinta negra en ambos modos. En el recorrido de Windows se puede añadir `--social-banner` con una instancia de prueba nueva para probar un GIF como moderador ficticio. Con `--social-capture --social-layout` en una instancia nueva, se suben dos imágenes de Escenas al servidor de prueba y se comprueba la distribución de la tarjeta y el perfil en ventanas de 1917, 1280 y 780 píxeles de ancho a escala 100 %. Las capturas incluyen una canción y una última escucha simuladas solo en la presentación. La variante con `--social-banner` conserva el GIF claro en lugar de la imagen estática. Para comprobar una sesión ficticia conservada de una ejecución anterior, usar `--social-resume` junto con el mismo puerto y los mismos directorios de prueba. El resultado indica si hubo importación. Repetir el arranque para verificar que solo se importa una vez.

Con `--social-measure` la prueba escribe `closed.flag` al cerrar Amigos con sesión y espera diez segundos. Durante ese intervalo medir el conjunto de trabajo privado del ejecutable y sus descendientes por PID. No incluir otras instancias ni el servidor de cuentas ficticias. Otros usos activos de WebView2, como Escenas y Recap, tienen procesos independientes.

En la prueba local del 1 de enero de 2027, con Windows x64 Release en modo de desarrollo, una cuenta ficticia y Amigos cerrado tras el registro, el grupo pasó de ocho procesos a dos (Openfy y Node). A partir del cuarto segundo tras la señal se tomaron tres muestras por versión. La mediana del conjunto de trabajo privado pasó de 262,94 a 144,19 MiB. Es una medición de ese recorrido sin otras vistas web activas. El consumo al editar o compartir depende del formulario y de sus datos.

Para repetir la comparación desde la raíz en Windows con Chrome instalado, compila la web de producción y usa una carpeta de trabajo nueva, sin datos personales. El recorrido de ventanas necesita un escritorio interactivo, una salida de audio, WebGL2 y un puerto libre. La reproducción se silencia durante la prueba.

```powershell
$node = (Get-Content .openfy-runtime.json -Raw | ConvertFrom-Json).nodePath
$env:Path = "$(Split-Path $node);$env:Path"
$sdk = "$env:LOCALAPPDATA\Openfy\development\dotnet\dotnet.exe"
$dest = Join-Path (Get-Location) ("output\scenes-" + [guid]::NewGuid().ToString("N"))
& $node "$env:LOCALAPPDATA\Openfy\runtime\node_modules\npm\bin\npm-cli.js" run build
& $node scripts/build-scenes-player.mjs desktop/Openfy.Windows/Assets/ScenesPlayer
& $node scripts/build-social.mjs desktop/Openfy.Windows/Assets/Social
& $node node_modules/vue-tsc/bin/vue-tsc.js -p scenes-player/tsconfig.json --noEmit
& $sdk build desktop/Openfy.Windows/Openfy.Windows.csproj -c Release
& $sdk test desktop/Openfy.Tests -c Release
& $node scripts/create-big-picture-fixtures.mjs "$dest\songs"
$exe = "desktop\Openfy.Windows\bin\Release\net10.0-windows10.0.26100.0\win-x64\Openfy.exe"
$flags = @("--workspace", "`"$(Get-Location)`"", "--state-dir", "`"$dest\state`"", "--data-dir", "`"$dest\data`"",
  "--port", "43271", "--visual-players", "`"$dest`"", "--visual-fixtures", "`"$dest\songs`"", "--scenes-check", "--scenes-full-frames")
Start-Process -FilePath $exe -ArgumentList $flags -WindowStyle Hidden -Wait
& $node scripts/check-windows-scenes.mjs $dest
```

Consulta `visual-players.json` y comprueba que `passed` sea verdadero. El recorrido abre Ajustes y Big Picture, verifica selección en ambos sentidos, letra, búsqueda, pausa, persistencia, vuelta a Clásico y recuperación Direct3D. Sin `--scenes-full-frames` guarda muestras de 320 × 180 para la comprobación rápida. Con esa opción guarda los lienzos completos de los nueve fondos y las 22 variantes en 2D y 3D. Concierto se prueba mediante el cambio de sección automático.

`check-windows-scenes.mjs` admite como segundo argumento la ruta de otra compilación de `server/index.mjs`. Abre la web con el estado de prueba de Windows, recorre el mismo menú y escribe los PNG de referencia y `comparison/results.json`. Si difieren los tamaños o cualquier canal RGB devuelve error. El 26 de diciembre de 2026, los 62 pares a 1920 × 1080 y 9,5 s coincidieron en una RTX 4060 Ti con ANGLE y D3D11. Esta medición compara el fondo pausado con el sombreado de lectura. Excluye la interfaz superpuesta, la velocidad de reproducción y el rendimiento en otros equipos.

## Espacio y empaquetado

La inspección inicial encontró 50,33 GiB en el proyecto, de los que 49,12 GiB pertenecían a `output`. Predominaban copias de compilaciones completas, instaladores y entornos de actualización. Tras retirar empaquetados y pruebas antiguas, la medición fue de 5,38 GiB para el proyecto y 4,06 GiB para `output`; E: quedó con aproximadamente 46,7 GiB libres. Los informes pequeños y otras evidencias de pruebas se conservaron.

`package-desktop.ps1` comprueba el arranque del paquete antes de generar y publicar su manifiesto. En el canal local habitual actualiza la instalación existente y espera a que `/api/status` anuncie el nuevo número de compilación. Solo después retira los empaquetados anteriores. El instalador mantiene la recuperación transaccional y los respaldos de SQLite/estado; las copias de música no se mueven ni se incluyen en el paquete.

Los temporales de cada ejecución se retiran también al fallar. Las compilaciones activas mantienen un archivo abierto y la limpieza comprueba procesos y rutas antes de eliminar. No sigue enlaces o junctions. En una publicación fallida se conservan los instaladores anteriores.

## Verificación reproducible

```powershell
.\scripts\test-build-maintenance.ps1
.\scripts\test-build-update.ps1 -OlderInstaller <anterior> -NewerInstaller <nuevo> -BuildNumber <build>
.\scripts\check-desktop-performance.ps1
.\scripts\check-desktop-performance.ps1 -Navigation
.\scripts\check-desktop-performance.ps1 -Sections
.\scripts\check-desktop-performance.ps1 -Executable <Openfy.exe-publicado> -Packaged -Navigation
.\scripts\cleanup-builds.ps1
```

Las pruebas nativas usan datos y estado separados. La prueba de navegación comprueba reutilización de ambas vistas, virtualización, ausencia de cambios de filas innecesarios y actualización después de añadir una canción; también verifica búsqueda y filtros. La prueba de instalación conserva una favorita y un JSON de estado, comprueba el backend nuevo y exige que el proceso y los binarios anteriores se hayan retirado.

Las pruebas automatizadas de backend/web, contratos y audio, las seis pruebas de descargas en Chromium/WebKit y las comprobaciones de ventana real pasaron durante esta investigación. `output/performance-check` conserva los resultados; `output/desktop/reports` guarda manifiestos, arranque y limpieza. Los logs conservados de la sesión original no demuestran por sí solos los tirones reportados; la evidencia de estas correcciones es el código y las reproducciones controladas.

Resultado final: Openfy 0.3.0+1794735518 instalado y confirmado por su backend. Pasaron 172 pruebas Vitest, 51 de contratos/lógica .NET, 11 de audio/host y seis de descargas en navegador. La aplicación instalada pasó ambas comprobaciones nativas de rendimiento, incluida la búsqueda. El respaldo previo y la biblioteca posterior conservan los mismos identificadores, favoritos, asociaciones de audio, hashes/tamaños de assets y playlists: 558 guardadas, 500 favoritas y 500 copias locales. E: terminó con 46,8 GiB libres; no quedaron directorios de compilación nativa o web del empaquetado.

## Revisión ampliada de navegación (0.4.2)

Se revisaron Biblioteca ↔ Favoritas, Inicio, playlists, Descargas, Ajustes, álbumes, artistas, búsqueda y Más reproducidas. La reproducción sintética contiene 558 canciones guardadas, 500 favoritas, 279 álbumes, 300 artistas y una playlist de 558 canciones. Los logs de la sesión anterior se conservaron antes de reiniciar; las causas descritas aquí se comprobaron en el código y en esta reproducción.

Biblioteca y Favoritas compartían una tabla: cada cambio publicaba 58 altas/bajas y volvía a preparar contenedores, aunque las cabeceras estuvieran en caché. Ahora cada colección conserva su propia tabla y fuente de filas; las inactivas permanecen contraídas. Ambas cachés tienen un límite de seis colecciones. Las tres pestañas de Biblioteca conservan sus cabeceras y tarjetas mientras coincidan biblioteca, estadísticas y filtros. Los cambios reales invalidan el contenido correspondiente.

Una apertura que necesita preparar contenido presenta un skeleton antes de continuar. La descripción inicial de las canciones se calcula fuera del hilo de WinUI y los controles secundarios de cada fila se preparan por fases. Los skeletons usan composición para el pulso y respetan tanto los efectos de Openfy como el movimiento reducido de Windows. No hay espera mínima añadida. Una vista válida en caché se muestra directamente.

Los álbumes/artistas de Biblioteca, los resultados de búsqueda y los lanzamientos de un artista usan una cuadrícula virtualizada cuando superan doce tarjetas. Solo se crean controles para la región visible y su margen de realización. La búsqueda presenta canciones primero y mantiene placeholders independientes para las secciones pendientes. Los selectores del ranking reciben datos en lugar de cientos de controles de opciones construidos de antemano.

Las páginas remotas muestran su carga al abrirse, cancelan peticiones al abandonarlas y rechazan respuestas de una navegación anterior. El ranking también comprueba la generación de cada cambio de filtro. Álbumes y artistas tienen una caché de datos de tres minutos, limitada a doce entradas por tipo. Los fallos de apertura ofrecen Reintentar y se limpian al navegar a otra sección.

La referencia anterior está en `output/performance-check/b5215ab72cee4cba94d7ef92aefd09e6/state/sections-performance.json`. El trabajo síncrono inicial, incluido layout, fue de 192 ms en Biblioteca; las pestañas de álbumes y artistas tardaron 535 y 795 ms. En una ejecución posterior (`output/performance-check/47a78bcaeef04532907caba0944ee987/state/sections-performance.json`), Biblioteca ↔ Favoritas en caliente consumió 4,7–5,9 ms sumando solicitud y layout, con cero cambios de filas. Las pestañas crearon 20 tarjetas en vez de 279/300; quedaron listas en 51/78 ms incluyendo la espera asíncrona del primer frame. La primera materialización de Biblioteca todavía midió 58 ms de layout en esa ejecución, después de presentar el skeleton: estas mediciones no acreditan un máximo de 16 ms por frame.

`-Sections` comprueba reutilización de cabeceras/tablas, conservación de pestañas, desplazamiento hasta el último álbum/artista, límite y expulsión de caché, skeletons con red lenta, búsqueda parcial, errores recuperables y rechazo de respuestas atrasadas de álbum/ranking. Guarda JSON y capturas de las vistas de carga, tarjetas, búsqueda y ranking en su directorio de estado aislado. `-Navigation` conserva la regresión Inicio ↔ Favoritas, actualización de biblioteca y filtros. Los tiempos son de datos sintéticos sin portadas ni descargas reales; no sustituyen una revisión de fluidez durante reproducción y red reales.

La actualización quedó instalada como **0.4.2+1794807716**, confirmada por `/api/status`. La aplicación instalada pasó las tres comprobaciones: secciones (`output/performance-check/835c05f7743a475bb5602f1854e402ad/state/sections-performance.json`), navegación (`output/performance-check/fbe3152dab4c46f3871c63929d93b145/state/navigation-performance.json`) y descargas (`output/performance-check/5e75169ef34a49a6b147cd2d1228a73f/state/downloads-performance.json`). Biblioteca ↔ Favoritas en caliente midió 4,2–5,1 ms sumando solicitud y layout; la primera Biblioteca aún requirió 45 ms de layout tras mostrar su skeleton. Pasaron además 97 pruebas de contratos/lógica .NET, 17 de audio/host/Discord y tres de notas de versión. Se inspeccionaron las capturas reales de skeletons, álbumes, búsqueda parcial y ranking.

`output/performance-check/sections-install-20261115` conserva los logs previos, el empaquetado, el estado del backend y la comparación de biblioteca anterior/posterior. Coinciden todos los datos de canciones, favoritos, audio local y playlists devueltos por la API: 558 guardadas, 500 favoritas, 558 copias locales y una playlist. El instalador anterior se retiró del proyecto y del feed, y los temporales propios del empaquetado se eliminaron al terminar.


## Salida de la ficha de artista en Windows (0.6.0, 2026-11-21)

Tras visitar una ficha de artista con la transparencia activada, Inicio, Biblioteca, Descargas, Más reproducidas o un álbum podían quedarse cargando, y la X del buscador también bloqueaba la aplicación. La pila capturada en una reproducción fue `COMException (0x800F0902)` en `IMap.Insert` ← `ApplySearchBoxStyle` ← `UpdateTopBar` ← `SyncArtistSurface` ← `BuildLoadingCatalog` ← `BeginContentNavigation`. Al cambiar de página se reescribían entradas del `ResourceDictionary` del buscador mientras estaba bajo el puntero o enfocado. Esa llamada ocurre antes del `try/finally` de la navegación, así que `ContentLoading` no volvía a `false`. Los volcados de la aplicación instalada registraron después el mismo HRESULT como excepción *stowed* (`0xC000027B`).

Ahora `Views/StateBrushes.cs` registra cada clave de estado una sola vez, con un pincel propio, y después solo cambia su `Color`. Un pincel puede seguir a otro cuyo color se anima, como el tinte del marco o la paleta del artista. Se aplica al buscador y a los botones de la barra superior, a la barra lateral, a las cabeceras y filas de canciones y al fondo deshabilitado del botón de reproducción. Los contenedores reciben sus pinceles al crearse (`ChoosingItemContainer`) y los botones de fila los declaran en la plantilla. El registro se guarda en una propiedad adjunta del elemento: un `ConditionalWeakTable` indexado por el *wrapper* .NET perdía la entrada cuando CsWinRT entregaba otro *wrapper* para el mismo contenedor reciclado.

`--sections-check` incluye `CheckArtistExitAsync`. Activa la transparencia y sale de la ficha de un artista de prueba con un álbum hacia Inicio con y sin caché, Biblioteca, Descargas, Más reproducidas y el álbum. Comprueba la solicitud del álbum en el servidor de prueba y limpia la búsqueda con el evento de la X. Mantiene el buscador alternando entre `PointerOver` y `Focused` y los botones superiores y laterales en `PointerOver`. Con el código anterior fallaba en la primera salida a Inicio. Pasó tres veces seguidas en el espacio de trabajo y contra el ejecutable instalado, junto con `-Navigation` y `-Downloads`.

Una instalación aislada (`OPENFY_INSTALL_TEST_ROOT` con el marcador `.openfy-qa` y un `NITRO_PORT` libre, porque el 3000 puede estar ocupado) con el build 0.6.0+1795235639 repitió los recorridos reales con «Rauw»: cabecera animada, salida a Inicio y limpieza con la X, álbum abierto desde la ficha con reproducción, Descargas y Más reproducidas. Los registros de sesión no contienen `0x800F0902` ni `COMException` y Windows no registró errores de la aplicación. La actualización quedó instalada como **0.6.0+1795241588**, confirmada por `/api/status`. Los registros de la sesión anterior se conservaron en `output/artist-exit-before-update`.

La web no se ve afectada: `tests/e2e/artist-exit.spec.ts` recorre los mismos casos y pasa en `chromium` y `mobile-webkit`. En Android, `ArtistExitQaTest` pasó en el emulador (API 37) sin cierres ni ANR. Con fallos inducidos aparecieron dos problemas propios de Android: el álbum se queda con esqueletos si vence el timeout de 60 s del proveedor, y al volver a una ficha cuya paginación se canceló, «Ver más canciones» sigue deshabilitado. La evidencia está en `output/android-artist-exit`.

## Fuga de memoria por resplandor de letras en Windows (0.7.2, 2026-11-25)

Tras incorporar la sincronización por palabra en Big Picture y el resplandor (*glow*) en dos niveles detrás de cada verso y palabra (`0.7.2+1795646160`), el uso prolongado en reproducción provocó un crecimiento continuo de memoria RAM privada (desde ~280 MB al abrir hasta superar `3,4–3,8 GB` durante la escucha y alcanzar `13,974.1 MB` tras ~3m51s en una sesión con dos canciones) seguido de cierres abruptos de la aplicación.

- **Evidencia en logs y volcados del fallo original:**
  - Los logs de sesión (`native.jsonl` y `backend.jsonl`) registraron solo dos inicios de reproducción con `api/lyrics/resolve`, sin errores no controlados de JS, C# ni HTTP; `node.exe` permaneció estable en `138,7 MB`.
  - Los minivolcados `%LOCALAPPDATA%\CrashDumps\Openfy.exe.20772.dmp` (`16:56:31`) y `Openfy.exe.14588.dmp` (`17:00:53`) registraron la excepción *stowed* **`0xc000027b`** en **`Microsoft.UI.Xaml.dll+0x3d1699`** por agotamiento de memoria confirmada (`commit`).
- **Aislamiento de la causa raíz (`--benchmark-mode animated` a `239,76 Hz`):**
  - Pista palabra por palabra con la versión inicial de `Views/LyricGlow.cs` (`DropShadow` alimentado por `TextBlock.GetAlphaMask()`): la memoria privada creció de `254,2 MB` (`t=0s`) a **`2,166.2 MB` en `14 s`** (**`+137 MB/s`**), con `Handles` estables (`2105 -> 2110`).
  - Pista solo por línea (`LyricSlot` con `SolidColorBrush` estático + `GetAlphaMask()`): `166,3 → 170,1 MB` en `9 s` (plana).
  - Misma pista palabra por palabra omitiendo `LyricGlow` (conservando la animación de `LinearGradientBrush` a 240 FPS en `LyricWords.cs`): `160,7 → 167,3 MB` en `9 s` (plana).
  - **Conclusión técnica:** en WinUI 3, adjuntar `TextBlock.GetAlphaMask()` a un `TextBlock` cuyo `Foreground` es un `LinearGradientBrush` que muta sus `GradientStop.Offset` en cada fotograma (`CompositionTarget.Rendering`) provoca que `Microsoft.UI.Xaml.dll` regenere y retenga una superficie interna de máscara alfa en cada actualización (~570 KiB/frame a 240 Hz).
- **Por qué se eligió `CanvasComposition` sobre `CanvasImageSource`:**
  - Una primera alternativa usando `CanvasImageSource` (`SurfaceImageSource` de Win2D) dentro de controles `Image` eliminó el leak de gradiente, pero provocó un cierre por corrupción de heap **`0xc0000374`** (`STATUS_HEAP_CORRUPTION` / doble liberación en `Microsoft_Graphics_Canvas!CanvasImageSource::scalar deleting destructor`) al desconectar el `Image` durante `Microsoft_UI_Xaml!DirectUI::UIAffinityReleaseQueue::DoCleanup` (volcado `Openfy.exe.25616.dmp`).
  - La solución definitiva en `desktop/Openfy.Windows/Views/LyricGlow.cs` pre-hornea las dos capas (`soft` y `peak`) de forma perezosa con Win2D **`CanvasComposition`**: crea un único `CompositionGraphicsDevice` por `Compositor` (`ConditionalWeakTable`), rasteriza el texto una sola vez en `CanvasCommandList` con la tipografía, tracking (`CharacterSpacing`), interlineado y rutas `ms-appx:///UserFonts/` del `TextBlock`, aplica `GaussianBlurEffect` (`BorderMode = Soft`) hacia `CompositionDrawingSurface` con margen exterior completo (`3 * sigma`) y los presenta mediante `SpriteVisual` detrás del texto ClearType. Al animar `Opacity` (140 ms en DWM) no existe vínculo con `LinearGradientBrush` ni objetos XAML `SurfaceImageSource`. Las superficies se liberan explícitamente al completar la salida a `None` (`CompositionScopedBatch.Completed`), en `Unloaded` y en `Dispose()`.
- **Verificación posterior al cambio final y empaquetado (`0.7.2+1795648951`):**
  - `Openfy.Tests` (`-c Release`): **195/195** superadas (`0` errores, `0` omitidas); `Openfy.Windows` (`-c Release`): compilación con `0` advertencias y `0` errores.
  - Benchmark de estabilidad (`--benchmark-mode animated`, 20 s continuos a `239,76 Hz` con letra por palabra y vistas abiertas): `t=0s 155,5 MB` → `t=4s 196,3 MB` → `t=12s 190,6 MB` → `t=20s 196,8 MB` (`Handles` estables en `2180 -> 2193`, cero errores en `native.jsonl`).
  - `--big-picture-check --big-picture-followup`: `"passed":true` (`layout: "split"`), comprobando visualmente en capturas reales (`windows-full.png`, `windows-next-playing.png`, `lyrics-reset-skip.png`) el halo centrado sobre cada palabra activa sin recortes.
  - Instalación local actualizada mediante `scripts/package-desktop.ps1` a **`0.7.2+1795648951`** (tras retirar `.openfy-library.lock` huérfano del cierre abrupto previo para desbloquear `Openfy.Setup.CheckClosed`), validada por `output/desktop/reports/release-1795648951.json`, `startup-1795648951.json` y `cleanup-1795648951.json`.

## Consumo en primer y segundo plano (1.0.0, 2027-01-01)

El objetivo era reducir un 60 % el consumo visible y oculto. Se cumple en la memoria residente con las ventanas ocultas. No se cumple con ventanas visibles ni en la memoria comprometida.

Medición en Windows x64 Release, monitor a 239,76 Hz, 500 canciones sintéticas con portada y 12 s por fase. «Antes» es el mismo árbol sin estos cambios, salvo la corrección del mini que permite abrirlo. La memoria es la privada residente de Openfy y Node juntos. La CPU es la de Openfy en millones de ciclos por segundo.

| Escenario | Memoria visible (MiB) | Memoria oculta (MiB) | CPU visible | CPU oculta |
| --- | --- | --- | --- | --- |
| Reposo | 117,8 → 116,7 | 120,3 → 5,2 | 11,4 → 8,7 | sin medir antes |
| Sesión con Big Picture cerrado y cinco secciones | 196,3 → 182,2 | 197,1 → 33,6 | 108,3 → 74,5 | 64,1 → 63,9 |
| Reproducción | 144,7 → 140,8 | 143,6 → 29,3 | 111,2 → 88,5 | 56,5 → 56,8 |
| Big Picture, mini y widget a la vez | 168,0 → 158,0 | 163,7 → 26,7 | 1754,4 → 1109,3 | 52,3 → 57,1 |

Son ejecuciones únicas de cada versión. Otra pasada de los cambios dio 945 en el último escenario y 77 en reproducción, así que las cifras de CPU visible son aproximadas.

- **Memoria oculta:** la baja procede de `K32EmptyWorkingSet`. La memoria comprometida se mantiene casi igual (sesión: 216,8 → 190,1 MiB en Openfy). Con `--benchmark-mode tray` la ventana vuelve a dibujar en 10 a 20 ms, frente a 6,5 a 12 ms antes.
- **Gráficos:** el dispositivo Direct3D se crea sin el hilo interno del controlador y se libera al cerrar el último reproductor.
- **Barras de progreso:** `RenderPolicy.SeekMoves` omite los movimientos menores de medio píxel y el texto del tiempo solo se notifica cuando cambia.
- **.NET:** recolector no concurrente, `System.GC.ConserveMemory=7` y sin PGO dinámico.
- **Mini y widget:** un `MinHeight = NaN` impedía abrirlos desde el 8 de diciembre de 2026. Corregido en `Views/PlayerWindow.cs`.

El gasto restante de Big Picture está en el fondo y el barrido de la letra por palabra, que se dibujan a la frecuencia del monitor. Son los puntos W1 y W8 de la [auditoría de noviembre](../../general/auditoria-memoria-rendimiento-2026-11-19.md), que el propietario pidió conservar.

Para repetir la medición, usa un ejecutable publicado y una biblioteca de prueba, nunca la personal:

```powershell
.\scripts\measure-desktop-footprint.ps1 -Executable <Openfy.exe> -Seed <biblioteca-de-prueba> -Report output\footprint.json -Scenarios idle,session
```

Los escenarios son `idle`, `playback`, `session`, `fullscreen`, `mini`, `widget` y `animated`. Los de una misma orden se miden a la vez, así que compara siempre los mismos grupos.

Comprobaciones: 755 pruebas de `Openfy.Tests`, 86 de `Openfy.Audio.Tests`, 1854 de Vitest, navegación, secciones, descargas, `--big-picture-check` y `--visual-players` con el ejecutable publicado. Instalado como **1.0.0+1798845339** y confirmado por `/api/status`. No se midió la autonomía de un portátil.
