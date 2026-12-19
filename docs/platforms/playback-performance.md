# Rendimiento de reproducción por plataforma

Mediciones del 19 de diciembre de 2026, Openfy 0.18.0. Este registro reúne las pruebas de la aplicación nativa de Windows, Android, iOS y la PWA. Los resultados de una plataforma no predicen el rendimiento de las demás. No se midieron el servicio Linux ni el sitio público en estas series.

## Cómo leer las cifras

En las pruebas de YouTube se selecciona un identificador directamente y se mide hasta observar al menos 20 ms de avance. La búsqueda se cronometra aparte. Se cuentan los fallos, pero se excluyen de la mediana de inicios. Las series normales requieren al menos 3,05 segundos de avance por canción. Las mediciones del reloj del reproductor no detectan todos los defectos audibles.

Un rechazo de metadatos con `HUMAN_CHECK` detiene la serie. Un HTTP 403 durante la transferencia de audio es un fallo de otro tramo del proceso. Que un reintento tenga éxito no prueba que una verificación en el navegador haya autorizado al reproductor.

## Windows y Node

El cambio de [rendimiento y reproducción](https://github.com/LuisRivera-end/openfy/commit/9148fc2) separó el trabajo en segundo plano de la actualización de la interfaz. Al ocultar todas las ventanas se detienen actualizaciones visuales. Tras ocho segundos se liberan vistas inactivas y se conserva la página necesaria para volver. La restauración deja pintar la página antes de actualizar letras, portadas e historial. El reloj de audio y el registro de escucha continúan.

El servicio de letras de descargas mantiene una cola temporal de pendientes en SQLite. Los cambios de biblioteca la actualizan sin volver a cargar textos y palabras de todas las letras en cada revisión. En 15 revisiones controladas, el contador de lectura pasó de 6 628 015 bytes a cero. En una cola real de 519 pistas con la ventana oculta, dos intervalos de aproximadamente 72 s sin cambio de canción dieron estas cifras. La pista seleccionada difería entre versiones.

| Proceso y medida | Antes | Después |
|---|---:|---:|
| RAM residente de Node | 209,43 MiB | 180,56 MiB |
| Lecturas de Node | 6 628 015 B | 0 B |
| RAM residente de Openfy | 330,74 MiB | 317,37 MiB |
| Lecturas de Openfy | 1 049 541 B | 1 037 022 B |

Los contadores de E/S del proceso incluyen lecturas que pueden satisfacerse desde caché. La RAM residente incluye páginas compartidas. En una prueba posterior, la ventana oculta estabilizada conservó 321,67 MiB residentes y 146,26 MiB privados. En 15 reaperturas controladas por versión, el máximo hasta el primer fotograma pasó de 17,00 a 16,49 ms. Estos ensayos no reproducen todos los picos históricos ni establecen un máximo garantizado.

El lector de MP4 procesa cada fragmento cuando encuentra su cabecera y evita reconstruir las tablas AAC en una segunda pasada. En una copia instrumentada de Windows, las peticiones al endpoint local por serie completa bajaron de 662 a 341. La mediana de inicio pasó de 996,5 ms (20 de 20) a 584,5 ms (20 de 21). El fallo fue un 403 persistente al leer un rango. Las pruebas de la copia instrumentada y las de la instalación habitual son independientes. Véase [rendimiento y compilaciones](windows/performance-and-builds.md).

## Android

La compilación 1797669564 guarda la posición separada de la cola y comprueba la versión de la sesión al restaurarla. MediaSession obtiene los identificadores en lotes de hasta 500. La lectura de la caché de descubrimiento sale del hilo principal y la sincronización espera al primer dibujo.

| Prueba en emulador | API 29 antes → después | API 37 antes → después |
|---|---:|---:|
| Escrituras con pantalla apagada, 60 s | 1784 → 200 KiB | 1752 → 172 KiB |
| CPU de un núcleo, mismo intervalo | 2,62 → 2,01 % | 6,57 → 5,47 % |
| Memoria PSS final | 179,38 → 190,97 MiB | 185,92 → 179,96 MiB |
| Mediana de selección en biblioteca | 321 → 237 ms | 345 → 306 ms |

En ambas pruebas el reloj avanzó aproximadamente un minuto. La memoria empeoró en API 29. No se midió la autonomía de un teléfono.

Cuando los metadatos permiten usar AAC directo se evita esperar al SDK completo. En las tres parejas en frío con éxito en ambas versiones, la mediana pasó de 10 737 a 784 ms. Se contabilizaron 3 de 6 éxitos antes y 5 de 6 después. El servicio serializa la pausa local con el cambio de cola para que una orden atrasada no pause el tema siguiente. Media3 revisa el tiempo almacenado cada 64 KiB de YouTube y conserva el objetivo de 50 s.

En la revisión de acceso de API 37 se confirmaron 22 de 23 inicios, con mediana de 462 ms. La serie anterior había registrado 12 rechazos en 29 intentos y seguía solicitando temas tras la primera denegación. Cambiaron el orden y la regla de parada. No se puede deducir una reducción de la tasa de verificación. Véase [validación de Android](android/android-validation.md).

## Web y PWA

En Edge con el service worker activo y un servidor Node local se completaron 20 de 20 inicios, con mediana de 193 ms. El navegador hizo diez peticiones de audio al endpoint local por serie. El servidor gestionó por separado las peticiones al proveedor. La prueba larga de «Giorgio by Moroder» avanzó 20 s y siguió reproduciendo tras saltar al segundo 272,31.

Esta serie fue una referencia de rendimiento. Se corrigió el selector de cierre de la cola en la prueba de WebKit y no se cambió el motor web de producción en esta comparación. No se probó Safari con estas series. Véase [validación en iPhone de la PWA](web-pwa/iphone-validation.md).

## iOS nativo

En el iPhone con iOS 27.2.1, la primera versión de diagnóstico (1797714169) registró 6056 ms al iniciar «Get Lucky» de Bryson Andres. La versión 1797715997 evitó cargar el script completo del proveedor cuando ya había AAC directo válido y añadió hitos desde la selección. Se registró un 403 con renovación en el primer intento de 3968 ms. La misma pista tardó 1225 ms al final de la serie inversa.

La [compilación 1797717947](https://github.com/LuisRivera-end/openfy/actions/runs/50545676747) reutilizó 32 KiB al inspeccionar la cabecera y solapó dos lecturas. En dos órdenes, la mediana global pasó de 866 a 829,5 ms. La serie inversa empeoró de 717 a 842 ms. Las 20 reproducciones avanzaron al menos 3,05 s. De las 175 operaciones, 135 fueron descargas correctas, 20 reutilizaciones y 20 cancelaciones. AVPlayer estuvo listo entre 23 y 41 ms después de la última entrega.

El muestreo del contenedor de «Giorgio by Moroder» encontró 55 fragmentos y 8 816 832 bytes. El cargador entregó esa cantidad más los dos bytes de sondeo antes de AVListo. El índice de segmentos ya estaba al principio. Las tablas de muestras del MP4 estaban vacías y los tamaños de los paquetes se encontraban repartidos por los fragmentos. Las trazas permiten identificar el recorrido de lecturas, sin atribuir una decisión interna concreta a AVFoundation.

La nueva ruta de [audio indexado](../../ios/Openfy/Playback/IndexedAudio.swift) utiliza el índice `sidx` para servir segmentos AAC originales mediante una lista HLS local de duración conocida. El origen escucha exclusivamente en 127.0.0.1 con una ruta temporal por pista. Se conservan el búfer de 30 s y la gestión de esperas de AVPlayer. Los archivos locales, descargas, índices incompatibles y selecciones con mezcla, ecualizador o normalización activos conservan la ruta MP4. Apple documenta la [limitación de audioMix con HLS](https://developer.apple.com/documentation/avfoundation/avplayeritem/audiomix).

### Resultado de la prueba por segmentos en el iPhone

La [IPA 1797719770](https://github.com/LuisRivera-end/openfy/actions/runs/50548829989) y las [350 pruebas de Xcode](https://github.com/LuisRivera-end/openfy/actions/runs/50548827846) corresponden al commit `1df0731`. Se comprobó la versión instalada por USB. El proveedor JavaScript coincidió con el de la IPA 1797717947. Las dos series usaron el reproductor de diagnóstico de Ajustes en iOS 27.2.1. Se verificó la ruta HLS en cada reproducción.

| Medida | 1797717947 | 1797719770 |
|---|---:|---:|
| Inicios confirmados | 20/20 | 20/20 |
| Mediana en orden normal | 818,5 ms | 605,5 ms |
| Mediana en orden inverso | 842 ms | 500 ms |
| Mediana de inicio de las 20 selecciones | 829,5 ms | 558,5 ms |
| Mediana hasta AVListo | 713 ms | 459 ms |
| Mediana de bytes entregados hasta AVListo | 4 030 488 | 162 675 |
| Inicios por debajo de 1 s | 15/20 | 19/20 |

La mediana de inicio bajó un 32,7 % y la de bytes entregados hasta AVListo un 96,0 %. La cantidad entregada se mide al responder al lector MP4 o al finalizar el envío local HLS. La mediana de bytes descargados del proveedor hasta AVListo fue de 196 608 en la versión nueva. El reproductor sigue llenando el búfer después. El ahorro de arranque no se puede extrapolar a toda la canción.

Mejoraron 18 selecciones. «LYTD (Vocoder Tests)» pasó de 525 a 536 ms en orden normal y de 442 a 677 ms en inverso. En esta última, la espera de respuesta de la primera transferencia pasó de 4 a 199 ms. La red y el estado de la sesión no se controlaron entre las compilaciones.

«Get Lucky» de Bryson Andres avanzó 35,053 s y «Giorgio by Moroder» 35,060 s al abrir sus respectivas series. Las otras 18 selecciones alcanzaron al menos 3,05 s. AVPlayer registró cero interrupciones y el mayor intervalo de muestreo sin avance observable fue de 116 ms. No hubo renovaciones ni se obtuvo una muestra real de recuperación HTTP 403. La prueba no cubre AirPlay, cambios de efectos durante la escucha, la pantalla bloqueada ni una pérdida prolongada de conectividad.

### Repetir la medición

1. Comprobar el commit de GitHub Actions y la compilación instalada como indica la [guía del iPhone por USB](ios/iphone-appium.md).
2. Con la música en pausa, abrir **Ajustes → Acerca de → Prueba de YouTube**. Ejecutar el orden normal y repetir en orden inverso. Guardar ambos informes.
3. Comparar la misma canción en la misma posición. Separar bytes recibidos del proveedor, bytes enviados a AVPlayer hasta AVListo, inicio, renovaciones y continuidad. No sumar transferencias solapadas.
4. Registrar la ruta usada, los cortes que notificó AVPlayer y el intervalo máximo entre avances observados. La primera pista se sigue durante 35 s y las demás durante 3 s. Las descargas, los efectos y la escucha prolongada requieren controles aparte.

Los datos completos por intento permanecen en el equipo de pruebas, bajo `output/`. El repositorio recoge resultados agregados sin identificadores del dispositivo, credenciales, direcciones firmadas ni contenido de la biblioteca personal.
