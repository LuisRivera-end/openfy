# Fase 1 · Descargas completas en iOS

> **Agente:** GPT gpt-6.3-astra medium | **Worktree:** `E:/openfy-ios-f1` | **Rama:** `feat/ios-paridad-f1` | **Respaldo:** Gemini Neon medium

Antes de empezar, aplica las reglas comunes de [README.md](README.md).

## Dependencias
Ninguna. Arranca ya. `DetailView.swift` es de la fase 0: lo que falte ahí (Mantener descargado del álbum remoto, ⋯ de artista con «Descargar populares») lo hace la fase 4.

## Alcance de escritura
`ios/Openfy/Downloads/DownloadManager.swift`, `ios/Openfy/Library/CollectionRules.swift`, `ios/Openfy/Library/LibraryRepository.swift` (solo lo necesario para «mantener descargada»), `ios/Openfy/UI/DownloadsView.swift`, `ios/Openfy/UI/LibraryView.swift` (`FavoritesView`, `LocalCollectionView`, el puente de «mantener descargada» ~:933-955 y la agrupación de artistas), `ios/Openfy/Library/LibraryQuery.swift` (agrupación), nuevos `ios/Openfy/UI/FavoritesView.swift` y `ios/Openfy/UI/LocalCollectionView.swift`, `ios/Openfy/UI/PlaylistDetailView.swift` (solo si reutilizas su lógica de lote), `ios/Openfy/UI/MostPlayedView.swift` (fila de acciones y título), `ios/OpenfyTests/`. **No toques `DetailView.swift`** (lo tiene la fase 0); deja descrito en el mensaje final qué falta allí (Mantener descargado del álbum remoto, ⋯ de artista con «Descargar populares»).

## Reorganización previa
Antes de los cambios, mueve `FavoritesView` y `LocalCollectionView` de `LibraryView.swift` a archivos propios (`ios/Openfy/UI/FavoritesView.swift` y `ios/Openfy/UI/LocalCollectionView.swift`) sin cambiar su comportamiento. Así las fases 3b y 4 pueden trabajar en paralelo sin compartir archivo.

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
Pruebas en `ios/OpenfyTests/`: regla de mantener descargadas las favoritas (marcar una nueva → se encola; local o sin `videoId` → no), selección del lote (excluye listas/en cola/locales), y acciones globales de la cola de descargas.

## Hecho cuando
- Favoritas, colecciones locales y Más reproducidas se pueden descargar; Favoritas se puede «Mantener descargadas».
- La pestaña Descargas tiene resumen, acciones globales y colecciones mantenidas.
- Pruebas en verde en la CI de iOS; el dueño descarga sus 517 favoritas en el iPhone y las reproduce sin conexión.
