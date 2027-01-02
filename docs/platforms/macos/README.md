# Plataforma · macOS nativo

> **Categoría:** Índice de plataforma · macOS | **Plataformas:** macOS 14 o posterior, Apple Silicon e Intel | **Estado:** 1.0.0 beta, sin publicar y sin probar en una Mac física | **Código:** `macos/`, `ios/Openfy/`, `.github/workflows/macos.yml`

Aplicación nativa para Mac en SwiftUI y AppKit. Comparte el motor de iOS y tiene su propia ventana. Funciona sin PC ni iPhone. Cuando el iPhone está en la misma red, los dos comparten biblioteca, se pasan la música y se controlan con [Openfy Link](../../system/openfy-link.md).

| Documento | Tipo | Alcance |
|---|---|---|
| [macos-native.md](macos-native.md) | Arquitectura y guía | Estructura, ventana, escritorio, datos, compilación, pruebas, paquete, instalación y límites |
| [macos-validation.md](macos-validation.md) | Validación física | Guion para quien tenga una Mac. GitHub no puede oír, aceptar permisos ni usar una pantalla real |

## Documentos relacionados

- [Openfy Link](../../system/openfy-link.md) y [sincronización LAN](../../system/lan-sync.md)
- [Amigos en la app de Mac](../../system/social.md#amigos-en-la-app-de-mac)
- [Escenas en macOS](../../general/big-picture.md#integración-con-macos)
- [Canales de actualización](../../system/release-channels.md): solo macOS usa el canal beta
- [Paridad entre plataformas](../../general/platform-parity.md)
- [Diseño](../../superpowers/specs/2026-12-25-macos-nativo-design.md) y [plan](../../superpowers/plans/2026-12-25-macos-1.0.0-beta.md)
