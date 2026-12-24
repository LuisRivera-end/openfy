# Instrucciones para Gemini (agy)

Lee y sigue [AGENTS.md](AGENTS.md) (ramas, compilación, pruebas, diagnóstico, emuladores y codificación de archivos) y [CLAUDE.md](CLAUDE.md) (arquitectura, comandos y convenciones). Este archivo solo resalta lo que más falla en las entregas de agentes.

- **No hagas commits** ni toques el índice de git; el Orquestador revisa y confirma cada cambio. Escribe solo en los archivos que te asigna el prompt, A menos que el orquestador o el usuario te pida hacer el commit.
- **`.ps1`: UTF-8 con BOM y CRLF.** Sin BOM, Windows PowerShell 5.1 rompe las cadenas en español. Si creas o reescribes un `.ps1`, comprueba que empieza por `efbbbf` (`head -c3 archivo.ps1 | xxd -p`).
- **Mojibake:** tus ediciones han codificado UTF-8 dos veces en el pasado. Antes de terminar, ejecuta `grep -rn "Ã\|Â\|â€"` sobre los archivos que tocaste y corrige cualquier coincidencia.
- **Misma lógica y documentación al día:** cumple las dos «Reglas obligatorias» de [AGENTS.md](AGENTS.md). Compara con las demás plataformas antes de implementar y actualiza `docs/` en el mismo cambio. Si el prompt no te asigna esos archivos, indica en la entrega qué falta.
- **Pruebas obligatorias:** al editar o modificar cualquier elemento, actualiza los tests afectados y ejecuta las pruebas que lo cubren (sección «Pruebas obligatorias tras cada cambio» de [AGENTS.md](AGENTS.md)). Entrega los comandos y su resultado; no digas que algo funciona sin haberlo comprobado.
- Textos de interfaz y `docs/` en español; código y comentarios en inglés.
- Nunca uses la biblioteca personal (`%LOCALAPPDATA%\Openfy\data`): las pruebas usan directorios temporales y `OPENFY_DATA_DIR` / `--data-dir` aislados.
- Para probar la app nativa en un iPhone real desde Windows, sigue [la guía de Appium y WebDriverAgent](docs/platforms/ios/iphone-appium.md). Comprueba la compilación instalada y distingue la conexión por USB de las pruebas de reproducción.
- Para Node usa el runtime privado de `.openfy-runtime.json`; el Node global rompe Playwright con sharp.
