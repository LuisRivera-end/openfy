# Fase 9 · Integración, QA y versión

> **Responsable:** el orquestador (Claude; sin Claude, GPT Astra medium con el dueño haciendo commits y fusiones) | **Apoyo:** GPT `gpt-6.1-terra` (QA visual), Claude Opus o Muse Ember 1.1 MAX (revisión en frío), Gemini Hydrogen medium (documentación y Novedades)

Antes de empezar, aplica las reglas comunes de [README.md](README.md). Esta fase sí hace commits y PR, y solo la ejecuta el orquestador.

## Dependencias
Fases 0 a 8 terminadas, cada una con su CI en verde y su QA visual cerrada.

## Pasos
1. **Fusión ordenada** en `dev`, una PR por fase, en este orden: 0 → 1 → 3a → 2 → 4 → 5 → 3b → 6 → 7 → 8. Antes de cada fusión, `dev` se fusiona en la rama de la fase y se repite la CI de iOS (`gh workflow run ios.yml --ref <rama>`).
2. **Revisión en frío** por fase con las skills `code-review` y `design:accessibility-review`. Los hallazgos se separan en «error de implementación» (se corrige ya) y «requisito» (va al plan).
3. **QA visual completa:** GPT terra descarga `capturas-ios` de la CI de `dev` y las compara pantalla a pantalla con `output/ios-parity/android-shots/`, en los cuatro temas, claro y oscuro. Informe en `output/ios-parity/qa-final/informe.md`.
4. **Puerta 2 del dueño:** artifact con capturas reales de iOS, Android y Windows lado a lado (Inicio, Buscar, Biblioteca, artista, álbum, Favoritas, reproductor, letras, cola, Ajustes, Personalización, Descargas).
5. **iPhone físico:** el dueño repite el recorrido de los dos paquetes de vídeo y prueba descargas sin conexión (Favoritas completas), Big Picture, vídeo con pantalla bloqueada y Recap. Lo que solo se haya probado en el simulador no se da por hecho.
6. **Versión:** subir `package.json`, entrada de Novedades en español en `shared/release-notes.json` (`docs/general/release-notes.md`), actualizar `docs/platforms/ios/ios-native.md` (quitar «sin vídeos musicales ni Recap») y `CLAUDE.md` (sección iOS).
7. **Publicación del `.ipa`:** crear el release y ejecutar `gh workflow run ios.yml --ref dev -f tag=<tag> -f publish=true`; comprobar que la AltStore Source muestra la versión nueva.
8. Marcar el plan como terminado, con las notas de ejecución de cada fase (agente, respaldos usados, hallazgos).

## Hecho cuando
- Todas las fases están en `dev` con la CI de iOS en verde.
- El dueño aprobó la Puerta 2 y la prueba en el iPhone.
- El `.ipa` nuevo está publicado en la Source.
