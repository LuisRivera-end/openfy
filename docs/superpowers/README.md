# Especificaciones y planes (`superpowers/`)

> **Categoría:** Índice histórico y técnico (`specs/` y `plans/`) | **Estado:** Archivo categorizado

Especificaciones de diseño (`specs/`) y planes de implementación por fases (`plans/`) generados durante el desarrollo de Openfy. Cada archivo conserva la fecha y el detalle de decisiones técnicas o criterios de revisión; para el estado vigente resumido, consulta también las carpetas `docs/platforms/`, `docs/system/` y `docs/general/`.

## Especificaciones de diseño (`specs/`)

| Documento | Categoría | Plataformas | Estado | Resumen |
|---|---|---|---|---|
| [2026-11-15-novedades-design.md](specs/2026-11-15-novedades-design.md) | General · Lanzamientos | Windows, Web/PWA | Implementado | Cuadro «Novedades» único tras actualizar desde `shared/release-notes.json` |
| [2026-11-15-recientes-por-contexto-design.md](specs/2026-11-15-recientes-por-contexto-design.md) | Sistema general · Telemetría | Backend, Windows, Web/PWA | Implementado | Agrupación de «Escuchado recientemente» por origen (`song`, `favorites`, `playlist`, `album`, `artist`) |
| [2026-11-17-android-ui-redesign-design.md](specs/2026-11-17-android-ui-redesign-design.md) | Plataforma · Android | Android | Implementado | Rediseño completo de interfaz Compose, tokens, portadas 1024 px, iluminación y pantalla de bloqueo |
| [2026-11-18-landing-site-design.md](specs/2026-11-18-landing-site-design.md) | Plataforma · Sitio público | Sitio público (`site/`) | Implementado | Landing independiente Vite + GSAP + Lenis, bilingüe ES/EN y descargas de GitHub |
| [2026-11-19-album-pages-design.md](specs/2026-11-19-album-pages-design.md) | General · Diseño UI | Windows, Web/PWA, Android | Implementado | Páginas de álbum teñidas con `albumTint` (OKLab), nota editorial Apple/YTM y vídeo de cabecera |
| [2026-11-19-artist-identity-design.md](specs/2026-11-19-artist-identity-design.md) | General · Diseño UI | Windows, Web/PWA, Android | Implementado | Identidad visual de artista (`artistTheme`), degradado `base → secondary → deep`, vídeo editorial y «Resultado más relevante» |
| [2026-11-21-colorful-openfy-design.md](specs/2026-11-21-colorful-openfy-design.md) | General · Temas (0.7.0) | Web/PWA, Windows, Android | Implementado (Fase 1 Lila) | Arquitectura de temas por dispositivo: Clásico, Lila Glass y Lila Material 3 |
| [2026-11-25-lila-clay-design.md](specs/2026-11-25-lila-clay-design.md) | General · Temas (0.7.3) | Web/PWA, Windows, Android | En preparación (F0–F1) | Lote 2 Lila Clay: claymorfismo táctil opaco (`surface: "clay"`) en claro y oscuro |
| [2026-11-26-lila-minimal-design.md](specs/2026-11-26-lila-minimal-design.md) | General · Temas (0.7.4) | Web/PWA, Windows, Android | Implementada (0.7.4, Puerta 2 aprobada) | Lote 3 Lila Minimal: minimalismo de líneas finas, plano y opaco (`surface: "minimal"`) en claro y oscuro |
| [2026-12-08-big-picture-video-memoria-y-cola.md](specs/2026-12-08-big-picture-video-memoria-y-cola.md) | Sistema y Plataformas · Big Picture Vídeo | Compartido, Web/PWA, Windows, Android | Implementado (pendiente iPhone físico y confirmación del propietario) | Fuga de memoria en Big Picture Vídeo (Windows), cola «Resolver visibles» (`queueCard`), letras, telemetría y parpadeo en PWA |
| [2026-12-24-automix-fundamentos-design.md](specs/2026-12-24-automix-fundamentos-design.md) | Sistema general · Mixup | Servidor, Web/PWA, Windows, Android, iOS | Aprobado, en implementación | AutoMix, entrega 1: mezclas sin silencio, compás con compás y sin cambiar el tono |
| [2026-12-24-settings-android-design-parity.md](specs/2026-12-24-settings-android-design-parity.md) | General · Diseño UI | Windows, Web/PWA | Implementado | Paridad visual de Ajustes (Hub y subpáginas) con el diseño de tarjetas, chips e iconos de Android |
| [2026-12-25-contacto-reportes-design.md](specs/2026-12-25-contacto-reportes-design.md) | Sistema general · Contacto | Web/PWA, Windows, Android, iOS | Implementado | Formularios de error y sugerencia por correo, con datos técnicos y registros |
| [2026-12-25-macos-nativo-design.md](specs/2026-12-25-macos-nativo-design.md) | Plataforma · macOS | macOS | Implementado; beta sin publicar | App nativa con el motor de iOS, ventana propia y funciones de escritorio |
| [2026-12-25-openfy-link-design.md](specs/2026-12-25-openfy-link-design.md) | Sistema general · Sincronización | macOS, iOS; servidor y Android compatibles | Implementado; falta probarlo con equipos físicos | Vincular, sincronizar, continuar, controlar y copiar archivos entre iPhone y Mac |

## Planes de implementación (`plans/`)

| Documento | Categoría | Plataformas | Estado | Spec relacionada |
|---|---|---|---|---|
| [2026-11-15-recientes-por-contexto.md](plans/2026-11-15-recientes-por-contexto.md) | Sistema general · Telemetría | Backend, Windows, Web/PWA | Implementado | [2026-11-15-recientes-por-contexto-design.md](specs/2026-11-15-recientes-por-contexto-design.md) |
| [2026-11-15-recientes-por-contexto-resultados.md](plans/2026-11-15-recientes-por-contexto-resultados.md) | Sistema general · Telemetría | Backend, Windows, Web/PWA | Registro (2026-11-15) | [2026-11-15-recientes-por-contexto.md](plans/2026-11-15-recientes-por-contexto.md) |
| [2026-11-21-colorful-openfy-f0-f1.md](plans/2026-11-21-colorful-openfy-f0-f1.md) | General · Temas (0.7.0) | Web/PWA, Windows, Android | Completado (F0–F1) | [2026-11-21-colorful-openfy-design.md](specs/2026-11-21-colorful-openfy-design.md) |
| [2026-11-22-colorful-openfy-f2-tokens.md](plans/2026-11-22-colorful-openfy-f2-tokens.md) | General · Temas (0.7.0) | Web/PWA, Windows, Android | Completado (F2) | [2026-11-21-colorful-openfy-design.md](specs/2026-11-21-colorful-openfy-design.md) |
| [2026-11-22-colorful-openfy-f3-personalization.md](plans/2026-11-22-colorful-openfy-f3-personalization.md) | General · Temas (0.7.0) | Web/PWA, Windows, Android | Completado (F3) | [2026-11-21-colorful-openfy-design.md](specs/2026-11-21-colorful-openfy-design.md) |
| [2026-11-22-colorful-openfy-f4-lilac-glass.md](plans/2026-11-22-colorful-openfy-f4-lilac-glass.md) | General · Temas (0.7.0) | Web/PWA, Windows, Android | Completado (F4) | [2026-11-21-colorful-openfy-design.md](specs/2026-11-21-colorful-openfy-design.md) |
| [2026-11-22-colorful-openfy-f5-lilac-material.md](plans/2026-11-22-colorful-openfy-f5-lilac-material.md) | Plataforma · Android (Temas) | Android | Completado (F5) | [2026-11-21-colorful-openfy-design.md](specs/2026-11-21-colorful-openfy-design.md) |
| [2026-11-25-motion-ui.md](plans/2026-11-25-motion-ui.md) | General · Motion UI (0.7.1) | Web/PWA, Windows, Android | Completado (Fases 1–3) | [Animaciones de interfaz (Motion UI)](../general/motion-ui.md) |
| [2026-11-25-android-lyricsfile-phase2.md](plans/2026-11-25-android-lyricsfile-phase2.md) | Plataforma · Android (Letras) | Android | Completado (Fase 2) | [Verificación del sistema de letras](../system/lyrics-validation.md) |
| [2026-11-25-colorful-openfy-lote2-lila-clay.md](plans/2026-11-25-colorful-openfy-lote2-lila-clay.md) | General · Temas (0.7.3) | Web/PWA, Windows, Android | En ejecución (F0–F1) | [2026-11-25-lila-clay-design.md](specs/2026-11-25-lila-clay-design.md) |
| [2026-11-26-colorful-openfy-lote3-lila-minimal.md](plans/2026-11-26-colorful-openfy-lote3-lila-minimal.md) | General · Temas (0.7.4) | Web/PWA, Windows, Android | Completado (F0–F6) | [2026-11-26-lila-minimal-design.md](specs/2026-11-26-lila-minimal-design.md) |
| [2026-12-24-automix-fundamentos-windows.md](plans/2026-12-24-automix-fundamentos-windows.md) | Sistema general · Mixup | Servidor, Windows | En ejecución | [2026-12-24-automix-fundamentos-design.md](specs/2026-12-24-automix-fundamentos-design.md) |
| [2026-12-25-contacto-reportes.md](plans/2026-12-25-contacto-reportes.md) | Sistema general · Contacto | Web/PWA, Windows, Android, iOS | Implementado | [2026-12-25-contacto-reportes-design.md](specs/2026-12-25-contacto-reportes-design.md) |
| [2026-12-25-macos-1.0.0-beta.md](plans/2026-12-25-macos-1.0.0-beta.md) y [encargos](plans/2026-12-25-macos-1.0.0-beta/README.md) | Plataforma · macOS | macOS e iOS; versión y canal en todas | En la comprobación final | [2026-12-25-macos-nativo-design.md](specs/2026-12-25-macos-nativo-design.md), [2026-12-25-openfy-link-design.md](specs/2026-12-25-openfy-link-design.md) |
