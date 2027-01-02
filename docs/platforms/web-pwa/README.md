# Plataforma · Web y PWA (iPhone / Navegador)

> **Categoría:** Índice de plataforma · Web/PWA | **Plataformas:** Web/PWA | **Estado:** Panel lateral de Amigos · Vigente para 1.0.0 pre-release (servidor de eventos activo en el piloto). Estudio de Escenas, fragmentos de perfil y caché de playlists compartidos con Windows, iOS y Android | **Código:** `app/`, `app/service-worker/`, `tests/e2e/`

Nuxt expone `runtimeConfig.public.release.channel` y la etapa visual `runtimeConfig.public.release.stage` junto a la versión y compilación del servidor. La PWA sigue ese canal al actualizar su service worker. Consulta los [canales de actualización](../../system/release-channels.md).

Aplicación web SPA (`ssr: false` en Nuxt 4) e instalable como PWA en iPhone (vía Tailscale Serve) y navegadores de escritorio. Consume la API HTTP del servidor Node/Nitro, almacena estado por dispositivo en `localStorage` e IndexedDB (Dexie v4 en `app/lib/local.ts`) y gestiona descargas offline verificadas mediante su Service Worker (`app/service-worker/sw.ts`).

> **Nota sobre alcance:** la mayor parte de la interfaz web de escritorio y las reglas compartidas se documentan en `docs/general/` y `docs/system/` (porque Web CSS es la referencia visual de todo Openfy). Esta carpeta agrupa la documentación específica de la **experiencia móvil/iPhone** y su **validación física en iOS**. Para el sitio público informativo (`site/`), consulta [platforms/site/README.md](../site/README.md).

## Amigos

En `FriendsSurface.vue` la vista de perfil reutiliza `useArtistShellTheme`, `useArtistHeaderState` y `useProvidePageChrome` para teñir el marco, la navegación y el reproductor con los colores del banner. La barra se superpone al banner. Cuando el nombre deja de verse, la barra muestra el nombre y la opción de reproducir la canción, si existe. Al cambiar de vista se retira la paleta. El selector mantiene los controles visibles y combina la biblioteca con la búsqueda de catálogo. Solo al pulsar reproducir, `playProfileClip` pausa la píldora y usa otro elemento de audio durante un máximo de 30 s desde el punto elegido. El indicador usa `currentTime`. Arrastrar suspende el audio hasta soltar el bloque y conserva el estado detenido si ya lo estaba. Una intervención manual en la píldora cancela la reanudación automática. Las playlists muestran carátulas, duración y búsqueda local.

La PWA utiliza Web Locks y BroadcastChannel para compartir el canal por dispositivo sin incluir la sesión en la URL. Al ocultar todas las pestañas sin reproducción remota se cierra el canal. Sin soporte de ambas API cada contexto gestiona su conexión. Consulta [Eventos y presencia](../../system/social.md#eventos-y-presencia).

El botón de la barra y el resumen de Inicio muestran el panel derecho sobre la ruta actual. El perfil abre el diálogo de playlists sin navegar. La ruta `/friends` conserva los enlaces existentes. El componente `FriendsSurface.vue` monta [Openfy Social](../../system/social.md) mediante `app/composables/useSocial.ts`. La integración observa el estado del reproductor y las ediciones de biblioteca. El resumen de Inicio se activa en la cuenta. `NUXT_PUBLIC_SOCIAL_ORIGIN` establece la dirección del servicio social al iniciar Nitro. Si falta, se conserva la dirección instalada o se usa la oficial. No se solicita al visitante. El editor de foto y banner admite arrastre, rueda, teclado y gestos. Al volver a la pestaña se vuelven a comprobar los permisos antes de presentar una playlist compartida. El cliente usa una sesión independiente de la vinculación LAN y protege el almacén en un contexto seguro. El contrato se cubre en `tests/unit/social-*.test.ts` y el recorrido en `tests/e2e/social.spec.ts`.

## Elementos principales en el código

| Elemento | Ubicación | Qué contiene |
|---|---|---|
| **Páginas y componentes** | `app/pages/`, `app/components/`, `app/composables/` | Catch-all `[[...view]].vue`, `search.vue`, `most-played.vue`, `music/{artist,album}/[id]`, `ImmersivePlayer.vue`, `PlayerBar.vue`, `MobileTabBar.vue`, `ThemePicker.vue`, `useLiquidDroplet.ts`, `useMiniPlayerGesture.ts`, `useGestures.ts` |
| **Estado local y cachés** | `app/stores/`, `app/lib/local.ts` | Stores Pinia (`library`, `player`, `downloads`, `lyrics`, `telemetry`, `appearance`, `startup`, `updates`, `releaseNotes`, `home`, `search`, `locale`) y base Dexie `openfy` v4 |
| **Estilos y gráficos WebGL** | `app/assets/`, `app/lib/ambient-gl.ts`, `app/lib/audio-graph.ts` | `main.css` (incluye sección «Teléfono»), `motion-ui.css`, `motion-ui-mobile.css`, `page-chrome.css`, `artist-chrome.css`, `themes.css`, `themes/lilac-glass.css`, shader ambiental WebGL2 |
| **[Estudio de Escenas](../../general/big-picture.md#estilo-escenas)** | `app/components/ScenesStudio.vue`, `BigPictureScenes.vue`, `app/lib/scenes-gl.ts`, `app/lib/scenes-palette.ts` | Editor compartido entre Ajustes y el reproductor. Vista previa, fondos WebGL2 y respaldo en `public/scenes/` |
| **Service Worker y offline** | `app/service-worker/` | `sw.ts` (precaché y rangos sobre descargas verificadas), `update.ts` (actualización coordinada entre pestañas), `artwork.ts` |
| **Pruebas E2E** | `tests/e2e/` | Suite Playwright para proyectos `chromium` y `mobile-webkit` (`mobile.spec.ts`, `motion-ui.spec.ts`, etc.) contra servidor de prueba en `127.0.0.1:4175` |

## Documentos específicos de Web / PWA / iPhone

| Documento | Tipo | Alcance y contenido |
|---|---|---|
| [mobile-ux.md](mobile-ux.md) | Diseño UX y validación | Diseño móvil en `main.css` (`max-width: 760px` y táctil horizontal), Motion UI móvil y gota Liquid Glass (`MobileTabBar.vue`, `useLiquidDroplet.ts`, `useMiniPlayerGesture.ts`), barra de estado iOS 26/27, Safari 27, optimización térmica a 30 FPS y checklist físico |
| [iphone-validation.md](iphone-validation.md) | Protocolo y validación física | Confirmación inicial (descarga, bloqueo, modo avión) y protocolo pendiente de 45 min, YouTube Music, letras, UX móvil y Motion UI en iPhone real |

## Documentos generales y del sistema que gobiernan Web / PWA

- **Diseño, movimiento y temas web:** [design.md](../../general/design.md), [motion-ui.md](../../general/motion-ui.md), [themes.md](../../general/themes.md), [appearance.md](../../general/appearance.md), [home-design.md](../../general/home-design.md), [search-design.md](../../general/search-design.md), [collection-design.md](../../general/collection-design.md), [big-picture.md](../../general/big-picture.md), [icons.md](../../general/icons.md)
- **Funcionamiento de servidor y cliente web:** [startup.md](../../system/startup.md), [downloads.md](../../system/downloads.md), [youtube-validation.md](../../system/youtube-validation.md), [lyrics-validation.md](../../system/lyrics-validation.md), [motion-art.md](../../system/motion-art.md), [telemetry.md](../../system/telemetry.md), [release-notes.md](../../general/release-notes.md)

## Atajos de teclado en Mac

En un navegador de Mac, la web usa los mismos atajos que la app nativa: ⌘ en lugar de Ctrl y Alt (⌘← y ⌘→ cambian de canción, ⌘K busca, ⌘[ y ⌘] navegan). La guía de Ajustes muestra los que corresponden al equipo. El minirreproductor (⌥⌘M) y Ajustes (⌘,) solo existen en la app nativa, y el navegador puede reservarse combinaciones como ⌘N. En iPhone, iPad, Windows y Linux no cambia nada. Las dos tablas están fijadas en `tests/fixtures/shortcuts-contract.json`.
