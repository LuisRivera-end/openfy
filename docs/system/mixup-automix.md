# Mixup / AutoMix y Aleatorio Inteligente

> **Categoría:** Sistema general | **Plataformas:** Servidor, Web/PWA, Windows, Android, iOS | **Tipo:** Arquitectura, contratos y verificación | **Estado:** Vigente (Fase 1 del plan de paridad completada) | **Código:** `shared/utils/mix-analysis.ts`, `shared/utils/queue.ts`, `server/utils/mix-scan.ts`, `app/lib/audio-graph.ts`, `app/stores/player.ts`, `desktop/Openfy.Core/MixAnalysis.cs`, `desktop/Openfy.Windows/Audio/DeckMixerProvider.cs`, `desktop/Openfy.Windows/Audio/AudioEngine.cs`, `android/app/src/main/java/app/openfy/android/playback/`, `ios/Openfy/Mix/`, `ios/Openfy/Playback/`

Motor de transiciones musicales estilo DJ (**Crossfade**, **AutoMix** con *equal-power*, *bass swap* y *beat-matching*, y empalme **gapless** sin huecos) y ciclo de reproducción aleatoria de **3 estados** (`Desactivado → Aleatorio → Aleatorio inteligente`).

Mixup funciona en todas las plataformas del proyecto: servidor Node/Nitro (`server/`), Web/PWA (`app/`), Windows Desktop (`desktop/`), Android (`android/`) e iOS nativo (`ios/`). Todas comparten el **contrato v2 del plan de transición** fijado en [tests/fixtures/mix-contract.json](../../tests/fixtures/mix-contract.json) y la fórmula de análisis v3 (`MIX_ANALYZER_VERSION = 3`). El plan completo de paridad con Apple Music AutoMix y Spotify Mix, incluida la Fase 1 ya integrada y las fases posteriores, está documentado en [2026-12-13-automix-paridad-apple-spotify.md](../superpowers/specs/2026-12-13-automix-paridad-apple-spotify.md).

---

## Arquitectura general

```mermaid
flowchart LR
    subgraph Server["Backend Node / Nitro (server/)"]
        FFmpeg["ffmpeg-static (PCM mono 22050 Hz)"] --> MixScan["mix-scan.ts v3 (BPM, BeatOffset, Camelot, Confianza, Energía)"]
        MixScan --> SQLite["SQLite v11 (tracks)"]
        SQLite --> API["/api/library + Desktop Bridge"]
    end

    subgraph Contract["Contrato v2 (mix-contract.json, tol. 1e-9)"]
        Plan["computeTransitionPlan (TS / C# / Kotlin / Swift)"]
        Queue["orderPending / SmartMix (TS / C# / Kotlin / Swift)"]
    end

    subgraph Clients["Motores de reproducción (reglas M1–M5)"]
        Win["Windows: DeckMixerProvider WASAPI (muestra exacta)"]
        Web["Web/PWA: Web Audio + reloj de audio"]
        And["Android: ExoPlayer (doble deck + timeline para none)"]
        IOS["iOS: AVPlayer setRate(atHostTime:) + .spectral + tap"]
    end

    API --> Contract
    Contract --> Win
    Contract --> Web
    Contract --> And
    Contract --> IOS
```

---

## 1. Contratos compartidos (`shared/` y `tests/fixtures/`)

### Tipos y compatibilidad (`shared/types/music.ts`, `shared/utils/mix-analysis.ts`)
- **`ShuffleMode`:** `'off' | 'shuffle' | 'smart'`.
- **`TransitionMode`:** `'off' | 'crossfade' | 'automix'`.
- **`TrackMixAnalysis`:** `bpm`, `beatOffsetMs`, `camelot` (ej. `'8A'`, `'11B'`), `bpmConfidence?` (`0..1`), `keyConfidence?` (`0..1`), `introEndMs?`, `introPeakMs?`, `outroFadeStartMs?`, `outroStartMs?`, `analyzedAt`. Si `bpmConfidence` o `keyConfidence` están ausentes (análisis antiguos previos a la v3), se tratan como fiables (`1`).
- **`TransitionTrackInput`:** además de duración y `mixAnalysis`, acepta `albumId?: string | null`, `disc?: number | null` y `trackNumber?: number | null`.
- **`Track` y `NowPlaying`:** incluyen `mixAnalysis?: TrackMixAnalysis`.
- **`PlaybackSnapshotV3`:** incorpora `shuffleMode?: ShuffleMode` conservando `shuffle: boolean` para compatibilidad con sesiones v1/v2/v3 previas.
- **`TransitionPlan`:** incluye siempre `rateHoldSec` (segundos de reloj manteniendo `initialPlaybackRate` fijo; igual a `durationSec` en `beatmatch` y `0` en el resto) y `rateRecoverSec` (segundos de reloj para volver linealmente de `initialPlaybackRate` a `targetPlaybackRate` tras el solapamiento; `RATE_RECOVER_SECONDS = 8` en `beatmatch` y `0` en el resto).

### Matemática de mezcla y planificación (`shared/utils/mix-analysis.ts`)
Fijada por [tests/fixtures/mix-contract.json](../../tests/fixtures/mix-contract.json) con tolerancia `1e-9` y replicada de forma idéntica en C# (`desktop/Openfy.Core/MixAnalysis.cs`), Kotlin (`android/app/src/main/java/app/openfy/android/playback/MixAnalysis.kt`) y Swift (`ios/Openfy/Mix/MixAnalysis.swift`):

- **Constantes:**
  - `DEFAULT_TRANSITION_MODE = 'off'`, `DEFAULT_CROSSFADE_SECONDS = 6`, `MIN_CROSSFADE_SECONDS = 2`, `MAX_CROSSFADE_SECONDS = 12`.
  - `DEFAULT_SMART_DURATION = true`, `MIN_SMART_DURATION_SECONDS = 1`, `MAX_SMART_OUTRO_WINDOW_SECONDS = 25`.
  - `BEATMATCH_MAX_DIFF = 0.08` (±8 %), `PRELOAD_LEAD_SECONDS = 15`.
  - `MIN_BPM_CONFIDENCE = 0.35`, `MIN_KEY_CONFIDENCE = 0.35`.
  - `RATE_RECOVER_SECONDS = 8`, `GAPLESS_PRELOAD_SECONDS = 10`.
- **Confianza del análisis:**
  - `isBpmReliable(a)` exige `bpm` finito `> 0` y `bpmConfidence` ausente o `>= 0.35`.
  - `isKeyReliable(a)` exige `camelot` válido y `keyConfidence` ausente o `>= 0.35`.
  - En `trackCompatibilityScore(a, b)`, cada dimensión solo puntúa si ambas pistas son fiables en esa dimensión; en caso contrario se usa el valor neutro `0.5` (`0.5` total si ninguna dimensión es fiable).
  - El modo `beatmatch` solo se permite cuando ambas pistas tienen BPM fiable (`hasBpm`).
- **Rueda Camelot (`parseCamelot`, `camelotDistance`, `camelotCompatibilityScore`):** distancia circular de 12 horas (`0` = misma clave → `1.0`; `1` = relativo `A↔B` o paso `±1` → `0.9`; `2` → `0.65`; `3` → `0.4`; `0.5` neutro sin análisis fiable).
- **BPM (`bpmMatch`, `bpmCompatibilityScore`):** evalúa `1x`, `2x` y `0.5x`, calcula `ratio = fromBpm / matchedToBpm` y `diffFraction` (`1.0` hasta `2%`, `0.72` en `8%`, `0.35` en `16%`).
- **Puntaje combinado (`trackCompatibilityScore`):** `0.55 * bpmScore + 0.45 * camelotScore` (`0.5` si ambas pistas carecen de análisis fiable).
- **Curva *equal-power* (`equalPowerGains`):** $\cos(t \cdot \pi / 2)$ saliente y $\sin(t \cdot \pi / 2)$ entrante.
- **Duración inteligente (`smartDuration`) y marcas de energía:** cuando `smartDuration` está activo (`true` por defecto), el plan aprovecha las ventanas de energía de salida (`outroFadeStartMs`, `outroStartMs`, hasta `MAX_SMART_OUTRO_WINDOW_SECONDS = 25 s`) y entrada (`introEndMs`, `introPeakMs`) y cuantiza la duración del `beatmatch` a frases en pulsos (`PHRASE_BEAT_COUNTS`: `2, 4, 8, 12, 16, 24, 32, 48, 64`).
- **Plan de transición (`computeTransitionPlan`):**
  1. **Transiciones desactivadas o pistas `<= 1 s`:** devuelve plan `none` gapless.
  2. **Regla de álbum continuo (`inOrder`):** si `options.inOrder === true` (cola en orden original, con aleatorio en `'off'`) y `isAlbumContinuation(outgoing, incoming)` es cierto —mismo `albumId` no vacío, `trackNumber` enteros `> 0`, y o bien mismo disco con `trackNumber` consecutivo (`+1`) o bien disco siguiente (`disc + 1`) con `trackNumber === 1`— devuelve plan `none` gapless para no mezclar ni cortar álbumes en directo o conceptuales.
  3. **Plan `none` (gapless):** `kind: 'none'`, `durationSec: 0`, `outgoingStartSec: max(0, outDur)`, `incomingStartSec: 0`, `bassSwap: false`, velocidades en `1`, `rateHoldSec: 0`, `rateRecoverSec: 0` y `preloadLeadSec: min(10, max(0, outDur))` (`GAPLESS_PRELOAD_SECONDS = 10`). Aplica tanto a álbumes continuos como cuando `mode === 'off'`.
  4. **`'crossfade'`:** `kind: 'crossfade'`, `bassSwap: false`, `rateHoldSec: 0`, `rateRecoverSec: 0`.
  5. **`'automix'`:**
     - `hasBpm`, `diffFraction <= 0.08` y `compatibilityScore >= 0.65` → `kind: 'beatmatch'`, `bassSwap: true`, `initialPlaybackRate` en `[0.92, 1.08]` hacia `1.0`.
     - `compatibilityScore >= 0.4` → `kind: 'crossfade'`, `bassSwap: true`.
     - En otro caso → `kind: 'fade'` (`<= 4 s`, `bassSwap: false`).
  6. **Alineación al pulso y velocidad fija en `beatmatch`:**
     - **Salida al pulso:** `outgoingStartSec` se ajusta hacia atrás al pulso anterior de la pista saliente (`snapOutgoingStartToBeat`), y se recalculan `durationSec` y `preloadLeadSec`.
     - **Entrada al pulso:** `incomingStartSec` se alinea siempre al pulso más cercano de la entrante (`snapIncomingStartToBeat`, también cuando parte de `0`), dentro de `[0, inDur * 0.25]`.
     - **Retención y recuperación de velocidad:** `rateHoldSec = durationSec` y `rateRecoverSec = 8` (`RATE_RECOVER_SECONDS`), de modo que la velocidad permanece fija durante todo el solapamiento y solo vuelve a `1.0` una vez finalizada la saliente.

### Aleatorio inteligente y preferencias (`shared/utils/queue.ts`, `equalizer.ts`, `audio-effects-state.ts`)
- **`orderPending`:** en modo `'off'` restaura `originalOrder`; en `'shuffle'` usa Fisher-Yates; en `'smart'` pre-mezcla para desempate neutro y encadena seleccionando aleatoriamente con peso `score² + 0.05` entre los **top-6** compatibles, abriendo el pool cada **5 pasos** (`step % 5 === 0`) para evitar bucles en un mismo clúster tonal/rítmico. Como usa `trackCompatibilityScore`, hereda automáticamente los umbrales de confianza.
- **`mixNextRound`:** en modo `'smart'` encadena desde la última pista actual evitando repetirla en la posición `0` cuando hay `> 1` pistas.
- **`AudioEffectsSettings`:** incluye `transitionMode`, `crossfadeSeconds` (`2–12 s`, paso `0.5 s`) y `smartDuration` (`boolean`, por defecto `true`), con reductores puros `setTransitionModeState`, `setCrossfadeSecondsState` y `setSmartDurationState`.

---

## 2. Backend, persistencia y analizador PCM (`MIX_ANALYZER_VERSION = 3`)

### Esquema y persistencia
- **Servidor SQLite v11 (`server/database/schema.ts`, `server/database/index.ts`):** la tabla `tracks` guarda `bpm`, `beat_offset_ms`, `camelot`, `bpm_confidence`, `key_confidence`, `intro_end_ms`, `intro_peak_ms`, `outro_fade_start_ms`, `outro_start_ms`, `mix_analyzed_at` y `mix_scanned` (`0 = pendiente`, `1 = medido`, `2 = no medible/silencio`). La migración **v10 → v11** añade `bpm_confidence` y `key_confidence` y marca los registros previos a la versión 3 para reescaneo en segundo plano. `maxSchema` / `maxLibrarySchema = 11` se mantiene sincronizado en `server/utils/update-maintenance.ts`, `server/utils/desktop-bridge.ts`, `scripts/package-desktop.ps1` y `desktop/Openfy.Setup/Transaction.cs`.
- **Android Room 7 (`android/app/src/main/java/app/openfy/android/data/LibraryDatabase.kt`):** incorpora `bpmConfidence`, `keyConfidence`, `trackNumber` y `disc` (poblados desde el servidor y desde metadatos locales) y relanza el análisis local en segundo plano para pistas anteriores a `MIX_ANALYZER_VERSION = 3`.
- **iOS `MixStore` (`ios/Openfy/Playback/MixStore.swift`):** invalida automáticamente las entradas cacheadas con versión de analizador inferior a `3`, forzando el reanálisis con `MixScan.swift` (archivos locales/descargas) o `StreamMixAnalyzer.swift` (streaming de YouTube en memoria).

### Analizador PCM (`server/utils/mix-scan.ts`, gemelos en `MixScan.kt` y `MixScan.swift`)
- Decodifica audio con `ffmpeg-static` (`OPENFY_FFMPEG`) en el servidor (y decodificadores nativos en Android e iOS) a PCM mono `f32le` `22050 Hz` (límite `256 MiB` en servidor, soporte de `AbortSignal` / `interruptMixScan`).
- **`analyzePcmForMix` (`MIX_ANALYZER_VERSION = 3`):**
  - **Marcas de energía (envolvente RMS de `50 ms`):** estima `introEndMs` (`<= 25%`), `introPeakMs`, `outroFadeStartMs` y `outroStartMs` (`>= 65%` y `< durationMs - 1000`).
  - **Tempo y `bpmConfidence`:** flujo log-espectral en 6 bandas por FFT sobre hasta `120 s` centrales, autocorrelación (`65–185 BPM`) con prior gaussiano y peine circular para `beatOffsetMs`. La confianza combina periodicidad normalizada `(peakAcf - meanAcf) / (acf0 + ε)` con `energyFactor = clamp(acf0 / 0.25, 0, 1)`, redondeada a 3 decimales. Si falla o no hay señal suficiente, devuelve la reserva `bpm = 120`, `beatOffsetMs = 0` con **`bpmConfidence = 0`**.
  - **Tonalidad y `keyConfidence`:** cromagrama de 12 notas por Goertzel (Hanning, MIDI `36..83`, `A4 = 440 Hz`) correlacionado contra perfiles Krumhansl-Schmuckler (`1A–12A`, `1B–12B`). La confianza combina contraste tonal del cromagrama (`chromaCv`), correlación principal (`bestCorr`) y margen frente a la segunda mejor tonalidad (`bestCorr - secondCorr`). Si el cromagrama es nulo, devuelve la reserva `camelot = '8B'` con **`keyConfidence = 0`**.
- En el servidor se ejecuta en `workers.ts` tras `loudness-scan.ts` (pausado/interrumpido durante reproducción activa o trabajo prioritario), con backoff `MIX_RETRY_MS = 10 min` y notificación por lotes (`FLUSH_EVERY = 25`) vía `notifyDesktop('libraryChanged', { trackIds })`. `library.ts` expone `mixAnalysis` en `readLibrary` y `readTracks`.

### Canciones en streaming

La siguiente canción de YouTube se analiza mientras suena la actual, solo si las transiciones necesitan marcas: AutoMix, o Fundido con duración inteligente. Se leen los primeros y los últimos ~45 s con `analyzeHeadAndTailForMix` (gemelos en `mix-scan.ts`, `MixScan.kt` y `MixScan.swift`), de una en una, en memoria y con 8 MiB como máximo. Si existe la descarga, se usa esa copia. Un fallo no se reintenta durante la sesión, y sin análisis la transición sigue su plan de reserva.

- **Web y Windows:** el servidor hace el trabajo en `GET /api/music/youtube/<id>/mix-analysis` (`server/utils/stream-mix.ts`). Localiza los fragmentos con el índice `sidx`, los decodifica con FFmpeg por la entrada estándar y guarda hasta 200 resultados en memoria, sin SQLite. Las peticiones simultáneas de una canción comparten el trabajo, que se cancela cuando ningún cliente lo espera. El resultado se usa en las transiciones y en la escena «Cruce», no en el orden del aleatorio inteligente.
- **Android:** `StreamMixSource.kt` da a `MediaExtractor` rangos del audio en memoria y `PlaybackService` guarda el resultado durante la sesión. `StreamMixTest` lo comprueba en un dispositivo con un M4A fragmentado (`-e mixFile <ruta>`) o con YouTube (`-e mixVideoId <id>`). El 24 de diciembre de 2026 pasó con un archivo sintético de 240 s en el emulador API 29, leyendo 2,1 de 3,9 MB; la prueba con YouTube quedó pendiente porque pidió verificación humana.
- **Datos móviles** (`shouldAnalyzeStream`, grupo `streamAnalysis` de `mix-contract.json`): el análisis se omite con red medida salvo que se active «Analizar también con datos móviles» (Android) o «Analizar también con conexión de uso medido» (Windows), desactivados por defecto. El Ahorro de datos de Android lo bloquea siempre. La PWA no tiene ajuste porque descarga el PC.

### Scripts CLI (`package.json`)
- `npm run mix:analyze` (`scripts/analyze-mix-library.mjs`): analiza archivos, directorios o `originals/` e imprime la tabla de análisis (`--json`, `--limit=N`).
- `npm run test:mix` (`scripts/verify-mix-transitions.mjs`): genera pistas WAV sintéticas, verifica análisis, plan `beatmatch` con `bassSwap` y conservación *equal-power*.

---

## 3. Reglas de motor (M1–M5) y motores por plataforma

Todos los motores implementan el mismo conjunto de reglas de ejecución sobre `TransitionPlan`:

- **M1 (Velocidad fija en solapamiento):** la entrante arranca a `initialPlaybackRate`, lo mantiene durante `rateHoldSec` (reloj) y luego rampa linealmente hacia `targetPlaybackRate` en `rateRecoverSec` (`8 s`), aunque la pista saliente ya haya terminado. Pausa, salto o búsqueda cancelan la rampa y restauran `1,0`. **Excepción de iOS:** no hay rampa; el regreso a `1,0` se hace en un solo paso cambiando de deck (ver la sección de iOS).
- **M2 (Disparo y compensación de retraso):** al arrancar la transición se mide el retraso real `L = max(0, p - outgoingStartSec)`. La entrante se coloca en `incomingStartSec + L * initialPlaybackRate` y la rampa de volumen se acorta a `durationSec - L` (si queda `< 0,25 s`, se hace corte directo a velocidad `1,0`).
- **M3 (Gapless en plan `none`):** se precarga la siguiente pista en `preloadLeadSec` (hasta `10 s`) y se empalma sin hueco al final de la saliente, también cuando las transiciones están desactivadas (`off`).
- **M4 (Web con página oculta):** si `document.hidden` al disparar un `beatmatch`, se ejecuta como `crossfade` (velocidad `1,0`, manteniendo curvas y *bass swap*). La rampa de velocidad usa un temporizador sobre `AudioContext.currentTime` (o `performance.now()` sin Web Audio), nunca `requestAnimationFrame`.
- **M5 (Álbum e `inOrder`):** cada cliente pasa `albumId`, `disc`, `trackNumber` (cuando están disponibles; YouTube puede no tenerlos) e `inOrder` (`true` cuando el aleatorio está en `'off'`).

### Windows Desktop (`desktop/Openfy.Core` y `desktop/Openfy.Windows`)
- **Gemelo .NET (`desktop/Openfy.Core/`):** `Contracts.cs`, `MixAnalysis.cs` (contrato v2), `Equalizer.cs` (`TransitionMode`, `CrossfadeSeconds`, `SmartDuration`) y `CollectionQueue.cs` (`SmartMix` y `SmartNextRound`).
- **Motor de doble deck WASAPI (`DeckMixerProvider.cs`, `EffectsProvider.cs`, `AudioEngine.cs`):**
  - Bus estéreo `32-bit IEEE float` a frecuencia fija alimentando un `WasapiPlayer` persistente, con hilo de render (`Read`) **sin locks bloqueantes ni asignaciones en heap**.
  - Por deck: adaptación multicanal, remuestreo Hermite de 4 puntos con *varispeed* (`playbackRate`), normalización LUFS individual con rampa de `50 ms`, curva *equal-power* y filtro *low-shelf* biquad Butterworth a `220 Hz` (`0 → -18 dB` saliente, `-18 → 0 dB` entrante). `EffectsProvider` mantiene activo el limitador *lookahead* (`5 ms`, `-1 dBFS`) mediante `SetForceLimiter`.
  - **Fase 1:** disparo de la transición en la **muestra exacta** dentro del mezclador (`L = 0`), retención de velocidad durante `rateHoldSec` con recuperación posterior en `rateRecoverSec`, empalme gapless (`none`) en el mismo callback del mezclador (también con transiciones desactivadas), corte directo arrancando a `1,0` y cancelación tardía sin regresar al deck saliente.
- **UI y Big Picture:** ciclo de 3 estados en el botón de aleatorio, tarjeta de **Transiciones** en Ecualizador y resumen en Ajustes. En Big Picture, `MainViewModel.MixesTransitions` y `MixStarting` sustituyen la tarjeta «A continuación» por la mezcla de portadas (ver [big-picture.md](../general/big-picture.md)).

### Web / PWA (`app/lib/audio-graph.ts`, `app/stores/player.ts`)
- Doble deck `<audio>` conectado a Web Audio (`MediaElementAudioSourceNode`) con curvas *equal-power*, filtro *bass swap* a `220 Hz`, normalización de sonoridad y `preservesPitch = true`.
- **Fase 1:** rampa de velocidad gobernada por temporizador sobre el reloj de audio (`AudioContext.currentTime`, o `performance.now()` sin Web Audio) sin depender de `requestAnimationFrame`; degradación `beatmatch → crossfade` cuando `document.hidden` está activo; compensación de retraso `L` y recolocación tras `play()`; plan `none` gapless «lo mejor posible» precargando el deck en espera y con vuelta al avance normal si el empalme falla; el modo vídeo bloquea el empalme hacia pistas de YouTube.

### Android (`android/app/src/main/java/app/openfy/android/playback/`)
- Gemelos `MixAnalysis.kt` (contrato v2) y `MixScan.kt` (`MIX_ANALYZER_VERSION = 3`) respaldados por Room 7 (`LibraryDatabase.kt`, `LibraryRepository.kt`).
- **Fase 1 en `PlaybackService.kt`:** doble deck para cruces (`fade`, `crossfade`, `beatmatch`) con `PlaybackParameters(rate, 1.0f)` manteniendo la velocidad fija durante el solapamiento y recuperándola después, compensación del retraso de disparo `L`, y delegación del plan `none` a la **línea temporal nativa de ExoPlayer** (sin usar doble deck, tanto en modo `off` como en álbumes continuos con `automix`/`crossfade`).

### iOS nativo (`ios/Openfy/Mix/`, `ios/Openfy/Playback/`)
- Gemelos `MixAnalysis.swift` (contrato v2), `MixScan.swift` (`MIX_ANALYZER_VERSION = 3`) y `StreamMixAnalyzer.swift` (análisis en memoria de MP4/AAC fragmentado de YouTube sin escribir a disco), con caché en `MixStore.swift` que invalida versiones `< 3`.
- **Fase 1 en `MixEngine.swift`, `PlaybackController.swift` y `AudioEffectsTap.swift`:**
  - Arranque de la pista entrante sincronizado por reloj del host con `setRate(_:time:atHostTime:)`, tanto en cruces como en empalmes gapless (`none`).
  - Velocidad fija durante el solapamiento (`rateHoldSec`).
  - **Regreso al tempo propio (`TempoHandoff.swift`):** nunca se cambia `AVPlayer.rate` en el deck que suena, porque cada cambio detiene un instante el reloj del reproductor (entre 47 y 78 ms con `.spectral` en el simulador, 0 ms a velocidad fija; sin medir en un iPhone). La rampa de 50 ms coincidía con unos 8 s de silencio y su sustituta de un paso por segundo, con cortes intermitentes durante otros 8 s. Al terminar el solapamiento, el deck libre abre la misma canción a `1,0`, en silencio y alineada con el reloj del host. Tras comprobar durante 0,4 s que avanza y que la diferencia es de 60 ms como máximo, un fundido lineal de 100 ms pasa a ese deck. Si no se puede alinear, se reintenta hasta tres veces con 3, 6 y 12 s de margen. Después la canción conserva el tempo de la mezcla (±8 % como máximo, con el tono intacto) hasta una pausa, búsqueda o cambio de canción. La precarga de la siguiente mezcla tiene prioridad sobre este cambio. En streaming se vuelve a pedir una parte del audio de la canción. El resultado queda en el registro de diagnóstico con la etiqueta `Mixup`.
  - Algoritmo de cambio de tempo `.spectral` (en lugar de `.timeDomain`).
  - *Bass swap* aplicado directamente dentro del `MTAudioProcessingTap` (`AudioEffectsTap.swift`).
  - Indicador «AutoMix» / «Fundido» en el reproductor expandido (`PlayerView.swift`).
- Consulta [ios-native.md](../platforms/ios/ios-native.md) para la arquitectura completa de iOS y las validaciones pendientes en iPhone físico.

### Escena «Cruce» multiplataforma y señales por plataforma

La escena «Cruce» funciona en **Windows**, **Web/PWA**, **Android** e **iOS** sobre el contrato compartido `MixScene` (`desktop/Openfy.Core/MixScene.cs`, `shared/utils/mix-scene.ts`, `android/app/src/main/java/app/openfy/android/ui/MixScene.kt` e `ios/Openfy/Mix/MixScene.swift`), fijado por `tests/fixtures/mix-scene-contract.json` (claves `arrangementConstants`, `parseArrangement`, `arrange`, `frameFor` e `incomingInFront`; generado por xUnit `MixSceneContractTests` con `OPENFY_WRITE_MIX_SCENE_FIXTURE=1`, nunca a mano) y `tests/fixtures/mix-describe-contract.json` (`mixDescribe` / `MixScene.describe` / `DescribeMix`, con claves `player.mix.*` en `shared/locales`). En las cuatro plataformas el avance usa `StepClock` y oculta la tarjeta «A continuación» mientras `mixesTransitions` está activo.

Cada dispositivo elige una de las tres disposiciones en **Ajustes › Personalización › «Diseño de la mezcla»** (`MixScene.Arrangement`, persistida como `pair`, `diagonal` o `stacked`; cualquier valor desconocido revierte a **Par** vía `ParseArrangement`), tanto en vertical (teléfono) como en horizontal (Big Picture). `MixScene.Arrange` devuelve `Layout` con las cajas de portadas, el puente del crossfader y las cajas/alineación de títulos (`LeftCaption`, `RightCaption`, `LeftCaptionAlign`, `RightCaptionAlign` y `ShowRoles`); `FrameFor` calcula cada fotograma sobre esa geometría:

- **Par (`pair`, por defecto):** dos portadas iguales lado a lado con margen lateral mínimo `StageMargin = 0,06`. En horizontal el crossfader ocupa el hueco central (`BridgeShare = 0,5`, mínimo `BridgeMin = 168 px`), cada lado mide hasta `MaxHeightShare = 0,66` del escenario y reserva `CaptionSpace = 76 px` (`CaptionGap = 18 px`) debajo. En vertical (`PortraitPair`) las portadas se separan `PortraitPairGap = 18 px` (`PortraitMaxHeightShare = 0,44`, `PortraitCaptionSpace = 50 px`) y el crossfader va debajo a todo el ancho (`PortraitBridgeHeight = 128 px`, `PortraitBridgeGap = 28 px`, `PortraitFootRoom = 24 px`).
- **Diagonal (`diagonal`):** saliente arriba a la izquierda y entrante abajo a la derecha; cada portada ocupa `DiagonalSideShare = 0,57` del ancho del grupo y se solapan verticalmente un `10 %` del lado (`DiagonalOverlapShare = 0,10`). Los títulos aparecen en las esquinas libres junto a cada portada (`DiagonalPocketGap = 14 px`, alineados `Start` y `End`) con las etiquetas «Sale»/«Entra» (`ShowRoles = true`). El crossfader (`DiagonalBridgeHeight = 124 px`) va debajo a todo el ancho del grupo en vertical (`DiagonalBridgeGap = 22 px`, `DiagonalFootRoom = 24 px`) y a la derecha del par en horizontal (`LandscapeDiagonalBridgeGap = 40 px`, ancho igual a un lado con mínimo `LandscapeDiagonalBridgeMinWidth = 280 px`).
  - **Relevo de profundidad (`IncomingInFront`):** solo Diagonal solapa las portadas; la saliente permanece al frente hasta el punto medio de la mezcla (ganancias iguales, `incomingGain >= outgoingGain`), momento en que la entrante pasa por delante.
- **Apilado (`stacked`):** columna centrada con la portada saliente arriba, el crossfader en medio y la entrante abajo (`StackedVerticalPad = 12 px`). En vertical cada lado mide hasta `StackedMaxWidthShare = 0,54` del ancho útil, con títulos centrados bajo cada portada (`StackedCaptionSpace = 44 px`, `StackedCaptionGap = 8 px`) y crossfader de alto `max(112 px, lado × 0,56)` y ancho `max(240 px, lado × 1,45)`. En horizontal (`LandscapeStackedWidthShare = 0,28`) los títulos pasan a la derecha de cada portada (`Start`, hasta `1,2 × lado`) y el crossfader se rebaja a mínimo `LandscapeStackedBridgeMin = 88 px` (`0,45 × lado`, ancho mínimo `360 px`) para dar más altura a las portadas.

**Preferencia por plataforma y señales de progreso:**

- **Windows:** `DesktopSettings.MixLayout` en `settings.json`; `AudioEngine.TryGetTransitionProgress` lee el progreso del hilo de render WASAPI (`DeckMixerProvider`), con `MainViewModel.MixesTransitions` y `MixStarting`. Para capturas y QA admite `--visual-mix-layout pair|diagonal|stacked` junto a `--big-picture-automix` en `--visual-players`.
- **Web/PWA:** `localStorage['openfy-mix-layout']` en el store `appearance`; `app/lib/audio-graph.ts` expone `mixElapsedSec()` sobre el tiempo de `AudioContext`, y el store `app/stores/player.ts` publica `mixScene`, `mixSceneElapsedSec()` y `mixesTransitions` para `app/components/MixCrossScene.vue` (en Big Picture horizontal y en el reproductor ampliado vertical de la PWA).
- **Android:** DataStore `mix_layout`; `playback/MixSceneStore` expone un `StateFlow` (`scene` y `mixesTransitions`) actualizado por `PlaybackService` con la misma base `SystemClock.elapsedRealtime()` que el job de finalización de la transición, consumido por `ui/MixCrossScene.kt` en `MobileBigPicture` (horizontal) y `FullPlayer` (vertical, o horizontal en tabletas y pantallas anchas).
- **iOS:** `UserDefaults` `openfy.mix.layout.v1` (`ios/Openfy/Playback/MixSettings.swift`); `ios/Openfy/UI/MixCrossSceneView.swift` consume el reloj del host (`CMClockGetHostTimeClock`) dentro de `PlayerView` en vertical y en horizontal (la app mantiene orientación vertical salvo en el reproductor ampliado mediante `OrientationLock.swift`). El arnés de capturas acepta `-openfyMixScene <modo>:<progreso>`. Queda pendiente de validación en iPhone físico.

Con efectos y animaciones activos, las mezclas de al menos 1,5 s muestran las dos portadas. Si hay Motion Art, la copia fija saliente aparece sobre el vídeo durante 140 ms en la misma posición. Después se detiene el vídeo y se descarta su último fotograma. El mini-progreso conserva los tiempos de la canción saliente hasta que vuelve la información de la entrante.

`MixScene.StepClock` parte de cero aunque el primer informe del mezclador llegue adelantado. Cada paso toma como máximo 50 ms de tiempo real. Entre informes se extrapolan hasta 100 ms y el reloj visual puede adelantarse otros 50 ms a esa estimación para absorber retrasos breves. El reloj recupera retrasos hasta 1,6× en la entrada, 3× en el reposo y 1,35× en la salida. El tirador llega al extremo cuando empiezan a desaparecer los títulos de la pareja. La cuenta atrás usa el tiempo del mezclador y las ganancias conservan su curva original.

Las opacidades de entrada y salida de las portadas y la intensidad de los haces usan *smoothstep*. Los haces se apagan al aterrizar y solo reinician el giro con el contenedor totalmente transparente, antes de que empiece la siguiente entrada. Si se interrumpe la mezcla, el velo y los haces se atenúan durante los mismos 240 ms que tarda en volver la portada. Sin animaciones o efectos, el cambio es inmediato. En reposo, los títulos mantienen una opacidad mínima de 0,65 y el artista usa blanco con alfa B8.

Las letras se preparan ocultas durante el reposo. El título y el mini-progreso vuelven al 98 % del recorrido suavizado y las letras al 99,7 %. Antes de mostrarlas, la vista sincroniza la línea actual sin animar el desplazamiento. Si la letra cambia durante el viaje, se reconstruye al terminar. La copia entrante permanece sobre la base hasta completar un fotograma con la imagen decodificada o el marcador de canción sin portada. La copia sigue el hueco si cambia el tamaño o el modo compacto. La espera se limita a 1,5 s. Si la base sigue sin estar lista, se conserva el marcador y la copia se desvanece en 180 ms con las animaciones activas. Al cancelar o iniciar otra mezcla se invalida la entrega pendiente.

---

## 4. Pruebas automatizadas

- **Web, servidor y contratos (`shared/`):** `npm run typecheck`, `npm test` (`mix-analysis`, `mix-scan`, `audio-graph`, `queue-v3`, `audio-effects-state`), `npm run test:mix` y Playwright `tests/e2e/mixup-playback.spec.ts`.
- **Windows (.NET):** `dotnet test desktop/Openfy.Tests -c Release` (paridad `1e-9` contra `mix-contract.json`) y `dotnet test desktop/Openfy.Audio.Tests -c Release` (`MixTransitionTests.cs`: 0 bytes en heap en `Read`, *equal-power*, *bass swap*, disparo exacto, gapless, corte directo y cancelación tardía).
- **Android (Gradle):** pruebas unitarias `MixContractTests`, `MixScanTests` y `DatabaseMigrationTest` (migración a Room 7).
- **iOS (CI `macos-26`, `.github/workflows/ios.yml`):** `MixContractTests`, `MixSceneContractTests`, `MixScanTests`, `MixStoreTests`, `MixPlaybackTests` y `AudioEffectsTests` (el workflow también se dispara cuando cambia `tests/fixtures/mix-contract.json`).
