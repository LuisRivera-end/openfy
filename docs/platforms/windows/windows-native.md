# Openfy nativo para Windows 11

> **Categoría:** Plataforma · Windows | **Plataformas:** Windows | **Tipo:** Arquitectura, desarrollo y uso | **Estado:** Vigente para 1.0.0 pre-release (servidor de eventos activo en el piloto) con Escenas, Motion UI, perfil lateral y playlists por versión | **Código:** `desktop/`, `desktop/Openfy.Windows/Views/Motion/`, `scripts/*-desktop.ps1`

El canal de GitHub procede de `package.json` por medio de `Directory.Build.props` y `ReleaseInfo`. La etapa visible procede de `OpenfyStage`. El feed local admite la actualización estable desde 0.19.5. Las solicitudes antiguas identifican el paquete por versión y compilación. Consulta los [canales de actualización](../../system/release-channels.md).

La aplicación de `desktop/Openfy.slnx` usa .NET 10, WinUI 3, MVVM, NAudio/WASAPI y Direct3D 11. WebView2 está acotado a tres experiencias con recursos locales. [Tu resumen](../../system/recap.md) usa `Views/RecapWebViewHost.cs`, `Assets/RecapPlayer/` y el perfil `recap-webview`. El [estudio de Escenas](../../general/big-picture.md#integración-con-windows) usa `Views/SceneStudioHost.cs`, `Assets/ScenesPlayer/` y el perfil `scenes-webview` en el mismo directorio de estado. [Amigos](../../system/social.md) carga `Assets/Social/` desde `Views/MainWindow.Social.cs` y usa el perfil `social-webview`. Los orígenes son independientes. Amigos conserva su controlador para recibir cambios del reproductor y privacidad mientras la vista está oculta. Al ocultar Amigos se suspende la consulta de playlists. Al volver se valida el acceso. WebView2 muestra el enlace de perfil o lista en un cuadro local y permite copiarlo incluso si el portapapeles automático no responde. El recorte sigue el puntero y admite la rueda y el teclado. El audio y la navegación siguen en el cliente nativo. Node/Nitro sigue siendo el único propietario de SQLite y sirve la PWA del iPhone. Arranca automáticamente al abrir Openfy.

La interfaz comparte con la web la paleta, tipografía, navegación, portadas, héroes y proporciones del reproductor. Inicio, biblioteca por canciones/álbumes/artistas y Ajustes son páginas nativas; sidebar, reproductor y paneles usan acrílico con respaldo sólido. Consulta [criterios de fidelidad y revisión visual](native-design-parity.md).

WebView2 recibe la posición en segundos, incluidos los saltos manuales. El canal de eventos compartido desactiva Discord cuando pierde autorización y cierra la conexión si la ventana y la reproducción están inactivas. Consulta [Eventos y presencia](../../system/social.md#eventos-y-presencia).

Debajo de **Ajustes**, la barra lateral de Windows muestra la foto, el nombre y el identificador de la cuenta. Al pulsar se despliega la tarjeta de **Mi perfil** sobre el acceso. Se puede cerrar con Escape o al pulsar fuera. **Editar perfil**, **Ver mi perfil**, **Privacidad** y **Cuenta y dispositivos** abren las vistas de Amigos y al cerrarlas el foco vuelve al acceso. Sin cuenta aparece **Iniciar sesión**, que abre la bienvenida de Amigos. El punto indica la conexión de esta ventana y no cambia la visibilidad de la actividad.

`Views/MainWindow.Profile.cs` dibuja la tarjeta en WinUI y `social/native/windows-profile.ts` le entrega únicamente datos de presentación de la cuenta propia. La foto y la portada usan la caché de Amigos. Se solicita la portada al desplegar la tarjeta, se presenta su primer fotograma y la animación queda en el perfil completo. Al cerrar sesión se descartan las imágenes de la barra. La prueba `--social-check --social-test-port 4188` con directorios de prueba verifica los cuatro accesos y la salida de la cuenta. Añadir `--social-capture` guarda `profile-shortcut.png` y `profile-card.png` en ese directorio de estado.

El instalador registra el esquema `openfy-social://` para el usuario actual. `SocialActivation` solo admite perfiles y playlists con identificadores válidos y entrega la referencia a la instancia del mismo usuario. El cliente de desarrollo permite pegarla en Amigos. Conectar cerca usa `Services/SocialBluetooth.cs` si el adaptador admite los dos roles BLE. El permiso de cámara para escanear un QR se limita al origen de la vista, sin persistirlo. La integración de Discord caduca si la cuenta deja de renovar su autorización. Para probar en un entorno aislado, consulta [Verificación de Amigos](../../system/social.md#desarrollo-y-verificación).

## Instalación y uso

Ejecuta el archivo indicado por el campo `file` de `output/desktop/openfy-update.json`. Las siguientes compilaciones publicadas por `scripts/package-desktop.ps1` aparecen en la aplicación. **Actualizar y reiniciar** guarda la sesión y **Posponer** aplaza el reinicio automático dos horas. La instalación es por usuario en `%LOCALAPPDATA%\Programs\Openfy`, incluye los runtimes y crea un acceso en Inicio. No requiere Node, .NET ni Windows App SDK globales. El inicio automático con Windows está desactivado.

Cerrar la ventana principal la oculta en la bandeja. La música, el widget y el acceso del iPhone continúan. **Salir**, en el menú de la bandeja, guarda la sesión y cierra el audio, FFmpeg, SQLite y Node. La segunda apertura activa la instancia existente.

La navegación mantiene biblioteca, búsqueda local y de YouTube Music, artistas, álbumes, favoritos y playlists mixtas de archivos locales y referencias de YouTube Music. El menú contextual de una canción permite añadirla a una cola mixta, abrir artista/álbum y editar sus colecciones. Las playlists conservan sus revisiones; un conflicto se informa al usuario. Importar admite archivos o carpetas mediante selectores de Windows.

Minirreproductor, widget y fullscreen comparten una sesión. El mini permanece encima; el widget puede quedar detrás de otras aplicaciones y bloquearse. `Esc` cierra fullscreen y recupera la principal. Con letra sincronizada, fullscreen la muestra junto a la canción: portada grande y título a la izquierda, letra a la derecha y una barra inferior con posición, transporte y volumen; las ventanas estrechas usan el diseño apilado. Sin letra sincronizada (texto sin tiempos, instrumental, no encontrada o error) la portada, el título y los artistas quedan centrados sobre la misma barra (ver [Big Picture](../../general/big-picture.md#sin-letra-sincronizada)). Con la opción **Letra en minirreproductor y widget** (activa por defecto), el mini muestra el verso actual y el widget también el siguiente. Las posiciones se ajustan al área visible al restaurar una pantalla desconectada. En Ajustes se pueden desactivar efectos, forzar 24 FPS, reintentar el backend y exportar diagnóstico.

### Reproducción en segundo plano

Al ocultar o minimizar la ventana principal, Openfy sigue registrando la escucha y aplaza las consultas automáticas de estadísticas, historial y resumen anual hasta volver a mostrarla. El minirreproductor, el widget y Big Picture mantienen las letras y los efectos que tengan activos mientras estén visibles.

Cerrar una ventana adicional detiene su renderizado y permite reutilizarla al abrirla de nuevo. Cuando todas las ventanas llevan unos ocho segundos ocultas o minimizadas, Openfy libera las ventanas adicionales cerradas, las vistas inactivas de la biblioteca y la caché de imágenes. Conserva la página actual y las ventanas minimizadas.

El cliente usa [SegmentHeap de Windows](https://learn.microsoft.com/windows/win32/sbscs/application-manifests#heaptype). Una vez por estancia prolongada en la bandeja solicita a .NET una recolección no bloqueante y a Windows la [liberación de bloques nativos sin uso](https://learn.microsoft.com/windows/win32/api/heapapi/nf-heapapi-heapsetinformation) en un hilo de trabajo. Las portadas de las filas de Inicio se cargan al acercarse al área visible. Las que ya se muestran siguen asociadas a la página al volver. Un cambio de fecha de generación del resumen, por sí solo, ya no reconstruye Inicio.

Al volver de la bandeja, Openfy muestra la página que conservó y espera el primer evento de dibujo de WinUI antes de sincronizar los controles, las letras y las estadísticas pendientes. Si la ventana queda tapada y no recibe ese evento, la espera termina a los 250 ms. La posición de audio y el registro de escucha siguen activos. Mostrar u ocultar la ventana sin moverla ni redimensionarla ya no requiere enumerar los monitores.

Para comprobar el consumo y la reapertura, usa `--benchmark-mode tray --fixture <mp3>` con un puerto libre, `--state-dir` y `--data-dir` aislados. La prueba necesita una biblioteca de ensayo con una portada WebP en `artwork/` y una pista local de al menos un minuto. Reproduce en silencio, alterna tres veces entre la bandeja e Inicio y comprueba la carga de portadas al desplazar una fila. Añade `--tray-tick` para hacer coincidir cada reapertura con el temporizador del reproductor. La prueba comprueba que la actualización pendiente no se adelante al primer dibujo.

El informe `tray-performance.json` incluye memoria residente y comprometida, avance del audio y tiempos acumulados desde la solicitud de mostrar la ventana. `showMs` corresponde al retorno de la llamada, `layoutMs` al final del cálculo de diseño y `renderingMs` al primer evento de dibujo. Para comparar con las mediciones anteriores, `frameMs` conserva el tiempo hasta que se reanuda la prueba después del evento. Ninguno mide la presentación física en el monitor. Para comparar con el Administrador de tareas, distingue la memoria privada residente del total, que incluye páginas compartidas.

### Funciones de reproducción y menús

- **Temporizador de apagado:** disponible en ⋯ de la cápsula del reproductor y en un botón del pie del reproductor expandido. Admite 5, 15, 30, 45 o 60 min y «Al terminar la canción» (`Openfy.Core/SleepTimer.cs`), muestra el tiempo restante y al llegar a cero baja el volumen en 3 s antes de pausar (cancela AutoMix y Crossfade); «Al terminar la canción» deja la siguiente canción en pausa en `0:00`.
- **Menús de canción y álbum:** el menú de canción incluye «Reproducir a continuación» (convive con el ajuste «Añadir a la cola» al final o a continuación) y, solo en pistas de YouTube Music, «Copiar enlace» (`ShareLink`), que copia la URL `music.youtube.com` al portapapeles. El menú ⋯ de álbum ofrece Reproducir, Aleatorio, Reproducir a continuación (`QueueInsertion.Block`), Añadir a la cola, Mantener descargado y Acerca de este álbum.
- **Sugerencias al buscar:** Buscar llama a `GET /api/music/suggestions?q=` tras una espera de 300 ms, aplica la regla compartida `Openfy.Core/SearchSuggestions.cs` (hasta 4 sugerencias sin la coincidencia exacta, fijada por `tests/fixtures/search-suggestions-contract.json`) y las muestra superpuestas sin mover los resultados.
- **Recuperación ante errores** (`Openfy.Core/QueueRecovery.cs`, `MainViewModel.Recovery.cs`): Regla compartida con Android y web, fijada por `tests/fixtures/queue-recovery-contract.json`: una restricción de la canción (no disponible, privada, edad, formato) pasa a la siguiente a los 750 ms, con un máximo de tres seguidas, sin volver al inicio de la cola ni saltarse «Repetir una»; un fallo de conexión reintenta la misma canción dos veces (1 s y 2 s) en la misma posición; sin internet lo avisa y espera. Tres segundos de reproducción ponen el contador a cero y cualquier acción del usuario cancela lo pendiente. Se aplica al audio de YouTube.
- **Búsquedas recientes** (`Openfy.Core/RecentSearches.cs`, en el directorio de estado): hasta 20 términos, del más reciente al más antiguo, sin repetir por mayúsculas ni acentos. Se guardan al enviar la búsqueda, elegir una sugerencia o abrir un resultado, y aparecen con el campo vacío, con opción de quitar uno o borrarlos todos. No se sincronizan ni se escriben en los registros. Regla fijada por `tests/fixtures/recent-searches-contract.json`.
- **Filtros sin acentos** (`Openfy.Core/SearchText.cs`): todas las búsquedas y los filtros de artista, álbum y género ignoran mayúsculas y acentos.
- **Avisos temporales (`ShowNotice`):** el shell expone un aviso temporal reutilizable (`ShowNotice`) para confirmar acciones rápidas en pantalla, como «Copiar enlace».

## Datos y compatibilidad

| Ruta | Contenido |
|---|---|
| `%LOCALAPPDATA%\Openfy\data` | Biblioteca SQLite v8, estadísticas de escucha, originales y versiones móviles existentes |
| `%LOCALAPPDATA%\Openfy\desktop` | Sesión pausada, preferencias y letras en JSON con escritura atómica |
| `%LOCALAPPDATA%\Openfy\configuration.env` | Puerto, origen Tailscale y ruta de datos para la instalación |
| `%LOCALAPPDATA%\Openfy\logs` | Registros de Node y errores nativos |

Durante la reproducción, si solo cambia la posición, Openfy la guarda cada diez segundos en `playback-position.json`. Cada escritura completa de la cola en `playback.json` genera un identificador nuevo. Al arrancar, solo se recupera la posición adicional si coincide el identificador. Si falta el archivo o está dañado, se usa la posición de la cola.

El empaquetado copia la `.env` existente a `configuration.env` únicamente si esta no existe. No distribuye tu configuración en el instalador. Mantén los valores de `NITRO_PORT`, `OPENFY_ORIGIN` y `OPENFY_DATA_DIR` de la instalación anterior. El servicio escucha exclusivamente en `127.0.0.1`; Tailscale conserva su origen HTTPS. La app no cambia el puerto automáticamente cuando está ocupado.

En la PWA de Windows, **Ajustes → Aplicación para Windows → Exportar** descarga cola y preferencias. Impórtalas desde Ajustes de la aplicación nativa. La sesión y las descargas del iPhone permanecen en ese dispositivo. Las rutas HTTP e identificadores existentes se conservan. SQLite migra a v8 y la PWA a IndexedDB v4, conservando biblioteca, snapshots y descargas.

## Comunicación y recuperación

El host crea una named pipe aleatoria con `PipeOptions.CurrentUserOnly`. El protocolo 1 intercambia JSON por líneas con identificadores de petición. Permite resolver archivos locales, importar rutas, preparar portadas, suscribirse a cambios y cerrar el backend. Las rutas absolutas no se añaden a las API HTTP.

Al conectar o recuperar la conexión se recarga la biblioteca y se anuncia de nuevo la actividad de reproducción. Los eventos con identificadores de pistas actualizan esas pistas; las invalidaciones generales recargan el catálogo. Las importaciones y conversiones despiertan el trabajador cuando hay trabajo; no existe el sondeo permanente anterior.

Un bloqueo `.openfy-library.lock` impide dos servidores sobre los mismos datos. Node y sus hijos pertenecen a un Job Object con terminación al cerrar su handle. El host espera el saludo y verifica su identificador mediante HTTP, con un máximo de 30 segundos. Una caída limpia el árbol y admite tres intentos con esperas de 1, 2 y 5 segundos; después ofrece reintento manual. El cierre dispone de cinco segundos para el backend antes de terminar los procesos propios restantes.

## Audio y gráficos

Los originales se abren directamente mediante la ruta de la pipe; AAC móvil sirve como respaldo. La red y la decodificación se ejecutan fuera del hilo de salida WASAPI compartida. El audio remoto usa HTTP con rangos, ocho bloques de 512 KiB y unos dos segundos de PCM. Las canciones de YouTube descargadas se abren como archivos locales, conservando su identidad y estadísticas. Consulta [descargas y actualización automática de playlists](../../system/downloads.md).

Para transiciones **Crossfade** y **AutoMix**, `AudioEngine` mantiene un `WasapiPlayer` persistente alimentado por `DeckMixerProvider` (doble deck sin asignaciones ni bloqueos en el hilo de render, remuestreo Hermite con *varispeed*, normalización LUFS individual, curva *equal-power* y *bass swap* a 220 Hz) antes de `EffectsProvider` (con limitador *lookahead* forzado durante mezclas) y `AnalysisProvider`. El botón de reproducción aleatoria cicla en 3 estados (`Desactivado → Aleatorio → Aleatorio inteligente`). Consulta [Mixup / AutoMix y Aleatorio Inteligente](../../system/mixup-automix.md).

Algunas respuestas de YouTube son AAC en MP4 fragmentado. `FragmentedMp4Stream` reconstruye las tablas de muestras y expone un M4A virtual seekable a Media Foundation. Conserva los bytes AAC originales y mantiene únicamente metadatos y el caché limitado de rangos. Esto corrige la finalización prematura que se reprodujo con “Bad Romance”. La fuente MPEG-4 de Windows y sus limitaciones están descritas en [Microsoft Learn](https://learn.microsoft.com/en-us/windows/win32/medfound/mpeg-4-file-source).

El proxy renueva una vez la URL ante fallos de conexión y rechazos HTTP temporales, también al pedir un fragmento posterior. Los timeouts de cabeceras y esperas de nuevos bytes son de 15 segundos y no corren mientras la contrapresión detiene la lectura. Los registros incluyen códigos de red sin URLs firmadas. YouTube sigue siendo un proveedor externo: restricciones de una pista o cambios del servicio pueden impedir reproducirla.

Un único analizador FFT de 2048 muestras publica hasta 30 actualizaciones por segundo, con historial alineado al reloj audible. Cada vista interpola la señal y presenta mediante una superficie DXGI; el dispositivo Direct3D es compartido. El fondo limita su resolución interna a 1280×720. El objetivo corresponde a los Hz activos del monitor, con VSync y temporizador de alta resolución para limitar la entrega de frames. Otra aplicación fullscreen/borderless en cualquier monitor aplica 24 FPS globales; se usan eventos de ventanas y comprobaciones periódicas. Openfy se excluye por proceso. Tras desaparecer la condición se mantiene un margen de dos segundos.

Ocultar/minimizar, bloquear la sesión o pausar detiene el renderizado continuo. Movimiento reducido y efectos desactivados dejan un fondo estático. El analizador se desactiva cuando no hay vistas reactivas visibles. El diagnóstico muestra monitor, Hz, objetivo, FPS medidos y causa del límite.

El fondo muestrea la portada preparada (64×64 BGRA, con mipmaps) y la funde con la anterior al cambiar de pista. La marca palabra por palabra lee el reloj audible en cada frame (`CompositionTarget.Rendering`), solo mientras suena un verso con tiempos por palabra en una vista visible. `--visual-players <dir> --visual-fixtures <dir>` captura fullscreen (portada, letras y apilado), mini y widget, con el fondo Direct3D compuesto bajo la capa XAML, y admite `--big-picture-check` y `--motion-check`.

## Motion UI y reglas de composición WinUI 3

El contrato transversal, los tokens de movimiento y el ajuste **Animaciones de interfaz** (`DesktopSettings.MotionUi` en `desktop/Openfy.Core/Contracts.cs`, configurable en **Ajustes → Reproducción y apariencia**) se documentan en [Motion UI](../../general/motion-ui.md) y su paridad visual en [native-design-parity.md](native-design-parity.md).

### Implementación en `desktop/Openfy.Windows/Views/Motion/`

- **`MotionTokens.cs`:** presets compartidos del compositor DWM (`SpringSnappyScalar`/`SpringSnappyVector3` `0.80 / 42 ms`, `SpringBouncyVector3` `0.52 / 48 ms`, `SpringResponsive*` `0.86 / 58 ms`, `SpringGentle*` `0.92 / 76 ms`, `EaseStandard` y `EaseExit`).
- **`MotionUi.cs`:** coordinador central en Composition (`RichMotion = BaseMotion && Settings.MotionUi`, `BaseMotion = Effects && WindowsIntegration.AnimationsEnabled`, `IsLiquid = Themes.IsLiquid(...)`). Implementa `AttachTactile` (`TactileKind.Button`, `Primary`, `Card`), `Pulse`, `MorphSwap`, `SlideSwap`, `SlideVerticalSwap`, `SetOpacity` y `SetVisible` (con aplicación directa sin animación cuando `durationMs <= 0`), `AnimatePageEntrance`, `StaggerChildren`, vuelo *shared-element* de portadas (`CaptureFlight` / `TryPlayFlight` sobre `flightOverlay`), énfasis de verso activo (`SetLyricEmphasis` con `CenterIsLeft` anclado en el borde izquierdo para escalar hacia la derecha sin recortes) y ecualizador compositor de 3 barras (`EqualizerState` / `UpdateEqualizer` con `SpriteVisual` animados en `Scale.Y`).
- **`MotionSpecular.cs`:** foco y brillo especular GPU que sigue el puntero mediante `ElementCompositionPreview.GetPointerPositionPropertySet` y `CompositionRadialGradientBrush`. Se activa **únicamente** cuando `MotionUi.RichMotion && MotionUi.IsLiquid` (temas **Clásico** y **Lila Glass**) y libera sus recursos al cambiar de estado o en `Ui.ReleaseTree`.
- **`MotionSelectionPill.cs`:** píldora deslizante con resortes (`Offset` + `Size` mediante `SpringResponsiveVector3` / `SpringResponsiveVector2`) y memoria de posición por `groupKey` para la barra lateral, las pestañas de Biblioteca y las categorías de búsqueda.
- **Integración en vistas:** `App.xaml.cs` captura la vista saliente con `RenderTargetBitmap` (`CaptureDissolveAsync`, `AttachDissolve`, `StartDissolve` de `220 ms`) para hacer *cross-dissolve* en cambios de tema (`ApplyThemeAsync`) y de idioma (`ApplyLanguageAsync`) sin recrear la ventana anfitriona; `MainWindow.Artist.cs` vincula el parallax (`scroll.Translation.Y * 0.45f`) y el *overscroll* (`1.00–1.06`) de la cabecera a `GetScrollViewerManipulationPropertySet(pageScroll)`; `PlayerWindow` conserva el renderizado XAML directo con ClearType en Big Picture junto con la atenuación de bordes `UpdateLyricsDepth()` (`Immersive.LyricsEdge` al 18 %) en lugar de máscaras `CompositionVisualSurface` (evitando desenfoque y artefactos de barrido), usa `LyricLineButton` (sin `AttachTactile` y con estados de puntero transparentes) más margen lateral (`Left = 6`, `Right = Math.Max(28, Math.Ceiling(viewportWidth * 0.04) + 12)`) para acompañar el zoom `SetLyricEmphasis` sin cortes horizontales, integra sincronización por palabra `LyricWords` con elevación (`SetWordLift`) tanto en Big Picture como en Mini/Widget y respaldo `LyricGlow` (`CanvasComposition` en dos capas detrás de ClearType), y anima el relevo vertical de letras cinéticas en Mini/Widget (`UpdateCompact` con `SlideVerticalSwap` + `LyricWords`).

### Reglas críticas de WinUI 3 y CsWinRT

1. **Nunca mezclar `ElementCompositionPreview.GetElementVisual` y XAML `*Transition` (`OpacityTransition`, `TranslationTransition`, `ScaleTransition`) sobre el mismo `UIElement`:** WinUI 3 lanza `UnauthorizedAccessException` al combinar ambas capas sobre la misma propiedad. Todo elemento coordinado por `MotionUi` opera estrictamente en Composition; los elementos que emplean `*Transition` (`atmosphere`, `pageWash`, `nextCard`, `pictureArtView`/`pictureInfoView`/`pictureLyricsView`, `view` y los `TextBlock` de letras) se mantienen aislados de `GetElementVisual` para esas propiedades.
2. **Estado adjunto en `DependencyProperty`, nunca en `ConditionalWeakTable`:** `MotionUi.AttachmentProperty`, `Ui.ReleasesProperty`, `StateBrushes.OwnedProperty` y `Appearance.StyleProperty` viven sobre el propio objeto XAML y se liberan en `Ui.ReleaseTree`. Una `ConditionalWeakTable` indexada por el *wrapper* .NET pierde entradas cuando CsWinRT recolecta el *wrapper* administrado de un control reciclado y entrega otro para el mismo elemento nativo.
3. **`StateBrushes` en lugar de reescribir `ResourceDictionary`:** registrar las claves visuales de estado una vez antes de presentar el control y actualizar únicamente `SolidColorBrush.Color` (`Set`, `Follow`, `Refresh`) evita `COMException (0x800F0902)` / `0xC000027B`.
4. **Temporización y lotes de composición:** usar `Stopwatch.GetTimestamp()` para animaciones basadas en reloj monotónico (`ReactiveSurface`, `MainWindow.Frame`, `PlayerWindow.BigPicture`, `PlayerWindow.Presentation`, `WindowsIntegration`) y `CompositionScopedBatch` acompañado de contadores de generación y cancelación explícita.
5. **Nunca usar `TextBlock.GetAlphaMask()` sobre pinceles animados ni `CanvasImageSource` en WinAppSDK (`LyricGlow.cs`):** vincular `TextBlock.GetAlphaMask()` a un `TextBlock` cuyo `Foreground` (`LinearGradientBrush`) cambia en cada fotograma (`LyricWords`) filtra superficies internas de máscara alfa en `Microsoft.UI.Xaml.dll` (`+137 MB/s` medidos a `239.76 Hz` hasta provocar el cierre `0xc000027b`). Asimismo, destruir `CanvasImageSource` (`SurfaceImageSource`) en Win2D + WinAppSDK 2.6 puede producir doble liberación nativa (`0xc0000374`) dentro de `Microsoft.UI.Xaml!DirectUI::UIAffinityReleaseQueue::DoCleanup`. Todo resplandor de letras (`LyricGlow` y `LyricSlot`) se pre-hornea con **`CanvasComposition`** (`CompositionGraphicsDevice` + `GaussianBlurEffect` sobre `CompositionDrawingSurface` + `SpriteVisual`), anima únicamente `Opacity` en Composition y libera superficies determinísticamente en `CompositionScopedBatch.Completed`, `Unloaded` y `Dispose()`.

### Fixes permanentes (Fase 2) y verificación (Fase 3)

- **7 cierres asimétricos estabilizados:** apertura/cierre simétrico con restauración exacta de transformaciones y visibilidad en `MotionUi.SetVisible`, panel lateral (`MainWindow.BuildSide` / `CollapseSidePanel`), ventanas auxiliares (`PlayerWindow.ShowView` / `Close` / `AnimateWindowReveal`), video de portada (`ShowMotion` / `HideMotion`), controles en reposo de Big Picture (`SetPictureIdle`), transición de retrato en `MainWindow.Artist` y disolución en `App.StartDissolve` / `ClearDissolve`.
- **6 familias de condiciones de carrera protegidas:** cancelación previa de `CompositionScopedBatch`, contadores de generación y limpieza en `Ui.OnRelease` en `MotionUi` (`VisibilityGeneration`, `EntranceGeneration`, `OpacityGeneration`, `flightGeneration`), panel lateral (`sidePanelGeneration`), retrato (`portraitGeneration`), disolución (`dissolveGeneration`), visibilidad de ventana (`windowVisibilityGeneration`) y ciclos de Big Picture/video (`idleGeneration`, `sceneFadeGeneration`, `motionGeneration`).
- **8 familias de `VisualStates` preservadas con `StateBrushes`:** navegación lateral, barra superior, buscador, filas y cabeceras de pistas, botones de colección/álbum, `ToggleButton` «Solo descargadas», panel lateral/cola y tarjetas de `ThemePicker`.
- **`ReactiveSurface.cs`:** interpolación continua del *scrim* (`previousScrim` / `activeScrim`) al cambiar de portada y respuesta/detención inmediata ante `SettingsChanged` y `AnimationsEnabledChanged`, junto con `Suspend()` / `Resume()`.
- **`PlayerDetailsBlur.cs`:** recorte `InsetClip` sobre `hostVisual.Clip` para contener el desenfoque de `8` px (`opacity: .22`) al detener/arrastrar el timeline, liberado íntegramente en `CleanupVisuals()`.
- **Verificación Fase 3:** `--smoke-test` registró `10.83 MiB` de delta privado y `0` ventanas `MainWindow` retenidas con Motion UI **ON**, y `11.16 MiB` / `0` ventanas retenidas con Motion UI **OFF**; además pasaron `--visual-check`, `--big-picture-check`, `--motion-check` y `--sections-check`.

## Desarrollo y distribución

```powershell
.\scripts\setup-desktop.ps1
.\scripts\start-desktop.ps1
.\scripts\package-desktop.ps1
```

El SDK privado queda en `%LOCALAPPDATA%\Openfy\development\dotnet`. El empaquetado publica el cliente autocontenido y reúne Node, backend compilado, FFmpeg, SQLite/Sharp nativos, QuickJS WASM y avisos de terceros. Los temporales nativos viven en `%TEMP%\Openfy\builds`; los temporales web permanecen en el volumen del workspace por compatibilidad con Nuxt. Ambos se retiran al terminar. `output/desktop` conserva el instalador actual, su manifiesto y los informes pequeños. El instalador es código del repositorio (`desktop/Openfy.Setup`), sin depender de un compilador de instaladores externo.

Al publicar en el canal local habitual, el script actualiza la instalación existente: conserva los logs de sesión, solicita un cierre ordenado, ejecuta el instalador y comprueba que el backend anuncie la compilación nueva. Después elimina los empaquetados anteriores y los instaladores obsoletos. El instalador conserva la versión anterior durante la transacción y la retira al validar la nueva; mantiene hasta tres respaldos completados de SQLite y estado. La desinstalación elimina únicamente la instalación identificada, accesos y registro por usuario; conserva `%LOCALAPPDATA%\Openfy` y sus datos.

Para generar un paquete de prueba sin actualizar la instalación personal, utiliza `-FeedRoot <canal-aislado> -NoInstall`. `scripts/cleanup-builds.ps1` muestra el plan de limpieza; `-Apply` lo aplica y `-IncludeLegacyTests` incluye los entornos grandes de pruebas anteriores. La limpieza verifica el SHA-256 del instalador actual y omite carpetas activas o que contengan enlaces/junctions. Consulta [rendimiento y mantenimiento de compilaciones](performance-and-builds.md).

## Verificación reproducible

```powershell
npm test
npm run typecheck
npm run test:e2e
& "$env:LOCALAPPDATA\Openfy\development\dotnet\dotnet.exe" test desktop/Openfy.Tests -c Release
& "$env:LOCALAPPDATA\Openfy\development\dotnet\dotnet.exe" test desktop/Openfy.Audio.Tests -c Release
.\scripts\measure-desktop.ps1 -Runs 3 -Seconds 12
```

Las pruebas del host y audio necesitan Windows, una salida de audio y el backend de producción compilado. Utilizan carpetas temporales. Para pruebas de interfaz sin tocar la biblioteca real, el ejecutable admite `--data-dir`, `--state-dir` y `--port`. `--smoke-test <archivo>` importa una muestra local, comprueba audio, letras, recuperación de Node, cambios de tema y gráficos, escribe `native-smoke.json` y sale. `--youtube-test J2kPH11Z4cM` prueba la pista remota real, seek y pausa, escribe `youtube-smoke.json` y sale. `--visual-check`, `--sections-check` y `--visual-players <dir> --visual-fixtures <dir>` (incluyendo `--big-picture-check` y `--motion-check`) validan vistas, `VisualStates`, Big Picture y portadas animadas. Las pruebas de audio silencian su propia sesión.

`scripts/check-youtube-playback.mjs <origen> <id>` comprueba reproducción y seek reales en Chromium, sin escribir audio. Los resultados van a `output/playwright/youtube-real.json`. Las fixtures no sustituyen esta comprobación.

Consulta [la validación de Windows](windows-validation.md) para los resultados medidos y las verificaciones físicas pendientes.
