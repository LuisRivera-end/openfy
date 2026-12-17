# Fase 4 · Álbum, artista y colecciones con la identidad de Openfy

> **Agente:** Gemini 4 Neon medium | **Worktree:** `C:/Users/lelie/.codex/worktrees/openfy-ios-4/openfy` | **Rama:** `codex/ios-paridad-f4` | **QA visual:** GPT `gpt-6.1-terra` | **Respaldo:** GPT Astra medium

Antes de empezar, aplica las reglas comunes de [README.md](README.md).

## Dependencias
Esta fase abre la ola 2, en paralelo con las fases 5 y 3b, sin esperar a ninguna de las dos. Su arranque exige la ola 1 ya integrada (la 0 arregla el desbordamiento de `DetailView`, la 1 aporta descargas y los archivos propios de Favoritas, la 3a los componentes y la 2 la cáscara) y la **Puerta 1 aprobada** por el dueño: sin ambas no se empieza.

## Alcance de escritura
`ios/Openfy/UI/DetailView.swift` (a dividir, ver abajo, en los nuevos `ios/Openfy/UI/Detail/ArtistPage.swift`, `AlbumPage.swift` y `DetailSections.swift`), `ios/Openfy/UI/PlaylistDetailView.swift`, `ios/Openfy/UI/FavoritesView.swift`, `ios/Openfy/UI/LocalCollectionView.swift`, `ios/Openfy/UI/MostPlayedView.swift` (solo la cabecera, con `CollectionHeader`), `ios/OpenfyTests/`.

## Extracción obligatoria (para las fases 6 y 7)
Divide `DetailView.swift` en esta fase, no la dejes como un solo archivo:
- `UI/Detail/ArtistPage.swift`: la página de artista completa (cabecera y secciones). En la ola 3, la fase 6 añadirá ahí la cabecera con motion art y la fase 7 la sección Vídeos; al integrar, los cambios compartidos de la 6 van antes que los de la 7.
- `UI/Detail/AlbumPage.swift`: la página de álbum completa. La fase 6 añadirá ahí la portada con motion art.
- `UI/Detail/DetailSections.swift`: solo lo compartido entre ambas (esqueleto, errores, filas).
- `DetailView.swift` queda como despachador fino que sigue recibiendo `DetailModel` como hoy (`RootView` y `PlayerView` lo invocan así) y delega en una página u otra; su firma no cambia.
- **Nombres de tipo:** los archivos se llaman `ArtistPage.swift` y `AlbumPage.swift`, pero las vistas no pueden llamarse `ArtistPage` ni `AlbumPage`: esos nombres ya son los DTO del proveedor en `Provider/ProviderModels.swift` (`struct ArtistPage: Codable`, `struct AlbumPage: Codable`) y chocarían en el mismo módulo. Nombra las vistas p. ej. `ArtistDetailPage` y `AlbumDetailPage`, o anídalas en un tipo contenedor.

## Referencia
- Android: `android-shots/09-artista-cabecera.png`, `10-artista-acerca.png`, `11-artista-populares.png`, `12-artista-discografia.png`, `13-album.png`, `15-favoritas.png`, `16-mas-reproducidas.png`, `75-playlist.png`. Código: `android/.../ui/DetailScreen.kt` (artista `:142-272`, `ArtistActions:1257`; álbum `:280-321`, `AlbumHeader:1763`, `AlbumActions:2038`; colección `:358-401`, `CollectionHeader:490`).
- Contratos de tinte: `shared/utils/clay-tint.ts` ↔ `ios/Openfy/Theme/ClayTint.swift` (`clay-tint-contract.json`) y el tinte de artista (`android/.../ui/ArtistTheme.kt` ↔ `desktop/Openfy.Windows/Views/ArtistThemes.cs`; luminancia ≤ 0,14, fotos grises → pizarra, `docs/general/design.md:19`).
- iOS hoy: `output/ios-parity/inventory/ios.md` §9; vídeos `video/` (artista), `video2/v3-21-34.mp4` (álbum, Favoritas, Más reproducidas), `video2/capturas/12-14.png` y `18.png` (playlist y Favoritas).

## Requisitos
1. **Zonas tintadas siempre oscuras** en los cuatro temas (artista, álbum, Favoritas), con el tinte calculado por el contrato y contraste AA del texto. En Clay se conserva el tinte del marco que ya existe.
2. **Artista:** foto superior desvanecida hacia el tinte, nombre centrado, botones circulares `i` · Reproducir (blanco, grande) · Aleatorio, y ⋯ con Descargar populares, Reproducir a continuación, Añadir a la cola y Compartir. Secciones: Último lanzamiento, Canciones populares («Ver más»), Álbumes, Singles y EPs, Vídeos (oculta hasta la fase 7), Fans también escuchan y Acerca de (hoja). Esqueleto de carga con la misma geometría que la página cargada (sin saltos de color).
3. **Álbum:** fondo tintado, portada grande, título a la izquierda, artistas enlazados por separado (envuelven o se truncan, nunca ensanchan la página), año, descripción con «Más», `CollectionHeader` con `PlayCircleButton`, Aleatorio, descargar (con «Mantener descargado») y ⋯ (Reproducir a continuación, Añadir a la cola, Compartir, Acerca de este álbum), y «Buscar en esta colección» con filtro.
4. **Favoritas, playlist y Más reproducidas:** `CollectionHeader` con el mismo orden y botones en las tres; la descarga siempre en la misma posición. Playlist: renombrar, eliminar, «Mantener descargada» y Editar en su ⋯. Sin el recuadro borroso de la portada que asoma detrás de la barra (`video2/capturas/12.png`).
5. **Búsqueda dentro de la colección:** filtra por título, artista y álbum sin distinguir mayúsculas ni acentos; el filtro permite ordenar (orden original, título, artista, añadidas recientemente) y «Solo descargadas».
6. **Gestos de deslizar** en las filas de colección: derecha = a la cola; izquierda = favorita, o «Quitar de esta playlist» en playlist. Con el estilo de Openfy, sin recortar título ni portada (fallo de `video2/capturas/13.png`), con háptica y acciones de accesibilidad equivalentes.
7. Ningún contenedor de la página puede ser más ancho que la pantalla: prueba de UI o de diseño que mida el ancho del contenido con una foto ancha y un nombre largo.

## Hecho cuando
- `ArtistPage.swift` y `AlbumPage.swift` existen como archivos propios con las páginas completas, `DetailView` delega en ellos sin cambiar su firma, y ninguna vista reutiliza los nombres de los DTO del proveedor.
- Capturas de artista, álbum, Favoritas, playlist y Más reproducidas en los cuatro temas, claro y oscuro, comparadas con Android por GPT terra, sin errores de implementación abiertos. Sus rutas se preparan en esta rama y las añade al recorrido de la fase 2, como única escritora de ese cambio, quien integra la rama.
- Pruebas del filtro de colección y del tinte (fixture compartida) en verde en la CI que lanza el orquestador en la rama de la fase, entregada al terminar (commit del orquestador) para combinarla al cerrar la ola 2 en el orden de integración.
- El dueño abre en el iPhone Junior H, un álbum y sus Favoritas sin cortes ni saltos.
