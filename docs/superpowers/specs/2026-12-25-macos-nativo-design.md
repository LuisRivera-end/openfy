# Openfy nativo para macOS · diseño

> **Categoría:** Plataforma · macOS | **Plataformas:** macOS (con cambios en iOS, Windows, Android, servidor y sitio) | **Tipo:** Diseño | **Estado:** Implementado para la 1.0.0 beta. Lo vigente está en la [guía de macOS](../../platforms/macos/macos-native.md) | **Plan:** [`2026-12-25-macos-1.0.0-beta.md`](../plans/2026-12-25-macos-1.0.0-beta.md) | **Relacionado:** [Openfy Link](2026-12-25-openfy-link-design.md)

## Objetivo

Una app de Mac completa, construida sobre el motor y el diseño de iOS, que se entrega en una sola ejecución como **1.0.0 beta**. Funciona sin PC ni iPhone y gana funciones cuando el iPhone está cerca.

**No es objetivo:** reescribir el motor, crear una versión Catalyst, publicar en la App Store ni usar un servidor Node dentro de la Mac.

**Sería un fracaso** aunque compile: que parezca una app de iPhone estirada, que pierda memoria o se trabe durante una sesión larga, o que una regla se comporte distinto que en iOS sin estar registrada como excepción.

## Decisiones cerradas

| Tema | Decisión |
|---|---|
| Interfaz | SwiftUI con AppKit donde SwiftUI no llegue |
| Referencia ante dudas | iOS → Android → Windows. Windows solo orienta lo propio de escritorio |
| Sistemas | macOS 14 o posterior, binario universal `arm64` + `x86_64` |
| Firma | Ad-hoc, sin equipo, sin notarizar y sin *hardened runtime* |
| Sandbox | No |
| Bundle | `app.openfy.macos`, nombre visible `Openfy` |
| Datos | `~/Library/Application Support/Openfy` (la misma función `LibraryDatabase.filesRoot()`) |
| Exclusiones | CarPlay, reconocer canciones, escáner QR, pantalla de bloqueo animada |

## Alternativas consideradas

| Opción | Por qué no |
|---|---|
| Mac Catalyst | Rápida, pero hereda la barra de pestañas, los gestos y las medidas táctiles. Barra de menús y minirreproductor exigirían un puente AppKit |
| Envolver la PWA | Necesita un servidor y pierde el motor nativo de audio, Mixup y descargas |
| Copiar `ios/` a `macos/` | Duplica más de 170 archivos y cada corrección habría que hacerla dos veces |
| **Compartir `ios/Openfy` y escribir las páginas de Mac** | Elegida. El motor es uno solo y la ventana es de escritorio |

## Estructura

```text
ios/Openfy/            motor, modelos y componentes compartidos
ios/Openfy/Platform/   alias y adaptadores (nuevo, compila en las dos plataformas)
ios/Openfy/Link/       protocolo de Openfy Link y lado iPhone (nuevo)
macos/project.yml      XcodeGen: ../ios/Openfy con exclusiones + macos/Openfy
macos/Openfy/
  App/                 entrada, servicios, ciclo de vida
  Shell/               ventana, barra lateral, navegación, mini flotante
  Pages/               Inicio, Buscar, Biblioteca, detalle, Descargas…
  Settings/            Ajustes y sus páginas propias
  Player/              reproductor ampliado, cola, letras, vídeo, dispositivos
  BigPicture/          Clásico, Escenas y Recap en pantalla completa
  Desktop/             menús, atajos, barra de menús, minirreproductor, Discord, actualizaciones
  Link/                servidor de sincronización y enlace
  Diagnostics/         vigilante de bloqueos y memoria
macos/OpenfyMacTests/  pruebas propias de Mac
macos/OpenfyMacUITests/ recorridos con vídeo
```

- El producto y el módulo se llaman `Openfy`. Así `@testable import Openfy` permite ejecutar `ios/OpenfyTests` sin copiarlas.
- Un archivo compartido solo cambia dentro de `#if os(macOS)` o a través de `Platform/`. El comportamiento de iOS no cambia, salvo donde este diseño lo dice.
- Si una página de iOS queda excluida y contiene tipos que otro archivo usa, esos tipos se mueven a un archivo compartido. No se duplican.
- La disposición de cada archivo está en la [matriz](../plans/2026-12-25-macos-1.0.0-beta/matriz.md).

### `Platform/`

| Archivo | Contenido |
|---|---|
| `PlatformImage.swift` | `PlatformImage`, `PlatformColor`, `PlatformFont`, conversión a `CGImage`, JPEG y `Image` |
| `PlatformView.swift` | `PlatformViewRepresentable` y sus nombres de métodos para `UIView`/`NSView` |
| `PlatformModifiers.swift` | Equivalentes de `navigationBarTitleDisplayMode`, barra de navegación, `keyboardType`, `fullScreenCover` y vibración. En Mac no hacen nada o usan la presentación indicada |
| `PlatformActions.swift` | Abrir enlaces, copiar, compartir, nombre del equipo, estado activo |
| `DisplayLink.swift` | `CADisplayLink` en iOS y `NSView.displayLink(target:selector:)` en Mac |
| `AudioRoute.swift` | Protocolo del coordinador de audio. iOS conserva `AudioSessionCoordinator` |

## Ventana

- Ventana principal única: 1180 × 760 al abrir por primera vez y 860 × 600 como mínimo. Recuerda tamaño, posición y estado de la barra lateral.
- `NavigationSplitView` con barra lateral de 220 a 300 pt y contenido. Barra de título integrada y arrastrable.
- **Cerrar la ventana no detiene la música.** El icono del Dock la reabre. ⌘Q guarda la sesión, vacía la escucha y sale.
- Con «Mostrar en la barra de menús» desactivado, el Dock sigue siendo la entrada.
- Ancho cómodo: el texto y los formularios se limitan a 720 pt; las rejillas ocupan todo el ancho.

### Barra lateral

1. **Inicio**, **Buscar**, **Biblioteca**, **Descargas**.
2. **Tu música:** Favoritas, Más reproducidas, Historial, Tu resumen cuando exista.
3. **Playlists:** todas, con «Crear playlist» en la cabecera, menú contextual y destino para soltar canciones.
4. Pie: estado del iPhone o del PC vinculado, si lo hay.

Atrás y adelante conservan una pila por sección, con ⌘[ y ⌘], los botones laterales del ratón y el deslizamiento de dos dedos.

### Mini reproductor flotante

Centrado abajo sobre el contenido, con 24 pt de margen y 760 pt de ancho máximo. Lleva portada, título, artista, favorita, transporte, posición, volumen, cola, letras, dispositivo y ampliar. En Clásico y Glass usa Liquid Glass desde macOS 26 y material antes. En Clay y Minimal usa su superficie opaca. El contenido reserva su alto para que nada quede tapado.

## Páginas

Las reglas, textos, orden, límites y estados son los de iOS. Cambia la composición:

| Página | Composición en Mac |
|---|---|
| Inicio | Saludo, accesos y carruseles con flechas al pasar el puntero. Cuatro a siete tarjetas según el ancho |
| Buscar | Campo en la barra superior con ⌘F, recientes y sugerencias debajo. Resultado principal a la izquierda y canciones a la derecha desde 1000 pt |
| Biblioteca | Selector Canciones, Playlists, Álbumes y Artistas; filtros en un menú emergente. Las canciones se muestran en tabla |
| Álbum, artista y playlist | Cabecera horizontal con portada, tinte y acciones; tabla de canciones debajo |
| Favoritas, Descargas e Historial | Cabecera compacta y tabla |
| Más reproducidas | Podio y listas en columnas |
| Ajustes | Ventana propia con ⌘, y barra lateral de secciones |

**Tabla de canciones:** número o portada, título, artista, álbum, duración, descarga y favorita. Un clic selecciona, doble clic o Intro reproduce, Mayús y ⌘ amplían la selección, y clic derecho abre el mismo menú que «Más». En iOS un toque reproduce; aquí cambia por ser un control nativo y se registra en `platform-parity.md`. Con varias canciones seleccionadas, el menú actúa sobre todas.

**Arrastrar:** canciones hacia playlists, la cola y Favoritas; archivos de audio desde Finder hacia la ventana o el Dock para importarlos.

## Reproductor

- **Ampliado:** cubre la ventana con el fondo ambiental. Portada a un lado y letras o cola al otro, según `ImmersiveLayout`. Por debajo de 1000 pt se muestra un panel cada vez. Esc cierra primero la cola o las letras y después el reproductor.
- **Cola:** panel derecho; reordenar arrastrando, quitar, «A continuación» y siguiente ronda como en iOS.
- **Vídeo:** mismo `MusicVideoPlayer`, con pantalla completa y subtítulos.
- **Volumen:** nuevo en Mac. Es el volumen de Openfy, no el del sistema. Se guarda, y silenciar recuerda el nivel previo.
- **AirPlay:** `AVRoutePickerView` de AppKit.
- **Big Picture:** ventana propia en pantalla completa, en el monitor elegido. Oculta el puntero en reposo y evita que la pantalla se apague solo mientras suena.
- **Escenas:** el mismo estudio y contrato, con el modo Mac de `scenes-player`.
- **Recap:** en ventana ampliada con la proporción de la historia. Guardar usa `NSSavePanel`; compartir usa `NSSharingServicePicker`.

### Modo Mac de `scenes-player`

`scenes-player/bridge.ts` deduce hoy «móvil» del fragmento `#stage` o `#settings`. Esa marca mezcla dos cosas: el transporte de mensajes de WebKit y el diseño táctil limitado a 30 fps. Se separan:

| | iOS y Android | Mac | Windows |
|---|---|---|---|
| Transporte | Nativo móvil | WebKit | WebView2 |
| Archivos | Locales, un script clásico | Locales, un script clásico | Servidor virtual |
| Diseño | Táctil | Escritorio | Escritorio |
| Límite | 30 fps | 60 fps | 60 fps |

Se genera con `node scripts/build-scenes-player.mjs macos/build/scenes-player --mac`. `scenes-studio-contract.json` añade `native.mac`. `SceneStudioContract.clockHz` es 60 en Mac.

## Audio y sistema

| Situación | Comportamiento |
|---|---|
| Se desconecta la salida en uso | Pausa, como en iOS. Se detecta con Core Audio |
| Se cambia de salida por elección | Continúa por la nueva |
| Reposo del equipo | Guarda sesión y pausa. Al despertar no reanuda solo |
| Otra app reproduce audio | No se interrumpe: macOS mezcla. Excepción de plataforma |
| Ventana oculta o minimizada | La música sigue; escenas, vídeo y animaciones dejan de dibujar |
| Reproduciendo | `ProcessInfo.beginActivity` evita App Nap. Se libera al pausar |
| Centro de control y teclas multimedia | `MPNowPlayingInfoCenter.playbackState` explícito y los mismos comandos que iOS |

## Escritorio

- **Barra de menús:** Openfy, Archivo, Edición, Visualización, Reproducción, Ventana y Ayuda. Todo comando tiene su entrada, y se desactiva cuando no aplica.
- **Atajos:** los de `shortcuts-contract.json` con un mapa `mac`. Los que usan Ctrl pasan a ⌘ porque Ctrl + flechas es de Mission Control.

| Acción | Mac |
|---|---|
| Reproducir o pausar | Espacio · K |
| Siguiente, anterior | ⌘→ · ⌘← |
| Avanzar, retroceder 10 s | ⇧→ · ⇧← |
| Volumen | ⌘↑ · ⌘↓ |
| Buscar | ⌘K · ⌘F |
| Atrás, adelante | ⌘[ · ⌘] · botones laterales |
| Silenciar, aleatorio, repetir, favorita, cola, letras | M, A, R, F, C, L |
| Big Picture | B · ⌃⌘F |
| Minirreproductor | ⌥⌘M |
| Cerrar panel | Esc |

- **Icono en la barra de menús:** portada, transporte, posición, favorita, «Continuar aquí» y abrir Openfy. Activado por defecto.
- **Minirreproductor:** panel flotante de 320 × 96 pt, o 320 × 320 con portada. Puede quedar siempre visible.
- **Abrir al iniciar sesión:** `SMAppService.mainApp`, desactivado por defecto. Si el sistema lo bloquea, abre la sección correspondiente de Ajustes del Sistema.
- **Discord:** mismas reglas que `desktop/Openfy.Core/DiscordPresence.cs` (agrupar 250 ms, ocultar tras 2 s de carga, reintento a 15 s) y el mismo identificador de aplicación. Transporte por el socket local `discord-ipc-N` del directorio temporal. Activado por defecto como en Windows.
- **App Intents:** reproducir, pausar, siguiente, anterior, buscar y continuar en el otro equipo.

## Contacto, alertas y diagnóstico

- **Contacto:** mismo formulario y limpieza. `NSSharingService(named: .composeEmail)` adjunta el archivo. Si no puede, guarda en Descargas y abre `mailto:` con el resumen, como Windows. El contrato añade la plataforma `macOS`.
- **Alertas:** `alerts-contract.json` sin cambios de texto. «Reintentar» funciona en todos los errores que lo permiten, también en iOS.
- **Diagnóstico:** `CrashDiagnostics` más un registro de bloqueos del hilo principal y picos de memoria, con tope de 256 KB. Contacto lo adjunta.

## Actualizaciones y versión

- `package.json` pasa a `1.0.0` y añade `"openfyChannel": "beta"`. La versión numérica sigue siendo la única fuente. La interfaz muestra «1.0.0 beta».
- Etiqueta `v1.0.0-build.N`, publicada como pre-release.
- `update-channel-contract.json` fija la regla en Windows, Android, iOS y Mac:

| Instalada | Ofrece |
|---|---|
| Estable | Solo versiones estables posteriores |
| Beta | Betas posteriores y versiones estables posteriores |

- «Posterior» compara versión y después compilación. Por eso la 1.0.0 final sustituye a la beta si su compilación es mayor.
- **Consecuencia:** quien tenga 0.19.x debe instalar la primera beta a mano.
- La Mac descarga `Openfy-macos.dmg`, comprueba tamaño y SHA-256 con `openfy-macos-update.json` y lo abre. No se reemplaza sola.
- La Source de AltStore de las betas es un archivo aparte, `source-beta.json`.

## Permisos

| Clave | Texto |
|---|---|
| `NSLocalNetworkUsageDescription` | Openfy busca tu iPhone y tu PC en la red local para sincronizar y continuar tu música. |
| `NSBonjourServices` | `_openfy._tcp` |

No pide micrófono, cámara, Fotos ni accesibilidad. Las teclas multimedia llegan por `MPRemoteCommandCenter`.

## Accesibilidad

VoiceOver en todos los controles, recorrido completo con teclado, foco visible, movimiento y transparencia reducidos, contraste AA y textos que no se cortan con el tamaño grande de Openfy. Objetivos de clic de 28 pt o más.

## Excepciones de plataforma que se registran

1. Clic selecciona y doble clic reproduce.
2. Volumen propio de la app.
3. Sin interrupciones de audio por otras apps.
4. Sin reconocimiento de canciones, CarPlay, pantalla de bloqueo animada ni cambio de orientación.
5. Atajos con ⌘ en lugar de Ctrl.
6. El icono alternativo se aplica solo mientras la app está abierta (`NSApplication.applicationIconImage`).
7. Actualización por DMG.
