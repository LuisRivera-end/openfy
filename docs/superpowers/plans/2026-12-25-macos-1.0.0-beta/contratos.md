# Contratos entre bloques

> **Plan:** [`../2026-12-25-macos-1.0.0-beta.md`](../2026-12-25-macos-1.0.0-beta.md) | **Diseños:** [Mac](../../specs/2026-12-25-macos-nativo-design.md) · [Openfy Link](../../specs/2026-12-25-openfy-link-design.md)

El Orquestador crea estos tipos al cerrar el bloque B, con cuerpos mínimos que compilan. Desde ese momento **nadie cambia una firma** por su cuenta: quien necesite otra cosa lo escribe en su mensaje final y el Orquestador la cambia para todos.

## Propiedad de archivos

| Bloque | Escribe | No toca |
|---|---|---|
| Orquestador | `macos/project.yml`, `ios/project.yml`, `Localizable.strings` (es y en), `shared/locales/*.json`, `ios/Openfy/App/OpenfyApp.swift`, `macos/Openfy/App/OpenfyMacApp.swift`, `macos/Openfy/App/MacServices.swift`, `docs/` compartidos, commits | — |
| B1 | `ios/Openfy/Platform/`, `macos/Openfy/App/AudioOutputCoordinator.swift`, `Playback/`, adaptación de archivos «Adaptado» | `Sync/`, `Link/` |
| B2 | `ios/Openfy/Library/LibraryDatabase.swift`, `LibraryRepository.swift` y `LibraryModels.swift` (solo diario), `ListeningClock.swift`, `Sync/SQLiteSyncStore.swift`, `Sync/SyncWire.swift`, `ios/Openfy/Link/Core/`, `shared/utils/sync-clock.ts`, `shared/types/sync.ts`, `server/utils/device-sync.ts`, `server/database/`, límites de esquema | Interfaz |
| B3 | `.github/workflows/macos.yml`, `macos/OpenfyMacUITests/`, `macos/Openfy/Diagnostics/`, `App/CrashDiagnostics.swift`, `App/ScreenshotFixtures.swift`, `macos/scripts/` | Código de producto |
| B4 | `output/macos-1.0/mockups/` | Repositorio |
| B5 | `scenes-player/`, `scripts/build-scenes-player.mjs`, `tests/fixtures/scenes-studio-contract.json` | Swift |
| C1 | `macos/Openfy/Shell/`, `Pages/`, `Settings/` excepto `UpdatesPage.swift`, los compartidos con responsable C1, y la lista de plataformas de Contacto en TypeScript, C# y Kotlin con su contrato | `Player/`, `ios/` sustituidos |
| C2 | `macos/Openfy/Player/`, `BigPicture/`, y los compartidos con responsable C2 | `Shell/` |
| C3 | `macos/Openfy/Desktop/`, `Settings/UpdatesPage.swift`, `UI/AudioFileImporter.swift`, `App/DiagnosticsLog.swift`, `shared/utils/shortcuts.ts`, `desktop/Openfy.Core/Shortcuts.cs` y su contrato | `Shell/` |
| C4 | `macos/Openfy/Link/` | `ios/Openfy/Link/Core/` |
| C5 | `ios/Openfy/Link/Phone/`, `ios/Openfy/UI/Link/`, `UI/Shell/Notices.swift`, `ios/Openfy/Sync/SyncCoordinator.swift`, `SyncClient.swift`, `LanDiscovery.swift`, `SyncEvents.swift`, `PinnedSession.swift`, y las páginas de iOS «Sustituido» | `macos/` |

La fila de cada archivo de `ios/Openfy` está en [matriz.md](matriz.md). Las pruebas pertenecen a quien escribe el código que prueban. `macos/project.yml` excluye `Link/Phone/` y `UI/Link/`.

**Textos nuevos:** cada agente entrega sus claves en `strings-<bloque>.json` con `es` y `en`. El Orquestador las incorpora. Así no hay conflictos en `Localizable.strings`.

## Plataforma (B1)

```swift
#if os(macOS)
typealias PlatformImage = NSImage
typealias PlatformColor = NSColor
typealias PlatformFont = NSFont
typealias PlatformView = NSView
#else
typealias PlatformImage = UIImage
typealias PlatformColor = UIColor
typealias PlatformFont = UIFont
typealias PlatformView = UIView
#endif

@MainActor protocol AudioRoute: AnyObject {
    var onEvent: ((AudioRouteEvent) -> Void)? { get set }
    func activate()
    func deactivate()
}
enum AudioRouteEvent: Equatable { case interruptionBegan, interruptionEnded(shouldResume: Bool), outputLost }

enum PlatformActions {
    @MainActor static func open(_ url: URL)
    @MainActor static func copy(_ text: String)
    @MainActor static func share(_ items: [Any], from view: PlatformView?)
    static var deviceName: String { get }
    @MainActor static var isActive: Bool { get }
}
```

`AudioSessionCoordinator.Event` pasa a ser `AudioRouteEvent`. `beginRecognition` y `endRecognition` quedan solo en iOS.

## Reproducción (B1)

Se añade a `PlaybackController` sin cambiar lo que existe:

```swift
var volume: Float { get }            // 0...1; iOS siempre 1
var isMuted: Bool { get }
func setVolume(_ value: Float)       // solo macOS
func setMuted(_ muted: Bool)

/// Copia coherente de la sesión y su reloj.
func handoffSnapshot() -> PlaybackHandoff
/// Prepara sin sonar. Lanza si la canción no se puede resolver.
func prepareHandoff(_ handoff: PlaybackHandoff) async throws
func commitHandoff(position: Double, playing: Bool) async throws
func cancelHandoff()
/// Pausa, cierra la sesión de escucha y conserva la cola.
func releaseForHandoff()

/// Incrementa en cada cambio de la cola.
var queueRevision: Int { get }
```

```swift
struct PlaybackHandoff: Codable, Equatable {
    var id: UUID
    var session: PlaybackSession
    var playing: Bool
    var sampledAtMs: Int64
    var videoMode: Bool
    var sleepEndsAtMs: Int64?
    var sleepAtTrackEnd: Bool
    var carriedMs: Int64
    var carriedQualified: Bool
}
```

La ganancia de volumen se aplica **después** del ecualizador y la normalización, en las dos pistas de una mezcla y en el reproductor de vídeo.

## Escucha (B2)

```swift
mutating func reset(carriedMs: Int64 = 0, carriedQualified: Bool = false)
```

`qualified` se cumple con `listenedMs + carriedMs`. `listenedMs` y `days` nunca incluyen `carriedMs`.

## Diario y vínculos (B2)

```swift
struct SyncStamp: Codable, Equatable, Sendable { var clock: [String: Int64]; var editedAt: Int64; var by: String }
enum SyncOrder { case newer, older, equal, concurrent }
extension SyncStamp { func compare(_ other: SyncStamp) -> SyncOrder; func merged(_ other: SyncStamp) -> SyncStamp }

enum SyncPeerKind: String, Codable, Sendable { case mac, pc }

/// SyncLink añade `kind`. Todas las operaciones de SyncStore reciben el vínculo.
protocol SyncStore: Sendable {
    func links() async -> [SyncLink]
    func link(_ serviceId: String) async -> SyncLink?
    func saveLink(_ link: SyncLink) async
    func removeLink(_ serviceId: String) async
    func pendingOperations(for serviceId: String, limit: Int) async -> [SyncOperation]
    func acknowledge(_ acks: [SyncAcknowledgement], sent: [SyncOperation], for serviceId: String) async
    func apply(_ changes: [SyncChange], from serviceId: String) async
    // Los métodos actuales de preferencias, telemetría y álbumes ganan `for serviceId:`.
}

/// Lado servidor. Solo lo usa C4.
protocol SyncHubStore: Sendable {
    func exchange(_ request: SyncExchangeRequest, from deviceId: String, now: Int64) async throws -> SyncExchangeResponse
    func pair(deviceId: String, name: String, tokenHash: Data, now: Int64) async throws
    func device(tokenHash: Data) async -> SyncDevice?
    func devices() async -> [SyncDevice]
    func update(_ id: String, syncLibrary: Bool?, syncTelemetry: Bool?) async throws
    func revoke(_ id: String) async
}
```

B2 entrega las dos implementaciones sobre la misma base. C4 aporta la red.

## Openfy Link (B2, `ios/Openfy/Link/Core/`)

```swift
struct LinkEnvelope: Codable, Sendable { let v: Int; let id: UUID; let type: LinkMessageType; let body: LinkBody }

struct RemoteState: Codable, Equatable, Sendable {
    var track: RemoteTrack?
    var status: RemoteStatus            // idle, loading, playing, paused, failed
    var position: Double
    var sampledAtMs: Int64
    var duration: Double
    var shuffle: ShuffleMode
    var repeatMode: RepeatMode
    var favorite: Bool
    var volume: Float?                  // nil: no se puede cambiar
    var muted: Bool
    var videoMode: Bool
    var bigPicture: Bool
    var queueRevision: Int
    var activeHandoff: UUID?
}

enum RemoteCommand: Codable, Sendable {
    case play, pause, toggle, next, previous
    case seek(Double), shuffle(ShuffleMode), repeatMode(RepeatMode), favorite(Bool)
    case jump(String), queueMove(id: String, before: String?), queueRemove(String)
    case queuePlayNext([Track]), queueAdd([Track]), playTracks([Track], startAt: Int)
    case volume(Float), mute(Bool), video(Bool)
    case bigPictureOpen, bigPictureClose, bigPictureScene(String)
}

/// Máquina de estados pura: sin red, reloj ni reproductor. Se prueba con el contrato.
struct HandoffMachine {
    enum Role { case source, target }
    enum Event { case start, received(LinkEnvelope), prepared, prepareFailed, startedPlaying, tick(nowMs: Int64), disconnected }
    enum Effect: Equatable { case send(LinkMessageType), prepare, commit, release, cancel(HandoffFailure), finish }
    mutating func handle(_ event: Event) -> [Effect]
}

protocol LinkTransport: AnyObject, Sendable {
    func send(_ envelope: LinkEnvelope) async throws
    var incoming: AsyncStream<LinkEnvelope> { get }
    func close() async
}
```

### Lo que consume la interfaz

B2 escribe `LinkModel` y `PlaybackIntent` completos en `Link/Core/`. La red queda detrás de `LinkDriver`: C4 lo implementa en Mac (`MacLinkDriver`) y C5 en iPhone (`PhoneLinkDriver`). C1, C2 y C3 solo dependen de `LinkModel` y `PlaybackIntent`:

```swift
@MainActor @Observable final class LinkModel {
    private(set) var peers: [LinkPeer]              // vinculados, con estado
    private(set) var pairing: PairingState          // idle, waiting, compare(code, name), done, failed
    private(set) var remote: RemoteState?           // del equipo elegido
    private(set) var target: LinkPeer?              // nil: este equipo
    private(set) var suggestion: LinkSuggestion?    // «Continuar aquí»
    private(set) var transfer: TransferProgress?

    func select(_ peer: LinkPeer?)
    func send(_ command: RemoteCommand) async -> CommandResult
    func continueHere(from peer: LinkPeer) async throws
    func play(on peer: LinkPeer) async throws
    func dismissSuggestion()
    func acceptPairing(); func rejectPairing(); func cancelPairing()
    func startImport(_ parts: Set<ImportPart>) async; func cancelImport()
    func unlink(_ peer: LinkPeer) async
}
```

```swift
/// Lo que cambia entre Mac e iPhone. Entrega eventos a LinkModel y ejecuta sus acciones.
@MainActor protocol LinkDriver: AnyObject {
    var onEvent: ((LinkDriverEvent) -> Void)? { get set }
    func start(); func stop()
    func send(_ command: RemoteCommand, to peer: LinkPeer) async -> CommandResult
    func handoff(from source: LinkPeer?, to target: LinkPeer?) async throws   // nil: este equipo
    func answerPairing(_ accepted: Bool); func cancelPairing()
    func startImport(_ parts: Set<ImportPart>) async; func cancelImport()
    func unlink(_ peer: LinkPeer) async
}
```

Los avisos con reintento usan una sola firma, que añade el Orquestador y termina C5: `NoticeCenter.fail(_ operation: String, _ failure: AlertFailure, retry: (() -> Void)?)`.

`LinkModel.preview` ofrece datos fijos para mockups, capturas y trabajo en paralelo.

`PlaybackIntent` decide a dónde va cada acción. Todas las vistas de reproducción de Mac y de iPhone lo usan en lugar de llamar a `PlaybackController`:

```swift
@MainActor @Observable final class PlaybackIntent {
    var state: RemoteState { get }                  // local o remoto
    var position: Double { get }                    // extrapolada
    func perform(_ command: RemoteCommand)
}
```

## Ventanas de Mac

```swift
@MainActor @Observable final class MacNavigation {
    var section: SidebarItem
    func open(_ route: MacRoute); func back(); func forward()
    var canGoBack: Bool { get }; var canGoForward: Bool { get }
    var expanded: Bool; var panel: PlayerPanel?     // cola, letras
    func focusSearch()
}

@MainActor protocol MacWindows: AnyObject {
    func showMain(); func toggleMiniPlayer()
    func openBigPicture(); func closeBigPicture()
    func openRecap(_ periodId: String); func openSettings(_ page: SettingsPage?)
}
```

| Pieza | La implementa | La usan |
|---|---|---|
| `MacNavigation` | C1 | C2, C3 |
| `MacWindows.showMain`, `openSettings` | C1 | C3 |
| `openBigPicture`, `openRecap` | C2 | C1, C3 |
| `toggleMiniPlayer` | C3 | C1, C2 |
| `ShortcutRouter.handle(_:)` | C3 | Ventanas de C1 y C2 |
| `DevicePickerButton` | C2 | C1, C3 |
| `ContinueBanner` | C1 | C3 |

## Contratos nuevos o ampliados

| Fixture | Cambio | Lo escribe | Lo cargan |
|---|---|---|---|
| `openfy-link-contract.json` | Nuevo: mensajes, número, relojes, traspaso y órdenes | B2 | iOS, Mac; relojes también Vitest y xUnit |
| `lan-sync-contract.json` | Respuestas completas de `pair` y `exchange`, TXT nuevo, `stamp` opcional | B2 | Todos |
| `listening-contract.json` | Casos con tiempo heredado | B2 | iOS, Mac. En las demás plataformas los casos se omiten por capacidad y se registra |
| `scenes-studio-contract.json` | `native.mac` | B5 | Todos los que ya lo cargan |
| `shortcuts-contract.json` | Bloque `mac` y su guía | C3 | Vitest, xUnit, Mac |
| `contact-report-contract.json` | Plataforma `macOS` | C1 | Todos |
| `update-channel-contract.json` | Nuevo | E | Windows, Android, iOS, Mac, sitio |

Una plataforma que carga un contrato ampliado debe seguir pasando sus pruebas en el mismo commit.

## Tipos ya escritos en la base

El código manda si difiere de los ejemplos anteriores.

| Archivo | Contenido |
|---|---|
| `ios/Openfy/App/AppServices.swift`, `ThemeHostView.swift` | Servicios y tema comunes a iPhone y Mac |
| `ios/Openfy/Link/Core/LocalPlayback.swift` | Única traducción entre `PlaybackController` y `RemoteState`/`RemoteCommand`. C4 y C5 envían `sample()` y ejecutan con `perform(_:)` |
| `macos/Openfy/App/MacServices.swift` | `navigation`, `link`, `local`, `intent` y `windows`. C4 sustituye `IdleLinkDriver` |
| `macos/Openfy/Shell/MacNavigation.swift`, `MacWindows.swift` | Navegación, rutas, páginas de Ajustes y ventanas |
| `ContinueBanner`, `DevicePickerButton`, `ShortcutRouter` | Vacíos, con su firma final |
| `NoticeCenter.fail`, `failure`, `dismissFailure` | Datos del aviso; C5 lo dibuja en `noticeOverlay` |
| `UpdateChannel.swift`, `update-channel.ts` y su contrato | Regla de betas. E la lleva a C#, Kotlin y a los buscadores de versiones |

**Posición:** `PlaybackIntent.state` no trae el tiempo del reproductor local, para no redibujar en cada avance. El tiempo se lee de `PlaybackIntent.position`, solo donde se dibuja.

## Visibilidad de las ventanas

- La raíz de cada ventana de Mac (principal, Ajustes, Big Picture, Recap, minirreproductor y barra de menús) aplica `.windowPhase()`. Con él, `scenePhase` vale `.active` mientras la ventana se ve, aunque otra app tenga el foco, y `.inactive` cuando está oculta, minimizada o cubierta por completo.
- Sin ese modificador, Escenas, vídeo, fondo animado, onda de progreso, cola y portada en movimiento se congelan al hacer clic en otra app. El código compartido sigue leyendo `scenePhase`; no se añaden comprobaciones propias de Mac.
- Nada que deba seguir con la ventana oculta (importar de Spotify, sincronizar, descargar) depende de `scenePhase` en Mac.
