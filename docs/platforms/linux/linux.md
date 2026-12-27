# Openfy para Linux

> **Categoría:** Plataforma · Linux | **Plataformas:** Linux x64 y arm64 | **Tipo:** Instalación, operación y publicación | **Estado:** Vigente para 1.0.0 pre-release | **Código:** `packaging/linux/`, `scripts/package-linux.sh`, `.github/workflows/release-linux.yml`

`scripts/package-linux.sh` incluye el canal en `VERSION` y genera junto al archivo comprimido `openfy-linux-<arquitectura>-update.json` con versión, compilación, canal, plataforma, nombre, tamaño y SHA-256. `release-linux.yml` comprueba versión, compilación, arquitectura y canal frente a GitHub antes de adjuntar los dos manifiestos y sus sumas. El manifiesto usa `channel: stable` tanto en la etapa pre-release como en la final. Consulta los [canales de actualización](../../system/release-channels.md).

Cada release incluye `Openfy-<versión>-<compilación>-linux-x64.tar.gz` y `…-linux-arm64.tar.gz`. Contienen el mismo servidor de Node que usa la aplicación de Windows: la biblioteca SQLite, la API y la PWA que abren el iPhone, Android y el navegador. La aplicación nativa de Windows (WinUI) no tiene versión para Linux.

## Qué incluye

| Ruta | Contenido |
| --- | --- |
| `openfy` | Lanzador. Sin argumentos inicia el servidor en primer plano; `status` indica si arranca solo y si responde. |
| `node/bin/node` | Node 22 oficial; no hace falta instalar Node. |
| `app/.output` | Compilación de producción con `better-sqlite3`, `sharp` y FFmpeg para Linux. |
| `app/scripts/serve.mjs` | El mismo arranque que `npm start`: solo escucha en `127.0.0.1`. |
| `openfy.service` | Plantilla del servicio de systemd para el usuario. |
| `openfy.env.example` | Configuración de ejemplo. |

Requisitos: glibc 2.31 o posterior (Debian 11, Ubuntu 20.04, Fedora 32, RHEL/Rocky 9 o más recientes). El `better-sqlite3` precompilado necesita glibc 2.29, por lo que Debian 10 y RHEL 8 no funcionan. Alpine y otras distribuciones con musl tampoco. `scripts/check-linux-package.sh` prueba cada paquete en Debian 11, Ubuntu 20.04, Debian 12 y Ubuntu 24.04 antes de publicarlo.

## Instalación

```bash
mkdir -p ~/.local/opt
tar -xzf Openfy-*-linux-x64.tar.gz -C ~/.local/opt
~/.local/opt/Openfy-*/openfy            # prueba en primer plano; Ctrl+C para salir
~/.local/opt/Openfy-*/openfy install-service
```

`install-service` escribe `~/.config/systemd/user/openfy.service` apuntando a la carpeta extraída y lo activa (`enable --now`, `WantedBy=default.target`).

### Inicio automático

Es el equivalente del ajuste «Iniciar Openfy con Windows»: con el servicio instalado, Openfy se inicia solo cada vez que inicias sesión. Con `loginctl enable-linger "$USER"` arranca también al encender el equipo, sin una sesión abierta, que es lo recomendable si el equipo solo sirve la música al teléfono. `openfy status` muestra si el servicio está activado y en marcha, si el arranque sin sesión está activo y si el servidor responde en su puerto. `openfy uninstall-service` quita el servicio y el inicio automático sin tocar la biblioteca.

## Carpetas y configuración

- Biblioteca: `${XDG_DATA_HOME:-~/.local/share}/openfy/data`, o `OPENFY_DATA_DIR`.
- Configuración: `${XDG_CONFIG_HOME:-~/.config}/openfy/openfy.env`. `openfy config` la crea a partir del ejemplo y muestra su ruta. Admite las mismas variables que el `.env` del repositorio (`NITRO_PORT`, `OPENFY_ORIGIN`, `OPENFY_FFMPEG`, `OPENFY_MOTION_ART`…).
- Solo puede haber un servidor por biblioteca (`.openfy-library.lock`). Para mover una biblioteca de Windows, copia la carpeta `data` completa con el servidor detenido y apunta `OPENFY_DATA_DIR` a ella.

## Acceso desde el teléfono

Igual que en Windows, el servidor no se expone a la red: Tailscale Serve lo publica dentro de tu tailnet con HTTPS.

```bash
sudo tailscale serve --bg 3000
```

Añade la dirección exacta a `openfy.env` (`OPENFY_ORIGIN=https://tu-equipo.tu-tailnet.ts.net`) y reinicia con `systemctl --user restart openfy`. Sin `OPENFY_ORIGIN`, las peticiones que llegan por Tailscale se rechazan.

## Actualizar

Detén el servicio, extrae la versión nueva junto a la anterior y ejecuta `openfy install-service` desde la carpeta nueva. La biblioteca y la configuración no se mueven. Las migraciones de SQLite se aplican al arrancar, como en Windows; no vuelvas a una versión anterior después de abrir la biblioteca con una más nueva.

## Cómo se publica

`.github/workflows/release-linux.yml` se lanza a mano (`workflow_dispatch`) con la etiqueta de un release ya creado, por ejemplo `v0.6.3-build.1795300000`. Comprueba que la versión coincide con `package.json`, compila en `ubuntu-24.04` (x64) y `ubuntu-24.04-arm` (arm64) con `scripts/package-linux.sh`, prueba cada paquete en contenedores (estado, PWA, service worker, SQLite y una conversión AAC con el FFmpeg incluido) y sube los archivos al release. También añade sus huellas a `SHA256SUMS.txt`. La app se compila desde la etiqueta; los scripts de empaquetado salen de la rama que lanza el workflow, para poder corregirlos sin mover una etiqueta publicada.

```bash
gh workflow run release-linux.yml -R LuisRivera-end/openfy --ref dev -f tag=v0.6.3-build.1795300000
```

Los módulos nativos dependen de la plataforma, así que el paquete no se puede crear desde Windows. Para probarlo en local se puede ejecutar `scripts/package-linux.sh <compilación> <carpeta>` dentro de WSL o de otro Linux con Node 22.
