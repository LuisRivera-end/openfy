# Ecualizador y «Ajustar volumen» — Diseño de efectos de audio

> **Categoría:** Spec de diseño · General (Audio) | **Plataformas:** Web/PWA, Windows, Android | **Tipo:** Especificación de diseño | **Estado:** En implementación | **Referencia:** [Sistema general](../../system/README.md), [Telemetría y reproducción](../../system/README.md)

## Intención

Dar a Openfy dos efectos de audio equivalentes a los de Apple Music, con el mismo sonido en todos los dispositivos:

- **Ecualizador:** diez bandas con presets integrados, ajuste manual, preamplificador y presets propios editables (guardar, renombrar, eliminar).
- **Ajustar volumen:** igualación de volumen entre pistas, equivalente al Sound Check de Apple, con un interruptor de activado/desactivado.

## Decisiones del usuario

- Los ajustes son **por dispositivo**: no se sincronizan entre el móvil, el PC y Android.
- El ecualizador tiene **10 bandas al estilo Apple Music**: 32, 64, 125, 250, 500 Hz y 1, 2, 4, 8, 16 kHz.
- «Ajustar volumen» es un interruptor **activado/desactivado** que lleva cada pista a **−16 LUFS**.

## Enfoques considerados

1. **API de ecualizador de la plataforma** (por ejemplo `android.media.audiofx.Equalizer`): menos código, pero el número de bandas, las frecuencias, las curvas y el rango dependen del dispositivo y del fabricante, y el resultado no coincidiría con la web ni con Windows.
2. **Filtros biquad propios en todas las plataformas** *(elegido)*: las mismas diez bandas, los mismos coeficientes y el mismo sonido en cada dispositivo. El coste es implementar el filtro tres veces (Web Audio, NAudio/.NET y Kotlin), que se contiene fijando el contrato en un fixture compartido.

Para la normalización se descartó medir en el cliente en todas las plataformas. El reparto elegido es:

- **Biblioteca local:** medición en el servidor con FFmpeg `ebur128` (volumen integrado y pico real), guardada en SQLite.
- **YouTube Music:** el `loudnessDb` que informa YouTube para cada pista, convertido a LUFS. El pico real no se conoce, de modo que nunca se amplifica.
- **Android:** medición en el dispositivo según ITU-R BS.1770 cuando el servidor no aporta el dato.

## Cadena de audio

El orden es idéntico en todas las plataformas:

```
decodificador → preamp → 10 biquads → ganancia de normalización → limitador → analizador visual → salida
```

- El ecualizador se omite por completo (sin filtros ni preamp) cuando `equalizerIsFlat` es verdadero: está desactivado, o todas las bandas y el preamp valen 0.
- La ganancia de normalización se aplica con una rampa de 50 ms (`GAIN_RAMP_MS`) para evitar chasquidos al cambiar de pista.
- El limitador se aplica siempre que haya ecualizador activo o normalización activa.

## Reglas compartidas

### Ecualizador (`shared/utils/equalizer.ts`)

- Banda 0: *low shelf*. Banda 9: *high shelf*. Bandas 1–8: *peaking* con Q = 1,41.
- Ganancia de cada banda y preamp: entre −12 y +12 dB, redondeados a 0,1 dB.
- Los coeficientes siguen el *RBJ Audio EQ Cookbook* tal como los define la especificación de Web Audio para `BiquadFilterNode` (a0 normalizado). Los *shelves* usan pendiente S = 1, es decir `alpha = sin(w0)/2 · √2`. La frecuencia se limita por debajo de Nyquist.
- 23 presets integrados con ids estables y nombres en español: Plano, Acústico, Aumentar graves, Reducir graves, Clásica, Dance, Profundo, Electrónica, Hip-Hop, Jazz, Noche, Latina, Sonoridad, Lounge, Piano, Pop, R&B, Rock, Altavoces pequeños, Voz hablada, Aumentar agudos, Reducir agudos, Aumentar voces. Los valores son propios de Openfy (todos dentro de ±6 dB) y los fija el fixture.
- Presets propios: máximo 12, nombre de 1 a 40 caracteres (se recorta y se limita), sin ids duplicados ni ids reservados (`manual` o ids integrados). `manual` es el id reservado para ediciones manuales sin guardar como preset.
- `sanitizeAudioEffects` nunca lanza: bandas con longitud incorrecta → planas; valores no finitos → 0; un `presetId` desconocido pasa a `flat`.

### Ajustar volumen (`shared/utils/loudness.ts`)

- Objetivo `TARGET_LUFS = −16`. Ganancia = objetivo − volumen integrado.
- Techo de pico real −1 dBTP, que solo limita el refuerzo: `ganancia = mín(ganancia, máx(0, −1 − pico))`. Una pista fuerte con el pico alto se sigue atenuando hasta el objetivo; el limitador cubre los picos que queden.
- Refuerzo máximo +6 dB. Si el pico real se desconoce (YouTube), nunca se refuerza (`ganancia = mín(ganancia, 0)`).
- Sin datos o datos no finitos: ganancia 0 dB. Redondeo a 0,01 dB con la semántica de `Math.round` de JavaScript (las mitades suben hacia +∞, también las negativas).
- Limitador: umbral −1 dB, ataque 5 ms, relajación 100 ms.
- ReplayGain: LUFS = −18 − ganancia de pista; pico en dB = 20·log10(pico lineal).
- YouTube: LUFS = `YOUTUBE_REFERENCE_LUFS` + `loudnessDb`, con referencia de −14 LUFS. Se contrastó el 27 de noviembre de 2026 con mediciones `ebur128` de FFmpeg en 12 canciones de géneros y épocas distintas: el desfase medio fue de −14,03 LU, con una desviación de 0,03 LU. YouTube no informa el pico verdadero, y varias pistas pasan de 0 dBFS, así que con YouTube la normalización solo baja el volumen.

## Contrato y pruebas

`tests/fixtures/audio-effects-contract.json` es la fuente de verdad: bandas, Q, presets completos, coeficientes (tolerancia 1e-9), respuestas en magnitud de ajustes completos con preamp (tolerancia 1e-6 dB), casos de saneamiento (incluidos recortes de nombre al estilo de `trim()` de JavaScript, sin partir pares sustitutos) y casos de normalización (incluidas mitades negativas). Lo carga hoy Vitest (`tests/unit/audio-effects-contract.test.ts`) y lo cargarán después xUnit (`desktop/Openfy.Tests`) y JUnit (`android/app/src/test`). Los valores esperados se generaron con una implementación independiente de la fórmula en coma flotante de 64 bits. Además la prueba comprueba desde primeros principios que un filtro *peaking* iguala su ganancia en su frecuencia central, que un *low shelf* se acerca a su ganancia en 1 Hz y a 0 dB en 20 kHz, y que un filtro de 0 dB es la identidad.

## Almacenamiento por cliente

- **PWA:** tabla `snapshots` de Dexie con la clave `audio-effects`.
- **Windows:** `DesktopSettings`.
- **Android:** DataStore para los ajustes y Room para los presets propios.

## Cambios de servidor (F1)

- Migración 7 de SQLite: columnas `tracks.loudness_lufs`, `true_peak_db` y `loudness_scanned` (0 pendiente, 1 medida, 2 sin medición posible).
- Trabajo del worker de fondo (cola de un solo vuelo) que mide con FFmpeg `ebur128`: va después de importaciones, conversiones y el escaneo de géneros (`server/utils/loudness-scan.ts`). Se interrumpe y se vuelve a encolar mientras algún cliente reporta reproducción, no cuenta como trabajo ocupado para las actualizaciones y, ante un fallo inesperado (binario ausente, tiempo agotado, salida distinta de 0), deja la pista pendiente y espera 10 minutos en memoria. Solo un archivo silencioso o un original ausente quedan como `loudness_scanned = 2`.
- `Track.loudness` (`integrated`, `truePeak`) se expone en la biblioteca solo cuando hay medición.
- Endpoint `GET /api/music/youtube/[videoId]/loudness` con el volumen de la pista de YouTube (`loudnessDb`, del formato elegido o de la configuración del reproductor), con caché en memoria.

## Fuera de alcance

- Ecualizador paramétrico (frecuencia, Q y tipo editables).
- Modo álbum de normalización.
- Sincronización de ajustes entre dispositivos.
- Presets por canción.
- *Crossfade* y reproducción sin pausas (*gapless*).

## Comprobaciones manuales pendientes

- Reproducción en iPhone físico con la pantalla bloqueada (Web Audio con la PWA en segundo plano).
- Sonido real en Android: el contrato se verifica con JUnit, pero la equivalencia audible con la web requiere escucha en dispositivo.
