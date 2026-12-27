# Bloque B · Cimientos

> **Depende de:** A | **Salida:** la Mac compila con el motor de iOS, iOS sigue verde y los contratos existen con cuerpos mínimos

Los cinco encargos corren a la vez. B1 y B2 no comparten archivos.

---

## B1. Motor en Mac · GPT 6.3 Astra alto

**Objetivo:** todo lo «Compartido» y «Adaptado» de la matriz compila para macOS 14 y sus pruebas pasan.

1. Escribe `ios/Openfy/Platform/` según `contratos.md`.
2. Entrega al Orquestador `macos/project.yml` propuesto:
   - objetivo `Openfy` con plataforma macOS, `PRODUCT_MODULE_NAME: Openfy`, `MACOSX_DEPLOYMENT_TARGET: "14.0"`, `ARCHS: "arm64 x86_64"`;
   - fuentes `../ios/Openfy` con las exclusiones exactas de la matriz y `Openfy/`;
   - QuickJS como biblioteca estática de macOS;
   - recursos `build/provider`, `build/recap-player`, `build/scenes-player` y `../shared/release-notes.json`;
   - GRDB, ZIPFoundation y los paquetes de red con versión fija;
   - `Info.plist` con red local, Bonjour, esquema `openfy`, fuentes (`ATSApplicationFontsPath`) y la excepción de 127.0.0.1;
   - pruebas: `../ios/OpenfyTests` sin los casos de la matriz, `OpenfyMacTests` y `OpenfyMacUITests`.
3. Resuelve los seis tipos que cruzan la frontera.
4. `AudioOutputCoordinator`: escucha con Core Audio la salida predeterminada y si el dispositivo sigue vivo. `outputLost` solo cuando la salida en uso desaparece. Observa `NSWorkspace` para reposo.
5. `PlaybackController`: volumen, traspaso y `queueRevision` según el contrato. El volumen se aplica en las dos pistas y en el vídeo.
6. `NowPlaying`: `playbackState` en cada cambio de estado; sin imagen animada en Mac.
7. App Nap: actividad solo mientras suena, liberada al pausar.
8. Elimina bloqueos del hilo principal que la Mac hereda y que `estabilidad.md` prohíbe. Si el cambio también beneficia a iOS, hazlo para las dos y dilo.
9. Primera compilación: mide la señal tras el ecualizador, la normalización y una mezcla. Si `MTAudioProcessingTap` no entrega audio en Mac, detén B1 y avisa al Orquestador antes de seguir.

**Terminado:** `xcodebuild test` en Mac y en el simulador de iOS; lista exacta de casos omitidos en Mac con su motivo.

---

## B2. Diario, relojes y protocolo · GPT 6.3 Astra alto

**Objetivo:** la base de datos admite varios vínculos y el papel de servidor, y el protocolo del enlace está probado sin red.

1. Migración `v9-sync-links` con las tablas del diseño. Conserva `operationId` y `sequence` de la bandeja. Una sola transacción.
2. `LibraryRepository`: cada cambio local escribe una fila de diario. Aplicar un cambio recibido escribe su fila con el origen, para que se reenvíe a los demás y no vuelva a quien lo envió.
3. `SyncStore` por vínculo y `SyncHubStore`. El segundo reproduce **todas** las reglas de `server/utils/device-sync.ts` y `saved-albums.ts`: secuencias, huella de operaciones repetidas, copias de conflicto y límite de 100 caracteres, `applyPortable`, listas locales, borrado con edición intermedia, purga al desactivar el historial, identidad de escucha y sustitución al volver a vincular.
4. Excepción de identidad de escucha descrita en el diseño.
5. `SyncStamp` en Swift, TypeScript y C#, con el mismo contrato.
6. Servidor de Node: guarda y devuelve `stamp`. Sube el esquema una versión y actualiza `scripts/package-desktop.ps1`, `server/utils/update-maintenance.ts`, `server/utils/desktop-bridge.ts`, `desktop/Openfy.Setup/Transaction.cs` y las pruebas de migración.
7. `ListeningClock` con tiempo heredado.
8. `Link/Core`: mensajes, número de comprobación, desfase de relojes, `HandoffMachine`, límites y `openfy-link-contract.json`.
9. `LinkModel` y `PlaybackIntent` completos, con un `LinkDriver` simulado para sus pruebas y para `LinkModel.preview`.
10. Tokens: una entrada del Llavero por vínculo en iOS y archivo `0600` en Mac.

**Pruebas**

- `SyncLinksMigrationTests`: sin vínculo, con vínculo y bandeja llena, con historial compartido y con base interrumpida.
- Tres equipos con 1000 semillas fijas y entregas desordenadas, repetidas y perdidas.
- `HandoffMachine`: cada mensaje perdido, duplicado y tardío.
- Las respuestas de `SyncHubStore` y de Node coinciden sobre los mismos casos de `lan-sync-contract.json`.
- `npm test`, `Openfy.Tests` y las pruebas de sincronización de Android.

**Terminado:** un iPhone con 0.19.5 vinculado conserva vínculo, bandeja e historial tras migrar.

---

## B3. CI, medición y datos · Sonnet 5.6 medio

1. `.github/workflows/macos.yml`, con trabajos en paralelo:

| Trabajo | Runner | Contenido |
|---|---|---|
| `test` | `macos-26` | Compilar y probar |
| `test-intel` | Intel elegido en A | Compilar y probar en `x86_64` |
| `sanitizers` | `macos-26` | Dos trabajos: Address con Undefined Behavior, y Thread |
| `estabilidad` | `macos-26` | Repeticiones, memoria y bloqueos, en grupos |
| `sesion-larga` | `macos-26` | 2 h; solo manual |
| `videos` | `macos-26` | Un trabajo por grupo de recorridos |
| `ecosistema` | `macos-26` | Mac y simulador juntos |
| `capturas` | `macos-26` | Cuatro temas, claro y oscuro |
| `package` | `macos-26` | Universal, firma, DMG y arranque desde el DMG |

   Se activa con cambios en `macos/**`, `ios/Openfy/**`, `ios/OpenfyTests/**`, `scenes-player/**`, `recap-player/**`, `android/provider-js/**`, `shared/**`, `tests/fixtures/**` y los adaptadores del servidor que ya vigila `ios.yml`. `sesion-larga`, `videos` y `capturas` solo se lanzan a mano. Acciones fijadas por SHA, como en `ios.yml`.
2. `ScreenshotFixtures` para Mac, con bibliotecas de 0, 50 y **5000** canciones, portadas generadas y audio sintético. Sin red salvo en el recorrido que la prueba.
3. `Diagnostics/MainThreadWatchdog.swift`: detecta bloqueos de 100 y 250 ms desde otro hilo, guarda duración y pantalla. Coste despreciable: una comprobación cada 50 ms solo con la app activa.
4. `Diagnostics/MemorySampler.swift`: huella de la app y de sus procesos WebKit.
5. `macos/scripts/`: `leaks.sh`, `memoria.mjs`, `bloqueos.mjs`, `ips.mjs` y `video.mjs`. Resumen legible en la página de la ejecución y JSON como artefacto.
6. Mide iOS y el motor de Mac **antes** de escribir la interfaz. Es la referencia para saber qué fugas son nuevas.

**Terminado:** `macos.yml` corre con una ventana vacía y un fallo provocado de cada tipo (fuga, bloqueo, cierre) hace fallar su trabajo.

---

## B4. Mockups · Gemini Neon alto

**Entrada:** capturas de iOS de A3, diseño de Mac y tokens de `shared/themes`.

**Entrega** en `output/macos-1.0/mockups/`, a 1180 × 760 y 860 × 600:

- Todas las páginas, el mini, el ampliado con letras y con cola, vídeo, «Cruce», Big Picture clásico, el editor de Escenas, Recap, Ajustes completos, «Tus equipos» con sus cuatro formas de vincular, selector de dispositivo, aviso de continuar, control remoto, barra de menús y minirreproductor.
- Clásico oscuro para todas. Glass claro, Clay claro y Minimal oscuro para Inicio, álbum, ampliado y Ajustes.
- Estados vacío, cargando, error y sin conexión donde existan.
- `medidas.md` con tamaños, separaciones, columnas, comportamiento al redimensionar y movimiento.

**Criterio:** reconocible como Openfy de iOS al lado de sus capturas, y como app de Mac sin explicaciones. El Orquestador contrasta cada mockup con la matriz; un control que falte se corrige antes de C. No hay aprobación del dueño en este punto.

---

## B5. Modo Mac de Escenas · GPT 6.3 Astra medio

1. `bridge.ts` separa transporte de diseño táctil. `#stage` y `#settings` conservan su significado en iOS y Android. La Mac usa `#stage-mac` y `#settings-mac`.
2. `build-scenes-player.mjs --mac`: archivos locales y script clásico, con diseño de escritorio.
3. 60 fps, puntero, rueda y teclado como en Windows. Cero dibujo con `expanded: false`.
4. Al cerrar: `dispose()` completo, `loseContext()` y sin temporizadores. Comprueba 50 aperturas sin contextos vivos.
5. `native.mac` en el contrato y pruebas en `scenes-host.test.ts`.
6. Comprueba que los paquetes de iOS, Android y Windows no cambian de comportamiento: `scenes-host.test.ts`, `big-picture-scenes.spec.ts` y `--scenes-check` de 62 fondos.

---

## Cierre de B · Orquestador

- [ ] Integra B2, B1, B5 y B3, en ese orden.
- [ ] Escribe los tipos de `contratos.md` que falten con cuerpos mínimos, `UpdateChannel` con su contrato, y la ventana de Mac navegable con páginas vacías.
- [ ] `macos.yml` e `ios.yml` verdes. Congela contratos.
