# Plataforma · Linux

> **Categoría:** Índice de plataforma · Linux | **Código:** `packaging/linux/`, `scripts/package-linux.sh`, `scripts/check-linux-package.sh`, `.github/workflows/release-linux.yml`

Distribución del servidor Node/Nitro y la PWA de Openfy para Linux (`x64` y `arm64`), empaquetada con su propio Node, `better-sqlite3`, `sharp`, FFmpeg y plantilla de servicio de usuario `systemd`. No existe aplicación nativa de escritorio para Linux.

## Elementos principales en el código

| Elemento | Ubicación | Qué contiene |
|---|---|---|
| **Archivos del paquete** | `packaging/linux/` | Lanzador `openfy`, plantilla `openfy.service`, `openfy.env.example` y guía rápida `LEEME.txt` |
| **Empaquetado y pruebas** | `scripts/package-linux.sh`, `scripts/check-linux-package.sh` | Construcción del `.tar.gz` y pruebas en contenedores Debian/Ubuntu |
| **Workflow de publicación** | `.github/workflows/release-linux.yml` | Compilación manual (`workflow_dispatch`) para x64/arm64 y subida al release en GitHub |

## Documentos de Linux

| Documento | Tipo | Alcance y contenido |
|---|---|---|
| [linux.md](linux.md) | Instalación, operación y publicación | Requisitos (`glibc >= 2.31`), contenido del tarball, `openfy install-service` / `systemd`, rutas XDG, Tailscale Serve, actualización y workflow de release |

## Documentos del sistema relevantes para Linux

- **Servidor, almacenamiento y API:** [system/README.md](../../system/README.md), [startup.md](../../system/startup.md), [downloads.md](../../system/downloads.md), [youtube-validation.md](../../system/youtube-validation.md), [telemetry.md](../../system/telemetry.md)
- **Web/PWA que sirve Linux:** [web-pwa/README.md](../web-pwa/README.md)
