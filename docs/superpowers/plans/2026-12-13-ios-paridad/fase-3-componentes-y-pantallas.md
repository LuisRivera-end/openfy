# Fase 3 · Componentes de Openfy y pantallas de contenido

Antes de empezar, aplica las reglas comunes de [README.md](README.md). La fase tiene dos partes con agentes y momentos distintos.

---

## 3a · Componentes (solo archivos nuevos)

> **Agente:** Gemini 4 Neon medium | **Worktree:** `C:/Users/lelie/.codex/worktrees/openfy-ios-3a/openfy` | **Rama:** `codex/ios-paridad-f3a` | **Respaldo:** GPT Astra medium

### Dependencias
Ninguna dentro de la ola: la 3a se desarrolla en la ola 1 en paralelo e independiente de las fases 0, 1 y 2, sin esperar a ninguna de ellas. Su galería se conecta a las capturas de la fase 2 tras combinar la ola 1.

### Alcance de escritura
Solo archivos **nuevos** en `ios/Openfy/UI/Components/` y `ios/Openfy/Resources/Fonts/` (copia de `E:/openfy/android/app/src/main/res/font/inter_regular.ttf`, `inter_medium.ttf`, `inter_semibold.ttf`, `inter_bold.ttf`), más pruebas en `ios/OpenfyTests/`. No edites archivos existentes. El registro de las fuentes en `ios/project.yml` (`UIAppFonts` en la sección `info`) lo hace el **orquestador**, no el agente de esta fase: entrada la entrega, el orquestador añade las cuatro claves de Inter (`Resources/Fonts/inter_regular.ttf`, `inter_medium.ttf`, `inter_semibold.ttf`, `inter_bold.ttf`) en esa misma rama y relanza la CI antes de integrar la rama al cerrar la ola. El agente indica en el mensaje final la clave exacta que debe añadir. Tampoco edites el arnés de capturas: la galería la conecta la fase 2, propietaria de capturas, al integrar la ola 1.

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
- Componentes y galería entregados; prueba de `OpenfyType` (resuelve las cuatro fuentes registradas por el orquestador en `project.yml` y cae al sistema si no) en verde en la CI que lanza el orquestador.
- Tras combinar la ola 1, la fase 2, propietaria de capturas, conecta la galería a las 8 combinaciones del recorrido y la compara con Android; esta fase no toca `ScreenshotTests`.

---

## 3b · Pantallas de contenido

> **Agentes (por archivos disjuntos):** Gemini Neon medium → Inicio y Buscar · GPT `gpt-6.1-terra` high → Ajustes y Descargas · GPT Astra medium → Biblioteca y menú de canción | **Worktree:** `C:/Users/lelie/.codex/worktrees/openfy-ios-3b/openfy` | **Rama:** `codex/ios-paridad-f3b`

### Dependencias
La 3b abre la ola 2, en paralelo con las fases 4 y 5, sin esperar a ninguna de las dos. Su arranque exige la ola 1 ya integrada (fases 0, 1, 2 y 3a combinadas, entre ellas los componentes de la 3a, la cáscara de la 2 y lo que la 1 dejó en `DownloadsView.swift` y `LibraryView.swift`) y la **Puerta 1 aprobada** en la fase 2; sin ambas no se empieza.

### Alcance de escritura (un agente por archivo)
| Agente | Archivos |
|---|---|
| Gemini Neon | `ios/Openfy/Home/HomeView.swift`, `ios/Openfy/Home/HomeCards.swift`, `ios/Openfy/UI/SearchView.swift` |
| GPT `gpt-6.1-terra` high | `ios/Openfy/UI/SettingsView.swift`, `ios/Openfy/UI/DownloadsView.swift`, `ios/Openfy/UI/PersonalizationView.swift`, nuevo `ios/Openfy/UI/PlaybackAppearanceView.swift` |
| GPT Astra | `ios/Openfy/UI/LibraryView.swift` (`FavoritesView` y `LocalCollectionView` viven en archivos propios desde la fase 1, integrada en la ola 1, y son de la fase 4 en esta ola), `ios/Openfy/UI/LibraryFilterSheet.swift`, `ios/Openfy/UI/SongActionsMenu.swift`, `ios/Openfy/UI/SongRowView.swift` (menú e indicador de descarga) |

### Requisitos
**Inicio** (Android `01-inicio.png`, `02-inicio-final.png`; `docs/general/home-design.md`): `OpenfyPageHeader` con engranaje; acceso rápido 2×2 con `OpenfyTile` de altura igual; «Sugerencias para ti» con recargar; «Lanzamientos de [año]»; «Escuchado recientemente»; «Tus favoritas y playlists». Sin duplicar el mismo lanzamiento en dos bloques seguidos. La tarjeta de Recap **no** se implementa aquí: con la ola 2 integrada, la fase 8 la integra en `HomeView.swift` en la ola 3, así que deja «Sugerencias para ti» con un único punto de inserción claro y estable para esa tarjeta.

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
