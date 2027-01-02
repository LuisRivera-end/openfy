# Validación de Android nativo

> **Categoría:** Plataforma · Android | **Tipo:** Validación y entregas | **Estado:** Registro fechado (2026-11-17 / 2026-11-18, pendientes físicos ARM64) | **Código:** `android/`, `scripts/test-android.ps1`

Fecha: 17 de noviembre de 2026. Primera implementación funcional; la aceptación física ARM64 permanece pendiente.

## Entrega

APK de producción: `output/android/0.5.1-1794906885-release-8c4f14a6/Openfy-0.5.1-1794906885-release.apk`.

- Versión: **0.5.1+1794906885**, identificador `app.openfy.android`, Android 10+, ARM64 y x86_64.
- Tamaño: **8 264 907 bytes**.
- SHA-256: `9d2e84528a55dba01c46fabe271b870dd55202f37f569094443875041408048c`.
- Firma APK v2 verificada mediante `apksigner`; alineación del ZIP de 16 KiB comprobada mediante `zipalign`.
- Certificado SHA-256: `6f57ea7b7b654bb1ba86926fb07daf87157cd960dda339376f50593ab44f69da`.
- El mismo directorio contiene `openfy-android-update.json`, firma, logs y reportes. La clave privada permanece fuera del repositorio.

Publicada como [release estable 0.5.1](https://github.com/LuisRivera-end/openfy/releases/tag/v0.5.1-build.1794906885), junto al instalador Windows y sus dos manifiestos. Los cinco assets se compararon por tamaño y digest de GitHub contra los archivos locales antes de publicar. La compilación Android inicial 1794905713 quedó como preliminar, conservando sus archivos, al encontrar y corregir la lectura de certificados en Android 10.

El APK se instaló desde el actualizador de GitHub sobre la base de prueba 1794905714, con el mismo identificador y certificado. Android mostró «App installed» y confirmó `versionCode=1794906885`. La playlist «GitHub conserva datos», creada antes de actualizar, permaneció visible. La migración Room 1→2 se comprobó por separado en debug, conservando identificadores y biblioteca; la descarga verificada continuó siendo reproducible tras reemplazar el APK y reiniciar el proceso.

## Comprobaciones

| Área | Evidencia y resultado |
|---|---|
| Contratos Kotlin | 7 pruebas JUnit correctas: fixtures compartidas de escucha y letras, proyección mixta, identidad de recursos y reglas de actualización/hash. Reportes en el directorio del APK. |
| Android lint | 0 errores, 30 advertencias; incluye avisos de versiones/deprecaciones y sugerencias KTX. |
| Importación y audio local | MP3, M4A y FLAC reales con etiquetas sintéticas: copia, deduplicación SHA-256, duración, reproducción, búsqueda de posición y limpieza de una importación inválida. Ejecutado en API 29 y API 37. Letras incrustadas de M4A/FLAC comprobadas. |
| YouTube autónomo | QuickJS ejecutó búsqueda real; Media3 reprodujo más de 20 segundos, saltó a la mitad de la canción y continuó. Se descargó y verificó el audio, incluida la identidad del recurso. La prueba no utiliza la API musical de Windows. |
| Catálogo QuickJS | Prueba JVM ampliada: 20 canciones iniciales, continuación con resultados, 6 artistas, 6 álbumes, perfil y álbum de 13 canciones; resolución AAC y rangos al inicio/mitad. `output/android-catalog-smoke.log`. |
| Arranque sin red | Tras detener el proceso y desactivar Wi-Fi/datos del emulador API 37, reprodujo la descarga verificada desde caché y continuó al apagar la pantalla. `output/android-tests/api37-cold-offline-final.txt`. |
| Interfaz | Dos pruebas Compose correctas tanto en API 29 como en API 37: navegación, creación de playlist, ajustes, reproductor ampliado, letras y controles tras rotación. Capturas revisadas en `output/android-screens`. |
| Sincronización Android | Vinculación y credencial Keystore contra el protocolo Node real con SQLite aislado. Edición de playlist mixta conservó referencias locales del PC. Favoritos locales excluidos. Se cortó la conexión después de confirmar una transacción y el reintento no duplicó operaciones. `output/android-tests/api29-sync-final.txt`. |
| Contratos del servidor | Suite Vitest completa: 228 casos correctos. Incluye migración aditiva, códigos de vinculación, revocación, revisiones incompatibles, borrados, preservación local e idempotencia tras reabrir SQLite. Tipos y compilación Nuxt correctos. |
| Windows | 99 pruebas Core y 17 Audio correctas. Paquete nativo aplicado; `/api/status` confirma **0.5.1+1794904642**. La respuesta completa de biblioteca coincide antes/después: 560 canciones de YouTube y una playlist. |
| GitHub | Release estable publicada, cinco assets verificados. Consulta, descarga, comprobación de certificado, autorización de origen en el emulador e instalación con el instalador del sistema: correctas en API 29. Se conservó la playlist de prueba. Pruebas de rechazo de downgrade, ABI/API/certificado incompatible, origen ajeno y APK alterado/incompleto. Capturas/árboles `output/android-screens/github-*`. |

Los ensayos de sincronización usan exclusivamente la fixture aislada `scripts/android-sync-host.ts`; no se añadieron canciones ficticias a la biblioteca instalada. Las pruebas locales Android emplean archivos sintéticos de ocho segundos, no audio distribuido dentro del APK de producción.

## Incidencias resueltas durante la verificación

- El DNS que tomó inicialmente el emulador no resolvía `www.youtube.com`. Se reiniciaron los emuladores de prueba con un DNS explícito; la aplicación no impone uno.
- Se separó el origen de red de DownloadManager del caché de reproducción. El streaming solo lee descargas explícitas y no las crea.
- Las pruebas Compose de API 37 encontraron la reflexión antigua de `InputManager` en Espresso transitivo. Se fijó Espresso estable 3.7.0 y ambas pruebas pasaron.
- El servicio de inspección de Android CLI puede retener UiAutomation. `test-android.ps1` lo detiene antes de iniciar el runner. La repetición de la prueba offline pasó.
- La descarga real de GitHub detectó que Android 10 no recogía el certificado del archivo con solo `GET_SIGNING_CERTIFICATES`. Se solicitan ambos flags y se sigue comparando `SigningInfo`. La prueba instrumentada descarga el APK publicado, verifica hash, versión, SDK y certificado contra la instalación de producción. La limitación está presente en [PackageManager de Android 10](https://raw.githubusercontent.com/aosp-mirror/platform_frameworks_base/android10-release/core/java/android/content/pm/PackageManager.java).
- Un primer empaquetado de Windows encontró un directorio `refint` inexistente; no se reprodujo al repetir la publicación. Otro primer arranque excedió el plazo del instalador y se revirtió. La transacción posterior tiene `startup.json` y `success.json` correctos; se verificaron compilación instalada y conservación íntegra de biblioteca. No se atribuye una causa al timeout sin evidencia adicional.

## Pendiente de aceptación

- Teléfono ARM64 físico: 45 minutos de audio, Bluetooth, llamadas/interrupciones, cambios de red, batería y restricciones reales del fabricante.
- Reproducción con el PC físicamente apagado en un teléfono. El emulador demuestra acceso directo al proveedor, pero se ejecuta en este PC.
- Reanudar una descarga parcial a través de un reinicio completo del dispositivo y cambios reales de recurso/red; la persistencia y la comprobación de identidad están implementadas, pero este escenario físico completo todavía no se certifica.
- TalkBack físico, Atrás predictivo mediante gestos y disponibilidad real de portadas animadas para distintos álbumes.

Consulta [arquitectura y distribución](android-native.md) para reproducir compilaciones y preparar las siguientes releases. Estas pruebas no acreditan que YouTube mantenga su API privada o la disponibilidad futura de una canción.

## Rediseño visual (17 de noviembre de 2026, noche)

Rediseño de la interfaz Android y portadas animadas, descrito en [Openfy nativo para Android](android-native.md#interfaz). Commits locales `04640fa`, `9bb0f80`, `bc236c3` y `b851709` sobre la base `e411245`, sin publicar.

APK de producción: `output/android/0.5.3-1794978869-release-a4deb691/Openfy-0.5.3-1794978869-release.apk`.

- Versión **0.5.3+1794978869**, `app.openfy.android`, Android 10+, ARM64 y x86_64; **8 053 225 bytes**.
- SHA-256 `e86b953a22378b6f6ba60811b47b4f6c3127ee3c9e4cf52cbfeac8fd2ad2cef8`.
- Firma APK v2 verificada, con el mismo certificado `6f57ea7b…69da`, así que se instala sobre la versión anterior conservando datos.
- Empaquetado con `-SkipTests` porque las comprobaciones se ejecutaron justo antes con `test-android.ps1`.

| Área | Evidencia y resultado |
|---|---|
| JVM | 20 pruebas correctas: contratos (escucha, letras, portadas, iluminación), modelo del inicio, lector del export de Spotify, actualizaciones y búsqueda. |
| Instrumentadas API 37 | `test-android.ps1 -Serial emulator-5554`: 14 pruebas correctas, incluidas `UiSmokeTest`, `NativeSmokeTest` y `ProviderThreadingTest`. Las de sincronización, GitHub y diseño se omiten sin sus argumentos. |
| Lint | 0 errores, 37 advertencias (antes 30). |
| Vitest | 250 casos, incluidos los contratos nuevos de portadas y la coincidencia de Spotify. `motion-art.test.ts` falló de forma intermitente una vez de cuatro con «Motion storage», un error de escritura de archivos temporales del servidor; las otras tres ejecuciones pasaron. El código de ese test y de la caché del servidor no cambió. |
| Revisión visual | `DesignQaTest` sobre una copia consistente de la biblioteca real (560 canciones, 502 favoritas, una playlist, historial real), servida por `scripts/android-design-host.ts`. Cinco rondas de capturas en API 37 y dos en API 29 (respaldo de iluminación sin AGSL), en `output/android-design/`. La copia se borró al terminar. |
| Portadas animadas | `music.apple.com/us/browse` redirige a `/us/new`; con las redirecciones Apple-only, «Un Verano Sin Ti» resuelve 1080 × 1080. `c2.goldfish.h264.decoder` falla con los streams de Apple; el respaldo a `c2.android.avc.decoder` reproduce el vídeo y la cabecera del álbum cambió 121 679 píxeles en 0,7 s. |
| Arranque | `DesignQaTest#playbackLatency`: la primera canción tras un arranque en frío tarda unos 22 s en el emulador; las siguientes, entre 1,5 y 3 s. El tiempo está en la primera resolución de YouTube; evaluar antes el paquete del proveedor no lo redujo de forma apreciable. |

Pendiente de aceptación:

- **Teléfono físico:** portadas animadas con el decodificador por hardware, latencia de la primera canción, contraste del reproductor con portadas claras y gestos del minirreproductor.
- **Spotify:** importación con un export real de la cuenta.
- **Pantalla de bloqueo:** prototipo del fondo animado, validado abajo en el emulador.

## Fondo animado de Openfy (18 de noviembre de 2026)

Prototipo descrito en [Pantalla de bloqueo animada](android-lock-screen.md#prototipo-fondo-animado-de-openfy). Cambios locales sin commit. Verificado con el paquete debug `app.openfy.android.debug` en `emulator-5556` (API 37, x86_64) y, para el respaldo sin AGSL, en `emulator-5554` (API 29), con datos de prueba sintéticos.

| Área | Evidencia y resultado |
|---|---|
| JVM | 24 pruebas correctas; 4 nuevas en `WallpaperPolicyTest` (destino, versión de pantalla y modo de dibujo). |
| Instrumentadas | `test-android.ps1` con el código final: OK (16 tests) en `emulator-5556` (API 37) y OK (16 tests) en `emulator-5554` (API 29). `WallpaperSmokeTest` comprueba que el sistema lee el servicio como fondo animado (etiqueta, miniatura y permiso `BIND_WALLPAPER`). `WallpaperQaTest` se omite sin su argumento. |
| Lint | 0 errores y 37 advertencias, las mismas que antes del cambio. |
| Selector del sistema | `ACTION_CHANGE_LIVE_WALLPAPER` abre `com.android.wallpaper.livepicker` con «Fondo animado de Openfy» ya elegido. «Set wallpaper» ofrece «Home screen», «Lock screen» y «Home screen and lock screen». Con «ambos» queda un motor con `target=BOTH`. Al elegir después solo el bloqueo hay dos motores, `HOME` y `LOCK`, y el de inicio cambia de destino por `onWallpaperFlagsChanged`. «Wallpaper & style» de Google muestra las dos versiones: la portada completa bajo el reloj en el bloqueo y la versión atenuada en el inicio. |
| Ajustes | La sección muestra la vista previa con la portada que suena, el estado «Activo en el bloqueo y el inicio» (leído al volver del selector) y «Cambiar en el sistema», que abre el selector; «Atrás» vuelve a Openfy. |
| Android 16+ | El selector AOSP no llama a `onApplyWallpaper`: el registro del servicio quedó en «none» y los motores, con `described=null`. La vía de `WallpaperDescription` no se pudo ejercitar en el emulador; el destino salió de `getWallpaperFlags()`. |
| Animación | Inicio con música: modo `AMBIENT`, 154 fotogramas en unos 5 s (unos 30 FPS). Pantalla apagada: `IDLE` y el contador quieto (537 → 537). En pausa: `STILL`, sin fotogramas nuevos. |
| Portada animada | `WallpaperQaTest -e wallpaperSeed motion` guarda un HLS sintético de 720 × 720 en la caché bajo una URL de Apple, sin red. La vista previa de bloqueo de «Wallpaper & style» pasó a `VIDEO`, con el vídeo a pantalla completa: 132 fotogramas decodificados al abrirla. En pausa el contador se quedó en 1035 con el decodificador retenido; al reanudar siguió (1127). El motor de inicio, oculto, quedó en `IDLE`. |
| API 29 | `Openfy_API29` (`emulator-5554`): el selector solo ofrece «Home screen» y «Home screen and lock screen», sin bloqueo solo. Con ambos, el motor usa el respaldo de dos capas (`shader=false`) con `HardwareRenderer`: `AMBIENT` con 111 fotogramas en unos 5 s mientras suena, y `STILL` con el contador quieto (160 → 160) en pausa. |
| Energía | Tres escenarios de 60 s con la batería simulada desconectada (`dumpsys battery unplug`); CPU del proceso leída de `/proc` (100 ticks = 1 s). Inicio visible y sonando: 14,3 s de CPU, 3,7 s en `RenderThread` y 1,95 s en el hilo principal, con 1831 fotogramas. Inicio visible en pausa: 0,18 s y ningún fotograma. Pantalla apagada y sonando: 7,5 s y ningún fotograma. En el emulador, el fondo cuesta unos 6,8 s de CPU por minuto mientras se ve y suena, y nada en pausa o con la pantalla apagada. `batterystats` se recogió en cada escenario, pero su CPU por uid no cuadra con `/proc` en el emulador (0,97 s con la pantalla apagada frente a 7,5 s), así que la referencia es `/proc`. Capturas en `output/android-wallpaper/`. |

Hallazgos:

- Los dos emuladores tienen desactivada la pantalla de bloqueo (`locksettings get-disabled` devuelve `true`). No se cambió ese ajuste, así que el motor compartido, que sigue al teclado para elegir versión, no se vio sobre un bloqueo real. La versión de bloqueo se comprobó en la vista previa de bloqueo del sistema, que ejecuta un motor real con `target=LOCK`.
- `am instrument`, y por tanto `test-android.ps1`, fuerza la detención del paquete, y Android restablece el fondo predeterminado (`mBindSource=SET_LIVE_TO_CLEAR`). Pasa con cualquier fondo animado: tras las pruebas hay que volver a elegirlo, y lo mismo si alguien fuerza la detención de Openfy.
- La canción que siembra `WallpaperQaTest` es otro `.m4a` local en los datos debug, y `NativeSmokeTest` tomaba la última canción local con esa extensión, así que falló una vez. Ahora filtra también por el título de su propio fixture.

Pendiente de aceptación en el teléfono físico: el selector del fabricante (si deja elegir solo el bloqueo), el cambio entre bloqueo e inicio con un bloqueo real, la batería con `batterystats` en uso normal y la portada animada con el decodificador por hardware.

## Fondo animado: siempre activo, niveles de FPS y reposo (13 de diciembre de 2026)

El motor anima mientras `PlaybackService` publica `active=true` (también en pausa, sin depender de «Movimiento ambiental», «Portadas animadas» ni del movimiento reducido), a 15/30/60 FPS según el ajuste nuevo del panel, y sin sesión activa dibuja una sola vez la imagen de reposo elegida por el usuario (o la base neutra). Verificado en `emulator-5554` (perfil Pixel 7 Pro, 1440 × 3120) con el paquete debug y datos sintéticos de `WallpaperQaTest -e wallpaperSeed motion`.

| Área | Evidencia y resultado |
|---|---|
| JVM | Suite completa del módulo: 250 pruebas, 0 fallos. `WallpaperPolicyTest` cubre la precedencia `IDLE > FALLBACK > VIDEO > AMBIENT > STILL`, el defecto `NORMAL` de `WallpaperFps.fromPref` y el recorte a pantalla completa de la imagen de reposo. `tests/unit/locale.test.ts`: 5/5. |
| Lint | `:app:lintDebug` sin errores. |
| Instrumentadas | `WallpaperSmokeTest`: OK con el paquete en `es-MX` (`cmd locale set-app-locales`). En `en-US` falla por la etiqueta en español que aserta el test, idéntico en un worktree limpio de `HEAD`. `UiSmokeTest` (2 pruebas) falla igual en la base limpia de este emulador (espera «Lila Clay» tras 5 s y el contenido «Mostrar letras» con la interfaz en inglés): preexistente, ajeno a este cambio. |
| Selector y panel | Fijado desde `com.android.wallpaper.livepicker` por taps: lista → vista previa → «Set wallpaper» → «Home screen and lock screen»; un motor con `target=BOTH`. El panel muestra los tres niveles; al elegir Fluidez aparece la advertencia de consumo y el `dumpsys` del motor refleja `fps=FLUID` al momento. |
| Pausa animada | Con la sesión restaurada en pausa: `mode=VIDEO`, `drawing=AMBIENT`, `decoderOwner=true`, `videoShowing=true`. Los contadores crecen sin sonar música (vídeo a su ritmo de fuente, ~31 fotogramas/s; la luz, según el nivel: Normal +126 fotogramas en ~6 s bajo la carga del emulador y Fluidez +235 tras corregir el intervalo, que quedaba por encima del periodo vsync real y saltaba frames alternos). |
| Imagen de reposo | Importada desde el selector de fotos del sistema a `files/wallpaper/fallback.jpg` (el panel pasa a «Tu imagen se muestra fija…» con «Cambiar imagen» y «Quitar»). Al deslizar la app fuera de recientes: `active=false`, `mode=FALLBACK`, `fallback=true`, `decoder=false` y los contadores idénticos entre dos `dumpsys` separados por 4 s (0 FPS reales). Una primera selección por error fue una captura de pantalla en negro y también se dibujó a pantalla completa, lo que confirmó la ruta de dibujo antes de elegir la foto correcta. |
| Arranque en frío | Tras reiniciar el AVD, el motor nace `active=false` y, al hacerse visible, `FALLBACK` con `fallback=true` y un solo fotograma por pantalla. Las capturas de este emulador devolvieron entonces un composite viejo de recientes, así que la confirmación visual de la foto en el bloqueo se deja para el teléfono físico. |

Pendiente en el teléfono físico: la batería por nivel con `batterystats`, el selector del fabricante y la captura del reposo sobre un bloqueo real.

## Fondo animado: imagen de reposo por pantalla (13 de diciembre de 2026)

Cada pantalla guarda su imagen de reposo (`files/wallpaper/fallback-lock.jpg` y `fallback-home.jpg`), con su fila en el panel («Pantalla de bloqueo» / «Pantalla de inicio», cada una con Elegir/Cambiar y Quitar). La imagen única anterior (`fallback.jpg`) vale para ambas hasta la primera importación o borrado por pantalla, que la materializa como archivo propio de la otra pantalla antes de borrar la compartida. Verificado en `emulator-5554` (Pixel 7 Pro, fondo fijado en ambas pantallas) con imágenes sintéticas: degradado rojo para el bloqueo y azul para el inicio.

| Área | Evidencia y resultado |
|---|---|
| JVM | Suite completa: 251 pruebas, 0 fallos. `WallpaperPolicyTest` cubre nombres por pantalla, precedencia del archivo propio sobre el compartido y que la imagen de una pantalla nunca se filtra a la otra. `:app:lintDebug`: 0 errores (106 advertencias preexistentes). `tests/unit/locale.test.ts`: 5/5. |
| Panel y migración | Con la imagen única anterior presente, ambas filas nacen con «Tu imagen se muestra fija…». Al importar la roja para el bloqueo: `fallback-lock.jpg` nuevo y `fallback-home.jpg` con el hash SHA-256 idéntico al de la antigua `fallback.jpg` (la compartida desaparece). Al importar la azul para el inicio, el archivo de bloqueo no cambia de hash. |
| Cada pantalla su imagen | Sin sesión activa (`screen=LOCK` al bloquear, `screen=HOME` al desbloquear, motor `BOTH`): el bloqueo muestra la roja sin atenuar (muestras R163/G3/B5 arriba, R194/G24/B36 abajo) y el inicio la azul con el velo del 45 % (B113 arriba, B90 abajo, los valores del degradado multiplicados por 0,55). `dumpsys`: `mode=FALLBACK`, `fallbackLock=true`, `fallbackHome=true` y contadores congelados entre lecturas (0 FPS). |
| Quitar una pantalla | «Quitar» en inicio borra solo `fallback-home.jpg` (el hash de `fallback-lock.jpg` intacto) y su fila pasa a «Sin imagen elegida…». El inicio vuelve a la base neutra (muestras grises R14) con `fallbackHome=false`, mientras el bloqueo sigue mostrando la roja. |
| Diagnóstico | El volcado del motor suma `fallbackLock=`/`fallbackHome=` (existencia resuelta por pantalla, incluida la compartida heredada) junto al `fallback=` de la pantalla actual. |

Nota de método (recogida en [Emuladores Android](android-emulators.md#capturas-de-pantalla)): las capturas para probar este selector se guardan y extraen desde `/data/local/tmp/`; guardarlas en `/sdcard` las indexa MediaStore como fotos recientes y contaminan el selector (la propia captura aparece primera y desplaza las miniaturas), hasta el punto de importar por error la captura del selector en lugar de la foto elegida.

## Fondo animado: previsualización de la imagen elegida y destino único (13 de diciembre de 2026)

Cada fila de «Imagen de reposo» muestra ahora una miniatura con forma de teléfono de la imagen elegida para esa pantalla (recortada a pantalla completa; marco neutro si no hay ninguna), como la vista previa animada superior pero estática. Además se corrigió el destino único: el motor usaba el destino solo para elegir la versión (completa/atenuada) y animaba en cualquier pantalla donde el sistema lo mostrara. Ahora un destino único solo anima en su pantalla (`onTarget` en el `dumpsys`; la vista previa del selector está exenta), y el panel avisa cuando está en ambas de que el selector del sistema solo asigna la pantalla elegida —si ya estaba en ambas, la otra conserva Openfy hasta asignarla a otro fondo—.

| Área | Evidencia y resultado |
|---|---|
| JVM | Suite completa: 252 pruebas, 0 fallos (1 nueva en `WallpaperPolicyTest`: matriz de `allowsScreen` y `IDLE` fuera de destino, también sin sesión). `:app:lintDebug` sin errores. `tests/unit/locale.test.ts`: 5/5. `WallpaperSmokeTest` instrumentado: OK (1 prueba) en `emulator-5554`. |
| Reproducción del bug | En el emulador, con Openfy en ambos slots, «Set wallpaper → Home screen» no tocó el slot de bloqueo (`dumpsys wallpaper`: sistema `id=28 mWhich=1`, bloqueo `id=27 mWhich=2`, ambos con el componente de Openfy): el diálogo solo asigna la pantalla elegida. A eso se sumaba que el motor con destino único no tenía compuerta por pantalla real. |
| Previsualización | Panel en `emulator-5554`: bloqueo con marco neutro («Sin imagen elegida…») e inicio con la miniatura azul elegida. Al cambiar la imagen de inicio por la roja (selector de fotos, estado ya «con imagen»): el archivo pasa del hash azul al rojo y la miniatura se actualiza en sitio sin reabrir el panel. Al elegir la azul para bloqueo por primera vez, su miniatura aparece y la de inicio no cambia (hashes por pantalla intactos). |
| Destino | El panel muestra el aviso bajo «Activo en el bloqueo y el inicio» solo en ese estado. `dumpsys` del motor suma `onTarget=`: con el dispositivo desbloqueado, el motor `LOCK` declara `onTarget=false` (quieto) y el `HOME`, `onTarget=true`. |

Pendiente en el teléfono físico: el destino único con el selector del fabricante (un motor de un solo destino reutilizado por el sistema en la otra pantalla debe quedarse quieto allí) y confirmar que la guía del panel («asigna la otra pantalla a otro fondo») se entiende en ese selector.

## Fondo animado: deslizar la app sonando también la cierra (13 de diciembre de 2026)

Hasta aquí, quitar la app de recientes solo la cerraba si la canción estaba en pausa (`onTaskRemoved` exigía `!playWhenReady`); sonando, el servicio seguía vivo y el fondo animaba. Como el swipe es el gesto con el que se cierran las apps, `onTaskRemoved` ahora detiene el servicio siempre: al cerrar sonando, la reproducción se detiene igual que en pausa y el fondo pasa a su imagen de reposo. Para seguir escuchando fuera de la app hay que no quitarla de recientes (inicio, bloqueo o tarjeta multimedia). Lo cubre `PlaybackTaskRemovedSourceTest` (el `stopSelf()` de `onTaskRemoved` ya no lleva puerta de reproducción).

| Área | Evidencia y resultado |
|---|---|
| JVM | Suite completa: 253 pruebas, 0 fallos (1 nueva de contrato sobre `onTaskRemoved`). `:app:lintDebug` sin errores. |
| Emulador | En `emulator-5554`, con «MIÉNTELE» sonando (mini-reproductor en «Pausar») y el motor de inicio en `VIDEO` con los fotogramas subiendo (1250 → 1496 entre dos `dumpsys`), al quitar la app de recientes con el swipe: `active=false`, `mode=FALLBACK`, `decoder=false`, sin sesión en `dumpsys media_session` (0) y fotogramas congelados en 2512 entre dos lecturas separadas por 4 s. Al reabrir, la cola se restaura en pausa desde el snapshot («MIÉNTELE» con «Reproducir») y el fondo vuelve a `active=true`. |

Pendiente en el teléfono físico: repetir el gesto sonando allí (el selector de recientes es del fabricante) y confirmar que el comportamiento se entiende igual.

## Sincronización por palabra con LRCLIB `lyricsfile` — Fase 2 (25 de noviembre de 2026)

Implementación nativa en Android de *Lyricsfile 1.0* (`snakeyaml-engine` 2.9), campo `LyricsWord.end`, contrato compartido `activeLyricsWord`, migración Room `v2 → v3` (`LyricsRow.format`), recacheo `format = 2 → 3` y recuperación automática de red en `OpenfyViewModel` y `FullPlayer` (`LyricVerse`). Cambios locales en el worktree `feat/lyricsfile-word-sync`.

| Área | Evidencia y resultado |
|---|---|
| Contratos y JVM | `:app:testDebugUnitTest` — **60 pruebas** en 14 suites aprobadas (0 fallos, 0 omitidas), incluyendo `ContractTests` (9 pruebas: `parse`, `lyricsfile`, `active` con `word.end`, rechazo de claves duplicadas, alias de colección/escalar, tags custom, multi-documento y tamaño > 1 000 000) y `LyricsRepositoryTest` (4 pruebas: `hasWordSync`, preservación offline y ante fallos/404, actualización `format = 2 → 3`, cooldown 429/503 con `Retry-After` y deduplicación concurrente). |
| Lint | `:app:lintDebug` — 0 errores; 56 advertencias (solo avisos de versiones disponibles en `libs.versions.toml` para las dependencias añadidas, 0 advertencias nuevas en código Kotlin). |
| Migración Room `v2 → v3` | Esquema `android/app/schemas/app.openfy.android.data.LibraryDatabase/3.json` generado por KSP. `DatabaseMigrationTest` validado con `MigrationTestHelper` sobre `2.json → 3.json` en API 29 (`Openfy_API29`) y API 37 (`Pixel_7_Pro`), conservando filas previas de `lyrics` con `format = 2`. |
| Pruebas en emulador (API 29 y API 37) | `DatabaseMigrationTest` + `LyricsPhase2UiTest` (con `-e phase2LiveQa true`): **3/3 aprobadas** tanto en `Openfy_API29` (`emulator-5554`, API 29) como en `Pixel_7_Pro` (`emulator-5558`, API 37). Verificado: barrido horizontal palabra por palabra a `1600 ms` y pausa respetando `word.end` a `2050 ms` sin botón «Reintentar»; corte real de red (`svc wifi disable` / `svc data disable`) mostrando error + «Reintentar» seguido de carga automática de *Blinding Lights* (`The Weeknd`, `hasWordSync: true`) desde `https://lrclib.net/api/get` al reactivar red (`svc wifi enable` / `svc data enable`), desapareciendo «Reintentar»; actualización única `format = 2 → 3` sin reconsultas al reabrir. |
| Suite `test-android.ps1` (API 29) | `scripts/test-android.ps1 -Serial emulator-5554`: 20/23 pruebas aprobadas (`DatabaseMigrationTest`, `LyricsPhase2UiTest`, `NativeSmokeTest`, `ProviderThreadingTest`, `UiSmokeTest`). 3 fallos preexistentes por idioma del sistema en inglés (`en-US`) en el AVD (`WallpaperSmokeTest` y `ArtistExitQaTest`, que esperan etiquetas en español). Informe: `output/android-tests/emulator-5554-1795616553.txt`. |
| Capturas revisadas | `output/android-shots/phase2-lyrics-error.png`, `output/android-shots/phase2-lyrics-word-sync.png`, `output/android-shots/phase2-lyrics-word-end-gap.png`, `output/android-shots/phase2-live-offline-error.png`, `output/android-shots/phase2-live-recovered-wordsync.png`, `output/android-shots/api37-phase2-word-sync.png`, `output/android-shots/api37-phase2-live-recovered.png`. |

Pendiente de aceptación en teléfono físico ARM64: validar cambios reales de red celular/Wi-Fi fuera del emulador y reproducción prolongada con letras sincronizadas por palabra.

## Experiencia de uso igualada con iOS (24 de diciembre de 2026)

| Comprobación | Resultado |
|---|---|
| Unitarias y lint | `:app:testDebugUnitTest :app:lintDebug`: pasan |
| Instrumentadas (`Pixel_7_Pro`, paquete en `es-MX`) | 59 de 59. Las etiquetas de los tests siguen ahora el catálogo común («Abrir reproductor ampliado», «Limpiar búsqueda», «Mover …») |
| Revisión en pantalla | Clásico en inglés: Inicio, Biblioteca, Descargas, Más reproducidas, cola, filtros, menú de canción y avisos. Clay en español: Biblioteca y filtros |

Sin comprobar: «Más reproducidas» por artista y álbum con historial real, y las pantallas nuevas en Glass, Minimal y Material.

## Consumo en reposo, segundo plano y primer plano (1 de enero de 2027)

Medido en `Pixel_7_Pro` (API 37, GPU NVIDIA) con la compilación debug, 519 canciones sintéticas y un AAC local de 15 minutos, sin efectos ni transiciones. Las dos versiones se instalaron una tras otra en la misma sesión. Cada celda muestra dos rondas, salvo donde se indica. CPU en % de un núcleo, sumando los hilos de la app.

| Estado | CPU antes | CPU después | Despertares/s antes | Despertares/s después |
|---|---|---|---|---|
| Pantalla apagada, sonando | 7,35 / 10,05 | 3,98 / 3,18 | 461 / 467 | 353 / 350 |
| Pantalla apagada, en pausa | 0,24 / 0,24 | 0,05 / 0,00 | 12,1 / 11,9 | 1,6 / 1,6 |
| Segundo plano, sonando | 7,79 / 8,81 | 3,41 / 3,35 | 469 / 473 | 358 / 364 |
| Inicio visible, sonando (una ronda) | 9,36 | 6,03 | 510 | 403 |
| Reproductor completo, sonando (una ronda) | 26,81 | 23,80 | 781 | 770 |
| Reproductor completo, en pausa (una ronda) | 0,44 | 0,31 | 16,2 | 7,7 |

- **Fotogramas del reproductor completo:** en siete aperturas de 5 s, antes se dibujaron entre 161 y 302 según coincidieran o no las animaciones. Ahora, entre 160 y 162. La fila de CPU corresponde a una apertura en la que la versión anterior también coincidió en unos 32 FPS, así que no recoge esa mejora.
- **Bloqueos:** con un archivo local sonando desaparece el de Wi-Fi. Los análisis de volumen y Mixup ya no retienen la CPU durante la reproducción.
- **Sin medir:** streaming de YouTube, letras animadas, vídeos, sincronización con un PC real y batería de un teléfono físico.

Pruebas de este cambio:

- **Unitarias y lint:** 391 de 391 y ningún error de lint.
- **API 37:** 63 de 67 en la pasada completa, hecha con una compilación anterior a la final y con datos de medición aún en el emulador. Con la compilación final y un emulador limpio se repitieron las cuatro clases con fallos: `CarPlaybackTest` y `NextRoundUiTest` pasan.
- **API 29:** 61 de 67 con la compilación final.
- **Fallos que ya existían:** la versión anterior al cambio falla igual en `ArtistExitQaTest` (dos pruebas) y `LyricsPhase2UiTest.wordSyncedLyricsAndErrorRecoveryUpdateRetryButton`, en las dos API. En API 29 también falla en `QueueReorderUiTest.dragHandleMovesUpcomingTrack` y `UiSmokeTest.nativeNavigationSettingsAndPlaylistCreation`, donde el emulador no entrega los toques.
- **Mezcla a tempo en API 29:** `MixPlaybackTest.beatmatchEndsOnTheBeatWithTwoRealDecks` es inestable en este emulador. En tres rondas alternas, la versión anterior falló las tres (desfases de hasta 122 ms, con un límite de 40) y la nueva una (hasta 78 ms). Esas rondas no bastaban: en API 37 se confirmó después una regresión, descrita en el punto siguiente.
- **Mezcla a tempo en API 37:** la planificación dinámica sí la empeoraba, porque el reproductor solo actualiza su posición al despertar. En tres rondas alternas, el desfase inicial pasó de 4 a 25 ms a entre 24 y 179 ms, y la prueba falló dos veces. Ahora el bucle vuelve a 10 ms desde la precarga hasta el final de la mezcla. En otras tres rondas alternas pasó las tres, con 0 a 33 ms tras la corrección, y la versión anterior pasó dos, con 2 a 46 ms. El ahorro se mantiene fuera de las mezclas. El consumo con Automix activo no se ha medido. Falta comprobarlo de oído en un teléfono físico.

## Amigos nativo (1 de enero de 2027)

Medido en `Pixel_7_Pro` (API 37) con la compilación debug, el servicio social local y una cuenta ficticia. La versión anterior, con la vista web permanente, se actualizó en el mismo emulador. CPU en % de un núcleo. La memoria es PSS y suma la app y el proceso del navegador.

| Estado | CPU antes | CPU después | Memoria antes | Memoria después |
|---|---|---|---|---|
| Inicio, Amigos cerrado | 2,75 | 0,16 | 287 MB (211 + 76) | 154 MB |
| Panel abierto | 0,24 | 0,00 | 305 MB (221 + 84) | 162 MB |
| Perfil con banner generado en movimiento | 41,83 | 22,65 | 314 MB (223 + 91) | 166 MB |
| Segundo plano | 0,41 | 0,08 | 310 MB (221 + 89) | 165 MB |

- **Alcance:** cada columna es una sola ronda. La de «después» corresponde al segundo arranque. En el primero, que traslada la sesión anterior, la memoria fue de 236 a 242 MB y la CPU casi igual.
- **Navegador:** sin un formulario abierto no queda ningún proceso de WebView. Durante los formularios vuelve a existir y no se ha medido.
- **Migración:** la cuenta iniciada en la versión anterior siguió abierta al actualizar sin reinstalar.
- **Canción de perfil:** un fragmento real de YouTube sonó en el emulador. Una canción inexistente muestra el aviso «No se pudo escuchar el fragmento».
- **Sin medir:** batería, Bluetooth de Conectar cerca y un teléfono físico.

Pruebas de este cambio:

- **Recorrido nativo:** `SocialDeviceTest` pasa 2 de 2 en API 37 y en API 29. Usa movimiento reducido: con el equipo cargado, el banner animado impedía que Compose quedara inactivo y la prueba agotaba la espera.
- **Sesión compartida:** `scripts/test-android-social.mjs` y `scripts/test-windows-social.mjs` pasan con el código final.
- **Batería completa en API 37:** 68 pruebas. Fallaron las tres conocidas de `ArtistExitQaTest` y `LyricsPhase2UiTest`, y `UiSmokeTest.nativeNavigationSettingsAndPlaylistCreation`, que exige una playlist previa y falla igual con la versión anterior. También la mezcla a tempo y `SocialDeviceTest`, ambas corregidas y repetidas con éxito por separado.
- **Batería completa en API 29:** no terminó. El controlador gráfico del emulador cerró la app en `UiSmokeTest`, 80 segundos después de cerrar también el lanzador de Google con el mismo error. Las clases pendientes se repitieron después con el código final: `UiSmokeTest` y `SocialDeviceTest` pasan. `CarPlaybackTest` falla si se ejecuta detrás de una prueba que deja una canción sonando, porque exige empezar en silencio. En solitario pasa 4 de 4 veces, igual que la versión anterior.
- **Web:** `tests/e2e/social.spec.ts` pasa 52 de 52, 26 en Chromium y 26 en WebKit móvil. Las 1856 pruebas de Vitest pasan.
