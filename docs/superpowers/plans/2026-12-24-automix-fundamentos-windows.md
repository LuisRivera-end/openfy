# AutoMix, entrega 1: servidor y Windows — plan de implementación

> **Para agentes:** usa `superpowers:executing-plans` y sigue las tareas en orden. Cada paso lleva su casilla.

**Objetivo:** que en Windows ninguna mezcla ocurra en silencio, que el «1» caiga sobre el «1» y que el tono no se mueva.

**Arquitectura:** las reglas viven en el contrato compartido (`mix-contract.json`) y se implementan aquí en TypeScript y C#. El servidor mide dos rejillas por canción. El mezclador de Windows cambia el tempo con empalmes cortos en lugar de remuestrear.

**Tecnología:** TypeScript, Vitest, SQLite, .NET 10, xUnit, NAudio.

**Diseño:** [2026-12-24-automix-fundamentos-design.md](../specs/2026-12-24-automix-fundamentos-design.md)

## Restricciones globales

- Nunca se toca la biblioteca personal. Las pruebas usan carpetas temporales.
- El hilo de audio no reserva memoria ni usa bloqueos.
- El registro no lleva títulos, direcciones ni tokens. Si falla, la reproducción sigue.
- El audio de streaming no se escribe en disco.
- El esquema 13 depende del 12 de `worktree-album-guardado`. Esta rama no entra en `dev` antes que esa.
- El fixture lo cargan también Android e iOS: sus pruebas del contrato fallarán en esta rama hasta el plan siguiente. Por eso no se integra en `dev` al terminar este plan.

## Puntos de atención

1. El usuario salta a los últimos segundos: el vigilante no conoce el nivel normal y no debe actuar (tarea 1).
2. Canción con golpe final tras un silencio corto (< 1 s): no se corta (tarea 1).
3. Vals o tempo libre: confianza baja y fundido limpio (tarea 2).
4. Final de archivo durante un empalme de tempo: sin chasquido ni bloqueo (tarea 5).
5. La cola cambia justo cuando el vigilante dispara: suena la canción correcta o termina normal (tarea 6).

---

### Tarea 0: que compilen las pruebas de audio

**Archivos:** `desktop/Openfy.Audio.Tests/TestApp.cs`

`BackendHost.cs` usa `App.VideoBenchmark` desde `b0eae0c` y el sustituto de las pruebas no lo tiene. Ya fallaba en `dev` (5fb2c68).

- [ ] Añadir `internal static bool VideoBenchmark => false;`.
- [ ] `dotnet test desktop/Openfy.Audio.Tests -c Release --filter FullyQualifiedName~MixTransitionTests` pasa. Es la línea base.

### Tarea 1: contrato v3

**Archivos:** `shared/types/music.ts`, `shared/utils/mix-analysis.ts`, `desktop/Openfy.Core/{Contracts,MixAnalysis}.cs`, `tests/fixtures/mix-contract.json`, `tests/unit/mix-analysis.test.ts`, `desktop/Openfy.Tests/MixAnalysisTests.cs`.

**Produce:**

- `TrackMixAnalysis` con `introBpm`, `outroBpm`, `introDownbeatMs`, `outroDownbeatMs`, `introGridConfidence`, `outroGridConfidence`, `audibleEndMs`, opcionales.
- `TransitionPlan` con tres campos nuevos:
  - `outHold`: 0 o 0,5. Parte de la mezcla en que la saliente conserva su volumen.
  - `watchEnding`: hay mezcla y la saliente no tiene análisis.
  - `reason`: `beat`, `tempo`, `confidence`, `no-grid`, `no-analysis`, `compatibility`, `too-short`, `fixed` (modo Fundido) o `none`.
- `equalPowerGains(progress, outCurvePower, inCurvePower, outHold = 0)`: la saliente usa `(t − outHold) / (1 − outHold)`, sin bajar de 0.
- `MIN_GRID_CONFIDENCE`, `BEATMATCH_BARS = [2, 4, 8]`, `FADE_OUT_MIN_SECONDS = 2`, `UNANALYZED_PRELOAD_SECONDS = 35`.
- `EndingWatch(durationSec)` con `sample(positionSec, level): boolean`, y `watchedEndingPlan(plan, positionSec, durationSec)`.

**Reglas del plan**, comunes a duración fija e inteligente:

1. `musicalEnd`: `audibleEndMs`, si no `outroStartMs`, si no la duración. Cada marca vale solo entre el 60 % y el 100 % de la canción.
2. `fadeStart`: `outroFadeStartMs` si está entre el 55 % y `musicalEnd`; si no, `musicalEnd`.
3. `start = musicalEnd − D`. Si `musicalEnd − fadeStart > 2`, `start = min(start, fadeStart)`, `outHold = 0,5` y `outCurvePower = 1`. Nunca antes del 55 %; si ese tope manda, `D` se recorta hasta `musicalEnd`.
4. Al ritmo: `bar = 240 / outroBpm`; `D` es la de 2, 4 u 8 compases más cercana a la calculada que quepa en el tope de canción corta. `start` baja al «1» anterior. La entrada va al «1» más cercano a `introEndMs`, dentro del primer 25 %.
5. Sin análisis de la saliente, `preloadLeadSec = start − max(0, duración − 35)`.

**Reglas del vigilante:** una muestra cada 100 ms. Nivel normal: percentil 70 en un histograma de 0,5 dB entre −80 y 0 dB, con al menos 100 muestras por encima de −60 dB. Suavizado: media de 5 muestras. Dispara una vez tras 10 suavizadas seguidas por debajo de −12 dB, en los últimos 30 s de una canción de más de 60 s y con más de 0,5 s por delante. Un salto de posición de más de 0,5 s vacía el suavizado y la cuenta, no el nivel normal.

- [ ] Escribir los casos nuevos del fixture: final seco, apagado de 5 y 18 s, silencio final de 4 s, sin análisis, v3, confianza baja en cada lado, 8,1 % de diferencia, mitad y doble tempo, canción corta, y los mismos en Fundido y con duración fija. Grupo `endingWatch` con apagado largo, corte seco, hueco de 0,8 s, salto al final y canción de 50 s.
- [ ] Añadir pruebas de propiedades sobre todos los casos con marcas: `start + D ≤ musicalEnd + 1e-9`; con `beat`, `(start − outroDownbeat) / bar` es entero; `fadeStart − start ≤ D + bar`.
- [ ] Ver fallar `npx vitest run tests/unit/mix-analysis.test.ts`; implementar en TypeScript; ver pasar.
- [ ] Generar los valores esperados que cambian desde TypeScript, revisarlos a mano contra las reglas, y portar a C#. `dotnet test desktop/Openfy.Tests --filter MixAnalysis` pasa.
- [ ] Commit.

### Tarea 2: analizador v4

**Archivos:** crear `server/utils/mix-grid.ts`, `tests/helpers/mix-songs.ts`, `tests/fixtures/mix-grid-contract.json`, `tests/unit/mix-grid.test.ts`; modificar `server/utils/mix-scan.ts`.

**Produce:** `fitSectionGrid(samples, sampleRate, approxBpm): { bpm, downbeatSec, confidence } | null` y `synthesizeSong(spec): { pcm, beats }`.

- El fixture describe las canciones (tempo, primer golpe, estilo, compás, deriva, semilla), no el audio.
- `downbeatSec` es el «1» más cercano al centro del tramo.
- La confianza combina fuerza del pulso y ventaja del «1» sobre el segundo candidato. Si agrupar de 3 en 3 contrasta más que de 4 en 4, es 0.

- [ ] Pruebas: en 10 canciones con ritmo claro, error < 10 ms y «1» correcto en los dos tramos, también por `analyzeHeadAndTailForMix`; vals, ruido y acorde sostenido quedan por debajo de `MIN_GRID_CONFIDENCE`; `audibleEndMs` a menos de 300 ms del punto real de −15 dB en apagados de 5 y 20 s.
- [ ] Ver fallar, implementar, ver pasar. Fijar `MIN_GRID_CONFIDENCE` para que ningún compás equivocado del conjunto pase.
- [ ] Commit.

### Tarea 3: guardar y servir los campos

**Archivos:** `server/database/{index,schema}.ts`, `server/utils/{library,mix-scan,update-maintenance,desktop-bridge}.ts`, `scripts/package-desktop.ps1`, `desktop/Openfy.Setup/Transaction.cs`, y las pruebas que fijan la versión.

- [ ] Prueba: una base v11 con una canción analizada pasa a 13, conserva la fila, la marca para reanálisis y es idempotente. `readLibrary` devuelve los campos nuevos.
- [ ] Migración 13 con 7 columnas; `MIX_ANALYZER_VERSION = 4`; topes a 13.
- [ ] Vitest completo y `dotnet test desktop/Openfy.Tests` pasan. Commit.

### Tarea 4: mezcla completa medida

**Archivos:** `scripts/verify-mix-transitions.mjs`.

- [ ] Para 8 canciones y sus 56 parejas, analizar, planear, renderizar la envolvente y medir: error de golpes, «1» con «1», segundos con las dos por encima de −20 dB y nivel de la saliente al empezar. Falla si se incumple el apartado 3 del diseño. Menos de 60 s.
- [ ] `npm run test:mix` pasa. Commit.

### Tarea 5: tempo sin mover el tono en Windows

**Archivos:** crear `desktop/Openfy.Windows/Audio/TempoSplicer.cs`; modificar `DeckMixerProvider.cs`; pruebas en `MixTransitionTests.cs`.

**Diseño:** `phaseFrames` (lo que se lee) avanza siempre a velocidad 1. `clockFrames` avanza a la velocidad pedida y es lo que publica `ConsumedSourceSeconds`. Cuando la diferencia llega a 6 ms se busca el salto con mayor correlación que la deje entre −6 y +12 ms del otro lado, con fundido de 10 ms. Entre 6 y 12 ms se espera si viene un ataque. El reloj sigue exacto a la velocidad pedida y, al volver a 1, conserva la última distancia (menos de 12 ms); la siguiente mezcla se dispara con la posición que de verdad suena (`AudibleSourceSeconds`), así que el error no se acumula. El anillo se dimensiona según la frecuencia de la fuente.

- [ ] Pruebas: a 0,92 y 1,08, tonos de 110 y 440 Hz se mueven < 5 centésimas durante la mezcla y la vuelta; a 1,0 la salida es idéntica bit a bit; un tren de golpes a 1,06 cae a < 13 ms de su sitio y no se duplica; el reloj difiere < 12 ms de la lectura y nunca retrocede; el fin de archivo durante un empalme no deja NaN ni saltos; 0 bytes reservados.
- [ ] Ver fallar, implementar, y adaptar las pruebas que fijaban el remuestreo. `MixTransitionTests` pasa entero. Commit.

### Tarea 6: retirada tardía y vigilante

**Archivos:** `DeckMixerProvider.cs`, `AudioEngine.cs`, `MainViewModel.cs`.

**Produce:** `DeckChannel.TryReadLevel(out double positionSec, out double rms)` (cola fija, una muestra cada 100 ms, antes de la normalización) y `AudioEngine.StartPreparedNow(long generation, TransitionPlan plan): bool`.

- [x] Pruebas: `outHold` deja la saliente a 1 en la primera mitad; con un apagado y sin análisis no hay 2 s seguidos por debajo de −20 dB; `StartPreparedNow` devuelve `false` si la generación preparada cambió o ya empezó.
- [x] Implementar: `Tick` alimenta `EndingWatch` solo si el plan tiene `watchEnding`. Commit.

### Tarea 7: analizar la actual y registrar

**Archivos:** `MainViewModel.StreamMix.cs`, `MainViewModel.cs`, `desktop/Openfy.Core/SessionLog.cs`, `docs/system/session-diagnostics.md`.

- [x] La actual se analiza antes que la siguiente, una a la vez y con las mismas reglas de red.
- [x] `SessionLog.Write` acepta `detail` (objeto opcional). Cada mezcla escribe `mix.transition` con tipo, duración, motivo, confianzas, tempos, desfase y nivel de la saliente. Prueba: el detalle se guarda y no contiene `http`.
- [x] Commit.

### Tarea 7 bis: detector de compás con música variada

Al preparar los audios aparecieron dos fallos del detector de la tarea 3, que las canciones sintéticas del contrato no mostraban:

- El ataque del acorde en el «1» se confundía con una caja y dejaba la confianza en 0 aunque el compás fuera correcto.
- Un bajo a contratiempo podía correr la rejilla medio golpe con confianza alta.

Con 240 canciones generadas con patrones variados de bombo, caja, bajo, acordes y platillos, 39 de las 70 aceptadas tenían el compás equivocado.

- [x] Sustituir la regla de compás por una probabilidad sobre los 8 medios golpes, ajustada con unas semillas y comprobada con otras.
- [x] Añadir canciones de ese tipo al contrato compartido, incluidas en 3/4 y sin pistas de compás.
- [x] Volver a fijar el mínimo de confianza con las semillas de comprobación y repetir `test:mix`.

### Tarea 8: audios para el dueño

- [x] Renderizar antes y después con el mezclador real para tres casos: apagado largo, dos canciones a distinto tempo, y sin análisis.
- [x] Suite completa: tipos, Vitest, `test:mix`, las dos de .NET.
- [ ] Entregar los audios y esperar su opinión antes de web, Android e iOS (plan aparte, con la documentación final y Novedades).

**Resultado de la tarea 7 bis:** en 200 canciones generadas que no se usaron para ajustar, 84 aceptadas y 1 con el compás equivocado. El mínimo sigue en 0,5, que ahora equivale a un 95 % de probabilidad. Límites conocidos: el detector duda más cuando los acordes son agudos, y no se ha medido con música comercial.

**Ajuste con la biblioteca del dueño (2026-12-24):** con el 95 % solo el 5 % de 240 canciones reales tenía un compás aceptado. El mínimo pasa al 70 % (`BAR_FLOOR` 0,5 y `BAR_SPAN` 0,4): 28 % al inicio y 23 % al final. Aun así, menos del 1 % de las parejas al azar se mezcla al ritmo, casi siempre por el compás dudoso o por tempos lejanos. No hay compás de referencia: entre el 60 y el 80 % de probabilidad, dos tramos de la misma canción coinciden el 93 % de las veces.
