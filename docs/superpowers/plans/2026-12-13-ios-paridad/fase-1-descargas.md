# Fase 1 · Descargas completas en iOS

> **Agente:** GPT gpt-6.3-astra medium | **Worktree:** `C:/Users/lelie/.codex/worktrees/openfy-ios-1/openfy` | **Rama:** `codex/ios-paridad-f1` | **Respaldo:** Gemini Neon medium

Antes de empezar, aplica las reglas comunes de [README.md](README.md).

## Dependencias
Ninguna dentro de la ola: es la ola 1, en paralelo e independiente de las fases 0, 2 y 3a, sin esperar a ninguna de ellas. El título «Más reproducidas» que deja esta fase lo consume el arnés de la fase 2 tras combinar la ola 1 (ver su encargo). `DetailView.swift` no es de esta fase: lo que falte ahí (Mantener descargado del álbum remoto, ⋯ de artista con «Descargar populares») lo hace la fase 4 en la ola 2, que es quien extrae sus páginas.

## Alcance de escritura
`ios/Openfy/Downloads/DownloadManager.swift`, `ios/Openfy/Library/CollectionRules.swift`, `ios/Openfy/Library/LibraryRepository.swift` (solo lo necesario para «mantener descargada»), `ios/Openfy/UI/DownloadsView.swift`, `ios/Openfy/UI/LibraryView.swift` (`FavoritesView`, `LocalCollectionView`, el puente de «mantener descargada» ~:933-955, la agrupación de artistas y la visibilidad interna de abajo), `ios/Openfy/Library/LibraryQuery.swift` (agrupación), nuevos `ios/Openfy/UI/FavoritesView.swift` y `ios/Openfy/UI/LocalCollectionView.swift`, `ios/Openfy/App/OpenfyApp.swift` (solo la inyección de abajo), `ios/Openfy/UI/PlaylistDetailView.swift` (solo si reutilizas su lógica de lote), `ios/Openfy/UI/MostPlayedView.swift` (fila de acciones y título), `ios/OpenfyTests/`. **No toques `DetailView.swift`**; deja descrito en el mensaje final qué falta allí (Mantener descargado del álbum remoto, ⋯ de artista con «Descargar populares») para la fase 4.

## Reorganización previa
Antes de los cambios, mueve `FavoritesView` y `LocalCollectionView` de `LibraryView.swift` a archivos propios (`ios/Openfy/UI/FavoritesView.swift` y `ios/Openfy/UI/LocalCollectionView.swift`) sin cambiar su comportamiento. Así las fases 3b y 4 no comparten el archivo de `LibraryView.swift` entre sí.
- **Visibilidad interna:** en `LibraryView.swift`, `LibrarySongRow` (~:860) y `LibraryPlaybackActions` (~:883) son hoy `private struct`, ligados a ese archivo. Cambia solo su visibilidad a interna (quita `private`, sin hacerlas públicas) para que las vistas extraídas las reutilicen desde sus archivos propios; no copies sus cuerpos en `FavoritesView` ni en `LocalCollectionView`.
- **Inyección:** `ios/Openfy/App/OpenfyApp.swift` entra en el alcance solo para la inyección: `AppServices` es el único lugar que construye los servicios y el único cableado `library.keepDownloadedEnqueuer` → `DownloadManager`, y la raíz inyecta una sola vez los `environmentObject` que consumen las vistas extraídas (`library`, `downloads`, `playback`, `recents`). Las vistas nuevas no construyen servicios ni duplican el puente de «mantener descargada». Si la extracción no exige cambio ahí, déjalo intacto y dilo en el mensaje final.

## Estado actual (de `output/ios-parity/inventory/ios.md` §4)
- Playlist: botón de lote (`PlaylistDetailView.swift:285-298`, filtro :52-58, confirmación >10 :328-337, encolado :339-343) y «Mantener descargada» (:160-168, :345-387; puente `LibraryView.swift:933-955`).
- Favoritas (`LibraryView.swift:1132-1169`): solo Reproducir/Aleatorio. **No hay descarga** (confirmado en el iPhone: `output/ios-parity/video2/capturas/14.png`, 517 canciones).
- `LocalCollectionView` (`LibraryView.swift:1025-1129`): sin descarga.
- `DownloadsView`: gestión por ítem; sin acciones globales ni colecciones mantenidas.

## Requisitos (paridad con Windows `MainViewModel.Downloads.cs` y Android `DetailScreen.kt`)
1. **Favoritas:** botón de descarga en su cabecera (mismo estilo y comportamiento que el de la playlist: solo canciones con `videoId`, no locales ni ya listas/en cola; confirmación si son más de 10) y opción «Mantener descargadas» (persistente; al marcar una nueva favorita se encola su descarga; al desactivar no se borra nada). Reutiliza la lógica de playlist extrayéndola a una función común en `CollectionRules`/`DownloadManager` en lugar de copiarla.
2. **Colecciones locales (álbum/artista de Biblioteca):** botón de descarga de lo que falte (solo YouTube).
3. **Más reproducidas** (`MostPlayedView`): fila de acciones Aleatorio · Descargar · Reproducir sobre la lista del periodo elegido (como `android-shots/16-mas-reproducidas.png`), y título «Más reproducidas» (hoy dice «Más escuchadas» y Biblioteca «Más reproducidas»).
4. **Pestaña Descargas:** cabecera con «n canciones · tamaño», acciones «Pausar todo», «Reanudar todo» y «Reintentar fallidas» (solo cuando aplican), y sección «Se mantienen descargadas» con las colecciones activas (Favoritas y playlists) y «Dejar de actualizar» en cada una.
5. **Artistas duplicados por mayúsculas** en Biblioteca → Artistas («Cartel De Santa» / «CARTEL DE SANTA», `video2/v3-21-34/`): agrupa sin distinguir mayúsculas ni acentos (`folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)`) y muestra el nombre más frecuente del grupo. Prueba unitaria.
6. Textos en español: «Descargar», «Mantener descargadas», «Dejar de actualizar», «Pausar todo», «Reanudar todo», «Reintentar fallidas», «¿Descargar N canciones?».
7. Accesibilidad: etiquetas de VoiceOver en cada botón; objetivos táctiles de 44 pt.

## Verificación
Pruebas en `ios/OpenfyTests/`: regla de mantener descargadas las favoritas (marcar una nueva → se encola; local o sin `videoId` → no), selección del lote (excluye listas/en cola/locales), y acciones globales de la cola de descargas. La visibilidad interna de `LibrarySongRow` y `LibraryPlaybackActions` la prueba la propia compilación en Xcode de la CI: los archivos extraídos las usan sin copiarlas; y el texto de Biblioteca pasa a decir «Más reproducidas» en todas partes (el selector de capturas de la fase 2 busca ese texto exacto tras combinar la ola 1).

## Hecho cuando
- Favoritas, colecciones locales y Más reproducidas se pueden descargar; Favoritas se puede «Mantener descargadas».
- La pestaña Descargas tiene resumen, acciones globales y colecciones mantenidas.
- Pruebas en verde en la CI de iOS que lanza el orquestador en la rama de la fase, entregada al terminar (commit del orquestador); se combina con su ola en el orden de integración.
- El dueño descarga sus 517 favoritas en el iPhone y las reproduce sin conexión.
