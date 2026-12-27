# AutoMix, entrega 1: sin silencios, a ritmo y sin cambiar el tono

Fecha: 24-12-2026. Estado: aprobado por el dueño el 24-12-2026. Plan: [servidor y Windows](../plans/2026-12-24-automix-fundamentos-windows.md).
Plataformas: servidor, Web/PWA, Windows, Android e iOS.
Continúa [el plan de paridad del 13-12-2026](2026-12-13-automix-paridad-apple-spotify.md) y sustituye el orden de sus fases 2 y 3: primero lo que se describe aquí, después los estilos vistosos.

## 1. Qué pide el dueño y por qué

Quiere que AutoMix impacte, y hoy hay dos cosas que le molestan:

- En el iPhone, a veces la mezcla ocurre en los últimos segundos, cuando la canción que sale ya no se oye. «No tiene mucho sentido».
- En Windows, a veces la mezcla suena «bien raro».

Eligió arreglar primero los silencios, el ritmo y el tono, y dejar los estilos para una segunda entrega con audios de antes y después.

Interpretación nuestra, comunicada y no corregida: prefiere que una mezcla nunca suene rara, aunque a veces sea menos vistosa. Ante la duda, fundido limpio.

## 2. Qué falla hoy

Mediciones del 24-12-2026 con canciones sintéticas de tempo y final conocidos. No se usó la biblioteca personal.

| Fallo | Medición | Causa |
|---|---|---|
| Mezcla en silencio | Una canción que se apaga en 20 s, sin análisis: 4 s casi en silencio (por debajo de −20 dB) y 0 s en que se oigan las dos | Sin análisis, el plan cuenta desde el final del archivo. Pasa también con la duración inteligente apagada |
| Falta el análisis | — | En streaming solo se analiza la canción siguiente, así que la primera nunca lo tiene. En iPhone y Android no se analiza con datos móviles, salvo que se active |
| Doble apagado | Aun con análisis, en ese final solo se oyen las dos 1,8 s de 4 s | La mezcla empieza a −13 dB y baja una canción que ya está bajando |
| Golpes descuadrados | 18 de 22 mezclas al ritmo con más de 30 ms de error, máximo 161 ms | El BPM se redondea a 0,1 y la fase se mide en un tramo y se extrapola hasta el final |
| Compases descuadrados | En las 22, el «1» de una canción cayó en el 2, 3 o 4 de la otra | Solo se conoce el pulso, no el primer tiempo del compás |
| Tono en Windows | Hasta 1,33 semitonos, y 8 s para volver | El mezclador cambia la velocidad por remuestreo |

No se sabe cuál de los fallos oyó el dueño en Windows: los registros no guardan nada de las mezclas.

## 3. Objetivos y límites

**Se considera terminado cuando:**

1. Ninguna mezcla empieza con la saliente más de 6 dB por debajo de su nivel normal, si hay análisis. Las dos se oyen al menos el 60 % de la mezcla.
2. Sin análisis, no hay más de 2 s seguidos casi en silencio entre canciones cuando la saliente se apaga.
3. En una mezcla al ritmo, los golpes coinciden con menos de 20 ms de error en Windows y el «1» cae sobre el «1». En las demás plataformas se mide el error real y se documenta.
4. En Windows el tono se mueve menos de 5 centésimas de semitono durante la mezcla y la vuelta al tempo.
5. Cada mezcla deja una línea en el diagnóstico con lo que se decidió y por qué.

**Fuera de esta entrega:** filtros, ecos, cortes y demás estilos; detección de voces; salida por frases; mezclas de 8 o 16 compases elegidas por estructura; separación de instrumentos; editor de uniones.

**Lo que no debe pasar:** cortar un estribillo final, mezclar al ritmo con dudas, gastar datos móviles sin permiso, ni escribir en disco audio de streaming.

## 4. Formas de hacerlo

| Opción | A favor | En contra |
|---|---|---|
| **Arreglar primero, estilos después (elegida por el dueño)** | Quita pronto lo que molesta. Los estilos necesitan esta base | El efecto «wow» llega más tarde |
| Todo junto | Un solo cambio, más llamativo | Los fallos actuales duran más y es más difícil de probar |
| Separar voz y batería desde ya | Lo más espectacular | Pesa demasiado para el teléfono y no corrige estos fallos |

## 5. Diseño

### 5.1 Análisis v4: dos rejillas y el final audible

En lugar de una rejilla para toda la canción, se miden dos con los 45 s del principio y los 45 s del final, que es donde se mezcla. Así no se extrapola y sirve igual para archivos y para streaming, que ya lee esos dos tramos.

Campos nuevos de `TrackMixAnalysis`, todos opcionales:

| Campo | Significado |
|---|---|
| `introBpm`, `outroBpm` | Tempo de cada tramo, con precisión de 0,01 |
| `introDownbeatMs`, `outroDownbeatMs` | Un primer tiempo de compás dentro de cada tramo, en tiempo de la canción |
| `introGridConfidence`, `outroGridConfidence` | De 0 a 1. Combina la fuerza del pulso y la ventaja del primer tiempo sobre los otros tres |
| `audibleEndMs` | Último instante en que el nivel suavizado a 1 s supera −15 dB respecto al nivel normal de la canción |

- **Tempo y fase:** búsqueda conjunta alrededor del BPM actual, maximizando los ataques que caen en la rejilla. El prototipo dejó el error en 2–5 ms en 7 canciones sintéticas y en 21 ms al principio de una con tempo variable. El analizador actual llegaba a 165 ms en un conjunto parecido.
- **Primer tiempo:** cambio de armonía entre pulsos seguidos más acento de graves, acumulados cada 4 pulsos. El prototipo acertó en las 8. Las canciones reales serán más difíciles, y por eso existe la confianza.
- **Solo compás de 4/4.** Un vals debe quedar con confianza baja y mezclarse sin ritmo.
- `bpm`, `beatOffsetMs` y `camelot` se conservan para el aleatorio inteligente y la interfaz.
- `MIX_ANALYZER_VERSION` pasa a 4. La biblioteca se vuelve a analizar en segundo plano. Mientras tanto, una canción con análisis v3 se mezcla con fundido limpio, no al ritmo.

Gemelos: `server/utils/mix-scan.ts`, `MixScan.kt` y `MixScan.swift`.

### 5.2 Reglas del plan (contrato v3)

Se aplican igual en `mix-analysis.ts`, `MixAnalysis.cs`, `MixAnalysis.kt` y `MixAnalysis.swift`.

1. **Final musical.** Es `audibleEndMs`; si falta, `outroStartMs`; si falta, el final del archivo. La mezcla termina ahí como muy tarde, también con duración fija y en Fundido.
2. **Finales que se apagan.** Si entre `outroFadeStartMs` y el final musical hay más de 2 s, la mezcla empieza en `outroFadeStartMs` o antes. La saliente mantiene su volumen durante la primera mitad, porque la grabación ya baja sola, y se retira en la segunda.
3. **Mezcla al ritmo** solo si se cumple todo:
   - las dos confianzas de rejilla que intervienen (final de la saliente, inicio de la entrante) llegan al mínimo;
   - los tempos de esos dos tramos difieren un 8 % como mucho, contando mitad y doble;
   - la compatibilidad es de 0,65 o más, como hoy.
4. **Compás con compás.** La salida empieza en un «1» y la entrada también. La duración es de 2, 4 u 8 compases, la que más se acerque a la duración calculada. El mínimo de 2 evita las mezclas de 1–2 s de hoy.
5. **Tope de recorte.** Ajustar al compás adelanta la salida un compás como máximo respecto a la regla 2. La mezcla se alarga lo
   mismo que se adelanta, para llegar siempre al final audible, y la saliente mantiene su nivel solo durante lo añadido (la mitad si ya venía apagándose):
   sin eso se perdía la última palabra (comprobado con una canción real del dueño).
6. **Si algo no llega,** fundido con cambio de graves, sin tocar el tempo. Desde el 25 de diciembre de 2026 dura 4 s como máximo y termina en el final musical, sin aplicar la regla 2: con tempos distintos, un cruce de 19 s hacía chocar las baterías.
7. Siguen igual los álbumes en orden, los empalmes sin hueco y los topes por canción corta.

El mínimo de confianza se fija con un conjunto de canciones sintéticas y de uso libre, eligiendo el valor que no deje pasar ningún compás equivocado de ese conjunto.

### 5.3 Que casi siempre haya análisis

- **Canción actual:** si suena una canción sin análisis, se analiza antes que la siguiente, en las cuatro plataformas y con los permisos de red actuales.
- **Datos móviles:** el ajuste sigue apagado por defecto. No se cambia sin que el dueño lo pida.

### 5.4 Vigilante de final, cuando no hay análisis

Regla pura y compartida, con su grupo en el fixture:

- Compara el nivel de la canción cada 100 ms con su nivel normal hasta ese momento.
- Actúa solo en los últimos 30 s de una canción de más de 60 s.
- Si el nivel suavizado baja de −12 dB durante 1 s, empieza un fundido de 3 s sin tocar el tempo.
- La siguiente canción se prepara 35 s antes del final cuando falta el análisis, para que esté lista.

Es una red de seguridad: evita el silencio, no hace una mezcla bonita. Un pasaje casi mudo de más de 1 s justo antes de un golpe final podría activarlo. Se acepta porque solo ocurre sin análisis.

Dónde se mide el nivel: mezclador en Windows, `EffectsAudioProcessor` en Android, `AudioEffectsTap` en iOS y un analizador por reproductor en la web. En la web, si Web Audio no está activo, se conserva el comportamiento actual.

### 5.5 Tono intacto en Windows

- `DeckChannel` estira el tiempo sin cambiar el tono, con un algoritmo propio en C# de la familia WSOLA. El audio avanza sin tocarse y, solo cuando la diferencia con el reloj llega a 6–12 ms, se hace un empalme de 10 ms en el punto de mayor parecido.
- A velocidad 1,0 la señal pasa sin cambios, muestra a muestra.
- No reserva memoria ni usa bloqueos en el hilo de audio, como exige hoy `MixTransitionTests`.
- El reloj de la canción (`ConsumedSourceSeconds`) sigue siendo exacto, porque de él dependen las letras, el progreso y el disparo de la siguiente mezcla.
- Se descarta una DLL nativa (Signalsmith Stretch, MIT) porque añade otra compilación al empaquetado para un ajuste de ±8 % como máximo. Queda como alternativa si la escucha no convence.

### 5.6 Precisión en web y Android

Son dos reproductores independientes, así que arrancar a tiempo no basta:

- Tras arrancar la entrante se mide el desfase real entre las dos posiciones.
- Si supera 15 ms, se corrige con un cambio de velocidad de hasta un 2 % durante el primer cuarto de la mezcla, mientras la entrante aún suena baja.
- Si al terminar ese cuarto sigue por encima de 40 ms, la mezcla se acorta a un fundido rápido.
- En la web con la página oculta se mantiene la regla actual: sin mezcla al ritmo.

iOS conserva su arranque con el reloj del sistema y su regreso al tempo en un paso.

### 5.7 Diagnóstico

Cada mezcla registra: tipo, duración, motivo («ritmo», «tempo distinto», «confianza baja», «sin análisis», «vigilante»), confianzas, tempos, desfase medido y nivel de la saliente al empezar. Usa los identificadores que ya se registran, sin títulos ni direcciones. Un fallo al registrar no afecta a la reproducción.

- Windows: operación `mix.transition` en `native.jsonl`.
- iOS: etiqueta `Mixup` del registro actual.
- Android y web: el registro que ya usa cada una; si no hay uno persistente, la consola.

### 5.8 Datos guardados

- **Servidor:** esquema 13, con las 7 columnas nuevas y las canciones marcadas para reanálisis.
- **Android:** Room 9. **iOS:** migración v8.
- Las versiones 12, 8 y v7 son de la rama `worktree-album-guardado`. Esta entrega parte de `dev` con esa rama ya integrada. Si se retrasa, se renumera antes de integrar.
- Se actualizan los topes de esquema en `package-desktop.ps1`, `update-maintenance.ts`, `desktop-bridge.ts` y `Transaction.cs`.

## 6. Cómo se comprueba

- **Contrato:** `mix-contract.json` con casos de final seco, apagado corto y largo, silencio final, vals, tempo variable, mitad y doble tempo, y análisis v3. Lo cargan Vitest, xUnit, Android e iOS.
- **Análisis:** un fixture nuevo describe canciones sintéticas que cada plataforma genera en sus pruebas. Los tres analizadores deben coincidir en el «1» y quedar a menos de 10 ms de la rejilla real.
- **Mezcla completa:** `npm run test:mix` renderiza la mezcla y mide el error de golpes, el compás, el tono y los segundos en que se oyen las dos canciones.
- **Windows:** `Openfy.Audio.Tests` comprueba tono, paso exacto a 1,0, reloj y ausencia de reservas de memoria.
- **iOS:** pruebas en GitHub Actions. Lo que se oye en un iPhone físico lo confirma el dueño.
- **Escucha:** archivos de audio de antes y después para el dueño, con música de uso libre o con las canciones que él elija.

## 7. Orden de trabajo

1. Contrato, analizador del servidor y pruebas de mezcla renderizada.
2. Windows: tono, compás, vigilante y registro. Audios para el dueño antes de seguir.
3. Web, Android e iOS con las mismas reglas.
4. Documentación (`mixup-automix.md`, `platform-parity.md` y las páginas de cada plataforma) y Novedades.

No se publica hasta que las cuatro plataformas cumplan las reglas o quede escrito cuál falta.

## 8. Decisiones nuestras que el dueño puede cambiar

- Datos móviles sigue apagado por defecto.
- Sin compás fiable no hay mezcla al ritmo, aunque eso reduzca cuántas hay.
- Mezclas al ritmo de 2, 4 u 8 compases.
- El vigilante actúa en los últimos 30 s, a −12 dB.
- WSOLA propio en Windows en lugar de una DLL.
