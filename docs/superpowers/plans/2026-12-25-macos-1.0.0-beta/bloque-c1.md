# Bloque C1 · Ventana, páginas y Ajustes

> **Agente:** Gemini Neon alto | **Rama:** `codex/macos-1.0-c1` | **Depende de:** B | **Filas:** las de C1 en [matriz.md](matriz.md)

## Alcance

`macos/Openfy/Shell/`, `Pages/` y `Settings/` (menos `UpdatesPage.swift`), y los archivos compartidos cuyo responsable es C1.

## Archivos

| Archivo | Contenido |
|---|---|
| `Shell/MainWindow.swift` | `NavigationSplitView`, avisos, hojas, soltar archivos |
| `Shell/Sidebar.swift` | Secciones, playlists, soltar canciones, estado de equipos |
| `Shell/MacNavigation.swift` | Pilas por sección, botones laterales y gesto de dos dedos |
| `Shell/FloatingPlayer.swift` | Mini flotante con `PlaybackIntent` |
| `Shell/ContinueBanner.swift` | «Sonando en tu iPhone · Continuar aquí» |
| `Shell/PageHeader.swift`, `ShellMetrics.swift` | Cabecera y medidas |
| `Pages/HomePage.swift`, `SearchPage.swift`, `LibraryPage.swift`, `FavoritesPage.swift`, `DownloadsPage.swift`, `HistoryPage.swift`, `MostPlayedPage.swift` | Páginas |
| `Pages/MacAlbumPage.swift`, `MacArtistPage.swift`, `PlaylistPage.swift`, `LocalCollectionPage.swift`, `DetailPage.swift` | Detalle |
| `Pages/SongTable.swift`, `FilterPopover.swift` | Tabla y filtros comunes |
| `Settings/SettingsWindow.swift`, `DevicesPage.swift`, `AudioTestPage.swift`, `AboutPage.swift` | Ajustes |

## Requisitos

1. **Los modelos no se reescriben.** `HomeModel`, `SearchModel`, `DetailModel`, `CollectionFilterModel` y `LibraryRepository` son los de iOS. Una página que calcule una regla por su cuenta está mal.
2. **Tabla:** reutiliza filas, no carga portadas fuera de pantalla y no vuelve a dibujar todas las filas al cambiar de canción (usa `isCurrent(songId:)`). Con 5000 canciones se desplaza sin bloqueos.
3. **Selección múltiple:** el menú y Supr actúan sobre todas. Las acciones que solo sirven para una desaparecen.
4. **Columnas** que se ocultan al estrechar: álbum por debajo de 900 pt y duración por debajo de 700 pt de contenido.
5. **Carga y error** en su lugar, sin saltos de tamaño.
6. **Foco:** al abrir Buscar va al campo; al volver se conserva desplazamiento y selección.
7. **Ajustes:** mismas secciones y orden que iOS, más «Mac» (barra de menús, abrir al iniciar sesión, Discord, minirreproductor siempre visible) y «Atajos». Los controles de C3 se enlazan por `@AppStorage` con las claves `openfy.mac.menuBar`, `openfy.mac.discord` y `openfy.mac.miniOnTop`.
8. **«Tus equipos»:** cuatro estados de vinculación, QR con selector iPhone o Android, código con caducidad, copia con progreso, preferencias y desvincular con confirmación.
9. **Textos:** donde iOS dice «del iPhone» o «en el iPhone», la Mac dice «de esta Mac».
10. **Contacto:** C1 es el único que lo toca. Añade `macOS` a `ContactReport` y su contrato en las cuatro implementaciones. En TypeScript, C# y Kotlin solo cambia la lista de plataformas.
11. **Temas:** cuatro estilos, claro y oscuro, movimiento y transparencia reducidos.
12. **Temas en ventanas:** el modo forzado se aplica con `NSApp.appearance`; no uses `preferredColorScheme` en cada vista.

## Pruebas

`MacNavigationTests`, `SongTableTests` (selección, menú y reordenar), `MacSettingsTests` y las compartidas de sus filas. Capturas de todas las páginas en los dos tamaños.

## Terminado

Todas las filas de C1 cubiertas; comparación con los mockups de B4 sin controles ausentes; recorrido completo con teclado y VoiceOver con nombres correctos.

## Paridad de diseño

Cumple todas las filas de [paridad-diseno.md](paridad-diseno.md): estructura y funciones de escritorio de Windows, vistas de iOS con controles de macOS. Compara cada pantalla con su captura de iOS y de Windows antes de entregar.
