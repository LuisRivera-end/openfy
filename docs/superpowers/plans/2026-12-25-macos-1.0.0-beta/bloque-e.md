# Bloque E · Versión 1.0.0 beta

> **Agentes:** Astra medio (canal y paquetes), Sonnet medio (comprobación), Orquestador (documentación y entrega), Muse (búsqueda) | **Depende de:** D

La interfaz `UpdateChannel` y sus casos se escriben al cerrar B, para que C3 los use. Aquí se completan todas las plataformas.

## E1. Canal de versiones · Astra medio

- [ ] `package.json`: `version` 1.0.0 y `openfyChannel` `beta`.
- [ ] `update-channel-contract.json` y su regla en `shared/utils/update-channel.ts`, `desktop/Openfy.Core/UpdateFeed.cs`, `android/.../updates/GitHubUpdates.kt`, `ios/Openfy/Updates/GitHubUpdates.swift` y Mac.
- [ ] Casos: estable ve beta (no), beta ve beta, beta ve final con la misma versión y compilación mayor, beta ve final con compilación menor (no), borrador (no) y etiqueta inválida (no).
- [ ] «1.0.0 beta» visible en Ajustes, Contacto y Novedades de todas. La versión numérica no lleva texto.
- [ ] Entrada en `shared/release-notes.json` en español, con lo que notará una persona.
- [ ] AltStore: `source-beta.json` en `ios/scripts/source-entry.mjs` y `site/scripts/build-altstore-source.mjs`. La Source estable no incluye betas.
- [ ] El feed local de Windows sigue funcionando para el dueño. `package-desktop.ps1` publica con canal.
- [ ] Android: `versionCode` mayor que el de 0.19.5.

## E2. Paquetes · Astra medio

- [ ] `scripts/package-macos.sh`: universal, firma ad-hoc de dentro hacia fuera, `codesign --verify --deep --strict`, DMG con enlace a Aplicaciones, `openfy-macos-update.json` (versión, compilación, bundle, tamaño, SHA-256, sistema mínimo y URL) y avisos de licencias.
- [ ] `macos.yml` acepta `tag` y `publish` como `ios.yml`. Sin `publish` no sube nada.
- [ ] El paquete se copia desde el DMG a otra carpeta y arranca con datos vacíos y con una base de la versión anterior de iOS. `lipo -archs` muestra las dos arquitecturas.
- [ ] La GPLv3 no se extiende a la Mac por el reconocimiento, porque no lo incluye. Se revisan las licencias reales de los paquetes añadidos.
- [ ] Windows con `-FeedRoot` aislado y `-NoInstall`; APK firmado; `.ipa` de prueba.

## E3. Sitio · Astra medio

- [ ] Descarga de Mac con requisitos y los pasos de Gatekeeper: abrir, ir a Ajustes del Sistema › Privacidad y seguridad y elegir «Abrir igualmente».
- [ ] Beta claramente separada de la versión estable, en español e inglés.
- [ ] Pruebas y compilación del sitio.

## E4. Documentación · Orquestador, con la lista de Muse

| Página | Cambio |
|---|---|
| `docs/platforms/macos/README.md`, `macos-native.md`, `macos-validation.md` | Nuevas |
| `docs/system/openfy-link.md` | Nueva, a partir del diseño y de lo que quedó |
| `docs/system/lan-sync.md` | Mac como servidor, varios vínculos, `stamp`, TXT y esquema |
| `docs/general/platform-parity.md` | Columna de Mac y excepciones |
| `docs/platforms/ios/ios-native.md` | Vínculos, canal, `Platform/`, migración v9 |
| `docs/general/big-picture.md`, `alerts.md`, `release-notes.md` | Mac |
| `docs/system/contact-reports.md`, `session-diagnostics.md`, `telemetry.md`, `mixup-automix.md`, `recap.md`, `music-videos.md`, `downloads.md` | Mac donde aplique |
| `docs/README.md`, `docs/platforms/README.md`, `docs/system/README.md`, `docs/superpowers/README.md` | Índices y estados |
| `CLAUDE.md`, `AGENTS.md`, `README.md` | Comandos, arquitectura, contratos, esquema y matriz de pruebas |

- [ ] `rg` de afirmaciones que ya son falsas: «cuatro plataformas», «no existe app de Mac», «un solo PC», esquema anterior.

## E5. Comprobación final · Sonnet

- [ ] Suite completa sobre el commit de versión. Si E cambió código de producto, se repite la parte afectada de D7.
- [ ] Una app 0.19.5 de cada plataforma no ofrece la beta. Se prueba con respuestas simuladas de GitHub.

## E6. Entrega · Orquestador

`output/macos-1.0/entrega/`: DMG, `.ipa`, APK, instalador, matriz con resultados, porcentaje real de la primera ejecución, vídeos finales, informe de Astra, informe de estabilidad, capturas y lista de lo no comprobado.

**Se pregunta al dueño, por separado:**

1. Abrir el PR de `codex/macos-1.0` a `dev`.
2. Crear `v1.0.0-build.N` como pre-release y subir los paquetes.

Hasta entonces nada se publica. Una beta **no** pasa a `main`: el flujo de `main` es para versiones aceptadas.
