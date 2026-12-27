# Reconocer música en Android e iOS

Desde la versión 0.19.3, el botón de micrófono en Buscar abre una hoja de reconocimiento. El permiso se pide al tocarlo. Se escucha solo en primer plano y durante un máximo de 12 segundos. La hoja permite cancelar, reintentar o volver a la búsqueda por texto.

## Reproducción y resultados

Si estaba sonando una pista, Openfy la pausa después de recibir el permiso. Al cerrar la hoja vuelve a reproducirla solo si sigue siendo la misma, la pausa fue de Openfy y no hubo una intervención posterior. Reproducir el resultado sustituye la pista. Marcarla como favorita o guardarla en una lista no inicia la reproducción. Las interrupciones del sistema tienen prioridad.

La identificación y la disponibilidad en YouTube Music son pasos distintos. El método compartido `recognizeMatch` busca por título y artista y compara versión, álbum y duración disponibles. Si no hay resultados y hay un ISRC válido, también lo consulta sin aceptar automáticamente la respuesta. Una coincidencia segura permite reproducir, marcar como favorita o añadir a una lista. Si hay dudas se ofrecen hasta tres versiones. Cuando el catálogo no devuelve la canción identificada, la hoja conserva el título y el artista para la búsqueda manual.

## Datos y límites

- Android usa AudioRecord e iOS usa AVAudioEngine y AVAudioConverter. Ambos forman muestras mono PCM16 a 16 kHz en memoria y generan la huella con el mismo motor Rust. No se escribe audio en archivos ni se pasa a JavaScript.
- Se procesa el audio acumulado cada dos segundos. Si hay una petición pendiente se conserva solo la muestra más reciente. Al identificar una canción o cancelar, se cierra el micrófono. La captura termina aunque la red esté lenta.
- A Shazam se envían la huella, la duración de la muestra, hora y zona horaria, un identificador aleatorio de instalación y otro de petición. La conexión también expone la IP y el agente de Openfy. No se envían coordenadas ni audio. El proveedor de YouTube Music recibe los metadatos para buscar la canción. No hay historial propio de reconocimientos.
- Se consulta por HTTPS `amp.shazam.com`, sin redirecciones, con un límite de diez segundos por consulta y 1 MiB por respuesta. La API es interna y puede cambiar. Ante un bloqueo o límite, mostrar el error y terminar. No cambiar la identidad del cliente para sortearlo. Si cambia el contrato, actualizar la respuesta ficticia de `tests/fixtures/recognition-response.json` y las pruebas nativas. No registrar firmas, cuerpos, audio ni identificadores.
- No hay escucha continua, servicio en segundo plano, widget ni reconocimiento en Windows o PWA.

## Motor y distribución

Las aplicaciones combinadas para Android e iOS se distribuyen bajo GPLv3. El código independiente del resto de Openfy conserva MIT. El directorio [mobile/recognition](../../mobile/recognition/) contiene el código de SongRec procedente de shazam-signature-jni, los adaptadores C y JNI y el manifiesto de Cargo con dependencias bloqueadas. Consulta [los créditos](../../mobile/recognition/NOTICE) y [la GPLv3](../../mobile/COPYING). Al distribuir APK o IPA, conserva los avisos y ofrece el código fuente correspondiente a la misma revisión con sus scripts de compilación.

Desde `mobile/recognition` se ejecuta `cargo test --locked`. Los casos de referencia son dos segundos de silencio y tres segundos de pulsos de amplitud 12000 en las primeras 24 muestras de cada bloque de 4000. Para regenerarlos de forma deliberada se usa `cargo run --locked --example fixtures` y se revisa el cambio de bytes contra la referencia anterior. Las pruebas de Android instrumentado e iOS llaman a los puentes reales. El ejemplo `check_pcm` solo acepta PCM16LE mono de 16 kHz de dos a doce segundos por entrada estándar y genera la firma sin consultar la red.

## Comprobación

Desde la raíz, `android/gradlew.bat -p android :provider-smoke:run --args=--recognition` consulta el catálogo real con metadatos de «Monkeys Spinning Monkeys». Comprueba que el proveedor QuickJS devuelve una coincidencia o hasta tres versiones para revisar. No usa el micrófono ni necesita resolver el audio de reproducción.

1. Compilar según [Android](../platforms/android/android-native.md) e [iOS](../platforms/ios/ios-native.md). En iOS, ejecutar `ios.yml` sin etiqueta con `publish=false`, `screenshots=false` y `recognition_screenshots=true` para las cuatro capturas aisladas en español e inglés. El resultado visual de prueba usa datos ficticios.
2. En ambos teléfonos, denegar y volver a conceder el permiso. Probar silencio, una pista conocida, cancelación rápida, pérdida de red y paso a segundo plano. Verificar que se apaga el indicador de micrófono.
3. Con música de Openfy sonando, reconocer una fuente externa, guardar el resultado y cerrar la hoja. Repetir iniciando la canción encontrada. Comprobar también los cambios desde auriculares y los controles de bloqueo. El simulador y las muestras sintéticas no sustituyen esta prueba.
