# Marca, logotipos y fuentes personalizadas

> **Categoría:** General · Marca y personalización | **Plataformas:** Web/PWA, Windows, Android | **Tipo:** Arquitectura y referencia | **Estado:** Vigente (0.7.2) | **Código:** `shared/branding/logos.json`, `shared/fonts/catalog.json`, `shared/utils/branding.ts`, `shared/utils/font-name.ts`, `app/lib/branding-db.ts`, `desktop/Openfy.Core/BrandingCatalog.cs`, `desktop/Openfy.Windows/Services/Branding.cs`, `android/.../ui/Branding.kt`

Desde la **0.7.2**, **Ajustes → Personalización** amplía la configuración por dispositivo con dos controles independientes del tema visual: **Logotipo** (para elegir una variante oficial, seguir al tema o importar una imagen propia) y **Fuente** (para elegir una tipografía del sistema o importar archivos `.ttf` / `.otf`, además de `.woff` / `.woff2` en la web). Al igual que el tema y el modo, estas preferencias son **locales a cada dispositivo** y no se sincronizan.

---

## 1. Logotipo de Openfy (`shared/branding/logos.json`)

El catálogo de variantes oficiales está definido en [`shared/branding/logos.json`](../../shared/branding/logos.json) (`classic`, `lilac`, extensible en futuros lotes de color como gris o amarillo). Las variantes oficiales forman parte del catálogo del sistema y **nunca** se mezclan con la opción **Personalizado** (`custom`), reservada exclusivamente para la imagen importada por cada usuario.

| Valor | Significado | Dónde aplica dentro y fuera de la app |
|---|---|---|
| `auto` (predeterminado) | Sigue al tema activo (`themeIds` en `logos.json`) | Barra lateral / carga, pestaña, ventana y launcher según el tema |
| `classic`, `lilac`, … | Fuerza la variante oficial indicada | Misma superficie por plataforma con icono verde clásico o lila |
| `custom` | Imagen importada por el usuario (máx. 5 MB) | Según las capacidades reales de cada sistema operativo (ver abajo) |

### Superficies por plataforma

- **Web / PWA**
  - **UI, carga y pestaña:** [app/stores/appearance.ts](../../app/stores/appearance.ts), [app/spa-loading-template.html](../../app/spa-loading-template.html) y el script previo al pintado en [nuxt.config.ts](../../nuxt.config.ts) aplican la variante o la imagen personalizada (`custom` en IndexedDB `openfy-branding` + caché ligera de 192 px en `localStorage['openfy-logo-custom']`) antes de montar la aplicación y actualizan favicon e `apple-touch-icon`.
  - **Manifiesto dinámico:** `pwa.manifest: false` en [nuxt.config.ts](../../nuxt.config.ts) desactiva la generación estática de `manifest.webmanifest` para que [server/routes/manifest.webmanifest.get.ts](../../server/routes/manifest.webmanifest.get.ts) responda según la cookie `openfy-logo` con los iconos oficiales correspondientes (`classic` si está seleccionado `custom`). Las PWA ya instaladas dependen del navegador para refrescar su icono externo.
- **Windows (WinUI 3 + Setup)**
  - **Ventanas y bandeja:** `ThemeStartup.Logo` y [Branding.cs](../../desktop/Openfy.Windows/Services/Branding.cs) actualizan en vivo la cabecera lateral, `StartupWindow`, `AppWindow.SetIcon` en principal, mini, widget y pantalla completa, y [TrayIcon.cs](../../desktop/Openfy.Windows/Services/TrayIcon.cs). Para `custom`, se recorta a cuadrado y se genera `custom.png` (256 px) y un `.ico` multi-resolución con [IcoWriter.cs](../../desktop/Openfy.Core/IcoWriter.cs).
  - **Accesos directos del escritorio/menú Inicio/barra de tareas:** fuera de modos de desarrollo (`--workspace`), pruebas y `OPENFY_INSTALL_TEST_ROOT`, copia el `.ico` activo a `<StateRoot>/branding/shortcut.ico`, actualiza los `.lnk` existentes del menú Inicio, Escritorio y `User Pinned\TaskBar`, y notifica a Explorer con `SHChangeNotify`. [Openfy.Setup/Program.cs](../../desktop/Openfy.Setup/Program.cs) conserva `shortcut.ico` al actualizar o reparar la instalación.
- **Android (Compose)**
  - **Icono del launcher y splash de Android 12+:** [AndroidManifest.xml](../../android/app/src/main/AndroidManifest.xml) declara `<activity-alias>` separados (`.LauncherClassic`, `.LauncherLilac`). `LauncherIcon.applyIfNeeded` cambia el alias en `MainActivity.onStop()` con `DONT_KILL_APP` para no reiniciar la tarea mientras se usa Ajustes. Al cerrar y reabrir desde el launcher, el sistema muestra automáticamente el icono del alias en el escritorio y en el splash inicial.
  - **Logo personalizado:** Android no permite generar recursos de launcher dinámicos en un APK ya firmado; al seleccionar `custom`, la app guarda la imagen (512 px), actualiza la vista previa y ofrece **Añadir acceso directo con este logo** mediante `ShortcutManagerCompat.requestPinShortcut` con icono adaptativo en zona segura (72/108 dp).

---

## 2. Tipografía global (`shared/fonts/catalog.json`)

La aplicación mantiene un único ajuste global de tipografía por dispositivo (`"openfy"` predeterminada):

- En **Windows** conservando la selección óptica nativa (`Segoe UI Variable Small/Text/Display` según tamaño de texto) para `"openfy"`, usando la familia seleccionada cuando se elige otra fuente, y mostrando todas las familias enumeradas con Win2D (`CanvasTextFormat.GetSystemFontFamilies()`).
- En **Android** conservando el `InterFontFamily` empaquetado (`R.font.inter_*`) para `"openfy"`, los alias del sistema (`sans-serif`, `sans-serif-condensed`, `serif`, `monospace`, `serif-monospace`, `casual`, `cursive`, `sans-serif-smallcaps`) detectados en el dispositivo mediante `FontStore.isSystemAliasSupported`, o fuentes importadas.
- En **Web/PWA** usando `system` / pilas CSS locales del sistema en `--font-sans`, más fuentes importadas registradas con `FontFace`.

### Importación privada de fuentes

- **Formatos y límites:** `.ttf` y `.otf` en nativo (más `.woff` y `.woff2` en Web); hasta **10 fuentes importadas** por dispositivo y **20 MB** por archivo. Se rechazan colecciones `.ttc`/`.otc` o archivos dañados.
- **Lectura `sfnt`:** [shared/utils/font-name.ts](../../shared/utils/font-name.ts), [FontNameReader.cs](../../desktop/Openfy.Core/FontNameReader.cs) y [FontNameReader.kt](../../android/app/src/main/java/app/openfy/android/ui/FontNameReader.kt) comparten contrato en [font-name-contract.json](../../tests/fixtures/font-name-contract.json), leyendo `name` (`nameID 16` tipográfico con respaldo `nameID 1` heredado) y peso de `OS/2`.
- **Almacenamiento sin privilegios del sistema:**
  - **Web/PWA:** IndexedDB (`openfy-branding` vía Dexie, ID SHA-256 hex16 calculado con `@noble/hashes/sha2.js` para funcionar incluso en contextos HTTP locales sin `crypto.subtle`).
  - **Windows:** copias en `<StateRoot>/branding/fonts/` espejadas a `<AppBaseDir>/UserFonts/` y referenciadas con URI privado `ms-appx:///UserFonts/<archivo>#<Familia>` tras validar su carga, sin tocar el registro `HKCU\...\Fonts`.
  - **Android:** archivos en `filesDir/branding/fonts/` validados con `Typeface.createFromFile` y aplicados con `FontFamily(Font(file))` en `OpenfyTheme`.

---

## 3. Responsabilidad del usuario

Al importar imágenes o archivos de tipografía propios en Ajustes → Personalización de Web/PWA, Windows y Android, se muestra explícitamente el aviso: **«Los archivos importados en Openfy son responsabilidad del usuario.»** (`settings.personalization.logo.disclaimer` y `settings.personalization.font.disclaimer`).

---

## 4. Activos generados y validación

- `npm run icons` (`scripts/create-icons.mjs`) genera los SVG/PNG/ICO/vectores Android de todas las variantes definidas en `shared/branding/logos.json`; `--check` falla si falta alguno o si `AndroidManifest.xml` no declara todos los `<activity-alias>`.
- En Android, la tarea Gradle `buildBranding` ([generate-branding-assets.mjs](../../scripts/generate-branding-assets.mjs)) empaqueta `logos.json` y `catalog.json` en `assets/branding/`.
- En Windows, [Openfy.Windows.csproj](../../desktop/Openfy.Windows/Openfy.Windows.csproj) incrusta `Assets/Openfy*.ico|png` mediante comodines para que nuevas variantes oficiales pasen automáticamente al empaquetado.
