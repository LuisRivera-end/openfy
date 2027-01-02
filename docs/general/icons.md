# Ícono de Openfy

> **Categoría:** General · Identidad e iconos | **Plataformas:** Web/PWA, iOS, Windows, Android | **Tipo:** Referencia de activos | **Estado:** Vigente para 1.0.0 pre-release con controles nativos de Amigos en Windows | **Código:** `public/icons/openfy.svg`, `scripts/create-icons.mjs`

La única fuente es `public/icons/openfy.svg`. Openfy la tiñe en tiempo de ejecución con el color del estilo; los archivos estáticos son siempre verdes (ver [Marca, logotipo y fuentes personalizadas](branding.md)). `npm run icons` los genera a la resolución final:

- **Web/PWA:** PNG de 192, 512 y 1024 px en `public/icons/`, usados por `/manifest.webmanifest`.
- **iOS:** PNG opacos de 120, 152, 167 y 180 px con `sizes` explícito y `apple-touch-icon.png` de 1024 px. Un acceso ya instalado en la pantalla de inicio de iOS puede conservar su ícono anterior; cambiar los archivos del servidor no garantiza que Safari lo renueve de inmediato.
- **Iconos adaptativos:** `maskable-512.png` conserva fondo opaco y el símbolo dentro de la zona segura central.
- **Windows:** `Openfy.ico` (16, 20, 24, 30, 32, 36, 40, 48, 60, 64, 72, 80, 96, 128 y 256 px) y `Openfy.png` en `desktop/Openfy.Windows/Assets/`.
- **Android:** vector `ic_openfy.xml` en `android/app/src/main/res/drawable/`, mantenido a mano.

Para los controles de WinUI, `node scripts/create-native-icons.mjs` convierte los trazados locales de Lucide y los controles de transporte de Openfy en `Views/Ui.Icons.cs`. El perfil usa estos vectores para Amigos, búsqueda, conexión, edición, compartir y ajustes. La licencia de Lucide se conserva en `desktop/licenses/`.

Con `--check`, `node scripts/create-icons.mjs --check` verifica que los archivos generados estén al día. Los tamaños siguen la guía de [Safari](https://developer.apple.com/library/archive/documentation/AppleApplications/Reference/SafariWebContent/ConfiguringWebApplications/ConfiguringWebApplications.html) y [Microsoft](https://learn.microsoft.com/en-us/windows/apps/design/iconography/app-icon-construction).
