# Plataforma · Sitio público (`site/`)

> **Categoría:** Índice de plataforma · Sitio público | **Código:** `site/`, `.github/workflows/pages.yml`

Sitio estático informativo y de descargas de Openfy publicado en GitHub Pages (`luisrivera-end.github.io/openfy/`). Usa su propio `package.json`, Vite + TypeScript, GSAP (`ScrollTrigger`, `SplitText`) y Lenis, separado de la PWA y del servidor raíz.

## Elementos principales en el código

| Elemento | Ubicación | Qué contiene |
|---|---|---|
| **Aplicación estática** | `site/src/` | Secciones (`sections/`), idiomas (`i18n/es.json`, `i18n/en.json`), cliente de releases (`lib/releases.ts`), reutilización del shader ambiental (`app/lib/ambient-gl.ts`) |
| **Medios pregenerados** | `site/scripts/fetch-media.mjs`, `site/src/data/media.json` | Captura portadas, motion art y fragmentos de letra desde un servidor aislado para versionarlos sin llamadas en runtime |
| **Notas de investigación** | `site/notes/motion-research.md` | Investigación técnica de coreografía de scroll y curvas de easing en GSAP + Lenis |
| **Pruebas y despliegue** | `site/tests/`, `.github/workflows/pages.yml` | Pruebas Playwright propias de la landing y despliegue automático a GitHub Pages desde `main` |

## Documentos del sitio público

| Documento | Tipo | Alcance y contenido |
|---|---|---|
| [site.md](site.md) | Arquitectura, comandos y publicación | Comandos independientes (`npm --prefix site`), GitHub Pages, rutas ES/EN, descarga de releases, medios reales y accesibilidad |
| [2026-11-18-landing-site-design.md](../../superpowers/specs/2026-11-18-landing-site-design.md) | Spec de diseño | Estructura de secciones, decisiones de arquitectura y reparto de trabajo inicial |
