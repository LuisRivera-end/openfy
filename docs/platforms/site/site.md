# Página principal (sitio público)

> **Categoría:** Plataforma · Sitio público | **Plataformas:** Sitio público e iOS | **Tipo:** Arquitectura, comandos y publicación | **Estado:** Vigente para 1.0.0 beta | **Código:** `site/`, `.github/workflows/pages.yml`

La descarga principal solo ofrece versiones estables. Pages ejecuta `node site/scripts/build-altstore-source.mjs site/dist` desde la raíz para generar las dos Sources. Con `SOURCE_CHANNEL=beta` se conserva la estable publicada y se escribe solo `source-beta.json`. Consulta los [canales de actualización](../../system/release-channels.md).

`site/` contiene la página informativa y de descargas de Openfy. Es un sitio estático independiente (Vite + TypeScript, sin framework) con GSAP (ScrollTrigger y SplitText) y Lenis para el movimiento. Tiene su propio `package.json`, así que no participa en `npm run build`, `npm test` ni `npm run typecheck` de la raíz.

## Comandos

```powershell
npm --prefix site ci
npm --prefix site run dev        # http://127.0.0.1:5180
npm --prefix site run typecheck
npm --prefix site run build      # genera site/dist
npm --prefix site run preview    # sirve site/dist en http://127.0.0.1:5181
npm --prefix site test           # Playwright (requiere build; usa la API de GitHub simulada)
node site/tests/capture.mjs <dir> # capturas de revisión a 375/768/1024/1440 px (con `vite preview` en 5181)
```

Las pruebas cubren ambos idiomas, que ninguna tarjeta de descarga corte su contenido entre 320 y 1920 px, el menú de pantallas pequeñas, las etiquetas de «Próxima versión», la resolución de descargas (incluida una release solo de Android), la caída a `/releases/latest`, movimiento reducido, ausencia de scroll horizontal y errores de consola, y que al cambiar de tamaño o de preferencia de movimiento a mitad de la secuencia fijada no se pierda la posición de lectura.

`site/dist` contiene la landing compilada. Vite genera rutas relativas (`base: './'`) para que el HTML, los scripts y los medios funcionen bajo `/openfy/`.

## GitHub Pages

En **Settings → Pages**, la fuente es **GitHub Actions**. El [workflow](../../../.github/workflows/pages.yml) compila `site/` tanto en `dev` como en `main` y prepara `site/dist` como artefacto. La fusión del PR de `dev` a `main` publica el sitio. El entorno `github-pages` permite despliegues desde `main`.

La dirección pública es [luisrivera-end.github.io/openfy](https://luisrivera-end.github.io/openfy/). La versión en inglés está en [/openfy/en/](https://luisrivera-end.github.io/openfy/en/).

## Idiomas

`/` es español y `/en/` inglés. Cada idioma tiene su propio HTML (título, descripción y `hreflang`) y comparte el mismo script, que toma el idioma de `<html lang>`. Todos los textos visibles están en `site/src/i18n/es.json` y `en.json`, con las mismas claves. Las «Novedades» se leen de `shared/release-notes.json` y se muestran en español en ambos idiomas, con un aviso en inglés.

## Descargas

`site/src/lib/releases.ts` consulta `GET /repos/LuisRivera-end/openfy/releases/latest` y busca `Openfy-Setup-*-x64.exe`, `Openfy-*-release.apk` y `SHA256SUMS.txt`. Si GitHub no responde en 6 s, los botones conservan el enlace a `/releases/latest`. La versión web/PWA no es un enlace: es una guía, porque cada persona sirve su propia biblioteca desde su PC con Tailscale.

La app nativa de iPhone todavía no se ofrece como descarga: su tarjeta indica que está en camino, sin fecha, y conserva la guía de la web app. Al publicar el primer `.ipa` hay que actualizar esa tarjeta, la pregunta frecuente y los textos de `how` y `hero`.

`site/src/lib/since.ts` compara la versión en la que llegó cada función con la última release. Si la release es anterior, muestra «Próxima versión» junto a la función o la entrada de Novedades. La etiqueta desaparece sola al publicar una release que la incluya, y no se muestra si GitHub no responde.

## Estructura

- `src/main.ts` monta las secciones en orden y arranca el movimiento.
- `src/types.ts` define el contrato de sección: `render(t)` devuelve el HTML; `animate(root, ctx)` crea todo el movimiento dentro de `ctx.mm.add(CONDITIONS, …)`, de modo que se revierte al cambiar de tamaño o de preferencia de movimiento.
- `src/lib/devices.ts` dibuja en HTML/CSS el teléfono (Inicio y reproductor de Android) y la ventana de Big Picture, a imagen de la app actual. `src/lib/art.ts` genera las portadas ficticias que representan archivos locales en Biblioteca.
- `src/sections/more.ts` dibuja con las mismas tarjetas «En el coche» (`#car`) y «Más funciones» (`#more`). CarPlay se presenta como preparado y pendiente de la autorización de Apple ([detalles](../car-audio.md)).
- El fondo del inicio reutiliza el renderizador ambiental de la app (`app/lib/ambient-gl.ts` y `shared/utils/ambient.ts`) con paletas de las portadas generadas; sin WebGL2 usa degradados CSS.

## Medios reales

Los mockups muestran portadas reales de YouTube Music, la portada animada de Apple Music de cada álbum y un fragmento corto de letra sincronizada de LRCLIB. Un sitio estático no puede pedir esos datos en tiempo de ejecución, así que se descargan una vez y se versionan:

```powershell
npm run build                     # en la raíz: el script usa .output/server
npm --prefix site run media       # regenera site/src/data/media.json y site/src/assets/media/
```

`site/scripts/fetch-media.mjs` arranca un servidor Openfy aislado (directorio de datos temporal, puerto libre, sin `.env` ni `OPENFY_ORIGIN`) y usa su propia API: búsqueda y detalle de álbum, `POST /api/motion/resolve` y `POST /api/lyrics/resolve`. Las portadas se guardan en WebP de 512 y 160 px. Las portadas animadas se recodifican a 480 px y H.264 sin audio, como mucho 12 s. La letra se reduce a 7 líneas consecutivas de una sola canción, con los tiempos rebasados a 0. Solo acepta álbumes con portada animada y escribe el manifiesto si reúne al menos cuatro. `--candidates <archivo.json>` sustituye las listas de candidatos.

Los archivos se nombran por su hash y Vite los vuelve a firmar al construir, de modo que el navegador los guarda en caché y la página no hace ninguna petición a terceros. `src/lib/media.ts` resuelve el manifiesto. `src/lib/motion-video.ts` carga y reproduce cada portada animada solo mientras está visible, y nunca con movimiento reducido. `src/lib/ambient-pool.ts` monta el fondo ambiental de la app dentro de los dispositivos visibles, con un máximo de dos contextos WebGL a la vez además del inicio. El pie de página da el crédito de portadas y letra.

## Movimiento y accesibilidad

- Con `prefers-reduced-motion: reduce` no hay desplazamiento suave, secciones fijadas ni animaciones ligadas al scroll; todo el contenido se muestra completo.
- En pantallas de menos de 768 px no se fija ninguna sección: cada paso de la secuencia muestra su propia pantalla debajo del texto.
- En tablets en vertical (768–1023 px), la secuencia fijada coloca el dispositivo encima del texto. Por debajo de 900 px, los enlaces de la barra se abren desde un botón de menú.
- Solo se animan `transform` y `opacity`. El fondo WebGL se detiene cuando el inicio sale de pantalla o la pestaña se oculta.
- Openfy es oscuro por identidad; las secciones de contenido usan una paleta clara si el sistema la prefiere. Inicio, la secuencia, letras y Big Picture permanecen oscuros.

## Agentes que participaron

La planificación, el esqueleto, el inicio, la secuencia fijada, Novedades, la integración y la verificación son de Claude. Gemini (Antigravity CLI, `agy`) redactó los textos ES/EN —revisados contra el README— y la investigación de movimiento (`site/notes/motion-research.md`), y construyó las secciones de biblioteca, letras, descargas sin conexión, Big Picture, privacidad, arquitectura y descargas. Codex hizo la revisión visual y la revisión final de código. `gemini` (Gemini CLI) ya no autentica con la cuenta personal: Google exige migrar a Antigravity.

En la segunda iteración (18 de noviembre de 2026), Gemini corrigió la superposición del aviso de desplazamiento en el inicio y llevó las portadas reales a Biblioteca. Codex escribió el script de medios y rehízo los mockups (Inicio y reproductor de Android con portada animada, Big Picture real y fondo ambiental en los dispositivos). Claude planificó, ejecutó el script, integró y verificó.
