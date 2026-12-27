# Bloque A · Base y requisitos

> **Agentes:** Orquestador (Opus bajo), Muse Ember 1.1 MAX, Sonnet medio | **Depende de:** orden del dueño | **Salida:** `codex/macos-1.0` unida, verde y congelada

## A1. Volver a revisar los cambios · Orquestador

```bash
git fetch origin
git status -sb
git log --oneline 9fb38f5d..dev
git log --oneline 2d32641f..origin/dev
git merge-tree --write-tree --name-only dev origin/dev
```

- [ ] Anota commits nuevos y conflictos. El 2026-12-26 eran 19 locales, 15 remotos y 3 conflictos.
- [ ] Comprueba si otra sesión sigue trabajando en iOS o Escenas (`git worktree list`, ejecuciones de `ios.yml` en curso). Si la hay, avisa al dueño y espera: congelar a medias obligaría a rehacer.
- [ ] No toques los cambios sin confirmar de `E:\openfy`: `android/.idea/*`, `skills/`, `.claude/`.

## A2. Unir · Orquestador

- [ ] Crea el worktree `E:/openfy-macos/integracion` con la rama `codex/macos-1.0` desde `dev` y fusiona `origin/dev`.
- [ ] Resuelve los tres conflictos conservando los dos lados:

| Archivo | Se conserva |
|---|---|
| `app/components/ImmersivePlayer.vue` | De local: referencias y modos del estudio de Escenas, `is-scenes-stage`, `inert` en los botones. De remoto: todo lo que añade su lado en alertas |
| `desktop/Openfy.Windows/Views/PlayerWindow.cs` | `ReleaseStudio()` **y** `alertBar.Detach()` en la liberación. Sin uno hay fuga |
| `docs/system/session-diagnostics.md` | Plataformas de remoto y mención de Escenas de local |

- [ ] Revisa también lo que Git unió solo: `server/plugins/diagnostics.ts`, `ios/project.yml`, `ios.yml`, `MainWindow`, `platform-parity.md`.
- [ ] Primer commit: la unión. Segundo: estos documentos de planificación, copiados desde `E:\openfy`.

## A3. Dejar la base verde · Sonnet medio

Con el Node privado de `.openfy-runtime.json`. Los grupos independientes van en paralelo sin superar una compilación pesada local.

- [ ] `npm run typecheck`, `npm test`, `vue-tsc -p scenes-player/tsconfig.json --noEmit`.
- [ ] `npm run build` y `npm run test:e2e` en ambos navegadores.
- [ ] `dotnet test` de `Openfy.Tests` y compilación de `Openfy.Windows`.
- [ ] Android: `:app:testDebugUnitTest` y `:app:assembleDebug`.
- [ ] `gh workflow run ios.yml --ref codex/macos-1.0-ci-1 -f publish=false -f screenshots=true`. Estas capturas son la **referencia visual de iOS** para todo el plan. Se guardan en `output/macos-1.0/ios-referencia/`.

Un fallo se compara con cada lado por separado. Si ya existía, se registra; si lo creó la unión, se corrige aquí.

## A4. Comprobar herramientas · Sonnet medio

Cada comprobación dura alrededor de un minuto. El resultado va a `output/macos-1.0/herramientas.md`.

- [ ] Un mensaje corto a Astra medio y alto, Neon alto, Muse MAX y Sonnet bajo. Si uno responde «sin cuota», se aplica la pausa.
- [ ] Astra abre un MP4 corto de prueba y describe tres momentos con su segundo. Si no puede leer vídeo, probar fotogramas a 4 por segundo con marca de tiempo y registrar el cambio.
- [ ] Rama de prueba con un flujo mínimo en `macos-26`, `macos-15-intel` y `macos-26-intel`:
  - versión de Xcode, SDK y XcodeGen;
  - una ventana SwiftUI controlada por XCUITest;
  - vídeo del resultado, `screencapture -v` y permisos;
  - `leaks`, `xctrace`, y Address y Thread Sanitizer;
  - la app de Mac escucha en 127.0.0.1 y en la dirección local, y el simulador conecta con las dos;
  - Bonjour entre el simulador y la Mac;
  - `hdiutil create` y `codesign --sign -`.
- [ ] Comprueba las versiones de SwiftNIO, NIOTransportServices, NIOSSL y swift-certificates con macOS 14 y las dos arquitecturas. Fija versiones exactas.

## A5. Cerrar la matriz · Muse, revisa Opus bajo

- [ ] Muse compara la base definitiva con la leída (`9fb38f5d` + `2d32641f`) y devuelve archivos, pantallas, ajustes y textos nuevos.
- [ ] Muse recorre cada archivo de `UI/`, `Home/` y `Recap/` y lista botones, menús, diálogos, estados y errores que no tengan fila. Sin copiar código.
- [ ] Opus bajo comprueba en el código cada hallazgo y completa `matriz.md`.
- [ ] Muse lista las páginas de `docs/` que quedarán desactualizadas. Es la entrada del bloque E.

## Terminado

- [ ] Base verde o con fallos previos demostrados.
- [ ] Ninguna fila de la matriz sin responsable ni prueba.
- [ ] Vía de vídeo elegida y probada.
- [ ] Referencia visual de iOS descargada.
- [ ] Línea en el registro del plan maestro.
