# Paridad entre plataformas

> **Categoría:** General · Reglas multiplataforma | **Plataformas:** Web/PWA, Windows, Android, iOS | **Tipo:** Regla y registro | **Estado:** Vigente (auditoría de iOS del 2026-12-24 y estudio de Escenas en Web/PWA y Windows) | **Código:** `tests/fixtures/*-contract.json`, `shared/utils/`

Todas las plataformas deben usar la misma lógica funcional. La regla completa está en [AGENTS.md](../../AGENTS.md). Esta página registra en qué se diferencian y por qué.

- **Excepción:** el sistema impide la función o la integración solo existe en esa plataforma. Se conserva.
- **Diferencia pendiente:** la función podría comportarse igual y todavía no lo hace. Hay que corregirla.

La presentación con controles nativos no cuenta como diferencia si las reglas y los resultados coinciden.

## Excepciones

| Función | Dónde está | Motivo |
|---|---|---|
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

## Diferencias pendientes

La auditoría del 2026-12-24 se hizo leyendo el código de las cuatro plataformas. Las diferencias de prioridad alta, media y baja de iOS ya tienen su corrección en el código. Falta compilarla en GitHub Actions y probarla en un iPhone.

| Función | Diferencia |
|---|---|
| [Estudio de Escenas de Big Picture](big-picture.md#estilo-escenas-webpwa-y-windows) | Web/PWA y Windows comparten nueve fondos, 22 variantes, vista previa, 3D opcional y las pestañas Escenas, Color y Estilo. El contrato `scenes-studio-contract.json` cubre el catálogo y el puente. Android e iOS nativos conservan las tres escenas de `kinetic-lyrics-contract.json`. [Preparación móvil](#estudio-de-escenas-en-ios-y-android) |
| Presentación animada de Novedades | iOS muestra las notas como lista. No tiene la animación de las demás |
| Sugerencias de búsqueda | La web no las muestra. Sí tiene búsquedas recientes |
| Botón «Vídeo» antes de dar permiso | iOS lo ofrece siempre con datos móviles. Las demás, solo si ya encontraron un videoclip |
| Aleatorio inteligente con canciones en streaming | Los teléfonos usan el análisis para ordenar la cola. Web y Windows solo lo usan en las transiciones |
| «Mantener descargado» en álbumes de más de 10 canciones | iOS pide confirmación. Android no |
| Artistas y álbumes en «Más reproducidas» | Android e iOS los muestran además de las canciones. Web y Windows no |
| Reordenar canciones de una playlist | Android solo ofrece «Mover arriba» y «Mover abajo». No permite arrastrarlas |
| Idioma de algunos mensajes en Android | Los avisos de sincronización, actualizaciones y datos (`sync/`, `updates/`, `data/`) siguen solo en español |

### Estudio de Escenas en iOS y Android

Investigación del 26 de diciembre de 2026. El objetivo es probar el mismo paquete `scenes-player/` del escritorio con un adaptador por plataforma en `bridge.ts`. Solo el escenario y su editor necesitan la vista web. El motor de reproducción conserva la sesión multimedia, el control de la cola y el reloj audible. Los mensajes de `tests/fixtures/scenes-studio-contract.json` delimitan qué puede pedir cada vista. Las dos aplicaciones aún calculan el pulso a partir de las palabras. Ese pulso no distingue graves, medios y agudos.

| Plataforma | Integración propuesta | Datos de audio |
|---|---|---|
| iOS 17 o posterior | Generar el directorio de recursos desde `ios/project.yml` y copiarlo conservando rutas y módulos. Probar `WKWebView` como en `RecapWebView.swift`, con [WKURLSchemeHandler](https://developer.apple.com/documentation/webkit/wkurlschemehandler) y [WKScriptMessageHandler](https://developer.apple.com/documentation/webkit/wkscriptmessagehandler). Limitar a archivos del paquete y marco principal. Comprobar MIME de los módulos, fuentes y almacenamiento del esquema local. Si el origen es opaco, persistir la selección en nativo. Mantener el respaldo Metal de `BigPictureScenes.swift`. | En `Playback/AudioEffectsTap.swift`, evaluar el PCM posterior a los efectos del tap de audio junto con el tiempo de presentación. Calcular las bandas fuera del hilo de audio con vDSP. Comprobar qué fuentes pasan realmente por el tap. |
| Android API 29 o posterior | Generar assets en Gradle como `buildRecapPlayer` y usar la integración Compose de `RecapStoryOverlay.kt`. Servir el paquete con [WebViewAssetLoader](https://developer.android.com/develop/ui/views/layout/webapps/load-local-content). Restringir el origen HTTPS y los recursos locales. Comprobar si [WebViewCompat.addWebMessageListener](https://developer.android.com/reference/androidx/webkit/WebViewCompat) está disponible. Conservar AGSL desde API 33 y `AmbientArtwork` en API 29–32 si falla el entorno. | Revisar `EffectsController.kt` y `EffectsAudioProcessor.kt` en la cadena de Media3. Extraer ventanas de PCM con tiempo de reproducción y medir el desfase respecto de la salida audible. Comprobar las rutas que evitan el procesador. |

1. Validar primero la carga sin red, los módulos dinámicos de Three.js, WebGL2, la persistencia entre vistas y la recuperación al perder el contexto o el proceso. Impedir navegación externa, acceso arbitrario a rutas y mensajes de otra pista. Si solo falla WebGL2, conservar el cartel de la selección.
2. Probar reloj, pausa, búsqueda, cambio de salida y sincronía de letra. Copiar muestras a un búfer circular acotado y analizar fuera del hilo de audio. Enviar solo el tiempo y tres bandas normalizadas. Vaciar datos antiguos al buscar o cambiar de pista. Medir antes de fijar la compensación de latencia.
3. Comparar cada uno de los 62 fondos en el mismo instante, con la misma paleta, orientación y resolución. Evaluar diferencias entre GPU por separado. Verificar giro, áreas seguras, controles táctiles, segundo plano, movimiento reducido y retorno a Clásico. Empezar con el límite táctil de 30 fps y medir cadencia, memoria, batería y calentamiento en equipos físicos.
4. Añadir pruebas del contrato en Kotlin y Swift. Ejecutar las pruebas de Gradle y Xcode, comprobar Android 29 y una versión con AGSL, y validar el resultado en iPhone y Android físicos. El recorrido WebKit de la PWA cubre otro cliente.

## Reglas acordadas

| Función | Regla común |
|---|---|
| Error al reproducir una canción de YouTube | Una canción restringida se salta y a la tercera seguida se detiene. Un fallo de red reintenta dos veces la misma canción y conserva la posición. Si YouTube pide identificarse, se detiene. `queue-recovery-contract.json` |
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

## Pruebas de contrato que faltan

Las pruebas de importación de Spotify de iOS y Windows no usan `spotify-export-contract.json`. Windows usa la importación del servidor. Que falte una prueba no demuestra que el comportamiento sea distinto.

## Mantener el registro

1. Al añadir una función en una sola plataforma, crea aquí su fila en el mismo cambio.
2. Al igualar una diferencia, borra su fila y añade la plataforma al contrato.
3. No conviertas una diferencia pendiente en excepción sin un motivo del sistema o una decisión del propietario.
