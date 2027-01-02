# Plataforma · Windows nativo

> **Categoría:** Índice de plataforma · Windows | **Plataformas:** Windows | **Estado:** Vigente con el estudio de Escenas | **Código:** `desktop/`, `scripts/*-desktop.ps1`, `scripts/check-desktop-performance.ps1`, `scripts/check-discord-presence.ps1`

Aplicación nativa de escritorio para Windows 11 escrita en C#/.NET 10 y WinUI 3, con audio NAudio/WASAPI y fondos reactivos Direct3D 11. [Escenas](../../general/big-picture.md#integración-con-windows) y [Tu resumen](../../system/recap.md) usan vistas WebView2 locales que se liberan al salir de cada experiencia. Arranca y supervisa su propio servidor Node/Nitro mediante un `Job Object` y una named pipe de usuario único.

## Elementos principales en el código

| Elemento | Ubicación | Qué contiene |
|---|---|---|
| **Solución .NET** | `desktop/Openfy.slnx` | Punto de entrada de la solución desktop (`Directory.Build.props` lee `package.json`) |
| **Núcleo compartido** | `desktop/Openfy.Core/` | Contratos HTTP/pipe (`Contracts.cs`), cliente HTTP (`BackendClient.cs`), `FragmentedMp4Stream`, reglas compartidas (`Listening`, `LyricsMatching`, `Ambient`, `AlbumTint`, `ArtistTheme`, `Immersive`, `ReleaseNotes`, `ThemePalette`, `Themes`, `Shortcuts`), `DiscordPresence`, `SessionLog` |
| **Interfaz y servicios** | `desktop/Openfy.Windows/` | Vistas en código C# (`Views/MainWindow.*.cs`, `Views/PlayerWindow.*.cs`, `Views/Motion/*`, `Views/LyricGlow.cs`, `Views/LyricWords.cs`, `Views/StateBrushes.cs`, `Views/PlayerDetailsBlur.cs`, `Views/ThemePicker.cs`), audio (`Audio/`), Direct3D (`Graphics/`), `Services/` (`BackendHost`, `TrayIcon`, `MediaControls`, `DesktopUpdates`, `StartupEntry`, `DiscordRpcTransport`) |
| **Escenas** | `scenes-player/`, `desktop/Openfy.Windows/Views/SceneStudioHost.cs`, `desktop/Openfy.Core/SceneStudio.cs` | Editor y escenario compartidos con la web. [Compilación y comparación](performance-and-builds.md#estudio-de-escenas) |
| **Instalador / actualizador** | `desktop/Openfy.Setup/` | Ejecutable de instalación transaccional (`Transaction.cs`, `Program.cs`) con respaldo de SQLite y estado |
| **Pruebas automatizadas** | `desktop/Openfy.Tests/`, `desktop/Openfy.Audio.Tests/` | Pruebas xUnit de contratos/lógica y pruebas WASAPI/host con salida de audio real |
| **Scripts Windows** | `scripts/setup-desktop.ps1`, `start-desktop.ps1`, `package-desktop.ps1`, `cleanup-builds.ps1`, `measure-desktop.ps1`, `measure-desktop-footprint.ps1` | Preparación de SDK privado, ejecución `--workspace`, empaquetado/instalación local y benchmarks |

> **Regla clave de compilación:** `npm run build` solo compila `.output/` para desarrollo y `--workspace`. La app instalada en `%LOCALAPPDATA%\Programs\Openfy` usa su propio `backend/.output/` y se actualiza únicamente con `scripts/package-desktop.ps1` (o `-FeedRoot ... -NoInstall` para pruebas aisladas).

## Documentos de Windows

| Documento | Tipo | Alcance y contenido |
|---|---|---|
| [windows-native.md](windows-native.md) | Arquitectura y guía | Instalación, uso (mini/widget/fullscreen), rutas `%LOCALAPPDATA%\Openfy`, pipe, WASAPI/Direct3D, Motion UI y reglas WinUI 3, empaquetado y verificación reproducible |
| [performance-and-builds.md](performance-and-builds.md) | Rendimiento y empaquetado | Optimizaciones WinUI/Descargas/Inicio/Biblioteca, mantenimiento de disco/paquetes, navegación (0.4.2), corrección `0x800F0902` en artista (0.6.0) y corrección de fuga de memoria en `LyricGlow` con `CanvasComposition` (0.7.2) |
| [big-picture-video-memoria.md](big-picture-video-memoria.md) | Memoria e invariantes | Fuga en la cola 16:9 de Big Picture Vídeo (2026-12-08), solución (firma, reutilización por clave, lotes de 24, liberación permanente), invariantes WinUI 3 y mediciones con `OPENFY_MEMORY_TRACE=1` |
| [native-design-parity.md](native-design-parity.md) | Fidelidad visual y QA | Referencia visual frente a `app/assets/main.css`, `--visual-check`, Motion UI y paridad de interacción, corrección de arranque publicado (`App.xbf`/`Openfy.pri`), artista, álbum y temas en WinUI |
| [autostart.md](autostart.md) | Funcionalidad y ciclo de vida | Registro `HKCU\...\Run`, parámetro `--background` al iniciar sesión y diagnóstico |
| [discord-rich-presence-plan.md](discord-rich-presence-plan.md) | Arquitectura y validación | Integración IPC con Discord de escritorio, política de portadas/timings y script `check-discord-presence.ps1` |
| [windows-validation.md](windows-validation.md) | Validación fechada | Resultados automatizados, benchmarks `measure-desktop.ps1` (Nativo vs Chromium) y pendientes físicos |

## Documentos transversales y del sistema relevantes para Windows

- **Diagnóstico y arranque:** [session-diagnostics.md](../../system/session-diagnostics.md) (`native.jsonl` y `backend.jsonl`), [startup.md](../../system/startup.md)
- **Audio remoto y descargas:** [youtube-native-fix.md](../../system/youtube-native-fix.md) (`FragmentedMp4Stream`), [downloads.md](../../system/downloads.md), [motion-art.md](../../system/motion-art.md), [mixup-automix.md](../../system/mixup-automix.md) (doble deck WASAPI / AutoMix y aleatorio en 3 estados)
- **Diseño, movimiento y temas en WinUI:** [design.md](../../general/design.md), [motion-ui.md](../../general/motion-ui.md), [themes.md](../../general/themes.md), [big-picture.md](../../general/big-picture.md), [home-design.md](../../general/home-design.md), [search-design.md](../../general/search-design.md), [collection-design.md](../../general/collection-design.md)
- **Auditoría de memoria y CPU:** [auditoria-memoria-rendimiento-2026-11-19.md](../../general/auditoria-memoria-rendimiento-2026-11-19.md#windows-nativo)
