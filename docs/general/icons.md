# Ícono de Openfy

> **Categoría:** General · Identidad e iconos | **Plataformas:** Web/PWA, iOS, Windows, Android | **Tipo:** Referencia de activos | **Estado:** Vigente (0.7.2) | **Código:** `public/icons/openfy.svg`, `shared/branding/logos.json`, `scripts/create-icons.mjs`

La fuente base sigue siendo `public/icons/openfy.svg`, acompañada desde la 0.7.2 por el catálogo multiplataforma [shared/branding/logos.json](../../shared/branding/logos.json) (`classic`, `lilac` oscuro/claro y futuras variantes oficiales; ver arquitectura completa en [Marca, logotipos y fuentes personalizadas](branding.md)). `npm run icons` genera cada variante a la resolución final directamente desde el SVG vectorizado:

- **Web/PWA:** PNG de 192, 512 y 1024 px (`public/icons/` para Clásico, `public/icons/<id>/` y `public/icons/<id>-light/` para variantes como Lila), más los SVG de interfaz/favicon usados por el selector de logotipo y el manifiesto dinámico (`/manifest.webmanifest`).
- **iOS:** PNG opacos de 120, 152, 167 y 180 px con `sizes` explícito y `apple-touch-icon.png` de 1024 px por variante. Un acceso ya instalado en la pantalla de inicio de iOS puede conservar su ícono anterior; cambiar los archivos del servidor o las cookies no garantiza que Safari lo renueve de inmediato.
- **Iconos adaptativos:** `maskable-512.png` conserva fondo opaco y el símbolo dentro de la zona segura central.
- **Windows:** `Openfy.ico`, `Openfy-lilac.ico` (16, 20, 24, 30, 32, 36, 40, 48, 60, 64, 72, 80, 96, 128 y 256 px) y los PNG de interfaz (`Openfy.png`, `Openfy-lilac.png`, `Openfy-lilac-light.png`) en `desktop/Openfy.Windows/Assets/`.
- **Android:** vectores en `android/app/src/main/res/drawable/` (`ic_openfy.xml`, `ic_openfy_lilac.xml`) enlazados a `<activity-alias>` en `AndroidManifest.xml`.

Con `--check`, `node scripts/create-icons.mjs --check` verifica que todos los archivos generados por variante y todos los `<activity-alias>` del catálogo existan. Los tamaños siguen la guía de [Safari](https://developer.apple.com/library/archive/documentation/AppleApplications/Reference/SafariWebContent/ConfiguringWebApplications/ConfiguringWebApplications.html) y [Microsoft](https://learn.microsoft.com/en-us/windows/apps/design/iconography/app-icon-construction).
