# Importar exportación de Spotify en web y escritorio

Fecha: 2026-12-10 · Estado: propuesta, pendiente de aprobación del dueño.

## Contexto

Android importa el zip de «Descarga tus datos» de Spotify (`android/.../spotify/SpotifyExport.kt`, `SpotifyImportWorker.kt`, `SpotifyImportScreen.kt`). Lo hace todo en el teléfono: lee `YourLibrary.json` y `PlaylistN.json`, busca cada canción en YouTube Music con `matchSpotifyTrack` (`server/utils/music-spotify-match.ts`, que ya es compartido) y guarda canciones, favoritos y listas en Room.

Web y escritorio no tienen nada equivalente. `POST /api/imports` rechaza el zip con 415. La prueba de Muse (2026-12-10, `output/colorful-qa/spotify-import/`) confirmó que el zip real del dueño es compatible con el lector de Android: unas 2.881 canciones únicas y 15 listas.

## Decisiones propuestas (a confirmar)

1. **El trabajo corre en el servidor**, no en el navegador. Así lo comparten la PWA y la app de Windows, y sigue avanzando con la pestaña cerrada o el iPhone bloqueado.
2. **Sin cambio de esquema SQLite.** El estado del trabajo (canciones pendientes, coincidencias, revisión) se guarda en un JSON dentro del directorio de datos (`spotify-import/<id>.json`). Las canciones y listas se escriben con las mismas funciones que usan `music/saved.put.ts` y `playlists/*`. Evita el bump de `user_version` y los cinco archivos que exige.
3. **Un solo trabajo a la vez.** Va a la cola de `server/utils/workers.ts` después de las importaciones locales. Se pausa mientras hay reproducción activa, igual que las conversiones, para no competir con el stream de YouTube.
4. **Igual que en Android:** favoritos para `YourLibrary`, listas con sufijo « (Spotify)» si el nombre choca, se descartan episodios y pistas locales, mismos límites del zip (50 MB/entrada, 200 MB total, 1024 entradas) y revisión manual de `review`/`missing`.
5. **El contrato del lector de Android se fija con un fixture** `tests/fixtures/spotify-export-contract.json` (zips sintéticos pequeños → resultado esperado) que cargan Vitest y el test JVM de Android. Así los dos lectores no se separan.

## Fases y reparto

Gemini y GPT terra no están disponibles (decisión del dueño, 2026-12-10). Muse Ember 1.1 hace lecturas y cambios menores con lista exacta, Haiku el resto, y un subagente Opus la lógica avanzada (lector del zip, trabajo en lote y Windows).

| # | Pieza | Archivos | Agente |
|---|---|---|---|
| 0 | Resumen exacto de `SpotifyExport.kt` y `SpotifyImportWorker.kt`: formatos, límites, deduplicación, espaciado/reintentos, códigos de error | solo lectura | Muse Ember 1.1 |
| 1 | Contrato: tipos en `shared/types/spotify-import.ts` (trabajo, estado, ítem, candidata) y rutas HTTP | `shared/types/` | Orquestador |
| 2 | Lector del zip en TS (zip seguro con los mismos límites) + fixture + Vitest | `server/utils/spotify-export.ts`, `tests/fixtures/spotify-export-contract.json`, `tests/unit/spotify-export.test.ts` | Opus (subagente) |
| 3 | Trabajo en segundo plano: estado en JSON, matching en lote con espaciado y reintentos, escritura de canciones/favoritos/listas, pausa por reproducción, `libraryChanged` | `server/utils/spotify-import.ts`, hook en `workers.ts` | Opus (subagente) |
| 4 | API: `POST /api/spotify-import` (sube el zip → vista previa: cuántas canciones y listas), `POST /api/spotify-import/[id]/start`, `GET /api/spotify-import/[id]` (progreso), `POST /api/spotify-import/[id]/resolve` (elegir candidata u omitir), `DELETE` (cancelar) | `server/api/spotify-import/**` | Haiku |
| 5 | PWA: entrada en Ajustes → «Importar de Spotify», vista con subida, vista previa, progreso y revisión; textos en `shared/locales/*` | `app/components/SpotifyImport*.vue`, `app/stores/spotify-import.ts` | Haiku (vista y store) |
| 6 | Windows: sección en Ajustes con selector de archivo, progreso y revisión, sobre la misma API | `desktop/Openfy.Windows/Views/MainWindow.SpotifyImport.cs`, `MainViewModel`, `Openfy.Core` cliente HTTP | Opus (subagente) |
| 7 | Test JVM de Android que carga el mismo fixture | `android/app/src/test/.../SpotifyExportContractTest.kt` | Haiku |
| 8 | E2E Playwright con zip sintético y búsqueda de YouTube simulada en `tests/helpers/server.mjs` | `tests/e2e/spotify-import.spec.ts` | Haiku |
| 9 | Docs (`docs/system/spotify-import.md`) y «Novedades» con bump de versión | `docs/`, `shared/release-notes.json`, `package.json` | Muse Ember 1.1 |
| 10 | Revisión en frío y QA de uso en la app instalada, con biblioteca **aislada** (`--data-dir`) y el zip real | — | Opus + Haiku |

Las fases 2–4 van en serie. Las fases 5, 6 y 7 pueden ir en paralelo cuando la API esté fijada, porque tocan archivos distintos.

## Riesgos

- **Límites de YouTube:** unas 2.900 búsquedas pueden provocar bloqueos. Hay que usar el mismo espaciado que Android, reintentos con espera creciente y reanudar desde el JSON si se reinicia el servidor.
- **Seguridad:** el zip viene de fuera. Solo se leen las entradas esperadas, sin escribir rutas del zip en disco (zip-slip) y con los límites aplicados al descomprimir, no al tamaño declarado. Los datos personales de la exportación (pagos, identidad) no se leen ni se registran en logs.
- **Conflicto con el trabajo sin confirmar en `E:\openfy`** (cola/posición en Ajustes): este lote va en un worktree propio, `feat/spotify-import`.

## Verificación

`npm test`, `npm run typecheck`, `npx playwright test tests/e2e/spotify-import.spec.ts`, `dotnet test desktop/Openfy.Tests` y el test JVM de Android. Al final, una importación real del zip del dueño sobre una biblioteca temporal, comparando con lo que da Android: número de coincidencias, de casos en revisión y de listas.
