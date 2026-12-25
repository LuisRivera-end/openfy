# Elementos generales y transversales

> **Categoría:** Índice general (multiplataforma) | **Código:** `app/`, `desktop/Openfy.Windows/Views/`, `android/.../ui/`, `shared/themes/`, `shared/release-notes.json`, `public/icons/`

Documentación de elementos transversales que aplican a varias plataformas de Openfy: dirección visual, sistema de temas, diseño de pantallas comunes, identidad e iconos, notas de versión, auditorías multiplataforma e hitos históricos.

## Documentos generales por subcategoría

### 1. Diseño visual y pantallas transversales

| Documento | Plataformas | Tipo | Alcance |
|---|---|---|---|
| [design.md](design.md) | Web/PWA, Windows, Android | Referencia de diseño | Paleta base, tipografía, estructura PC vs iPhone, cristal en marco, identidad de artista e iluminación de portada |
| [motion-ui.md](motion-ui.md) | Web/PWA, Windows, Android | Arquitectura, referencia y QA | Motores nativos (WAAPI/FLIP, DWM Composition, Compose), regla `effectiveMotionUi`, `"surface": "liquid"`, separación Fase 2/3 y verificación (0.7.1) |
| [home-design.md](home-design.md) | Windows, Web/PWA, Android | Diseño y datos | Algoritmo de descubrimiento v2, «Lanzamientos de [año]», jerarquía visual del inicio y sección específica de Android |
| [search-design.md](search-design.md) | Windows, Web/PWA | Especificación e implementación | Campo superior único, categorías (Todo, Canciones, Artistas, Álbumes), «Resultado más relevante» y scroll virtualizado/continuo |
| [collection-design.md](collection-design.md) | Windows, Web/PWA | Diseño y validación | Cabecera compacta de colecciones, filtros locales, mezcla desde primera posición y botón «Descargar favoritas» |
| [big-picture.md](big-picture.md) | Windows, Web/PWA, Android | Diseño y verificación | Modo reposo (+20 %), diseño centrado sin letra sincronizada, tarjeta «A continuación» (últimos 10 s), giro móvil y motion art |

> Ver también en plataformas: [native-design-parity.md](../platforms/windows/native-design-parity.md) (fidelidad WinUI respecto al CSS web) y [mobile-ux.md](../platforms/web-pwa/mobile-ux.md) (diseño móvil PWA/iPhone).

### Reglas multiplataforma

| Documento | Plataformas | Tipo | Alcance |
|---|---|---|---|
| [platform-parity.md](platform-parity.md) | Web/PWA, Windows, Android, iOS | Regla y registro | Misma lógica funcional, excepciones de plataforma y diferencias pendientes |
| [alerts.md](alerts.md) | Web/PWA, Windows, Android, iOS | Regla y referencia | Motivos, textos, acciones, duración y presentación de errores y confirmaciones |

### 2. Temas y apariencia

| Documento | Plataformas | Tipo | Alcance |
|---|---|---|---|
| [themes.md](themes.md) | Web/PWA, Windows, Android | Arquitectura y referencia | Sistema Colorful Openfy (0.7.0 / 0.7.1): Clásico (oscuro y claro), Lila Glass, Lila Material 3, fuente única `shared/themes/*.json`, capacidad `"surface": "liquid"` y zonas fijas |
| [guia-nuevos-temas.md](guia-nuevos-temas.md) | Web/PWA, Windows, Android | Guía de implementación y QA | Checklist completo por plataforma para añadir un tema nuevo (incluyendo `surface`), flujo F0–F6, herramientas de captura/diff y lecciones aprendidas |
| [appearance.md](appearance.md) | Web/PWA, Windows | Referencia e historial | Retirada del selector antiguo «Nuevo diseño» y consolidación de la apariencia única (hoy tema Clásico) |

### 3. Marca y lanzamientos

| Documento | Plataformas | Tipo | Alcance |
|---|---|---|---|
| [branding.md](branding.md) | Web/PWA, Windows, Android | Arquitectura y referencia | Selector de logotipo oficial/personalizado (`logos.json`, `<activity-alias>`, `.lnk`/bandeja, `/manifest.webmanifest`) y fuente global con importación privada `ttf`/`otf` (0.7.2) |
| [icons.md](icons.md) | Web/PWA, iOS, Windows, Android | Referencia de activos | Vector fuente `public/icons/openfy.svg`, variantes `shared/branding/logos.json` y generación (`npm run icons`) de PNG/SVG Web/iOS/maskable, ICO/PNG Windows y vectores Android |
| [release-notes.md](release-notes.md) | Windows, Web/PWA, Sitio público | Guía de contrato y formato | Formato de `shared/release-notes.json`, regla `releasesSince`, diálogo «Novedades» y validaciones al empaquetar |

### 4. Auditorías multiplataforma e historial

| Documento | Plataformas | Tipo | Alcance |
|---|---|---|---|
| [auditoria-memoria-rendimiento-2026-11-19.md](auditoria-memoria-rendimiento-2026-11-19.md) | Windows, Backend Node, Android | Auditoría técnica | Mediciones reales de memoria, handles y CPU, hallazgos W1–W8 / N1–N7 / A1–A6 y correcciones aplicadas |
| [implementation-progress.md](implementation-progress.md) | Windows, Web/PWA, Backend | Registro histórico (0.3.0) | Entrega 1794689701, pruebas de instalador/recuperación, gestos táctiles y escalado DPI |
| [verification.md](verification.md) | Web/PWA, Windows, iPhone | Registro histórico (0.1.0) | Primera validación automatizada y reporte inicial del iPhone físico |
