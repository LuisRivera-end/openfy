# Android Auto y CarPlay Audio

Desde la versión 0.19.2, Openfy permite elegir música desde la pantalla del coche. El teléfono aporta la biblioteca y reproduce el audio. No hace falta conectar el PC. Al conectar el coche se conserva la pausa. Si eliges una canción, la cola incluye su colección en el orden de la biblioteca, también cuando hay canciones repetidas. **Sin conexión** reúne los archivos importados y las descargas listas.

## Android Auto

Instala la aplicación nativa en el teléfono y conéctalo a un receptor compatible con Android Auto. Selecciona Openfy entre las aplicaciones de música. Si instalaste el APK fuera de Google Play y no aparece, consulta la [guía de pruebas de Google](https://developer.android.com/training/cars/testing#unknown-sources) sobre aplicaciones de fuentes desconocidas. El soporte se ofrece desde el teléfono mediante Android Auto. No hay que instalar el APK en el sistema del coche.

La búsqueda consulta títulos, artistas y álbumes de tu biblioteca. También se admiten peticiones de reproducción por búsqueda del asistente. No se envía la consulta al catálogo de YouTube. Las colecciones grandes se agrupan por rangos cuando el navegador pide todo de una vez.

El servicio `PlaybackService` expone la misma sesión de Media3 al móvil y al coche mediante `MediaLibraryService`. El manifiesto y `res/xml/automotive_app_desc.xml` permiten su [detección por Android Auto](https://developer.android.com/training/cars/media/auto). `CarMediaLibrary` responde al navegador. `CarCatalog` distingue cada aparición de una canción y resuelve la selección con los registros de Room.

## CarPlay en iPhone

Apple exige [solicitar CarPlay Audio y habilitarlo en el perfil de aprovisionamiento](https://developer.apple.com/documentation/carplay/preparing-your-ios-app-for-carplay-development). La IPA de distribución habitual se firma inicialmente con `Openfy.entitlements` vacío. Volver a firmarla con una cuenta sin el permiso no activa el icono de Openfy en CarPlay.

1. Con la autorización de Apple, habilita CarPlay Audio para el identificador de la aplicación y genera un perfil que incluya `com.apple.developer.carplay-audio`.
2. Genera el proyecto con XcodeGen según la [guía de iOS](ios/ios-native.md). El destino Openfy usa `ios/Openfy/CarPlay.entitlements`. Selecciona el equipo y el perfil autorizados en Xcode, firma la aplicación e instálala en el iPhone. El flujo de empaquetado ad hoc de GitHub Actions sigue separado.
3. Comprueba que la firma final incluye el permiso con `codesign -d --entitlements - /ruta/Openfy.app`. Verifica que el icono aparezca en CarPlay Simulator o en el coche.

La escena de CarPlay comparte `AppServices` con la ventana de SwiftUI. La pantalla de reproducción usa los metadatos y controles del sistema, incluidas las portadas disponibles. **Cola** permite saltar a una de las canciones siguientes. Los botones adicionales cambian favoritas, aleatorio y repetición.

## Validación

- En Android, ejecuta `gradlew.bat :app:testDebugUnitTest` y la prueba instrumentada `app.openfy.android.CarPlaybackTest` en un emulador de prueba. La prueba usa archivos locales de ejemplo con el navegador de plataforma y Media3. Para evaluar la interfaz completa, usa la [unidad central de escritorio](https://developer.android.com/training/cars/testing/dhu) o un receptor real.
- En iOS, `CarPlayTests` valida la escena declarada en el paquete, la biblioteca, la selección y la paginación. Las capturas de la ventana del iPhone no muestran las plantillas que dibuja el coche.
- Con el vehículo estacionado, conecta el teléfono con una cola pausada, abre cada colección y elige la segunda aparición de una canción repetida. Comprueba título, artista, reproducción, pausa, siguiente y anterior desde ambos dispositivos. Cambia una favorita en el teléfono y revisa la lista del coche. Prueba una descarga sin red, desconecta el receptor y verifica que el audio no se transfiera inesperadamente al altavoz. Repite con el teléfono bloqueado.
