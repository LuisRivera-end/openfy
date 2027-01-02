# Paridad entre plataformas

> **Categoría:** General · Reglas multiplataforma | **Plataformas:** Web/PWA, Windows, Android, iOS, macOS (beta) | **Tipo:** Regla y registro | **Estado:** Panel de Amigos sobre la página activa · Vigente para 1.0.0 pre-release con perfiles de artista, eventos, fragmentos de perfil, editor y caché de Amigos | **Código:** `tests/fixtures/*-contract.json`, `shared/utils/`

Los [canales de actualización](../system/release-channels.md) comparten la selección de versiones. Windows, Android, iPhone y web/PWA en Windows o Linux muestran «1.0.0 pre-release» en el canal estable. Solo macOS usa el canal beta y una publicación separada. El instalador de Android exige además un código creciente. Windows admite un feed local explícito. La PWA sigue al servidor, también en Linux, y no consulta GitHub para instalar paquetes.

Todas las plataformas deben usar la misma lógica funcional. La regla completa está en [AGENTS.md](../../AGENTS.md). Esta página registra en qué se diferencian y por qué.

- **Excepción:** el sistema impide la función o la integración solo existe en esa plataforma. Se conserva.
- **Diferencia pendiente:** la función podría comportarse igual y todavía no lo hace. Hay que corregirla.

La presentación con controles nativos no cuenta como diferencia si las reglas y los resultados coinciden.

## Perfiles del catálogo

Las cuatro plataformas calculan los tonos de la imagen con `artist-theme-contract.json`. La presentación de Windows y web/PWA usa las posiciones de iOS Clásico y Glass en el área visible (`artist-viewport-contract.json`). Android interpola los mismos tonos entre secciones visibles. En iOS, Clay y Minimal conservan su fondo liso. Estas diferencias visuales mantienen las mismas reglas de selección de imagen, catálogo y reproducción.

## Amigos

Windows presenta el panel, la búsqueda, las relaciones y los perfiles con WinUI. Los efectos de fondo se dibujan con las animaciones de Windows y las imágenes utilizan los mismos fotogramas JPEG. Android hace lo mismo con Compose e iOS con SwiftUI. En iOS la sesión se ejecuta en JavaScriptCore y el banner generado usa Core Animation. Su versión nativa compila y pasa las pruebas en el simulador. Falta medirla y usarla en un iPhone. La explicación de la sesión privada menciona Discord solo en Windows y en la web ancha, no en los móviles. En los tres, los diez formularios [son nativos](../system/social.md#formularios-nativos). Windows no ofrece la hoja de compartir del sistema en los formularios y usa el portapapeles. La web mantiene el panel compartido. Esta diferencia de presentación conserva las reglas de sesión, audiencia y actividad. El almacenamiento protegido de Windows queda vinculado al usuario local del sistema y el de Android a una clave de Android Keystore y el de iOS a una clave del llavero. El botón Atrás de Android cierra primero el cuadro abierto, después el panel o la pantalla interior y, en la raíz, Amigos.

`friendsPanel.contrast` fija la elección de texto blanco o negro en perfiles con banner. En el marco de escritorio, Clay conserva el color claro u oscuro del perfil y adapta los controles.

`friendsPanel` define la apertura a la derecha con un máximo de 408 unidades, sin acceso directo a «Tu música». Compartir una playlist desde el perfil abre el mismo diálogo en las cuatro plataformas. `keepsPage` conserva la página de origen al desplegar y cerrar el panel, incluidos el perfil y el borrador de edición. `styles` conserva el estilo del dispositivo en las cuatro plataformas. En Glass, el desenfoque depende del soporte y la transparencia del sistema. En Clay se reserva espacio alrededor del panel cuando cabe. Minimal usa una superficie plana y un borde fino. `profilePalette` extiende los colores del perfil al panel, a la búsqueda y a Conectar cerca. El ancho se adapta al espacio seguro del dispositivo. En Windows se reserva espacio para la píldora flotante, salvo en Minimal, donde el reproductor tiene su propia fila, y en móviles se aprovecha la pantalla estrecha. Los enlaces directos siguen abriendo el destino completo.

[Openfy Social](../system/social.md) aplica las mismas reglas de cuentas, privacidad, presencia, bloqueo, permisos de playlist, protección de biblioteca y conservación de archivos locales. `tests/fixtures/social-contract.json` comprueba las audiencias, las caducidades, la exclusión de pistas locales, las invitaciones y los destinos de enlaces. Se ejecuta con Vitest, `SocialTests.cs`, `SocialTest.kt` y `SocialTests.swift`. El cliente de las cuatro plataformas comparte `social/client/` y `social/shared/`. La cuenta es opcional y el servicio se resuelve automáticamente. `sharing` fija el origen oficial, la audiencia inicial, los límites de espera y el encuadre. `playlistCache` fija el orden de las referencias, los límites de memoria y la revalidación en primer plano. Una respuesta sin cambios solo reutiliza canciones después de verificar la audiencia. Los archivos importados se excluyen antes de elaborar la lista.

Los cuatro clientes publican la actividad por el canal abierto, agrupan la copia de la biblioteca con los plazos de `BACKUP` y reutilizan las fotos autorizadas en la visita actual. Son reglas del código compartido, sin diferencias por plataforma.

El contrato `events` fija el protocolo de WebSocket, las caducidades por duración y el margen de reconexión. `playlistCache.accessCheckMs` vale cero. Web/PWA, Windows, Android e iOS comunican la posición en segundos al cargar, reproducir, pausar, reanudar, saltar de posición y terminar. Los cuatro clientes comparten invalidación, reconexión y recuperación sin sondeo social. La vista móvil puede quedar suspendida por el sistema, por lo que una desconexión silenciosa se detecta al vencer el plazo o al volver. La integración con Discord corresponde a Windows. En la web hay una conexión por dispositivo entre pestañas con Web Locks y BroadcastChannel. Los entornos sin esas API mantienen una por contexto. El canal está activo en el piloto de Cloudflare desde el 31 de diciembre de 2026. Las instalaciones anteriores mantienen su comportamiento hasta que reciban el cliente con eventos.

El contrato `profileSong` comprueba la reproducción manual, el inicio en segundos enteros, el límite de 30 s y las referencias de portada. El selector ofrece primero favoritas, playlists y álbumes. La búsqueda también consulta el catálogo general desde dos caracteres. Cuando se conoce la duración se elige el inicio hasta el último tramo completo. Una canción más corta termina al agotarse. La línea de avance y el contador siguen la posición del audio. El arrastre mantiene en pausa la píldora y solo reanuda al soltar un fragmento que se estuviera escuchando. Con teclado se conserva el foco visible. El fragmento pausa la píldora y conserva su cola. Solo reanuda la reproducción anterior si seguía correspondiendo y no intervino el usuario. Las cuatro plataformas comparten el selector de canciones, el control de audiencia, la paleta del banner y las colecciones con búsqueda y duración. La web aplica el tinte a la barra superior, la barra lateral, el reproductor y la navegación móvil. Windows lo aplica al marco nativo. Android e iOS mantienen su presentación sobre la biblioteca y tiñen el panel y sus márgenes seguros.

En Windows, la [barra lateral](../platforms/windows/windows-native.md) ofrece una tarjeta de acceso al perfil propio debajo de Ajustes. Es una diferencia de presentación. En web, Android e iOS, **Amigos → Mi perfil** ofrece los mismos destinos de edición, privacidad y cuenta. **Cerrar sesión** es un botón rojo visible en **Mi perfil** y en **Cuenta**, y pide la misma confirmación en los cuatro clientes. En Windows también está en la tarjeta, con un cuadro nativo. La tarjeta no publica presencia ni altera las reglas sociales.

El resumen opcional de Inicio abre Amigos en los cuatro clientes. Muestra hasta cuatro amistades con actividad autorizada. Se retira la marca de presencia cuando vence y se deja de mostrar la última canción al cumplir 24 horas. La ausencia de conexión impide publicar un cambio de privacidad o cancelar una invitación a distancia hasta que el servidor confirme la operación.

La beta separada de macOS incluye Amigos con vistas nativas y la misma sesión compartida que Windows. Cubre el panel, los perfiles, la tarjeta de la barra lateral, el resumen de Inicio, los enlaces, Conectar cerca y la sesión privada en Discord. Los diez formularios son nativos, como en Windows, Android e iPhone. Ver [Amigos en la app de Mac](../system/social.md#amigos-en-la-app-de-mac). La cámara, Bluetooth y el acceso real con Google no se han comprobado en un Mac físico.

## macOS

La [app de Mac](../platforms/macos/macos-native.md) compila el motor de iOS, así que comparte sus reglas, contratos y diferencias pendientes. Solo se distingue en lo siguiente:

| Función | En la Mac | Motivo |
|---|---|---|
| Tocar una canción | Un clic selecciona y doble clic reproduce | Control nativo de tabla |
| Atajos | Los que usan Ctrl pasan a ⌘ | Ctrl con flechas pertenece a Mission Control |
| Otra app reproduce audio | No se interrumpe | macOS mezcla el sonido de las apps |
| Volumen | Openfy tiene el suyo | En el iPhone lo controla el sistema |
| Reconocer canciones, CarPlay y pantalla de bloqueo animada | No están | Decisión del propietario o integración de iOS |
| Escáner QR para vincular | La Mac muestra el código y no lo lee | Es el servidor del vínculo |
| Continuar, controlar y copiar archivos entre equipos | Solo iPhone y Mac | Decisión del propietario. Ver [Openfy Link](../system/openfy-link.md) |
| Canal beta | Solo en Mac | Decisión del propietario. Ver [canales](../system/release-channels.md) |

## Excepciones

| Función | Dónde está | Motivo |
|---|---|---|
| Sesión privada y Discord | Windows y macOS (beta) | La presencia de Discord está integrada en los clientes de escritorio. El resto de plataformas también puede iniciar la sesión privada para toda la cuenta |
| Conectar cerca con Bluetooth en el navegador | Android, iOS y Windows nativos | La web no dispone de anuncio BLE interoperable y lectura GATT en todos los navegadores compatibles. Las cuatro plataformas permiten mostrar, escanear y pegar una invitación |
| Compartir perfil o playlist | Web/PWA, Windows, Android, iOS | El enlace se puede seleccionar y copiar en todos. Se ofrece la hoja del sistema cuando está disponible fuera de WebView2 de Windows, donde una llamada pendiente podía bloquear el resto del panel |
| Apertura del protocolo `openfy-social://` | Android, iOS y Windows instalado | El registro depende del SO y del instalador. La PWA y Windows de desarrollo admiten pegar la referencia en Amigos |
| Android Auto | Android | Integración del sistema. Ver [Android Auto y CarPlay](../platforms/car-audio.md) |
| CarPlay Audio | iOS | Integración del sistema. Requiere una firma autorizada por Apple |
| Material 3 y «Colores del sistema» | Android | Estilo propio de Android. Ver [Temas](themes.md) |
| Prueba de YouTube en Ajustes | iOS | Decisión del propietario: no hay emulador de iPhone en Windows para medirlo |
| Reconocer canciones | Android, iOS | Decisión del propietario: solo en los teléfonos. Ver [Reconocer música](../system/music-recognition.md) |
| Aviso de datos móviles en la PWA del iPhone | Web | Safari no informa del tipo de red, así que no se puede preguntar |
| Análisis de Mixup con datos móviles en la web | Web | No hay ajuste porque el audio lo descarga el PC |
| Ahorro de datos | Android, iOS, Web | Windows no tiene un estado equivalente |
| Regreso al tempo original tras AutoMix en un solo paso | iOS | Cambiar `AVPlayer.rate` mientras suena corta el audio. Las demás lo recuperan de forma gradual en 8 s. Ver [Mixup](../system/mixup-automix.md) |
| Corregir el arranque de una mezcla a tempo | Web, Android | Usan dos reproductores que tardan en sonar. Windows mezcla en un solo flujo e iOS programa el arranque con el reloj del sistema |
| Corregir duraciones al doble | Web, iOS, servidor | Solo el sistema de audio de Apple las mide mal. Ver [Duraciones al doble](../system/youtube-validation.md#duraciones-al-doble) |
| Fondo de pantalla animado | Android | Usa `WallpaperService`. Ver [Pantalla de bloqueo](../platforms/android/android-lock-screen.md) |
| Envío del reporte de error | Todas | Los teléfonos adjuntan el archivo al correo. Windows y la web de escritorio lo guardan en Descargas, porque un enlace de correo no admite adjuntos. Ver [Contacto](../system/contact-reports.md) |

## Diferencias pendientes

La auditoría del 2026-12-24 se hizo leyendo el código de las cuatro plataformas. Las diferencias de prioridad alta, media y baja de iOS ya tienen su corrección en el código. Falta compilarla en GitHub Actions y probarla en un iPhone.

| Función | Diferencia |
|---|---|
| Presentación animada de Novedades | iOS muestra las notas como lista. No tiene la animación de las demás |
| Sugerencias de búsqueda | La web no las muestra. Sí tiene búsquedas recientes |
| Botón «Vídeo» antes de dar permiso | iOS lo ofrece siempre con datos móviles. Las demás, solo si ya encontraron un videoclip |
| Aleatorio inteligente con canciones en streaming | Los teléfonos usan el análisis para ordenar la cola. Web y Windows solo lo usan en las transiciones |
| «Mantener descargado» en álbumes de más de 10 canciones | iOS pide confirmación. Android no |
| Artistas y álbumes en «Más reproducidas» | Android e iOS los muestran además de las canciones. Web y Windows no |
| Reordenar canciones de una playlist | Android solo ofrece «Mover arriba» y «Mover abajo». No permite arrastrarlas |
| «Reintentar» en errores que no son de reproducción | iOS explica el motivo en una alerta del sistema, pero no repite la operación. Las demás sí. Ver [Alertas](alerts.md) |
| Envío del historial al PC en segundo plano | Android lo agrupa cada 5 minutos mientras suena. iOS lo envía tras cada guardado. Ver [Sincronización local](../system/lan-sync.md#preferencias-y-telemetría) |
| Idioma de algunos mensajes en Android | Los avisos de sincronización, actualizaciones y datos (`sync/`, `updates/`, `data/`) siguen solo en español |

### Estudio de Escenas en iOS y Android

El [estudio de Big Picture](big-picture.md#estilo-escenas) comparte los nueve fondos, las 22 variantes fijas, las pestañas Escenas, Color y Estilo, el menú en vivo y la selección 2D/3D. El contrato `tests/fixtures/scenes-studio-contract.json` cubre el catálogo y los mensajes admitidos por vista. `kinetic-lyrics-contract.json` sigue cubriendo la sincronización y el motor nativo de respaldo.

| Plataforma | Contenedor y preferencias | Audio |
|---|---|---|
| iOS 17 o posterior | `WKWebView` local sin almacenamiento persistente del navegador. [Lectura del directorio del paquete](https://developer.apple.com/documentation/webkit/wkwebview/loadfileurl(_:allowingreadaccessto:)), mensajes de la página principal y preferencias en `UserDefaults`. | `MTAudioProcessingTap` en el elemento de AVPlayer y FFT de Accelerate. |
| Android | `WebView` con rutas de recursos permitidas en el origen virtual `https://scenes.openfy.invalid`, [canal de mensajes de WebView](https://developer.android.com/reference/android/webkit/WebView) y preferencias en `SharedPreferences`. | PCM de Media3 en `EffectsAudioProcessor`. Usa el [desplazamiento temporal de cada flujo](https://developer.android.com/reference/androidx/media3/common/audio/AudioProcessor.StreamMetadata) y la FFT de Mix. |

El audio, la sesión, la cola y el transporte siguen en la aplicación. En las rutas que no entregan PCM al analizador se conserva la letra sincronizada sin pulsos de audio. El límite táctil es de 30 fps. En dispositivos sin WebGL2 se presenta el fondo estático de la variante elegida. La caída del proceso web activa el motor nativo anterior de tres escenas hasta el siguiente intento.

Queda pendiente medir el consumo, la cadencia sostenida y la sincronización audible en teléfonos físicos. Las pruebas de la PWA, el simulador de Xcode y los emuladores de Android no miden esas condiciones.

## Reglas acordadas

| Función | Regla común |
|---|---|
| Error al reproducir una canción de YouTube | Una canción restringida se salta y a la tercera seguida se detiene. Un fallo de red reintenta dos veces la misma canción y conserva la posición. Si YouTube pide identificarse, se detiene. `queue-recovery-contract.json` |
| Alertas de error y confirmación | El mismo fallo da el mismo motivo, texto y acción, sin códigos técnicos. `alerts-contract.json`. Ver [Alertas](alerts.md) |
| Búsquedas recientes | Hasta 20, guardadas en cada dispositivo y sin repetir por acentos o mayúsculas. `recent-searches-contract.json` |
| Sugerencias de búsqueda | Hasta cuatro, sin repetidas. `search-suggestions-contract.json` |
| Buscar o filtrar en la biblioteca | Los acentos y las mayúsculas no importan en ninguna sección |
| Guardar un álbum completo | «Guardar en tu biblioteca» lo muestra entero en Álbumes, sin descargarlo ni añadir sus canciones a Canciones. Sustituye al grupo de canciones sueltas del mismo álbum. Se sincroniza y entra en la copia de la biblioteca. `saved-albums-contract.json` |
| Filtros de artista, álbum y género | Se eligen de una lista y el valor debe coincidir completo, sin distinguir acentos ni mayúsculas. «Sin género» agrupa las canciones que no lo tienen. La búsqueda de texto sigue encontrando partes de una palabra. `shared/utils/library-filters.ts` |
| Quitar una canción de la cola en los teléfonos | Se desliza la fila hacia el inicio |
| Gestos del reproductor en los teléfonos | Arrastrar hacia abajo lo cierra (60) y deslizar la portada cambia de canción (72) |
| Eliminar una descarga en los teléfonos | Siempre pide confirmación |
| Vídeo con datos móviles | Se pregunta antes de usarlo |
| Mixup en streaming | Analiza en memoria la canción que suena y después la siguiente. Un ajuste permite hacerlo con datos móviles |
| Finales en Mixup | La mezcla termina en el último sonido audible y no corta la última palabra. Solo mezcla a tempo con compases fiables. Una canción sin análisis se vigila en sus últimos 30 s. `mix-contract.json`, `mix-grid-contract.json` |
| Temporizador de apagado | Baja el volumen durante 3 s. «Al terminar la canción» deja la siguiente lista y en pausa |
| Reportar un error y sugerir una mejora | Las mismas preguntas, áreas, asunto y limpieza de datos. Los registros van activados y se pueden revisar y quitar. `contact-report-contract.json` |

## Pruebas de contrato que faltan

Las pruebas de importación de Spotify de iOS y Windows no usan `spotify-export-contract.json`. Windows usa la importación del servidor. Que falte una prueba no demuestra que el comportamiento sea distinto.

## Mantener el registro

1. Al añadir una función en una sola plataforma, crea aquí su fila en el mismo cambio.
2. Al igualar una diferencia, borra su fila y añade la plataforma al contrato.
3. No conviertas una diferencia pendiente en excepción sin un motivo del sistema o una decisión del propietario.
