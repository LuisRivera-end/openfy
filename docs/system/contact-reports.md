# Contacto: errores y sugerencias

> **Categoría:** Sistema general · Contacto | **Plataformas:** Web/PWA, Windows, Android, iOS, macOS (beta) | **Tipo:** Funcionalidad y reglas | **Estado:** Vigente | **Código:** `shared/utils/contact-report.ts`, `app/components/ContactForm.vue`, `desktop/Openfy.Core/ContactReport.cs`, `desktop/Openfy.Windows/Views/MainWindow.Contact.cs`, `android/.../ui/ContactScreen.kt`, `ios/Openfy/UI/ContactView.swift`

**Ajustes › Contacto** ofrece dos formularios: «Reportar un error» y «Sugerir una mejora». Los dos preparan un correo que la persona revisa y envía. Openfy no envía nada por su cuenta.

## Qué lleva cada correo

| | Error | Mejora |
|---|---|---|
| Preguntas | Área, qué pasó (obligatoria), cómo repetirlo y frecuencia | La idea (obligatoria) y para qué serviría |
| Datos técnicos | Versión y compilación, sistema, dispositivo, procesador, memoria, espacio, pantalla, tema, idioma y red, según lo que ofrece cada plataforma | Versión y plataforma |
| Registros | Activados. Se pueden quitar | No |

«Ver qué se envía» muestra el contenido completo antes de abrir el correo. El asunto va siempre en español, por ejemplo `[Openfy] Error · Reproducción · Android 0.19.5 (42)`, para poder filtrarlo.

## Cómo se envía

| Plataforma | Con archivo | Sin archivo |
|---|---|---|
| Android | Correo con el archivo adjunto. Sin aplicación de correo, menú de compartir | Correo |
| iOS | Mail con el archivo adjunto. Sin Mail configurado, menú de compartir | Mail, o la aplicación que abra `mailto:` |
| macOS | La aplicación de correo con el archivo adjunto. Sin una compatible, guarda una copia, la muestra en Finder y abre `mailto:` | Aplicación de correo o `mailto:` |
| Windows y web de escritorio | Guarda el archivo en Descargas y abre el correo con un resumen. La persona lo adjunta | Correo |
| PWA en el teléfono | Menú de compartir con el archivo. Si no existe, como en el escritorio | Correo |

Un enlace `mailto:` no admite adjuntos y Windows recorta los muy largos, así que el borrador se limita a 1900 caracteres. Primero se quitan los errores más antiguos del resumen y después se recorta el texto. El archivo lo conserva completo.

## Qué registros se incluyen

Cada registro se limita a los últimos 256 × 1024 caracteres.

- **Windows:** los eventos de la app y del servidor en esta sesión y en la anterior, y los errores persistentes. Ver [logs por sesión](session-diagnostics.md).
- **Web:** los errores del navegador guardados en el dispositivo (200 líneas) y los últimos 100 fallos del servidor, que se piden a `GET /api/diagnostics`. Si el servidor no responde en 3 s, el reporte sale sin ellos.
- **Android:** los eventos de la app, las excepciones que la cerraron, el estado de la caché y las descargas y el registro del proceso. Desde Android 11, también los últimos cierres anómalos que recuerda el sistema.
- **macOS:** los eventos de la app, sin direcciones ni contenido, y el último cierre inesperado que entrega MetricKit.
- **iOS:** los eventos de la app y el último cierre inesperado o bloqueo que entrega MetricKit. iOS lo entrega después de reabrir la app y puede tardar.

## Privacidad

Antes de mostrar o guardar los registros se sustituyen los enlaces firmados, las consultas de URL, los tokens, los correos, las direcciones IP, los nombres de equipos de la red y el nombre de usuario en las rutas. Los identificadores de canciones se conservan porque hacen falta para repetir el fallo. No se limpia lo que la persona escribe.

`GET /api/diagnostics` tampoco devuelve rutas absolutas y usa el control de acceso del resto de la API.

## Reglas compartidas

`tests/fixtures/contact-report-contract.json` fija el asunto, las áreas, la limpieza, el formato del archivo, el resumen de errores y el recorte. Lo cargan Vitest, xUnit, Android e iOS. Android no usa el límite de `mailto:` porque entrega el texto completo a la aplicación de correo.

El correo de iOS solo se puede comprobar en un iPhone: el simulador no tiene Mail configurado.
