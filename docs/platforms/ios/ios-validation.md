# Validación física en iPhone (app nativa iOS)

> **Categoría:** Plataforma · iOS | **Tipo:** Protocolo y validación física | **Estado:** Primera prueba física 0.13.0 superada (2026-12-10, AltStore Classic); capturas del simulador de iOS 26 verificadas por la CI («Capturas iOS»); Source publicada, LiveContainer y funciones de 0.14.0–0.15.0 pendientes | **Código:** `ios/`, `site/scripts/build-altstore-source.mjs`, `.github/workflows/ios.yml`

La app nativa de iOS cuenta con pruebas unitarias automatizadas en el simulador de macOS (`ios/OpenfyTests`), verificación visual de capturas del simulador de iOS 26 en la CI (job **«Capturas iOS»** con `ios/OpenfyUITests`) y pruebas de empaquetado/Source en Vitest, pero el simulador no sustituye la instalación real con SideStore/LiveContainer ni la validación en hardware de reproducción prolongada, descargas sin red, permisos de red local/cámara, vinculación LAN real, Mixup con pantalla bloqueada o procesamiento de audio en dispositivo.

La primera prueba en hardware real se hizo el 2026-12-10 con un `.ipa` de prueba (0.13.0, firma ad-hoc) instalado con **AltStore Classic** (My Apps › +), antes de publicar la release. Las capturas del simulador de iOS 26 están verificadas por la CI. Pendiente en iPhone físico: la ruta por la Source publicada, SideStore, LiveContainer, las comprobaciones de las fases 3–5 (**0.14.0**) y las comprobaciones del rediseño y audio de **0.15.0**.

Para comprobar desde Windows la conexión USB y la interfaz de la app instalada, sigue [la guía de Appium y WebDriverAgent](iphone-appium.md). Puedes ejecutar esa comprobación con una IPA de prueba antes de publicar una versión. Registra por separado los resultados de los recorridos físicos que se describen a continuación.

## Preparación

1. Confirmar que la release (`0.15.0`) está publicada y que `.github/workflows/ios.yml` terminó correctamente con `publish=true` y relanzó `pages.yml`.
2. Anotar modelo de iPhone, versión exacta de iOS (17+), método de instalación (SideStore / AltStore Classic / LiveContainer), modelo de audífonos, fecha y tipo de conexión (Wi-Fi o datos móviles).
3. Tener preparados **SideStore** (instalado con iloader + **LocalDevVPN**), un PC con Openfy en la misma red Wi-Fi para probar la vinculación LAN, un archivo de exportación de Spotify (ZIP o JSON) y archivos locales (`mp3`/`m4a`/`aac`/`flac`) en la app Archivos. Si se va a evaluar esa ruta, tener también **LiveContainer**.

## 1. Source y descarga del `.ipa`

1. Comprobar que `https://luisrivera-end.github.io/openfy/source.json` responde con código HTTP `200` y JSON válido.
2. Tomar el `downloadURL` y el tamaño (`size`) declarados para la versión `0.13.0` en `source.json`.
3. Descargar el `.ipa` desde `downloadURL` y verificar que el tamaño descargado coincide exactamente con el declarado y que su SHA-256 coincide con `SHA256SUMS.txt` de la release.

## 2. Instalación con SideStore

1. Activar **LocalDevVPN**, abrir **SideStore → Sources** y añadir `https://luisrivera-end.github.io/openfy/source.json`.
2. Comprobar que Openfy aparece con su nombre, icono, versión `0.13.0` y sin permisos ni entitlements inesperados (`entitlements: []`).
3. Instalar Openfy desde SideStore y confirmar que el proceso completa sin alertas ni errores de firma.
4. Abrir Openfy, comprobar que arranca sin el PC, buscar canciones, artistas y álbumes, y reproducir una pista.

## 3. Instalación y prueba básica en LiveContainer

1. Instalar Openfy dentro de **LiveContainer** (desde la Source o importando el `.ipa` de la release).
2. Abrir Openfy desde LiveContainer y comprobar que la búsqueda de canciones, artistas y álbumes funciona correctamente.
3. Reproducir varias canciones y verificar controles básicos dentro de la app (pausa, reanudar, barra de progreso y salto de pista).

## 4. Reproducción de 10 minutos con pantalla bloqueada

Realizar una sesión continua de al menos **10 minutos** con una cola de varias canciones y audífonos Bluetooth conectados:

- Iniciar la reproducción y bloquear el iPhone.
- Comprobar el **avance automático** al terminar cada canción sin desbloquear la pantalla.
- Probar **controles en pantalla de bloqueo y Centro de control** (reproducir, pausar, anterior, siguiente, portada y metadatos).
- Probar **controles desde los audífonos** (pausa/reanudar y cambio de pista).
- Recibir una **llamada de prueba**: confirmar que el audio se pausa al entrar la llamada y obedece la política de iOS al colgar.
- **Desconectar los audífonos Bluetooth** durante la reproducción y comprobar que el audio se pausa en lugar de salir inesperadamente por el altavoz; reconectar y reanudar manualmente.
- Cerrar la app y volver a abrirla: comprobar que restaura la última sesión **en pausa**, sin empezar a sonar sola ni consultar YouTube antes de que el usuario pulse reproducir.

### Contingencia si LiveContainer corta el audio al bloquear

El audio en segundo plano dentro de LiveContainer depende del `Info.plist` del propio LiveContainer. Si el audio se detiene al bloquear la pantalla ejecutando Openfy dentro de LiveContainer:

1. Registrar el comportamiento en la tabla de resultados.
2. Repetir íntegra la sección **4. Reproducción de 10 minutos con pantalla bloqueada** con Openfy instalado **directamente mediante SideStore** (sin LiveContainer).

## 5. Biblioteca local, descargas sin conexión e importación (0.14.0)

1. Marcar canciones como favoritas, crear una lista, añadir y reordenar canciones, y comprobar que todo persiste al cerrar y volver a abrir la app.
2. Descargar varias canciones desde Buscar o Biblioteca y comprobar el progreso y estado **Descargada**.
3. Activar el **modo avión** (sin Wi-Fi ni datos móviles), cerrar y volver a abrir Openfy, y reproducir las canciones descargadas verificando avance automático y barra de progreso sin conexión.
4. En **Biblioteca**, importar archivos `mp3`, `m4a`, `aac` y `flac` desde la app **Archivos**; comprobar metadatos, carátula, reproducción local y que reimportar el mismo archivo no crea duplicados.
5. En **Ajustes › Almacenamiento**, comprobar el espacio usado por las descargas y probar **Borrar todas las descargas** confirmando que las favoritas y listas siguen en la biblioteca.

## 6. Letras, temas e Inicio (0.14.0)

1. Abrir el reproductor en canciones con letra sincronizada (línea a línea y palabra a palabra) y con letra incrustada; verificar resaltado en tiempo real, desplazamiento y salto de posición al tocar un verso.
2. Abrir **Ajustes › Personalización** y probar los cuatro temas (**Clásico**, **Glass**, **Clay** y **Minimal**) en modo **Claro**, **Oscuro** y **Sistema**, además de varios colores predefinidos y un color personalizado; verificar contraste y legibilidad con texto grande (Dynamic Type) y Transparencia reducida.
3. Revisar la pantalla de **Inicio**: acceso rápido, «Sugerencias para ti», lanzamientos, «Escuchado recientemente» y «Tus favoritas y playlists».

## 7. Vinculación LAN con Windows, permisos e importación desde Spotify (0.14.0)

1. En **Ajustes › Openfy en tu PC**, iniciar la vinculación con un PC real ejecutando Openfy en la misma red Wi-Fi y confirmar que iOS solicita correctamente los permisos de **red local** (`NSLocalNetworkUsageDescription`) y **cámara** (`NSCameraUsageDescription`) con mensajes claros en español.
2. Probar la vinculación por **código QR**, por **PC detectado (Bonjour) + código** y por **dirección manual**; confirmar reconexión estable tras cerrar y reabrir la app (token en Llavero y pin SPKI).
3. Editar favoritas y listas en ambos dispositivos y verificar sincronización en ambos sentidos, incluyendo la copia en conflicto `«<lista> (conflicto <dispositivo>)»` con el nombre real del iPhone si ambos editan la misma lista sin conexión.
4. Confirmar que el historial de escucha compartido viene **desactivado por defecto**, activarlo y comprobar que las escuchas se reflejan en el PC y se purgan al desactivarlo.
5. En **Ajustes › Importar desde Spotify**, importar un ZIP y un JSON real de «Datos de la cuenta», revisar las pestañas **Importadas**, **Por revisar** y **No encontradas**, y comprobar que la importación se reanuda si se cierra y reabre la app.

## 8. Mixup (fundido y AutoMix) en segundo plano y pantalla bloqueada (0.14.0)

1. Abrir **Ajustes › Transiciones** y probar **Fundido** (duración manual y duración automática) y **AutoMix**, además de **Aleatorio inteligente** en el reproductor.
2. Verificar transiciones con canciones descargadas y con canciones en **streaming**; confirmar que en datos móviles el análisis de streaming no se ejecuta salvo que se active la opción correspondiente.
3. Dejar sonar varias transiciones consecutivas de fundido y AutoMix con la app en **segundo plano** y con la **pantalla bloqueada** (con audífonos Bluetooth), comprobando que no hay cortes, silencios prolongados ni cierres inesperados. Escuchar al menos 30 s después de cada AutoMix con cambio de tempo, con la pantalla apagada y encendida: es cuando la canción vuelve a su velocidad original. Si algo falla, exportar el registro de diagnóstico y buscar las líneas `Mixup`.

## 9. Rediseño iOS 26/27, reproductor y ecualizador (0.15.0)

Las capturas del simulador de iOS 26 ya están verificadas por el job **«Capturas iOS»** de la CI. En un iPhone físico queda por comprobar:

1. **Control de volumen:** deslizador de volumen en el reproductor completo y sincronización con los botones físicos del iPhone.
2. **Final de cada canción y paso a la siguiente:** avance natural al terminar una pista (en cola normal, aleatoria y con repetición de cola o canción).
3. **Ecualizador sobre `openfy-yt://` y durante AutoMix:** aplicar bandas y preajustes del ecualizador de 10 bandas (y «Ajustar volumen») mientras suena audio en streaming por `openfy-yt://` y durante una transición de AutoMix, confirmando que el audio no se corta ni distorsiona.
4. **Cristal en iOS 27:** aspecto real del material Liquid Glass en Clásico y Glass sobre hardware con iOS 27 (barra de pestañas flotante, pestaña Buscar y accesorio de mini reproductor).
5. **Arrastre en la cola con pulsación larga:** reordenar canciones en la cola mediante pulsación larga y arrastre, tanto en orden normal como en modo aleatorio.
6. **Gestos del reproductor:** abrir deslizando hacia arriba el mini reproductor, también con la barra reducida. Arrastrar la portada y la cabecera hacia abajo: debe verse la app detrás, cerrar a partir del umbral y volver a su sitio si se suelta antes. Deslizar la portada a los lados con y sin canción siguiente. Comprobar que la barra de progreso, las letras, la cola, Big Picture y el vídeo conservan sus gestos, y repetir con «Reducir movimiento» y VoiceOver.
7. **Avisos y vibración:** añadir a la cola y a una playlist desde menús, deslizamientos, reproductor y Big Picture. El aviso no debe tapar los controles ni bloquear toques.
8. **Descargas:** confirmar la eliminación desde el menú de la canción, el reproductor, Big Picture y Descargas. Cancelar no debe quitar nada.
9. **Filtros:** elegir artista, álbum y género en Biblioteca y en una colección, con el buscador de la lista.

## 10. Vídeos musicales en iPhone

1. Iniciar una canción que tenga un videoclip oficial con duración e introducción diferentes. Anotar la compilación, ambas duraciones y la salida de audio utilizada.
2. Pausar a mitad de canción, tocar **Cambiar a vídeo** y comprobar que se conserva la pausa a mitad del clip. Reanudar y escuchar una parte exclusiva del vídeo. Comprobar la sincronía de la voz con los labios al avanzar, retroceder y volver de segundo plano.
3. Activar subtítulos, girar, desplegar la cola y regresar. Comprobar que la grabación sigue sonando sin reiniciarse. Bloquear la pantalla, adelantar desde el Centro de control y volver al reproductor.
4. Volver a canción y verificar la posición proporcional, la cola y una sola entrada de escucha. Repetir con una descarga de la canción original y con AutoMix activado. Verificar que los ajustes de mezcla se conservan.
5. Abrir un vídeo desde Buscar y desde el artista, pasar al siguiente y después iniciar una cola de canciones. Comprobar el consentimiento con datos móviles y el retorno a la canción tras perder la conexión.

## 11. Amigos nativo y consumo

El 1 de enero de 2027, las 544 pruebas pasaron en el simulador con la [ejecución 53253178941](https://github.com/LuisRivera-end/openfy/actions/runs/53253178941) de GitHub Actions, sin la suite de capturas. Los pasos siguientes están pendientes en un iPhone. Usa cuentas de prueba.

- Actualiza desde una versión con sesión iniciada en Amigos. La cuenta debe seguir abierta sin volver a iniciar sesión.
- Repite la actualización con el modo avión. La migración debe terminar y el contenido debe volver al recuperar la red.
- Abre la lista, la búsqueda, un perfil propio y otro ajeno en los cuatro temas, en claro y oscuro. Revisa la barra de estado sobre un perfil claro.
- Abre Buscar personas sobre un perfil desplazado. Al cerrar el panel, el perfil debe conservar su posición.
- Recorre el panel con VoiceOver y con el tamaño de texto más grande. El gesto de escape debe volver atrás.
- Comprueba la canción de perfil, el fragmento del editor, la cámara para códigos QR, Bluetooth entre dos iPhone y la exportación de la biblioteca, también al cancelar la hoja del sistema.
- Bloquea el teléfono con música durante 30 minutos. Compara CPU, despertares y memoria con la versión anterior en Instruments, con y sin una cuenta de Amigos.
- Inicia la música desde CarPlay sin abrir la app en el teléfono. La actividad debe publicarse según la privacidad elegida.

## Resultado y evidencia

| Comprobación | Resultado / fecha / observación |
| --- | --- |
| `source.json` responde HTTP 200 | Pendiente |
| `downloadURL` descarga el `.ipa` con el tamaño declarado | Pendiente |
| SideStore añade la Source e instala Openfy sin alertas | Pendiente (Source sin release). AltStore Classic instala el `.ipa` de prueba: correcto tras añadir la firma ad-hoc (sin ella, `AltServer.ServerError 2005`) — 2026-12-10 |
| LiveContainer instala Openfy, busca y reproduce | Pendiente |
| Búsqueda (canciones, artistas, álbumes), reproducción, avance y salto | Correcto (AltStore Classic, 0.13.0) — 2026-12-10 |
| 10 minutos con pantalla bloqueada y avance automático | Reproducción con pantalla bloqueada correcta (AltStore Classic, 0.13.0) — 2026-12-10; la sesión de 10 minutos cronometrada sigue pendiente |
| Controles en pantalla de bloqueo y Centro de control | Correcto (0.13.0) — 2026-12-10 |
| Controles de audífonos | Correcto (0.13.0) — 2026-12-10 |
| Interrupción por llamada | Correcto (0.13.0) — 2026-12-10 |
| Desconexión y reconexión Bluetooth | Correcto (0.13.0) — 2026-12-10 |
| Restauración de sesión pausada al reabrir la app | Correcto (0.13.0) — 2026-12-10 |
| Repetición en SideStore directo (si LiveContainer corta al bloquear) | Pendiente |
| Biblioteca local, descargas M4A sin red (modo avión), importación desde Archivos y «Borrar todas las descargas» | Pendiente |
| Letras sincronizadas (línea y palabra a palabra, incrustadas y salto por toque) | Pendiente |
| Temas (Clásico, Glass, Clay, Minimal), modos claro/oscuro/sistema, colores y pantalla de Inicio | Pendiente |
| Permisos de red local y cámara en iOS y vinculación LAN real con PC (QR, Bonjour + código, manual) | Pendiente |
| Sincronización bidireccional de favoritas/listas, copia en conflicto con nombre del dispositivo y escuchas opcionales | Pendiente |
| Importación desde Spotify (ZIP/JSON, reanudación y pestañas de revisión) | Pendiente |
| Mixup (fundido y AutoMix en descargas y streaming, Wi-Fi/datos móviles y aleatorio inteligente) en segundo plano y con pantalla bloqueada | Pendiente |
| Capturas del simulador de iOS 26 (`ios/OpenfyUITests`, job «Capturas iOS») | Verificado por la CI |
| Control de volumen en el reproductor físico | Pendiente |
| Final de cada canción y paso a la siguiente | Pendiente |
| Ecualizador sobre `openfy-yt://` y durante AutoMix | Pendiente |
| Cristal (Liquid Glass) en iOS 27 en hardware real | Pendiente |
| Arrastre en la cola con pulsación larga (normal y aleatorio) | Pendiente |
| Gestos del reproductor y del mini reproductor | Pendiente |
| Avisos, vibración y confirmación al quitar descargas | Pendiente |
| Selectores de filtro y flecha de las sugerencias | Pendiente |

Si alguna comprobación falla, registrar pasos exactos, minuto aproximado, si corría en SideStore directo o en LiveContainer, versión de iOS y tipo de red antes de modificar código.
