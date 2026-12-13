# Capturas del simulador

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

Ajusta la versi?n del destino a la instalada y usa una ruta de resultado que todav?a no exista. El esquema incluye solamente las pruebas de interfaz. Cada prueba reinicia la app en modo de capturas y adjunta im?genes con nombre `NN-pantalla-tema-modo`, conservadas incluso si falla una comprobaci?n. El job `capturas` elige un iPhone con iOS 26, exporta los adjuntos y usa `manifest.json` para nombrar los PNG en el artefacto `capturas-ios`. Los nombres duplicados llevan un sufijo num?rico. La prueba puede fallar y aun as? se intenta subir lo obtenido.

Las fixtures usan una base SQLite en memoria, una carpeta temporal, una cola pausada y preferencias separadas para tema, mezcla, b?squeda, inicio y sesi?n. Las portadas y el contenido de b?squeda dependen de la red. Algunas vistas todav?a usan preferencias est?ndar directamente; ejecuta el arn?s en un simulador de CI desechable, no en un dispositivo con datos personales. Las pruebas y la exportaci?n deben validarse en Xcode: no se ejecutaron en Windows.
