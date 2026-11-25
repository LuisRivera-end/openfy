# Sincronización por palabra con LRCLIB (`lyricsfile`) en Android — Plan de implementación (Fase 2)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Llevar a la app nativa de Android (`android/`) la misma sincronización por palabra desde `lyricsfile` YAML de LRCLIB, soporte para `LyricsWord.end`, actualización automática al recuperar conectividad y recacheo en Room que ya se implementaron en backend, Web/PWA y Windows en la Fase 1.

**Architecture:** `LyricsRepository.kt` consulta `https://lrclib.net/api/get` directamente (sin pasar por el servidor Node), por lo que necesita un parser estricto de *Lyricsfile 1.0*, validación compartida con `tests/fixtures/lyrics-contract.json` (`lyricsfile`, `parse`, `active`), un campo `format` en la entidad Room `LyricsRow` (migración aditiva `v2 → v3`) para distinguir caché legado de `format = 3`, un observador `ConnectivityManager.NetworkCallback` con cancelación limpia en `OpenfyViewModel.kt`, y paridad visual palabra por palabra en `FullPlayer.kt` (`LyricVerse`).

**Tech Stack:** Kotlin (JVM 17), Jetpack Compose, Room (`2.8.4`, KSP + `exportSchema = true`), OkHttp, `kotlinx.serialization-json`, Snakeyaml Engine / parser YAML ligero en JVM, JUnit 4, Gradle.

**Prerrequisito completado (Fase 1):** Contrato `tests/fixtures/lyrics-contract.json` (`word.end` + bloque `lyricsfile`), `LYRICS_FORMAT = 3`, backend/PWA/Windows actualizados.

## Restricciones globales

- Textos de UI en español; código, docstrings y comentarios en inglés.
- Mantener compatibilidad estricta con el contrato compartido `tests/fixtures/lyrics-contract.json` (`parse`, `lyricsfile`, `active`, `lines`).
- Sin pérdida de datos de usuario al migrar Room (`LibraryDatabase` `v2 → v3`, generando `android/app/schemas/app.openfy.android.data.LibraryDatabase/3.json`).
- Cero peticiones innecesarias: una sola llamada a `GET /api/get`, respetar cooldowns en fallos/429/503, nunca reconsultar descargas útiles ya en `format = 3`, y mantener acceso 100 % offline cuando no hay red.
- Cero fugas de memoria o callbacks: cualquier `ConnectivityManager.NetworkCallback` debe registrarse de forma acotada y desregistrarse en `onCleared()` / `DisposableEffect`.
- Seguir [docs/platforms/android/android-emulators.md](../../platforms/android/android-emulators.md) si se ejecutan pruebas instrumentadas en emulador (`D:\SDK`).

---

## Decisiones técnicas clave

1. **Parser YAML seguro en Android (`org.snakeyaml:snakeyaml-engine`):**
   - Añadir `snakeyaml-engine` (Java puro, sin reflexión ni dependencias Android externas, ~300 KB en R8/minify) en `android/gradle/libs.versions.toml` y `android/app/build.gradle.kts`, configurado con:
     - `LoadSettings`: `setAllowDuplicateKeys(false)`, `setMaxAliasesForCollections(0)`, `setAllowRecursiveKeys(false)`, `setCodePointLimit(1_000_000)`.
   - Alternativa sin dependencia: si se prefiere cero dependencias nuevas, también puede evaluarse un parser restringido al subconjunto Lyricsfile 1.0, pero `snakeyaml-engine` garantiza soporte completo para comillas simples/dobles escapadas, bloques literales (`plain: |`) y rechaza alias/claves duplicadas con pruebas unitarias idénticas a `yaml` de Fase 1.
2. **Migración Room `v2 → v3`:**
   - Añadir `@ColumnInfo(defaultValue = "2") val format: Int = 2` a `LyricsRow` en `LibraryDatabase.kt` y `MIGRATION_2_3`:
     ```sql
     ALTER TABLE lyrics ADD COLUMN format INTEGER NOT NULL DEFAULT 2
     ```
   - Todas las letras previas heredan `format = 2` automáticamente sin perder su texto ni su estado offline.
3. **Regla de red, recacheo y fallback:**
   - Si `previous != null` y está en caché:
     - Sin red (`!hasInternet()`): devolver `previous` sin error (salvo si era `"error"`).
     - Con red y `previous.format == LYRICS_FORMAT && previous.status != "not_found"`: devolver `previous` si no ha caducado o si `song.offlineReady` (cero peticiones innecesarias).
     - Con red y (`previous.format < LYRICS_FORMAT || expired || refresh`): consultar LRCLIB una vez; si falla por red/503/429, conservar `previous` útil sin degradar ni sobreescribir `format = 2`; si LRCLIB devuelve 404 sobre una letra previa útil de descarga, conservar texto/líneas previas y estampar `format = 3`.
   - En `FullPlayer.kt` (`PlayerLyrics`): el botón **«Reintentar»** se muestra únicamente cuando `lyrics.status == "error" || lyrics.status == "not_found"` (ya vigente en líneas 359–361) y desaparece automáticamente cuando la auto-actualización resuelve la letra.

---

### Task 1: Modelo, contrato `activeLyricsWord` y parser `Lyricsfile` en Kotlin

**Files:**
- Modify: `android/gradle/libs.versions.toml`
- Modify: `android/app/build.gradle.kts`
- Modify: `android/app/src/main/java/app/openfy/android/lyrics/LyricsRepository.kt`
- Modify: `android/app/src/test/java/app/openfy/android/ContractTests.kt`

- [x] **Step 1: Ampliar modelos y contrato compartido**
  - En `LyricsRepository.kt`:
    - `const val LYRICS_FORMAT = 3`
    - `@Serializable data class LyricsWord(val time: Double, val text: String, val end: Double? = null)`
    - Añadir función pura `activeLyricsWord(line: LyricsLine?, nextTime: Double?, position: Double): Pair<Int, Float>?` gemela de `shared/utils/lyrics.ts` y `Openfy.Core.RenderPolicy.ActiveLyricsWord` (usando `word.end` acotado por `nextStart`, `line.end`, `nextTime` o `start + 1`).
- [x] **Step 2: Implementar `Lyricsfile.parse(yaml: String)` y validación `checkWordTiming`**
  - Configurar `LoadSettings` con límite de 1.000.000 caracteres, `allowDuplicateKeys = false`, `maxAliasesForCollections = 0`, `allowRecursiveKeys = false`, documento único y raíz `Map`.
  - Exigir `version == "1.0"` exacto y `metadata` como `Map`.
  - Si `metadata["instrumental"] == true`, devolver resultado instrumental vacío.
  - Normalizar fragmentos `words` de cada línea con la misma regla de `wordLine` (`trimStart` en primera palabra, `trimEnd` en última, verificación de concatenación normalizada contra `line.text`, preservación de `word.end` y `line.end`).
  - Ejecutar `checkWordTiming(lines, allowLineEndOverlap = true)` permitiendo solapamientos legítimos de `line.end` entre coros (p. ej. *Blinding Lights*), descartando únicamente tiempos decrecientes o palabras que inicien tras el límite de la línea.
- [x] **Step 3: Ampliar `ContractTests.kt`**
  - Verificar bloque `"lyricsfile"` de `tests/fixtures/lyrics-contract.json`.
  - Verificar bloque `"active"` completo (incluyendo `"paused"` con `word.end`) contra `activeLyricsWord`.
  - Añadir pruebas de seguridad YAML (claves duplicadas, alias `&x`/`*x`, tags custom, multi-documento, tamaño excesivo).
- [x] **Step 4: Verificar pruebas JVM**
  - Ejecutar `./gradlew :app:testDebugUnitTest --tests app.openfy.android.ContractTests` y confirmar aprobación.

---

### Task 2: Migración Room `v2 → v3`, `hasWordSync` en `LyricsRepository` y recacheo

**Files:**
- Modify: `android/app/src/main/java/app/openfy/android/data/LibraryDatabase.kt`
- Create/Update: `android/app/schemas/app.openfy.android.data.LibraryDatabase/3.json` (generado por KSP)
- Modify: `android/app/src/main/java/app/openfy/android/lyrics/LyricsRepository.kt`
- Test: `android/app/src/test/java/app/openfy/android/` (nuevo `LyricsRepositoryTest.kt` con `MockWebServer` o fake `Call.Factory`)

- [x] **Step 1: Migrar Room `v2 → v3`**
  - Añadir `val format: Int = 2` a `LyricsRow` en `LibraryDatabase.kt` (`@ColumnInfo(defaultValue = "2")`).
  - Subir `@Database(..., version = 3, exportSchema = true)` y definir `MIGRATION_2_3`.
  - Registrar `MIGRATION_2_3` en el builder de `Room.databaseBuilder(...)` en `OpenfyApplication.kt`.
- [x] **Step 2: Leer `lyricsfile` y `hasWordSync` en `LyricsRepository.resolve`**
  - Comprobar `response["hasWordSync"]?.jsonPrimitive?.booleanOrNull` y `response["lyricsfile"]?.jsonPrimitive?.contentOrNull`.
  - Aplicar la misma precedencia que `server/utils/lrclib.ts`:
    1. Si `instrumental == true` → guardar `instrumental` con `format = LYRICS_FORMAT`.
    2. Parsear `lyricsfile` cuando exista y (`hasWordSync != false || syncedLyrics.isNullOrBlank()`).
    3. Usar `lyricsfile` si aporta `words`; si no, `syncedLyrics` (incluido LRC mejorado) si tiene `words` o líneas; si no, `lyricsfile` por verso; si no, `plainLyrics` / fallback YouTube.
  - Actualizar la regla de caché en `LyricsRepository.resolve(song, refresh)`:
    - Si `previous != null && !refresh`:
      - Si no hay red: devolver `previous` (si `status != "error"`).
      - Si `previous.format == LYRICS_FORMAT && (song.offlineReady || (previous.status != "not_found" && previous.expiresAt > now) || (previous.status == "not_found" && previous.expiresAt > now))`: devolver `previous` sin llamada HTTP.
    - Si `previous?.format != LYRICS_FORMAT` y falla la red o LRCLIB devuelve 404/error: preservar `previous` útil (`status != "not_found" && status != "error"`), estampando `format = LYRICS_FORMAT` solo ante respuesta exitosa sin contenido (404 verificado), nunca ante error de red.
  - Guardar siempre `format = LYRICS_FORMAT` al persistir en `store(...)` y añadir `LyricsRepository.needsRefresh(row, song, now)` para reutilizarla en el ViewModel.

---

### Task 3: Detección de internet sin fugas y renderizado `word.end` en `FullPlayer.kt`

**Files:**
- Modify: `android/app/src/main/java/app/openfy/android/ui/OpenfyViewModel.kt`
- Modify: `android/app/src/main/java/app/openfy/android/ui/FullPlayer.kt`
- Test/QA: `android/app/src/androidTest/java/app/openfy/android/`

- [x] **Step 1: Observador de conectividad en `OpenfyViewModel.kt` (sin fugas ni peticiones redundantes)**
  - Registrar un único `ConnectivityManager.NetworkCallback` en `OpenfyViewModel` usando `registerDefaultNetworkCallback` con `debounce` de 1500 ms en `viewModelScope`.
  - Desregistrar el callback en `onCleared()` (en `try { connectivity.unregisterNetworkCallback(networkCallback) } catch (_: Exception) {}`) y cancelar `networkRefreshJob` y `lyricsJob`.
  - Al detectar `onAvailable` (recuperación real de conectividad tras pérdida o con caché pendiente):
    - Comprobar `val currentRow = lyrics.value` y `val songId = player.value.id`: solo invocar `loadLyrics(refresh = false)` si `songId != null` y `LyricsRepository.needsRefresh(currentRow, song, now)` (evita refrescos cuando la canción actual ya tiene `format == 3` válido).
    - En `loadLyrics`: evitar anular `lyrics.value = null` (spinner) si ya se muestra letra útil de la misma `songId` y se está actualizando en segundo plano (`format < 3`).
- [x] **Step 2: Renderizado palabra por palabra preciso en `FullPlayer.kt`**
  - Actualizar `LyricVerse` para consumir `activeLyricsWord(line, nextLineTime, position.value / 1000.0)` (respetando `word.end`, pausas internas y movimiento reducido).
  - Usar `remember(line, at)` o `Brush.horizontalGradient` / `lerpColor` fluido para evitar crear objetos innecesarios por frame, respetando `LocalMotionUiConfig.current`.
  - Verificar que `TextButton(onClick = { vm.loadLyrics(true) })` sigue visible únicamente cuando `lyrics.status == "error" || lyrics.status == "not_found"` y desaparece al resolverse automáticamente.

---

### Task 4: Verificación completa de Fase 2

- [x] **Pruebas unitarias JVM:**
  ```powershell
  Set-Location android
  .\gradlew :app:testDebugUnitTest
  ```
- [x] **Verificación de migración Room `v2 → v3`:** añadir prueba unitaria o instrumentada de migración sobre `schemas/.../2.json` → `3.json`.
- [x] **Pruebas en emulador Android (`D:\SDK`):**
  - Seguir [docs/platforms/android/android-emulators.md](../../platforms/android/android-emulators.md) para arrancar el emulador, instalar `assembleDebug` y verificar:
    1. Canción con `hasWordSync: true` muestra barrido palabra por palabra usando `word.end` y sin botón «Reintentar».
    2. Desactivar datos/Wi-Fi en canción sin caché muestra error + «Reintentar»; al reactivar red, la letra carga sola y el botón «Reintentar» desaparece.
    3. Canción previamente cacheada con `format = 2` se actualiza a `format = 3` una sola vez al haber internet y no repite consultas al reabrir.
- [x] **Documentar resultados** en [docs/platforms/android/android-validation.md](../../platforms/android/android-validation.md).
