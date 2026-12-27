# Rediseño de la app iOS para iOS 27 (Liquid Glass) — plan

Fecha: 2026-12-13. Rama: `claude/openfy-ios-fases-3-5-ad06ec` (PR LuisRivera-end/openfy#12). Orquestación según `.claude/skills/orquestacion-agentes`.

## Origen

El dueño grabó la app 0.14.0 en un iPhone con iOS 27 y dijo: «Tiene demasiados errores que necesitan ser corregidos y más porque estamos en iOS 27, no hay glass, interfaz mediocre, faltan opciones». Se le pidió mejorarla por completo con las skills UI taste e iOS design.

Entradas (en `output/colorful-qa/ios-rediseno/`, carpeta ignorada por git):

- `diagnostico.md`: síntesis de los errores y de las decisiones del dueño;
- `video-astra.md` y `video-neon.md`: análisis del video;
- `paridad.md` y `android-detalle.md`: comparación con las otras plataformas y con Android;
- `contrato-datos.md`: API actual del código iOS;
- `mockups/` (01–14) y `mockups/nota-diseno.md`: mockups aprobados en la Puerta 1.

## Decisiones del dueño

1. **Versión mínima:** sigue siendo iOS 17. Liquid Glass nativo desde iOS 26 (`if #available(iOS 26, *)`), con materiales actuales de respaldo en iOS 17–25. La CI pasa a `macos-26` (Xcode 26).
2. **Temas:** se conservan los cuatro. **Clásico y Glass** usan Liquid Glass del sistema (barra de pestañas flotante, mini reproductor como accesorio de la barra, barras y botones de cristal). **Clay y Minimal** mantienen sus barras sólidas actuales.
3. **Funciones de esta tanda:** reproductor completo (cola editable, repetición, AirPlay, menú «…», temporizador de apagado), biblioteca y Buscar (ordenar y filtrar, artista y álbum completos), ecualizador y normalización, y Más escuchadas.
4. **Extras que Android no tiene:** búsquedas recientes, deslizar en filas («A la cola», «Favorita») y sugerencias al escribir. Se aprueba añadir `searchSuggestions` a `android/provider-js`.
5. **Textos:** los de Android. Más escuchadas usa «7 días / 30 días / Este año / Todo»; Buscar usa «Todo» y «Resultado más relevante».
6. **Cola:** se puede arrastrar **siempre**, también con aleatorio, si queda más de una canción pendiente. El movimiento cambia el orden real de reproducción. También hay Subir, Bajar y Quitar. Android ya lo hace (commit `030e1cc` en `dev` local).
7. **Puerta 1:** dirección de los mockups aprobada, con estas correcciones: ecualizador de 10 bandas, textos de Android y sin las manchas que dejó la generación de imágenes.

## Error ya corregido

- Duración doble en el reproductor: commit 52a87ae (GPT 6.3 Astra). La duración del catálogo es la única que se usa, y `forwardPlaybackEndTime` fija el final con 1,5 s de margen. La CI pasa; falta comprobarlo en un iPhone.

## Contrato entre piezas

Nombres fijos que todas las piezas usan, aunque los defina otra:

- **Cristal** (pieza P1, `ios/Openfy/UI/Glass.swift`):
  - `extension OpenfyColors { var usesSystemGlass: Bool }`, verdadero en `.classic` y `.glass`;
  - `View.openfyGlass<S: Shape>(_ shape: S, interactive: Bool = false)`: con `usesSystemGlass` e iOS 26 usa `glassEffect`; si no, un material o la superficie sólida del tema.
- **Reproducción** (P2, `PlaybackController`):
  - `enum RepeatMode: String, Codable { case off, all, one }`, con `@Published private(set) var repeatMode` y `cycleRepeatMode()`;
  - `addToQueue(_ tracks: [Track])` (al final) y `playNext(_ tracks: [Track])` (tras la actual);
  - `playShuffled(_ tracks: [Track])`;
  - `struct QueueItem: Identifiable { let id: String; let track: Track }`, con `var upcoming: [QueueItem]` (en el orden real de reproducción), `moveUpcoming(fromOffsets: IndexSet, toOffset: Int)`, `removeUpcoming(id: String)` y `jump(toEntry id: String)`;
  - temporizador: `@Published private(set) var sleepTimerEnd: Date?`, `@Published private(set) var sleepAtTrackEnd: Bool`, `setSleepTimer(minutes: Int)`, `setSleepAtTrackEnd()` y `cancelSleepTimer()`.
- **Efectos de audio** (P3): `AudioEffects.shared.attach(to item: AVPlayerItem, track: Track)`. El Orquestador lo llama desde `makeItem` de `PlaybackController`.
- **Vistas nuevas:**
  - `QueueView` (P2);
  - `EqualizerView` (P3; se abre desde Ajustes y desde el menú del reproductor);
  - `MostPlayedView` (P4; se abre desde Biblioteca y desde Inicio).
- **Catálogo** (P5): `Catalog.searchSuggestions(_ query: String) async throws -> [String]`.

## Piezas (archivos disjuntos, en paralelo)

| Pieza | Agente | Archivos |
|---|---|---|
| P1: shell, cristal, Inicio, Ajustes | Gemini 4 Neon (medium) | `UI/RootView.swift`, `UI/MiniPlayerView.swift`, `UI/Glass.swift` (nuevo), `UI/ArtworkView.swift`, `Theme/ThemeSurfaces.swift`, `Home/*`, `UI/SettingsView.swift`, `UI/PersonalizationView.swift`, `UI/TransitionsSettingsView.swift`, `UI/SyncSettingsView.swift`, `UI/DownloadsView.swift` |
| P2: reproductor, cola, repetición, temporizador, AirPlay y menú de canción | GPT 6.3 Astra (medium) | `Playback/PlaybackController.swift`, `Playback/SleepTimer.swift` (nuevo), `UI/PlayerView.swift`, `UI/QueueView.swift` (nuevo), `UI/AirPlayButton.swift` (nuevo), `UI/SongActionsMenu.swift`, `UI/LyricsView.swift`, `Mix/MixAnalysis.swift` (solo para la cola), pruebas |
| P3: ecualizador y normalización | GPT 6.3 Astra (medium) | `Playback/AudioEffects*.swift`, `Playback/Equalizer*.swift`, `Playback/Loudness.swift` (nuevos), `Playback/YouTubeResourceLoader.swift` (solo para guardar `loudnessDb`), `UI/EqualizerView.swift` (nuevo), pruebas |
| P4: biblioteca, filas, listas y Más escuchadas | Gemini 4 Neon (medium) | `UI/LibraryView.swift`, `UI/LibraryFilterSheet.swift` (nuevo), `UI/MostPlayedView.swift` (nuevo), `UI/SongRowView.swift`, `UI/PlaylistDetailView.swift`, `Library/LibraryRepository.swift`, pruebas |
| P5: Buscar, artista y álbum | Gemini 4 Neon (medium) | `UI/SearchView.swift`, `Search/*` (nuevo), `UI/DetailView.swift`, `Provider/Catalog.swift`, `Provider/ProviderModels.swift`, `Provider/ProviderRuntime.swift` (solo la lista permitida), `android/provider-js/index.ts` (solo `searchSuggestions`), pruebas |

Integración del Orquestador:

- la llamada a `AudioEffects` en `makeItem`;
- las filas de Ajustes que abren el ecualizador y Más escuchadas, si P1 no las dejó;
- la versión 0.15.0 y sus Novedades;
- la documentación.

## Reglas comunes de los prompts

- Swift 5, `SWIFT_STRICT_CONCURRENCY: targeted`, sin `@Observable`, sin macros (`#Preview` incluido); `ObservableObject` y `@Published`.
- Cada API de iOS 26 va dentro de `if #available(iOS 26.0, *)` y tiene alternativa para iOS 17–25.
- La interfaz va en español con los textos literales de `android-detalle.md`, y el código y los comentarios en inglés.
- No se puede compilar en Windows: el Orquestador compila y prueba en la CI de macOS 26.
- Los agentes no hacen commits. Tras cada entrega de Gemini se buscan `Ã`, `Â` y `â€`.

## Verificación

1. Cada entrega: el Orquestador revisa el diff y busca mojibake.
2. Integración: la CI de iOS en `macos-26`, con todas las pruebas en el simulador.
3. Capturas del simulador para la Puerta 2: GPT terra con el `.xcresult`, o capturas de UI tests si no se puede.
4. Revisión en frío (Opus) y QA visual (GPT terra) en paralelo; una ronda de correcciones.
5. `.ipa` 0.15.0 para el iPhone del dueño.

## Notas de ejecución

- 2026-12-13: análisis del video por Astra y Neon; paridad y detalle de Android por Muse Ember; mockups por Neon. Neon recibió un 429 de cuota al generar imágenes: 11 pantallas son generadas y 3 son variantes recoloreadas.
- 2026-12-13: duración doble corregida por Astra (52a87ae). El Orquestador añadió el margen de 1,5 s a `forwardPlaybackEndTime`.
- 2026-12-13: la CI de iOS pasa a `macos-26` (74e2a5d).
