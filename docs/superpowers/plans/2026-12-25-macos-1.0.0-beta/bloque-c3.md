# Bloque C3 · Escritorio

> **Agente:** GPT 6.3 Astra medio | **Rama:** `codex/macos-1.0-c3` | **Depende de:** B

## Archivos

| Archivo | Contenido |
|---|---|
| `macos/Openfy/Desktop/MacCommands.swift` | Barra de menús completa |
| `Desktop/ShortcutRouter.swift` | Teclas y botones del ratón según el contrato |
| `Desktop/MenuBarPlayer.swift` | Icono y panel |
| `Desktop/MiniPlayerPanel.swift` | Panel flotante |
| `Desktop/DockMenu.swift` | Menú del Dock |
| `Desktop/LoginItem.swift` | `SMAppService` |
| `Desktop/DiscordPresence.swift`, `DiscordSocket.swift` | Reglas y transporte |
| `Desktop/MacIntents.swift` | App Intents |
| `Desktop/MacUpdates.swift`, `Settings/UpdatesPage.swift` | DMG |
| `UI/AudioFileImporter.swift`, `App/DiagnosticsLog.swift` | Partes de Mac |

## Requisitos

1. **Atajos:** `shortcuts-contract.json` gana `mac.cases` y `mac.guide`. TypeScript y C# exponen el mapa para que la PWA en una Mac use el mismo. Nada actúa mientras se escribe, salvo las excepciones del contrato. Letras por posición física, como en web.
2. No se pisan ⌘C, ⌘V, ⌘X, ⌘A, ⌘Z, ⌘W, ⌘H, ⌘M, ⌘Q ni ⌘,. ⌘→ y ⌘← mueven el cursor cuando hay un campo activo.
3. **Menús:** estados reales. «Pausar» o «Reproducir» según suene; marca en aleatorio y repetición; desactivados sin canción.
4. **Barra de menús:** `MenuBarExtra` con ventana. No crea un reproductor propio ni observa la posición con el panel cerrado. Incluye `ContinueBanner` y `DevicePickerButton`.
5. **Minirreproductor:** `NSPanel` que no roba el foco, recuerda posición y nivel, visible en todos los espacios si está fijado. Se destruye al cerrar.
6. **Discord:** traduce `DiscordPresence.cs` regla por regla, con sus pruebas. Busca `discord-ipc-0` a `9` en el directorio temporal. Mensajes con código y longitud en little-endian. Un hilo propio; un fallo de Discord nunca llega al audio. No publica una cola restaurada hasta que suene. Las pruebas usan un socket simulado.
7. **Abrir al iniciar sesión:** estados activo, desactivado, pendiente de aprobación y no disponible, con su texto. Al arrancar así no abre la ventana si la barra de menús está activa.
8. **Importar:** ⌘O, ventana y Dock. Mismos formatos, deduplicación y mensajes que iOS. Copia por partes fuera del hilo principal. Rechaza carpetas y enlaces simbólicos fuera de lo elegido.
9. **Actualizaciones:** comprobación diaria opcional, cinco segundos después de abrir y nunca al cargar una canción. Valida etiqueta, bundle, tamaño, SHA-256 y sistema mínimo antes de ofrecerla. Descarga reanudable, archivo en Descargas y abrir con `NSWorkspace`. Solo direcciones de GitHub. El canal lo decide `UpdateChannel` del bloque E; usa su interfaz `static func offers(installed:candidate:) -> Bool`.
10. **App Intents:** abren la app si hace falta y devuelven un error claro. La búsqueda reproduce el resultado más relevante.
11. **Compartir logs:** en Ayuda y en Ajustes, con la limpieza existente.

## Pruebas

`ShortcutsMacTests`, `MacDiscordTests`, `MacUpdatesTests`, `MacImportTests`, `LoginItemTests` con servicio simulado, `LinkIntentsTests`. Vitest y xUnit de atajos.

## Terminado

Filas de C3 cubiertas; con la barra de menús cerrada y la música en pausa, la app no despierta el procesador más de una vez por segundo.
