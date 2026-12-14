# Fase 2 · Cáscara de Openfy: barra, mini reproductor y cabeceras

> **Agente:** Gemini 4 Neon medium | **Worktree:** `E:/openfy-ios-f2` | **Rama:** `feat/ios-paridad-f2` | **QA visual:** GPT `gpt-6.1-terra` | **Respaldo:** GPT Astra medium

Antes de empezar, aplica las reglas comunes de [README.md](README.md).

## Dependencias
Ninguna: «Cruce» ya está en `dev` (PR #13). Crea el worktree desde el `dev` actual. Arranca en paralelo con 0, 1 y 3a: sus archivos no se solapan. `OpenfyPageHeader` es de esta fase (`UI/Shell/OpenfyPageHeader.swift`); la 3a no lo crea.

## Decisión del dueño (13/12/2026, literal)
«Igual que Android»: barra propia de Openfy en los cuatro temas con los destinos Inicio, Buscar, Biblioteca y Descargas; mini reproductor acoplado encima; Ajustes con el engranaje de la cabecera. Liquid Glass solo como material de esa barra en Clásico y Glass. Se retira el `TabView` del sistema.

## Alcance de escritura
`ios/Openfy/UI/RootView.swift`, `ios/Openfy/UI/MiniPlayerView.swift`, `ios/Openfy/UI/Glass.swift`, `ios/Openfy/Home/HomeView.swift` (solo cambiar el avatar por el engranaje), archivos nuevos en `ios/Openfy/UI/Shell/`, `ios/Openfy/App/ScreenshotFixtures.swift` y `ios/OpenfyUITests/ScreenshotTests.swift` (añadir capturas, sin quitar las de «Cruce»), `ios/OpenfyTests/`.

## Estado actual (de `output/ios-parity/inventory/ios.md` §1 y los vídeos)
- `RootView.swift`: cinco destinos (`:5-11`). iOS 26 con Clásico/Glass usa el `TabView` del sistema con Buscar como pestaña de rol `.search` (`:90-156`) y mini reproductor como `tabViewBottomAccessory` (`:133-142`); Clay/Minimal dibujan `SolidTabBar` propia con cinco pestañas (`:313-433`); iOS 17-25 usa `legacyTabView` con otro orden (`:160-205`).
- Fallos que esta fase debe eliminar: la navegación cambia de forma al cambiar de tema; al desplazar queda `engranaje · mini · lupa`, que parece un botón de Ajustes (`video2/capturas/01, 02, 15, 16`); la barra y el mini tapan contenido en Inicio, Ajustes, Biblioteca, Buscar y Personalización (`video2/capturas/03, 04, 06`); el botón `<` se monta sobre el título en Personalización; la línea de progreso del mini es casi invisible en Clásico/Glass.

## Referencia Android
`android-shots/01-inicio.png`, `02-inicio-final.png`, `14-biblioteca.png`, `52`-`71` (los cinco temas en claro y oscuro). Código: `android/app/src/main/java/app/openfy/android/ui/OpenfyApp.kt` (destinos `:182-188`, etiquetas `:1427-1431`, engranaje `:645` y `:1357-1373`, compactación al desplazar `:701-790`) y `MiniPlayer.kt` (`:107-126`).

## Requisitos
1. **`OpenfyTabBar`** (`UI/Shell/OpenfyTabBar.swift`): cápsula flotante con Inicio, Buscar, Biblioteca y Descargas, idéntica en iOS 17-26. Material: cristal (`glassEffect` en iOS 26, `.ultraThinMaterial` antes) en Clásico y Glass; superficie sólida en Clay (con su pastilla de selección y sombra) y Minimal (plana con hairline). Se compacta al desplazar hacia abajo como Android (iconos sin etiquetas y menos alto) y vuelve al subir; nunca se convierte en `engranaje · mini · lupa`.
2. **Mini reproductor acoplado** encima de la barra en todos los temas: portada, título y artista, corazón, play/pausa y siguiente; línea de progreso de al menos 2 pt con el acento y contraste suficiente en los cuatro temas. Tocarlo abre el reproductor (se conserva la transición de zoom de iOS 18+ si no hay movimiento reducido). Se oculta con el teclado.
3. **Ajustes deja de ser pestaña:** se abre desde el engranaje de `OpenfyPageHeader` en Inicio, Biblioteca, Descargas y Buscar (como Android), dentro de la pila de navegación actual. Retira el avatar de `HomeView` (`:102-109`).
4. **`OpenfyPageHeader`**: título grande a la izquierda, fijo, con el engranaje a la derecha; al desplazar se reduce a título compacto sin centrarse. Las subpáginas usan un botón atrás que nunca se monta sobre el título.
5. **Un único margen inferior:** la cáscara reserva el alto de barra + mini con `safeAreaInset(edge: .bottom)` en la raíz, de modo que todos los `ScrollView`/`List` terminan por encima sin tocar cada pantalla. Constante en un solo lugar.
6. **Buscar** es un destino normal: el campo de búsqueda va arriba en la pantalla de Buscar (no en la barra), como Android `03-buscar-vacio.png`. El contenido de `SearchView` lo ajusta la fase 3b; aquí solo cambia cómo se llega.
7. Accesibilidad: cada destino con etiqueta y rasgo de seleccionado, objetivos de 44 pt, foco de VoiceOver correcto al cambiar de pestaña, Dynamic Type sin recortar etiquetas (pasan a solo icono con texto en el lector).
8. Capturas nuevas en `ScreenshotTests`: Inicio, Biblioteca y Personalización con el mini visible, en los cuatro temas, claro y oscuro.

## Verificación
CI de iOS y capturas frente a las de Android. **Puerta 1 del dueño:** el orquestador le enseña las capturas de Inicio, Biblioteca y mini reproductor en los cuatro temas, claro y oscuro, junto a las de Android, antes de seguir con 3b y 4.

## Hecho cuando
- La barra y el mini son iguales en los cuatro temas e iOS 17-26, sin `TabView` del sistema.
- Ninguna pantalla queda tapada por la barra o el mini, incluida Personalización en Glass.
- El dueño aprueba la Puerta 1.
