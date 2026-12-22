# Inicio y sincronización de vídeos musicales en iOS

Al entrar en una lista de vídeos con una red sin restricciones y sin reproducción activa, Openfy puede preparar la sesión del catálogo. Solo al elegir un vídeo se preparan sus formatos. El proveedor de JavaScriptCore comparte la consulta de YouTube entre AAC y AVC. Si la red es móvil, el reproductor conserva el requisito de consentimiento y el límite de 360p. Con una red sin restricciones, el límite es 1080p.

## Arranque

`PlaybackController` conserva el audio y `MusicVideoRenderer` usa un segundo `AVPlayer` mudo. Al abrir una selección, la portada cubre el vídeo hasta que el reproductor de audio esté listo y haya una imagen disponible en `AVPlayerLayer`. El audio se precarga mientras llega la imagen. Con ambas pistas listas, el controlador programa los dos reproductores en el mismo instante del reloj del dispositivo, con 100 ms de margen para iniciar la reproducción. La espera del primer fotograma tras `readyToPlay` se limita a 8 segundos con la superficie conectada y a 800 ms si todavía no se ha conectado. Al agotar ese plazo se permite el audio aunque la imagen llegue tarde. El plazo excluye la resolución de YouTube y la preparación del audio. Una pausa cancela el arranque pendiente. Cerrar la superficie permite que la canción siga sonando.

En Wi-Fi sin restricciones, si la misma consulta ofrece una versión de hasta 360p más ligera, se guarda también su descriptor. El reproductor da 1,5 segundos de ventaja a la imagen de mayor resolución. Si aún falta el primer fotograma y el audio sigue esperando, carga ambas versiones en paralelo y conserva la primera que esté lista. Si gana la versión ligera, se mantiene en esa calidad durante la reproducción del clip. No se alarga el plazo de espera del audio. Esta alternativa no se activa en datos móviles.

## Recuperación de descargas

El lector reutiliza en memoria una cabecera de hasta 32 KiB durante las solicitudes iniciales de AVFoundation. Una vez comprobado el estado 206 y el intervalo solicitado, pasa los fragmentos del vídeo al reproductor en cuanto llegan, sin esperar al bloque completo de 1 MiB. Ante un corte de red o una respuesta corta, conserva los bytes recibidos de la respuesta parcial validada y pide solo lo que falta del rango. El presupuesto de cada rango es de cuatro reintentos, con esperas de 50, 100, 200 y 400 ms. Si caduca la dirección del recurso, se renueva de inmediato. El lector rechaza los cambios de identidad, formato o tamaño. Las pruebas de `ResourceLoaderTests` simulan respuestas cortas y errores HTTP.

## Medición opcional en el simulador

Las pruebas normales quedan libres de llamadas reales a YouTube. Para medir, genera el proyecto y los paquetes de recursos igual que en el flujo de iOS. En macOS, con el identificador del simulador en `UDID` y una ruta nueva para el resultado, ejecuta desde la raíz del repositorio

```sh
xcodebuild test -project ios/Openfy.xcodeproj -scheme Openfy \
  -destination "id=$UDID" -resultBundlePath ios/build/Video.xcresult \
  -only-testing:OpenfyTests/MusicVideoContractTests/testYouTubeVideoTiming \
  -only-testing:OpenfyTests/MusicVideoContractTests/testControlledVideoTiming \
  SWIFT_ACTIVE_COMPILATION_CONDITIONS='$(inherited) OPENFY_VIDEO_PERF' CODE_SIGNING_ALLOWED=NO
xcrun xcresulttool export attachments --path ios/build/Video.xcresult --output-path ios/build/video-perf
```

Cada adjunto `video-perf-*` registra milisegundos desde la selección del clip. El muestreo se solicita cada 10 ms. Los tiempos dependen de la disponibilidad del hilo principal.

- `audio` y `video` marcan la primera observación de cada reproductor en reproducción con posición positiva.
- `frame` marca la disponibilidad de una imagen en la capa. `visible` indica que el reproductor permitió mostrarla. Una imagen fija puede preceder al movimiento.
- `median` y `p95` resumen la diferencia absoluta de los relojes entre 0,5 y 4 segundos desde el inicio del audio. `samples` cuenta las observaciones.
- `provider` registra el estado de reproducción declarado por YouTube cuando está disponible. Una denegación o un inicio incompleto se informa por separado. Los campos ausentes nunca representan cero milisegundos.

El control local usa el clip silencioso incluido en las pruebas y un archivo AAC de prueba. Introduce 100 ms de demora en la resolución del audio y comienza la preparación de la imagen a los 400 ms. No corresponde a una medición de red. Las dos pruebas usan los relojes de AVFoundation y una capa en una ventana del simulador. No miden el instante físico en que se oye el altavoz o se ilumina la pantalla.
