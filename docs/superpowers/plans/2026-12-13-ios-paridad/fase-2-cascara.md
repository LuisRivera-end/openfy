# Fase 2 · Cáscara de Openfy: barra, mini reproductor y cabeceras

> **Agente:** Gemini 4 Neon medium | **Worktree:** `C:/Users/lelie/.codex/worktrees/openfy-ios-2/openfy` | **Rama:** `codex/ios-paridad-f2` | **QA visual:** GPT `gpt-6.1-terra` | **Respaldo:** GPT Astra medium

Antes de empezar, aplica las reglas comunes de [README.md](README.md).

## Dependencias
Ninguna dentro de la ola: esta fase se desarrolla en la ola 1 en paralelo e independiente de las fases 0, 1 y 3a, sin esperar a ninguna de ellas. La galería de componentes de la 3a y el selector «Más reproducidas» de la fase 1 se conectan a las capturas tras combinar la ola 1; ese momento es también el de la **Puerta 1**, que condiciona el arranque de la ola 2 (4, 5 y 3b), no de ninguna fase de la ola 1. «Cruce» ya está en `dev` (PR #13) y no es una dependencia pendiente. `OpenfyPageHeader` es de esta fase (`UI/Shell/OpenfyPageHeader.swift`); la 3a no lo crea.

## Decisión del dueño (13/12/2026, literal)
«Igual que Android»: barra propia de Openfy en los cuatro temas con los destinos Inicio, Buscar, Biblioteca y Descargas; mini reproductor acoplado encima; Ajustes con el engranaje de la cabecera. Liquid Glass solo como material de esa barra en Clásico y Glass. Se retira el `TabView` del sistema.

## Alcance de escritura
`ios/Openfy/UI/RootView.swift`, `ios/Openfy/UI/MiniPlayerView.swift`, `ios/Openfy/UI/Glass.swift`, `ios/Openfy/Home/HomeView.swift` (solo cambiar el avatar por el engranaje), archivos nuevos en `ios/Openfy/UI/Shell/`, `ios/Openfy/App/ScreenshotFixtures.swift` y `ios/OpenfyUITests/ScreenshotTests.swift` (añadir capturas, sin quitar las de «Cruce»), `ios/OpenfyTests/`. Esta fase es la **propietaria del arnés de capturas** en la ola 1: ningún otro encargo de la ola edita esos dos archivos en paralelo; la galería de la 3a se conecta al arnés al integrar la ola 1.

## Estado actual (de `output/ios-parity/inventory/ios.md` §1 y los vídeos)
- `RootView.swift`: cinco destinos (`:5-11`). iOS 26 con Clásico/Glass usa el `TabView` del sistema con Buscar como pestaña de rol `.search` (`:90-156`) y mini reproductor como `tabViewBottomAccessory` (`:133-142`); Clay/Minimal dibujan `SolidTabBar` propia con cinco pestañas (`:313-433`); iOS 17-25 usa `legacyTabView` con otro orden (`:160-205`).
- Fallos que esta fase debe eliminar: la navegación cambia de forma al cambiar de tema; al desplazar queda `engranaje · mini · lupa`, que parece un botón de Ajustes (`video2/capturas/01, 02, 15, 16`); la barra y el mini tapan contenido en Inicio, Ajustes, Biblioteca, Buscar y Personalización (`video2/capturas/03, 04, 06`); el botón `<` se monta sobre el título en Personalización; la línea de progreso del mini es casi invisible en Clásico/Glass.

## Referencia Android
`android-shots/01-inicio.png`, `02-inicio-final.png`, `14-biblioteca.png`, `52`-`71` (los cinco temas en claro y oscuro). Código: `android/app/src/main/java/app/openfy/android/ui/OpenfyApp.kt` (destinos `:182-188`, etiquetas `:1427-1431`, engranaje `:645` y `:1357-1373`, compactación al desplazar `:701-790`) y `MiniPlayer.kt` (`:107-126`).

## Requisitos
1. **`OpenfyTabBar`** (`UI/Shell/OpenfyTabBar.swift`): cápsula flotante con Inicio, Buscar, Biblioteca y Descargas, idéntica en iOS 17-26. Material: cristal (`glassEffect` en iOS 26, `.ultraThinMaterial` antes) en Clásico y Glass; superficie sólida en Clay (con su pastilla de selección y sombra) y Minimal (plana con hairline). Se compacta al desplazar hacia abajo como Android (iconos sin etiquetas y menos alto) y vuelve al subir; nunca se convierte en `engranaje · mini · lupa`.
2. **Mini reproductor acoplado** encima de la barra en todos los temas: portada, título y artista, corazón, play/pausa y siguiente; línea de progreso de al menos 2 pt con el acento y contraste suficiente en los cuatro temas. Tocarlo abre el reproductor (se conserva la transición de zoom de iOS 18+ si no hay movimiento reducido). Se oculta con el teclado.
3. **Ajustes deja de ser pestaña:** se abre desde el engranaje de `OpenfyPageHeader` en Inicio, Biblioteca, Descargas y Buscar (como Android), dentro de la pila de navegación actual. Retira el avatar de `HomeView` (`:102-109`). El engranaje lleva etiqueta de accesibilidad «Ajustes» y un identificador estable para las capturas (p. ej. `openfy.shell.settings`): el recorrido lo busca por ahí.
4. **`OpenfyPageHeader`**: título grande a la izquierda, fijo, con el engranaje a la derecha; al desplazar se reduce a título compacto sin centrarse. Las subpáginas usan un botón atrás que nunca se monta sobre el título.
5. **Un único margen inferior:** la cáscara reserva el alto de barra + mini con `safeAreaInset(edge: .bottom)` en la raíz, de modo que todos los `ScrollView`/`List` terminan por encima sin tocar cada pantalla. Constante en un solo lugar.
6. **Buscar** es un destino normal: el campo de búsqueda va arriba en la pantalla de Buscar (no en la barra), como Android `03-buscar-vacio.png`. El contenido de `SearchView` lo ajusta la fase 3b; aquí solo cambia cómo se llega.
7. Accesibilidad: cada destino con etiqueta y rasgo de seleccionado, objetivos de 44 pt, foco de VoiceOver correcto al cambiar de pestaña, Dynamic Type sin recortar etiquetas (pasan a solo icono con texto en el lector).
8. Capturas nuevas en `ScreenshotTests`: Inicio, Biblioteca y Personalización con el mini visible, en los cuatro temas, claro y oscuro.
9. **Arnés de capturas obligatorio (propietaria: esta fase).** Hoy el recorrido tiene cinco combinaciones (`glass` claro, `classic` claro, `glass` oscuro, `clay` claro, `minimal` claro) y, si un elemento no aparece, solo deja una nota («Captura omitida») y sigue. Cambia eso:
   - **8 combinaciones:** una prueba `captureAll` por tema × modo — Clásico, Glass, Clay y Minimal, claro y oscuro (8), sin omitir ninguna.
   - **Fallo obligatorio:** si falta o no es pulsable un ancla requerida, la prueba **falla** (`XCTFail` y fin de esa combinación), no la omite en silencio. Anclas requeridas: los cuatro destinos de la barra, el **selector «Más reproducidas»** de Biblioteca, el **engranaje de Ajustes**, el mini reproductor, la ruta del artista ancho y la galería.
   - **Artista ancho:** añade el fixture/ruta de un artista con foto ancha y nombre largo (la regresión de la fase 0) y captura su página; el contenido no puede exceder el ancho de la pantalla.
   - **Galería:** la ruta de captura de `ComponentsGallery` (de la fase 3a) se conecta al recorrido, dentro de `captureAll`, al integrar la ola 1, para verla en las 8 combinaciones; en la rama propia de esta fase esa conexión queda preparada sin esperar a la 3a. La galería no está enlazada desde la app: muéstrala con una ruta solo para capturas (argumento de lanzamiento, inactiva fuera del arnés) en la raíz, sin añadir ningún acceso en la interfaz normal.
   - El selector se busca por el texto exacto «Más reproducidas» (el título único que dejó la fase 1); el engranaje, por su identificador estable del punto 3.

## Verificación
CI de iOS que lanza el orquestador en la rama de la fase y, tras combinar la ola 1, capturas frente a las de Android. **Puerta 1 del dueño:** el orquestador le enseña las capturas de Inicio, Biblioteca y mini reproductor en los cuatro temas, claro y oscuro (las 8 combinaciones), junto a las de Android. La Puerta 1 condiciona el arranque de la ola 2 (4, 5 y 3b): ninguna de las tres empieza sin su aprobación.

## Hecho cuando
- La barra y el mini son iguales en los cuatro temas e iOS 17-26, sin `TabView` del sistema.
- Ninguna pantalla queda tapada por la barra o el mini, incluida Personalización en Glass.
- Las 8 combinaciones corren en la CI y la prueba falla si faltan el selector «Más reproducidas», el engranaje, el artista ancho o la galería.
- La rama está entregada al terminar la fase (commit del orquestador); tras combinar la ola 1, las 8 combinaciones incluyen la galería de la 3a y el dueño aprueba la Puerta 1 que abre la ola 2.
