# Matriz de funciones y archivos

> **Plan:** [`../2026-12-25-macos-1.0.0-beta.md`](../2026-12-25-macos-1.0.0-beta.md) | **Base leída:** unión de `dev` `9fb38f5d` y `origin/dev` `2d32641f` (2026-12-26)

Cada fila se cierra con su prueba. El bloque A la revisa contra la base definitiva y añade lo que haya cambiado. Estados: `Pendiente`, `Hecha`, `Probada`, `No comprobable sin Mac`.

Las pruebas `V01` a `V16` son los recorridos de [videos.md](videos.md). Los contratos están en `tests/fixtures/`. Las pruebas que terminan en `Tests` y no existen hoy se crean en el bloque indicado.

## Funciones


### Inicio y navegación

| ID | Función | iOS | En Mac | Bloque | Prueba | Estado |
|---|---|---|---|---|---|---|
| F001 | Inicio con saludo, accesos y secciones «Sugerencias para ti», «Escuchado recientemente» y «Tus favoritas y playlists» | `Home/HomeView.swift` | Rejilla y carruseles con flechas | C1 | HomeModelTests · V02 | Pendiente |
| F002 | Estado vacío «Empieza con tu música» | `Home/HomeView.swift` | Igual, con «Importar archivos» y «Traer desde el iPhone» | C1 | V01 | Pendiente |
| F003 | Descubrimiento, caché y sin conexión | `Home/Discovery.swift` | Sin cambios | B1 | DiscoveryTests | Pendiente |
| F004 | Recientes por contexto | `Home/RecentContexts.swift` | Sin cambios | B1 | LibraryQueryAndHistoryTests | Pendiente |
| F005 | Tarjeta de Tu resumen y mejores momentos | `Recap/RecapHomeCard.swift` | Tarjeta ancha y entrada en la barra lateral | C1 | V10 | Pendiente |
| F006 | Pestañas Inicio, Buscar, Biblioteca y Descargas | `UI/Shell/OpenfyTabBar.swift` | Barra lateral | C1 | V02 | Pendiente |
| F007 | Historial de navegación por sección y gesto de volver | `UI/RootView.swift` | Pila por sección, ⌘[ ⌘], botones laterales y dos dedos | C1 | ShellTests · V04 | Pendiente |
| F008 | Cabecera de página con Ajustes y aviso de actualización | `UI/Shell/OpenfyPageHeader.swift` | Barra de herramientas | C1 | V11 | Pendiente |
| F009 | Aviso «Biblioteca temporal» si la base no abre | `UI/RootView.swift` | Igual | C1 | Base dañada (estabilidad) | Pendiente |
| F010 | Enlaces openfy:// | No existe | Esquema registrado en iOS y Mac; pair pide confirmación | C5 | V01 | Pendiente |

### Buscar

| ID | Función | iOS | En Mac | Bloque | Prueba | Estado |
|---|---|---|---|---|---|---|
| F011 | Texto inicial, mínimo de dos caracteres y búsqueda con espera | `UI/SearchView.swift` | Campo con ⌘F y ⌘K | C1 | SearchAndDetailTests · V02 | Pendiente |
| F012 | Recientes con quitar y borrar todo | `Search/RecentSearches.swift` | Lista bajo el campo | C1 | recent-searches-contract | Pendiente |
| F013 | Sugerencias | `Search/SearchSuggestions.swift` | Navegables con flechas e Intro | C1 | search-suggestions-contract | Pendiente |
| F014 | Filtros Todo, Canciones, Vídeos, Artistas, Álbumes | `UI/SearchView.swift` | Selector segmentado | C1 | V02 | Pendiente |
| F015 | Resultado más relevante, vistas previas y paginación | `UI/SearchView.swift` | Dos columnas desde 1000 pt | C1 | V02 | Pendiente |
| F016 | Cargando, sin resultados, sin conexión y reintentar | `UI/SearchView.swift` | Igual | C1 | V16 | Pendiente |
| F017 | Reconocer canción | `UI/RecognitionSheet.swift` | Excluido | — | platform-parity | Excluida |

### Biblioteca

| ID | Función | iOS | En Mac | Bloque | Prueba | Estado |
|---|---|---|---|---|---|---|
| F018 | Selector de secciones | `UI/LibraryView.swift` | Selector y barra lateral | C1 | LibraryPresentationTests · V03 | Pendiente |
| F019 | Filtros y orden: origen, estado, solo descargadas, solo favoritas, descendente, restablecer | `UI/LibraryFilterSheet.swift` | Menú emergente | C1 | CollectionFilterAndDetailTests | Pendiente |
| F020 | Reproducir y aleatorio de la selección | `UI/LibraryView.swift` | Botones de cabecera | C1 | V03 | Pendiente |
| F021 | Crear playlist con validación de nombre | `UI/LibraryView.swift` | Hoja y ⌘N | C1 | LibraryRepositoryTests | Pendiente |
| F022 | Importar archivos mp3, m4a, aac y flac | `UI/AudioFileImporter.swift` | ⌘O, arrastrar a la ventana o al Dock | C3 | LibraryRepositoryTests · V14 | Pendiente |
| F023 | Biblioteca vacía y sin coincidencias | `UI/LibraryView.swift` | Igual | C1 | V01 | Pendiente |
| F024 | Colecciones locales de álbum y artista | `UI/LocalCollectionView.swift` | Página con tabla | C1 | LibraryPresentationTests | Pendiente |
| F025 | Exportar e importar biblioteca JSON | `UI/SettingsView.swift` | Paneles de guardar y abrir | C1 | LibraryRepositoryTests | Pendiente |
| F026 | Más reproducidas: canciones, artistas y álbumes; 7 días, 30 días, este año y todo | `UI/MostPlayedView.swift` | Podio y listas en columnas | C1 | LibraryQueryAndHistoryTests · V03 | Pendiente |
| F027 | Historial | `UI/LibraryView.swift` | Página en la barra lateral | C1 | LibraryQueryAndHistoryTests | Pendiente |

### Canciones y colecciones

| ID | Función | iOS | En Mac | Bloque | Prueba | Estado |
|---|---|---|---|---|---|---|
| F028 | Fila: portada, título, artista, estado de descarga y favorita | `UI/SongRowView.swift` | Tabla con columnas y selección múltiple | C1 | DownloadPerformanceTests · V03 | Pendiente |
| F029 | Menú: favorita, a continuación, cola, álbum, artista, playlist, compartir y descarga según su estado | `UI/SongActionsMenu.swift` | Menú contextual nativo, también con varias | C1 | V04 | Pendiente |
| F030 | Menú en playlist: subir, bajar y quitar | `UI/SongActionsMenu.swift` | Igual, y arrastrar | C1 | CollectionRulesTests | Pendiente |
| F031 | Eliminar archivo local de la biblioteca | `UI/SongActionsMenu.swift` | Igual, con confirmación | C1 | LibraryRepositoryTests | Pendiente |
| F032 | Deslizar para añadir a la cola o quitar | `UI/Detail/CollectionSwipeRow.swift` | Botones al pasar el puntero y tecla Supr | C1 | V04 | Pendiente |
| F033 | Añadir a playlist y crear una nueva | `UI/SongActionsMenu.swift` | Submenú, hoja y soltar en la barra lateral | C1 | V04 | Pendiente |
| F034 | Favoritas: reproducir, aleatorio, descargar, mantener descargadas | `UI/FavoritesView.swift` | Página con tabla | C1 | CollectionDownloadTests | Pendiente |
| F035 | Playlist: portada, renombrar, eliminar, reordenar, mantener descargada y vacía | `UI/PlaylistDetailView.swift` | Página con tabla | C1 | CollectionRulesTests · V04 | Pendiente |
| F036 | Álbum: tinte, créditos, nota, portada animada, guardar, descargar y más | `UI/Detail/AlbumPage.swift` | Cabecera horizontal | C1 | DetailTintContractTests · SavedAlbumsTests · V04 | Pendiente |
| F037 | Artista: tema, populares, último lanzamiento, álbumes, singles, vídeos y fans también escuchan | `UI/Detail/ArtistPage.swift` | Cabecera ancha y rejillas | C1 | artist-theme-contract · V04 | Pendiente |
| F038 | Discografía y todas las canciones | `UI/Detail/DetailSections.swift` | Páginas de la pila | C1 | SearchAndDetailTests | Pendiente |
| F039 | Filtro y orden dentro de una colección | `UI/Detail/CollectionFilterModel.swift` | Campo en la cabecera | C1 | CollectionFilterAndDetailTests | Pendiente |
| F040 | Esqueletos de carga | `UI/Components/LoadingSkeletons.swift` | Igual | C1 | V16 | Pendiente |

### Descargas

| ID | Función | iOS | En Mac | Bloque | Prueba | Estado |
|---|---|---|---|---|---|---|
| F041 | Cola: descargar, pausar, reanudar, reintentar y verificación | `UI/DownloadsView.swift` | Página con progreso por fila | C1 | DownloadManagerTests | Pendiente |
| F042 | Se mantienen descargadas y dejar de actualizar | `UI/DownloadsView.swift` | Igual | C1 | CollectionDownloadTests | Pendiente |
| F043 | Eliminar una y borrar todas con tamaño | `UI/Shell/DownloadRemoval.swift` | Diálogo; el texto dice «de esta Mac» | C1 | DownloadManagerTests | Pendiente |
| F044 | Portadas y letras sin conexión | `Downloads/OfflineArtwork.swift` | Sin cambios | B1 | DownloadManagerTests | Pendiente |
| F045 | Continuar al cerrar la ventana | `Downloads/DownloadManager.swift` | Sigue mientras la app esté abierta | B1 | Situaciones bruscas | Pendiente |

### Reproducción

| ID | Función | iOS | En Mac | Bloque | Prueba | Estado |
|---|---|---|---|---|---|---|
| F046 | Transporte, posición, aleatorio de tres estados y repetición | `Playback/PlaybackController.swift` | Sin cambios | B1 | PlayerQueueTests · V05 | Pendiente |
| F047 | Restaurar sesión en pausa | `Playback/PlaybackController.swift` | Igual | B1 | PlaybackReadinessTests | Pendiente |
| F048 | Cola: a continuación, reordenar, quitar y siguiente ronda | `UI/QueueView.swift` | Panel derecho | C2 | PlayerQueueTests · V05 | Pendiente |
| F049 | Temporizador por minutos y al terminar la canción | `Playback/SleepTimer.swift` | Menú del reproductor | C2 | PlayerQueueTests | Pendiente |
| F050 | Recuperación de fallos y tarjeta de error | `Playback/QueueRecovery.swift` | Igual | C2 | queue-recovery-contract · V16 | Pendiente |
| F051 | Escucha y 90 % | `Library/ListeningClock.swift` | Igual, con tiempo heredado | B2 | ListeningContractTests | Pendiente |
| F052 | Centro de control, teclas multimedia y favorita | `Playback/NowPlaying.swift` | Con playbackState | B1 | RemotePlaybackTests | Pendiente |
| F053 | Pérdida de la salida e interrupciones | `Playback/AudioSessionCoordinator.swift` | Core Audio y reposo | B1 | Situaciones bruscas | Pendiente |
| F054 | Volumen y silencio de la app | No existe | Mini, ampliado, menú y atajos | C2 | MacVolumeTests | Pendiente |
| F055 | AirPlay | `UI/AirPlayButton.swift` | AVRoutePickerView de AppKit | C2 | validacion-mac | Pendiente |
| F056 | Mini reproductor | `UI/MiniPlayerView.swift` | Flotante en la ventana | C1 | V05 | Pendiente |
| F057 | Reproductor ampliado con «Reproduciendo desde» | `UI/PlayerView.swift` | Cubre la ventana | C2 | ImmersiveLayoutContractTests · V05 | Pendiente |
| F058 | Fondo ambiental reactivo | `UI/Player/AmbientBackground.swift` | Igual, sin dibujar si no se ve | C2 | AmbientContractTests | Pendiente |
| F059 | Onda de progreso | `UI/Player/WavyProgress.swift` | Igual, con puntero y teclado | C2 | V05 | Pendiente |
| F060 | Letras sincronizadas, por palabra, seguir y reintentar | `UI/LyricsView.swift` | Panel; clic en una línea para saltar | C2 | LyricsContractTests · LyricsMotionTests · V05 | Pendiente |
| F061 | Resolución y caché de letras | `Lyrics/LyricsRepository.swift` | Sin cambios | B1 | LyricsRepositoryTests | Pendiente |
| F062 | Portada animada | `Motion/LoopingVideoView.swift` | Álbum y reproductor | C2 | MotionArtTests | Pendiente |
| F063 | Longitud doblada de Apple | `Library/SongLength.swift` | Sin cambios | B1 | song-length-contract | Pendiente |

### Mixup, vídeo y ecualizador

| ID | Función | iOS | En Mac | Bloque | Prueba | Estado |
|---|---|---|---|---|---|---|
| F064 | Crossfade, AutoMix, duración inteligente o manual | `Playback/MixEngine.swift` | Sin cambios | B1 | MixPlaybackTests · V06 | Pendiente |
| F065 | Análisis local y en streaming | `Playback/MixAnalysisScheduler.swift` | Sin cambios; pausa con batería baja | B1 | MixScanTests · MixGridTests | Pendiente |
| F066 | Cruce en tres disposiciones | `UI/MixCrossSceneView.swift` | Marco horizontal | C2 | MixSceneContractTests · V06 | Pendiente |
| F067 | Ajuste «Analizar también con datos móviles» | `UI/TransitionsSettingsView.swift` | Se muestra como «con conexiones de uso medido» | C1 | MixStoreTests | Pendiente |
| F068 | Vídeo musical, solo audio, subtítulos y cola | `UI/Player/MusicVideoStage.swift` | Escenario y pantalla completa | C2 | MusicVideoContractTests · V07 | Pendiente |
| F069 | Ecualizador de 10 bandas, preamplificador y preajustes | `UI/EqualizerView.swift` | Página de Ajustes | C1 | AudioEffectsTests | Pendiente |
| F070 | Ajustar volumen entre canciones | `Playback/Loudness.swift` | Sin cambios | B1 | audio-effects-contract | Pendiente |

### Big Picture, Escenas y Recap

| ID | Función | iOS | En Mac | Bloque | Prueba | Estado |
|---|---|---|---|---|---|---|
| F071 | Big Picture clásico, reposo, dock y A continuación | `UI/BigPicture/BigPictureView.swift` | Ventana a pantalla completa | C2 | V08 | Pendiente |
| F072 | Letra cinética | `UI/BigPicture/KineticLyrics.swift` | Sin cambios | C2 | KineticLyricsContractTests | Pendiente |
| F073 | Escenas: 9 fondos y 22 variantes, 2D y 3D | `UI/BigPicture/SceneStudio.swift` | Modo Mac a 60 fps | C2 | SceneStudioTests · V09 | Pendiente |
| F074 | Editor con Escenas, Color y Estilo | `UI/BigPicture/SceneStudio.swift` | En Ajustes y en el reproductor | C2 | V09 | Pendiente |
| F075 | Respaldo nativo de tres escenas | `UI/BigPicture/BigPictureScenes.swift` | Igual | C2 | Caída de WebKit (estabilidad) | Pendiente |
| F076 | Espectro para escenas | `Playback/SceneSpectrum.swift` | Sin cambios | B1 | SceneStudioTests | Pendiente |
| F077 | Tu resumen anual y mensual | `Recap/RecapWebView.swift` | Ventana con teclado | C2 | RecapScenariosTests · V10 | Pendiente |
| F078 | Guardar y compartir imagen, GIF y vídeo | `Recap/RecapMovieExport.swift` | Panel de guardar y menú compartir | C2 | RecapMovieExportTests | Pendiente |
| F079 | Cierre seguro del Recap | `Recap/RecapSchemeHandler.swift` | Se hereda corregido | B1 | RecapSchemeHandlerTests | Pendiente |

### Ajustes y personalización

| ID | Función | iOS | En Mac | Bloque | Prueba | Estado |
|---|---|---|---|---|---|---|
| F080 | Tema, color de presets o personalizado y modo claro, oscuro o sistema | `UI/PersonalizationView.swift` | Página de Ajustes | C1 | ThemeStoreTests · PaletteContractTests · V11 | Pendiente |
| F081 | Fuente, logotipo e idioma | `UI/PersonalizationView.swift` | Icono solo con la app abierta | C1 | AppearancePreferencesTests | Pendiente |
| F082 | Disposición de Cruce | `UI/PersonalizationView.swift` | Igual | C1 | V11 | Pendiente |
| F083 | Posición de la cola, movimiento ambiente, portada animada, animaciones y estilo de Big Picture | `UI/PlaybackAppearanceView.swift` | Igual | C1 | PlaybackAppearancePreferencesTests | Pendiente |
| F084 | Importar desde Spotify: guía, archivo, coincidencias, pausar, reanudar, omitir y manual | `UI/SpotifyImportView.swift` | Página; abre .zip y carpeta | C1 | SpotifyExportTests · SpotifyImportStoreTests | Pendiente |
| F085 | Novedades y aviso tras actualizar | `App/ReleaseNotes.swift` | Página y hoja | C1 | release-notes-contract | Pendiente |
| F086 | Reportar un error y sugerir una mejora | `UI/ContactView.swift` | Mail con adjunto o Descargas | C1 | ContactReportTests · V12 | Pendiente |
| F087 | Alertas con motivo y acción | `Shared/Alerts.swift` | Igual, con Reintentar en todos | C1 | alerts-contract · V12 | Pendiente |
| F088 | Reintentar en errores que no son de reproducción | `UI/Shell/Notices.swift` | Se completa en iOS | C5 | PlayerGestureAndNoticeTests | Pendiente |
| F089 | Compartir logs | `App/DiagnosticsLog.swift` | Menú Ayuda y Ajustes | C3 | ContactReportTests | Pendiente |
| F090 | Prueba de YouTube con 10 canciones | `UI/AccessSeriesView.swift` | Página de diagnóstico | C1 | AudioStartupTraceTests | Pendiente |
| F091 | Avisos de terceros, versión y compilación | `UI/SettingsView.swift` | Acerca de | C1 | V11 | Pendiente |
| F092 | Actualizaciones de GitHub y comprobación diaria | `UI/GitHubUpdatesView.swift` | DMG verificado | C3 | MacUpdatesTests | Pendiente |

### Escritorio

| ID | Función | iOS | En Mac | Bloque | Prueba | Estado |
|---|---|---|---|---|---|---|
| F093 | Barra de menús completa | No existe | Comandos y estados | C3 | ShortcutsMacTests · V14 | Pendiente |
| F094 | Atajos de teclado y ratón | No existe | Mapa mac del contrato y guía | C3 | shortcuts-contract | Pendiente |
| F095 | Icono en la barra de menús | No existe | Panel con transporte | C3 | V14 | Pendiente |
| F096 | Minirreproductor | No existe | Panel flotante | C3 | V14 | Pendiente |
| F097 | Abrir al iniciar sesión | No existe | SMAppService | C3 | validacion-mac | Pendiente |
| F098 | Discord | No existe | Reglas de Windows | C3 | MacDiscordTests | Pendiente |
| F099 | Menú del Dock | No existe | Transporte y canción actual | C3 | V14 | Pendiente |
| F100 | App Intents | No existe | Mac e iPhone | C3 · C5 | LinkIntentsTests | Pendiente |
| F101 | Vigilante de bloqueos y memoria | `App/CrashDiagnostics.swift` | Diagnóstico local | B3 | MacWatchdogTests | Pendiente |

### iPhone y Mac

| ID | Función | iOS | En Mac | Bloque | Prueba | Estado |
|---|---|---|---|---|---|---|
| F102 | Vincular con un toque y número | `UI/PairingView.swift` | Aceptar en los dos | C4 · C5 | openfy-link-contract · V01 | Pendiente |
| F103 | Vincular con QR, código o dirección | `UI/PairingView.swift` | QR para iPhone o Android | C1 · C5 | LanSyncContractTests · V01 | Pendiente |
| F104 | Tus equipos: estado, preferencias, historial y desvincular | `UI/SyncSettingsView.swift` | Página Tus equipos | C1 · C5 | SyncClientTests | Pendiente |
| F105 | Varios vínculos a la vez | `Sync/SQLiteSyncStore.swift` | PC opcional | B2 | SyncLinksMigrationTests | Pendiente |
| F106 | Servidor de sincronización para iPhone y Android | No existe | Rutas sync/v1 | C4 | MacSyncServerTests | Pendiente |
| F107 | Traer todo desde el iPhone | No existe | Copia con progreso | C4 · C5 | V01 | Pendiente |
| F108 | Continuar en el otro equipo | No existe | Traspaso en dos fases | C4 · C5 | HandoffTests · V15 | Pendiente |
| F109 | Aviso para continuar | No existe | Mini y barra de menús | C1 · C3 · C5 | V15 | Pendiente |
| F110 | Reproducir en… | No existe | Selector de dispositivo | C2 · C5 | V15 | Pendiente |
| F111 | Control remoto | No existe | Transporte, cola, letra y Big Picture | C4 · C5 | RemoteControlTests · V15 | Pendiente |
| F112 | Copiar y reproducir archivos entre equipos | No existe | SHA-256 y Range | C4 · C5 | LinkFilesTests | Pendiente |
| F113 | Una sola escucha por traspaso | `Library/ListeningClock.swift` | Tiempo heredado | B2 | ListeningContractTests | Pendiente |
| F114 | Reconexión, suspensión y cortes | `Sync/SyncCoordinator.swift` | Mensajes claros | C4 · C5 | V16 | Pendiente |

## Archivos de `ios/Openfy`

- **Compartido:** compila igual en Mac.
- **Adaptado:** compartido, con cambios solo por `Platform/` o `#if os(macOS)`. El bloque B1 lo deja compilando; el responsable termina su aspecto.
- **Sustituido:** la Mac lo excluye y usa su propio archivo. iOS lo conserva.
- **Excluido:** no existe en Mac.

El responsable es el único que puede editarlo durante el bloque C. «Congelado» exige pasar por el Orquestador.

| Archivo | Disposición | Archivo de Mac | Responsable |
|---|---|---|---|
| `App/CrashDiagnostics.swift` | Compartido | — | B3, después congelado |
| `App/DiagnosticsLog.swift` | Adaptado | — | C3 |
| `App/OpenfyApp.swift` | Sustituido | `macos/Openfy/App/OpenfyMacApp.swift` | Orquestador |
| `App/OrientationLock.swift` | Excluido | — | Congelado |
| `App/ReleaseNotes.swift` | Compartido | — | B1, después congelado |
| `App/ScreenshotFixtures.swift` | Adaptado | — | B3; en D, Sonnet |
| `CarPlay/CarPlayLibrary.swift` | Excluido | — | Congelado |
| `CarPlay/CarPlaySceneDelegate.swift` | Excluido | — | Congelado |
| `Downloads/DownloadManager.swift` | Compartido | — | B1, después congelado |
| `Downloads/OfflineArtwork.swift` | Compartido | — | B1, después congelado |
| `Home/Discovery.swift` | Compartido | — | B1, después congelado |
| `Home/HomeCards.swift` | Compartido | — | C1 |
| `Home/HomeModel.swift` | Compartido | — | B1, después congelado |
| `Home/HomeView.swift` | Sustituido | `macos/Openfy/Pages/HomePage.swift` | C5 |
| `Home/RecentContexts.swift` | Compartido | — | B1, después congelado |
| `Library/CollectionRules.swift` | Compartido | — | B1, después congelado |
| `Library/LibraryDatabase.swift` | Compartido | — | B2, después congelado |
| `Library/LibraryModels.swift` | Compartido | — | B2, después congelado |
| `Library/LibraryQuery.swift` | Compartido | — | B1, después congelado |
| `Library/LibraryRepository.swift` | Compartido | — | B2, después congelado |
| `Library/ListeningClock.swift` | Compartido | — | B2, después congelado |
| `Library/SQLiteLyricsCache.swift` | Compartido | — | B1, después congelado |
| `Library/SavedAlbums.swift` | Compartido | — | B1, después congelado |
| `Library/SongLength.swift` | Compartido | — | B1, después congelado |
| `Lyrics/EmbeddedLyrics.swift` | Compartido | — | B1, después congelado |
| `Lyrics/LrcParser.swift` | Compartido | — | B1, después congelado |
| `Lyrics/LrclibClient.swift` | Compartido | — | B1, después congelado |
| `Lyrics/LyricsActive.swift` | Compartido | — | B1, después congelado |
| `Lyrics/LyricsMatching.swift` | Compartido | — | B1, después congelado |
| `Lyrics/LyricsModel.swift` | Compartido | — | B1, después congelado |
| `Lyrics/LyricsModels.swift` | Compartido | — | B1, después congelado |
| `Lyrics/LyricsMotion.swift` | Compartido | — | B1, después congelado |
| `Lyrics/LyricsRepository.swift` | Compartido | — | B1, después congelado |
| `Lyrics/Lyricsfile.swift` | Compartido | — | B1, después congelado |
| `Lyrics/NetworkReachability.swift` | Compartido | — | B1, después congelado |
| `Mix/FragmentedAAC.swift` | Compartido | — | B1, después congelado |
| `Mix/MixAnalysis.swift` | Compartido | — | B1, después congelado |
| `Mix/MixGrid.swift` | Compartido | — | B1, después congelado |
| `Mix/MixScan.swift` | Compartido | — | B1, después congelado |
| `Mix/MixScene.swift` | Compartido | — | B1, después congelado |
| `Mix/StreamMixAnalyzer.swift` | Compartido | — | B1, después congelado |
| `Motion/AppleMotion.swift` | Compartido | — | B1, después congelado |
| `Motion/LockScreenAmbient.swift` | Excluido | — | Congelado |
| `Motion/LoopingVideoView.swift` | Adaptado | — | C2 |
| `Motion/MotionArtStore.swift` | Compartido | — | B1, después congelado |
| `Playback/AudioEffects.swift` | Compartido | — | B1, después congelado |
| `Playback/AudioEffectsTap.swift` | Compartido | — | B1, después congelado |
| `Playback/AudioSessionCoordinator.swift` | Sustituido | `macos/Openfy/App/AudioOutputCoordinator.swift` | Congelado |
| `Playback/AudioStartupTrace.swift` | Compartido | — | B1, después congelado |
| `Playback/EndingListener.swift` | Compartido | — | B1, después congelado |
| `Playback/Equalizer.swift` | Compartido | — | B1, después congelado |
| `Playback/EqualizerPresets.swift` | Compartido | — | B1, después congelado |
| `Playback/IndexedAudio.swift` | Compartido | — | B1, después congelado |
| `Playback/Loudness.swift` | Compartido | — | B1, después congelado |
| `Playback/MixAnalysisScheduler.swift` | Compartido | — | B1, después congelado |
| `Playback/MixEngine.swift` | Compartido | — | B1, después congelado |
| `Playback/MixLibraryScan.swift` | Compartido | — | B1, después congelado |
| `Playback/MixSettings.swift` | Compartido | — | B1, después congelado |
| `Playback/MixStallTrace.swift` | Adaptado | — | B1, después congelado |
| `Playback/MixStore.swift` | Compartido | — | B1, después congelado |
| `Playback/MusicVideoPlayer.swift` | Compartido | — | B1, después congelado |
| `Playback/MusicVideoSync.swift` | Compartido | — | B1, después congelado |
| `Playback/NowPlaying.swift` | Adaptado | — | B1, después congelado |
| `Playback/NowPlayingMotion.swift` | Excluido | — | Congelado |
| `Playback/PlaybackController.swift` | Compartido | — | B1, después congelado |
| `Playback/QueueRecovery.swift` | Compartido | — | B1, después congelado |
| `Playback/QueueState.swift` | Compartido | — | B1, después congelado |
| `Playback/SceneSpectrum.swift` | Compartido | — | B1, después congelado |
| `Playback/SleepTimer.swift` | Compartido | — | B1, después congelado |
| `Playback/TempoHandoff.swift` | Compartido | — | B1, después congelado |
| `Playback/Track+Library.swift` | Compartido | — | B1, después congelado |
| `Playback/YouTubeResourceLoader.swift` | Compartido | — | B1, después congelado |
| `Provider/Catalog.swift` | Compartido | — | B1, después congelado |
| `Provider/DecipherSandbox.swift` | Compartido | — | B1, después congelado |
| `Provider/ProviderHTTP.swift` | Compartido | — | B1, después congelado |
| `Provider/ProviderModels.swift` | Compartido | — | B1, después congelado |
| `Provider/ProviderRuntime.swift` | Compartido | — | B1, después congelado |
| `Recap/Recap.swift` | Compartido | — | B1, después congelado |
| `Recap/RecapAudioPlayer.swift` | Adaptado | — | C2 |
| `Recap/RecapBridge.swift` | Compartido | — | B1, después congelado |
| `Recap/RecapHighlight.swift` | Compartido | — | C1 |
| `Recap/RecapHomeCard.swift` | Compartido | — | C1 |
| `Recap/RecapMovieExport.swift` | Compartido | — | C2 |
| `Recap/RecapRepository.swift` | Compartido | — | B1, después congelado |
| `Recap/RecapSchemeHandler.swift` | Compartido | — | B1, después congelado |
| `Recap/RecapStoryView.swift` | Sustituido | `macos/Openfy/BigPicture/RecapWindow.swift` | C5 |
| `Recap/RecapWebView.swift` | Adaptado | — | C2 |
| `Recognize/Microphone.swift` | Excluido | — | Congelado |
| `Recognize/RecognitionClient.swift` | Excluido | — | Congelado |
| `Recognize/RecognitionModel.swift` | Excluido | — | Congelado |
| `Search/DetailModel.swift` | Compartido | — | B1, después congelado |
| `Search/RecentSearches.swift` | Compartido | — | B1, después congelado |
| `Search/SearchModel.swift` | Compartido | — | B1, después congelado |
| `Search/SearchSuggestions.swift` | Compartido | — | B1, después congelado |
| `Shared/Alerts.swift` | Compartido | — | B1, después congelado |
| `Shared/Ambient.swift` | Compartido | — | B1, después congelado |
| `Shared/ArtworkUrls.swift` | Compartido | — | B1, después congelado |
| `Shared/ContactReport.swift` | Compartido | — | C1 |
| `Shared/ImmersiveLayout.swift` | Compartido | — | B1, después congelado |
| `Spotify/SpotifyExport.swift` | Compartido | — | B1, después congelado |
| `Spotify/SpotifyImportStore.swift` | Compartido | — | B1, después congelado |
| `Spotify/SpotifyImporter.swift` | Adaptado | — | B1, después congelado |
| `Sync/LanDiscovery.swift` | Compartido | — | C5 |
| `Sync/PairingPayload.swift` | Compartido | — | B2, después congelado |
| `Sync/PinnedSession.swift` | Compartido | — | C5 |
| `Sync/SQLiteSyncStore.swift` | Compartido | — | B2, después congelado |
| `Sync/SpkiPin.swift` | Compartido | — | B2, después congelado |
| `Sync/SyncClient.swift` | Compartido | — | C5 |
| `Sync/SyncCoordinator.swift` | Compartido | — | C5 |
| `Sync/SyncEvents.swift` | Compartido | — | C5 |
| `Sync/SyncWire.swift` | Compartido | — | B2, después congelado |
| `Theme/AppearancePreferences.swift` | Adaptado | — | C1 |
| `Theme/ClayTint.swift` | Adaptado | — | C1 |
| `Theme/Palette.swift` | Compartido | — | C1 |
| `Theme/ThemeStore.swift` | Compartido | — | C1 |
| `Theme/ThemeSurfaces.swift` | Adaptado | — | C1 |
| `Theme/ThemeTokens.swift` | Adaptado | — | C1 |
| `Theme/ThemesGenerated.swift` | Compartido | — | C1 |
| `UI/AccessSeriesView.swift` | Sustituido | `macos/Openfy/Settings/AudioTestPage.swift` | C5 |
| `UI/AirPlayButton.swift` | Sustituido | `macos/Openfy/Player/AirPlayPicker.swift` | C5 |
| `UI/ArtworkView.swift` | Adaptado | — | C1 |
| `UI/AudioFileImporter.swift` | Compartido | — | C3 |
| `UI/BigPicture/BigPictureScenes.swift` | Adaptado | — | C2 |
| `UI/BigPicture/BigPictureView.swift` | Sustituido | `macos/Openfy/BigPicture/BigPictureWindow.swift` | C5 |
| `UI/BigPicture/KineticLyrics.swift` | Compartido | — | C2 |
| `UI/BigPicture/SceneStudio.swift` | Adaptado | — | C2 |
| `UI/Components/CollectionHeader.swift` | Adaptado | — | C1 |
| `UI/Components/ComponentsGallery.swift` | Adaptado | — | C1 |
| `UI/Components/LoadingSkeletons.swift` | Compartido | — | C1 |
| `UI/Components/NativeTypography.swift` | Adaptado | — | C1 |
| `UI/Components/OpenfyButtons.swift` | Compartido | — | C1 |
| `UI/Components/OpenfyCards.swift` | Compartido | — | C1 |
| `UI/Components/OpenfySectionHeader.swift` | Compartido | — | C1 |
| `UI/Components/OpenfySheetMenu.swift` | Adaptado | — | C1 |
| `UI/Components/OpenfyType.swift` | Adaptado | — | C1 |
| `UI/ContactView.swift` | Adaptado | — | C1 |
| `UI/Detail/AlbumPage.swift` | Sustituido | `macos/Openfy/Pages/AlbumPage.swift` | C5 |
| `UI/Detail/ArtistPage.swift` | Sustituido | `macos/Openfy/Pages/ArtistPage.swift` | C5 |
| `UI/Detail/CollectionFilterModel.swift` | Adaptado | — | C1 |
| `UI/Detail/CollectionSwipeRow.swift` | Sustituido | `macos/Openfy/Pages/SongTable.swift` | C5 |
| `UI/Detail/DetailSections.swift` | Adaptado | — | C1 |
| `UI/Detail/DetailTint.swift` | Adaptado | — | C1 |
| `UI/Detail/FilterOptions.swift` | Adaptado | — | C1 |
| `UI/DetailView.swift` | Sustituido | `macos/Openfy/Pages/DetailPage.swift` | C5 |
| `UI/DownloadsView.swift` | Sustituido | `macos/Openfy/Pages/DownloadsPage.swift` | C5 |
| `UI/EqualizerCurve.swift` | Compartido | — | C1 |
| `UI/EqualizerView.swift` | Adaptado | — | C1 |
| `UI/FavoritesView.swift` | Sustituido | `macos/Openfy/Pages/FavoritesPage.swift` | C5 |
| `UI/GitHubUpdatesView.swift` | Sustituido | `macos/Openfy/Settings/UpdatesPage.swift` | C5 |
| `UI/Glass.swift` | Adaptado | — | C1 |
| `UI/LibraryFilterSheet.swift` | Sustituido | `macos/Openfy/Pages/FilterPopover.swift` | C5 |
| `UI/LibraryView.swift` | Sustituido | `macos/Openfy/Pages/LibraryPage.swift` | C5 |
| `UI/LocalCollectionView.swift` | Sustituido | `macos/Openfy/Pages/LocalCollectionPage.swift` | C5 |
| `UI/LyricsView.swift` | Sustituido | `macos/Openfy/Player/LyricsPanel.swift` | C5 |
| `UI/MiniPlayerView.swift` | Sustituido | `macos/Openfy/Shell/FloatingPlayer.swift` | C5 |
| `UI/MixCrossSceneView.swift` | Compartido | — | C2 |
| `UI/MostPlayedView.swift` | Sustituido | `macos/Openfy/Pages/MostPlayedPage.swift` | C5 |
| `UI/PairingView.swift` | Sustituido | `macos/Openfy/Settings/DevicesPage.swift` | C5 |
| `UI/PersonalizationView.swift` | Adaptado | — | C1 |
| `UI/PlaybackAppearanceView.swift` | Adaptado | — | C1 |
| `UI/Player/AmbientBackground.swift` | Adaptado | — | C2 |
| `UI/Player/MusicVideoQueue.swift` | Sustituido | `macos/Openfy/Player/QueuePanel.swift` | C5 |
| `UI/Player/MusicVideoStage.swift` | Sustituido | `macos/Openfy/Player/VideoStage.swift` | C5 |
| `UI/Player/PlayerGestures.swift` | Sustituido | `macos/Openfy/Player/ExpandedPlayer.swift` | C5 |
| `UI/Player/WavyProgress.swift` | Compartido | — | C2 |
| `UI/PlayerView.swift` | Sustituido | `macos/Openfy/Player/ExpandedPlayer.swift` | C5 |
| `UI/PlaylistDetailView.swift` | Sustituido | `macos/Openfy/Pages/PlaylistPage.swift` | C5 |
| `UI/QRScannerView.swift` | Excluido | — | C5 |
| `UI/QueueView.swift` | Sustituido | `macos/Openfy/Player/QueuePanel.swift` | C5 |
| `UI/RecognitionSheet.swift` | Excluido | — | Congelado |
| `UI/RootView.swift` | Sustituido | `macos/Openfy/Shell/MainWindow.swift` | C5 |
| `UI/SearchView.swift` | Sustituido | `macos/Openfy/Pages/SearchPage.swift` | C5 |
| `UI/SettingsView.swift` | Sustituido | `macos/Openfy/Settings/SettingsWindow.swift` | C5 |
| `UI/Shell/BackSwipe.swift` | Excluido | — | Congelado |
| `UI/Shell/DownloadRemoval.swift` | Adaptado | — | C1 |
| `UI/Shell/Notices.swift` | Adaptado | — | C5 |
| `UI/Shell/OpenfyPageHeader.swift` | Sustituido | `macos/Openfy/Shell/PageHeader.swift` | C5 |
| `UI/Shell/OpenfyShellMetrics.swift` | Sustituido | `macos/Openfy/Shell/ShellMetrics.swift` | C5 |
| `UI/Shell/OpenfyTabBar.swift` | Excluido | — | Congelado |
| `UI/SongActionsMenu.swift` | Adaptado | — | C1 |
| `UI/SongRowView.swift` | Sustituido | `macos/Openfy/Pages/SongTable.swift` | C5 |
| `UI/SpotifyImportView.swift` | Adaptado | — | C1 |
| `UI/SyncSettingsView.swift` | Sustituido | `macos/Openfy/Settings/DevicesPage.swift` | C5 |
| `UI/Theme.swift` | Compartido | — | C1 |
| `UI/TimedLyricsText.swift` | Compartido | — | C2 |
| `UI/TransitionsSettingsView.swift` | Adaptado | — | C1 |
| `Updates/GitHubUpdates.swift` | Compartido | — | E |

**Total:** 187 archivos: 35 adaptados, 106 compartidos, 12 excluidos, 34 sustituidos.

### Tipos que cruzan la frontera

Estos tipos viven en archivos sustituidos o excluidos y los usa código compartido. B1 los resuelve antes de compilar:

| Tipo | Está en | Lo usa | Solución |
|---|---|---|---|
| `AudioSessionCoordinator` | `Playback/AudioSessionCoordinator.swift` | `PlaybackController` | Protocolo `AudioRoute` y versión de Mac |
| `NowPlayingMotion` | `Playback/NowPlayingMotion.swift` | `NowPlaying` | `#if os(iOS)` |
| `LockScreenAmbient` | `Motion/LockScreenAmbient.swift` | `MotionArtStore` | `#if os(iOS)` |
| `RecognizedTrack` | `Recognize/RecognitionClient.swift` | `SearchModel` | Mover el tipo a `Search/RecognizedTrack.swift` |
| `LocalCollectionGroup` | `UI/LibraryView.swift` | `LibraryQuery` | Mover a `Library/LocalCollectionGroup.swift` |
| `ActivitySheet` | `UI/SettingsView.swift` | `ContactView` | `PlatformActions.share` |

### Pruebas de iOS que no se ejecutan en Mac

`CarPlayTests`, `RecognitionTests` y los casos de `ShellTests`, `PlaybackReadinessTests` y `MotionArtTests` que dependen de la barra de pestañas, `AVAudioSession` o la pantalla de bloqueo. B1 lista los casos exactos; no se omite un archivo entero si solo falla un caso.
