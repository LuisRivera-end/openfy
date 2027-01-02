# Openfy nativo para Android

> **Categoría:** Plataforma · Android | **Plataformas:** Android | **Tipo:** Arquitectura, compilación y distribución | **Estado:** Amigos nativo con formularios web temporales y sincronización local · Vigente para 1.0.0 pre-release (servidor de eventos activo en el piloto) con Escenas, fragmentos de perfil y playlists por versión | **Código:** `android/`, `scripts/package-android.ps1`

Gradle lee `versionName`, `BuildConfig.OPENFY_STAGE` y `BuildConfig.OPENFY_CHANNEL` de `package.json`. El APK usa como `versionCode` el número de compilación de la etiqueta (`-PopenfyBuild`), con mínimo 1798313556 y máximo 2100000000. El empaquetador usa segundos Unix por defecto y añade el canal a ambos manifiestos. Elige un número superior al último distribuido, también para la final. Consulta los [canales de actualización](../../system/release-channels.md).

Abrir `android/` en Android Studio. Producción usa `app.openfy.android` y debug `app.openfy.android.debug`, con datos separados. Se admiten Android 10 (API 29), ARM64 y x86_64; compilación/destino API 37.

## Amigos

Amigos es nativo. `social/SocialState.kt` mantiene una sola sesión mientras viva `OpenfyViewModel` y no depende de que el panel esté abierto. El código compartido de `social/windows/session.ts` se ejecuta con `social/android/session.ts` en un QuickJS propio (`provider/SocialRuntime.kt`), con las API web que necesita puestas por Kotlin: red, WebSocket, cifrado y un único temporizador. Solo admite HTTPS, no sigue redirecciones y limita cada respuesta a 16 MiB. En segundo plano los intervalos se espacian a 30 s. Sin cuenta, cerrar el panel también cierra el motor.

Compose dibuja el panel, la búsqueda, las relaciones y los perfiles (`FriendsPanel.kt`, `FriendsPeople.kt` y `FriendProfile.kt`). El panel se alinea al borde derecho con un máximo de 408 dp y conserva debajo la página de origen. El perfil extiende su paleta a los márgenes seguros. Los fotogramas del banner se guardan comprimidos y se decodifican de uno en uno fuera del hilo de interfaz. Los efectos generados siguen la cadencia común de 30 fotogramas por segundo y se detienen al salir de la pantalla.

El acceso, la edición del perfil y la privacidad [se dibujan con Compose](../../system/social.md#formularios-nativos) en `FriendsForms.kt` y `FriendsFormMedia.kt`. Los demás formularios (cuenta, biblioteca privada, playlists, denuncias recibidas y Conectar cerca) abren una página local temporal en `FriendsPage.kt`. No tiene sesión ni red propia, salvo las portadas del catálogo validadas en `SocialWire.cover`. Al salir del formulario se destruye y Android puede cerrar el proceso del navegador. Si se abre el panel sobre un formulario, la página se conserva para no perder el borrador.

El botón Atrás cierra primero el cuadro abierto en un formulario, después el panel lateral o la pantalla interior y, en la raíz, Amigos.

`FriendsStore.kt` guarda cada registro cifrado con AES-GCM y ligado a su nombre en `noBackupFilesDir/friends`. La clave de datos queda envuelta por otra de Android Keystore. Si esa clave desaparece, el almacén se vacía y hay que volver a entrar. La primera apertura tras actualizar usa una página temporal para recuperar la sesión, la asignación de biblioteca, el desbloqueo y las invitaciones que guardaba el panel anterior. Si falla, se conserva el almacén anterior y se ofrece **Reintentar**.

El selector de canción consulta el catálogo y permite elegir el inicio. Al pulsar reproducir, `ProfileClip` utiliza un ExoPlayer independiente con recorte de hasta 30 s, pausa la reproducción principal y conserva su cola. El contador usa la posición del recorte. Si se ajusta el bloque durante la escucha, se pausa y se reanuda con el nuevo intervalo al soltar.

Android convierte la posición del reproductor de milisegundos a segundos y comunica también los saltos manuales. Al volver se recuperan los cambios pendientes. Consulta [Eventos y presencia](../../system/social.md#eventos-y-presencia).

`SocialWire.kt` valida las referencias de catálogo y reproducción, y `SocialBluetooth.kt` intercambia identificadores temporales al abrir Conectar cerca. La cámara y Bluetooth se solicitan al usar esas funciones. La aplicación admite invitaciones manuales y enlaces a perfiles y listas. Ni el QR social ni los enlaces de Amigos pueden iniciar el emparejamiento LAN.

Gradle ejecuta `:app:buildSocial` antes de compilar y empaqueta la sesión y los formularios. `OPENFY_SOCIAL_ORIGIN` permite al distribuidor fijar el servicio HTTPS sin exponer su configuración en Amigos. `node scripts/test-android-social.mjs` prueba la sesión completa en la JVM, sin emulador, contra un servicio local en memoria. `SocialTest` y `FriendsNativeTest` comprueban el contrato, el almacén y la navegación. `SocialDeviceTest` recorre la interfaz en el emulador: con `socialPort` en depuración y `adb reverse` registra una cuenta ficticia, edita, busca, activa la sesión privada, recupera la sesión y la cierra, y comprueba que el navegador solo existe durante los formularios. Las pruebas con emuladores no validan la radio BLE.

## Compilar y verificar

Requiere Android SDK Platform 37, Build Tools 36, JDK 25 (JBR de Android Studio funciona), Node compatible con el repositorio y `npm ci`. Gradle Wrapper fija 9.4.1 y el catálogo fija las bibliotecas Android.

```powershell
$env:JAVA_HOME='D:\Android\jbr'
$env:ANDROID_HOME='D:\SDK'
.\android\gradlew.bat -p android :app:assembleDebug
.\android\gradlew.bat -p android :provider-smoke:run
.\scripts\test-android.ps1 -Serial emulator-5554 -RealProvider
.\scripts\package-android.ps1
```

La interfaz, importación, datos, servicios y audio son Kotlin (Jetpack Compose nativo). YouTube.js y los adaptadores existentes se empaquetan dentro del APK y se ejecutan en QuickJS-KT; no se necesita Node ni el PC en el teléfono, y la experiencia de historias de «Tu resumen» usa un `WebView` acelerado por hardware con el bundle local `assets/recap-player/` (generado por `:app:buildRecapPlayer`, servido en `https://recap.openfy.local/` por `recap/RecapWebAssetHandler.kt`, sin acceso a red externa directa; ver [Tu resumen](../../system/recap.md)). Kotlin proporciona HTTP y las APIs necesarias. Los bytes de audio no atraviesan JavaScript.

El [estudio de Escenas](../../general/big-picture.md#integración-con-ios-y-android) usa un WebView independiente. `:app:buildScenesPlayer` empaqueta `assets/scenes-player/` antes de compilar. Requiere Node y las dependencias de npm en el equipo de desarrollo. `ui/SceneStudio.kt` sirve recursos locales desde `https://scenes.openfy.invalid` y conecta el editor y el escenario mediante un canal de mensajes. Las preferencias se conservan en `SharedPreferences`. `playback/SceneSpectrum.kt` recibe las muestras de Media3 y entrega tres valores al reloj del reproductor. Con un WebView sin WebGL2 se mantiene la imagen de la variante.

Ejecuta `android/gradlew.bat -p android :app:testDebugUnitTest :app:assembleDebug :app:assembleDebugAndroidTest`. Con los dos APK de depuración instalados en el emulador, ejecuta `adb -s <serie> shell am instrument -w -e class app.openfy.android.SceneStudioDeviceTest,app.openfy.android.ScenesIconsUiTest app.openfy.android.debug.test/androidx.test.runner.AndroidJUnitRunner`. Las capturas de las pruebas se guardan en `files/qa/` de la aplicación de depuración.

Catálogo y audio utilizan máquinas independientes para que una búsqueda no bloquee la renovación de audio. Una cancelación descarta la máquina afectada; una continuación caducada ofrece actualizar. El evaluador de firmas usa otra máquina, con límite de un segundo y sin acceso a red o archivos. Las respuestas de metadatos tienen tamaño limitado. La prueba JVM de búsqueda/rangos no sustituye la decodificación real en Android.

## Reconocer música

Buscar incluye el [reconocimiento de canciones](../../system/music-recognition.md). El motor requiere Rust estable, NDK 28.2.13676358 en el SDK, `cargo install cargo-ndk --version 4.1.2 --locked` y `rustup target add aarch64-linux-android x86_64-linux-android`. La tarea de Gradle `:app:buildRecognition` genera las bibliotecas JNI de ambas arquitecturas con alineación de 16 KiB para el APK. Para comprobar la huella compartida y los estados de la ficha, ejecutar la prueba instrumentada `app.openfy.android.RecognitionUiTest`.

## Datos y audio

Room conserva canciones, playlists, descargas, letras, estadísticas y operaciones pendientes. La migración 1→2 añade pertenencia explícita a la biblioteca conservando identificadores y archivos. DataStore conserva sesión, efectos y filtros por vista. La sesión se restaura pausada sin consultar YouTube hasta que se solicita reproducir.

El servicio mantiene el formato de cola `playback.v3`. Cada cinco segundos comprueba el progreso. Si solo cambia la posición, la guarda en `openfy-progress.preferences_pb` junto con el identificador de la instantánea. Si falta ese archivo, está dañado o pertenece a otra cola, usa la posición incluida en la instantánea. Las sesiones antiguas siguen siendo legibles. Las peticiones de MediaSession agrupan la lectura de canciones en lotes de hasta 500 identificadores y conservan el orden y las repeticiones.

### Consumo en reposo y en segundo plano

- **Reproducción:** los dos reproductores usan la planificación dinámica de Media3 (`experimentalSetDynamicSchedulingEnabled`). El bucle despierta cuando el audio necesita datos. Desde la precarga hasta el final de una mezcla vuelve a 10 ms (`EffectsAudioRenderer.steady`), porque las dos canciones se alinean con la posición que publica cada reproductor. No se usa *offload* ni un búfer de audio mayor.
- **Efectos apagados:** `EffectsEngine.copy16` copia los bloques de 16 bits sin convertirlos. Solo actúa con `transparent`: todo apagado, rampas terminadas y limitador en reposo. El resultado es idéntico bit a bit y conserva la línea de retardo, así que activar un efecto no produce saltos.
- **Bucles:** el guardado de escucha y la vigilancia de transiciones duermen en pausa o sin transiciones. Los despierta un evento del reproductor o un cambio de ajustes, con un repaso de seguridad cada 60 s y 5 s. El progreso de descargas solo se consulta mientras hay una en curso.
- **Análisis de volumen y Mixup:** terminan al empezar a sonar algo, sin retener la CPU. `OpenfyApplication` los reanuda 15 s después de pausar.
- **Wi-Fi:** solo se bloquea si la canción actual o la siguiente vienen de la red. Con archivos locales o descargas completas se mantiene únicamente la CPU.
- **Historial con el PC:** ver [Sincronización local](../../system/lan-sync.md#preferencias-y-telemetría).

Las medidas están en [Validación](android-validation.md#consumo-en-reposo-segundo-plano-y-primer-plano-1-de-enero-de-2027).

### Medir reproducción y navegación

Usa un emulador desechable con datos de depuración vacíos. Instala `:app:assembleDebug` y `:app:assembleDebugAndroidTest`. Las pruebas de `PlaybackPerformanceTest` se activan con argumentos explícitos. La primera añade 519 entradas locales que comparten un archivo de audio silencioso de tres minutos y una portada. La segunda comprueba la restauración en otro proceso y mide la reproducción desde Biblioteca. Ejecuta ambas en orden sin borrar los datos entre ellas. La tercera requiere Internet y mide una búsqueda y el comienzo de la reproducción en línea.

```powershell
$runner = 'app.openfy.android.debug.test/androidx.test.runner.AndroidJUnitRunner'
$suite = 'app.openfy.android.PlaybackPerformanceTest'
& $adb -s $serial shell am instrument -w -e class "$suite#playbackAndResume" -e playbackPerf true $runner
& $adb -s $serial shell am instrument -w -e class "$suite#restoredLibraryAndPlayback" -e restorePerf true $runner
& $adb -s $serial shell am instrument -w -e class "$suite#onlineLoad" -e onlinePerf true $runner
& $adb -s $serial logcat -d -v raw 'OpenfyPerf:I' '*:S'
```

Compara las versiones en el mismo AVD sin compilaciones simultáneas. Para medir arranques en frío usa `am start -S -W` con la actividad principal. El registro incluye tiempo de CPU del proceso, memoria proporcional (PSS), contadores de E/S de `/proc/self/io`, avance del audio, tiempos de fotograma de la ventana y reaperturas. `read_bytes` y `write_bytes` contabilizan almacenamiento, mientras que `rchar` y `wchar` incluyen operaciones con caché y otros descriptores. La reapertura se mide desde la orden de Android hasta el primer `onDraw`. La carga se mide hasta que Media3 indica reproducción y la posición avanza al menos 20 ms. Estos tiempos incluyen la sobrecarga del emulador y de la instrumentación.

### Inicio de audio de YouTube

El motor de audio usa la caché del SDK en el directorio privado `cache/audio-sdk-v1`. Admite hasta cuatro entradas de 512 KiB durante 24 horas. El SDK selecciona la entrada por versión. Las sesiones y las direcciones de audio no se guardan en ese directorio. Una versión nueva del proveedor o el borrado de la caché puede volver a requerir la preparación completa.

Al confirmar una búsqueda de canciones o de todas las categorías, la aplicación puede preparar una sesión ligera de metadatos una vez por proceso. Solo lo hace en una red validada sin medición, sin ahorro de datos y sin audio en reproducción o en carga. La búsqueda por sí sola ya no descarga el reproductor completo del SDK. Escribir en el buscador, recibir sugerencias y abrir la biblioteca local tampoco activan esa preparación de red.

Al elegir una canción con la caché vacía, Android comprueba la disponibilidad antes de preparar el reproductor completo. Si el proveedor devuelve `OK` y entrega directamente una dirección HTTPS válida de audio AAC con tamaño conocido y sin indicadores de protección, el reproductor puede usarla de inmediato. Si faltan datos y la reproducción está permitida, sigue disponible la preparación completa del SDK. También se conserva la renovación de rangos del audio.

Media3 evita repetir automáticamente las solicitudes que requieren iniciar sesión, comprobar la edad o que el proveedor declara no reproducibles. Los errores de transporte conservan la política de reintentos de Media3. Cuando YouTube devuelve `LOGIN_REQUIRED`, Android distingue la comprobación de actividad humana, la edad, el contenido privado y el reservado a miembros si el motivo lo indica. El diagnóstico guarda una categoría acotada, sin el texto de la respuesta. Un error HTTP 403 al leer un rango de audio por sí solo no demuestra que YouTube exija iniciar sesión.

Si la pista activa falla con `LOGIN_REQUIRED` y `HUMAN_CHECK`, **Ver en YouTube** abre la página oficial de esa pista en una [pestaña integrada de Android](https://developer.chrome.com/docs/android/custom-tabs). El navegador administra la cuenta y cualquier verificación que ofrezca YouTube. Puedes escuchar la canción allí si YouTube permite reproducirla. Openfy no accede a la sesión. La búsqueda del navegador se realiza solo al pulsar el botón. Si falta un navegador compatible, sigue disponible **Reintentar**.

Puedes pulsar **Reintentar** directamente desde el aviso o **Reintentar en Openfy** al volver de la pestaña. El servicio comprueba que siguen siendo la misma pista, el mismo identificador de audio y un error de verificación antes de reintentar una sola vez. La cola se conserva. Cerrar la pestaña no confirma la verificación ni inicia la reproducción. El proveedor puede volver a pedir verificación porque el reproductor nativo y el navegador tienen sesiones independientes.

En la prueba en línea `PlaybackPerformanceTest#onlineLoad`, el primer `HUMAN_CHECK` interrumpe la serie y registra cuántas pistas quedaron sin probar. El test sigue marcando el rechazo como fallo. Para comparar canciones con la misma sesión, pasa sus identificadores en una sola ejecución. Registra por separado las pruebas con almacenamiento vacío, los rechazos y los tiempos de las pistas que sí avanzaron.

### Recuperación de la cola y demostración visual

El servicio decide sobre la pista activa. Una comprobación humana o una petición de inicio de sesión sin causa específica detiene el avance automático. Si la canción es privada, no está disponible, requiere comprobar la edad o no tiene un formato compatible, puede pasar a la siguiente canción. No vuelve al inicio, respeta la repetición de una sola pista y evita identificadores ya descartados al buscar el siguiente destino. Se detiene al tercer fallo consecutivo. Tres segundos de reproducción continua reinician el contador. Una nueva cola inicia un recorrido independiente.

Ante un fallo temporal de transporte, el servicio espera un segundo y después dos antes de los dos reintentos automáticos. Si no hay conexión, conserva la posición y ofrece **Reintentar** cuando vuelve la red. La pausa, el cambio de pista y el reemplazo de la cola invalidan las acciones pendientes. La regla (`playback/QueueRecovery.kt`) es la misma en web y Windows y está fijada por `tests/fixtures/queue-recovery-contract.json`.

La prueba instrumentada `RecoveryWalkthroughTest` usa el reproductor Media3 con audio silencioso de prueba. Simula los errores y el regreso de la pestaña, sin abrir cuentas. Guarda capturas numeradas en `files/recovery` de la aplicación de depuración y emite las fases en `RecoveryQA`. Ejecútala en un emulador desechable con datos de prueba vacíos, las dos APK de depuración instaladas y el SDK configurado según [la guía de emuladores](android-emulators.md).

```powershell
& $adb -s $serial shell am instrument --user 0 -w -e class app.openfy.android.RecoveryWalkthroughTest -e recoveryDemo true -e offlineDemo true app.openfy.android.debug.test/androidx.test.runner.AndroidJUnitRunner
& $adb -s $serial logcat -d -v time 'RecoveryQA:I' '*:S'
```

El parámetro opcional `offlineDemo` desactiva temporalmente la wifi y los datos móviles del emulador y restaura las conexiones que estaban activas. Sin él se prueban los demás escenarios. Para grabar, inicia `adb shell screenrecord` antes de la instrumentación. Una prueba satisfactoria con respuestas simuladas no demuestra que YouTube autorice una cuenta determinada.

Para comparar los mismos temas, registra los identificadores de las líneas `phase=tap` y usa `-e songIds` con una lista de identificadores públicos separados por comas en el mismo orden que `songIndex`. Una búsqueda puede cambiar de orden entre dos pruebas. Para medir la preparación diferida omite `explicitSearch`. La prueba de sesión reinicia la máquina de JavaScript entre dos mediciones y conserva el directorio de caché. En un rechazo por comprobación humana, `phase=verification` indica si se generó la acción para la pista fallida. La prueba no abre la cuenta ni completa verificaciones.

```powershell
& $adb -s $serial shell am instrument --user 0 -w -e class "$suite#audioSessionStartup" -e sessionPerf true $runner
& $adb -s $serial shell am instrument --user 0 -w -e class "$suite#onlineLoad" -e onlinePerf true -e explicitSearch true -e songIndex '1,0,2,3,1' $runner
& $adb -s $serial logcat -d -v time 'OpenfyPerf:I' '*:S'
```

Separa los inicios directos, los intentos con `sdkCache hit=true`, los que preparan una versión nueva y los rechazos. `providerReady` mide la espera hasta disponer del motor. `providerDone` incluye esa espera y las peticiones de metadatos. `audioHeaders` mide la apertura de cada rango. `stream` mide desde la selección hasta que avanza la posición y `confirmed` comprueba más de tres segundos de reproducción. Con `-e continuity true` la prueba espera 20 segundos de reproducción, salta a la mitad y exige tres segundos más de avance. Un `streamFailed` no es un tiempo de inicio válido. La prueba completa los demás intentos y falla si alguno no se confirma.

La importación copia MP3, AAC/M4A y FLAC desde el selector de archivos/carpetas. Calcula SHA-256 por bloques, deduplica y extrae etiquetas/portadas. Los temporales fallidos no se publican como canciones terminadas.

`PlaybackService` usa `MediaLibraryService` para compartir una única sesión entre el teléfono, los controles del sistema, Bluetooth y [Android Auto](../car-audio.md). Gestiona el foco de audio, la desconexión de auriculares y el bloqueo de CPU y Wi-Fi. YouTube se lee en rangos acotados y permite una renovación de URL conservando posición y formato.

El caché persistente pertenece a descargas explícitas y no se vacía automáticamente. La reproducción puede leerlo, pero no escribirlo: el streaming no crea descargas. DownloadService conserva trabajos/progreso. Una copia se anuncia disponible tras comprobar longitud, SHA-256 local y lectura del formato; el hash no es una firma del proveedor. Letras y portadas se intentan guardar por separado y sus fallos no invalidan el audio. Android puede limitar trabajos en segundo plano; se conservan para reanudarse.

Antes de completar bytes parciales se compara la identidad del recurso (video, itag, revisión `lmt`, longitud y MIME), independientemente de la firma temporal de la URL. Si cambia o no puede identificarse, la copia parcial falla y Reintentar comienza desde cero. Una pausa del mismo recurso conserva sus bytes.

La escucha cuenta avance real, excluye saltos/buffering y califica al 90 %. Los días usan America/Mexico_City. Las pruebas Android reutilizan contratos de letras y escucha de Windows/web. El movimiento se limita y se detiene cuando la vista queda oculta; las portadas animadas son opcionales y mantienen respaldo fijo.

## Interfaz

Rediseño del 17 de noviembre de 2026; las decisiones están en `docs/superpowers/specs/2026-11-17-android-ui-redesign-design.md`. Base oscura `#09090B`, verde `#1ED760` y las portadas como fuente de color, con la tipografía del sistema (tema Clásico). Los tokens (colores, escala tipográfica, radios y márgenes) viven en `ui/Theme.kt`. Desde la 0.7.0 los colores salen de `OpenfyTheme.colors` y hay otros temas, Lila Glass y Lila Material 3 con «Colores del sistema»: ver [Temas](../../general/themes.md). Cada pantalla es un archivo `ui/*Screen.kt` que aporta sus elementos al único `LazyColumn` de `OpenfyApp.kt`, y las piezas compartidas están en `Components.kt` y `Sheets.kt`.

- **Inicio:** saludo según la hora de Ciudad de México, acceso rápido de hasta ocho mosaicos (favoritas, contextos recientes y playlists), «Sugerencias para ti» con tarjetas de 260 × 325 dp teñidas con el color de la portada, lanzamientos del año en curso, escuchado recientemente, y favoritas y playlists. Las métricas y los períodos están en «Más reproducidas». Las sugerencias se guardan en DataStore durante una hora, se siembran con hasta tres artistas distintos y excluyen biblioteca e historial. Ver [Inicio centrado en la música](../../general/home-design.md#android).
- **Portadas:** `ArtworkUrls` pide a YouTube cada portada al tamaño en que se muestra (hasta 1024 px en el reproductor, las cabeceras y la sesión multimedia) y vuelve a `hqdefault` si falta `maxresdefault`. El contrato `tests/fixtures/artwork-contract.json` lo comparte con `shared/utils/artwork.ts`. Las descargas guardan la portada grande, y un repaso único mejora las portadas pequeñas guardadas antes, sin tocar el audio. `CoverPalette` extrae el color dominante para tarjetas, minirreproductor y cabeceras, con contraste AA para el texto blanco.
- **Reproductor:** la iluminación de portada es gemela de `shared/utils/ambient.ts` y está fijada por `ambient-contract.json`. Se dibuja con AGSL en API 33+ y con dos capas suavizadas en API 29–32, a 30 FPS como máximo y en los mismos fotogramas que el resto de animaciones (`MotionFrames`). Se congela en pausa y se detiene oculta, con movimiento reducido o con «Movimiento ambiental» apagado. Un velo local protege el contraste del texto sobre portadas claras. La posición se publica en un flujo propio para que el resto de la interfaz no se recomponga cada 250 ms.
- **Portadas animadas:** `MotionRepository` vive en la aplicación y guarda en disco los resultados con los mismos plazos que el servidor. El vídeo pasa por una caché LRU de 300 MB, y con red medida solo se reproduce lo que ya está en caché. `MotionArtwork` se usa en el reproductor y en la cabecera de álbum, con un único decodificador a la vez.
- **Páginas de álbum:** `MotionRepository` lee de la misma ficha de Apple la nota editorial (`es-MX`, luego `en-US`) y `artwork.bgColor`, con los plazos del servidor. Si no hay nota, se usa la descripción de YouTube Music del álbum. `AlbumTint.kt` (gemelo de `shared/utils/album-tint.ts`, fijado por `tests/fixtures/album-tint-contract.json`) tiñe toda la página con el color de Apple o el dominante de la portada. Ver [páginas de álbum](../../superpowers/specs/2026-11-19-album-pages-design.md).
- **Artistas:** desde la 0.5.5, la página de artista toma su paleta de la foto con la regla compartida (`ui/ArtistTheme.kt`, fijada por `tests/fixtures/artist-theme-contract.json`): cabecera 16:9 a todo el ancho con el vídeo editorial de Apple Music cuando existe (`MotionArtistArtwork`), y fondo por secciones `base`, `secondary` y `deep`. La búsqueda tiñe «Resultado más relevante» con la misma paleta, reutilizando la del artista si ya se abrió. Ver [Identidad visual de artista](../../superpowers/specs/2026-11-19-artist-identity-design.md).
- **Fondo animado:** `OpenfyWallpaperService` pinta la última portada con la misma iluminación del reproductor (`ui/AmbientArtwork.kt`) y, si ya está en caché, su portada animada —en el bloqueo completa y en el inicio atenuada— mientras la sesión de reproducción sigue viva, también en pausa y al ritmo elegido en Ajustes (15/30/60 FPS, con advertencia en Fluidez). Sin sesión activa muestra una única imagen fija de reposo (la foto elegida por el usuario en Ajustes o la base neutra) sin bucle de dibujo. Solo dibuja visible y no hace peticiones de red. Se elige desde Ajustes. Ver [Pantalla de bloqueo animada](android-lock-screen.md#prototipo-fondo-animado-de-openfy).
- **Arranque:** el paquete del proveedor se evalúa en segundo plano al abrir la app para acortar la primera reproducción, sin hacer peticiones a YouTube.

La revisión visual usa datos reales: `scripts/android-design-host.ts` sirve por loopback una copia de una biblioteca, hecha con la API de backup de SQLite sin escribir nunca en el origen, y `DesignQaTest` empareja el paquete debug, importa el historial de esa copia y captura todas las pantallas.

### Motion UI, gestos táctiles y navegación predictiva

El contrato transversal de **Motion UI** y la preferencia compartida **Animaciones de interfaz** (`MotionUi` en DataStore, configurable en `SettingsScreen.kt` y subordinada al movimiento reducido del sistema vía `LocalReducedMotion`) se detallan en [Motion UI](../../general/motion-ui.md). En Compose se implementa sin dependencias externas adicionales mediante tres archivos base y la integración en el shell y reproductor:

- **`MotionUi.kt`:** define las curvas físicas calibradas a Material 3 Expressive en `OpenfyMotionSpecs` (`fastSpatial` `0.62f / 800f`, `defaultSpatial` `0.80f / 380f`, `slowSpatial` `0.82f / 220f`, `fastEffects` `1.0f / 3800f`, `defaultEffects` `1.0f / 1600f`, `slowEffects` `1.0f / 800f`), la configuración `MotionUiConfig` (`userEnabled`, `reducedMotion`, `isLiquid`, con `active`, `liquidDropletActive = active && isLiquid` y `hapticsActive = active`) provista por `LocalMotionUiConfig` / `rememberMotionUiConfig`, y `PlayerSharedTransition` (`SharedTransitionScope` + `AnimatedVisibilityScope`).
- **`MotionModifiers.kt`:**
  - `Modifier.motionPressScale`: basado en `Modifier.Node` (`MotionPressScaleNode` con `PointerInputModifierNode` y `LayoutModifierNode`) para escala táctil en `MotionPressTier` (`Card = 0.97f`, `Row = 0.985f`, `PrimaryFab = 0.90f`) y morphing de círculo a *squircle* (`18.dp`) en el FAB de reproducción cuando `squircleInMaterial && !LocalOpenfyLiquid.current`.
  - `MotionHaptics`: respuestas `tick`, `confirm`, `longPress` y `threshold` gobernadas por `config.hapticsActive`.
  - `ChoreographerFrameTicker`: bucle de dibujo conducido por `Choreographer.getInstance().postFrameCallbackDelayed` (>15 ms, ~30 FPS, enlazado a `Lifecycle.State.STARTED`) en lugar de `awaitFrame` del `Recomposer`, evitando que `compose.waitForIdle()` o la espera en reposo de Espresso queden bloqueados durante animaciones continuas.
  - `MotionFrames`: cadencia única de ~30 FPS para la onda, los esqueletos, el ecualizador animado, la luz de la portada, las letras y las escenas nativas. Usa esta cadencia en toda animación continua nueva. Con relojes propios, dos animaciones caen en fotogramas distintos y la ventana se dibuja casi a 60 FPS.
  - `Modifier.motionShimmer` (`MotionShimmerNode` en `DrawModifierNode`) para esqueletos de carga y `Modifier.motionStaggeredEntrance` para la entrada única de los primeros 6 ítems (`rememberSaveable(routeKey, index)`).
- **`MotionIcons.kt`:** `MotionPlayPauseIcon` (morph vectorial en `Canvas`), `MotionFavoriteIcon` (salto `1f → 1.32f → 1f`, halo radial en `drawBehind` y háptica `Confirm`) y `MotionEqualizer` (`MotionEqualizerNode` en `DrawModifierNode` de 3 barras conducidas por `ChoreographerFrameTicker` que se detienen en pausa o fuera de `STARTED`).
- **Píldora arrastrable en `OpenfyBottomBar` vs `MaterialDock`:**
  - En `OpenfyBottomBar` (`OpenfyApp.kt`), la gota líquida arrastrable (`detectHorizontalDragGestures`, estiramiento por velocidad `velStretch`, elevación `dragLift`, brillo especular `containerSheenModifier` desplazado en `graphicsLayer` y ticks hápticos al cambiar de pestaña) se activa **estrictamente** bajo `motion.liquidDropletActive` (`OpenfyTheme.isLiquid`: **Clásico** y **Lila Glass**). Con `active && !isLiquid` emplea un indicador deslizante plano (`slidingIndicator`); con `motion.active == false` vuelve al fondo estático por ítem.
  - En **Lila Material 3** (`theme.material && !isTintedPage`), `MaterialDock` (`LilacMaterial.kt`) prescinde de la gota líquida y aplica el `NavigationBar` nativo de Material 3 con rebote espacial del icono (`1f → 1.12f → 1f`) y háptica `MotionHaptics.tick`.
- **Reproductor, scrubber ondulado y retroceso predictivo (`OpenfyApp.kt`, `FullPlayer.kt`, `MiniPlayer.kt`, `AndroidManifest.xml`):**
  - `SharedTransitionLayout` enlaza `MiniPlayer ↔ FullPlayer` con `sharedBounds("player-container")` y `sharedElement("player-cover-${song.id}")` cuando `motionUi.active` está habilitado.
  - En `FullPlayer.kt`, `PlayerArtwork` soporta arrastre vertical de cierre en vivo (umbral `60.dp`, escala, esquinas de hasta `28.dp` y atenuación de fondo) más *swipe* horizontal de portada para cambiar de pista (`72.dp` con resistencia `0.35f`, rotación leve y háptica `MotionHaptics.threshold`); `PlayerProgress` dibuja el *scrubber* ondulado (`MotionWavyTrackNode` en `DrawModifierNode`, grosor de `3.dp` a `8.dp` al arrastrar y píldora flotante de tiempo); y `TimedLyrics` anima escala y desenfoque por distancia (`RenderEffect` en API 31+).
  - **Disposición minimalista (diciembre de 2026).** El reproductor ampliado en vertical ya no tiene píldoras: la cabecera es chevron, «Reproduciendo desde» + contexto (o «Sonando ahora» si no hay contexto) y ⋮. La portada se centra en el espacio libre, con título, artistas y favorito anclados sobre el progreso. Bajo los controles, `PlayerActionRow` muestra a la izquierda el chip «Cambiar a vídeo» (solo si hay vídeo; sustituye al conmutador «Canción | Vídeo») y a la derecha tres iconos: Letras, Big Picture y Cola. Letras y Cola alternan con la portada (tocar el icono activo la devuelve); el activo se marca con el acento y un punto. Las pruebas usan sus descripciones: «Mostrar letras»/«Cerrar letras» y «Mostrar cola»/«Cerrar cola».
  - **Modo Vídeo con la misma anatomía.** `MusicVideoStage` en vertical reutiliza `PlayerHeader`, `PlayerMetadata`, `PlayerTransport` y los iconos de `PlayerActionRow`: cabecera sin píldora, vídeo 16:9 centrado en el espacio libre y controles anclados abajo en la misma posición que en modo Canción. La fila inferior lleva el chip «Cambiar a canción» (`PlayerModeChip`, etiqueta `player-switch-to-song`) y, a la derecha, Subtítulos (solo con letra sincronizada), Pantalla completa y Cola (desplaza a la cuadrícula de vídeos). Desaparece el chevron inferior, redundante con el icono de Cola. En pantalla completa horizontal el mismo chip sustituye a la píldora de la cabecera, y la barra gruesa de Material da paso a la misma barra fina con onda de `PlayerProgress` (sin marcas de tiempo, que ya están en la fila de controles; arrastrarla mantiene visibles los controles).
  - **Reordenar la cola (`QueueReorder.kt`, `PlayerQueue` en `FullPlayer.kt`).** Las filas de «A continuación» se arrastran con el asa ≡ (a la derecha, antes del ⋮) o con pulsación larga. Mientras dura el gesto la lista muestra un orden local y los vecinos se apartan; solo al soltar se envía un único `moveMediaItem`, y el orden local se mantiene hasta que el reproductor confirma la cola para que la fila no salte. Tras cada intercambio se espera a que la lista se recoloque antes de calcular otro. Soltar no cuenta como toque en la fila. Con el modo aleatorio activo no hay asa (el orden mostrado no es el de la cola); «Mover arriba»/«Mover abajo» del ⋮ siguen disponibles. Lo cubre `QueueReorderUiTest`.
  - `FullPlayer`, `SettingsScreen` y `SpotifyImportScreen` viven como capas en ventana (`AnimatedVisibility` con consumo de puntero trasero) integradas con `PredictiveBackHandler` junto al detalle de `OpenfyApp.kt`, respaldado por `android:enableOnBackInvokedCallback="true"` en `AndroidManifest.xml`.
- **Fixes permanentes (Fase 2):**
  - **Colisión barra inferior / mini reproductor (`OpenfyApp.kt` + `MiniPlayer.kt`):** transición bifásica en `Layout` (`dockPhase1` `0..0.45` encoge `OpenfyBottomBar` a `62.dp` y desliza `MiniPlayer` a `82.dp` con ancho `maxWidth - 94.dp`; `dockPhase2` `0.45..1.0` baja `MiniPlayer` a `bottomOffset`, ajusta la altura `56.dp → 62.dp` e interpola radios `16.dp → 31.dp` vía `InterpolatedRoundedShape`), manteniendo la holgura `expandedDockHeight` (`bottomOffset + 62.dp + (8.dp + 56.dp)`, i.e., `64.dp` sobre la barra) y `lastMiniSong` / `lastExpandedSong` durante `AnimatedVisibility`.
  - **Umbrales de gesto y retroceso predictivo (`FullPlayer.kt`, `SettingsScreen.kt`, `SpotifyImportScreen.kt`):** `PlayerArtwork` usa `viewConfiguration.touchSlop` para arbitrar el eje antes de capturar arrastre horizontal (`72.dp`) vs vertical (`60.dp`, resistencia `14.dp`), las capas modales consumen eventos de puntero al fondo para evitar toques fantasma y el gesto de `PredictiveBackHandler` acota el desplazamiento vertical de `FullPlayer` a `p * 64.dp` (`36.dp` horizontal en `SettingsScreen` / `SpotifyImportScreen`, `24.dp` en detalle).
  - **`sheetState.hide()` (`Sheets.kt`):** `SongActionsSheet`, `LibraryAddSheet` y `PlaylistPickerSheet` usan `rememberModalBottomSheetState(skipPartiallyExpanded = true)` y esperan a `sheetState.hide()` antes de invocar `dismiss()` y la acción siguiente.
  - **Aislamiento contra recomposición (`MobileBigPicture.kt`):** `vm.position.collectAsStateWithLifecycle()` se evalúa vía `derivedStateOf` (`inPreviewWindow`) y se encapsula en `PictureProgress` (`Canvas`), `PictureProgressTime` y `PictureCountdownText`, evitando recomponer todo `MobileBigPicture` en cada pulso del reloj.

### Funciones de reproducción, gestos y menús

- **Temporizador de apagado:** se abre desde ⋯ del reproductor expandido → «Temporizador de apagado» con opciones de 5, 15, 30, 45 o 60 min y «Al terminar la canción». Muestra el tiempo restante. `SleepTimerStore` coordina el estado con `PlaybackService` (regla pura en `playback/SleepTimer.kt`): al llegar a cero baja el volumen en 3 s y pausa, cancelando AutoMix o Crossfade; «Al terminar la canción» deja la siguiente pista en pausa en `0:00`.
- **Menús de canción y álbum:** el menú de canción ofrece «Reproducir a continuación» (convive con el ajuste «Añadir a la cola» al final o a continuación) y, en pistas de YouTube Music, «Compartir» (`ShareLink`), que abre la hoja de compartir del sistema con el enlace de `music.youtube.com`. El menú ⋯ de álbum reúne Reproducir, Aleatorio, Reproducir a continuación (inserción por bloque en cola), Añadir a la cola, Descargar y Acerca de este álbum.
- **Gestos de deslizar en filas:** deslizar a la derecha añade la canción a la cola; deslizar a la izquierda alterna favorita o muestra «Quitar de esta playlist» dentro de una playlist. La fila se desplaza completa sin recortar título ni portada, aplica respuesta háptica, respeta movimiento reducido y expone acciones personalizadas para TalkBack.
- **Sugerencias al buscar:** Buscar consulta `searchSuggestions` en `android/provider-js` (sin cambios en el proveedor) tras 300 ms, aplica la regla compartida `ui/SearchSuggestions.kt` (hasta 4 opciones sin la coincidencia exacta, fijada por `tests/fixtures/search-suggestions-contract.json`) y las superpone sin desplazar los resultados.

- **Búsquedas recientes** (`ui/RecentSearches.kt`, en DataStore): hasta 20 términos, del más reciente al más antiguo, sin repetir por mayúsculas ni acentos. Se guardan al enviar la búsqueda, elegir una sugerencia o abrir un resultado, y aparecen con el campo vacío, con opción de quitar uno o borrarlos todos. No se sincronizan ni se escriben en los registros. Regla fijada por `tests/fixtures/recent-searches-contract.json`.
- **Filtros sin acentos:** todas las búsquedas y filtros de la biblioteca, incluidos artista, álbum y género, ignoran mayúsculas y acentos. Artista, álbum y género se eligen de una lista y deben coincidir completos, como en la web; un filtro parcial guardado antes puede no encontrar nada y se quita con «Restablecer».
- **Pestañas:** cada una conserva sus páginas abiertas y su búsqueda (`ui/TabPages.kt`). Tocar la pestaña activa vuelve a su raíz.
- **Biblioteca:** la búsqueda y los filtros funcionan en todas las secciones. Canciones ofrece Reproducir y Aleatorio, y álbumes y artistas se muestran en cuadrícula.
- **Descargas:** resumen con cantidad y tamaño, porcentaje por canción y acciones de pausar, reanudar y reintentar solo cuando se pueden usar. «Se mantienen descargadas» reúne las playlists y los álbumes marcados.
- **Más reproducidas:** se puede ver por canciones, artistas o álbumes (`ui/RankingModel.kt`).
- **Cola:** arriba están Aleatorio, Repetir y Mixup, que abre los ajustes de transiciones. Deslizar una fila hacia el inicio la quita.
- **Avisos:** añadir a la cola o a una playlist lo confirma con un mensaje, visible también con el reproductor abierto.
- **Idioma:** los textos de `ui/` salen de `shared/locales`. El código que no es composable usa `uiText`. Los mensajes de `sync/`, `updates/` y `data/` siguen en español.
- **Mantener descargado:** las páginas de álbum de YouTube Music lo ofrecen igual que las playlists. La marca vive en este teléfono (`downloads/KeptAlbums.kt`) y `Downloads.syncCollections` descarga lo que falte; quitarla conserva los archivos.
- **Mixup en streaming:** ver [mixup-automix.md](../../system/mixup-automix.md#canciones-en-streaming).

## Vídeos musicales

Los vídeos musicales siguen las reglas de [music-videos.md](../../system/music-videos.md) (sección «Para Windows y Android»). Esta sección recoge solo lo específico de Android.

- **Datos.** El proveedor empaqueta directamente con esbuild `server/utils/youtube-video.ts` y `youtube-catalog.ts`; el emparejamiento no se ha portado a Kotlin. Las URIs `openfy://youtube-video/<id>/<calidad>` no se guardan en caché, y los errores muestran la URI redactada, sin query strings ni URLs firmadas.
- **Estado.** `VideoModeStore` guarda el modo Vídeo y los fallos de la sesión (`failedVideoIds`) en memoria del proceso.
- **Reproducción.** `MusicVideoController` vive a nivel de servicio y usa un ExoPlayer mudo, coordinado con `MotionPlaybackCoordinator`. El audio sale del videoclip (la contraparte) o de la grabación de la canción, según la regla de fallo.
- **Pantalla.** En vertical, el vídeo 16:9 va arriba y los controles debajo, con una fila propia para el chevron de la cola. En horizontal, la pantalla completa es inmersiva y los controles se ocultan a los 3 s; con la cola abierta o con TalkBack activo permanecen visibles. No hay imagen en imagen: al ir a Inicio sigue solo el audio, y al volver el vídeo se reanuda sincronizado.
- **Datos móviles.** Con red medida se pregunta una vez antes de transmitir el primer vídeo y después se usa 360p; con Ahorro de datos el vídeo no se ofrece y sus tarjetas quedan desactivadas.
- **Accesibilidad.** Cada control interactivo mide al menos 48 × 48 dp. El chevron anuncia «Expandido» o «Contraído».
- **Buscador y artista.** La pestaña «Vídeos» del buscador y el estante «Vídeos musicales» de la página del artista, con «Ver todos».
- **Pendiente.** Validar con un vídeo real de YouTube en un emulador o un teléfono. Ver [youtube-validation.md](../../system/youtube-validation.md).

## Importar desde Spotify

En la [página de privacidad de Spotify](https://www.spotify.com/account/privacy/), abre **Descargar tus datos** y solicita **Datos de la cuenta**. Cuando recibas el correo, guarda `my_spotify_data.zip`. En Openfy para Android, abre **Ajustes → Importar desde Spotify**, elige el ZIP o un JSON individual de la exportación y revisa los recuentos antes de importar.

Openfy busca las canciones en YouTube Music. Las guardadas en Spotify pasan a favoritas y las playlists conservan el orden de las coincidencias. Se omiten los episodios, las pistas locales, los álbumes guardados y el historial. En **Por revisar** puedes elegir una coincidencia u omitirla. Desde **No encontradas** puedes abrir la búsqueda de Openfy con el título y el artista.

Puedes cerrar la pantalla mientras avanza la importación. Si Android la interrumpe, se conservan las coincidencias ya procesadas. Con Windows vinculado, los favoritos y las playlists se sincronizan por el canal habitual.

## Sincronización privada

Windows: Ajustes → Sincronización local → Generar código. Android: Ajustes → Vincular con Windows. Introducir el código de un solo uso, válido cinco minutos, o escanear el QR; también se puede elegir el PC detectado en la red o escribir su dirección. Ambos dispositivos deben estar en la misma red Wi-Fi para sincronizar en vivo; no hace falta Tailscale. Buscar y reproducir son independientes. Las credenciales se cifran mediante Android Keystore y se revocan desde Windows.

Se comparten favoritos de YouTube y nombre/orden/referencias de YouTube de playlists, además de los [álbumes guardados](../../general/collection-design.md#álbumes-guardados) (tabla `saved_albums`, Room 8). Los archivos locales, audio, descargas y cola permanecen en cada dispositivo. El historial también permanece separado, salvo que el usuario elija «Historial conjunto», que lo combina entre ambos. En playlists mixtas se reemplazan solo posiciones de YouTube y se conserva el orden relativo de las locales. El borrado compartido conserva una playlist local cuando corresponde; los conflictos mantienen copias nombradas «`<lista>` (conflicto `<dispositivo>`)» con el nombre real del dispositivo vinculado. El outbox y las confirmaciones son idempotentes.

El backend migra aditivamente a SQLite esquema 13. Endpoints para el teléfono: `POST /api/sync/v1/pair`, `POST /api/sync/v1/exchange` y `GET /api/sync/v1/events`, accesibles solo por el listener TLS dedicado de la LAN con certificado fijado. El código se genera desde Ajustes → Sincronización local en el PC (puente nativo o `/api/sync/pairing`, solo loopback). Detalles en `docs/system/lan-sync.md`. Los handlers anteriores de favoritos/playlists alimentan el diario, incluyendo cambios de la PWA. Aplicar a la instalación Windows requiere `scripts/package-desktop.ps1`; una compilación web solo actualiza `.output` del repositorio.

Para pruebas, el host HTTPS descrito en `android-emulators.md` levanta el protocolo real contra una biblioteca aislada; el emulador lo alcanza con `adb reverse` y verifica el certificado fijado. Producción exige HTTPS privado.

## APK y firma

`package-android.ps1` ejecuta pruebas unitarias y lint, compila y verifica firma/alineación de 16 KiB. Publica APK, manifiesto SHA-256 y reportes en un directorio exclusivo de `output/android`. Si R8 generó el mapeo de ofuscación, se copia como `mapping.txt` junto al APK antes de borrar `.work`; guárdalo con cada release para poder desofuscar trazas de cierres (`retrace`). `-Debug` genera desarrollo; `-SkipTests` permite reutilizar verificaciones y queda registrado.

La primera compilación puede generar la clave en `%LOCALAPPDATA%\Openfy\development\android-signing`; las contraseñas se cifran con DPAPI fuera del repositorio. También admite `OPENFY_ANDROID_KEYSTORE`, `OPENFY_ANDROID_STORE_PASSWORD`, `OPENFY_ANDROID_KEY_PASSWORD` y `OPENFY_ANDROID_KEY_ALIAS`. Respaldar la clave permite firmar futuras actualizaciones. Instalar el siguiente APK sobre el anterior conserva datos; desinstalar elimina los datos privados de esa instalación.

## Actualizaciones por GitHub

Producción comprueba una vez al día las últimas 30 publicaciones (solo publicaciones normales, incluida 1.0.0 pre-release) de `LuisRivera-end/openfy`, el mismo repositorio de Windows. Ajustes permite comprobar manualmente, descargar y abrir el instalador de Android. Una versión nueva aparece también en la pantalla principal. La comprobación no depende de Windows ni de la vinculación. Debug conserva su identificador independiente y se actualiza mediante herramientas de desarrollo.

Cada release debe adjuntar el APK de producción y `openfy-android-update.json`, ambos generados por `package-android.ps1`, junto a los artefactos de Windows/PWA. Publicar los archivos en GitHub es un paso de distribución; el script local no publica una release. Se exige el digest SHA-256 de los assets de GitHub, tamaño y hash del APK, versión creciente, ABI/API compatibles, identidad del paquete y el mismo certificado que la instalación existente. El instalador del sistema vuelve a verificar el APK y pide confirmación. Si Android solicita autorizar Openfy como origen, el usuario puede hacerlo en Ajustes y regresar al botón Instalar. No se desinstala la versión anterior.

Una descarga interrumpida se descarta y puede iniciarse de nuevo. Un APK ya verificado se reconoce al volver a comprobar GitHub. Los APK se guardan en el directorio privado de actualizaciones, separado del audio; al completar uno nuevo se retiran los APK anteriores de ese directorio. La clave externa debe conservarse: regenerarla impide actualizar las instalaciones existentes.

`scripts/test-android.ps1 -GitHubUpdate` añade la descarga y comprobación instrumentada del APK publicado; requiere que producción esté instalada en el emulador para comparar su certificado. Las pruebas de desarrollo conservan sus datos y paquete independientes.

El audio no se distribuye en el APK. Los avisos de terceros se incluyen y pueden consultarse en Ajustes. La aceptación física prolongada de ARM64, batería, Bluetooth e interrupciones se distingue de las pruebas del emulador.
