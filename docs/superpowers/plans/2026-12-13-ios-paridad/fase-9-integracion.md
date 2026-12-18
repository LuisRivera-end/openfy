# Fase 9 · Integración, QA y versión

> **Responsable:** el orquestador (GPT Astra medium en Codex, con la skill `orquestacion-agentes-general`), sin Claude | **Apoyo:** GPT `gpt-6.1-terra` (QA visual), GPT `gpt-6.1-terra` high (revisión en frío), Gemini Hydrogen medium (documentación y Novedades) | **Worktree:** `C:/Users/lelie/.codex/worktrees/openfy-ios-9/openfy` | **Rama:** `codex/ios-paridad-f9`

Antes de empezar, aplica las reglas comunes de [README.md](README.md). Solo la ejecuta el orquestador; ningún paso de versión o publicación empieza antes de superar la Puerta 2 y las pruebas del dueño en el iPhone.

## Dependencias
Ola 4: las olas 1 a 3 ya están integradas y verificadas (olas 1=(0, 1, 2, 3a), 2=(4, 5, 3b) y 3=(6, 7, 8), combinadas en el orden de integración 0 → 1 → 3a → 2 → 4 → 5 → 3b → 6 → 7 → 8, con los archivos compartidos de la 6 antes que los de la 7), cada fase con su CI en verde y su QA cerrada. Esta fase **no combina** las fases: verifica que están en `dev` en ese orden y publica.

## Pasos
1. **Verificación de la integración:** confirmar en `dev` las olas 1 a 3 combinadas (fases 0, 1, 3a, 2, 4, 5, 3b, 6, 7 y 8) en el orden de integración y repetir la CI de iOS sobre `dev` (`gh workflow run ios.yml --ref dev`). Si falta alguna o la CI no está verde, se para aquí.
2. **Revisión en frío** por fase con las skills `code-review` y `design:accessibility-review`. Los hallazgos se separan en «error de implementación» (se corrige ya, en la rama de su fase) y «requisito» (va al plan).
3. **QA visual completa:** GPT terra descarga `capturas-ios` de la CI de `dev` y las compara pantalla a pantalla con `output/ios-parity/android-shots/`, en los cuatro temas, claro y oscuro. Informe en `output/ios-parity/qa-final/informe.md`.
4. **Puerta 2 del dueño (bloqueante):** artifact con capturas reales de iOS, Android y Windows lado a lado (Inicio, Buscar, Biblioteca, artista, álbum, Favoritas, reproductor, letras, cola, Ajustes, Personalización, Descargas). Sin aprobación expresa del dueño no se sigue.
5. **iPhone físico (bloqueante):** el dueño repite el recorrido de los dos paquetes de vídeo y prueba descargas sin conexión (Favoritas completas), Big Picture, vídeo con pantalla bloqueada y Recap. Lo que solo se haya probado en el simulador no se da por hecho. Si alguna prueba falla, el arreglo vuelve a la fase correspondiente y se repiten los pasos 1 a 5.
6. **Versión** (solo tras 4 y 5): subir `package.json`, entrada de Novedades en español en `shared/release-notes.json` (`docs/general/release-notes.md`), actualizar `docs/platforms/ios/ios-native.md` (quitar «sin vídeos musicales ni Recap») y `CLAUDE.md` (sección iOS).
7. **Publicación del `.ipa`** (solo tras 4, 5 y 6): crear el release y ejecutar `gh workflow run ios.yml --ref dev -f tag=<tag> -f publish=true`; comprobar que la AltStore Source muestra la versión nueva.
8. Marcar el plan como terminado, con las notas de ejecución de cada fase (agente, respaldos usados, hallazgos), citando la combinación por olas en `dev` y la aprobación de la Puerta 2 y del iPhone.

## Hecho cuando
- Todas las fases están en `dev` con la CI de iOS en verde, verificadas en el orden de integración.
- El dueño aprobó la Puerta 2 y superó las pruebas en el iPhone físico, en ese orden y antes de publicar.
- El `.ipa` nuevo está publicado en la Source.
