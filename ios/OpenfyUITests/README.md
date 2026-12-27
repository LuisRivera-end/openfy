# Capturas del simulador

Con `-openfyScreenshots YES`, añade `-openfyMixScene diagonal:0.3` para abrir el reproductor con un fundido de seis segundos detenido al 30 %. Se aceptan `pair`, `diagonal` y `stacked` con un progreso entre 0 y 1. La prueba `testCruce` adjunta las capturas 20 a 24 en vertical con Glass oscuro.

Solo el reproductor ampliado admite ambos giros horizontales. `testPlayerRotation` gira el simulador en cada modo de Cruce y comprueba que, al cerrar el reproductor con el dispositivo aún de lado, la ventana vuelve a vertical. Las capturas de `testCruce` siguen siendo verticales.

En un Mac con Xcode 26, runtime iOS 26, XcodeGen, Node y las dependencias instaladas:

```sh
npm ci --no-audit --no-fund --ignore-scripts
node scripts/build-ios-provider.mjs ios/build/provider
cp public/icons/icon-1024.png ios/Openfy/Resources/Assets.xcassets/AppIcon.appiconset/icon-1024.png
(cd ios && xcodegen generate)
xcrun simctl list devices available
xcodebuild test -project ios/Openfy.xcodeproj -scheme OpenfyScreenshots \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro,OS=26.0' \
  -resultBundlePath ios/build/Capturas.xcresult CODE_SIGNING_ALLOWED=NO
xcrun xcresulttool export attachments --path ios/build/Capturas.xcresult --output-path ios/build/adjuntos
```

Ajusta la versión del destino a la instalada y usa una ruta de resultado que todavía no exista. El esquema incluye solamente las pruebas de interfaz. Se capturan Glass claro y oscuro, Clásico claro, Clay claro y Minimal claro. Cada prueba reinicia la app con datos aislados y adjunta imágenes `NN-pantalla-tema-modo`. Las capturas incluyen el final de Biblioteca y el reproductor con un título largo; este último usa una sesión sembrada con esa canción seleccionada.

Si falta un control o una pantalla, se registra una actividad con un adjunto de texto y se continúa. Un fallo de arranque sigue siendo un fallo de la prueba. El job `capturas` elige un iPhone con iOS 26, exporta los adjuntos y usa `manifest.json` para nombrar los PNG en el artefacto `capturas-ios`. Los nombres duplicados llevan un sufijo numérico. Si falla la ejecución, se intenta subir lo obtenido.

Las fixtures usan una base SQLite en memoria, una carpeta temporal, una cola pausada y preferencias separadas para tema, mezcla, búsqueda, inicio y sesión. Las portadas y el contenido de búsqueda dependen de la red. Algunas vistas todavía usan preferencias estándar directamente; ejecuta el arnés en un simulador de CI desechable, no en un dispositivo con datos personales.
