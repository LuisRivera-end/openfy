# Mixup / AutoMix y Aleatorio Inteligente

> **Categoría:** Sistema general / Multiplataforma | **Tipo:** Arquitectura, contratos y verificación | **Estado:** Vigente (Windows, Web/PWA y Android) | **Código:** `shared/utils/mix-analysis.ts`, `shared/utils/mix-scene.ts`, `shared/utils/queue.ts`, `server/utils/mix-scan.ts`, `desktop/Openfy.Core/MixAnalysis.cs`, `desktop/Openfy.Core/MixScene.cs`, `app/lib/audio-graph.ts`, `app/stores/player.ts`, `android/.../playback/MixSceneStore.kt`, `android/.../ui/MixScene.kt`

Motor de transiciones musicales estilo DJ (**Crossfade** y **AutoMix** con *equal-power*, *bass swap* y *beat-matching*) y ciclo de reproducción aleatoria de **3 estados** (`Desactivado → Aleatorio → Aleatorio inteligente`).

Esta implementación cubre la capa compartida (`shared/`), el análisis de audio y migración SQLite v8 en el servidor (`server/`), el gemelo .NET (`desktop/Openfy.Core/`), el motor nativo de doble deck en **Windows Desktop** (`desktop/Openfy.Windows/`) y el puerto completo del doble deck y de la escena «Cruce» hacia **Web/PWA** (`app/`) y **Android** (`android/`) sobre los mismos contratos.

---

## Arquitectura general

```mermaid
flowchart LR
    subgraph Server["Backend Node / Nitro (server/)"]
        FFmpeg["ffmpeg-static (PCM mono 22050 Hz)"] --> MixScan["mix-scan.ts (BPM, BeatOffset, Camelot, Intro/Outro)"]
        MixScan --> SQLite["SQLite v8 (tracks)"]
        SQLite --> API["/api/library + Desktop Bridge"]
    end

    subgraph Core["Openfy.Core (C#)"]
        MixMath["MixAnalysis.cs (Plan, Camelot, BPM, Equal-Power)"]
        Queue["CollectionQueue.cs (Mix / SmartMix / SmartNextRound)"]
    end

    subgraph WinAudio["Openfy.Windows Audio Pipeline (WASAPI Render Thread)"]
        DeckA["Deck A (DeckChannel: Resample + Norm LUFS + Bass Swap)"] --> Mixer["DeckMixerProvider (Equal-Power)"]
        DeckB["Deck B (DeckChannel: Resample + Varispeed + Norm LUFS + Bass Swap)"] --> Mixer
        Mixer --> Effects["EffectsProvider (Preamp + 10-Band EQ + Lookahead Limiter -1 dBFS)"]
        Effects --> Analyzer["AnalysisProvider (FFT 2048)"]
        Analyzer --> Wasapi["WasapiPlayer (Persistente)"]
    end

    API --> Core
    Core --> WinAudio
```

---

## 1. Contratos compartidos (`shared/` y `tests/fixtures/`)

### Tipos y compatibilidad (`shared/types/music.ts`)
- **`ShuffleMode`:** `'off' | 'shuffle' | 'smart'`.
- **`TransitionMode`:** `'off' | 'crossfade' | 'automix'`.
- **`TrackMixAnalysis`:** `bpm`, `beatOffsetMs`, `camelot` (ej. `'8A'`, `'11B'`), `introEndMs?`, `outroStartMs?`, `analyzedAt`.
- **`Track` y `NowPlaying`:** incluyen `mixAnalysis?: TrackMixAnalysis`.
- **`PlaybackSnapshotV3`:** incorpora `shuffleMode?: ShuffleMode` conservando `shuffle: boolean` para compatibilidad con sesiones v1/v2/v3 previas.

### Matemática de mezcla y planificación (`shared/utils/mix-analysis.ts`)
Fijada por [tests/fixtures/mix-contract.json](../../tests/fixtures/mix-contract.json) con tolerancia `1e-9`:
- **Constantes:** `DEFAULT_TRANSITION_MODE = 'off'`, `DEFAULT_CROSSFADE_SECONDS = 6`, `MIN_CROSSFADE_SECONDS = 2`, `MAX_CROSSFADE_SECONDS = 12`, `BEATMATCH_MAX_DIFF = 0.08` (±8 %), `PRELOAD_LEAD_SECONDS = 15`.
- **Rueda Camelot (`parseCamelot`, `camelotDistance`, `camelotCompatibilityScore`):** distancia circular de 12 horas (`0` = misma clave → `1.0`; `1` = relativo `A↔B` o paso `±1` → `0.9`; `2` → `0.65`; `3` → `0.4`; `0.5` neutro sin análisis).
- **BPM (`bpmMatch`, `bpmCompatibilityScore`):** evalúa `1x`, `2x` y `0.5x`, calcula `ratio = fromBpm / matchedToBpm` y `diffFraction` (`1.0` hasta `2%`, `0.72` en `8%`, `0.35` en `16%`).
- **Puntaje combinado (`trackCompatibilityScore`):** `0.55 * bpmScore + 0.45 * camelotScore` (`0.5` si ambas pistas carecen de análisis).
- **Curva *equal-power* (`equalPowerGains`):** $\cos(t \cdot \pi / 2)$ saliente y $\sin(t \cdot \pi / 2)$ entrante.
- **Plan de transición (`computeTransitionPlan`):**
  - `'off'` o pistas `<= 1 s` → `kind: 'none'`.
  - `'crossfade'` → `kind: 'crossfade'`, `bassSwap: false`, duración acotada al `35%` de cada pista.
  - `'automix'`:
    - `diffFraction <= 0.08` y `compatibilityScore >= 0.65` → `kind: 'beatmatch'`, `bassSwap: true`, `initialPlaybackRate` en `[0.92, 1.08]` hacia `1.0`.
    - `compatibilityScore >= 0.4` → `kind: 'crossfade'`, `bassSwap: true`.
    - En otro caso → `kind: 'fade'` (`<= 4 s`, `bassSwap: false`).
  - Ajusta `outgoingStartSec` con `outroStartMs` e `incomingStartSec` con `introEndMs` (alineado a fase de beat `beatOffsetMs` en modo `beatmatch`).

### Aleatorio inteligente y preferencias (`shared/utils/queue.ts`, `equalizer.ts`, `audio-effects-state.ts`)
- **`orderPending`:** en modo `'off'` restaura `originalOrder`; en `'shuffle'` usa Fisher-Yates; en `'smart'` pre-mezcla para desempate neutro y encadena seleccionando aleatoriamente con peso `score² + 0.05` entre los **top-6** compatibles, abriendo el pool cada **5 pasos** (`step % 5 === 0`) para evitar bucles en un mismo clúster tonal/rítmico.
- **`mixNextRound`:** en modo `'smart'` encadena desde la última pista actual evitando repetirla en la posición `0` cuando hay `> 1` pistas.
- **`AudioEffectsSettings`:** añade `transitionMode` y `crossfadeSeconds` (`2–12 s`, paso `0.5 s`), con reductores puros `setTransitionModeState` y `setCrossfadeSecondsState`.

---

## 2. Backend, SQLite v8 y analizador PCM (`server/`)

### Esquema SQLite v8 (`server/database/schema.ts`, `server/database/index.ts`)
- La tabla `tracks` incorpora: `bpm`, `beat_offset_ms`, `camelot`, `intro_end_ms`, `outro_start_ms`, `mix_analyzed_at` y `mix_scanned` (`0 = pendiente`, `1 = medido`, `2 = no medible/silencio`).
- La migración idempotente **v7 → v8** verifica columnas con `PRAGMA table_info(tracks)`.
- `maxSchema = 8` actualizado de forma consistente en `server/utils/update-maintenance.ts`, `server/utils/desktop-bridge.ts`, `scripts/package-desktop.ps1` y `desktop/Openfy.Setup/Transaction.cs`.

### Analizador en segundo plano (`server/utils/mix-scan.ts`, `workers.ts`, `library.ts`)
- Decodifica audio con `ffmpeg-static` (`OPENFY_FFMPEG`) a PCM mono `f32le` `22050 Hz` (límite `256 MiB`, soporte de `AbortSignal` / `interruptMixScan`).
- **`analyzePcmForMix`:**
  - Envolvente RMS de `50 ms` para estimar `introEndMs` (`<= 25%`) y `outroStartMs` (`>= 65%` y `< durationMs - 1000`).
  - Flujo log-espectral en 6 bandas por FFT (`1024 << Math.max(0, pow)`) sobre hasta `120 s` centrales, autocorrelación (`65–185 BPM`) con prior log-normal en `120 BPM` y peine circular para `beatOffsetMs`.
  - Cromagrama de 12 notas por Goertzel (Hanning, MIDI `36..83`, `A4 = 440 Hz`) correlacionado contra perfiles Krumhansl-Schmuckler mayor/menor (`1A–12A`, `1B–12B`).
- Se ejecuta en `workers.ts` tras `loudness-scan.ts` (pausado/interrumpido durante reproducción activa o trabajo prioritario), con backoff `MIX_RETRY_MS = 10 min` y notificación por lotes (`FLUSH_EVERY = 25`) vía `notifyDesktop('libraryChanged', { trackIds })`. `library.ts` expone `mixAnalysis` en `readLibrary` y `readTracks`.

### Scripts CLI (`package.json`)
- `npm run mix:analyze` (`scripts/analyze-mix-library.mjs`): analiza archivos, directorios o `originals/` e imprime tabla de `BPM / BeatOffset / Camelot / IntroEnd / OutroStart / TimeMs` (`--json`, `--limit=N`).
- `npm run test:mix` (`scripts/verify-mix-transitions.mjs`): genera dos pistas WAV sintéticas (`120 BPM / 8A` y `124 BPM / 8A`), verifica análisis, plan `beatmatch` con `bassSwap` y conservación *equal-power*.

---

## 3. Cliente Windows Desktop (`desktop/Openfy.Core` y `desktop/Openfy.Windows`)

### Gemelo .NET (`desktop/Openfy.Core/`)
- `Contracts.cs` (`TrackMixAnalysis`, `TrackInfo.MixAnalysis`, `PlaybackSnapshot.ShuffleMode`), `MixAnalysis.cs`, `Equalizer.cs` (`TransitionMode`, `CrossfadeSeconds`) y `CollectionQueue.cs` (`SmartMix` con `hasAnchor` para paridad exacta de paso-5 y `SmartNextRound`).

### Motor de doble deck WASAPI (`desktop/Openfy.Windows/Audio/`)
- **`DeckMixerProvider.cs` (`DeckChannel` + `DeckMixerProvider`):**
  - Bus estéreo `32-bit IEEE float` a frecuencia fija alimentando un `WasapiPlayer` persistente.
  - Hilo de render (`Read`) **sin locks bloqueantes ni asignaciones en heap** (cola MPSC lock-free y anillo SPSC `ConsumeTransitionCompleted`).
  - Por deck: adaptación mono/estéreo/multicanal, remuestreo Hermite de 4 puntos con *varispeed* (`playbackRate`), normalización LUFS individual con rampa de `50 ms` previa a la mezcla, curva *equal-power* y filtro *low-shelf* biquad Butterworth a `220 Hz` (`0 → -18 dB` saliente, `-18 → 0 dB` entrante).
  - Recuperación suave (`<= 180 ms`, mínimo `10 ms` anti-clic) ante `CancelTransition()` o EOF anticipado del deck saliente (`MarkEof()` / `PollDrainedEof()`).
- **`EffectsProvider.cs`:** añade `SetForceLimiter(bool active)` para mantener el limitador *lookahead* (`5 ms`, `-1 dBFS`) activo durante mezclas o normalización por deck aunque el ecualizador esté plano.
- **`AudioEngine.cs`:** coordina `PrepareNextAsync`, `SetNextNormalizationGain`, `CancelPreparedNext`, `CancelTransition`, `TransitionStarted` y `TransitionCompleted`; dispara la mezcla al alcanzar `OutgoingStartSec` o al drenar por completo la pista activa (`activeDrained`), propaga errores de precarga para habilitar el fallback a `track.Mobile` y cancela transiciones al pausar (`Pause()`).

### ViewModels y UI WinUI 3 (`ViewModels/`, `Views/`)
- **`MainViewModel.cs` / `.AudioEffects.cs` / `.Discord.cs`:** `Shuffle()` cicla `"off" → "shuffle" → "smart" → "off"` manteniendo intacto `originalQueue`; `MaybePrepareNextAsync()` precarga el Deck B y `OnTransitionStarted` actualiza índice, telemetría determinista de escucha, letras y Discord Rich Presence.
- **UI:** nuevo glifo `"shuffleSmart"` en `Ui.Icons.cs` / `Ui.cs`, tooltips/accesibilidad de 3 estados en `MainWindow.Player.cs` y `PlayerWindow.cs`, tarjeta de **Transiciones** (`Desactivado`, `Crossfade`, `AutoMix` + slider `2–12 s`) en `MainWindow.Equalizer.cs` y resumen en `MainWindow.Settings.cs`.
- **QA interno:** `MainWindow.CollectionCheck.cs` y `MainWindow.VisualCheck.cs` actualizados al ciclo completo de 3 estados.
- **Big Picture y reproductor ampliado:** `MainViewModel.MixesTransitions` reúne la regla de mezcla en Windows (transiciones activas, sin «repetir una» y sin cortes del modo vídeo para YouTube). `OnTransitionStarted` lanza `MixStarting` (generación, duración y canción entrante) antes de promover la canción, y `AudioEngine.TryGetTransitionProgress` expone el progreso que publica `DeckMixerProvider` desde el hilo de render. Con eso Big Picture sustituye la tarjeta «A continuación» por la mezcla de portadas (ver `docs/general/big-picture.md`).

### Escena «Cruce» multiplataforma y señales por plataforma

La escena «Cruce» ya está portada a **Windows**, **Web/PWA** y **Android** sobre el contrato compartido `MixScene` (`desktop/Openfy.Core/MixScene.cs`, `shared/utils/mix-scene.ts` y `android/app/src/main/java/app/openfy/android/ui/MixScene.kt`), fijado por `tests/fixtures/mix-scene-contract.json` (generado por xUnit `MixSceneContractTests` con `OPENFY_WRITE_MIX_SCENE_FIXTURE=1`, nunca a mano) y `tests/fixtures/mix-describe-contract.json` (`mixDescribe` / `MixScene.describe` / `DescribeMix`, con claves `player.mix.*` en `shared/locales`). En las tres plataformas el avance usa `StepClock` y oculta la tarjeta «A continuación» mientras `mixesTransitions` está activo.

- **Windows:** `AudioEngine.TryGetTransitionProgress` lee el progreso del hilo de render WASAPI (`DeckMixerProvider`), con `MainViewModel.MixesTransitions` y `MixStarting`.
- **Web/PWA:** `app/lib/audio-graph.ts` expone `mixElapsedSec()` sobre el tiempo de `AudioContext`, y el store `app/stores/player.ts` publica `mixScene`, `mixSceneElapsedSec()` y `mixesTransitions` para `app/components/MixCrossScene.vue` (en Big Picture horizontal y en el reproductor ampliado vertical de la PWA).
- **Android:** `playback/MixSceneStore` expone un `StateFlow` (`scene` y `mixesTransitions`) actualizado por `PlaybackService` con la misma base `SystemClock.elapsedRealtime()` que el job de finalización de la transición, consumido por `ui/MixCrossScene.kt` en `MobileBigPicture` (horizontal) y `FullPlayer` (vertical, o horizontal en tabletas y pantallas anchas).

Con efectos y animaciones activos, las mezclas de al menos 1,5 s muestran las dos portadas. Si hay Motion Art, la copia fija saliente aparece sobre el vídeo durante 140 ms en la misma posición. Después se detiene el vídeo y se descarta su último fotograma. El mini-progreso conserva los tiempos de la canción saliente hasta que vuelve la información de la entrante.

`MixScene.StepClock` parte de cero aunque el primer informe del mezclador llegue adelantado. Cada paso toma como máximo 50 ms de tiempo real. Entre informes se extrapolan hasta 100 ms y el reloj visual puede adelantarse otros 50 ms a esa estimación para absorber retrasos breves. El reloj recupera retrasos hasta 1,6× en la entrada, 3× en el reposo y 1,35× en la salida. El tirador llega al extremo cuando empiezan a desaparecer los títulos de la pareja. La cuenta atrás usa el tiempo del mezclador y las ganancias conservan su curva original.

Las opacidades de entrada y salida de las portadas y la intensidad de los haces usan *smoothstep*. Los haces se apagan al aterrizar y solo reinician el giro con el contenedor totalmente transparente, antes de que empiece la siguiente entrada. Si se interrumpe la mezcla, el velo y los haces se atenúan durante los mismos 240 ms que tarda en volver la portada. Sin animaciones o efectos, el cambio es inmediato. En reposo, los títulos mantienen una opacidad mínima de 0,65 y el artista usa blanco con alfa B8.

Las letras se preparan ocultas durante el reposo. El título y el mini-progreso vuelven al 98 % del recorrido suavizado y las letras al 99,7 %. Antes de mostrarlas, la vista sincroniza la línea actual sin animar el desplazamiento. Si la letra cambia durante el viaje, se reconstruye al terminar. La copia entrante permanece sobre la base hasta completar un fotograma con la imagen decodificada o el marcador de canción sin portada. La copia sigue el hueco si cambia el tamaño o el modo compacto. La espera se limita a 1,5 s. Si la base sigue sin estar lista, se conserva el marcador y la copia se desvanece en 180 ms con las animaciones activas. Al cancelar o iniciar otra mezcla se invalida la entrega pendiente.

---

## 4. Pruebas automatizadas y verificación

| Comando | Cobertura | Resultado |
|---|---|---|
| `npm run typecheck` | Tipado TS (`shared/`, `server/`, `app/`) | PASS (0 errores) |
| `npm test` | `mix-analysis`, `queue-v3`, `audio-effects-state`, `mix-scan`, `locale` | **42/42 archivos, 481/481 pruebas** |
| `npm run test:mix` | Análisis sintético + `beatmatch` + `bassSwap` + *equal-power* | PASS |
| `dotnet build Openfy.Core / Windows / Setup -c Release` | Compilación completa del cliente Windows e instalador | PASS (0 errores) |
| `dotnet test desktop/Openfy.Tests -c Release` | Paridad `1e-9` con `mix-contract.json`, `AudioEffectsTests`, `SmartMix` | **284/284 pruebas** |
| `dotnet test desktop/Openfy.Audio.Tests -c Release` | [MixTransitionTests.cs](../../desktop/Openfy.Audio.Tests/MixTransitionTests.cs): 0 bytes heap en `Read`, *equal-power*, *bass-swap*, *varispeed*, EOF anticipado, limitador e integración `AudioEngine` | **44/44 pruebas** |
