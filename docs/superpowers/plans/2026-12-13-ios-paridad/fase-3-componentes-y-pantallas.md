# Fase 3 · Componentes de Openfy y pantallas de contenido

Antes de empezar, aplica las reglas comunes de [README.md](README.md). La fase tiene dos partes con agentes y momentos distintos.

---

## 3a · Componentes (solo archivos nuevos)

> **Agente:** Gemini 4 Neon medium | **Worktree:** `E:/openfy-ios-f3a` | **Rama:** `feat/ios-paridad-f3a` | **Respaldo:** GPT Astra medium

### Dependencias
Ninguna. Arranca ya, en paralelo con 0, 1 y 2.

### Alcance de escritura
Solo archivos **nuevos** en `ios/Openfy/UI/Components/` y `ios/Openfy/Resources/Fonts/` (copia de `E:/openfy/android/app/src/main/res/font/inter_regular.ttf`, `inter_medium.ttf`, `inter_semibold.ttf`, `inter_bold.ttf`), más pruebas en `ios/OpenfyTests/`. No edites archivos existentes. El registro de las fuentes (`UIAppFonts` en la sección `info` de `ios/project.yml`, `:63`) lo hace el orquestador: indica en el mensaje final la clave exacta.

### Referencia
Capturas Android en `E:/openfy/output/ios-parity/android-shots/`: `13-album.png` (cabecera de álbum), `15-favoritas.png` y `75-playlist.png` (cabecera de colección), `16-mas-reproducidas.png`, `08-menu-cancion.png` y `43-menu-reproductor.png` (hojas de menú), `01-inicio.png` (secciones y tarjetas), `09-artista-cabecera.png` (botones circulares). Código: `android/app/src/main/java/app/openfy/android/ui/Theme.kt` (radios `:435-441`, gutter `:443`, tipografía `:547-592`), `Components.kt`, `DetailScreen.kt` (`CollectionHeader` `:490`, `CollectionActions` `:1514-1545`), `Sheets.kt`. Principios: `output/ios-parity/inventory/android-windows.md` §3.

### Componentes
1. `OpenfyType`: la escala tipográfica de Android con Inter (regular, medium, semibold y bold), que escala con Dynamic Type (`Font.custom(_:size:relativeTo:)`) y cae a la fuente del sistema si Inter no está registrada.
2. `OpenfySectionHeader`: título + acción opcional («Ver todo» o recargar).
3. `OpenfyTile` y `OpenfyCard`: tarjeta de portada con título (máx. 2 líneas) y subtítulo (1 línea), altura estable, radios del tema activo.
4. `PlayCircleButton` (círculo de acento con play/pausa), `IconCircleButton` (icono en círculo, normal o cristal) y `OpenfyPill` (píldora secundaria, p. ej. «Aleatorio»). Etiquetas que nunca se parten: si no caben, solo icono con etiqueta de accesibilidad.
5. `CollectionHeader`: portada o mosaico grande, título, meta («Playlist · N canciones»), fila `aleatorio · descargar · ⋯` a la izquierda y `PlayCircleButton` a la derecha, y `CollectionSearchField` («Buscar en esta colección») con botón de filtro. Variante tintada (fondo oscuro de color, siempre oscura en todos los temas) para álbum y Favoritas. El botón de descarga muestra los estados: descargar, en cola o descargando con progreso, descargada, mantener descargada.
6. `OpenfySheetMenu`: hoja inferior con asa, cabecera (portada pequeña, título y subtítulo del elemento) y filas icono + texto (destructivas en rojo, submenús con chevron); `.sheet` con `presentationDetents([.medium, .large])`. Sustituirá a los menús contextuales del sistema.
7. `ComponentsGallery`: vista de catálogo, no enlazada desde la app, con todos los componentes para las capturas.

Todos leen `@Environment(\.openfyColors)` y los radios de `Theme/ThemeTokens.swift`. Sin colores literales.

### Hecho cuando
- Componentes y galería entregados; prueba de `OpenfyType` (resuelve las cuatro fuentes registradas y cae al sistema si no) en verde.
- El orquestador añade la galería a las capturas (en la fase 2 o en la 3b, la que tenga `ScreenshotTests` abierto) y la compara con Android.

---

## 3b · Pantallas de contenido

> **Agentes (por archivos disjuntos):** Gemini Neon medium → Inicio y Buscar · Muse Ember 1.1 MAX → Ajustes y Descargas · GPT Astra medium → Biblioteca y menú de canción | **Worktree:** `E:/openfy-ios-f3b` | **Rama:** `feat/ios-paridad-f3b`

### Dependencias
Fase 2 (cáscara) y 3a (componentes) fusionadas en `dev`. Fase 1 fusionada antes de tocar `DownloadsView.swift` y `LibraryView.swift`.

### Alcance de escritura (un agente por archivo)
| Agente | Archivos |
|---|---|
| Gemini Neon | `ios/Openfy/Home/HomeView.swift`, `ios/Openfy/Home/HomeCards.swift`, `ios/Openfy/UI/SearchView.swift` |
| Muse Ember 1.1 MAX | `ios/Openfy/UI/SettingsView.swift`, `ios/Openfy/UI/DownloadsView.swift`, `ios/Openfy/UI/PersonalizationView.swift`, nuevo `ios/Openfy/UI/PlaybackAppearanceView.swift` |
| GPT Astra | `ios/Openfy/UI/LibraryView.swift` (`FavoritesView` y `LocalCollectionView` ya viven en archivos propios desde la fase 1 y son de la fase 4), `ios/Openfy/UI/LibraryFilterSheet.swift`, `ios/Openfy/UI/SongActionsMenu.swift`, `ios/Openfy/UI/SongRowView.swift` (menú e indicador de descarga) |

### Requisitos
**Inicio** (Android `01-inicio.png`, `02-inicio-final.png`; `docs/general/home-design.md`): `OpenfyPageHeader` con engranaje; acceso rápido 2×2 con `OpenfyTile` de altura igual; «Sugerencias para ti» con recargar; «Lanzamientos de [año]»; «Escuchado recientemente»; «Tus favoritas y playlists»; tarjeta de Recap cuando exista (fase 8). Sin duplicar el mismo lanzamiento en dos bloques seguidos.

**Buscar** (Android `03`-`07`): campo arriba, categorías Todo, Canciones, Artistas, Álbumes y Vídeos (Vídeos vacío y oculto hasta la fase 7); estado vacío con búsquedas recientes; sugerencias al escribir; «Resultado más relevante» en tarjeta grande con botón de play.

**Biblioteca** (Android `14`, `17`-`19`): chips Canciones, Álbumes, Artistas y Playlists con «+» en la misma fila; Favoritas y Más reproducidas arriba; álbumes y artistas en rejilla de portadas (no lista con chevrones); indicador de «descargada» en las filas; buscador y filtro coherentes en los cuatro chips.

**Menú de canción:** pasa a `OpenfySheetMenu`, con las opciones actuales de iOS (favorita, Reproducir a continuación, Añadir a la cola, descarga según estado, Ir al álbum, Ir al artista, Añadir a playlist, Compartir y, en playlist, Quitar/Subir/Bajar) más «Ecualizador» como en Android. Se mantiene el menú contextual de pulsación larga con el mismo contenido.

**Ajustes** (Android `21`-`23`): hub de filas título + descripción, sin `List` `insetGrouped`; secciones Personalización, Tu música, Reproducción y apariencia, Ecualizador, Transiciones, Sincronización con el PC, Almacenamiento, Novedades y Acerca de.

**Reproducción y apariencia** (nueva; Android `28`-`29`): dónde se añade a la cola (al final / después de la actual), movimiento ambiente, portada animada, estilo de Big Picture (Clásico/Escenas) y animaciones de interfaz. Las opciones de fases futuras se guardan ya en preferencias y se muestran deshabilitadas con «Próximamente» hasta su fase.

**Personalización** (Android `32`-`35`): pestañas Tema, Logotipo, Fuente e Idioma (Logotipo, Fuente e Idioma con las mismas opciones que Android); Clásico deja el subtítulo «Minimalista»; la vista previa en vivo se conserva.

**Descargas** (Android `20-descargas.png`): cabecera de la fase 1 con el estilo nuevo, filas con estado y progreso, menú `OpenfySheetMenu` por fila.

### Hecho cuando
- Las seis pantallas siguen a Android en estructura, con el material de cada tema.
- Capturas de cada pantalla en los cuatro temas, claro y oscuro, comparadas con Android por GPT terra; sin hallazgos abiertos de error de implementación.
