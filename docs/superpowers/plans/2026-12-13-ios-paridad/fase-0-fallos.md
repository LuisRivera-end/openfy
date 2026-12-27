# Fase 0 · Fallos del vídeo de iOS

> **Agente:** GPT gpt-6.3-astra medium | **Worktree:** `C:/Users/lelie/.codex/worktrees/openfy-ios-0/openfy` | **Rama:** `codex/ios-paridad-f0` | **Respaldo:** Gemini Neon medium

Antes de empezar, aplica las reglas comunes de [README.md](README.md).

## Dependencias
Ninguna: esta fase se desarrolla en la ola 1 en paralelo e independiente de las fases 1, 2 y 3a, sin esperar a ninguna de ellas. El orden 0 → 1 → 3a → 2 → 4 → 5 → 3b → 6 → 7 → 8 → 9 es solo de integración al combinar las ramas al cerrar la ola.

## Alcance de escritura
`ios/Openfy/UI/DetailView.swift`, `ios/Openfy/UI/SearchView.swift`, `ios/Openfy/Search/SearchModel.swift`, `ios/Openfy/Home/HomeCards.swift`, `ios/OpenfyTests/SearchAndDetailTests.swift` (las pruebas de `SearchModel` que ya existen ahí y las nuevas de este fallo). Nada más. En concreto, **no** toques `App/ScreenshotFixtures.swift` ni `OpenfyUITests/ScreenshotTests.swift`: de las capturas es propietaria la fase 2.

Fuera de esta fase: el solapamiento del mini reproductor y la barra con el contenido lo resuelve la fase 2 en la cáscara, con un único margen inferior para todas las pantallas. Los artistas duplicados por mayúsculas los corrige la fase 1, que es dueña de `LibraryView.swift`.

## Fallos (evidencia: `output/ios-parity/inventory/video-ios.md` §3 y fotogramas `video/f_017.png`…`f_025.png`)
1. **Desbordamiento horizontal de la página de artista** al cargar la foto de cabecera (también en álbum con varios artistas). Sospechosos (ver `inventory/ios.md` §9): `ArtistHeroImage` (`DetailView.swift` ~:867-914) con `scaledToFill()` sin frame/recorte propio; el frame de 310 pt y `clipped()` del llamante (~:253-283); el `VStack` del `ScrollView` sin `frame(maxWidth: .infinity)` (~:79-100); carruseles `ScrollView(.horizontal)` (~:664-695, :742-782); `albumArtistsLinks` `HStack` sin truncar (~:379-411); nombre `largeTitle` sin `lineLimit`/`minimumScaleFactor`. Arréglalo de raíz: la imagen debe medirse al ancho del contenedor (p. ej. `Color.clear.frame(height:).overlay { image.scaledToFill() }.clipped()`), el contenido con `frame(maxWidth: .infinity)`, los artistas del álbum con `ViewThatFits`/truncado, nombres largos con `lineLimit(2)` + `minimumScaleFactor`.
2. **«Resultado más relevante» salta** varias veces al teclear y aparecen cuatro «Buscando…» a la vez (`SearchView.swift` + `SearchModel.swift`): reutiliza el debounce que ya existe en el modelo (`SearchModel.debounceNanoseconds`, 300 ms, con su `debounceTask`); no añadas un segundo debounce en la vista. Mantén el resultado anterior visible mientras llega el nuevo (no vaciar las listas al empezar la búsqueda) y muestra un solo esqueleto de carga en «Todo», no cuatro.
3. **Acceso rápido de Inicio con alturas desiguales** (`HomeCards.swift` `HomeQuickAccessTile`): altura fija igual para todas, título `lineLimit(2)` y subtítulo `lineLimit(1)`.
4. **Esqueleto del artista:** los botones Reproducir/Aleatorio del esqueleto usan ya el estilo final deshabilitado (sin cambio brusco de color).
5. **«Reproducir» partido en dos líneas** («Repro- / ducir») en la fila de artista cuando hay botón `i` (Fuerza Regida, Minimal oscuro; `video2/v3-21-34/`): la fila no debe partir etiquetas (`lineLimit(1)` + `ViewThatFits` que pase a solo icono si no cabe).
6. **Nombre único «Más reproducidas»**: Biblioteca dice «Más reproducidas» y la pantalla se titula «Más escuchadas»; el título de `MostPlayedView` lo cambia la fase 1; aquí solo iguala la tarjeta de Inicio (`HomeCards.swift`) si abre ese mismo destino.

## Verificación
- Pruebas en `ios/OpenfyTests/SearchAndDetailTests.swift` sobre el `SearchModel` real: teclear rápido cancela la tarea pendiente y solo se ejecuta la última búsqueda tras el debounce existente; el resultado anterior sigue visible mientras llega el nuevo; en «Todo» hay un único estado de carga, no uno por sección.
- La captura del artista con foto ancha y nombre largo la añade la fase 2, propietaria de capturas, al conectar las capturas tras combinar la ola 1 (ver su encargo); esta fase no edita el arnés de capturas. Describe en el mensaje final cómo comprobar en el iPhone el recorrido del vídeo (Buscar «junior h» → Junior H → Oscar Maydon).

## Hecho cuando
- Los seis fallos corregidos, con las pruebas de `SearchModel` en verde en la CI de iOS que lanza el orquestador.
- La rama está entregada al terminar la fase (commit del orquestador); se combina con su ola en el orden de integración.
- El dueño repite en el iPhone el recorrido del vídeo: Buscar «junior h» → Junior H → Oscar Maydon, sin cortes laterales.
