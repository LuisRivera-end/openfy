# Marca, logotipo y fuentes personalizadas

> **Categoría:** General · Marca y personalización | **Plataformas:** Web/PWA, Windows, Android, iOS | **Tipo:** Arquitectura y referencia | **Estado:** Vigente (1.0.0 pre-release) | **Código:** `shared/fonts/catalog.json`, `shared/utils/branding.ts`, `shared/utils/font-name.ts`, `app/lib/branding-db.ts`, `desktop/Openfy.Core/BrandingCatalog.cs`, `desktop/Openfy.Windows/Services/Branding.cs`, `android/.../ui/Branding.kt`, `ios/Openfy/App/ThemeHostView.swift`

El logotipo es automático y no se puede elegir. **Ajustes → Personalización** tiene tres apartados: Tema, **Fuente** e Idioma. La fuente es una preferencia **local a cada dispositivo** y no se sincroniza.

---

## 1. Logotipo de Openfy

- **Dentro de Openfy** el logotipo sigue el estilo y su color. Es verde en Clásico y se tiñe con `colorLogo(seed)` en Glass, Clay y Minimal. En una página de artista o álbum con color propio, la barra lateral usa el tono de esa página.
- **Fuera de Openfy** se usa siempre el icono verde original, porque el sistema no permite teñirlo con el color elegido.

Entre la 0.7.2 y la 1.0.0 existió un selector con las opciones Automático, Clásico, Color y Personalizado. Se retiró junto con el icono lila estático y la imagen importada. Las preferencias `logo` guardadas por esas versiones se ignoran.

| Plataforma | Dentro | Fuera | Migración desde versiones anteriores |
|---|---|---|---|
| Web/PWA | Barra lateral, pantalla de carga y pestaña: `resolveWebLogo` y `resolveChromeWebLogo`. El SVG teñido se guarda en `openfy-logo-color` para que el script de arranque lo muestre antes del primer pintado. | `/manifest.webmanifest` y `apple-touch-icon` | Se borran `openfy-logo`, `openfy-logo-custom`, la cookie `openfy-logo` y la tabla `logos` de `openfy-branding` (versión 2). Una PWA instalada renueva su icono cuando lo decide el navegador. |
| Windows | Barra lateral y ventana de inicio: `Branding.SetLogoImage` | Ventanas, bandeja y accesos directos: `Branding.IcoPath` | `Branding.RestoreShellIcons` devuelve los accesos directos al icono de `Openfy.exe` al arrancar, y borra `branding/shortcut.ico` y `branding/logo/`. No se ejecuta con `--workspace` ni en las comprobaciones. |
| Android | No muestra el logotipo; la vista previa de color personalizado usa `OpenfyGlyphMark`. | Launcher, pantalla de arranque y fondo animado: `ic_openfy` | `LauncherIcon.restoreIfNeeded` reactiva `.LauncherClassic` al salir de la app. |
| iOS | No muestra el logotipo. | `AppIcon` | `ThemeHostView` vuelve al icono principal si quedó seleccionado el alternativo. |

El alias `.LauncherLilac` de Android sigue en el manifiesto, ya con el icono verde. **No lo elimines:** quien tenía activo el icono lila conserva `.LauncherClassic` desactivado tras actualizar, y sin ese alias Openfy desaparecería del launcher.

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

Al importar archivos de tipografía propios en Ajustes → Personalización de Web/PWA, Windows y Android, se muestra explícitamente el aviso: **«Los archivos importados en Openfy son responsabilidad del usuario.»** (`settings.personalization.font.disclaimer`).

---

## 4. Activos generados y validación

- `npm run icons` (`scripts/create-icons.mjs`) genera los PNG de la web y los PNG/ICO de Windows desde `public/icons/openfy.svg`; `--check` falla si alguno falta o está desactualizado.
- En Android, la tarea Gradle `buildBranding` ([generate-branding-assets.mjs](../../scripts/generate-branding-assets.mjs)) empaqueta el catálogo de fuentes en `assets/branding/`.
- Cobertura: `tests/unit/branding.test.ts`, `tests/e2e/branding.spec.ts`, `BrandingTests.cs` y `BrandingTest.kt`.
