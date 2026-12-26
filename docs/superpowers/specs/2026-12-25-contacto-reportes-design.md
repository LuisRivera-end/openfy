# Contacto: reportar un error y sugerir una mejora

**Estado:** aprobado por el propietario el 2026-12-25. **Plataformas:** Web/PWA, Windows, Android, iOS.

## Motivo

El borrador anterior solo llevaba plataforma, versión y compilación. El propietario no podía investigar un fallo sin pedir después el sistema, el dispositivo y los registros.

## Decisiones

- Todo sigue por correo a `leliezerrivera@gmail.com`. No hay servidor intermedio.
- Ajustes ofrece dos entradas: «Reportar un error» y «Sugerir una mejora». Cada una abre su formulario.
- **Error:** área, qué pasó (obligatorio), cómo repetirlo y frecuencia. Añade datos técnicos y, si la persona no lo quita, los registros.
- **Mejora:** la idea (obligatoria) y para qué serviría. Solo añade plataforma y versión.
- «Incluir registros» empieza activado y visible. El texto explica que facilitan la solución de errores y que pueden incluir identificadores de canciones.
- «Ver qué se envía» muestra el texto exacto antes de abrir el correo.
- El asunto va siempre en español para poder filtrarlo: `[Openfy] Error · Reproducción · Android 0.19.5 (42)`.
- Los registros se limpian al preparar el reporte: enlaces firmados, consultas, tokens, correos, IP, nombres de equipos y nombre de usuario en las rutas.

## Envío

| Plataforma | Con archivo | Sin archivo |
|---|---|---|
| Android | Correo con el archivo adjunto | Correo |
| iOS | Correo de Mail con el archivo adjunto; sin Mail configurado, menú de compartir | Correo |
| Windows y web de escritorio | Guarda el archivo en Descargas y abre el correo con un resumen | Correo |
| PWA en teléfono | Menú de compartir con el archivo; si no existe, como en el escritorio | Correo |

Un enlace `mailto:` no admite adjuntos y Windows recorta los de más de unos 2000 caracteres. El borrador se limita a 1900: primero se quitan los errores más antiguos y después se recorta el texto, que queda completo en el archivo.

## Datos nuevos

- Android: excepciones no capturadas y últimas salidas anómalas del sistema.
- iOS: último cierre inesperado mediante MetricKit.
- Windows: se conserva también la sesión anterior.
- Web: errores del navegador guardados en el dispositivo y fallos recientes del servidor (`GET /api/diagnostics`), sin rutas absolutas.

## Alternativas descartadas

- Envío automático desde la app: exige un servicio externo y credenciales. El propietario pidió seguir con correo.
- Incidencias públicas de GitHub: exigen una cuenta y publicarían los registros.
