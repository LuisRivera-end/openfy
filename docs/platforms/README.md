# Documentación por plataforma

> **Categoría:** Índice de plataformas | **Estado:** Vigente

Documentación específica de cada plataforma o superficie cliente/servidor de Openfy. Los subsistemas compartidos (servidor Node, SQLite, descargas, letras, motion art, telemetría, diagnóstico) viven en [system/README.md](../system/README.md), y los elementos de diseño, temas e historial transversales viven en [general/README.md](../general/README.md).

Consulta el [registro de rendimiento de reproducción](playback-performance.md) para comparar cambios, mediciones y límites de las pruebas de Windows, Android, iOS y PWA.

La guía de [Android Auto y CarPlay Audio](car-audio.md) explica cómo acceder a la biblioteca del teléfono desde el coche, qué firma requiere iOS y cómo probar ambas integraciones.

## Matriz comparativa de plataformas

| Plataforma | Carpeta de código | Tecnología | Propiedad de datos / audio | Documentación |
|---|---|---|---|---|
| **Windows nativo** | `desktop/` | .NET 10, WinUI 3, MVVM, NAudio/WASAPI, Direct3D 11 | Lanza y supervisa el servidor Node/SQLite local por named pipe | [windows/README.md](windows/README.md) |
| **Android nativo** | `android/` | Kotlin, Jetpack Compose, Room, DataStore, Media3, QuickJS-KT | Autónoma en el teléfono; sincroniza favoritos y playlists YouTube con Windows (SQLite v6) | [android/README.md](android/README.md) |
| **iOS nativo** | `ios/` | Swift, SwiftUI, iOS 17+, JavaScriptCore, QuickJS-ng, AVFoundation | Autónoma en iPhone sin PC; streaming de YouTube Music sin disco (AltStore / SideStore / LiveContainer) | [ios/README.md](ios/README.md) |
| **macOS nativo (beta)** | `macos/`, `ios/Openfy/` | SwiftUI, AppKit, macOS 14+, motor de iOS, SwiftNIO | Autónoma; comparte biblioteca y reproducción con el iPhone, y sincroniza con Android y Windows | [macos/README.md](macos/README.md) |
| **Web / PWA (iPhone)** | `app/`, `app/service-worker/` | Nuxt 4 (`ssr: false`), Pinia, Dexie (IndexedDB v4), Workbox, WebGL2 | Consume la API del servidor (vía localhost o Tailscale Serve) y guarda descargas verificadas offline | [web-pwa/README.md](web-pwa/README.md) |
| **Linux (servidor)** | `packaging/linux/` | Tarball `.tar.gz` x64/arm64 con Node 22, FFmpeg y `.output`, servicio `systemd` | Ejecuta el servidor Node/SQLite y sirve la PWA; sin app nativa | [linux/README.md](linux/README.md) |
| **Sitio público** | `site/` | Vite, TypeScript, GSAP, Lenis (sitio estático independiente) | Consulta `releases/latest` de GitHub; sin acceso a biblioteca ni servidor Openfy | [site/README.md](site/README.md) |
