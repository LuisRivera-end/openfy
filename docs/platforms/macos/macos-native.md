# Openfy nativo en macOS

> **Categoría:** Plataforma · macOS | **Plataformas:** macOS 14 o posterior, Apple Silicon e Intel | **Tipo:** Arquitectura y guía | **Estado:** 1.0.0 beta, sin publicar y sin probar en una Mac física | **Código:** `macos/`, `ios/Openfy/`, `.github/workflows/macos.yml`

Openfy para Mac (`app.openfy.macos`) busca y reproduce YouTube Music, guarda la biblioteca en SQLite e importa archivos propios sin servidor ni PC. El motor es el de iOS, compilado desde la misma carpeta. Las páginas, la ventana y las funciones de escritorio son propias.

Ante una duda de comportamiento manda iOS, después Android y después Windows. Windows orienta la disposición de escritorio.

## Estructura

| Carpeta | Contenido |
|---|---|
| `macos/project.yml` | Proyecto XcodeGen. Toma `ios/Openfy` con exclusiones y añade `macos/Openfy`. El `.xcodeproj` no se versiona |
| `ios/Openfy/Platform/` | Alias y adaptadores que compilan en las dos plataformas |
| `ios/Openfy/Link/Core/` | Protocolo, diario y reglas de Openfy Link que usan Mac e iPhone |
| `macos/Openfy/App/` | Entrada, servicios, ventanas y salida de audio |
| `macos/Openfy/Shell/` | Barra lateral, barra superior, navegación, reproductor flotante y panel derecho |
| `macos/Openfy/Pages/` | Inicio, Buscar, Biblioteca, detalle, Favoritas, Descargas, Historial y Más reproducidas |
| `macos/Openfy/Player/` | Reproductor ampliado, cola, letras, vídeo, volumen y dispositivos |
| `macos/Openfy/BigPicture/` | Big Picture, Escenas y la ventana de Tu resumen |
| `macos/Openfy/Desktop/` | Menús, atajos, barra de menús, minirreproductor, Dock, Discord, App Intents y actualizaciones |
| `macos/Openfy/Link/` | Servidor TLS, Bonjour, vínculos, traspaso y archivos |
| `macos/Openfy/Social/` | Vistas nativas de Amigos sobre la sesión compartida |
| `macos/Openfy/Settings/` | Ventana de Ajustes |
| `macos/Openfy/Diagnostics/` | Vigilante del hilo principal, memoria y recorridos de prueba |
| `macos/OpenfyMacTests/`, `macos/OpenfyMacUITests/` | Pruebas propias, capturas y vídeos |

El reproductor ampliado se retira un tiempo fijo después de cerrarlo (`SlidingCover`, en `MainWindow.swift`), acabe o no su animación. Con una transición de SwiftUI, una animación atascada lo dejaba encima de la ventana. El fondo animado deja de dibujar en cuanto empieza el cierre: los fotogramas entregados con el reproductor ya invisible podían quedarse en memoria.

El producto y el módulo se llaman `Openfy`. Por eso `ios/OpenfyTests` se ejecuta también contra la app de Mac. Un archivo compartido cambia solo dentro de `#if os(macOS)` o mediante `Platform/`. Las excepciones son las del [registro de paridad](../../general/platform-parity.md).

## Ventana y escritorio

- **Cerrar la ventana no detiene la música.** El Dock y el icono de la barra de menús la reabren. ⌘Q guarda la sesión y sale.
- **Tablas de canciones.** Un clic selecciona y doble clic o Intro reproduce. Mayús y ⌘ amplían la selección. El menú contextual actúa sobre todas las seleccionadas.
- **Volumen.** Es el de Openfy y se guarda. No cambia el del sistema.
- **Salida de audio.** La música se pausa si se desconecta la salida en uso. Al despertar el equipo no se reanuda sola.
- **Logotipo.** Sigue siempre el tema y el color elegidos, también en el Dock.
- **Importar.** ⌘O, arrastrar a la ventana o soltar sobre el Dock. Admite MP3, M4A, AAC y FLAC.

| Acción | Atajo |
|---|---|
| Reproducir o pausar | Espacio, K |
| Siguiente y anterior | ⌘→, ⌘← |
| Avanzar y retroceder | ⇧→, ⇧← |
| Volumen | ⌘↑, ⌘↓ |
| Silenciar, aleatorio, repetir, favorita | M, A, R, F |
| Cola y letras | C, L |
| Buscar | ⌘K, ⌘F |
| Atrás y adelante | ⌘[, ⌘] y botones laterales del ratón |
| Big Picture | B, ⌃⌘F |
| Minirreproductor | ⌥⌘M |
| Nueva playlist e importar | ⌘N, ⌘O |
| Cerrar el panel | Esc |

`shortcuts-contract.json` fija los atajos en su bloque `mac`, que comprueba `ShortcutsMacTests`.

## Datos

Todo está en `~/Library/Application Support/Openfy`:

- `library.sqlite`: GRDB con las migraciones de iOS, de `v1-library` a `v9-sync-links`.
- `sync-identity.json`: identidad TLS, legible solo por el usuario.
- `diagnostics/events.log` y `diagnostics/last-crash.txt`: registros que acompañan a un [reporte de error](../../system/contact-reports.md).

Las actualizaciones se descargan en `~/Library/Caches/app.openfy.macos/Updates`. La app no usa sandbox ni el Llavero.

## Compilar y probar

La app solo compila en macOS con Xcode. En una Mac:

```bash
bash macos/scripts/preparar.sh
xcodebuild test -project macos/Openfy.xcodeproj -scheme Openfy -destination platform=macOS
```

`preparar.sh` instala las dependencias de npm, genera los paquetes web y crea el proyecto. `MacSocialTests` necesita además `node scripts/social-local.mjs --test --memory`. Las pruebas no usan nunca la biblioteca real ni el servicio público de Amigos.

Desde Windows se usa GitHub Actions. `dev` y los PR ejecutan solo «Compilar y probar» y el detector de compases. El resto se pide por separado:

```powershell
gh workflow run macos.yml --ref <rama> -f estabilidad=true
```

| Entrada | Qué ejecuta |
|---|---|
| `intel` | Compilación y pruebas `x86_64` |
| `sanitizers` | Address con Undefined Behavior, y Thread |
| `estabilidad`, `grupos` | Repeticiones con `leaks`, memoria, bloqueos y reposo. `grupos` limita la lista |
| `sesion_larga` | Dos horas de reproducción |
| `videos`, `grupo_video` | Recorridos grabados |
| `capturas` | Cuatro temas en claro y oscuro |
| `ecosistema` | Mac y simulador de iPhone a la vez |
| `paquete` | Paquete universal, DMG y arranque |
| `tag`, `publish` | Paquete con etiqueta y, si se pide, su publicación |
| `provocar` | Un fallo intencionado, para comprobar que el trabajo lo detecta |

Los criterios de memoria, fugas y bloqueos están en [estabilidad](../../superpowers/plans/2026-12-25-macos-1.0.0-beta/estabilidad.md). El límite de una sesión larga es de 2 MB por hora.

## Paquete y publicación

`macos/scripts/package.sh` genera en `macos/build/paquete`:

- `Openfy-macos.dmg`: app universal con firma ad-hoc, enlace a Aplicaciones y licencias.
- `openfy-macos-update.json`: versión, compilación, canal, sistema mínimo, tamaño, SHA-256 y dirección. `MacUpdates.swift` rechaza un manifiesto que no coincida con la publicación.

El script verifica la firma, las dos arquitecturas, la versión, el canal y la dirección del servicio de Amigos. En CI copia la app desde el DMG y la arranca dos veces, primero sin datos y después con la biblioteca que dejó el primer arranque.

Publicar exige una publicación **preliminar** de GitHub con etiqueta `vM.m.p-build.N`. El trabajo se lanza desde esa etiqueta:

```powershell
gh workflow run macos.yml --ref <etiqueta> -f tag=<etiqueta> -f publish=true
```

Se detiene si la publicación no es preliminar, porque los clientes estables no deben recibir la beta. La app comprueba si hay versiones nuevas, descarga el DMG y lo abre. No se reemplaza sola.

## Instalar

1. Abre `Openfy-macos.dmg` y arrastra Openfy a Aplicaciones.
2. Abre Openfy. macOS avisa de que no puede verificar la app, porque no está notarizada.
3. Ve a **Ajustes del Sistema › Privacidad y seguridad** y elige **Abrir igualmente**.
4. Acepta el acceso a la red local cuando lo pida «Tus equipos». Sin ese permiso el iPhone no encuentra la Mac.

Después de actualizar, macOS puede volver a pedir estos permisos porque la firma ad-hoc cambia en cada compilación.

## Límites

- No se ha probado en una Mac física. Faltan el sonido, la fluidez con pantalla y GPU reales, AirPlay, Bluetooth, la cámara, las teclas multimedia, Gatekeeper, Siri, el acceso con Google y macOS 14. El guion es [macos-validation.md](macos-validation.md).
- En Intel, CI omite las pruebas de audio real y de Escenas.
- No incluye CarPlay, reconocer canciones ni la pantalla de bloqueo animada.
- Los archivos propios no aparecen en Discord, igual que en Windows.
- Los formularios de Amigos y los mensajes de su servicio están solo en español.
