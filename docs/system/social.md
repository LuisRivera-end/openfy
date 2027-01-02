# Openfy Social · Amigos, privacidad y biblioteca

> **Categoría:** Sistema general · Identidad y sincronización | **Plataformas:** Web/PWA, Windows, Android, iOS, macOS (beta) | **Tipo:** Arquitectura, operación y pruebas | **Estado:** Panel sobre la página activa y atajos de escritorio · 1.0.0 pre-release con eventos activos en el piloto, Firebase Spark, Workers Free y D1. Perfil musical con selección de fragmentos | **Código:** `social/`, `scripts/build-social.mjs`, `tests/fixtures/social-contract.json`

## Panel de Amigos

El panel mantiene a mano la actividad de las últimas 24 horas, las solicitudes, seguidores y seguidos. Desde la cabecera se puede buscar, conectar cerca, abrir el perfil y cerrar el panel. La sesión privada se controla junto a la actividad. Se conservan las reglas de acceso y las suscripciones de la sesión. La vista principal sigue montada y se puede volver a ella con la X.

Al abrir Amigos desde un perfil, una playlist o un formulario, la página sigue detrás del panel. Cambiar de pestaña, buscar personas y cerrar con la X conserva el desplazamiento y los cambios sin guardar. Abrir una publicación de nuevo exige comprobar su acceso aunque sea la misma que se ve detrás. Si se pierde la autorización, se retira el contenido protegido.

En Windows, WinUI conserva la página bajo el panel. Los formularios siguen el mapa de atajos de la ventana. Los campos conservan la escritura y los diálogos sus teclas. Ctrl + K lleva al buscador de música. Escribir allí sale de Amigos sin quitarle el foco al buscador.

**Cuenta y sesiones** muestra las sesiones de la cuenta, el inicio de cada una y el control de actividad. Cerrar otra sesión retira su acceso a Social. La [sincronización local](lan-sync.md) se administra por separado en Ajustes y funciona sin cuenta. La copia en la cuenta se administra en **Biblioteca privada**.

La interfaz compartida compara el contraste de negro y blanco sobre el fondo derivado del banner. En Windows y la web, `profileClayTint` conserva ese fondo en el marco de Clay. El cálculo compartido ajusta el relieve, la tinta secundaria y el borde del buscador según `friendsPanel.contrast`.

El contrato `friendsPanel.styles` recoge Clásico, Glass, Clay y Minimal. La web toma el estilo de la raíz del documento. En las apps los formularios usan los controles y el estilo nativos de la ventana. En Windows y la web, Clay deja el banner visible entre los controles de la barra superior. Al desplazar el nombre fuera de la vista, aparece una cabecera compacta con fondo. Al volver arriba se retira el fondo y al salir del perfil se recupera la barra de la página de destino. Los estilos cambian la presentación sin afectar a la cuenta ni a los permisos.

Con `friendsPanel.profilePalette`, el panel sobre un perfil toma los tonos, el texto y las superficies de ese perfil, incluso si pertenece a otra persona. La pestaña activa y la acción principal usan el color de texto del perfil y el texto del botón usa el tono profundo. La búsqueda y Conectar cerca conservan el mismo contraste. Al salir del perfil se descarta la paleta del panel.

El contrato `friendsPanel` fija el borde derecho y un ancho máximo de 408 unidades de interfaz. Los teléfonos estrechos aprovechan el ancho disponible. Los perfiles y las playlists abiertas conservan su vista amplia. En los móviles cada app decide el contenedor con la vista que publica la sesión. En Windows, WinUI dibuja el panel, los resultados, las relaciones y los perfiles, incluido el banner. La tarjeta inferior izquierda usa la misma paleta del perfil y conserva el color de la página abierta. La visita activa limita las respuestas que pueden modificar la interfaz. Los formularios y las playlists también son de WinUI. Al desplegar Amigos sobre uno se conserva su borrador. **Compartir playlist** es un cuadro que hereda la paleta del perfil. WinUI conserva el banner detrás y oscurece el marco completo.

En Windows el controlador compartido vive en el proceso Node de la biblioteca. `social/windows/session.ts` recibe el estado del reproductor aunque el panel esté cerrado. Los formularios envían sus acciones por el mismo canal local. El servicio, sus permisos y el contrato de red son los mismos. Consulta [la arquitectura de Windows](../platforms/windows/windows-native.md).

En **Mi perfil → Playlists compartidas → Compartir playlist** se abre una ventana sobre el perfil. Permite elegir la lista, revisar el público, publicar, cambiar permisos o copiar el enlace. La cabecera queda fija mientras se desplaza el contenido. Al cerrar se recupera el foco en el perfil. Las listas seguidas, los favoritos y los álbumes continúan en el selector. El acceso a la copia sin conexión se conserva.

## Acceso al piloto

En **Amigos** se puede explorar o iniciar sesión sin introducir una dirección. El reproductor funciona sin cuenta. El icono de la barra superior y el resumen de Inicio abren el panel a la derecha sobre la vista en curso. La web admite `/friends` para enlaces anteriores y accesos directos. En [Windows](../platforms/windows/windows-native.md) el acceso bajo Ajustes reutiliza la misma sesión y la caché de imágenes para abrir el perfil y editarlo desde allí, gestionar la cuenta o cerrar sesión. El botón rojo **Cerrar sesión** está en **Mi perfil** y en **Cuenta**, y siempre pide confirmación. Si hay otra operación de la cuenta en curso, el cierre espera a que termine. La música y las descargas del dispositivo se conservan. Para que dos personas puedan encontrarse y para aplicar permisos, las cuentas comparten una API que puede responder aunque el equipo del propietario esté apagado.

La dirección predeterminada es `https://openfy-social.openfy.workers.dev`. El valor que configura el operador tiene prioridad. Si falta, se respeta el origen de una instalación anterior y, en una instalación nueva, se usa el oficial. Nunca se toma la dirección de un enlace recibido ni se entrega una sesión a otro origen. Sin sesión guardada, el arranque del reproductor no solicita la configuración remota. La consulta empieza al usar las funciones en línea.

La instancia usa una base D1 independiente. La activación del 31 de diciembre de 2026 incluyó un acceso real con Google hasta la solicitud de crear un perfil y la cancelación de otro intento. Esa prueba inicial terminó antes de crear el perfil o importar una biblioteca. Se comprobó que un invitado puede consultar el buscador, que el servicio exige una sesión para consultar la biblioteca, los dispositivos y las denuncias y que una cuenta sin correo verificado no puede crear un perfil. Antes de abrir el registro a gran escala, completar las pruebas con dos cuentas y un invitado que figuran en [Activación del servicio público](#activación-del-servicio-público).

Cuando el servicio habilita Google, **Continuar con Google** aparece encima del correo en todos los anchos, incluidos los paneles de hasta 760 px. La pantalla **Acceso confirmado** indica que Google respondió. Hay que volver al dispositivo que inició la solicitud. En el primer acceso desde **Amigos → Iniciar sesión → Continuar con Google**, se elige el nombre de usuario, se revisan los permisos y se aceptan las normas para crear el perfil. La identidad de moderación está configurada mediante un secreto en el Worker de producción. Al iniciar sesión con esa identidad y completar el perfil, **Mi perfil → Revisar denuncias** abre la cola de denuncias e imágenes pendientes. El correo de asistencia no otorga este permiso. Si se elimina la identidad en Firebase y se crea otra con el mismo correo, hay que comprobar de nuevo el UID antes de actualizar el secreto.

## Qué se comparte

El reproductor, las descargas y la biblioteca local siguen funcionando sin registrarse. **Amigos** permite buscar perfiles, abrir invitaciones, seguir personas y playlists, revisar solicitudes y entrar en **Conectar cerca**. El resumen de Inicio es opcional y muestra hasta cuatro amistades con actividad visible. Para ver perfiles públicos basta el modo invitado con el servicio configurado. La aplicación no publica directorios HTML de personas. El enlace HTTPS abre una página neutra y lleva el destino en el fragmento. También se puede pegar el enlace en Amigos.

| Dato | Dónde se conserva | Quién lo ve |
|---|---|---|
| Archivos importados, audio, rutas, descargas, historial y telemetría de reproducción | Dispositivo y los mecanismos locales que ya usaba el usuario | Nunca se envían por el protocolo social |
| Cuenta, relaciones, solicitudes, permisos, bloqueo y decisiones de moderación | Servicio social | Cada usuario recibe la proyección permitida por el servidor |
| Estado activo, canción actual y última escucha | Estado temporal de la cuenta | Tres selectores independientes, inicialmente Solo yo |
| Biblioteca privada | Copia local y catálogo de referencias musicales en la cuenta | El propietario. En protección avanzada se cifra en el cliente |
| Playlist publicada | Copia independiente de referencias remotas y sus permisos | La audiencia autorizada. Una lista compuesta solo de archivos locales se excluye |
| Canción de perfil | Referencia opcional de catálogo e inicio en segundos | Quien puede abrir el perfil completo. No aparece en resultados de búsqueda ni en grupos |
| Foto y banner | Versiones reducidas en el servicio y caché en el dispositivo visitante | Según acceso al perfil y aprobación de moderación |

Un tema de catálogo que también se haya descargado conserva su referencia del catálogo. Un archivo importado nunca aporta una pista, un título, una ruta, un recuento de pistas ocultas ni una portada a otra persona. La proyección se construye con una lista de campos admitidos. El servicio vuelve a comprobarla. Una descripción, una imagen o un nombre que el usuario escriba o elija deliberadamente sí pueden contener información personal.

## Perfil musical y colecciones

En **Editar perfil → Elegir canción** se muestran primero las favoritas, las playlists y los álbumes guardados. La búsqueda local se amplía al catálogo general desde dos caracteres tras una pausa de 380 ms. Solo se desplaza la lista de resultados. Al elegir un tema se puede mover el inicio en pasos de un segundo, escuchar el fragmento y confirmar antes de guardar el perfil. También se puede cambiar o quitar. La canción se muestra debajo de la biografía y en la tarjeta de Windows. Solo se reproduce al pulsar el botón. Al escuchar la de otra persona se vuelven a comprobar el acceso y la selección. Es una elección del perfil independiente de la actividad de escucha.

El fragmento dura como máximo 30 segundos. Si no se puede reproducir en un perfil, Android e iOS muestran «No se pudo escuchar el fragmento». Durante la escucha una línea marca el avance en el bloque y el contador muestra la posición de la canción y el final elegido. Al arrastrar se pausa solo el fragmento y al soltar se escucha desde el nuevo inicio si antes estaba activo. Con el audio detenido, ajustar el intervalo mantiene el silencio. El foco visible se reserva para el teclado. Si el tema dura menos, se escucha una vez desde el principio. Si falta la duración, empieza en cero y se detiene al final o a los 30 s. La escucha pausa la píldora sin cambiar su cola. Al terminar o detener el fragmento se reanuda lo que estaba sonando si no cambió la canción ni hubo intervención manual. Los puentes nativos usan `searchSongs`, `preview`, `scrubPreview` y `stopPreview`. Durante la escucha, `previewProgress` lleva el identificador de solicitud, la escucha, el inicio y los segundos transcurridos. El intervalo de referencia es de 125 ms y el tráfico es local. La posición procede del audio y no se transmite al Worker.

`anthem.start` indica el segundo inicial entero desde cero hasta la duración redondeada hacia abajo menos 30, con mínimo cero. Si se omite en una canción nueva, vale cero. Se conserva al editar la misma canción desde clientes anteriores. El servicio guarda la referencia y el inicio sin recibir audio. El campo opcional `anthem` admite una referencia de catálogo validada, se elimina con `null` y se conserva si el cliente anterior lo omite. No requiere migrar D1. El Worker del piloto admite su guardado desde la versión `6b064aca`. El cliente comprueba la respuesta al guardar y avisa si el servicio aún no lo admite.

El dispositivo extrae una paleta de una muestra de 16 × 16 del primer fotograma del banner. Si falta, usa el color del fondo. Un 60 % o más de píxeles claros con luminancia ponderada de al menos 200 sobre 255 activa texto oscuro. El tinte abarca el marco visible de la aplicación y se retira al dejar el perfil. La barra superior se superpone al banner y muestra el nombre al desplazarlo fuera de la vista. Si hay canción, la cabecera compacta conserva un control de reproducción manual. No se envía el muestreo al servidor.

Las playlists compartidas permiten buscar dentro de la colección y reproducir en orden o en aleatorio. Se muestra la duración total cuando está completa y se adaptan las columnas al ancho disponible. El resumen incluye `firstVideo`, la primera referencia visible, extraída en la consulta de metadatos. Las portadas de catálogo se cargan según se necesitan, directamente por HTTPS desde ytimg.com, googleusercontent.com o ggpht.com y sus subdominios. La aplicación omite credenciales, parámetros y referente. El proveedor de imágenes recibe la conexión del dispositivo. Si falla la imagen y su miniatura, se usa una portada generada en el cliente. Las imágenes de canciones no se guardan en D1.

## Cuentas y permisos

- Un perfil público admite seguimiento inmediato. En uno privado se presenta una ficha básica con nombre, @usuario, biografía, foto y contadores. Hace falta aprobación para el contenido protegido. Dos seguimientos aceptados en direcciones opuestas forman una amistad.
- Cada señal y cada playlist elige entre **Todos, incluidos invitados**, **Cuentas de Openfy**, **Seguidores**, **Amigos**, **Personas elegidas** y **Solo yo**. La privacidad de la cuenta limita estas opciones. Una persona elegida debe ser seguidora aceptada cuando la cuenta es privada. La vista previa de permisos utiliza la misma función `permits` que el servicio.
- El descubrimiento admite nombre, identificador exacto u oculto. Al abrir una cuenta privada se revisan el alcance y las solicitudes antes de confirmar. Al cerrarla se conservan los seguidores y se ofrece revisarlos. Un bloqueo corta la relación en ambas direcciones, cancela solicitudes e impide la consulta desde esas cuentas. Desbloquear no vuelve a seguir.
- La aplicación admite visitantes anónimos. Un bloqueo de cuenta no identifica a una persona que vuelva sin iniciar sesión. Un cliente HTTP también puede consultar lo que sea público. Se recomienda la cuenta privada para restringir realmente el acceso. No se presupone una prueba de instalación.
- La ficha de cada lista separa visibilidad, aparición en el perfil, seguimiento y copia. Solo una cuenta puede mantener una suscripción. El propietario puede permitir copiar a todos sus lectores, solo a quienes tienen cuenta o a nadie. Al cambiar la lista original se actualiza su publicación. El lector vuelve a consultar la versión vigente y los permisos. Una copia independiente ya entregada no se puede retirar a distancia.

### Compartir un perfil o una playlist

**Compartir perfil** abre al instante un cuadro con el enlace seleccionable. **Copiar enlace** actúa sobre ese cuadro. En navegadores que ofrecen la función se puede usar **Compartir con…**. Windows copia con su portapapeles nativo, también en las playlists. Si el portapapeles no responde en 1,5 s o la hoja del sistema no responde en 5 s, el texto sigue disponible para copiarlo manualmente. Cerrar el cuadro cancela el estado local. Un resultado tardío no bloquea otras acciones ni dispara una segunda operación.

En **Compartir playlist**, la fila indica si la lista es privada o quién puede abrirla. En una lista nueva, elige la audiencia y pulsa **Compartir playlist**. El valor inicial es **Solo yo** y exige una elección para publicar. **Más opciones** agrupa la presencia en el perfil, el seguimiento, el permiso de copia y la vista previa. **Revisar canciones** despliega los títulos del catálogo. Una lista publicada permite copiar el enlace directamente desde la fila o la ficha y cambiar los permisos aparte. Retirarla requiere confirmación.

Los enlaces se forman en el dispositivo. En HTTPS, la referencia va en el fragmento de `/open` y se puede pegar en el buscador de Amigos. Una vista previa del enlace no recibe la referencia ni el contenido. Abrir, reproducir y copiar exigen la autorización actual. Compartir un enlace no cambia la audiencia.

### Escucha y sesión privada

Predomina el último dispositivo con una acción manual de reproducción. Reproducir, cambiar de pista, pausar, reanudar, buscar otra posición y finalizar generan eventos. Se agrupan los cambios de los últimos 300 ms. La caducidad de «Escuchando ahora» se calcula en el servicio a partir de los segundos restantes, con un mínimo de un segundo, un máximo de una hora y cinco minutos si falta duración. No hay renovación periódica. Una pista que supera el máximo deja de aparecer hasta otra acción. La desconexión observada del último canal del dispositivo retira la presencia si aún era la prioritaria. Una red silenciosa puede demorar la detección. En ausencia de eventos o ante una pausa, el plazo corto de conexión es de 125 s. Se conserva la última escucha hasta 24 h desde su comienzo, incluso al reanudar o mover la posición. El reproductor descarta las rutas y las canciones locales antes del envío. Una sesión privada mantiene el historial personal en el dispositivo.

Una sesión privada detiene la difusión de actividad de toda la cuenta, también en la integración con Discord en Windows. Su duración se basa en la [sesión privada de Spotify](https://support.spotify.com/es/article/private-listening/). Dura seis horas, salvo desactivación manual o reinicio de la instancia que la inició. El reinicio de otra instancia no la cancela. En navegadores con Web Locks, las pestañas abiertas a la vez forman una sola instancia. Recargar una de ellas mientras otra sigue abierta mantiene la sesión privada. Al liberar el último bloqueo y abrir de nuevo la aplicación comienza otra instancia. Las escuchas personales se conservan. No se publica retroactivamente una pista que empezó en privado al pausar, reanudar o salir del modo privado. Cuando hay una sesión privada completa entre dos consultas, el cambio de versión impide volver a mostrar la selección actual en Openfy y Discord. Ante pérdida de red, la interfaz distingue un cambio local todavía pendiente de uno confirmado. Los demás dispositivos necesitan recibirlo. Windows desactiva la publicación cuando el canal pierde autorización o vence el plazo local. La última autorización HTTP caduca a los 65 s y el canal usa un plazo de 62 s. El servicio tampoco puede borrar publicaciones copiadas por un tercero.

### Biblioteca privada y recuperación

La primera entrada combina el catálogo existente y el remoto. En el selector del perfil se puede recuperar el catálogo de la cuenta en otro dispositivo sin volcar silenciosamente todas sus referencias en la biblioteca común del reproductor. Los cambios de la biblioteca que el usuario ya vinculó activan la sincronización. La asociación local impide mezclar automáticamente datos de otra cuenta. Los conflictos de edición se presentan al usuario. Se compara la revisión de origen antes de reemplazar datos y se evita que una carga inicial vacía elimine una biblioteca remota.

- **Protección normal**. El servicio puede leer los metadatos y aplica acceso exclusivo al titular. Se recuperan al iniciar sesión.
- **Protección avanzada**. Web Crypto cifra el catálogo con AES-GCM y una clave de 256 bits. Hay que guardar el código de recuperación fuera del equipo. Una sesión nueva necesita ese código para descifrar. La contraseña y la recuperación de correo no lo sustituyen. Las publicaciones elegidas siguen siendo visibles según sus permisos. El tamaño y la existencia de la copia pueden ser visibles para el operador.
- **Cierre y eliminación**. Se pueden revisar y revocar sesiones. La eliminación requiere volver a identificarse, escribir el usuario y decidir qué conservar en el dispositivo. Se comprueba la revisión antes de eliminar y se retiran los datos de la cuenta. Una baja incompleta en el proveedor de identidad deja una marca de eliminación ligada al resumen del UID durante 30 días para terminarla mediante `identity/cleanup`. Verificar por separado las identidades vinculadas. No se eliminan copias que el titular ya exportó ni archivos de otros dispositivos.

Las credenciales de sesión, el catálogo y los datos protegidos de la vista se separan por servicio y cuenta en el almacén local. En Web/PWA, IndexedDB guarda una clave no exportable para proteger registros sensibles. En Android, `FriendsStore.kt` cifra cada registro con una clave envuelta por Android Keystore y recupera una sola vez la sesión del panel anterior. En iOS, `FriendsStore.swift` cifra cada registro con AES-GCM y una clave del llavero ligada al dispositivo, y recupera una sola vez la sesión anterior con una página temporal. En Windows, `FriendsStore` protege cada registro con `DataProtectionProvider` para el usuario local. La primera apertura con el almacén anterior utiliza su origen local de WebView2 para recuperar la sesión, la asignación de biblioteca, el índice, el desbloqueo y las invitaciones pendientes. Tras confirmar las escrituras retira las copias anteriores y descarta la caché de imágenes, que se repuebla tras comprobar permisos. En el iPhone se conserva en un [elemento del llavero limitado a ese dispositivo](https://developer.apple.com/documentation/security/ksecattraccessibleafterfirstunlockthisdeviceonly) y se importa en Web Crypto sin permiso de exportación. Solo el simulador de pruebas sin firma puede sustituirlo por un archivo temporal protegido si faltan los permisos de llavero. Un fallo de persistencia descarta la sesión local y solicita revocar el acceso recién creado. Esto no implica aislamiento de hardware ni protege frente a código que ya se ejecute con los permisos del mismo origen. No se deben compartir perfiles del sistema operativo entre personas que necesiten aislamiento.

### Conectar cerca

El QR y el código de invitación de Amigos usan `openfy-social:v1:`. Los enlaces de perfil y de lista usan `openfy-social://profile/` y `openfy-social://playlist/` con identificadores opacos de 32 dígitos hexadecimales. Solo se aceptan destinos conocidos, sin parámetros que cambien el servidor. El [emparejamiento de la biblioteca por LAN](lan-sync.md) es independiente.

En Android, iOS y equipos Windows compatibles, con ambos paneles abiertos y permiso de Bluetooth, se intercambia por BLE un identificador de 16 bytes que rota cada 75 segundos y caduca a los 90. Se detiene la búsqueda y el anuncio al salir o perder el primer plano. El perfil permitido aparece al resolver el encuentro. No se intercambian audio, ubicación ni identificadores permanentes en el anuncio. Un equipo sin soporte de anuncio puede usar el código. En ausencia de Internet se puede conservar el encuentro o intercambiar la invitación para resolverla al recuperar conexión. La resolución valida caducidad, participación y bloqueos. No se acepta una solicitud automáticamente. Una invitación se trata como un dato que solo debe recibir la otra persona.

El emisor puede cancelar el QR que tiene en pantalla. Quien descarta un encuentro por proximidad también retira su confirmación. Si falta red, se conserva la cancelación pendiente en el dispositivo y se reintenta al reconectar. Hay que esperar la confirmación del servidor para que sea efectiva. El servicio conserva una marca de uso hasta el vencimiento para evitar que un envío retrasado reactive el encuentro. Descartar un QR recibido lo quita solo del dispositivo que lo recibió.

Los teléfonos usan sus lectores de cámara nativos. Windows abre su propio lector y la web pide [permiso de cámara](https://developer.mozilla.org/en-US/docs/Web/API/MediaDevices/getUserMedia). Ambos admiten también una imagen con el QR. Se detiene el vídeo al cerrar, cambiar de vista o perder la visibilidad. En Windows el proceso Node decodifica cada muestra con `jsqr` (`social/windows/node.ts`) y nada sale del equipo. El lector descarta los códigos de vinculación LAN y solo se envía el identificador de invitación. El [anuncio GATT de Windows](https://learn.microsoft.com/en-us/windows/apps/develop/devices-sensors/gatt-server) evita publicar el nombre del PC y requiere roles de central y periférico. En la web la conexión entre personas se realiza por invitación.

### Imágenes, animación y denuncias

Cada cámara abre un menú para ver, elegir o quitar la foto o el banner. Las acciones que necesitan una imagen se desactivan si falta. El recorte se ve mientras se arrastra. El encuadre usa el mismo cálculo para la vista previa y la exportación, con máscara circular para la foto y relación 3:1 para el banner. Admite dos dedos, rueda, teclas de dirección, +/− y zoom del 100 al 300 %. Restablecer vuelve al centro. Cancelar libera el archivo local sin subirlo.

Los efectos animan el fondo generado cuando falta el banner. Al poner una imagen propia se ocultan los controles del fondo y se conserva la preferencia para cuando se quite. Velocidad e intensidad solo aparecen al elegir un efecto. El editor respeta la reducción de movimiento.

La codificación comienza al confirmar. El dispositivo decodifica y limita los recursos antes de subirlos. Convierte la imagen o el vídeo en fotogramas JPEG, sin audio ni el archivo fuente y con límites de hasta 35 000 bytes para el avatar y 900 000 para el banner. Como máximo se generan 60 fotogramas a 10 fps durante seis segundos. El resultado puede tener menos detalle que el original. Se respeta la reducción de movimiento. No se ejecutan HTML, scripts ni estilos enviados por otra persona.

El servicio reutiliza el primer fotograma como portada cuando coincide con la miniatura. Los documentos antiguos siguen admitiendo la miniatura por separado. El cliente intenta conservar los recursos por versión y visitante en una caché acotada. Antes de reutilizar un recurso necesita una autorización de la visita actual. Sin autorización o sin conexión evita presentar contenido protegido de la caché. La primera visita puede necesitar descargar la animación. Los siguientes accesos pueden reutilizar fotogramas. Con poco presupuesto se reduce la descarga antes de interrumpir las funciones esenciales.

Los medios nuevos pasan por la cola de moderación. El operador designado puede revisar denuncias y recursos, aprobar, retirar o suspender según el tipo de caso. Se aplican límites, comprobaciones de formato, filtrado básico de texto y control de duplicados. Las señales automáticas ayudan a priorizar la revisión humana. No hay clasificación automática fiable de lo que representa una imagen. La evidencia temporal se limita a siete días y las denuncias ordinarias y los expedientes resueltos a 30 días. Comprobar el acceso de moderador con una segunda cuenta ordinaria antes de abrir registros.

## Arquitectura

`social/shared/` contiene las reglas de acceso, catálogo, sincronización y cifrado. `social/client/` ofrece una sola interfaz Vue, un controlador de cuenta, transporte y caché. Nuxt la monta bajo demanda en `FriendsSurface.vue`. En las apps la sesión de `social/windows/session.ts` se ejecuta sin página y publica lo que cada una dibuja. `social/native/main.ts` es la única página que se empaqueta: se abre una sola vez, sin mostrarse, para trasladar los registros de versiones anteriores. Se reutiliza la misma lógica para actividad, permisos, exportación, enlaces y reducción de tráfico. El acceso a Bluetooth, cámara, navegador y Discord depende del anfitrión. Las diferencias están en [Paridad](../general/platform-parity.md).

### Formularios nativos

`social/native/forms/` contiene las reglas de cada formulario y publica sus controles: textos, campos, botones, filas, selectores y, si hace falta, un cuadro encima. Cada app los dibuja con sus controles y devuelve la clave, el valor y el número de la última pulsación. La app indica al iniciar la sesión qué formularios dibuja. Son los diez, así que ninguno abre una página web.

| Formulario | Windows | Android | iPhone | Web/PWA |
| --- | --- | --- | --- | --- |
| Acceso y registro | WinUI | Compose | SwiftUI | Vue |
| Editar perfil | WinUI | Compose | SwiftUI | Vue |
| Privacidad y revisión antes de abrir la cuenta | WinUI | Compose | SwiftUI | Vue |
| Cuenta y dispositivos | WinUI | Compose | SwiftUI | Vue |
| Copia de biblioteca | WinUI | Compose | SwiftUI | Vue |
| Playlists publicadas, biblioteca compartida y compartir | WinUI | Compose | SwiftUI | Vue |
| Conectar cerca e invitaciones | WinUI | Compose | SwiftUI | Vue |
| Moderación | WinUI | Compose | SwiftUI | Vue |

La vista previa de los permisos se calcula en `social/client/permissions.ts` con las mismas reglas que el servicio. La web la muestra en una tabla y las apps en una línea por visitante. Solo Windows y la web ancha mencionan Discord.

Las contraseñas nunca vuelven en el estado publicado. Google sigue abriéndose en el navegador del sistema porque exige su propia página de consentimiento.

Al elegir una foto o un banner, la app abre el selector del sistema, guarda el archivo elegido y prepara los JPEG con los límites de `social/client/media.ts`. La sesión solo recibe el resultado, le quita los metadatos y lo envía. El recorte usa el mismo rectángulo en todas las apps y se fija en `tests/fixtures/social-crop-contract.json` (`crop.ts`, `SocialCrop.cs`, `FriendsMedia.kt` y `FriendsMedia.swift`). Cada sistema abre los vídeos con sus propios decodificadores. El iPhone no abre WebM ni Ogg.

`social/service/worker.ts` adapta la API de `social/service/api.ts` a Workers y D1. El servicio de prueba utiliza el mismo enrutador y SQLite independiente de Node. La API de datos usa `POST /v1/<acción>`, sin cookies, sin caché HTTP y con autorización explícita por sesión. El cliente envía un cuerpo `text/plain` con `{session, operation, data}`. Así el navegador no hace una petición OPTIONS previa. La sesión viaja en el cuerpo cifrado por HTTPS, nunca en la dirección, y el servicio no registra cuerpos. El servicio sigue aceptando JSON con `Authorization` y `X-Openfy-Operation`, que usan las aplicaciones anteriores. Si un cliente nuevo encuentra un servicio anterior, vuelve a ese formato. Las rutas públicas siguen comprobando la audiencia en el servidor. El acceso desde varios orígenes permite usar la PWA y vistas locales. CORS no autentica al visitante. El reproductor y su servidor Nitro no se exponen a Internet ni prestan su clave de vinculación.

### Amigos en la app de Mac

La beta de macOS dibuja Amigos con SwiftUI y AppKit, con la app de Windows como referencia de funciones y de texto. El código está en `macos/Openfy/Social/`.

| Pieza | Qué hace |
|---|---|
| `SocialRuntime` | Ejecuta la sesión compartida (`social/mac/session.ts`, que reutiliza `social/windows/session.ts`) en JavaScriptCore, en su propio hilo. Swift aporta la red, los temporizadores, el cifrado y el almacén |
| `SocialStore` | Guarda la sesión, el catálogo y hasta 70 imágenes en archivos sellados con AES-GCM dentro de `social/`, en la carpeta de datos de la app. La clave es un archivo que solo puede leer el usuario. El llavero pediría permiso después de cada actualización de una app sin certificado |
| `SocialModel` | Estado de las vistas y mensajes con la sesión, el reproductor y la biblioteca |
| Vistas nativas | Panel derecho, búsqueda, listas de personas, perfil con banner animado, tarjeta de la barra lateral, resumen de Inicio y cuadros de compartir, denunciar, bloquear y cerrar sesión |
| `SocialNativeForm` | Los diez formularios con los controles compartidos con el iPhone (`FriendsForms.swift` y `FriendsFormMedia.swift`). No se abre ni se empaqueta ninguna página web |
| `SocialScanner` | Lee una invitación con la cámara o desde una imagen. El código no sale del Mac |

El panel mide 408 puntos y se abre sobre la página, que sigue montada. Sobre un perfil toma su paleta. Atrás, Adelante y Esc actúan primero sobre Amigos. Elegir una sección cierra Amigos. Abrir la cola o las letras cierra el panel y deja el perfil. Un formulario que queda detrás del panel conserva lo escrito.

La presencia de Discord obedece a la sesión privada y al permiso de actividad, igual que en Windows: una canción oculta sigue oculta al terminar la sesión privada y un archivo local nunca se publica. Los enlaces `openfy-social://` abren el perfil o la playlist. `SocialBluetooth` es el mismo de iOS.

Las pruebas y las bibliotecas generadas usan siempre `http://127.0.0.1:4188` y un almacén temporal. Nunca llegan al servicio público. `MacSocialTests` recorre el registro, el banner, el panel, los formularios, la sesión privada y el cierre de sesión contra `scripts/social-local.mjs`. El grupo de estabilidad `amigos` repite ese recorrido y busca fugas.

### Eventos y presencia

`GET /v1/events` actualiza la conexión a WebSocket cuando `config.events` vale 1. El Worker remite la conexión a una instancia de `SocialLive` con SQLite y [WebSocket Hibernation](https://developers.cloudflare.com/durable-objects/best-practices/websockets/). La sesión viaja en el primer mensaje sobre WSS, nunca en la dirección. El invitado solo recibe la proyección pública. Los adjuntos de hibernación contienen los identificadores, las suscripciones y la secuencia, sin credenciales. Si el adjunto supera 15 000 caracteres, el estado temporal se guarda en el objeto y se elimina al desconectar. D1 sigue siendo la autoridad de datos y permisos.

El controlador comparte el canal entre vistas. Con Web Locks y BroadcastChannel las pestañas de una instalación web eligen un líder por dispositivo. Sin esas API cada contexto administra su conexión. En segundo plano el cliente cierra el canal salvo si continúa la reproducción remota. El sistema móvil puede suspender la vista web incluso en ese caso. La actividad se publica por el canal abierto y el objeto confirma cada mensaje. Si no hay canal, se envía por HTTP. Las acciones de privacidad se confirman mediante HTTP. Después del commit, el Worker envía al objeto los identificadores afectados. El objeto verifica las sesiones interesadas, aplica la audiencia campo por campo y envía los cambios de presencia o invalida los recursos que deben volver a leerse. Una retirada borra la lista de la pantalla y cancela copias pendientes. Las ediciones cosméticas se aplican al propietario y los terceros las recuperan al reabrir o actualizar el perfil. Cada suscripción indica además qué perfil y qué lista están abiertos. Los avisos de una playlist solo llegan a quien tiene abierta esa lista o el perfil de su autor. El resto la relee al abrirla. El cliente compara hasta veinte perfiles en memoria mediante etiquetas por campo. Las respuestas nunca reutilizan permisos, actividad ni listas de la versión previa.

`hello` y `watch` recuperan el estado actual y las versiones, aunque se hayan perdido eventos. Los avisos se procesan por secuencia dentro de la conexión. Se descartan duplicados y se reinicia el canal ante huecos. Al perder la conexión se oculta el contenido compartido y se deshabilita Discord. La reconexión espera entre la mitad y la totalidad de un retraso exponencial de 1 a 60 s. Una comprobación de transporte cada 50 s usa la respuesta automática del objeto y admite 12 s de margen. No despierta el objeto ni consulta datos. No se sustituye el canal por sondeo HTTP. La recuperación puede incluir la primera página de amistades con `withFriends`. El resto se lee por páginas de 100. El reloj de la interfaz aplica las caducidades localmente.

La entrega de eventos y el commit de D1 son operaciones distintas. Una interrupción entre ambos puede retrasar la invalidación hasta la siguiente validación o reconexión. No se promete borrado remoto de información previamente entregada. Si un cliente anterior consulta la API se mantienen los campos de compatibilidad de frecuencia. Se debe desplegar el servicio compatible antes de distribuir un cliente de eventos.

El esquema `social/service/schema.sql` crea `social_docs` (revisiones, propietario, búsqueda y expiración), `social_limits` (contadores), `social_guard` (control de concurrencia), `social_usage` (bytes de documentos grandes) y `social_capacity` (límite de carga). Tres disparadores actualizan `social_usage` en la misma transacción, por lo que comprobar la capacidad lee una fila. La limpieza recalcula el total una vez al día. Es idempotente y se aplica **solo a la base social**. Se mantiene el esquema de la biblioteca local. El lote D1 verifica las revisiones consultadas antes de confirmar las escrituras relacionadas. Las operaciones mutables que admiten reintento llevan un identificador acotado al dispositivo. La cuenta conserva los ocho últimos durante un día como máximo. No se memorizan respuestas de permisos ni credenciales como resultados de reintentos. El cron limpia elementos temporales cada 15 minutos. El permiso se comprueba aunque no haya pasado el cron.

La biblioteca usa `library/read` y `library/save`. Una copia tiene hasta 24 partes de 350 000 caracteres y se guarda completa en una transacción después de comprobar tamaño, versión y revisión. Repetir el mismo envío tras perder la respuesta no crea otra revisión. `library/prepare` y `library/commit` se mantienen para las aplicaciones anteriores. El rechazo por espacio deja la versión anterior disponible. Los límites de documentos, solicitudes y cuenta pueden agotar la capacidad antes de alcanzar el máximo teórico de partes.

### Escrituras, copias y reutilización

- **Escrituras.** Un cambio en un documento existente actualiza solo las columnas modificadas. Un cambio de canción escribe dos filas, o tres si varía su caducidad. La fecha de limpieza se redondea hacia arriba a la hora, así que el registro puede permanecer hasta una hora más en D1. La lectura sigue aplicando el vencimiento exacto y oculta la última canción a las 24 horas.
- **Copia de la biblioteca.** Los cambios se agrupan durante 90 segundos sin actividad, con un máximo de cinco minutos. Al ocultar la aplicación se intenta guardar lo pendiente. Si el sistema cierra la aplicación antes, los cambios siguen en el dispositivo y se suben al volver. `BACKUP` en `social/shared/policy.ts` fija estos plazos. Al abrir, el cliente compara la revisión y la huella de la última copia confirmada y solo descarga la biblioteca si no coinciden. Una cuenta nueva con protección avanzada no sube nada hasta guardar su código de recuperación.
- **Fotos y banners.** Una imagen de la caché se muestra sin otra petición cuando una respuesta de la visita actual ya autorizó esa misma versión. El permiso se descarta al ocultar la aplicación, perder la conexión o cambiar de cuenta. Sin esa autorización se consulta al servicio. Si el operador pausa los medios, los clientes conectados lo aplican con la siguiente respuesta.
- **Vuelta a la aplicación.** Un mensaje del canal confirma la cuenta, las amistades y las versiones abiertas. Solo se pide lo que haya cambiado. `start` reúne la configuración, el perfil propio y la primera página de amistades. Las acciones que modifican la cuenta devuelven el perfil propio actualizado.
- **Acceso con Google.** La espera entre comprobaciones crece de 3 a 10 segundos y se comprueba de inmediato al volver a la aplicación. Si una comprobación se corta por falta de conexión, como ocurre cuando iOS suspende la app detrás de la página de Google, el intento sigue vigente y se repite a los 3 segundos hasta que caduca o se cancela.

### Playlists por versión y catálogo compartido

El protocolo 1 admite clientes que solicitan la lista completa y lectores condicionales. `social/service/playlists.ts` comprueba el lector, el propietario y los permisos antes de devolver una respuesta. Si el cliente incluye `ifVersion`, una versión válida con el mismo contenido recibe `unchanged` y los permisos actuales. Si cambia la secuencia, la respuesta contiene `order` y solo las canciones nuevas o modificadas desde la versión indicada. La copia necesita además la versión exacta que se confirmó y la comprobación transaccional de las relaciones. Las respuestas HTTP mantienen `private, no-store`.

`social/client/playlist-cache.ts` guarda los metadatos de hasta seis listas y 10 000 canciones en total en memoria, separados por origen y sesión. Expulsa la lista menos reciente al superar el límite. La caché se vacía al cerrar sesión o cambiar de identidad. Los errores invalidan la entrada. Ni una respuesta antigua ni una copia en memoria autorizan reproducir sin red. Las copias privadas confirmadas tienen su propio ciclo de vida.

La vista comprueba la versión y el acceso al abrir, volver al primer plano, reproducir y copiar. Una publicación o retirada relevante invalida la ficha, el índice de seguidas o ambos. La respuesta condicional de suscripciones se calcula sobre la proyección autorizada. No hay comprobaciones cada 20 o 60 segundos ni renovación de presencia cada 90 segundos.

El catálogo común solo reúne datos de canciones publicadas. Cada referencia corta enviada por un editor debe existir en la versión anterior de **su propia lista**. Las altas exigen metadatos completos validados con `portableSong`. No existe una ruta de consulta por identificador de vídeo. Si dos cuentas aportan metadatos distintos para el mismo `videoId`, la variante distinta se conserva dentro de su lista. La biblioteca privada, incluidas las copias con protección avanzada, sigue separada del catálogo social.

- `list:` conserva el orden, las revisiones y la audiencia. Los documentos antiguos con `songs` se leen sin cambios y se convierten al confirmar una edición. No se necesitan cambios de esquema ni un proceso que reescriba las listas existentes.
- `part:catalog:` guarda bloques de hasta 80 canciones con su número de referencias. Una huella de contenido agiliza las coincidencias, siempre con comparación de los campos completos. `part:directory:` asocia cada vídeo a su bloque. Los grupos se dividen al superar 128 claves. Ambos prefijos entran en el contador de capacidad de D1 y están separados de las partes de una biblioteca personal.
- Las referencias se liberan al retirar una lista, moderarla o eliminar la cuenta. La última referencia elimina los metadatos y la entrada del directorio. Los nodos de enrutamiento vacíos no contienen canciones. El lote conserva la publicación anterior ante conflictos o falta de espacio. Una edición de lista puede repetirse hasta cuatro veces si otro autor crea el bloque entre la lectura inicial y la del directorio, o si se rechaza un lote por un cambio simultáneo. Cada intento conserva el identificador de operación y vuelve a comprobar la sesión y la versión de la lista. Un conflicto de versión del editor se devuelve al cliente.

### Identidad

Con una cuenta de Openfy se solicita el correo y la contraseña. Solo al terminar la verificación y volver a entrar se pide el perfil, la privacidad y la protección de la biblioteca. Durante la entrada, el cliente espera a que termine la carga inicial para habilitar las acciones de la cuenta. Una cuenta sin verificar no sube el catálogo.

La verificación que ya hace Firebase proporciona los métodos de acceso. `googleLinked` solo aparece en los datos del titular. **Cuenta y sesiones** muestra **Google vinculado** cuando se ha comprobado y ofrece vincularlo solo si se sabe que falta. Una sesión anterior sin este dato conserva el acceso y omite el aviso hasta la siguiente verificación. No hay una consulta adicional al abrir esta pantalla.

La cuenta tradicional envía contraseña y correo directamente a [Firebase Authentication](https://firebase.google.com/docs/reference/rest/auth). Se exige correo verificado y se permite reenviar la verificación o solicitar recuperación. El servidor comprueba el token mediante `accounts:lookup` y valida la identidad y el proyecto esperado. No se aceptan tokens de otro proyecto. La clave web de Firebase se entrega al cliente por `config`. Debe limitarse a las API necesarias. No concede privilegios de administración.

Google se abre en el navegador del sistema y utiliza [OAuth para aplicaciones web](https://developers.google.com/identity/protocols/oauth2/web-server). El retorno exacto es `<origen HTTPS>/v1/google/return`. La autorización solicita identidad y correo. El estado y la prueba de posesión caducan en cinco minutos. El servicio guarda brevemente el token de identidad hasta que el cliente que inició el acceso lo recoge. No se incluye el token en el enlace de regreso. Cada dispositivo recibe una sesión revocable con vencimiento de 30 días. Vincular identidades y eliminar la cuenta requieren autenticación reciente.

En el piloto, `GOOGLE_AUTH_MODE = "firebase"` usa [createAuthUri](https://docs.cloud.google.com/identity-platform/docs/reference/rest/v1/accounts/createAuthUri) con `CODE_FLOW`. El Worker comprueba el destino, el proveedor y el retorno. Conserva el identificador temporal de Firebase en D1 y devuelve un identificador distinto al cliente para consultar el resultado. Al recibir el código, [signInWithIdp](https://docs.cloud.google.com/identity-platform/docs/reference/rest/v1/accounts/signInWithIdp) comprueba la sesión original. Después se retira ese identificador de Firebase y el resultado queda disponible una sola vez. Este modo evita guardar un secreto OAuth de Google en el Worker. Sigue disponible el intercambio directo para instalaciones que ya tienen su propio cliente web y sus dos secretos.

El [correo de asistencia de Google](https://support.google.com/cloud/answer/15544987) puede ser visible en el consentimiento. En el piloto se comprobó desde el selector de cuentas que, al pulsar **openfy.workers.dev**, la ficha **Información para el desarrollador** mostraba como único contacto el buzón de asistencia. Google puede mostrar el dominio hasta verificar la marca. Revisar esa ficha después de cambiar de cliente OAuth o de dominio. Para revisar denuncias se usa el UID de la identidad de Firebase verificada del operador. La dirección de correo personal y ese UID no forman parte del perfil público.

El botón **Cancelar acceso con Google** descarta el intento. Si el proveedor devuelve una denegación, el cliente puede reintentar sin esperar al vencimiento. La respuesta del navegador no incluye datos de la cuenta y retira los parámetros de la dirección. La propia página de retorno [intenta cerrar la ventana](https://developer.mozilla.org/en-US/docs/Web/API/Window/close) que abrió la web. En el navegador del sistema puede ser necesario volver manualmente a Openfy. La confirmación la obtiene siempre la aplicación de origen mediante la prueba de posesión.

## Presupuesto sin cobros

El piloto usa [Firebase Spark sin cuenta de facturación](https://firebase.google.com/docs/projects/billing/firebase-pricing-plans) para identidad y [Workers Free](https://developers.cloudflare.com/workers/platform/limits/) con [D1 Free](https://developers.cloudflare.com/d1/platform/pricing/) para los datos. Usar exclusivamente cuentas sin medio de pago ni plan de pago activado. No cambiar a Blaze, habilitar almacenamiento facturable, comprar un dominio ni activar productos con excedentes de pago. Si el alta exige facturación, se detiene el alta y se mantiene la biblioteca local operativa. No hace falta un CDN público de fotos. La autorización se comprueba en cada lectura y se conservan en el dispositivo los datos reutilizables.

Las cifras siguientes son referencias para revisar antes de abrir el servicio. El proveedor puede cambiarlas. En el plan gratuito de Workers la referencia es 100 000 solicitudes diarias y 10 ms de CPU por solicitud. D1 dispone de 5 millones de filas leídas y 100 000 escritas por día, con [límites por base y consulta](https://developers.cloudflare.com/d1/platform/limits/) de 500 MB por base gratuita y 50 consultas por invocación. También se aplican los [límites de autenticación y correo de Firebase](https://firebase.google.com/docs/auth/limits). Las cuotas de la cuenta se comparten con otras aplicaciones. Las restricciones internas de Openfy reducen el consumo, pero no pueden comprobar por sí solas el contrato de facturación del operador.

| Recurso | Adaptación de Openfy |
|---|---|
| Actividad | Presupuesto interno de 58 000 unidades estimadas de escritura por día UTC. Solo se publican cambios. Al agotarlo se permite retirar la presencia previa y se suspende la publicación hasta el día siguiente. |
| Canal de eventos | Un objeto SQLite, hasta 500 conexiones, 120 mensajes de aplicación por conexión y minuto, hasta 500 perfiles y 500 listas por suscripción. Errores y sobrecarga cierran el canal y activan reconexión con espera aleatoria. |
| Imágenes | Presupuesto interno mensual de 20 000 000 000 bytes con reserva del 5 % hasta 1 GB. Según el margen por visita se usa animación completa, ligera, a petición, imagen estática o ningún recurso. No es una tarifa del proveedor |
| Capacidad | Límite interno de 350 000 000 bytes para documentos grandes. Se rechazan antes los medios al alcanzar el 80 % y las publicaciones al 90 %. Se deja margen para bibliotecas y operaciones de control. Hay que vigilar por separado el tamaño físico de índices, páginas libres y otras tablas |
| Protección del servicio | Límites por minuto para operaciones sensibles y reintentos acotados. Si el proveedor interrumpe la API, una acción remota no se da por confirmada. La reproducción local continúa |

### Qué ahorra la caché y cuándo cuesta más

El 31 de diciembre de 2026 se comparó la revisión con caché y sondeo `62031534` con `e6c902ea` en instalaciones aisladas. Las cifras de este apartado proceden de cuentas e imágenes ficticias. Los bytes suman los cuerpos JSON de ida y vuelta antes de la compresión de transporte. Se excluyen cabeceras, OPTIONS, TLS y tráfico del reproductor.

En Chromium, `node scripts/bench-social.mjs --test` recorre el alta, la foto y el banner, la apertura del perfil, la publicación de 80 canciones y la reapertura de la ficha. Las tres repeticiones de cada versión coincidieron. Se pasó de 37 a 19 POST y de 252 460 a 130 465 bytes. La lectura de `me` pasó de 11 a 6. En este recorrido del propietario se evitaron nueve lecturas de medios y dos lecturas de cada una de las rutas `subscriptions` y `playlist`. No se presupone el mismo ahorro para la primera visita de otra persona.

Con `--playlists`, Miniflare ejecuta el Worker y cuenta las filas que devuelve D1 en cada sentencia. El lector abre una lista de 80 canciones, la mantiene visible diez minutos simulados, inicia cinco reproducciones y confirma una copia. El ensayo incluye las comprobaciones de estado de un lector sin amistades ni publicaciones de actividad. En los cambios de permisos y de orden se incluyen la escritura del propietario y la siguiente lectura del visitante.

| Operación | POST antes → ahora | Bytes antes → ahora | Filas leídas antes → ahora | Filas escritas antes → ahora |
|---|---:|---:|---:|---:|
| Primera publicación | 1 → 1 | 17 200 → 17 215 | 17 → 28 | 13 → 19 |
| Lectura inicial | 1 → 1 | 16 860 → 16 860 | 6 → 10 | 0 → 0 |
| Diez minutos, incluida la lectura inicial y la copia | 50 → 35 | 626 042 → 28 346 | 282 → 222 | 0 → 0 |
| Cambiar el permiso de copia | 2 → 2 | 34 108 → 2 004 | 35 → 38 | 10 → 10 |
| Añadir una canción e invertir el orden | 2 → 2 | 34 530 → 3 563 | 35 → 46 | 10 → 14 |
| Retirar la lista y comprobar la denegación | 2 → 2 | 176 → 190 | 31 → 53 | 8 → 15 |

Se midió también la suma de las claves y los cuerpos de `list:`, `part:catalog:` y `part:directory:`, sin índices ni páginas libres. Una lista aislada creció de 17 014 a 24 710 bytes por el directorio y los contadores. Diez listas con las mismas 80 canciones pasaron de 170 140 a 50 026 bytes. Una lista adicional con 40 canciones coincidentes y 40 nuevas añadió 13 821 bytes frente a 17 061. La repetición de canciones determina el ahorro. La retirada de la última lista devolvió los bytes al punto de partida.

En la revisión con sondeo, cada hora con una playlist abierta y sin interacción añadía hasta 180 consultas. Con el canal de eventos esa vista no envía consultas de actualización por tiempo transcurrido. Las comprobaciones de transporte se comparten entre las vistas activas.

Para repetir la comparación, usar la web de cada revisión con su servicio. En una copia aislada de la revisión anterior, añadir únicamente los dos scripts de medición y la instrumentación de `test-social-d1.mjs`. Ejecutar los mismos comandos con `--legacy` solo en esa copia. La opción cambia las acciones del cliente de prueba, no restaura el modelo de datos anterior.

### Referencia anterior con sondeo y 100 personas

El simulador y el Worker de prueba reciben el mismo UID ficticio de moderación, independiente del nombre público del perfil. El 31 de diciembre de 2026 se repitieron las tres mediciones de la tabla con `--firebase-google --day --media`. En ese modo también se prueba el intercambio gestionado de Google antes de los ensayos. La carga posterior utiliza identidades simuladas y D1 local. El conteo de la jornada empieza después de las comprobaciones iniciales de acceso.

Se ejecutó `scripts/test-social-d1.mjs` con `--day --media`, Miniflare 5.20261217.1 y el Worker real con proveedores de identidad simulados. Se usaron 100 cuentas ficticias, una cuenta de moderación, diez amistades por persona, 100 listas y dos versiones del catálogo por persona. Se compararon una, dos y cuatro horas de escucha en un día UTC. Al principio de cada ensayo se consultaba Amigos cada 30 segundos y se comprobaba la sesión al actualizar la lista o al pasar 45 segundos desde la última consulta. Se renovaba la actividad cada 90 segundos, se cambiaba de canción cada 180 y se hacían diez visitas por persona y hora a un perfil y una lista. Cada visita de la simulación lee el perfil y la playlist una vez. Cada banner de ensayo tenía 30 fotogramas de 480 × 160 y 452 058 bytes. Se aprobaron los 100.

| Medición local | Una hora | Dos horas | Cuatro horas |
|---|---:|---:|---:|
| Solicitudes POST | 17 302 | 32 302 | 60 245 |
| Solicitudes con OPTIONS estimado, caché de 2 h | 18 805 | 33 805 | 62 248 |
| Solicitudes con OPTIONS estimado, caché de 10 min | 21 305 | 39 005 | 72 115 |
| Filas leídas / escritas | 703 652 / 36 318 | 1 293 684 / 52 318 | 2 006 621 / 78 315 |
| Tamaño de la base | 47,5 MB | 47,5 MB | 47,5 MB |
| Máximo de consultas a D1 por petición | 21 | 22 | 21 |
| Peticiones de medios / revalidaciones desde caché | 1 000 / 500 | 2 000 / 1 500 | 4 000 / 3 500 |
| Cuerpos de respuesta de medios | 226 089 500 bytes | 226 158 500 bytes | 226 296 500 bytes |
| Fotogramas enviados | 15 000 | 15 000 | 15 000 |

Se visitaron cinco perfiles diferentes por persona y se repitieron las visitas. En dos horas se reutilizó el 75 % de los banners tras validar el acceso. Las escrituras de D1 consumieron el 52,3 % de la referencia diaria y las solicitudes estimadas, entre el 33,8 % y el 39,0 % según la caché. En las primeras dos horas todas las renovaciones se aceptaron con la frecuencia habitual. Con 100 personas nuevas cada día, perfiles distintos en cada visita, más equipos por cuenta o bibliotecas mayores, el resultado cambiará.

Se midieron los POST en el Worker local. Las filas con OPTIONS suman las comprobaciones previas de CORS estimadas por dispositivo y ruta. Se usaron las dos horas indicadas en [Access-Control-Max-Age](https://developer.mozilla.org/en-US/docs/Web/HTTP/Reference/Headers/Access-Control-Max-Age) y una segunda simulación con diez minutos. Un navegador puede desalojar entradas antes. Esta caché solo guarda el permiso para enviar la petición. La respuesta con datos personales se vuelve a autorizar en cada lectura.

En la revisión anterior al catálogo común se ensayaron dos variantes del tráfico. Con Amigos y estado por separado se estimaron 86 849 solicitudes en cuatro horas con la caché de dos horas y 98 849 con la de diez minutos. Agruparlos ahorró un 28,3 % y un 27,0 %, respectivamente, con las mismas 78 210 escrituras. También se verificó que al ocultar una escucha o bloquear a alguien, la lista recibida junto con el estado aplica los mismos permisos que una consulta separada.

En la segunda variante de esa revisión, también de cuatro horas, cada cambio de canción se publicó de forma independiente antes de la consulta periódica. Se registraron 67 823 POST, 2 031 459 lecturas y 78 210 escrituras. Al sumar las solicitudes OPTIONS estimadas, el total llegó a 69 826 con dos horas de caché y a 79 726 con diez minutos. En este último escenario quedaron 20 274 solicitudes de la referencia diaria para el resto de operaciones. Este margen se comparte con cualquier otra aplicación de la cuenta.

La medición anterior corresponde al cliente con sondeo. Los ensayos son locales y no miden la latencia de Internet, el correo real, las interrupciones del sistema móvil ni el uso de CPU de un Worker publicado. Antes de ampliar el piloto, contrastar la duración, CPU, latencia y las [métricas de D1](https://developers.cloudflare.com/d1/worker-api/return-object/) con los datos de Cloudflare. Suspender cargas de medios o actividad si se superan los presupuestos. Mantener siempre desactivada la facturación.

El ensayo de cuatro horas comprueba los cambios de frecuencia con el presupuesto real del servicio. Los 100 clientes entraron en actualización lenta entre los minutos 151 y 153, publicaron solo al cambiar la canción a partir de los minutos 195 a 197 y pausaron la publicación entre los minutos 228 y 231. Se comprobó que al agotar este presupuesto aún se podía ocultar toda la actividad, que otra cuenta dejaba de verla y que la frecuencia se restablecía al día siguiente. El tiempo de escucha por sí solo no fija estos umbrales. Las comprobaciones posteriores al agotamiento se hacen fuera de los totales de la tabla. Los identificadores de prueba y el orden de las peticiones simultáneas pueden producir pequeñas variaciones en las lecturas y el número de páginas de la base.

### Comparación con WebSocket y 100 cuentas

Este apartado compara el sondeo con la primera versión por eventos, `e1a84c11`. Las cifras del código actual están en [Ahorro posterior](#ahorro-posterior-sobre-la-versión-por-eventos).

El 31 de diciembre de 2026 se ejecutaron los dos protocolos en Miniflare y D1 locales. Cada persona tiene diez amistades, cambia de canción cada tres minutos y visita diez perfiles, banners y playlists por hora. Se usa una sola instancia de `SocialLive`. La variante con eventos abre 100 conexiones y reconecta 20 de ellas después de 15 minutos simulados. Las visitas breves cambian la suscripción en ese canal. La prueba mantiene las diez amistades suscritas durante las visitas para medir la distribución simultánea. Incluye los accesos de cada reconexión y los cambios de biblioteca, además de las altas y las cargas iniciales. Los HTTP medidos excluyen OPTIONS. Las lecturas y escrituras incluyen el trabajo adicional del objeto sobre D1.

| Métrica | Una hora | Dos horas | Cuatro horas |
|---|---:|---:|---:|
| HTTP con sondeo → eventos, incluidas aperturas | 17 302 → 7 542 | 32 302 → 12 542 | 60 245 → 22 542 |
| HTTP con OPTIONS estimados a 10 min | 21 305 → 10 965 | 39 005 → 17 965 | 72 115 → 31 965 |
| Filas leídas antes → ahora | 703 652 → 272 785 | 1 293 684 → 421 835 | 2 006 621 → 718 020 |
| Filas escritas antes → ahora | 36 318 → 30 338 | 52 318 → 40 338 | 78 315 → 60 339 |
| Mensajes entrantes de aplicación | 2 240 | 4 240 | 8 240 |
| Mensajes salientes incluidos acuerdos y respuestas | 22 275 | 44 275 | 88 275 |
| Avisos de cambio entregados | 20 035 | 40 035 | 80 035 |
| Bytes de mensajes, ambos sentidos | 9 581 885 | 18 997 885 | 37 829 885 |
| Comprobaciones de transporte estimadas | 7 200 | 14 400 | 28 800 |
| Solicitudes al objeto estimadas para cuota | 4 304 | 6 764 | 11 684 |
| Suma de tiempos de manejadores locales, s | 19,709 | 37,776 | 73,435 |

En una repetición de una hora con 100 cuentas y `--firebase-google` en ambos casos, la carga útil total pasó de 371 189 143 a 284 858 399 bytes (23,3 % menos). Las altas y lecturas de medios sumaron 271 415 400 bytes en cada caso. Sin esas dos rutas, se pasó de 99 773 743 a 13 442 999 bytes (86,5 % menos). Los banners supusieron el 95,3 % del total final en este arranque con caché fría. Las visitas repetidas a los mismos banners validaron el acceso antes de reutilizar los datos.

El registro `TRAFFIC` suma los cuerpos JSON HTTP de ida y vuelta, los mensajes de aplicación WebSocket medidos y 57 600 bytes estimados para 7 200 pares de ping y pong. Excluye cabeceras, compresión, el intercambio de apertura y el audio. En esta repetición las lecturas de D1 fueron 703 775 y 272 844, incluidas las del objeto. El orden de las publicaciones concurrentes y sus reintentos puede variar levemente entre ejecuciones.

Los mensajes de aplicación y los tiempos se midieron en el ensayo acelerado. Las comprobaciones de transporte se calculan aparte con 100 conexiones a intervalos de 50 s. La estimación para la cuota del objeto suma llamadas al objeto y una solicitud por cada veinte mensajes entrantes, incluidas esas comprobaciones como margen. Las respuestas salientes no se cuentan en esa cuota. Las cifras de HTTP con OPTIONS usan la caché de diez minutos de la comparación anterior y suman las aperturas. No incluyen el audio ni otras aplicaciones de la cuenta.

Según [los precios de Durable Objects](https://developers.cloudflare.com/durable-objects/platform/pricing/), Free admite SQLite, 100 000 solicitudes diarias y 13 000 GB·s diarios. Un solo objeto con 128 MiB activo durante cuatro horas completas representa 1 800 GB·s. Si permaneciera activo las 24 horas serían 10 800 GB·s. Son escenarios conservadores para una instancia. La suma de tiempos locales puede solaparse y omite los intervalos hasta hibernar. Solo las métricas del proveedor permiten conocer la duración facturable. No se creó un producto de pago para medirla.

En diez minutos con una playlist abierta, cinco reproducciones y una copia, los POST de lectura pasaron de 35 a 7, los bytes JSON de 28 346 a 18 378 y las filas D1 de esas rutas de 222 a 54, con cero escrituras en ambas revisiones. El canal de eventos se mide por separado en la tabla. Los perfiles cosméticos no disparan mensajes a los visitantes. Las fotos y banners conservan su identificador de caché hasta que cambian.

### Ahorro posterior sobre la versión por eventos

El 31 de diciembre de 2026 se repitió el mismo ensayo local con 100 cuentas sobre la versión por eventos `e1a84c11` y el código actual. Incluye las altas y la carga inicial. Las cifras de OPTIONS, comprobaciones de transporte y cuota del objeto son estimaciones. El servicio del piloto incluye estos cambios desde el 31 de diciembre de 2026. Las aplicaciones instaladas obtienen el resto del ahorro al actualizarse.

| Métrica | Una hora | Dos horas | Cuatro horas |
|---|---:|---:|---:|
| HTTP medido | 7 542 → 4 642 | 12 542 → 6 642 | 22 542 → 10 642 |
| HTTP con OPTIONS estimados a 10 min | 10 965 → 4 642 | 17 965 → 6 642 | 31 965 → 10 642 |
| Filas leídas | 272 785 → 141 588 | 421 835 → 236 522 | 718 020 → 426 572 |
| Filas escritas | 30 338 → 12 738 | 40 338 → 16 838 | 60 339 → 25 038 |
| Solicitudes al objeto estimadas para cuota | 4 304 → 2 407 | 6 764 → 2 967 | 11 684 → 4 087 |
| Mensajes entrantes de aplicación | 2 240 → 4 240 | 4 240 → 8 240 | 8 240 → 16 240 |

La actividad pasa de HTTP al canal, por lo que aumentan los mensajes entrantes. Cada veinte cuentan como una solicitud del objeto. También crece el tiempo de sus manejadores. En cuatro horas se midieron 8,9 GB·s antes y 17,6 GB·s ahora en el equipo local, con otras pruebas en marcha. Es una suma de tiempos locales, no la duración facturable. Hay que contrastarla con las métricas de Cloudflare después de desplegar.

`--extended` añade vueltas a la aplicación, cambios de biblioteca repartidos, fotos de perfil y cambios de relación. En una hora se pasó de 17 743 a 6 543 peticiones HTTP, de 705 815 a 200 784 lecturas, de 49 338 a 16 238 escrituras y de 5 339 a 3 052 solicitudes estimadas al objeto.

Con `--previous-client` las aplicaciones anteriores mantienen sus 7 542 peticiones en una hora sobre el servicio actual. Las lecturas bajan a 153 251 y las escrituras a 15 438. Ese ahorro llega al desplegar el servicio. El resto necesita el cliente nuevo.

En `bench-social.mjs --test` el recorrido pasó de 19 a 10 POST y de 130 465 a 117 726 bytes. Con `--playlists`, la primera publicación escribe 14 filas, el cambio de permiso 4, la edición con una canción nueva 8 y la retirada 12.

Una prueba con peticiones entre orígenes en Chromium y WebKit confirmó que el formato `text/plain` no genera OPTIONS y que el anterior sí.

## Desarrollo y verificación

### Abrir dos perfiles en este equipo

Con la web compilada mediante `npm run build` y Chromium de Playwright disponible, ejecutar desde la raíz en PowerShell con el Node del proyecto.

```powershell
& (Get-Content .openfy-runtime.json -Raw | ConvertFrom-Json).nodePath scripts/preview-social.mjs --test
```

Se abren dos ventanas privadas de Chromium. Nadia y Diego tienen bibliotecas temporales separadas, estilos de perfil distintos, una última escucha ficticia y una playlist visible para sus amigos. El programa comprueba el acceso antes y después del seguimiento mutuo. Para ver el efecto de los permisos, abrir **Mi perfil** en una ventana y consultar ese perfil desde la otra. Se puede desactivar el seguimiento de la playlist o permitir una copia. Los títulos de muestra son ficticios, sin archivos de audio. No introducir información personal.

El servicio social de esta prueba se guarda en memoria y los tres servidores se enlazan únicamente a `127.0.0.1` en puertos temporales. Al cerrar las dos ventanas o pulsar Ctrl+C se descartan las bibliotecas de prueba. No se cambia la configuración de la aplicación instalada.

Para ensayar una compilación aislada, define `OPENFY_TEST_SERVER` con la ruta de su `server/index.mjs`. Tanto la vista previa como `bench-social.mjs` usan ese archivo o, si se omite la variable, `.output/server/index.mjs`. Ambos recorridos abren el selector desde «Compartir playlist» y distinguen el botón de publicación dentro del diálogo.

Con `node scripts/preview-social.mjs --test --check` el recorrido se ejecuta sin ventanas. Se abre Amigos sobre el perfil de la otra persona, se comprueban el color del panel y la conservación del perfil al cerrar. Se sigue la playlist de Nadia y se verifica que el cambio de nombre desde su biblioteca llega a Diego sin crear una copia. Después, Nadia activa la sesión privada y se cierran su ventana y el proceso de su reproductor. Diego abre la lista con sus dos canciones y no ve la última escucha.

La prueba abre un tercer reproductor con una biblioteca vacía. El invitado puede ver la ficha pública de Nadia, pero no su playlist de amigos. Al entrar con la cuenta de Nadia se recupera el catálogo privado. Cuando ella retira la publicación desde ese equipo, la lista que Diego ya tenía abierta deja de mostrar las canciones y conserva la opción de volver a comprobar el acceso. La copia privada de Nadia sigue disponible.

### Pruebas por componente

Las pruebas de recuperación combinan 80 favoritos remotos y 30 del dispositivo con 10 en común en los dos modos de protección. Se recuperan 100 favoritos distintos, también después de reintentar y reconectar el primer equipo. Una playlist mixta de 50 entradas mantiene las 50 en su dispositivo de origen y solo 40 de catálogo en la copia de la cuenta. Las pruebas de permisos recorren las seis audiencias, las tres opciones de copia, la aparición en el perfil y los dos tipos de cuenta. También comprueban el bloqueo, la retirada de una lista mientras el lector confirma una copia y la cancelación de un QR sin red.

Usar el Node privado de `.openfy-runtime.json`. Desde la raíz, iniciar el servidor de prueba en `http://127.0.0.1:4188`. Para una prueba manual de web, configurar `NUXT_PUBLIC_SOCIAL_ORIGIN=http://127.0.0.1:4188` únicamente en el proceso aislado de Nitro. En el diagnóstico nativo se inyecta el origen de prueba antes de iniciar la sesión. Compilar esas pruebas sin fijar un origen público. El parámetro `--test` es obligatorio. `--memory` descarta los datos al detener el proceso. Sin ese parámetro se utiliza `output/social/loopback.sqlite`. El correo reservado del operador local es `moderador@example.test`. Este modo nunca debe abrirse a la red ni recibir contraseñas reales. La autenticación de ensayo solo se acepta en loopback IPv4.

```powershell
node scripts/social-local.mjs --test --memory
```

En otra terminal, con el mismo Node y los SDK privados, ejecutar lo que corresponda.

```powershell
node node_modules/vue-tsc/bin/vue-tsc.js -p social --noEmit
npm run typecheck
npm test
npm run build
npx playwright test tests/e2e/social.spec.ts
node scripts/bench-social.mjs --test
node scripts/build-scenes-player.mjs desktop/Openfy.Windows/Assets/ScenesPlayer
node scripts/build-recap-player.mjs desktop/Openfy.Windows/Assets/RecapPlayer
node scripts/build-social.mjs desktop/Openfy.Windows/Assets/Social
node scripts/test-windows-social.mjs
node scripts/test-android-social.mjs
dotnet test desktop/Openfy.Tests -c Release
node scripts/build-scenes-player.mjs ios/build/scenes-player --mobile
node scripts/build-social.mjs ios/build/social
Push-Location android
.\gradlew.bat :app:testDebugUnitTest :app:assembleDebug :app:assembleDebugAndroidTest
Pop-Location
```

El test de dispositivo Android usa `adb reverse tcp:4188 tcp:4188` y el argumento `socialPort=4188` solo en depuración. La prueba recorre el panel, los diez formularios nativos sin abrir ningún navegador, la recuperación de la sesión y su cierre. `node scripts/test-android-social.mjs` comprueba antes la misma sesión en la JVM. El diagnóstico de Windows se ejecuta en espacio de trabajo de pruebas con `--social-check --social-test-port 4188`. `tests/e2e/social-records.spec.ts` comprueba en Chromium y WebKit el traslado de los registros anteriores. En iOS `ios.yml` genera la sesión antes de XcodeGen y abre el servidor de prueba del simulador para `SocialTests`. Ejecutar el workflow con `publish=false` y sin etiqueta. La condición de compilación `OPENFY_SOCIAL_LOOPBACK` solo se añade para pruebas. Comprobar la apertura, el registro, el perfil y la reapertura además del contrato compartido. Verificar BLE con dos teléfonos físicos, el paso a segundo plano y la revocación de permisos antes de anunciar compatibilidad entre modelos.

Para probar el Worker sin cuentas externas, usar Wrangler y Miniflare instalados en un directorio de herramientas separado. Se usó Wrangler 4.177.0. Estos comandos no crean recursos remotos. Sustituir `$tools` por el directorio de herramientas que contiene `node_modules`.

```powershell
$wrangler = Join-Path $tools 'node_modules/wrangler/bin/wrangler.js'
$miniflare = Join-Path $tools 'node_modules/miniflare'
node scripts/test-social-d1.mjs $miniflare
node scripts/test-social-d1.mjs $miniflare --browser
node scripts/test-social-d1.mjs $miniflare --firebase-google --browser
node scripts/test-social-d1.mjs $miniflare --playlists --poll
node scripts/test-social-d1.mjs $miniflare --firebase-google --events --playlists
foreach ($hours in 1,2,4) {
  node scripts/test-social-d1.mjs $miniflare --firebase-google --events --day --media "--hours=$hours"
}
node scripts/test-social-d1.mjs $miniflare --firebase-google --events --previous-client
node scripts/test-social-d1.mjs $miniflare --firebase-google --events --day --media --hours=1 --previous-client
node scripts/test-social-d1.mjs $miniflare --firebase-google --events --day --media --hours=1 --extended
node scripts/test-social-d1.mjs $miniflare --day --media
node scripts/test-social-d1.mjs $miniflare --day --media --hours=2
node scripts/test-social-d1.mjs $miniflare --day --media --hours=4
node scripts/test-social-d1.mjs $miniflare --day --media --hours=4 --independent
node scripts/test-social-d1.mjs $miniflare --day --media --hours=4 --separate
node $wrangler d1 execute openfy-social --local --config social/wrangler.example.toml --file social/service/schema.sql --persist-to output/social/d1
node $wrangler deploy --dry-run --config social/wrangler.example.toml --outdir output/social/worker
```

`--previous-client` usa el formato y las acciones de las aplicaciones anteriores contra el servicio actual. `--extended` requiere `--events --media`.

El escenario estándar combina las consultas de estado, actividad y Amigos que coinciden en el mismo ciclo. `--independent` separa la llamada de cada cambio de canción del ciclo de actualización. `--separate` reproduce la pauta anterior con Amigos y estado por separado para comparar el consumo. Las dos opciones se excluyen entre sí.

La opción `--browser` requiere la web compilada y los navegadores Chromium y WebKit de Playwright. Usa el Worker y D1 locales con peticiones de identidad simuladas. Comprueba la creación de la cuenta, el rechazo antes de verificar, el reenvío de verificación, la solicitud de recuperación, la cancelación y el vínculo con Google, el cierre de las ventanas y el acceso al mismo perfil con ambos métodos. No usa una cuenta real ni envía correos. Añadir `--firebase-google` para verificar el camino gestionado por Firebase. Sin esa opción se comprueba el cliente OAuth web configurado directamente.

En ambos modos, la prueba de D1 verifica que el primer acceso con Google no crea un perfil por sí solo. Tras crear un perfil de prueba, el operador puede consultar la cola de moderación. Otro usuario recibe 404 y un invitado recibe 401. Se comprueba que ninguno de los dos ve el correo, el UID de Firebase ni el permiso de moderación en el perfil público.

El 31 de diciembre de 2026, con el panel que reduce peticiones, el diagnóstico `--social-check` de Windows completó el registro, el perfil, el menú de imágenes y la reapertura contra el servicio local. `SocialDeviceTest` pasó en los emuladores de Android 10 y API 37 con `socialPort=4188`. En iOS, la [ejecución 53069682411](https://github.com/LuisRivera-end/openfy/actions/runs/53069682411) del commit `6718a46a` pasó las 529 pruebas al segundo intento, incluidas las tres de `SocialTests`. En el primero fallaron una de Recap y otra de Escenas (`testBundledPlayerRendersAndExportsOnWebKit` y `testLocalStudioOpensAndPersistsAnEdit`), las dos al iniciar contenido web en el simulador. Con el mismo código pasaron después, sin causa confirmada. No cubre un iPhone físico.

## Activación del servicio público

La dirección del piloto es pública. El repositorio no incluye los identificadores privados ni los secretos de la instancia. Los pasos siguientes describen una nueva instalación. Para actualizar el piloto existente, conservar el proyecto, la base de datos y los secretos actuales. Verificar la cuenta seleccionada y la versión publicada antes de sustituir el Worker. La configuración de Wrangler debe incluir `LIVE` asociado a `SocialLive` y la migración `social-live-v1` con `new_sqlite_classes`. Conservar cualquier migración anterior. Comprobar el resultado de `wrangler deploy --dry-run`, la audiencia del canal y el cron antes de abrir el registro. La implementación por eventos solo debe distribuirse una vez que `config.events` devuelva 1 y el primer intercambio WSS funcione. Desplegar primero el servicio que entiende tanto `songs` como `tracks`. Las aplicaciones anteriores pueden seguir solicitando listas completas.

1. Confirmar Spark sin facturación y Workers Free sin plan de pago. Crear un proyecto de Firebase independiente con aplicación web. Habilitar correo y contraseña y configurar la verificación y recuperación. Al activar Google, elegir el correo público de asistencia y registrar el retorno exacto. En el piloto es `https://openfy-social.openfy.workers.dev/v1/google/return`. Mantener también el controlador de autenticación de Firebase. Comprobar que el proveedor devuelve el retorno previsto antes de anunciar Google en el cliente.
2. Preparar una [base D1 vacía](https://developers.cloudflare.com/d1/get-started/) llamada `openfy-social` en la cuenta gratuita. Comprobar el subdominio `workers.dev` asignado. La plantilla admite `https://openfy-social.<subdominio>.workers.dev`, sin ruta ni barra final. Definir localmente `OPENFY_SOCIAL_ORIGIN`, `OPENFY_SOCIAL_D1_ID` y `FIREBASE_PROJECT_ID`. Ejecutar `node scripts/configure-social.mjs --check` y luego `node scripts/configure-social.mjs --write`. La validación es de formato. El archivo ignorado `social/wrangler.toml` se crea solo si no existe.
3. Revisar cuenta, nombre de base e identificador antes de usar `node $wrangler d1 execute openfy-social --remote --config social/wrangler.toml --file social/service/schema.sql`. Configurar los [secretos de Workers](https://developers.cloudflare.com/workers/configuration/secrets/) `FIREBASE_API_KEY` y `MODERATOR_FIREBASE_UID` mediante `node $wrangler secret put NOMBRE --config social/wrangler.toml` o el gestor de secretos. El último es el UID de Firebase del operador verificado, sin prefijo. Descomentar `GOOGLE_AUTH_MODE = "firebase"` en `[vars]` para usar el proveedor gestionado. Solo si se elige el intercambio directo, omitir ese modo y guardar también `GOOGLE_CLIENT_ID` y `GOOGLE_CLIENT_SECRET`. Sin ninguno de los dos métodos configurados la aplicación ofrece únicamente acceso por correo. No poner credenciales en el repositorio, el instalador, la línea de comandos ni el historial de compilación.
4. Revisar `node $wrangler deploy --dry-run --config social/wrangler.toml`. Una vez autorizado el despliegue, publicar con `node $wrangler deploy --config social/wrangler.toml`. Ejecutar `node scripts/configure-social.mjs --verify` con los mismos tres identificadores públicos. El comando comprueba el archivo local, CORS, el protocolo de producción y la página de enlaces. Consulta solo `OPTIONS /v1/config`, `POST /v1/config` con JSON `{}` y `GET /open` sin credenciales ni redirecciones. No confirma el plan del proveedor, los permisos de D1 ni la entrega de correos. El Worker rechaza orígenes distintos del configurado. Comprobar el cron de limpieza y los límites del plan.
5. Pasar el mismo origen HTTPS a `NUXT_PUBLIC_SOCIAL_ORIGIN` al iniciar Nitro y a `OPENFY_SOCIAL_ORIGIN` al empaquetar las vistas nativas. En la compilación de distribución de iOS se usa la variable del repositorio `OPENFY_SOCIAL_ORIGIN`. El cliente no necesita la clave secreta de Google ni credenciales administrativas.
6. Probar dos cuentas y un visitante. Revisar correo y Google, vinculación y revocación, recuperación tras reinstalar, bloqueo, ocultación de archivos locales, modo privado entre equipos, permisos de playlists, eliminación y cola de moderación. Comprobar los presupuestos con tráfico de prueba autorizado antes de abrir el registro general. Verificar que la reproducción sin red sigue disponible.

### Actualizar una instancia con el índice de capacidad anterior

La revisión que introduce `social_usage` necesita este orden. Cada paso requiere autorización del operador.

1. Aplicar `schema.sql` a la base existente. Crea el contador y sus disparadores sin modificar los documentos. El Worker anterior sigue funcionando.
2. Desplegar el Worker y comprobar que `config` devuelve `inline: 1` y `events: 1`.
3. Recalcular `social_usage` con la sentencia `RECOUNT` de `social/service/storage.ts`, mediante `d1 execute --command`. El Worker anterior guarda con `INSERT OR REPLACE` y SQLite no activa el disparador de borrado de la fila sustituida. Por eso el contador puede crecer de más entre los dos primeros pasos. Si se omite, lo corrige la limpieza diaria.
4. Retirar el índice antiguo con `DROP INDEX IF EXISTS social_payload`. Antes de este paso las escrituras de documentos grandes mantienen también ese índice.
5. Publicar los clientes nuevos.

El Worker nuevo falla al guardar si falta `social_usage`, por lo que el primer paso no se puede omitir. Para volver al Worker anterior después del cuarto paso, crear antes el índice `social_payload` con la definición de la revisión `e1a84c11`. Después de desplegar otra vez el Worker nuevo, repetir el recuento.

El 31 de diciembre de 2026 se ensayó este orden con los dos paquetes generados por `wrangler deploy --dry-run` sobre una misma base D1 local. Se conservaron la sesión, la biblioteca y la playlist. Sin migrar, el Worker nuevo rechazó el guardado y mantuvo la copia anterior. Tras retirar el índice, el Worker anterior no pudo guardar hasta recrearlo.

### Fragmentos de perfil del piloto verificados el 1 de enero de 2027

La versión `6148b116-2970-4ddb-b0f9-574d53507f9b` de `openfy-social` recibe el 100 % del tráfico. Conserva los nueve enlaces de configuración, Durable Objects, D1 y la tarea de limpieza de cada 15 minutos. El despliegue solo cambió el código del Worker. Se verificaron el SHA-256 del código desplegado, la configuración pública, el rechazo sin sesión y la respuesta del WebSocket. Las pruebas de escritura y de permisos se hicieron en local con cuentas ficticias. Se puede volver a `6b064aca` sin migraciones. Esa versión anterior no permite elegir el inicio.

### Perfil musical del piloto verificado el 1 de enero de 2027

El Worker `openfy-social` atendía el 100 % del tráfico con la versión `6b064aca-67c2-44fe-8f00-3a0470c428b4`, compilada desde `fdaa9760` con Wrangler y minificación. Incorpora la canción de perfil y la primera referencia de catálogo para las portadas. La actualización conserva los nueve enlaces de configuración, el canal de eventos y la limpieza cada 15 minutos. No necesita una migración de D1. Para revertir este cambio se puede restaurar la versión `21093d91` sin modificar el esquema.

Se comprobó que el código servido coincide con el paquete local, que la configuración pública responde a `configure-social.mjs --verify` y que `/v1/me` rechaza las solicitudes sin sesión. El WebSocket respondió a `ping` y completó el cierre con código 1000. El panel de Cloudflare mostró Workers Free activo y sin método de pago antes y después del despliegue.

### Canal del piloto verificado el 31 de diciembre de 2026

El Worker `openfy-social` pasó a la versión `21093d91-c96d-4c97-9a70-c2a276b12d59`, generada desde el commit `200c7aa5`, al 100 % del tráfico. Sustituyó a `59fb9185-28c4-40f6-9e66-ddfc20d34471`. Se aplicaron en orden `schema.sql`, el Worker, el recuento y la retirada de `social_payload`. La base conservó sus documentos y `social_usage` coincidió con la suma real. Después se comprobaron los dos formatos de petición, el rechazo sin sesión, la apertura y el cierre del canal y `configure-social.mjs --verify`. Para volver a la versión anterior hay que recrear antes `social_payload`.

Los párrafos siguientes describen la primera activación de los eventos, ese mismo día, con la versión `59fb9185`.

La migración `social-live-v1` creó el objeto `SocialLive` con SQLite y enlace `LIVE`. Se conservaron D1, los dos secretos, las variables existentes y la limpieza cada 15 minutos. El panel de facturación confirmó Workers Free como única suscripción y la ausencia de método de pago antes y después del despliegue. Se comprobó que el código publicado coincide byte a byte con el paquete local de Wrangler.

En el piloto, `config.events` devolvió 1 y `/v1/events` aceptó WSS con HTTP 101. Con permisos de invitado se comprobó la lectura de un perfil público, la respuesta condicional de una playlist, un aviso espontáneo durante la suscripción, la continuidad de la secuencia, el ping tras 51 segundos, la recuperación tras un corte y la detección de una versión desactualizada. El acceso a datos de cuenta sin sesión devolvió 401 y una sesión inválida cerró el canal con 4001. El cierre ordinario devolvió 1000. En los [sockets con hibernación](https://developers.cloudflare.com/workers/runtime-apis/websockets/#close-events), el objeto debe contestar a la trama de cierre incluso en estado `CLOSING`. Un corte sin trama, identificado por 1006, no se confirma.

La actualización del servidor admite las aplicaciones anteriores. Para dejar de hacer consultas periódicas hace falta una compilación de cliente con eventos. Las pruebas de presencia entre dos cuentas, sesión privada, bloqueo y revocación se ejecutaron con identidades ficticias en Miniflare. La comprobación pública no modificó perfiles ni playlists ni inició una sesión de usuario.

### Contención y reversión

`SOCIAL_DISABLE` en el Worker admite prefijos de acciones separados por comas, por ejemplo `media,near,activity`. El filtro conserva rutas esenciales como retirar medios, cancelar invitaciones, cerrar la detección por cercanía o retirar playlists, activar privacidad, bloquear, denunciar, cerrar sesión y eliminar cuenta. Si el propio proveedor rechaza las peticiones no hay garantía de ejecución remota. Tratar los cambios como pendientes hasta recibir confirmación. Una vez que existan listas con referencias, cualquier versión de reversión debe poder leer tanto `tracks` como `songs`. No volver a un Worker que solo interprete `songs`. Para revertir una versión, volver a la compilación compatible del Worker sin borrar D1, verificar acceso y revocación y después distribuir clientes compatibles. No restaurar datos de cuentas eliminadas ni sobrescribir una biblioteca local para recuperar el servicio.

## Validación que requiere infraestructura o hardware

La prueba local no certifica OAuth de producción, entrega de correos, límites de CPU de un Worker publicado, registro del protocolo por el instalador real, actividad visible dentro de un cliente Discord conectado ni el alcance de Bluetooth entre teléfonos físicos. Las capturas del simulador y los emuladores sirven para la interfaz. La comprobación en dispositivos reales debe especificar modelos, versiones del sistema, conectividad y permisos otorgados.
