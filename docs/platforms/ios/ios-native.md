# Openfy en iOS nativo

> **Categoría:** Plataforma · iOS | **Plataformas:** iOS | **Tipo:** Arquitectura y guía | **Estado:** Amigos nativo implementado (pruebas correctas en simulador, pendiente de medir en un iPhone) · Vigente para 1.0.0 pre-release (servidor de eventos activo en el piloto) con Escenas, fragmentos de perfil y playlists por versión | **Código:** `ios/`, `scripts/build-ios-provider.mjs`, `ios/scripts/source-entry.mjs`, `site/scripts/build-altstore-source.mjs`, `.github/workflows/ios.yml`

El flujo pasa `OPENFY_VERSION`, `OPENFY_STAGE` y `OPENFY_CHANNEL` desde `package.json` al simulador y al IPA. Comprueba `OpenfyStage` y `OpenfyChannel` en Info.plist. El buscador filtra por canal y mantiene cachés separadas. Consulta los [canales de actualización](../../system/release-channels.md).

Openfy para iOS es una aplicación nativa en Swift y SwiftUI para iPhone (`app.openfy.ios`, iOS 17 o posterior, solo familia iPhone, con soporte de Liquid Glass del sistema desde iOS 26). Funciona de manera independiente sin el PC: busca canciones, artistas y álbumes en YouTube Music con sugerencias y búsquedas recientes, mantiene biblioteca local con favoritas, listas, descargas sin conexión e importación de archivos, muestra letras sincronizadas, ofrece los cuatro temas Colorful y la pantalla de Inicio, se vincula con Openfy en Windows por la red local, importa desde Spotify, incluye ecualizador de 10 bandas con normalización de volumen («Ajustar volumen») y mezcla pistas con Mixup (fundido y AutoMix), manteniendo la reproducción con la pantalla bloqueada y controles del sistema (pantalla de bloqueo, Centro de control, AirPlay, audífonos e interrupciones por llamada).

El [estudio de Escenas](../../general/big-picture.md#integración-con-ios-y-android) se abre desde Reproducción y apariencia y desde Big Picture. Usa un `WKWebView` con acceso al directorio local `scenes-player` y preferencias en `UserDefaults`. Antes de generar el proyecto con XcodeGen ejecuta `node scripts/build-scenes-player.mjs ios/build/scenes-player --mobile` en la raíz del repositorio con las dependencias de npm instaladas. `ios/project.yml` conserva el directorio completo como recurso. El flujo de GitHub Actions genera el paquete en las tareas de pruebas, capturas e IPA. Una ejecución manual sin etiqueta con `publish=false` y `screenshots=false` ejecuta las pruebas y exporta solo las capturas del estudio en `estudio-ios`. La aplicación activa la alternativa si el estudio tarda más de 15 segundos en responder. La prueba de integración permite hasta 75 segundos para el arranque en frío de WebKit en el simulador. Antes de las capturas comprueba el primer fotograma WebGL de Galaxia espiral en 3D en la vista previa y en el reproductor, además de la decodificación de las tres miniaturas de Nebulosa y las nueve del selector.

El reproductor incluye [vídeos musicales](#vídeos-musicales) desde la canción, Buscar y la página del artista. El resumen anual («Tu resumen») usa `WKWebView` + `WKURLSchemeHandler` (`openfy-recap://app/`, `ios/build/recap-player/`) con el motor compartido `recap-player/` (`RecapBridge.swift`, `RecapSchemeHandler.swift`, `RecapWebView.swift` y `RecapStoryView.swift`; compilado y probado en CI, con la validación en iPhone físico pendiente; ver [Tu resumen](../../system/recap.md)).

## Amigos

[Openfy Social](../../system/social.md) no mantiene ningún navegador abierto. La sesión, la lista, la búsqueda, las relaciones, los perfiles, los diez [formularios](../../system/social.md#formularios-nativos) y el resumen de Inicio son nativos.

| Pieza | Función |
|---|---|
| `Social/SocialSession.swift` | Dueño único de la sesión. Lo crea `AppServices`, así que vive aunque no haya ventana, por ejemplo al empezar desde CarPlay. |
| `Social/SocialRuntime.swift` | Ejecuta `social/ios/session.ts` en JavaScriptCore, en su propio hilo. Aporta criptografía, temporizadores, peticiones y el canal de eventos. |
| `Social/FriendsStore.swift` | Registros protegidos en `Application Support/friends`. |
| `Social/SocialPanel.swift`, `FriendsPeople.swift`, `FriendProfile.swift`, `FriendsUI.swift` | Vistas de SwiftUI. |
| `Social/FriendsForms.swift`, `FriendsFormMedia.swift` | Controles de los formularios, compartidos con el Mac. |
| `Social/FriendsPage.swift` | Página que no se muestra y traslada una sola vez los registros anteriores. |
| `Social/ProfileClip.swift` | Fragmento de la canción de perfil. |

**Motor.** `social/ios/session.ts` reutiliza la sesión compartida `social/windows/session.ts` y las funciones del host de `social/android/platform.js`. JavaScript nunca espera dentro del motor. Cada mensaje, respuesta o temporizador despierta el hilo para un turno corto y no hay sondeo HTTP. Solo se admite HTTPS y WSS (HTTP a `127.0.0.1` en compilaciones de depuración), sin redirecciones, cookies ni caché y con un máximo de 16 MiB por respuesta. Los mensajes, las direcciones y los registros nunca se escriben en el diagnóstico.

**Registros protegidos.** Cada registro usa AES-GCM ligado a su nombre, un archivo con el SHA-256 de ese nombre y escritura atómica. La clave está en el llavero, solo en este dispositivo. Se conservan como máximo 70 imágenes. La carpeta queda fuera de las copias de seguridad. Si el llavero no tiene la clave, los registros anteriores no se pueden abrir y hay que iniciar sesión otra vez.

**Migración.** Las versiones anteriores guardaban la sesión en IndexedDB, dentro del panel web. La primera vez que se abre la app con una cuenta, una página temporal lee esos registros con la misma clave del llavero y los pasa al almacén nativo. Los originales se borran después de guardar todos. Si algo falla o tarda más de 30 segundos, se conservan y Amigos ofrece **Reintentar**.

**Pantalla.** El panel lateral mide hasta 408 puntos. El perfil o el formulario que hay debajo sigue montado con su desplazamiento y su borrador. Los perfiles aplican su paleta y el panel lateral la hereda. Los cuatro temas usan la forma y el relieve de la app. El banner generado se anima con Core Animation. El banner subido conserva los fotogramas comprimidos y decodifica uno cada vez. Ambos se pausan fuera de la vista, en segundo plano y con Reducir movimiento hasta que la persona pulse reproducir. Los textos de Amigos están en español en todas las plataformas.

La leyenda de la sesión privada no menciona Discord en los móviles: «Tu actividad está oculta en todos los equipos. El historial personal sigue activo.» El aviso de un cambio pendiente de conexión no cambia.

**Canción de perfil.** Un AVPlayer independiente empieza en el segundo elegido y se detiene a los 30 s con `forwardPlaybackEndTime`. Aprovecha la descarga disponible y conserva la cola. Mientras se mueve el bloque, el fragmento espera. El contador usa el reloj de AVPlayer.

**Segundo plano.** iOS puede suspender la conexión. Al volver se comprueban las versiones y la audiencia antes de mostrar contenido compartido. Al salir de Conectar cerca se detienen el anuncio y la exploración de Bluetooth. Consulta [Eventos y presencia](../../system/social.md#eventos-y-presencia).

Antes de XcodeGen hay que ejecutar `node scripts/build-social.mjs ios/build/social`, que genera `session.js` y la página que traslada los registros anteriores. `OPENFY_SOCIAL_ORIGIN` fija el origen HTTPS. Sin ese ajuste se usa el oficial. `FriendsTests` comprueba el modelo, el almacén, el motor, la migración y, con `OPENFY_SOCIAL_LOOPBACK`, el recorrido completo contra el servidor aislado del workflow. `SocialTests` comprueba el contrato compartido.

## Consumo en segundo plano

Estos cambios no alteran lo que se ve ni lo que se oye. Falta medirlos en un iPhone.

| Cambio | Trabajo que evita |
|---|---|
| `AudioEffectsTap` deja pasar el búfer cuando el ecualizador, la normalización y el limitador están en reposo | Diez filtros, el FIR y el limitador por cada muestra. Las transiciones mantienen el tap en todas las canciones |
| El medidor de nivel se detiene si nadie ha leído los valores pendientes | Calcular la energía de cada muestra |
| Los análisis de volumen y de Mixup esperan con pausas de 15 s y tolerancia de 10 s | Despertar cada segundo (volumen) o cada 5 s (Mixup) mientras suena música |
| Mientras suena la misma cola solo se guarda la posición | Codificar la cola completa cada 10 s |
| Letras, escena del cruce y Big Picture se pausan en segundo plano | Actualizaciones de `TimelineView` y tareas de la letra sin pantalla |
| Amigos sin navegador permanente | Los procesos de WebKit de una página siempre abierta |

El observador de posición de 0,5 s continúa en segundo plano porque alimenta la telemetría de escucha, el aviso de fin de canción y las transiciones. Cambiar su cadencia afecta a la regla compartida de escucha y requiere una decisión para todas las plataformas.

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

### Espaciado en artista, álbum y Descargas

En el perfil del artista, cada título de sección visible deja **28 pt** por encima, igual que en Inicio. Los títulos, las tarjetas y las portadas de canciones populares empiezan a **20 pt** del borde. Las canciones conservan su propia fila para los gestos laterales. Si no hay vídeos, el carrusel desaparece sin dejar un hueco antes de «Fans también escuchan».

En los álbumes del catálogo, los créditos se centran por filas bajo el título. Cada artista conserva su enlace si tiene identificador y un área táctil mínima de 44 × 44 pt. Los nombres pasan a otra fila si no caben juntos y pueden ocupar varias líneas. El título aparece en la barra solo cuando el título grande sale por arriba. Al deslizar para volver, el título compacto se oculta para dejar libre el botón de opciones y se recupera si se cancela el gesto.

En Descargas, la fila de acciones de la cola deja **12 pt** arriba y abajo dentro del desplazamiento horizontal para que se vean completas las sombras de los botones.

### Vídeos musicales

Al tocar **Cambiar a vídeo**, `MusicVideoPlayer` elige la grabación. Si el vídeo tiene un identificador diferente, `PlaybackController` sustituye el audio en el reproductor activo y convierte la posición según las dos duraciones. Al volver a la canción repite la conversión en sentido inverso. Un vídeo oficial abierto desde Buscar o desde el artista ya usa su propio audio. Esas entradas abren la lista de vídeos desde la tarjeta elegida.

- La cola, las favoritas y la sesión de escucha pertenecen a la canción. La duración, la normalización, la barra de progreso y los controles del sistema corresponden a la grabación que suena. Los subtítulos y la posición que se guarda para el próximo arranque se expresan en tiempo de canción.
- `MusicVideoRenderer` reproduce la imagen H.264 sin sonido. Comprueba cada 250 ms que su identificador coincida con el del audio y corrige el desfase con el reloj de AVPlayer. Al plegar el reproductor o bloquear el teléfono se libera la imagen. Al volver se usa la posición actual del audio.
- El modo se mantiene al avanzar por la cola. Mientras está activo no se mezclan pistas. Si el emparejamiento automático llega a los 5 segundos o después, se conserva la canción sin mostrar la imagen de otra grabación. La selección manual permite cambiar en cualquier momento.
- La cola se despliega debajo del vídeo. Las tarjetas se resuelven al aparecer y usan el estado de `music-video-contract.json`. El desplazamiento y las columnas siguen `video-scroll-contract.json`.
- iOS conserva el consentimiento para datos móviles y respeta el modo de datos reducidos. La imagen usa hasta 1080p en wifi y 360p en redes móviles autorizadas o al reintentar. Si el clip falla definitivamente, se recupera la canción en la posición proporcional y se conserva la pausa. El botón **Reintentar** permite volver a probar ese clip.

Las pruebas de `MusicVideoContractTests.swift` usan AAC local y un MP4 mudo. La [prueba en iPhone](ios-validation.md) cubre la reproducción real con el proveedor y la salida de audio del dispositivo.

### Biblioteca local, descargas, importación y telemetría

- **Base de datos SQLite (GRDB):** `ios/Openfy/Library/LibraryDatabase.swift` usa el paquete SPM **GRDB** (`DatabasePool` en WAL dentro de `Application Support/Openfy/library.sqlite`, excluido de la copia de iCloud) con migraciones nombradas `v1-library`, `v2-lyrics`, `v3-sync`, `v4-mix`, `v5-listening-index`, `v6-mix-confidence`, `v7-saved-albums` y `v8-mix-grids` que replican el esquema de Android (`songs`, `playlists`, `downloads`, `listening`, `listening_sessions`, `sync_meta`, `lyrics`, `outbox`, `saved_albums` y columnas de análisis Mixup).
- **Favoritas, listas e importación local:** `LibraryRepository.swift` y `CollectionRules.swift` gestionan favoritas y listas mixtas (YouTube `youtube:<videoId>` y archivos locales con UUID). La importación desde Archivos (`.fileImporter`) acepta `mp3`, `m4a`, `aac` y `flac`, deduplica por SHA-256, extrae metadatos y guarda carátulas en `Application Support/Openfy/artwork/`.
- **Descargas sin conexión:** `ios/Openfy/Downloads/DownloadManager.swift` descarga el audio M4A tal cual en bloques de 4 MiB (hasta 2 descargas en paralelo, sin límite de espacio), verifica tamaño, SHA-256 y duración legible antes de marcar `ready`, y permite consultar el espacio usado o usar **Borrar todas las descargas** en Ajustes. Al terminar guarda la letra y la portada (`OfflineArtwork.swift`, hasta 8 MiB por imagen) para verlas sin conexión. Si alguna falla, la descarga sigue siendo válida.
- **Álbumes y filtros:** los álbumes con el mismo nombre se separan por artista del álbum. Las colecciones ofrecen ocho órdenes y filtros por favoritas, origen, artista, álbum y género. Cada vista recuerda los suyos, menos el texto buscado. Los acentos no importan en ninguna búsqueda. Artista, álbum y género se eligen en una lista con los valores que existen en la colección (`FilterOptions.swift`). La lista tiene buscador si pasa de 12 valores y coincide con el valor completo, sin distinguir mayúsculas ni acentos, como en la web. Las canciones sin género aparecen como «Sin género». Un filtro guardado con un texto parcial de versiones anteriores ya no coincide: se ve en la lista y se puede cambiar.
- **Quitar una descarga** siempre pide confirmación y avisa de que la canción sigue en la biblioteca. La acción se llama «Eliminar descarga» si ya terminó y «Cancelar descarga» si no. En Descargas, cada canción tiene un único menú «…», y «Pausar todo», «Reanudar todo» y «Reintentar fallidas» comparten una fila.
- **Telemetría de escucha:** `ListeningClock.swift` aplica la regla del 90 % y zona `America/Mexico_City` (fijada por `listening-contract.json`) y registra sesiones en `listening` y `listening_sessions`, con el álbum, artista, playlist o favoritas desde donde se inició. Las canciones añadidas a mano a la cola cuentan como canción suelta.

### Audio, reproducción y Mixup

- **Streaming sin disco y reproducción local:** las canciones locales y las descargas `ready` se reproducen como `AVURLAsset` de archivo; el resto usa `ios/Openfy/Playback/YouTubeResourceLoader.swift` (`AVAssetResourceLoaderDelegate` sobre `openfy-yt://<videoId>`), solicitando bloques de como máximo **1 MiB** (`≤ 1 MiB`) y como máximo **una sola renovación de URL** si el enlace firmado expira. El audio en streaming nunca se escribe ni se guarda en disco.
- **Mixup (fundido, AutoMix y aleatorio inteligente):** `ios/Openfy/Mix/MixAnalysis.swift` (contrato v2 `mix-contract.json`), `ios/Openfy/Mix/MixScan.swift` (`MIX_ANALYZER_VERSION = 3`, con `bpmConfidence` y `keyConfidence`) y `ios/Openfy/Playback/MixEngine.swift` implementan doble deck con fundido, AutoMix y empalme gapless configurable en **Ajustes › Transiciones**, además de aleatorio inteligente. En streaming, `ios/Openfy/Mix/StreamMixAnalyzer.swift` pide por rangos el segmento inicial y las ventanas de entrada/salida (~45 s) del MP4 fragmentado, decodifica los marcos AAC a PCM de 22 050 Hz **íntegramente en memoria** (con límite de 8 MiB comprimidos y nunca escribe audio a disco) y solo analiza con Wi-Fi salvo que el usuario permita datos móviles. `MixStore.swift` invalida automáticamente los análisis cacheados anteriores a la versión 3.

  En la Fase 1 del automix, el motor de iOS (`PlaybackController.swift`, `MixEngine.swift` y `AudioEffectsTap.swift`) sincroniza el arranque de la pista entrante con `setRate(_:time:atHostTime:)` sobre el reloj del host, mantiene la velocidad fija durante todo el solapamiento (`rateHoldSec`), vuelve después al tempo original pasando a otro deck sin cambiar la velocidad del que suena (`TempoHandoff.swift`, ver [Mixup](../../system/mixup-automix.md)), usa el algoritmo `.spectral` para preservar la calidad musical al ajustar el tempo, aplica el *bass swap* directamente dentro del `MTAudioProcessingTap`, respeta álbumes continuos con empalme gapless (`none` con precarga de 10 s, también con transiciones desactivadas) y muestra tanto el indicador «AutoMix» / «Fundido» como la **escena de mezcla de portadas «Cruce»** (`ios/Openfy/Mix/MixScene.swift` y `ios/Openfy/UI/MixCrossSceneView.swift`) dentro del reproductor expandido (`PlayerView.swift`), en vertical y en horizontal. El usuario puede elegir la disposición —**Par** (por defecto), **Diagonal** o **Apilado**— en **Ajustes › Personalización › «Diseño de la mezcla»** (guardada en `UserDefaults` bajo `openfy.mix.layout.v1` en `MixSettings.swift`). Quedan pendientes de validación en un iPhone físico la escucha real de las transiciones (calidad de `.spectral`, alineación de pulsos y *bass swap*), el comportamiento con la pantalla bloqueada y la comprobación visual de la escena «Cruce» y la rotación del reproductor.
- **Análisis de la biblioteca:** `MixLibraryScan.swift` analiza en segundo plano las canciones locales y descargadas pendientes, de una en una. Espera mientras suena música o está activo el modo de bajo consumo.
- **Recuperación de errores:** `QueueRecovery.swift` aplica `queue-recovery-contract.json`. Una canción restringida pasa a la siguiente y a la tercera seguida se detiene. Un fallo de red reintenta la misma canción dos veces en su posición. Si YouTube pide identificarse, no salta.
- **Cola:** las canciones añadidas con «Reproducir a continuación» suenan en el orden en que se añadieron. Con repetir todo y aleatorio, cada vuelta crea un orden nuevo. El temporizador baja el volumen durante 3 s y «Al terminar la canción» deja la siguiente lista y en pausa. Deslizar una canción pendiente hacia la izquierda la quita de la cola.
- **Sesión de audio y controles:** `AudioSessionCoordinator.swift` y `NowPlaying.swift` configuran la sesión de audio en segundo plano (`UIBackgroundModes: [audio]`), los controles de pantalla de bloqueo/Centro de control, los comandos de audífonos y la pausa limpia ante llamadas o desconexión de salida de audio.
- **Restauración al abrir:** si había una pista en curso, la app restaura la sesión pausada al volver a abrirse sin consultar a YouTube ni reanudar la música automáticamente.

### Letras, temas e Inicio

- **Letras sincronizadas:** `ios/Openfy/Lyrics/LyricsRepository.swift` resuelve en orden caché SQLite (`v2-lyrics`) → letras incrustadas (`ID3 USLT/SYLT`, `©lyr`, Vorbis) → LRCLIB directo (`LrclibClient.swift`, con su propia `URLSession` limitada a `lrclib.net`) → proveedor `lyrics` de YouTube. Soporta letras línea a línea y palabra a palabra (`lyrics-contract.json`) con toque en cualquier verso para saltar.
- **Temas Colorful:** `scripts/generate-themes.mjs` genera `ios/Openfy/Theme/ThemesGenerated.swift` junto con las salidas web y Android. `ThemeStore.swift`, `Palette.swift` (`palette-contract.json`) y `ClayTint.swift` (`clay-tint-contract.json`) implementan los cuatro temas (**Clásico**, **Glass**, **Clay** y **Minimal**) en modo claro, oscuro o sistema, con colores predefinidos y color personalizado desde **Ajustes › Personalización**.
- **Pantalla de Inicio:** `ios/Openfy/Home/` (`HomeModel.swift`, `HomeView.swift`, `Discovery.swift`, `RecentContexts.swift`) presenta acceso rápido, «Sugerencias para ti», lanzamientos del año, escuchado recientemente y favoritas/listas, con caché de descubrimiento de 1 hora. Mientras cargan las sugerencias muestra tarjetas vacías sin animación. Si todavía no hay música, ofrece buscar o importar archivos.

### Vinculación LAN con Windows e importación desde Spotify

- **Vinculación LAN:** `ios/Openfy/Sync/` implementa el protocolo de sincronización local (`lan-sync-contract.json`): escaneo QR (`QRScannerView.swift`), descubrimiento Bonjour `_openfy._tcp` con `NWBrowser` + código `XXXX-XXXX` (`LanDiscovery.swift`) y dirección manual IPv4. Verifica el pin SPKI TLS (`SpkiPin.swift`, `PinnedSession.swift`), guarda el token en el Llavero y usa la tabla `outbox` (`v3-sync`) para sincronizar favoritas, listas y [álbumes guardados](../../general/collection-design.md#álbumes-guardados) en ambos sentidos, con historial de escucha opcional. Al vincular pregunta si el historial será conjunto o independiente y, hasta que se responda, queda separado. Declara en `Info.plist` `NSLocalNetworkUsageDescription`, `NSBonjourServices: [_openfy._tcp]` y `NSCameraUsageDescription`. En caso de conflicto de lista, el servidor nombra la copia `«<lista> (conflicto <dispositivo>)»` con el nombre real del dispositivo.
- **Importación desde Spotify:** `ios/Openfy/Spotify/` usa el paquete SPM **ZIPFoundation** para leer exportaciones ZIP o JSON de «Datos de la cuenta» (con los mismos límites de seguridad que Android: 50 MB por entrada, 200 MB totales y 1024 entradas), busca coincidencias con `spotifyMatch`, guarda puntos de control reanudables y organiza resultados en **Importadas**, **Por revisar** y **No encontradas**.

### Vínculo con la Mac

En **Tus equipos**, el iPhone puede vincularse a la vez con una Mac y con un PC. Con la Mac comparte biblioteca y archivos propios, continúa la música y se controlan entre sí. La migración `v9-sync-links` conserva el vínculo y los cambios pendientes de una versión anterior. Consulta [Openfy Link](../../system/openfy-link.md).

La carpeta `ios/Openfy` se compila también en la [app de Mac](../macos/macos-native.md). Después de cambiarla ejecuta `ios.yml` y `macos.yml`.

## Diseño iOS 26/27 (Liquid Glass)

- **Barra flotante y mini reproductor.** Clásico y Glass usan Liquid Glass desde iOS 26 y materiales alternativos desde iOS 17. Clay usa superficies opacas con relieve. Al avanzar por la lista de una pestaña, la barra se reduce al icono circular de la pestaña activa. Si hay una canción cargada, el mini reproductor se coloca a su derecha en la misma fila. Tocar el icono o desplazarse hacia arriba recupera las cuatro pestañas sin reiniciar la navegación. Durante la transición, las cuatro pestañas conservan su ancho y aparecen cuando el icono compacto ya se ha desvanecido.
- **Minimal** mantiene la barra fija de borde a borde y el mini reproductor encima.
- **Avisos:** al añadir a la cola o a una playlist, o al quitar de una playlist, aparece un aviso breve encima de la barra inferior, o arriba en el reproductor y en Big Picture (`Shell/Notices.swift`). No bloquea los toques y VoiceOver lo lee. Los cambios automáticos de la cola no avisan.
- **Reproductor completo:**
  - Gestos (`Player/PlayerGestures.swift`): arrastrar la portada o la cabecera hacia abajo cierra el reproductor a partir de 60 pt o con un gesto rápido. Deslizar la portada a la izquierda pasa a la siguiente y a la derecha a la anterior, a partir de 72 pt. Deslizar hacia arriba el mini reproductor lo abre. La portada no responde durante la escena «Cruce», y con tamaños de texto de accesibilidad se usan los botones porque el reproductor se desplaza.
  - Cola editable que se puede arrastrar y reordenar siempre, también con el modo aleatorio activado.
  - Repetición configurable (cola completa o canción actual).
  - Selector de AirPlay y control de volumen integrado.
  - Menú «…» con favoritas, reproducir a continuación, añadir a la cola, descargar, añadir a lista, compartir, temporizador de apagado y acceso directo al ecualizador. Los menús de canción de las demás pantallas no muestran el ecualizador.
  - Temporizador de apagado, fondo tomado de la portada, etiqueta «Desde …» con el contexto de reproducción y corrección de la duración duplicada.
  - Escena de mezcla de portadas «Cruce» (`MixCrossSceneView.swift`) durante AutoMix y Crossfade, con los tres modos (**Par**, **Diagonal** y **Apilado**) en vertical y en horizontal, y respeto a «Reducir movimiento» y VoiceOver.
  - **Orientación:** la aplicación sigue bloqueada en vertical salvo el reproductor ampliado, que puede girar a horizontal (`OrientationLock.swift` y el modificador `.allowsMediaRotation()`). El botón de pantalla completa del videoclip solicita el giro a horizontal. Al salir del vídeo a pantalla completa se puede volver a vertical sin cerrar el reproductor.
- **Ecualizador de 10 bandas y «Ajustar volumen»:** ecualizador de 10 bandas (32 Hz–16 kHz, ±12 dB, 23 preajustes) y normalización de sonoridad a −16 LUFS (`Playback/AudioEffects*.swift`, `MTAudioProcessingTap`), con medición obtenida de YouTube, de etiquetas ReplayGain o de un escaneo BS.1770 en segundo plano.
- **Biblioteca:** filtros y orden, gestos de deslizar en filas, opción «Mantener descargada» para descargar automáticamente las canciones nuevas de una lista, sección **Más reproducidas** con cabecera compacta (7 días, 30 días, Este año y Todo) y migración SQLite `v5-listening-index`.
- **Buscar:** pestaña «Todo» con «Resultado más relevante», sugerencias mientras escribes (método `searchSuggestions` en `android/provider-js`), la flecha de cada sugerencia la copia al campo para seguir escribiendo, búsquedas recientes, marcadores de carga y aviso «Sin conexión» con «Reintentar».

## Buscar, Novedades y diagnóstico

- Buscar muestra hasta cuatro sugerencias sin repetir (`search-suggestions-contract.json`) y conserva las 20 búsquedas recientes. Si los resultados caducan al pedir más, repite la búsqueda sin borrar lo que ya se ve.
- Novedades lee `shared/release-notes.json`, incluido en la app. Tras actualizar muestra una sola vez las versiones que el usuario no ha visto, como lista y sin la presentación animada de las demás plataformas.
- **Ajustes › Contacto** prepara reportes de error y sugerencias (`UI/ContactView.swift`). `App/CrashDiagnostics.swift` guarda el último cierre inesperado que entrega MetricKit. Ver [Contacto](../../system/contact-reports.md).
- **Ajustes › Compartir logs** exporta un archivo con los registros recientes de reproducción, descargas y portada animada de la pantalla de bloqueo (`DiagnosticsLog.swift`, hasta 256 KB). Los enlaces firmados, las consultas de URL y los tokens se quitan antes de escribirlos.
  - Las líneas `Motion` indican si el fondo ambiente se codificó (`Ambient encoded`) o falló (`Ambient failed`), con etapa (`stage`), fotogramas entregados (`frames`), tiempo hasta terminar o fallar (`elapsed`) y también con la cancelación del escritor (`total`), preparación (`setup`), dibujo y entrega de fotogramas (`drawing`), espera acumulada y más larga al codificador (`waiting` y `longestWait`), estado de `AVAssetWriter`, estado térmico y dominio y código del error. `stage=stalled` significa que el codificador pasó 15 s sin aceptar otro fotograma o sin liberar memoria para dibujarlo. La codificación usa el modo de tiempo real de `AVAssetWriterInput` y mantiene como máximo 12 fotogramas sin codificar (unos 52 MB). `Video frame read failed` corresponde a la lectura del primer fotograma. No incluyen rutas, títulos, artistas ni identificadores.
- **Medición de las mezclas.** Con AutoMix o Fundido, `MixStallTrace.swift` anota en esos registros, con la etiqueta `MixTrace`, los pasos del hilo principal que tardan 2 ms o más y las pausas de dibujo de 30 ms o más (`GAP`). El formato es `paso@inicio+duración`, en milisegundos desde el comienzo de la mezcla. Cada `GAP` incluye entre corchetes cuántas veces se reconstruyó cada vista en ese intervalo. Escribe tres segundos después de terminar para no añadir trabajo a la animación y no guarda títulos ni identificadores.
- **Redibujado durante las mezclas.** Todo el estado que publica `PlaybackController` vive en `PlaybackClock` (`@Observable`) y SwiftUI lo sigue propiedad por propiedad. No debe volver a `@Published`: cada cambio redibujaría las cuatro pestañas y las listas que siguen montadas debajo del reproductor. En una lista, cada fila consulta `isCurrent(songId:)` y los botones de la cabecera van dentro de `PlayingScope`; leer `current` en el cuerpo de la lista reconstruye todas sus filas al cambiar de canción (606 en una biblioteca real, unos 105 ms). Lo que no es SwiftUI (letras y CarPlay) escucha `queueChanges`.

## Archivos clave

| Ruta | Responsabilidad |
|---|---|
| `ios/project.yml` | Especificación de XcodeGen (`QuickJS`, paquetes SPM `GRDB` y `ZIPFoundation`, `Openfy`, `OpenfyTests` e `Info.plist`) |
| `scripts/build-ios-provider.mjs` | Empaquetado de `android/provider-js` hacia `ios/build/provider/` |
| `scripts/generate-themes.mjs` | Generador compartido que también produce `ios/Openfy/Theme/ThemesGenerated.swift` |
| `ios/Openfy/Provider/ProviderRuntime.swift` | Arranque de `JavaScriptCore`, puente nativo y llamadas al proveedor |
| `ios/Openfy/Provider/ProviderHTTP.swift` | Reglas de hosts HTTPS, límite de 16 MiB y tiempos de espera |
| `ios/Openfy/Provider/DecipherSandbox.swift` | Invocación de `__decipher` en QuickJS-ng con límite de 1 s |
| `ios/third-party/quickjs-ng/` | Código fuente vendorizado de QuickJS-ng v0.18.0 (`LICENSE`, `VERSION`) |
| `ios/Openfy/Library/LibraryDatabase.swift` | Base SQLite con GRDB (`Application Support/Openfy/library.sqlite`) y migraciones `v1-library`…`v9-sync-links`. La app de Mac usa la misma base |
| `ios/Openfy/Downloads/DownloadManager.swift` | Cola de descargas M4A sin límite, verificación SHA-256 y borrado masivo |
| `ios/Openfy/Lyrics/LyricsRepository.swift` | Resolución de letras (caché, incrustadas, LRCLIB directo y YouTube) |
| `ios/Openfy/Theme/ThemeStore.swift` | Estado de tema, modo y color propio (`ThemesGenerated.swift`, `Palette.swift`, `ClayTint.swift`) |
| `ios/Openfy/Home/HomeModel.swift` | Secciones de Inicio, recomendaciones y contextos recientes |
| `ios/Openfy/Sync/SyncCoordinator.swift` | Vinculación LAN (QR/Bonjour/IP), pin SPKI, Llavero y sincronización en vivo |
| `ios/Openfy/Spotify/SpotifyImporter.swift` | Importación reanudable desde exportaciones ZIP/JSON de Spotify (`ZIPFoundation`) |
| `ios/Openfy/Mix/MixScene.swift` | Gemelo Swift del contrato «Cruce» (`mix-scene-contract.json` y `mix-describe-contract.json`, modos Par, Diagonal y Apilado) |
| `ios/Openfy/UI/MixCrossSceneView.swift` | Escena de mezcla de portadas «Cruce» en `PlayerView` (vertical y horizontal, accesibilidad y «Reducir movimiento») |
| `ios/Openfy/App/OrientationLock.swift` | Bloqueo de orientación vertical en la app, liberando el giro solo en el reproductor ampliado y los vídeos musicales |
| `ios/Openfy/Mix/StreamMixAnalyzer.swift` | Análisis en memoria de MP4/AAC fragmentado para AutoMix en streaming (sin disco) |
| `ios/Openfy/Playback/YouTubeResourceLoader.swift` | `AVAssetResourceLoaderDelegate` (`openfy-yt://<videoId>`, bloques ≤ 1 MiB, 1 renovación) |
| `ios/Openfy/Playback/PlaybackController.swift` | Cola de reproducción, estado, `MixEngine`, telemetría y restauración pausada |
| `ios/Openfy/Playback/AudioSessionCoordinator.swift` | Categoría de audio en segundo plano, interrupciones y rutas |
| `ios/Openfy/Playback/NowPlaying.swift` | Metadatos de pantalla de bloqueo y comandos remotos |
| `ios/Openfy/Shared/ArtworkUrls.swift` | Normalización de portadas alineada con `tests/fixtures/artwork-contract.json` |
| `ios/Openfy/UI/BigPicture/SceneStudio.swift` | Editor y escenario del paquete local. El coordinador envía las preferencias, el tema, la pista y el reloj y comprueba los mensajes de la página |
| `ios/Openfy/Playback/SceneSpectrum.swift` | Análisis de la señal del tap de audio por bandas, sincronizado con el tiempo del elemento de AVPlayer |
| `scripts/build-recap-player.mjs` | Empaquetado de `recap-player/` hacia `ios/build/recap-player/` en CI |
| `ios/Openfy/Recap/RecapBridge.swift` | Protocolo `RecapBridge` v1 (`RECAP_BRIDGE_PROTOCOL = 1`) y codificación canónica |
| `ios/Openfy/Recap/RecapSchemeHandler.swift` | `WKURLSchemeHandler` (`openfy-recap://app/`), assets locales y proxy `/artwork` de mismo origen |
| `ios/Openfy/Recap/RecapWebView.swift` | Contenedor `WKWebView` (`UIViewRepresentable`) con bloqueo de navegación externa |
| `ios/Openfy/Recap/RecapStoryView.swift` | Historias de «Tu resumen», `safeAreaInsets`, audio nativo y `UIActivityViewController` para PNG |
| `ios/scripts/source-entry.mjs` | Genera `openfy-ios-source-entry.json` a partir del `.ipa` validado |
| `site/scripts/build-altstore-source.mjs` | Construye `source.json` para GitHub Pages a partir de los lanzamientos |
| `ios/OpenfyUITests/` | Arnés de capturas UI en simulador (`-openfyScreenshots YES`, `-openfyMixScene <modo>:<progreso>`, biblioteca en memoria) |
| `.github/workflows/ios.yml` | Compilación, pruebas XCTest, job «Capturas iOS» (`macos-26`, Xcode 26.6) y publicación del `.ipa` |

## Reconocer música

El [reconocimiento de canciones](../../system/music-recognition.md) usa el micrófono en primer plano desde Buscar. La descripción del permiso en `project.yml` también se incluye en la Source de AltStore. En macOS se necesita Rust estable con rustup. Antes de compilar, ejecutar desde la raíz `bash ios/scripts/build-recognition.sh simulator` o `bash ios/scripts/build-recognition.sh device` según el destino. El flujo de CI prepara automáticamente la biblioteca estática y las pruebas usan la interfaz C de producción.

## Compilación en CI y pruebas

El proyecto Xcode (`ios/Openfy.xcodeproj`) se genera con **XcodeGen** desde `ios/project.yml` y no se versiona en el repositorio. Como Swift/iOS solo compila en macOS, toda la compilación y las pruebas nativas se ejecutan en GitHub Actions (`.github/workflows/ios.yml`):

- **En cada `push` o PR hacia `dev`** que toque `ios/`, `android/provider-js/`, `scripts/build-ios-provider.mjs` o el propio workflow: genera el paquete JS, crea el `.xcodeproj` con XcodeGen, compila la app para el simulador de iOS y ejecuta `ios/OpenfyTests`.
- **Job «Capturas iOS» (`macos-26`, Xcode 26.6):** ejecuta el arnés `ios/OpenfyUITests` lanzando la app con `-openfyScreenshots YES` y una biblioteca en memoria para generar y verificar capturas del simulador de iOS 26.
- **Cobertura de `ios/OpenfyTests`:**
  - Contratos compartidos contra `tests/fixtures/*-contract.json`: `ArtworkContractTests.swift`, `ListeningContractTests.swift`, `LyricsContractTests.swift`, `PaletteContractTests.swift`, `ClayTintContractTests.swift`, `LanSyncContractTests.swift`, `MixContractTests.swift`, `MixSceneContractTests.swift`, `RecapContractTests.swift` y `RecapScenariosTests.swift`.
  - Proveedor y reproducción: `ProviderHostTests.swift` (hosts HTTPS, límite de 16 MiB y timeout del sandbox QuickJS-ng `≤ 1,5 s`), `ProviderRuntimeTests.swift`, `ResourceLoaderTests.swift` y `TrackCodingTests.swift`.
  - Biblioteca, descargas, letras, temas e Inicio: `LibraryRepositoryTests.swift`, `CollectionRulesTests.swift`, `DownloadManagerTests.swift`, `LyricsCacheTests.swift`, `LyricsRepositoryTests.swift`, `ThemeStoreTests.swift`, `DiscoveryTests.swift` y `HomeModelTests.swift`.
  - Recap: `RecapSchemeHandlerTests.swift` y `RecapMovieExportTests.swift` (véase [Tu resumen](../../system/recap.md#pruebas)).
  - Interfaz: `PlayerGestureAndNoticeTests.swift` (gestos del reproductor, avisos y opciones de filtro).
  - Sincronización LAN, Spotify y Mixup: `SavedAlbumsTests.swift`, `SQLiteSyncStoreTests.swift`, `OutboxTests.swift`, `SyncClientTests.swift`, `SpotifyExportTests.swift`, `SpotifyImportStoreTests.swift`, `FragmentedAACTests.swift`, `MixScanTests.swift`, `MixStoreTests.swift` y `MixPlaybackTests.swift`.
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

Tanto 1.0.0 pre-release como la final se distribuyen por esta misma Source estable.

### Pasos de publicación de una versión

1. Crear y publicar la release del proyecto con etiqueta `vM.m.p-build.N` como publicación normal siguiendo el flujo habitual de versiones.
2. Lanzar el workflow de iOS en GitHub Actions para compilar, validar y adjuntar el `.ipa` a esa release:

```bash
gh workflow run ios.yml --ref dev -f tag=<tag> -f publish=true
```

Al ejecutarse con `workflow_dispatch`, `tag` y `publish=true`, el workflow:

1. Genera el `.ipa` para `arm64` sin certificado ni cuenta de Apple, con firma ad-hoc (`codesign -s -`) y los entitlements vacíos de `ios/Openfy/Openfy.entitlements`: AltStore, SideStore y LiveContainer leen esa firma antes de volver a firmar con tu Apple ID (sin ella, AltServer falla con el error 2005).
2. Valida el paquete: bundle id (`app.openfy.ios`), versiones (`MARKETING_VERSION` y `CURRENT_PROJECT_VERSION`), `UIBackgroundModes: audio`, arquitectura `arm64`, firma ad-hoc válida sin certificado, entitlements legibles y ausencia de perfil de aprovisionamiento.
3. Crea `openfy-ios-source-entry.json` con `ios/scripts/source-entry.mjs`.
4. Sube el `.ipa`, `openfy-ios-source-entry.json` y `SHA256SUMS.txt` a la release de GitHub indicada por `tag`.
5. Relanza `pages.yml` en `main` para regenerar `source.json`.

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
- **Correcciones de paridad sin probar en un iPhone:** lo descrito sobre recuperación de errores, cola, filtros, descargas con letra y portada, análisis de la biblioteca, Novedades y diagnóstico se escribió el 2026-12-24. Compila y pasa las pruebas del simulador en GitHub Actions; falta probarlo en un iPhone.
- **Gestos del reproductor, avisos, confirmación de descargas y selectores de filtro sin probar en un iPhone.** La lista está en la [validación](ios-validation.md).
- **Validación física pendiente:** el estudio de Escenas, los vídeos musicales y el reproductor de «Tu resumen» sobre `WKWebView` se compilan y prueban en CI, pero falta validarlos en un iPhone.

## Fases futuras

- Las fases 3 (biblioteca local, favoritas, listas, descargas e importación), 4 (letras sincronizadas, temas Colorful e Inicio) y 5 (vinculación LAN con Windows, Spotify y Mixup) quedaron integradas en la versión **0.14.0**, y el rediseño iOS 26/27 (Liquid Glass), el ecualizador de 10 bandas con normalización de volumen y las mejoras de reproductor, Biblioteca y Buscar se integran en la versión **0.15.0**.
- **Pendiente para fases posteriores:** validación en un iPhone físico del estudio de Escenas, los vídeos musicales y del reproductor de «Tu resumen» sobre `WKWebView`.
