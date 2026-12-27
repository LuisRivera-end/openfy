# iOS con la filosofía Openfy: paridad de diseño y funciones con Android y Windows

> **Categoría:** Plan · iOS | **Fecha:** 13/12/2026 (actualizado 17/12/2026) | **Estado:** Ola 1 integrada en `dev` mediante el PR #15 (`097d62b`); Puerta 1 aprobada; ola 2 en curso; Puerta 2 y comprobación física en iPhone pendientes. Desarrollo en olas paralelas 1=(0, 1, 2, 3a), 2=(4, 5, 3b), 3=(6, 7, 8), 4=(9); el orden 0 → 1 → 3a → 2 → 4 → 5 → 3b → 6 → 7 → 8 → 9 es solo de integración | **Encargos por fase:** [`2026-12-13-ios-paridad/`](2026-12-13-ios-paridad/README.md) | **Orquestación:** skill `orquestacion-agentes-general`, sin Claude

## Por qué

La app nativa de iOS (0.15.0) funciona, pero no se parece a Openfy: usa la barra de pestañas, los Ajustes, el reproductor y la página de artista de Apple Music. Android y Windows comparten una identidad propia (cabecera con engranaje, barra de cuatro destinos, mini reproductor acoplado, reproductor con fondo ambiente, páginas de álbum y artista tintadas, menús en hoja), e iOS no. Además le faltan funciones: no se pueden descargar las Favoritas, ni los álbumes y artistas locales, ni hay vídeos musicales, Big Picture, motion art o Recap.

Evidencia reunida el 13/12/2026 (todo en `output/ios-parity/`):

| Fuente | Archivo | Autor |
|---|---|---|
| Vídeo del iPhone (58 s) y fotogramas | `video/ios-recorrido.mp4`, `video/sheet1.png`, `video/sheet2.png` | Dueño |
| Análisis del vídeo: cronología, fallos, 10 observaciones | `inventory/video-ios.md` | Gemini Neon |
| Inventario del código iOS (pantallas, tokens, descargas, menús) | `inventory/ios.md` | Muse Ember 1.1 |
| Inventario Android + Windows y los 12 principios comunes | `inventory/android-windows.md` | Muse Ember 1.1 |
| Segundo paquete del iPhone: 3 vídeos (letras, Personalización en los 4 temas, Biblioteca/álbum/favoritas/Más escuchadas) y 18 capturas | `video2/*.mp4`, `video2/capturas/01-18.png` | Dueño |
| Análisis del segundo paquete y tabla pantalla a pantalla iOS ↔ Android | `inventory/video2-ios.md` | Gemini Neon |
| 75 capturas de Android (todas las pantallas y los 5 temas, claro/oscuro) | `android-shots/*.png`, `android-shots/informe.md`, hojas en `android-shots/sheets/` | GPT terra |

## Decisiones del dueño (13/12/2026, requisitos literales)

1. **Navegación igual que Android:** barra propia de Openfy en los cuatro temas con los destinos Inicio, Buscar, Biblioteca y Descargas; mini reproductor acoplado encima; Ajustes con el engranaje de la cabecera. Liquid Glass solo como material de esa barra en Clásico y Glass. Se retira el `TabView` del sistema.
2. **Reproductor de Openfy:** el layout de Android, con fondo ambiente, título a la izquierda, barra de progreso ondulada y una fila de iconos (Letras, Big Picture, Cola). Interruptor Canción/Vídeo. AirPlay pasa al menú ⋯ (o a un icono pequeño). Sin deslizador de volumen.
3. **Entran en el plan:** descargas completas, Big Picture y Escenas (con motion art), vídeos musicales, y Recap con Más escuchadas.
4. AutoMix/«Cruce» en iOS lo lleva otra sesión ([Variantes Diagonal y Apilado de la escena «Cruce»], rama `claude/intelligent-keller-b60ce4`). Este plan no lo toca.

## Diagnóstico

### Fallos visibles en el vídeo (se corrigen primero)

1. **La página de artista se desborda en horizontal** cuando carga la foto de cabecera (Junior H y Oscar Maydon): título, «Reproducir»/«Aleatorio», secciones y filas quedan cortados por ambos lados. Sospechosos en `ios/Openfy/UI/DetailView.swift`: `ArtistHeroImage` con `scaledToFill()` sin recorte propio (:892-914, el frame de 310 pt está fuera, :265-268), el `VStack` del `ScrollView` sin `frame(maxWidth: .infinity)` (:79-100), carruseles `ScrollView(.horizontal)` anidados (:664-695, :742-782) y, en álbum, `albumArtistsLinks` en `HStack` sin truncar (:379-411).
2. **El mini reproductor y la barra tapan contenido** en Inicio, Ajustes, Biblioteca y Buscar (falta margen inferior real en cada scroll).
3. **«Resultado más relevante» salta** varias veces al teclear y aparecen cuatro indicadores «Buscando…» a la vez.
4. **Cuadrícula de acceso rápido de Inicio con alturas desiguales** (títulos de 2 y 3 líneas).
5. Esqueleto de artista con botones grises que luego cambian de color de golpe.
6. **La barra y el mini reproductor tapan Personalización:** en Glass tapan «Color» y la primera fila de colores; en Clay y Minimal, la base del selector «Modo» (`video2/capturas/03, 04, 06`).
7. **Barra compacta confusa** en Clásico/Glass al desplazar: `engranaje · mini · lupa` (o `biblioteca · mini · lupa`), que parece un botón de Ajustes y tapa la última fila (`video2/capturas/01, 02, 15, 16`). Clay/Minimal muestran 5 pestañas fijas: la navegación cambia de forma al cambiar de tema.
8. En Clásico oscuro el botón `<` se monta sobre el título «Personalización» al llegar arriba.
9. En artista con botón `i`, «Reproducir» se parte en dos líneas («Repro- / ducir»), visto en Fuerza Regida con Minimal oscuro.
10. Letras sin línea activa en pausa: todo en gris.
11. Playlist: un recuadro borroso de la portada asoma detrás de la barra de navegación; las acciones al deslizar dejan el título cortado.
12. Incoherencias: «Más reproducidas» en Biblioteca y «Más escuchadas» al abrirla; «Reproducir» con texto en álbum y favoritas y solo `▶` en playlist; descarga arriba en álbum, en la fila en playlist y ausente en favoritas; artistas duplicados por mayúsculas («Cartel De Santa» / «CARTEL DE SANTA»); Clásico se describe como «Minimalista» junto al tema Minimal; indicadores activos mezclados (punto verde en Aleatorio, raya negra en Letras/Cola); progreso del mini casi invisible en Clásico/Glass.

### Diferencias de diseño (iOS hoy → Openfy en Android/Windows)

| Área | iOS hoy | Openfy (Android, referencia) |
|---|---|---|
| Cáscara | `TabView` del sistema, 5 pestañas (Ajustes es pestaña, Buscar aparte en iOS 26) | 4 destinos en barra flotante propia; engranaje en la cabecera; mini reproductor con corazón, play y siguiente acoplado encima |
| Títulos | `largeTitle` de iOS que se colapsa al centro; avatar en Inicio | Título grande alineado a la izquierda y fijo, engranaje a la derecha |
| Tipografía | SF con Dynamic Type semántico | Escala fija propia (Inter en Android, Segoe UI Variable en Windows) |
| Reproductor | Esquema Apple Music: volumen, Letras/AirPlay/Cola en píldoras | Fondo ambiente, onda, transporte con círculo blanco, fila de iconos Letras/Big Picture/Cola, «Cambiar a vídeo» |
| Letras | Lista sincronizada estándar | Líneas grandes en negrita alineadas a la izquierda, palabra a palabra |
| Artista | Banner de Apple Music, nombre blanco gigante, sin tinte | Página tintada por la foto, nombre centrado, botones circulares (info, play, aleatorio), Último lanzamiento, Populares, Álbumes, Singles, Vídeos, Fans también escuchan |
| Álbum | Portada centrada, metadatos en caption | Página tintada, título a la izquierda, círculo verde de play + «Aleatorio» + descargar, «Buscar en esta colección» + filtro |
| Favoritas / playlist | Lista con cabecera de corazón; solo Reproducir/Aleatorio | Mosaico grande, fila aleatorio · descargar · ⋯ + círculo de play, búsqueda y filtro en la colección |
| Menús ⋯ | Menús contextuales del sistema | Hojas inferiores con iconos (canción, reproductor, colección) |
| Ajustes | `List` `insetGrouped` como la app Ajustes de iOS | Hub con filas título + descripción y subpáginas; Personalización con pestañas Tema/Logotipo/Fuente/Idioma |
| Temas | Los cuatro existen; Clásico/Glass delegan la cáscara al sistema | Los cuatro aplican su propia cáscara; zonas tintadas (álbum, artista, reproductor) siempre oscuras |

### Funciones que faltan en iOS

| Función | Android | Windows | iOS |
|---|---|---|---|
| Descargar Favoritas | Sí (cabecera de colección) | Sí («Descargar favoritas») | **No** |
| Mantener descargada (auto) | Playlists | Álbumes y playlists | Solo playlists |
| Descargar álbum/artista local | Álbum | Álbum | **No** |
| Descargas: pausar/reanudar todo, resumen n · MB | Sí | Sí | Parcial (por ítem) |
| Vídeos musicales (Buscar, Artista, reproductor) | Sí | Sí | **No** |
| Big Picture + Escenas | Sí | Sí | **No** |
| Motion art (portada y cabecera animadas) | Sí | Sí | **No** |
| Recap anual | Sí | Sí | **No** |
| Más escuchadas con periodos y estadísticas | Sí | Sí | Parcial |
| Personalización: logotipo, fuente, idioma | Sí | Sí | **No** |
| Ecualizador desde el ⋯ de canción | Sí | No | Desde el reproductor |
| Temporizador de apagado | No | No | **Sí** (se conserva; candidato a llevar a Android/Windows) |
| «Reproducir a continuación» y «Compartir» en el ⋯ | No | No | **Sí** (se conservan) |
| Buscar y filtrar dentro de la colección (álbum, favoritas, playlist, Más escuchadas) | Sí | Sí | **No** |
| Más escuchadas: Reproducir/Aleatorio/descargar y ⋯ por canción | Sí | Sí | **No** |
| Corazón en el mini reproductor | Sí | Sí | **No** |
| Indicador de «descargada» en las filas | Sí | Sí | **No** |
| Ajustes «Reproducción y apariencia» (dónde se añade a la cola, movimiento ambiente, portada animada, estilo Big Picture, animaciones) | Sí | Sí | **No** |

## Restricciones técnicas

- **Swift solo compila en macOS.** En Windows no hay `xcodebuild`. Cada fase se verifica con GitHub Actions: `gh workflow run ios.yml --ref <rama>` corre las pruebas del simulador y el trabajo «Capturas iOS» (iOS 26, artefacto `capturas-ios`); se descarga con `gh run download <id> -n capturas-ios -D output/ios-parity/fN/capturas`. Las capturas usan `ios/OpenfyUITests/ScreenshotTests.swift` con `-openfyScreenshots YES` y los datos de `ios/Openfy/App/ScreenshotFixtures.swift`: toda pantalla nueva debe añadirse a ese recorrido.
- **Contratos compartidos:** el fondo ambiente (`shared/utils/ambient.ts`, GLSL en `app/lib/ambient-gl.ts`), el layout del expandido (`shared/utils/immersive.ts`), el tinte Clay (`clay-tint-contract.json`), la sincronía de vídeo (`music-video-contract.json`) y las letras (`lyrics-contract.json`) ya tienen fixtures. iOS los porta cargando esas mismas fixtures en `ios/OpenfyTests`, como ya hace con paleta, letras y mix.
- **iOS es independiente del PC.** Lo que en Android/Windows resuelve el servidor (motion art de Apple, Recap del historial) iOS lo hace en el teléfono o a través del vínculo LAN con el PC; cada fase lo indica.
- **Archivos compartidos con la sesión «Cruce»:** `UI/PlayerView.swift`, `UI/RootView.swift`, `UI/PersonalizationView.swift`, `App/ScreenshotFixtures.swift`, `Playback/PlaybackController.swift`, `OpenfyUITests/ScreenshotTests.swift`, `project.yml`. «Cruce» ya está en `dev` y no es una condición de arranque de ninguna ola; cada fase conserva y recoloca lo que ya vive ahí según su alcance.
- Cada fase en su worktree de Codex: `C:/Users/lelie/.codex/worktrees/openfy-ios-N/openfy`, rama `codex/ios-paridad-fN` (con `N` = `0`, `1`, `3a`, `2`, `4`, `5`, `3b`, `6`, `7`, `8` o `9`). Un escritor por archivo y fase. Los agentes no hacen commits, push ni tocan el índice; al terminar cada fase, el orquestador hace el commit en la rama de la fase. Las fases de una misma ola se desarrollan en paralelo sin esperar a la fusión de ningún PR; al cerrar la ola, el orquestador combina las ramas en el orden de integración (en la ola 3, los archivos compartidos de 6 y 7 se integran 6 primero y 7 después).

## Fases

Cada fase tiene su encargo autosuficiente en [`2026-12-13-ios-paridad/`](2026-12-13-ios-paridad/README.md). Si un encargo y este resumen difieren, manda el encargo (allí se repartieron los archivos para que no haya dos escritores: el margen inferior pasa a la fase 2, los artistas duplicados y la separación de `FavoritesView`/`LocalCollectionView` a la fase 1, y `OpenfyPageHeader` es de la fase 2).

Cada fase indica: objetivo, archivos que puede tocar (escritura exclusiva), agente, qué se verifica y su ola. El desarrollo va en olas paralelas: ola 1 = (0, 1, 2, 3a) independientes entre sí, con la galería de la 3a y las capturas de la fase 2 conectadas y verificadas tras combinar la ola 1; ola 2 = (4, 5, 3b) en paralelo, una vez integrada la ola 1 y aprobada la **Puerta 1** del dueño; ola 3 = (6, 7, 8) en paralelo, con la integración en archivos compartidos de 6 y 7 secuencial en ese orden (6 primero, 7 después); ola 4 = (9). El orden **0 → 1 → 3a → 2 → 4 → 5 → 3b → 6 → 7 → 8 → 9** es solo de integración al combinar ramas: no ordena el arranque del desarrollo ni exige fusionar un PR por fase para empezar la siguiente.

### Fase 0 · Fallos del vídeo (ola 1)

- **Objetivo:** los fallos 1-5, 9 y la parte del 12 que le toca en su alcance (la tarjeta de Inicio con el nombre «Más reproducidas»; el título de la pantalla y la agrupación de artistas sin distinguir mayúsculas son de la fase 1). Los fallos 6-8 se resuelven con la cáscara nueva (fase 2) y el 10-11 en sus fases (5 y 4).
- **Archivos:** `UI/DetailView.swift`, `UI/SearchView.swift`, `Search/SearchModel.swift` (reutilizando su debounce existente de 300 ms, sin añadir otro en la vista), `Home/HomeCards.swift`, `OpenfyTests/SearchAndDetailTests.swift` (pruebas del debounce y del estado de búsqueda). El margen inferior único es de la fase 2 y la agrupación de artistas, de la fase 1 (ver el reparto de arriba).
- **Agente:** GPT `gpt-6.3-astra` medium (nativo). Respaldo: Gemini Neon medium.
- **Verificación:** pruebas en `SearchAndDetailTests` sobre el `SearchModel` real (una sola búsqueda tras teclear rápido, resultado anterior visible mientras llega el nuevo, un único estado de carga); la captura del artista con foto ancha y nombre largo la añade la fase 2, propietaria de capturas, tras combinar la ola 1; dueño: repetir en el iPhone el recorrido del vídeo.

### Fase 1 · Descargas completas (ola 1; la queja principal)

- **Objetivo:** paridad con Windows y Android en descargas, primero en la UI actual y luego con el nuevo encabezado de colección (fase 4).
  - Favoritas: botón de descarga en la cabecera de `FavoritesView` con confirmación si hay más de 10 canciones, y «Mantener descargadas» (auto-sincroniza las favoritas nuevas), como en Windows.
  - Álbum remoto: «Mantener descargado» además de la descarga única.
  - Álbum y artista locales (`LocalCollectionView`): descargar lo que no esté offline (solo canciones de YouTube).
  - Artista remoto: «Descargar populares» en el ⋯ (nuevo menú de artista).
  - Más escuchadas: fila Aleatorio · descargar · Reproducir como en Android.
  - Pestaña Descargas: resumen «n canciones · MB», «Pausar todo/Reanudar todo/Reintentar fallidas», sección «Colecciones que se mantienen descargadas» con «Dejar de actualizar» (como Windows).
- **Archivos:** `Downloads/DownloadManager.swift`, `Library/CollectionRules.swift`, `Library/LibraryRepository.swift` (solo la regla de mantener descargada), `UI/DownloadsView.swift`, `UI/LibraryView.swift` (solo `FavoritesView` y `LocalCollectionView`, que se extraen a archivos propios, y la visibilidad interna de `LibrarySongRow` y `LibraryPlaybackActions`, hoy `private` en ese archivo), `App/OpenfyApp.swift` (solo la inyección: `AppServices` como único constructor y cableado de «mantener descargada», sin servicios nuevos en las vistas), nuevos `UI/FavoritesView.swift` y `UI/LocalCollectionView.swift`, `UI/MostPlayedView.swift` (fila de acciones y título «Más reproducidas»). Las cabeceras de `DetailView` van en la fase 4, que además extrae sus páginas.
- **Agente:** GPT Astra medium (lógica) + Muse Ember 1.1 para textos. Respaldo: Gemini Neon medium.
- **Verificación:** pruebas unitarias en `ios/OpenfyTests` (regla «mantener descargada» de favoritas al marcar una nueva, cola de lote con límite y confirmación >10), capturas de Favoritas y Descargas.

### Fase 2 · Cáscara de Openfy (ola 1; propietaria de capturas)

- **Objetivo:** decisión 1. `OpenfyTabBar` propia con 4 destinos en los cuatro temas (cápsula flotante; material de cristal en Clásico/Glass, sólida en Clay/Minimal con su pastilla de selección), la misma forma en los cuatro temas; se compacta al desplazar como Android (nunca a `engranaje · mini · lupa`); margen inferior único para todas las pantallas; mini reproductor acoplado encima con portada, título/artista, corazón, play y siguiente, y la línea de progreso visible en todos los temas; botón atrás que nunca se monta sobre el título; `OpenfyPageHeader` con título a la izquierda y engranaje con identificador estable que abre Ajustes como hoja/página. Ajustes deja de ser pestaña. iOS 17-25 y 26 se ven igual.
- **Archivos:** `UI/RootView.swift`, `UI/MiniPlayerView.swift`, `UI/Glass.swift`, nuevos `UI/Shell/OpenfyTabBar.swift`, `UI/Shell/OpenfyPageHeader.swift`, `App/ScreenshotFixtures.swift`, `OpenfyUITests/ScreenshotTests.swift`.
- **Arnés de capturas:** esta fase es la propietaria de `ScreenshotFixtures`/`ScreenshotTests`. Pasa de 5 a **8 combinaciones** (cuatro temas × claro/oscuro) y el fallo es **obligatorio** si faltan el selector «Más reproducidas», el engranaje de Ajustes, el mini reproductor, la ruta del artista ancho (foto ancha y nombre largo, regresión de la fase 0) o la galería de componentes de la 3a — nada de notas de «captura omitida» en silencio.
- **Agente:** Gemini Neon medium (visual) con revisión de GPT terra sobre capturas.
- **Puerta 1 (dueño, bloqueante para la ola 2):** capturas de Inicio, Biblioteca y reproductor mini en las 8 combinaciones, junto a las de Android, una vez combinada la ola 1 (con la galería de la 3a y el selector «Más reproducidas» de la 1 ya en la cáscara). Sin su aprobación no arranca la ola 2 (4, 5 y 3b).

### Fase 3 · Sistema visual común y pantallas de contenido

- **3a (ola 1, solo archivos nuevos):** componentes en `UI/Components/`: `OpenfySectionHeader` (título + «Ver todo»/recarga), `OpenfyCard` y `OpenfyTile`, `PlayCircleButton`, `IconCircleButton`, `OpenfyPill`, `CollectionHeader` (mosaico, título, meta, fila aleatorio · descargar · ⋯ + círculo de play, buscador de colección con filtro), `OpenfySheetMenu` (hoja inferior con filas icono + texto, sustituye a los menús contextuales), y `OpenfyType` con la escala de `android/.../ui/Theme.kt` (Inter empaquetada como en Android; Dynamic Type limitado a escalado proporcional). Tokens desde `Theme/ThemeTokens.swift` sin cambiar los valores generados. El registro de Inter en `ios/project.yml` (`UIAppFonts`) lo hace el **orquestador** en la misma rama, antes de integrarla; el agente de la 3a no toca `project.yml` ni el arnés de capturas (la galería la conecta y captura la fase 2 tras combinar la ola 1).
- **3b (ola 2, con la Puerta 1 aprobada y la ola 1 integrada; en paralelo con 4 y 5):** Inicio (sin avatar; engranaje; acceso rápido igualado; deja el punto de inserción de la tarjeta de Recap para la fase 8), Buscar (campo arriba como Android con categorías Todo/Canciones/Artistas/Álbumes/Vídeos, estado vacío con recientes), Biblioteca (chips Canciones/Álbumes/Artistas/Playlists, Favoritas y Más reproducidas arriba), Ajustes (hub con descripción por fila, sin `insetGrouped`; nueva subpágina «Reproducción y apariencia»; Personalización con pestañas Tema/Logotipo/Fuente/Idioma y Clásico sin el subtítulo «Minimalista»), Descargas y Más escuchadas. Los menús ⋯ pasan a `OpenfySheetMenu` en `UI/SongActionsMenu.swift`.
- **Agentes:** 3a Gemini Neon medium; 3b repartido por archivos: Neon (Inicio, Buscar), GPT `gpt-6.1-terra` high (Ajustes, Descargas, cambios posicionales), GPT Astra (Biblioteca y menú de canción).

### Fase 4 · Álbum, artista y colecciones (ola 2, tras la Puerta 1)

- **Objetivo:** las páginas tintadas de Android. Artista: fondo tintado por la foto (`Theme/ClayTint.swift`/contrato), foto superior desvanecida, nombre centrado, botones circulares info/play/aleatorio + ⋯ (Descargar populares, Compartir), Último lanzamiento, Populares, Álbumes, Singles y EPs, Vídeos (oculto hasta fase 7), Fans también escuchan, Acerca de en hoja. Álbum: tintado, título a la izquierda, `CollectionHeader`, «Más» en la descripción. Favoritas, playlists y Más escuchadas con `CollectionHeader` (búsqueda y filtro dentro de la colección; mismo botón de reproducir y misma posición de descarga en todas). Sin el recuadro borroso de la portada detrás de la barra en playlist; acciones al deslizar con el estilo de Openfy y sin cortar la fila. Indicador de «descargada» en las filas (`UI/SongRowView.swift`). Zonas tintadas siempre oscuras en todos los temas.
- **Archivos:** `UI/DetailView.swift`, dividido obligatoriamente en esta fase en `UI/Detail/ArtistPage.swift` y `UI/Detail/AlbumPage.swift` (más `DetailSections.swift` para lo compartido; `DetailView` queda como despachador con la misma firma), para que en la ola 3 las fases 6 y 7 integren cada cabecera en orden 6 → 7 en los archivos compartidos. Ojo: las vistas no se llaman `ArtistPage`/`AlbumPage`, porque esos nombres ya son los DTO del proveedor en `Provider/ProviderModels.swift`. Además: `UI/PlaylistDetailView.swift`, `UI/FavoritesView.swift` y `UI/LocalCollectionView.swift` (extraídos por la fase 1).
- **Agente:** Gemini Neon medium; GPT terra para QA visual frente a `android-shots/09-*`, `13-album.png`, `15-favoritas.png`, `75-playlist.png`.

### Fase 5 · Reproductor de Openfy (ola 2, en paralelo con 4 y 3b)

- **Objetivo:** decisión 2. Fondo ambiente con un shader Metal gemelo del GLSL de `app/lib/ambient-gl.ts` (muestreo 64×64, dos capas, luminancia mínima 0,04, se congela al pausar y respeta movimiento reducido) con fixture `ambient` en las pruebas; layout de `shared/utils/immersive.ts`; título y corazón a la izquierda; barra ondulada mientras suena; transporte con círculo blanco; fila de iconos Letras · Big Picture · Cola; «Cambiar a vídeo» (activo en fase 7); El ⋯ pasa a hoja inferior y conserva lo que solo tiene iOS (Reproducir a continuación, Compartir, Temporizador) junto a AirPlay y el ecualizador. Letras grandes a la izquierda con palabra activa y la línea actual resaltada también en pausa; un único estilo de indicador activo; cola con «Ahora suena / A continuación» y arrastre.
- **Archivos:** `UI/PlayerView.swift`, `UI/LyricsView.swift`, `UI/QueueView.swift`, `UI/AirPlayButton.swift`, nuevo `UI/Player/AmbientBackground.swift` + `.metal`, `ios/OpenfyTests/AmbientContractTests.swift`.
- **Agente:** GPT Astra medium (shader y contrato) + Gemini Neon medium (layout). Coordinar con la escena «Cruce» que ya vive en `PlayerView`.

### Fase 6 · Big Picture, Escenas y motion art (ola 3; en integración integra en compartidos antes que la 7)

- **Objetivo:** Big Picture a pantalla completa con controles que se ocultan, letras cinéticas y Escenas (Clásico/Escenas como en Android, `ui/MobileBigPicture.kt`, `ui/BigPictureScenes.kt`); motion art en el reproductor, la portada de álbum y la cabecera de artista (`AVPlayerLayer` en bucle, sin sonido). **Fuente del motion art:** decisión del dueño confirmada el 17/12: el teléfono consulta directamente Apple Music, portando la lógica de `server/utils/apple-motion.ts`, con caché local en disco limitada (como `motion-cache/`, 1 GB), sin requerir PC. Ajustes: «Movimiento ambiente», «Portada animada», «Estilo de Big Picture». Sin descargar con datos móviles ni con «Ahorro de datos».
- **Agente:** GPT Astra medium + Gemini Neon medium (escenas).

### Fase 7 · Vídeos musicales (ola 3, en paralelo con 6 y 8; integración en compartidos después de la 6)

- **Objetivo:** pestaña Vídeos en Buscar y sección en Artista; interruptor Canción/Vídeo en el reproductor y Big Picture; sincronía con el contrato `music-video-contract.json` (`shared/utils/music-video.ts` ↔ nuevo `Playback/MusicVideoSync.swift`). Necesita los formatos de vídeo del proveedor (`android/provider-js`, ya usados por Android): revisar con GPT `gpt-6.1-terra` high qué expone y reutilizarlo sin cambiarlo. El vídeo se reproduce por streaming, nunca se escribe en disco.
- **Agente:** GPT Astra medium.

### Fase 8 · Recap y Más escuchadas (ola 3, en paralelo con 6 y 7)

- **Objetivo:** Más escuchadas con periodos 7 días/30 días/Este año/Todo, minutos y reproducciones, facetas y orden; Recap anual como historia a pantalla completa (port de `ui/RecapStoryOverlay.kt` y de las reglas de Windows) con tarjeta en Inicio. La ola 2 integrada aporta las fases **4** (cabecera de colección) y **3b** (`HomeView` reestructurada) para integrar la tarjeta en `HomeView.swift`. Datos: historial local de iOS (`ListeningClock`, índice `v5-listening-index`) más el del PC vinculado si existe.
- **Agente:** Gemini Neon medium (historia visual) + GPT Astra (agregados y pruebas).

### Fase 9 · Integración, QA y versión (ola 4)

- Verificar que las fases 0 a 8 están combinadas en `dev` en el orden de integración 0 → 1 → 3a → 2 → 4 → 5 → 3b → 6 → 7 → 8, y repetir la CI de iOS sobre `dev`. Esta fase no combina las fases: comprueba la combinación.
- QA visual (GPT terra) con las capturas de CI frente a `android-shots/`; revisión en frío (GPT `gpt-6.1-terra` high) por fase.
- **Puerta 2 (dueño, bloqueante):** artifact con capturas reales de iOS, Android y Windows lado a lado.
- iPhone físico (bloqueante, después de la Puerta 2): el dueño repite el recorrido del vídeo y prueba descargas sin conexión, Big Picture y vídeo. Lo pendiente en iPhone físico no se da por hecho desde el simulador.
- Versión y publicación **solo tras** la Puerta 2 y las pruebas del dueño en el iPhone: `package.json`, entrada de Novedades en `shared/release-notes.json`, `docs/platforms/ios/ios-native.md` actualizado y publicación del `.ipa` con `gh workflow run ios.yml --ref dev -f tag=<tag> -f publish=true`.

## Calendario y orden

El desarrollo va en olas paralelas y las ramas se combinan al cerrar cada ola. La tabla se lee en el orden de integración (0 → 1 → 3a → 2 → 4 → 5 → 3b → 6 → 7 → 8 → 9), que no es el orden de arranque dentro de una ola:

| Orden de integración | Fase | Ola y arranque |
|---|---|---|
| 0 | Fallos del vídeo | Ola 1: en paralelo, sin esperar a otra fase de la ola |
| 1 | Descargas completas | Ola 1: en paralelo |
| 3a | Componentes | Ola 1: en paralelo; el orquestador registra Inter en `project.yml` en la misma rama, antes de integrarla |
| 2 | Cáscara de Openfy | Ola 1: en paralelo; la galería de la 3a y las capturas de esta fase se conectan y verifican tras combinar la ola 1, y entonces se celebra la **Puerta 1** del dueño |
| 4 | Álbum, artista y colecciones | Ola 2: tras la Puerta 1 aprobada y la ola 1 integrada, en paralelo con 5 y 3b |
| 5 | Reproductor de Openfy | Ola 2: tras la Puerta 1 y la ola 1 integrada, en paralelo con 4 y 3b |
| 3b | Pantallas de contenido | Ola 2: tras la Puerta 1 y la ola 1 integrada, en paralelo con 4 y 5 |
| 6 | Big Picture, Escenas y motion art | Ola 3: tras integrar la ola 2, en paralelo con 7 y 8; al integrar, sus archivos compartidos van primero |
| 7 | Vídeos musicales | Ola 3: tras integrar la ola 2, en paralelo con 6 y 8; al integrar, sus archivos compartidos van **después** de los de la 6 |
| 8 | Recap y Más reproducidas | Ola 3: tras integrar la ola 2 (que aporta 4 y 3b para la tarjeta en `HomeView`), en paralelo con 6 y 7 |
| 9 | Integración, QA y versión | Ola 4: tras integrar y verificar las olas 1-3; publica solo tras la Puerta 2 y las pruebas del dueño en el iPhone |
| Aparte | A (Android y Windows reciben lo de iOS) | En su propia sesión y rama; no forma parte de este orden |

## Orquestación (sin Claude)

El plan se ejecuta sin Claude, con GPT Astra en Codex:

- **Orquestador:** GPT `gpt-6.3-astra` medium en Codex, con este archivo y la skill `orquestacion-agentes-general` como instrucciones. Crea cada worktree en `C:/Users/lelie/.codex/worktrees/openfy-ios-N/openfy` con la rama `codex/ios-paridad-fN`, revisa diffs, busca mojibake (`grep -rn "Ã\|Â\|â€"`), lanza la CI de iOS en la rama de la fase y hace el commit de la fase. Las ramas de una ola se desarrollan en paralelo y se combinan al cerrar la ola, en el orden de integración. Los agentes de fase no hacen commits ni tocan el índice.
- Cada fase lleva su propio encargo en `docs/superpowers/plans/2026-12-13-ios-paridad/` (todas escritas), con las reglas comunes en su `README.md`.
- Revisión en frío: GPT `gpt-6.1-terra` high, por decisión del dueño.
- Si un modelo se queda sin cuota, se pausa esa fase y se avisa al dueño (regla vigente).

## Información que falta del iPhone

Con los dos paquetes del dueño ya se han visto Inicio, Buscar, artista, álbum, playlist, Favoritas, Biblioteca, Más escuchadas, reproductor (portada, letras, cola, ⋯), Personalización en los cuatro temas, Ajustes y Descargas vacía. Aún no se han visto en el iPhone: Ecualizador, Transiciones, Sincronización con el PC y la pestaña Descargas con elementos. No bloquean ninguna fase.

## Notas de ejecución

- 13/12/2026: evidencia reunida por Muse Ember 1.1 (dos inventarios), Gemini Neon medium (vídeo) y GPT terra (75 capturas de Android en `Medium_Phone_API_37.0`; tema restaurado a Clásico · Sistema). El Orquestador extrajo los fotogramas con FFmpeg y escribió este plan.
- 14/12/2026: encargos de todas las fases escritos en `2026-12-13-ios-paridad/`; se repartieron archivos para que ninguna ola tenga dos escritores en el mismo archivo.
- 13/12/2026: segundo paquete del dueño (3 vídeos, 18 capturas) analizado por Gemini Neon medium (`inventory/video2-ios.md`); el plan incorpora los fallos 6-12 y las funciones nuevas de la tabla.
- Observación de las capturas: la app de Android del emulador está en inglés (idioma del sistema) y su compilación de depuración es `0.5.5-debug`; las pantallas sirven como referencia de estructura, no de textos.

## Fase A · Android y Windows reciben lo de iOS

Tras la auditoría inversa del 13/12/2026 para identificar funciones exclusivas de iOS, el dueño aprobó llevar las seis funciones a Android y, donde aplica, también a Windows, dentro de la versión `0.18.0`.

| Función | Android | Windows | Commit |
|---|---|---|---|
| Textos e i18n | Cadenas de las seis funciones | Cadenas de las funciones aplicables | `9f85329` |
| Servidor y contrato de sugerencias | Usa `searchSuggestions` en `android/provider-js` sin cambios | `GET /api/music/suggestions?q=` y contrato `search-suggestions-contract.json` | `c6eb7c7` |
| Gestos de deslizar en filas | Derecha: añadir a la cola; izquierda: favorita o «Quitar de esta playlist»; háptica, TalkBack y movimiento reducido | No aplica | `d2c9f39` |
| «Reproducir a continuación», compartir y sugerencias | Menú de canción, hoja de compartir del sistema (`music.youtube.com`) y sugerencias superpuestas | — | `08908b8` |
| «Reproducir a continuación», «Copiar enlace», sugerencias, menú ⋯ de álbum y `ShowNotice` | — | Menú de canción, copia de enlace con aviso temporal, sugerencias y menú ⋯ de álbum (`QueueInsertion.Block`) | `fe9f75e` |
| Menú ⋯ de álbum | Reproducir, Aleatorio, Reproducir a continuación, Añadir a la cola, Descargar y Acerca de este álbum | Incluido en `fe9f75e` | `a669d24` |
| Temporizador de apagado (Windows) | — | ⋯ de la cápsula y botón en el pie del reproductor expandido, fundido de 3 s y pausa (`Openfy.Core/SleepTimer.cs`) | `3191ad3` |
| Temporizador de apagado (Android) | ⋯ del reproductor expandido, `SleepTimerStore` ↔ `PlaybackService` (`playback/SleepTimer.kt`) | — | `c6395a2` |
| Versión `0.18.0`, Novedades y documentación | Novedades y guías actualizadas | Novedades y guías actualizadas | `6aac556` |

### Correcciones

| Commit | Alcance | Cambios |
|---|---|---|
| `92ff698` | Windows y contrato TS/C# | Correcciones de la revisión; el fundido no se cancela al terminar una canción; misma regla de espacios en blanco en TS y C#. |
| `b6cbed0` | Android (deslizar) | El gesto ya no desplaza la fila: barrido de color más chip. |
| `59d48cd` | Android (revisión) | Sugerencias sin cancelar el runtime (tiempo límite de 2,5 s); fundido compatible con atenuación/foco de audio; pausa al fin de canción reaplicada al cambiar de deck; relectura de playlist; normalización igual que TS/C#; tiempo restante en la hoja del temporizador. |
| `f4881c9` | Android (idioma) | Los avisos nuevos respetan el idioma elegido en la app (se leía del almacén de preferencias equivocado). |
| `c8070f0`, `440bb78` | Android (deslizar) | La fila queda quieta al deslizar (la pulsación se suelta pasado el touch slop; verificado en 0 px); el chip es opaco y desaparece al soltar. |

### Verificación

- **Capturas Android (`Medium_Phone_API_37.0`):** cuatro rondas; la app quedó en **Clásico · Sistema**.
  - Ronda 1 (`output/ios-to-android/capturas/android/informe.md`): verificó sugerencias superpuestas, menú de canción, compartir del sistema (`music.youtube.com`), «Reproducir a continuación» y opciones del temporizador. Falló el recorte al deslizar a la izquierda y el álbum falló al cargar en ese intento.
  - Ronda 2 (`output/ios-to-android/capturas/android/r2/informe.md`): verificó el tiempo restante del temporizador («Se pausa en 4:58»), la pausa en `0:00` al terminar la canción, cuatro álbumes con su menú ⋯ de seis acciones y «Acerca de este álbum», y cabeceras en Clay y Minimal. Fallaron el desplazamiento de la fila (~6–8 px), el rótulo tenue tapado por los iconos antes del umbral y los avisos de gestos en inglés.
  - Ronda 3 (`output/ios-to-android/capturas/android/r3/informe.md`): tras `f4881c9` y `c8070f0`, verificó el chip opaco en gestos cortos, los avisos en español («Añadida a la cola», «Quitada de esta playlist», «Temporizador desactivado») y títulos largos sin recortar. Persistió el desplazamiento horizontal (5–8 px) en Buscar, Biblioteca y Clay, y una superposición breve al soltar en QA.
  - Ronda 4 (`output/ios-to-android/capturas/android/r4/`): tras `440bb78`, verificó desplazamiento de la fila en 0 px y desaparición del chip al soltar.
- **Capturas Windows:** se instaló `0.18.0+1797238948` con `package-desktop.ps1` en la app del dueño.
  - El QA con computer use sobre la instalación real (`output/cu-qa/2026-12-14-0.18.0/informe.md`) se detuvo en el paso B2 porque la entrada del usuario lo interrumpía; solo confirmó la versión (`v0.18.0 · #1797238948`).
  - El QA pasó a una instancia aislada (`--data-dir`/`--state-dir` temporales, puerto `4191`) conducida por UI Automation (`output/cu-qa/2026-12-14-0.18.0-aislada/informe.md`): **14 OK, 0 FAIL** (7 pasos no ejecutables por límites de UIA).
  - Verificado: Novedades y Ajustes (`0.18.0`, `#1797238948`), menú ⋯ de canción («Reproducir a continuación» y «Copiar enlace»), aviso «Enlace copiado» con URL de YouTube Music, orden en la cola, menú ⋯ de álbum con sus 6 acciones, «Acerca de este álbum» y «23 canciones añadidas a la cola», temporizador de 5 min (aviso, marca activa y desactivación), «Al terminar la canción» esperando el final real de una pista (siguiente canción pausada en `0:00`), y regresión de Inicio, Biblioteca, Letras, Ajustes y controles (pausar, reanudar, siguiente).
- **Pendiente de verificación:**
  - Sugerencias de búsqueda en Windows: el endpoint responde bien (`/api/music/suggestions?q=bad%20bu` devolvió 6 términos), pero la lista nunca apareció en la instancia aislada, probablemente porque esa ventana nunca estuvo activa y el código cierra las sugerencias al desactivarse (`MainWindow.Shell.cs`, `WindowActivationState.Deactivated`). Comprobación manual del dueño (14/12): en el primer intento no aparecen ni las sugerencias ni los resultados, y en el segundo sí. El registro de sesión muestra que las sugerencias llegaron (200, 220 ms) sin mostrarse y que las cuatro búsquedas se cancelaron a los ~370 ms. Corregido: `bca385f` (los espacios ya no cancelan la búsqueda) y `bd8ad5a` (WinUI entrega `TextChanged` de forma asíncrona; los eventos posteriores con el mismo texto cancelaban la búsqueda pendiente y cerraban las sugerencias; la cancelación de resultados ya existía en `dev`). Con 0.18.0+1797243359 el dueño confirmó sugerencias y resultados al primer intento (14/12). `c629772` deja en el registro de sesión el motivo cuando una lista de sugerencias no se abre.
  - Etiqueta del temporizador en el pie del reproductor expandido de Windows: no está expuesta a UIA; la segunda pasada se cortó por el límite de cuota de GPT.
  - Barra de progreso (seek), minirreproductor y controles del reproductor expandido en Windows: no se pueden conducir por UIA.
  - Android: no se verificaron las acciones personalizadas de TalkBack en dispositivo, no se observó el fundido suave durante los 5 min completos y no se volvieron a medir Biblioteca ni Clay tras `440bb78`.
- **Pruebas:**
  - `npm test`: 1220 pasando. Únicos fallos: `branding.test.ts` (finales CRLF en los iconos del worktree; falla igual en un `HEAD` limpio) y `spotify-export.test.ts` (timeouts bajo carga; en solitario pasa 25/25).
  - `dotnet test desktop/Openfy.Tests`: 587/587.
  - Android Gradle: 286 pruebas unitarias pasando.

### Notas de ejecución

- **Cuota:** GPT estuvo sin cuota del 13/12 a las 22:00 al 14/12 a las 00:47 (el dueño eligió esperar) y volvió a agotarla el 14/12 (se restablece a las 5:50), lo que cortó la segunda pasada de Windows.
- **Agentes:** Muse Ember 1.1 (ubicación); Gemini Neon medium (servidor, deslizar, menú de álbum, documentación, rediseño del deslizar y su primera corrección); GPT Astra medium (lógica Android, Windows, temporizadores, correcciones de la revisión y causa raíz final del desplazamiento de la fila: el primer `MOVE` llegaba a `MotionPressScaleNode` antes de que el padre lo consumiera); GPT terra (capturas Android y QA aislado de Windows); Haiku (QA con computer use, interrumpido).
- **Integraciones del Orquestador:** tres cambios directos: las claves de idioma, el cableado de `vm.removeFromPlaylist` al gesto de deslizar y la corrección del almacén de idioma en `f4881c9`.
- **Sandbox de Codex:** dos fallos (uno al crear un proceso); el reintento funcionó.
- **Compatibilidad con «Cruce»:** esa rama aún no estaba en `dev`, así que no se tocaron `FullPlayer.kt`, `MobileBigPicture.kt`, `SettingsScreen.kt`, `PlayerWindow.Automix.cs`, `MainWindow.Settings.cs` ni `App.xaml.cs`. `git merge-tree` contra su rama sale sin conflictos salvo, previsiblemente, la versión y Novedades.
