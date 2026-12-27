# Automix: paridad con Apple Music AutoMix y Spotify Mix

Fecha: 13-12-2026. Estado: propuesta para que el dueño decida el alcance. No hay código cambiado.

Entradas:
- Estado actual de Openfy, resumido por Muse Ember 1.1 a partir del código (`output/colorful-qa/automix/prompts/muse.log` y `muse2.log`).
- Investigación de competidores con fuentes, por GPT Astra (`output/colorful-qa/automix/research-competidores.md`). Lo que se atribuye aquí a Apple o Spotify sale de ese informe. Lo que no consta en una fuente se marca como desconocido.

## 1. Dónde está Openfy hoy

Openfy ya tiene una base sólida. Apple no publica qué analiza AutoMix; Spotify Mix sí muestra BPM y Camelot, pero no cómo los usa en el cruce:

- **Análisis por pista** en el servidor (`server/utils/mix-scan.ts`) y, para archivos locales, también en Android (`MixScan.kt`): BPM, fase del pulso, tonalidad Camelot y marcas de energía de intro y outro. Los resultados se guardan en SQLite.
- **Un único plan de transición** compartido por las tres plataformas. Está fijado por `tests/fixtures/mix-contract.json` y elige entre `none`, `fade`, `crossfade` o `beatmatch` según la compatibilidad de BPM y Camelot.
- **Bass swap** a 220 Hz, curvas de potencia constante, normalización LUFS por deck y limitador durante el cruce.
- **Duración inteligente**: la duración se cuantiza a frases en beats al hacer beatmatch.
- **Aleatorio inteligente**, un modo de reproducción que encadena pistas por compatibilidad de BPM y tonalidad (`shared/utils/queue.ts`). No equivale a Smart Reorder de Spotify (febrero de 2026), que reordena una lista una sola vez a petición; ese equivalente sería el «Ordenar para mezclar» de la fase 5.
- **Indicador «AUTOMIX / CROSSFADE»** con BPM y Camelot en el reproductor expandido de Windows.

### Brechas confirmadas en el código

| # | Brecha | Evidencia | Quién lo hace mejor |
|---|---|---|---|
| B0 | **El beatmatch actual iguala el tempo, pero no alinea los golpes.** `outgoingStartSec` no cae en un pulso de la pista saliente; el disparo tiene holgura (temporizador de 30 ms en web, sondeo en Android); y la velocidad vuelve de `initialRate` a 1,0 *durante* el solapamiento. Con un 4 % de diferencia y 8 s de cruce, la deriva acumulada es de unos 160 ms. | `mix-analysis.ts:305-310, 394-405`; `player.ts:947-958`; `DeckMixerProvider.cs:634-635`; `PlaybackService.kt:1997` | Apple anuncia sincronización de pulsos. |
| B1 | En Windows, el beatmatch es varispeed: la pista entrante cambia de tono durante la rampa. Web (`preservesPitch`) y Android (`PlaybackParameters(rate, 1.0f)`) conservan el tono. | `DeckMixerProvider.cs:246-247, 634-657` | Apple confirma el time-stretch; que conserve el tono lo dice «en principio», sin cuantificarlo. |
| B2 | No se detecta el primer tiempo del compás, solo la fase del pulso. El cruce no se alinea con frases del tema saliente. | `mix-analysis.ts:171-192` solo ajusta la entrada | Spotify Mix trabaja habitualmente en 2, 4 u 8 compases, según TechRadar. Apple publica investigación sobre detección del primer tiempo, pero no consta que la use en AutoMix. |
| B3 | YouTube no se analiza nunca: ni en streaming ni el audio de YouTube guardado en el PC. Con YouTube, el automix siempre cae a un crossfade neutro. | `MainViewModel.cs:176-177`, `player.ts:83-85`, sin columnas en `youtube_songs` | Apple y Spotify mezclan su catálogo. |
| B4 | No hay regla de álbum continuo: un álbum en directo o conceptual se mezcla como si fueran canciones sueltas. | El plan no recibe `albumId` ni `trackNumber`. | Apple indica que puede no mezclar un álbum reproducido en orden. |
| B5 | Con transiciones desactivadas no hay gapless en web ni en Windows: la siguiente pista se carga cuando termina la anterior. | `player.ts:1004-1007, 1443-1460`; `MainViewModel.cs:1005-1009` | Spotify Gapless. |
| B6 | Solo hay un estilo de cruce: fundido con bass swap. No hay filtro de paso alto, eco, corte en el primer tiempo ni subida. | `audio-graph.ts`, sin `echo`, `delay` ni `highpass` | Spotify Mix cita oficialmente Fade y Rise; TechRadar vio además Blend, Wave, Melt y Slam en una versión concreta. Tiene EQ de 3 bandas y paso alto/bajo. djay ofrece Filter, EQ y Echo. |
| B7 | No se detectan voces: dos estrofas cantadas pueden solaparse. | No hay ningún campo `vocal`. | Desconocido en Apple y Spotify. Es una oportunidad de superarlos. |
| B8 | El usuario no puede corregir una unión concreta. | El plan siempre es automático. | Spotify Mix permite editar cada unión, con forma de onda, pulsos, curvas y EQ, y guarda los cambios en la lista. |
| B9 | No hay confianza en el análisis. Cuando el análisis falla, se guardan valores de reserva como si fueran medidos: `bpm: 120` (`mix-scan.ts:416, 420, 495, 508, 630`) y la tonalidad `8B` (`:718`). Así se pueden hacer beatmatch con temas reales de 120 BPM. | Contrato sin campos de confianza | Es un requisito de calidad, no algo de un competidor. |
| B10 | Web y Android no muestran que se está mezclando, y la escena «Cruce» de Big Picture solo existe en Windows. | `MixScene.cs:9-10`; `transitionStarting` no es reactivo | MacStories describe el indicador «Mixing» de Apple. |
| B11 | No consta que iOS Safari respete `preservesPitch`. Además, la rampa de velocidad web avanza con `requestAnimationFrame`, que se detiene con el iPhone bloqueado o la PWA oculta. La pista entrante se queda entonces hasta un 8 % más rápida o más lenta hasta que la página vuelve a verse. | Sin validación en `docs/`; `player.ts:746-758, 918-927` | En iPhone no se puede confirmar sin probarlo en un dispositivo físico. |
| B13 | La salida puede empezar al 55 % del tema (plan inteligente) o al 60 % (clásico). Es la misma crítica que recibió Apple: corta los finales demasiado pronto. | `mix-analysis.ts:305, 402-404` | Ni Apple ni Spotify publican un tope. |
| B15 | **Los cruces largos casi nunca ocurren.** Con duración inteligente, el techo teórico ya es de unos 25 s. Pero solo se alcanza si las dos pistas tienen marcas de energía largas. Sin esas marcas, cada lado se limita a 12–14 s. La duración es una media ponderada (0,55·salida + 0,45·entrada), así que un lado corto arrastra al otro. El cruce de automix se multiplica por 0,85. Y un outro instrumental largo *a plena energía* no cuenta como «decaimiento», por lo que no alarga nada. El máximo que aparece en el fixture es de 22,5 s (beatmatch); el slider clásico llega a 12 s. | `mix-analysis.ts:202, 213-259, 280-301, 349`; `mix-contract.json:383-395` | El dueño observa cruces de hasta ~30 s en Spotify y Apple. No consta en ninguna fuente: Apple no publica duraciones y Spotify Mix usa habitualmente 2, 4 u 8 compases (16 s a 120 BPM), según TechRadar. Hay que medirlo a oído. |
| B14 | En modo `none` no se recorta el silencio inicial ni el final. | `mix-analysis.ts:155-169` | Apple dice que puede quitar el silencio al principio o al final. |

Android y la web ya conservan el tono. La brecha B1 es solo de Windows.

### 1.1 iOS nativo (`ios/`, incluido en el plan desde el 13-12-2026)

Resumen de Muse Ember (`output/colorful-qa/automix/prompts/muse4.log`).

**Ya está:**
- Gemelo Swift del plan (`ios/Openfy/Mix/MixAnalysis.swift`). Sus tests cargan el mismo `mix-contract.json` (`OpenfyTests/MixContractTests.swift`).
- Análisis en el propio dispositivo (`MixScan.swift`), también para **YouTube en streaming, en memoria** (`StreamMixAnalyzer.swift`). Lee el inicio del archivo y unos 45 s del principio y del final, con un tope de 8 MiB, solo de la pista siguiente y solo con Wi-Fi salvo que se active «datos móviles». Es la referencia para la opción A de la fase 4.
- Dos `AVPlayer` con normalización y limitador en un `MTAudioProcessingTap` por ítem.
- `audioTimePitchAlgorithm = .timeDomain`, que conserva el tono.
- Ajustes iguales a los de las otras plataformas.

**Brechas propias de iOS:**

| # | Brecha | Evidencia |
|---|---|---|
| I1 | El bass swap se calcula pero nunca se aplica: el tap no tiene filtro de graves. | `MixEngine.swift:148-155`, `AudioEffectsTap.swift` |
| I2 | El disparo depende de un tick de 0,5 s del `AVPlayer` y la rampa usa `Task.sleep` de unos 50 ms: es la versión más imprecisa de B0. | `PlaybackController.swift:284-296, 1107-1127` |
| I3 | `.timeDomain` es el algoritmo de menor calidad de Apple para música. `.spectral` es el indicado para música. | `PlaybackController.swift:731` |
| I4 | Sin gapless con `off`, sin regla de álbum y sin indicador: `isTransitionActive` es `@Published`, pero ninguna vista lo usa. | `MixEngine.swift:79-81`, `PlaybackController.swift:132, 786-834` |
| I5 | El análisis de streaming solo lee 45 s del final, lo que limita los cruces largos de B15. | `StreamMixAnalyzer.swift:19-29` |
| I6 | El workflow `ios.yml` no se dispara si solo cambia `tests/fixtures/mix-contract.json`. | `.github/workflows/ios.yml:7-16` |

**Cómo se cierran sin rehacer el motor:**
- **I1 y los estilos de la fase 2:** con biquads dentro del tap que ya existe (paso alto, shelf de graves y eco), gobernados por la rampa. No hace falta migrar a `AVAudioEngine`.
- **I2 y B0:** con `setRate(_:time:atHostTime:)` en los dos `AVPlayer`, arrancando con el mismo reloj del host y `automaticallyWaitsToMinimizeStalling = false` en el deck en espera ya precargado. La velocidad se mantiene fija durante el solapamiento. El gapless con `off` usa el mismo arranque programado.
- **I3:** cambiar a `.spectral` y medirlo con la prueba de tono.
- **I5:** ampliar la ventana final a unos 60–90 s, respetando el tope de bytes.

**Restricciones:** iOS solo se compila y prueba en GitHub Actions (`macos-26`, `ios.yml`), no en esta máquina. Cada cambio del contrato se verifica allí con `workflow_dispatch` sobre una rama, y el escucha en un iPhone físico sigue pendiente (`docs/platforms/ios/ios-validation.md:113-117`).

## 2. Objetivo y criterio de «igual o mejor»

Apple y Spotify no publican sus algoritmos. Por eso la paridad se mide por resultado, no copiando un diseño:

1. **Nunca peor que una reproducción normal.** Un cruce no corta una frase cantada ni el final de un álbum continuo. La salida no empieza antes del último límite de frase anterior a la zona de energía final: hay un tope medible de segundos musicales que se pierden, que sustituye al 55 % de hoy. Cuando la confianza es baja, el plan cae a un fundido corto o a gapless, nunca a un beatmatch dudoso.
2. **Beatmatch audible como el de Apple.** En Windows (y en iOS con el arranque por reloj del host), error de alineación de pulsos menor de 20 ms durante el solapamiento, sin cambio de tono perceptible y con vuelta al tempo original una vez que la saliente ha terminado. En web y Android la tolerancia es mayor y se mide aparte, porque usan dos reproductores independientes.
3. **Control como el de Spotify Mix,** pero opcional: lo automático es bueno por defecto y cada unión se puede corregir.
4. **Superarlos donde no publican nada:** detección de voces, confianza explícita, la mezcla funciona igual sin conexión (el análisis es local), y en Windows el cruce se ve en Big Picture.

## 3. Mejoras propuestas, por fases

Cada fase se puede entregar por separado. El orden sigue el criterio 1: primero no estropear la música, después sonar mejor y por último dar control.

### Fase 1: fundamentos (B0, B4, B5, B9, B11, B13, B14 y la documentación)

- **Alineación de fase (B0), lo primero.** `outgoingStartSec` se ajusta a un pulso de la saliente y `incomingStartSec` al pulso correspondiente de la entrante. Durante todo el solapamiento la entrante va a la velocidad de la saliente, sin cambiarla, y solo vuelve a 1,0 cuando la saliente ya no suena. En Windows el disparo se programa con precisión de muestra dentro del mezclador. En web y Android se programa lo mejor posible y el beatmatch solo se activa si el error medido al arrancar queda dentro de la tolerancia; si no, se usa un crossfade. Sin esto, el time-stretch de la fase 3 no mejora nada audible.
- **Rampa web sin `requestAnimationFrame`:** se calcula con el reloj de audio y un temporizador. Con `document.hidden` no se hace beatmatch.

- **Gapless** cuando la transición es `none`, recortando el silencio inicial y final medido (B14):
  - **Windows:** real. Precarga en el deck en espera y empalme con precisión de muestra en el mezclador, compensando el relleno inicial (*encoder delay*) de AAC.
  - **Web:** lo mejor posible. Los decks son `<audio>` con `MediaElementAudioSourceNode` y no admiten `start(when)`: se precarga y se llama a `play()` antes de tiempo, midiendo el resultado. Un empalme exacto con `AudioBufferSourceNode` solo es posible con descargas completas, porque `decodeAudioData` necesita el archivo entero. Se valida en un iPhone físico con la pantalla bloqueada.
  - **Android:** ya lo hace ExoPlayer.
- **Tope de salida (B13):** se sustituye el mínimo del 55 % y el 60 % por el criterio 1.
- **Regla de álbum continuo** en el contrato: si las dos pistas son del mismo álbum, con `trackNumber` consecutivo (o con el mismo disco y número siguiente) y la cola va en orden, el plan es `none` con gapless. Se añaden casos al fixture.
- **Confianza** en el análisis: `bpmConfidence` (pico de autocorrelación frente a la media) y `keyConfidence` (diferencia de Pearson entre la primera y la segunda tonalidad). Los valores de reserva pasan a `null`: `bpm = null` en lugar de 120 y `camelot = null` en lugar de `8B`. El plan solo hace beatmatch con confianza alta. Esto cambia el esquema (v11) y el contrato.
- **Validar `preservesPitch` en un iPhone físico**, porque la prueba emulada en WebKit no vale según `native-design-parity.md`. Si Safari no lo respeta, en iOS se limita el beatmatch a ±2 % o se queda en crossfade.
- **Actualizar `docs/system/mixup-automix.md`**: hoy describe web y Android como «segunda etapa» y no recoge `smartDuration` ni las marcas de energía.

### Fase 2: cruces musicales (B2, B6, B7 y B15)

- **Primer tiempo del compás y frases** en `mix-scan.ts`, con el gemelo en `MixScan.kt`. Se busca el patrón de acentos de graves (bombo) y de cambio de armonía cada 4 pulsos sobre la rejilla ya medida. Se guardan `downbeatOffsetMs`, una lista corta de **límites de frase** (cada 8 o 16 compases donde cambian la energía y el croma) y la confianza. Todo es DSP propio en TypeScript, sin dependencias, como el análisis actual. Si no alcanza la calidad, la alternativa es Essentia.js (WASM), pero su licencia AGPL obliga a que el dueño la apruebe.
- **Puntos de salida y entrada por frase**: `outgoingStartSec` cae en un límite de frase del tema saliente y `incomingStartSec` en un primer tiempo del entrante, probando cruces de 4, 8 y 16 compases. El candidato se elige por puntuación: confianza, alineación de frase, coste de tempo, choque de voces, tonalidad, salto de energía y segundos musicales que se pierden. Siempre está la opción de reproducir la pista entera.
- **Cruces largos cuando la música lo permite (B15).** La duración deja de ser una media ponderada de dos tiempos y se calcula a partir de las secciones:
  - **Ventana de salida:** desde el último límite de frase después del cual la saliente ya no tiene voz, sea un outro instrumental o un final de energía estable, hasta su final musical.
  - **Ventana de entrada:** desde el inicio de la entrante hasta su primera voz o su primer pico de energía.
  - La duración es el mayor número de compases (8, 16, 32 o 64) que cabe en las dos ventanas.
  - Si solo un lado es largo, se usa el estilo `rise`: la entrante empieza antes, a poco volumen y con paso alto, durante el outro largo de la saliente. Así, un lado corto no recorta al otro.
  - Se sube el tope de las marcas de 25 s a unos 45 s, y el tope de seguridad sigue siendo el 40 % de cada pista.
  - Se elimina el factor 0,85 cuando las dos ventanas son instrumentales.
  - Antes de cambiar nada, se mide la distribución real de duraciones en la biblioteca con `scripts/analyze-mix-library.mjs` (media, percentiles 50 y 90, máximo), para confirmar los «unos 8 s» que se oyen hoy.
- **Actividad vocal** por ventanas de 1 pulso: un indicador heurístico sin modelos (energía armónica entre 300 Hz y 3,4 kHz, planitud espectral baja, fluctuación de tono y voz centrada medida con la relación mid/side). Puede confundir voces con guitarras, sintes o metales; como solo acorta o mueve el cruce, el riesgo es bajo. Su precisión se mide sobre el corpus antes de usarla para puntuar. Se guardan intervalos `vocalSpans` solo dentro de las zonas candidatas, es decir, la intro y el último tercio. Si las dos ventanas tienen voz, se acorta el cruce o se mueve a una frase instrumental. Demucs queda como experimento posterior y solo para la biblioteca local, porque exige Python y PyTorch.
- **Estilos de cruce elegidos automáticamente**, con nombres propios:
  - `blend`: el actual, con fundido y bass swap.
  - `filter`: barrido de paso alto en la pista saliente, para BPM o tonalidad incompatibles.
  - `echo`: eco con retroalimentación a negra sincronizado con el pulso y corte limpio de la saliente; sirve cuando no hay beatmatch posible.
  - `cut`: entrada en el primer tiempo de la siguiente frase; para géneros de mucha energía con frases claras.
  - `rise`: la pista entrante sube con paso alto que se abre.

  La elección depende de la compatibilidad, la energía en los dos lados y la confianza. Los tres motores aplican los mismos parámetros de curva y filtro, fijados en el fixture. Android usa dos ExoPlayer independientes, así que no garantiza la alineación de fase: allí el estilo `cut` y el beatmatch requieren que el error medido al arrancar quede dentro de la tolerancia.

### Fase 3: time-stretch real en Windows (B1)

- Integrar **Signalsmith Stretch** (C++, licencia MIT) como una DLL nativa pequeña con P/Invoke, en el deck entrante de `DeckMixerProvider`. Requisitos:
  - La pista entrante pasa por el stretcher desde su primera muestra: activarlo a mitad de pista provocaría un salto igual a su latencia.
  - Al terminar, se sale con un fundido entre la señal procesada y la directa, con la latencia compensada.
  - La memoria se reserva al configurarlo, fuera del hilo de render, y no hay asignaciones en el callback.
  - La DLL se empaqueta para x64 y arm64 en `package-desktop.ps1`. La alternativa es SoundTouch (LGPL), con más riesgo de duplicar ataques. Rubber Band se descarta por su licencia GPL.
- Se empieza con un límite conservador (±4 %, según la investigación) y se sube a oído, como mucho hasta el ±8 % actual.
- Las pruebas de `Openfy.Audio.Tests` miden el tono: el pico espectral de una sinusoide no se mueve durante la rampa.

### Fase 4: YouTube en el automix (B3)

Afecta a una regla del proyecto: el audio de YouTube nunca se escribe en disco ni en caché. Por eso necesita una decisión del dueño.

- **Opción B (recomendada primero):** analizar solo el audio de YouTube ya guardado en el PC (`youtube_audio`, `schema.ts:67-74`). Lo usa Windows como fuente local. Es barata y no necesita red adicional.
- **Opción A:** analizar en memoria. Después de reproducir un tema de YouTube, o en segundo plano con un presupuesto de red, el servidor pasa el stream del proxy a FFmpeg por una tubería, obtiene PCM en RAM y guarda **solo los números** del análisis (BPM, fases, frases, Camelot y confianza) en una tabla nueva, `youtube_mix_analysis`. El audio no toca el disco. Tiene un choque con la política de los workers: `setPlaybackActivity` interrumpe el escaneo mientras algún cliente reproduce (`workers.ts:52`), así que con el automix activo casi nunca se ejecutaría. Además vuelve a pedir el stream a YouTube. La variante viable es analizar en RAM los bytes que el proxy ya está sirviendo, con un presupuesto de bytes y de tiempo, y sin descargar todo si el origen responde 200.
- Sin análisis, YouTube sigue cayendo a un crossfade neutro, como hoy.

### Fase 5: control al estilo Spotify Mix (B8 y B10)

- **Editor de unión** en las listas: se elige el estilo y la longitud (4, 8 o 16 compases) y se desplazan los puntos por compases sobre una forma de onda con pulsos. Las correcciones se guardan en el servidor por pareja dentro de la lista, con una tabla nueva y cambio de esquema, y se aplican en los tres clientes. Una propuesta de interfaz de este tamaño pasa por las dos puertas del dueño, con maqueta y capturas.
- **«Ordenar para mezclar»** en una lista, a petición del usuario: reutiliza `trackCompatibilityScore` de `queue.ts` como un recorrido voraz con mejora local. Nunca reordena sin pedirlo.
- **Indicador «Mezclando»** en web y Android, con un estado reactivo y un texto accesible, igual que en Windows. Además, el puerto de la escena «Cruce» de Big Picture.

## 4. Cómo se mide

- Ampliar `scripts/verify-mix-transitions.mjs` para que renderice la transición desde el plan y mida, en el solapamiento:
  - el error de pulso en ms, por correlación cruzada de ataques;
  - el desplazamiento de tono (con time-stretch, la sinusoide no se mueve);
  - el pico verdadero de la suma;
  - los segundos de música que se pierden en el final saliente.
- Un corpus de prueba, sintético y libre de derechos, que no se toma de la biblioteca personal: álbum continuo, electrónica estable, directo con tempo variable, balada con voz al principio, cambio de compás, final largo y pistas con mitad o doble de tempo.
- Una escucha a ciegas por parte del dueño: el cruce nuevo frente al fundido fijo y frente a la reproducción completa, en pares de la biblioteca real en la app instalada, sin dejar pasar el 90 %.

## 5. Reparto propuesto (skill de orquestación)

| Pieza | Agente |
|---|---|
| Contrato v2 del plan: tipos, campos nuevos, estilos y fixture | Orquestador |
| DSP de análisis en el servidor (primer tiempo, frases, voces, confianza) y migración | Gemini Hydrogen, con lista exacta y tests de `mix-scan.test.ts` |
| Gemelo de análisis y de plan en Android | Gemini Neon `high` (con Compose para el indicador) |
| Gemelos del plan en `Openfy.Core` y estilos en `DeckMixerProvider` | GPT Astra medium (nativo complejo) |
| DLL de Signalsmith Stretch y P/Invoke | GPT Astra medium; compilación y pruebas de audio por el Orquestador |
| Estilos en `audio-graph.ts`, gapless web e indicador web | Gemini Neon `medium` |
| Documentación y notas de versión | Gemini Hydrogen |
| iOS: gemelo del contrato en `MixAnalysis.swift`/`MixScan.swift`, filtros del tap, arranque por reloj del host, indicador SwiftUI | GPT Astra medium (nativo complejo); verificación en `ios.yml` |
| Medición, e2e y capturas | GPT Terra |
| QA de uso en la app instalada | Haiku con computer use |
| Revisión en frío de cada fase | Opus |

Cada cambio de esquema actualiza:
- las migraciones del servidor y las expectativas de sus tests;
- `maxLibrarySchema`/`maxSchema` en `package-desktop.ps1`, `update-maintenance.ts`, `desktop-bridge.ts` y `Transaction.cs`;
- la migración Room de Android (`LibraryDatabase.kt`, versión 6). El `Song` de Android no guarda número de pista ni de disco, así que la regla de álbum continuo necesita esos campos;
- la caché de análisis de iOS (`MixStore`), que se invalida cuando cambia la versión del analizador;
- `shared/release-notes.json`.

Hoy `MixScan.kt` dice ser idéntico a `mix-scan.ts`, pero no comparten ningún fixture de análisis. Se añade un fixture dorado de PCM sintético que carguen Vitest y los tests de Android.

## 6. Decisiones pendientes del dueño

1. Alcance y orden de las fases. La recomendación es 1 → 2 → 3, con la 4 y la 5 después. La alineación de fase (B0) va antes que todo lo demás.
2. YouTube: opción B (solo el audio guardado en el PC, recomendada primero), opción A (análisis en memoria de lo que ya sirve el proxy) o ninguna.
3. Dependencias: ¿se acepta una DLL nativa MIT en Windows (Signalsmith Stretch)? ¿Y Essentia.js (AGPL) si el DSP propio no alcanza?
4. Si se puede cambiar el modo de transición desde la cola, como en Apple.
5. Si el estilo de cruce lo elige siempre el plan o si se expone un selector global («Automático / Suave / Club»), además del editor de unión de la fase 5.
