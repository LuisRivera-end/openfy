# Lila Clay · Iteración 2 «Arcilla modelada» · Plan de implementación

> **Categoría:** Plan de implementación · General (Temas 0.7.3) | **Plataformas:** Web/PWA, Windows, Android | **Tipo:** Plan de ejecución por fases | **Estado:** Aprobado (I0 en curso) | **Spec relacionada:** [2026-11-25-lila-clay-design.md](../specs/2026-11-25-lila-clay-design.md#iteración-2-arcilla-modelada) | **Plan previo:** [2026-11-25-colorful-openfy-lote2-lila-clay.md](2026-11-25-colorful-openfy-lote2-lila-clay.md)

**Objetivo:** rediseñar la capa visual de **Lila Clay** para que el claymorfismo se lea de verdad (volumen, jerarquía y relieve) en Web/PWA, Windows y Android, dentro de la versión **0.7.3** (sin subir versión ni añadir entrada nueva de Novedades), sin tocar **Clásico**, **Lila Glass** ni **Lila Material 3**.

## Diagnóstico (auditorías Haiku de las capturas F4)

Fuentes: `output/colorful-qa/batch2/f4/{web,android,windows}/lilac-clay-*` y `qa-*.md`. Hoy el «clay» se reduce a **contornos finos sobre un lavado lila**:

- **No se lee como arcilla.** No hay sombra interior, ni estado hundido, ni volumen. En oscuro, el drop negro sobre `#1A1526` desaparece, y Clay no se distingue de Glass (`windows/lilac-clay-dark/02-home.png` frente a `lilac-glass-dark/02-home.png`; `android/lilac-clay-dark/01-home.png`). En claro, fondo y superficie casi coinciden (`web/lilac-clay-light/01-inicio-desktop.png`).
- **Sin jerarquía.** Reproducir, Aleatorio, Importar, Crear playlist y los chips pesan lo mismo (`web/.../02-biblioteca-canciones-desktop.png`). En Android claro, los secundarios y los chips no seleccionados van rellenos de acento y parecen primarios (`android/lilac-clay-light/05-library.png`, `16-settings-themes.png`).
- **Selección invertida.** El seleccionado es una pastilla casi negra en claro y casi blanca en oscuro.
- **Aspecto de wireframe.** Los bordes 3:1 son contornos grises en inputs y búsqueda.
- **Windows:**
  - el sidebar es una columna pegada (sombra con radio 0);
  - `Appearance.cs:53-58` fuerza `P.Surface` y radio 22/24 en todo borde con radio ≥ 10, lo que borra el nivel `raised` y la escala de radios;
  - `ClayVisuals.cs` ignora `ClayTokens.Radius`;
  - las sombras se pierden en silencio pasadas unas 52 tarjetas;
  - la cápsula del reproductor tapa filas y etiquetas de Ajustes.
- **Android:**
  - chips de Biblioteca recortados;
  - elipsis inicial en la fila activa («… Horizonte»);
  - el botón aleatorio del artista apenas se ve en oscuro;
  - corte duro al final del scroll de Ajustes;
  - código clay duplicado en `BrandingPicker.kt`.
- **Sin identidad tipográfica** y **capturas sin contenido real**: Inicio vacío en web y Windows.

**Decisiones del dueño (2026-11-26):**
- dirección **«arcilla modelada»**;
- **tipografía redondeada solo en títulos** (fuente OFL empaquetada);
- **sin subir versión**: todo entra en 0.7.3, y como mucho se pule el texto de la entrada 0.7.3 de Novedades.

## Diseño

**Idea:** la interfaz es una sola plancha de arcilla lila.
- Lo que se **acciona** está modelado hacia arriba (relieve).
- Lo que **recibe** entrada o marca la **elección actual** está hundido en la plancha (bajorrelieve).
- La página es plana.

El relieve carga la jerarquía, y el color y los contornos dejan de hacerlo.

**El elemento memorable:** el botón reproducir/pausar es un **guijarro de arcilla** saturado y brillante. Tiene el mayor radio, el relieve más profundo y es lo único con luz rebotada de color. Es el único elemento relleno saturado de cada pantalla.

### Niveles de volumen

| Nivel | Dónde | Receta |
|---|---|---|
| **Plancha** (plano) | fondo, filas de canciones, cabeceras de sección | sin sombra ni borde |
| **Modelado** | sidebar, barra superior, tarjetas, paneles, hojas, diálogos, dock, mini reproductor, botones secundarios | drop teñido en dos capas (contacto + ambiente), luz interior arriba-izquierda, **sombra interior abajo-derecha** |
| **Guijarro** | acción principal de cada vista (Reproducir) y play del reproductor | modelado ×1,6, relleno de acento con brillo superior y rebote teñido de acento |
| **Hueco** (bajorrelieve) | búsqueda, inputs, pistas de sliders/timeline/switches, selector de modo, **elemento seleccionado** de nav/chip/pestaña | sombra interior arriba-izquierda, luz interior abajo-derecha, relleno un paso más oscuro; el límite 3:1 es un **canto interior de 1,5 px** en `boundary`, no un contorno plano |

- **Pulsado:** hundimiento transitorio más profundo con compresión 0,97, que se desactiva con movimiento reducido.
- **Seleccionado:** hueco persistente, icono y texto en acento, peso 600.
- **Foco:** anillo `focus` de 2 px separado 3 px por fuera; nunca es un cambio de sombra.
- **Botones:** secundario es modelado neutro; terciario es solo texto en acento.
- **Listas:** las filas quedan en la plancha con la barra activa de 3 px. Se elimina la tarjeta que envuelve listas.

### Color (borrador; Haiku valida AA en I1)

| Token | Claro | Oscuro («arcilla al atardecer») |
|---|---|---|
| bg (plancha) | `#E9E2F5` | `#211A30` |
| surface (modelado) | `#F4EFFB` | `#2D2442` |
| raised (cabeceras / anfitrión del guijarro) | `#FBF8FE` | `#3A2F55` |
| well (hueco) | `#DDD3EE` | `#1A1427` |
| text / textMuted | `#271E3D` / `#574C6E` | `#F3EEFB` / `#BDB2D2` |
| accent / onAccent | `#6A4FC0` / `#FFFFFF` | `#B9A6F0` / `#1C1530` |
| boundary (cantos 3:1) | `#8A7DA8` | `#7A6C99` |
| drop contacto / ambiente | `#4B3A7A` 28 % / `#6A4FC0` 16 % | `#0B0714` 70 % / `#0B0714` 45 % |
| luz / sombra interior | `#FFFFFF` 85 % / `#6A4FC0` 14 % | `#FFFFFF` 10 % / `#000000` 35 % |

En oscuro las superficies se separan sobre todo por la **escalera tonal** (`#211A30 → #2D2442 → #3A2F55`), el canto superior iluminado y una sombra de contacto profunda. No se confía en un desenfoque negro sobre fondo negro.

### Escala de radios

| Elemento | Radio |
|---|---|
| Marco y sidebar | 28 |
| Tarjetas, paneles y hojas | 22 |
| Arte anidado | 14 |
| Huecos | 14 (inputs) o pastilla (pistas y chips) |
| Botones | pastilla |
| Guijarro | círculo |

Va en el bloque `clay` del JSON como `radius.{shell,card,art,control}`, para que Windows y Android dejen de usar constantes fijas.

### Tipografía

- **Rubik Variable** (OFL, latín extendido, pesos 500–700), solo en los estilos de display, título y saludo bajo Lila Clay. **Fredoka** queda como alternativa en I1.
- Cuerpo, filas y controles siguen con la fuente de la app.
- **Respeta la preferencia de fuente del usuario** (`shared/fonts/catalog.json`): Rubik solo se aplica cuando el preset es el predeterminado `openfy`. Con cualquier otro preset, los títulos siguen la elección del usuario.
- Se registra en el catálogo de fuentes y se empaqueta por plataforma, con su `LICENSE` OFL:
  - **web:** autohospedada, con `@font-face` referenciado solo bajo `[data-theme="lilac-clay"]` y precacheada por el service worker;
  - **Windows:** `Assets/Fonts`;
  - **Android:** `res/font/`.

### Revisión contra lo genérico

El primer borrador volvía al kit de tarjetas SaaS gris-lila: un radio único y sombras suaves uniformes. Se sustituyó por los niveles de volumen, la escala de radios y un único guijarro. También se descartan:
- los lavados degradados decorativos (la atmósfera queda apagada);
- las etiquetas en mayúsculas;
- el acento en todo.

### Zonas de color fijo (regla sin cambios)

Las páginas de álbum y artista teñidas, el reproductor ampliado, Big Picture, las ventanas del reproductor en Windows y los fondos ambientales conservan sus colores. Sobre una página teñida, el cromo (dock, mini reproductor, volver) usa la **familia clay oscura** con drops basados en `scrim`. Esto corrige la mezcla de «dos temas en una pantalla» de Android en modo claro.

## Agentes y modelos

| Rol | Modelo | Tareas |
|---|---|---|
| Orquestador | Claude Opus 5.5 | Decide, redacta briefs, revisa diffs e informes, escribe la documentación en prosa y hace **todos los commits** en `dev`. **No edita código.** |
| Contrato, verificación y capturas | Claude Haiku | Tokens JSON, generador, informes de contraste, tests TS/C#/Kotlin; ejecuta la verificación; captura (`capture-web-theme.ps1`, `visual-windows.ps1`, `android-round.ps1`) con la biblioteca sintética poblada |
| Diseño y Android | Gemini 4 Neon xhigh | Mockups v2, reescritura de `lilac-clay.css`, `LilacClay.kt` |
| Integración web | Gemini 4 Hydrogen xhigh | Fuente, precache del service worker, e2e, correcciones web |
| Windows | GPT `gpt-6.1-terra` high | Port Windows (1–2 llamadas grandes), imágenes de concepto, crítica |
| Correcciones | Luna / Haiku / Hydrogen | Listas exactas de correcciones |
| Revisión | Opus en frío | Una revisión por fase con `code-review` y `design:accessibility-review` |

Reglas:
- leer el skills-pack y citar dos reglas de cada skill;
- un solo escritor por archivo;
- los agentes no hacen commit;
- buscar mojibake (`Ã`, `Â`, `â€`) después de cada entrega de Gemini;
- usar siempre datos y estado aislados (`--data-dir`, `--state-dir`, `OPENFY_DATA_DIR`);
- usar el Node privado de `.openfy-runtime.json`;
- dejar el emulador Android en Clásico al terminar.

Los prompts van en `output/colorful-qa/batch2-iter2/prompts/`.

**Respaldo por cuota de Gemini (2026-11-27):** si `agy` agota la cuota, no se espera ni se reintenta. La tarea pasa a GPT `gpt-6.2-sol` con razonamiento alto (`codex exec -m gpt-6.2-sol -c model_reasoning_effort="high"`), con el mismo prompt, y el trabajo continúa.

## Fases

### I0 · Línea base con contenido real
1. Este plan y la sección «Iteración 2» de la spec (escritos por el Orquestador).
2. Haiku captura en `output/colorful-qa/batch2-iter2/baseline/` todos los temas y modos en las tres plataformas, **con biblioteca poblada** (favoritas, una playlist, recientes): fixtures de `toolkit/baseline/tmp` más `npm run test:audio` contra el directorio aislado.
   - Clásico, Glass y M3 son la referencia «debe quedar idéntico».
   - Clay actual es el «antes».

### I1 · Mockups v2 → **Aprobación 1**
1. Haiku vuelca la tabla de color a `lilac-clay.v2.draft.json` y mide los pares: texto y acento sobre plancha, superficie, raised y hueco; boundary ≥ 3:1 sobre su anfitrión; foco. El Orquestador ajusta hasta pasar AA.
2. Neon prepara mockups HTML v2 (claro/oscuro × escritorio/teléfono):
   - pantallas: Inicio con tarjetas, Biblioteca, álbum teñido, artista, cápsula y mini reproductor, cola, Ajustes → Personalización;
   - todos los niveles y estados;
   - la variante de 360 px con fuente grande;
   - una hoja que compara Rubik y Fredoka;
   - render con `batch2/mockups/render-all.mjs`.
3. Terra entrega dos imágenes de concepto (escritorio oscuro, Android claro) y una crítica de v2 frente al «antes».
4. El Orquestador publica un artefacto (antes, v2, conceptos, crítica, Glass de referencia). **Puerta:** nada de código sin la aprobación del dueño.

### I2 · Tokens y contrato
- **Haiku:**
  - `shared/themes/lilac-clay.json` con la paleta v2 y el bloque `clay` ampliado: `radius{shell,card,art,control}`, `well`, `shade`, `boundary`, `dropContact`/`dropAmbient`, `pebble`;
  - `scripts/generate-themes.mjs` (variables `--clay-*` acotadas y constantes Kotlin) y `Openfy.Core/Themes.cs`;
  - tests en `tests/unit/themes.test.ts`, `ThemesTests.cs` y `ThemesTest.kt`;
  - Rubik en `shared/fonts/catalog.json`.
- **Hydrogen:**
  - `@font-face` y `--clay-font-display`;
  - precache en el service worker;
  - e2e que comprueba que la fuente solo se pide bajo Clay y con el preset `openfy`.
- **Cierre:**
  1. revisión en frío;
  2. correcciones por subagentes;
  3. verificación por Haiku;
  4. commit.

### I3 · Capa clay v2 (tres plataformas en paralelo)

**Web (Neon), `app/assets/themes/lilac-clay.css`:**
- las recetas `--lc-*` (`:8-125`) pasan a cuatro niveles (plancha, modelado, guijarro, hueco);
- se aplican por componente:
  - sidebar y barra superior;
  - cápsula, dock y mini reproductor, con el play como guijarro;
  - paneles y diálogos;
  - tarjetas y estanterías, sin tarjeta envolvente en listas;
  - Ajustes;
  - controles: inputs y chips son huecos, el seleccionado es un hueco y los contornos pasan a cantos interiores;
  - Personalización;
- títulos con `--clay-font-display`;
- escala de radios coherente;
- sin `filter` ni `backdrop-filter`.

**Windows (Terra):**
- `ClayVisuals.cs`:
  - radios desde `ClayTokens`;
  - drop en dos capas, o drop más gradiente de contacto;
  - sombra interior abajo-derecha;
  - estilo hueco con canto de 1,5 px;
  - estilo guijarro para el play;
  - el tope de sombras degrada a un gradiente de contacto, nunca a nada.
- `Appearance.cs:44-61`: bajo `Ui.IsClay` deja de aplanar radios y rellenos (Clásico y Glass siguen igual).
- `MainWindow.Shell.cs`: sidebar flotante con margen 12 y radio 28, y margen inferior reservado para la cápsula.
- Rubik en los estilos de display y título (`Ui.cs:48-53`).

**Android (Neon):**
- `LilacClay.kt`:
  - `Modifier.clay(tier)`;
  - sombra en dos capas con `spotColor`/`ambientColor` de tokens;
  - luz y sombra interior en `drawWithCache`;
  - el hueco con canto;
  - el guijarro en el play del mini reproductor y del reproductor completo.
- Correcciones:
  - chips y nav seleccionados como huecos;
  - secundarios en neutro y no en acento (`LibraryScreen.kt`, `SettingsScreen.kt`, mapeo de `LilacMaterial.kt:127` revisado);
  - recorte de chips y elipsis inicial;
  - contraste del aleatorio del artista;
  - desvanecido del scroll en Ajustes;
  - cromo clay oscuro sobre páginas teñidas.
- Deduplicar `BrandingPicker.kt`.
- Rubik en `res/font` para la tipografía de display y título bajo Clay.

**Cierre por plataforma:**
1. revisión en frío;
2. correcciones;
3. tests y builds por Haiku, más diffs de Clásico, Glass y M3 contra I0;
4. commit por plataforma.

### I4 · QA → **Aprobación 2**
1. Haiku captura la matriz completa y Terra hace la QA contra `qa.md` y el foco de revisión, midiendo contraste en los píxeles dudosos.
2. El Orquestador reparte las correcciones: Hydrogen (web), Luna (C#/Kotlin pequeño), Haiku (tests/JSON).
3. Documentación en prosa:
   - `docs/general/themes.md`: niveles, radios y fuente;
   - `docs/general/guia-nuevos-temas.md`: lecciones clay (la sombra no es límite; el clay oscuro es una escalera tonal; un solo elemento audaz);
   - notas de ejecución;
   - pulido opcional del texto de Novedades 0.7.3.
4. Verificación completa y artefacto con capturas reales antes/después, para la aprobación del dueño. Empaquetar solo si lo pide.

## Foco de revisión

- **Disciplina de niveles.**
  - Un guijarro por vista.
  - Filas planas, sin listas dentro de tarjetas.
  - El seleccionado es un hueco, nunca casi negro.
- **Límites.** 3:1 por canto o salto de relleno, nunca por sombra; revisar sobre todo en oscuro.
- **Profundidad en oscuro.** Las superficies se distinguen con las sombras apagadas.
- **Foco.**
  - El anillo de 2 px se ve sobre el guijarro y los huecos.
  - No lo recorta el clip de Compose ni el DropShadow de Windows.
- **Páginas teñidas.** Cromo clay oscuro, drops de `scrim` y el enlace volver con contraste ≥ 4,5:1.
- **Fuente.**
  - Se pide solo bajo Clay y con el preset `openfy`.
  - Sin salto de layout en la plantilla de arranque.
  - Las tildes se ven bien.
  - A 360 dp con escala 1,5 no hay recortes.
- **Rendimiento.**
  - Web: sombras solo en contenedores.
  - Windows: presupuesto de sombras acotado con degradación.
  - Android: sin sombras en filas de `LazyColumn`.
- **Movimiento y transparencia.**
  - Con movimiento reducido no hay compresión.
  - Con la transparencia desactivada no cambia nada, porque clay es opaco.
- **Aislamiento.**
  - Todos los selectores bajo `[data-theme="lilac-clay"]`.
  - `Appearance.cs` condicionado por `Ui.IsClay`.
  - `isLilacGlass` y `Ui.IsLiquid` son falsos en clay.

## Reglas que no cambian

- Clásico (claro/oscuro), Lila Glass y Lila M3 quedan idénticos píxel a píxel a I0.
- No se toca nunca `%LOCALAPPDATA%\Openfy\data`.
- Commits solo en `dev` y solo de cambios propios. Nunca push ni `main`. No se toca trabajo ajeno sin commit.
- El emulador Android vuelve a Clásico después de cada ronda.
- Los logs nunca incluyen URLs firmadas, tokens, query strings ni cuerpos.

## Verificación (antes de la Aprobación 2; la ejecutan subagentes y la juzga el Orquestador)

1. `npm test`, `npm run typecheck`, `node scripts/generate-themes.mjs --check`.
2. `dotnet test desktop/Openfy.Tests -c Release` con el SDK privado.
3. `android/gradlew :app:testDebugUnitTest :app:assembleDebug :app:assembleDebugAndroidTest`.
4. `npm run build` con el servidor detenido, y después `npm run test:e2e` completo en segundo plano. Antes de culpar al tema, cada fallo se repite con `--repeat-each` y se prueba contra HEAD en un worktree.
5. Diffs de píxeles contra I0 (`toolkit/review/diff.mjs`) para Clásico, Glass y M3 en las tres plataformas.
6. Capturas de Clay v2 en todos los modos y plataformas, revisadas a ojo, con contraste medido donde haya duda. Comprobación de red de que Rubik solo se pide bajo Clay.
7. Pendiente, dicho con honestidad: iPhone físico y dispositivos API 29–30.

## Notas de ejecución

### I0 (2026-11-27)
- **Builds.** Haiku reconstruyó `.output` (`npm run build`) y `Openfy.exe` Release x64, porque los dos eran anteriores a `8cb489e`. Los APK de Android ya estaban al día: `gradlew` terminó con todas las tareas *up-to-date*.
- **Capturas.** Están en `output/colorful-qa/batch2-iter2/baseline/`:
  - web: 6 combinaciones × 20 PNG;
  - Windows: 6 × 32 PNG, todas con `visual-check passed: true`;
  - Android: 8 rondas de 13 a 15 PNG.
- **Emulador.** Volvió a Clásico.
- **Siembra en web.** Se hizo por la API del servidor aislado: 6 favoritas, la playlist «Para la tarde» con 5 canciones y 9 sesiones de escucha. Inicio y Biblioteca muestran contenido; «Sugerencias» sigue vacía porque no hay YouTube sin red.
- **Límites.**
  - La biblioteca sintética solo tiene 7 pistas.
  - El Inicio de Windows sale en estado vacío, porque `--visual-check` usa su propio directorio de datos y no se sembró.
  - Android usa el *design host* (`output/colorful-qa/design-host.mjs`), con mosaicos «Prueba Android».
  - Estas capturas sirven como referencia «debe quedar idéntico» para Clásico, Glass y M3. Para juzgar el diseño de Clay, los mockups de I1 usarán carátulas propias.

### I1 (2026-11-27, pendiente de la Aprobación 1)

**Tokens**
- Haiku generó `output/colorful-qa/batch2-iter2/tokens/lilac-clay.v2.adjusted.json`.
- Ajustes que hizo:
  - acento: claro `#6549BE`, oscuro `#BBA8F0`;
  - canto (`boundary`): claro `#8072A1`, oscuro `#8578A1`.
- Pasan AA todos los pares salvo foco sobre acento en oscuro (1,85:1). No aplica, porque el anillo va desplazado 3 px y queda sobre el anfitrión.
- En la ronda de correcciones el hueco oscuro pasó a `#15101F`, y los paneles oscuros (sidebar, cápsula, dock) usan `raised` `#3A2F55` con el canto superior iluminado.

**Mockups de Neon**
- Primera ronda: 39 renders en `batch2-iter2/mockups/`.
- Copia de seguridad de esa ronda en `mockups-r1/`.

**Crítica de Terra**
- Está en `critique/critique.md`, con dos conceptos.
- Pidió cuatro cambios obligatorios:
  - un guijarro inequívoco;
  - seleccionado distinto de pulsado;
  - foco sin recorte;
  - comprobar que Rubik se carga y que no hay recortes a 360 px.

**Ronda única de correcciones de Neon**
- El guijarro es solo el play del reproductor y es estable al navegar. «Reproducir» queda como botón de acento modelado, sin brillo.
- Lo seleccionado lleva hueco más ✓ o barra de 3 px, con ARIA.
- Secundarios y tarjetas pequeñas tienen relieve más ligero.
- Fredoka queda fuera del producto: **se elige Rubik**.
- Auditoría: 39/39 páginas con Rubik cargada; 0 recortes verticales, 0 anillos recortados, 0 desbordamientos y 0 mojibake.

**Artefacto de la Aprobación 1**
- Publicado en https://claude.ai/artifact/EA5vS1z1Lk53AkrDKtc2BE (privado), con fuentes en `batch2-iter2/approval1/`.

### I2 (2026-11-27, commit `bf7c6b2`)

**Contrato**
- Haiku se encargó del contrato: JSON v2, generador, `Themes.cs` y tests en TS, C# y Kotlin.
- Remapeó también las constantes fijas de `LilacClay.kt`, el preview de `ThemePicker.vue` y el tipo `ClayTokens`.
- Siguen emitiéndose las variables heredadas `--clay-radius`/`drop`/`fill` hasta I3. `fill` apunta a `raised` para que en oscuro los controles no parezcan huecos.

**Fuente**
- Rubik se descargó con permiso del dueño desde `google/fonts`. Copia canónica en `shared/fonts/rubik/` (`Rubik[wght].ttf`, el subconjunto latino `rubik-latin-wght.ttf` de unos 90 KB y `OFL.txt`).
- En el subconjunto se conservaron los registros de licencia (name IDs 13/14) después de la revisión. Se publica además `public/fonts/Rubik-OFL.txt`.
- Hay un test de igualdad byte a byte entre las copias.
- Es `displayFont` del tema, no un preset del selector de fuentes.

**Web (Hydrogen)**
- `@font-face "Openfy Rubik"` y `--clay-font-display` solo bajo `lilac-clay` con el preset `openfy`.
- `data-font-preset` se fija desde el script de arranque y desde el store.
- Excepción aceptada: la fuente se precachea para la PWA sin red. Todo usuario la descarga una vez al instalar (90 KB), aunque solo se usa bajo Clay.
- El test e2e confirma que con Clásico no se pide en la carga.

**Revisión en frío (Opus)**
- Dos hallazgos obligatorios: la licencia OFL en la fuente web y la decisión sobre el precache. Están resueltos.
- Otros dos se corrigieron en la misma ronda:
  - acento claro a `#6247BA`, para ganar margen sobre el hueco (4,67:1);
  - `hasOwnProperty` en el script de arranque.
- Quedan para I3:
  - las constantes de color antiguas que quedan en `LilacClay.kt` y el bloque fijo de `lilac-clay.css` (~:1660);
  - en Windows, `ClayTokens.Fill` aún apunta a `Well`; no se usa hoy.

**Verificación (Haiku)**

| Comprobación | Resultado |
|---|---|
| `npm test` | 380/380 |
| `typecheck` | correcto |
| `themes --check` | correcto |
| `dotnet test`, filtro Themes | 36/36 |
| Android `ThemesTest` | 14/14, más `assembleDebug` |
| Windows Release x64 | compila |
| `npm run build` | correcto |
| `personalization.spec.ts` | 29 aprobados, 1 omitido (preexistente) |
| `branding.spec.ts` | 6/6 |

### Notas de ejecución · I3 (2026-11-27/28)

Commits en `dev`: `37c8508` (web y tokens compartidos), `c332464` (Android) y `9f57f03` (Windows).

**Reparto y respaldos**

| Plataforma | Agente | Notas |
|---|---|---|
| Web | Gemini Neon | Rehízo `lilac-clay.css` sobre los cuatro niveles. |
| Android | Gemini Neon | Escribió `Modifier.clay(tier)` y lo aplicó a las pantallas. |
| Windows | GPT terra, luego GPT 6.2 Sol | Terra entregó un primer pase parcial (unas 28 líneas) y paró, así que la tarea pasó a Sol con el mismo brief y la lista de lo hecho. |

- Sonnet no se usó: el dueño lo descartó para programación cuando Gemini volvió a estar disponible.
- El puerto 4195 lo ocupaba la sesión `openfy-lila-minimal`. Windows pasó al 4197.
- Android capturó en `emulator-5558` (Pixel_7_Pro), que guarda la base sembrada de I0. `emulator-5554` tenía la base en otra versión por una prueba de migración ajena. El emulador quedó en Clásico con escala de fuente 1,0.

**Revisión en frío (Opus, una por plataforma) y ronda única de correcciones**

*Web*
- El reproductor ampliado volvía a recolorear el corazón y los botones activos. Ahora solo su play es guijarro.
- Faltaban aplastados de .97 en la lista de movimiento reducido. Ahora una sola lista de tokens controla ambos.
- El e2e de Rubik recargaba en la misma pestaña, con la fuente ya en la caché de memoria de Chromium. Ahora comprueba Clásico en un contexto nuevo.
- También:
  - se quitó el doble relleno inferior;
  - se eliminaron los hex fijos;
  - los carriles en teléfono ya no cortan las sombras;
  - «Reproducir» se hunde mate.

*Android*
- Una sombra de la foto del artista cambiaba en todos los temas.
- El brillo del guijarro del mini reproductor quedaba recortado.
- La OFL de Rubik no llegaba al APK. Ahora va en el NOTICE del proveedor.
- Las filas de colección tenían sombras dentro de la lista.
- Algunos anillos de foco quedaban recortados.
- Además, una sola técnica de sombra, los pesos de Rubik y el aplastado sobre toda la superficie.

*Windows*
- El play de la cápsula se veía neutro cuando estaba deshabilitado. Ahora es un guijarro atenuado.
- El canto de la línea de tiempo bajaba a 1,4:1. Ahora el hueco mantiene su altura: 4,62:1 en oscuro y 3,02:1 en claro.
- `ClayShadowBudget` pasó a `Openfy.Core`, con sus tests.
- Un error de Composition ya no cierra la app: degrada al canto de contacto.

**Token compartido**
- El `boundary` oscuro pasó de `#8578A1` a `#8E82AA`: 3,45:1 sobre `raised`, frente a los 2,65–2,77:1 medidos en pantalla.
- El generador emite `--clay-dark-*` en ambos modos. Así las páginas teñidas en claro ya no copian los hex oscuros.

**Aislamiento** (Clásico y Glass frente a I0 o `HEAD`)
- **Windows:** 0 de 32 capturas fuera de tolerancia en Clásico oscuro y en Glass claro. El fixture fija aleatorio apagado y espera el desplazamiento.
- **Web:** solo cambia la miniatura de Lila Clay en Ajustes, por los tokens de I2.
- **Android:** solo difieren el reloj, el contenido en vivo (recomendaciones, búsqueda, portada animada) y la misma miniatura.

**Verificación final (Haiku)**

| Comprobación | Resultado |
|---|---|
| `npm test` | 381/381 |
| `typecheck` | correcto |
| `themes --check` | correcto |
| `npm run build` | correcto |
| `personalization` + `branding` | 35 aprobados, 1 omitido (preexistente) |
| `dotnet test` | 205/205 |
| Windows Release x64 | compila |
| Android | 76 tests, más `assembleDebug` |
| `git diff --check` | limpio |

**Coordinación**
- A petición de la sesión de merges, el e2e de personalización ya no depende del último interruptor de Ajustes. Con el ecualizador, ese pasa a ser «Ajustar volumen», apagado por defecto.

**Queda para I4**
- Las líneas de subtítulo «Todo lo que te gusta, aquí» y «A tu manera»: quitarlas o no lo decide el dueño, porque exige marcado.
- La matriz completa de capturas.
- `themes.md` y la guía de nuevos temas.
- Retirar las variables heredadas `--clay-radius`/`drop`/`fill`, que ya no usa `lilac-clay.css`.
- Pruebas manuales con Narrador y en iPhone físico.

### Notas de ejecución · I4 (2026-11-28)

**Commits en `dev`**
- `d786ded`: alias heredados retirados.
- `b97de27`: documentación (`themes.md` y guía de nuevos temas).
- `3be147d`: web, filas planas en la Biblioteca de teléfono.
- `e014487`: Windows, barra de acento en la cola y Rubik en las ventanas de reproductor.
- `2e45fe9`: Android, dock, buscador y pestañas con texto grande, y desvanecido bajo la cabecera.

**Integración.** La sesión de merges llevó `dev` a la integración 0.8.0: ecualizador, Lila Minimal y después Big Picture Escenas. Al retirar el alias `fill` se rompió `EqualizerScreen.kt`, que llegó con el merge; esa sesión lo corrigió con `raised` (`89a8a36`). Su verificación de `dev` dio Vitest 442/442, dotnet 256/256 y Android 124/124.

**QA**
- Terra hizo una QA parcial. Un revisor Opus la terminó en `i4/qa/qa-final.md`: sin bloqueantes, 11 de 14 problemas de v1 resueltos y contrastes dentro de umbral.
- No se reclasificaron los diffs I0↔I4 de Clásico, Glass y M3. El fixture cambió en I3, y el aislamiento ya estaba probado con comparaciones deterministas frente a `HEAD`.

**Agentes y cambios de modelo**
- El primer lanzamiento de Terra en I4 quedó 8 h esperando stdin. Ahora todo `codex exec` en segundo plano lleva `< /dev/null`.
- Gemini agotó su cuota (`RESOURCE_EXHAUSTED`) en la tarea web y en la de Android. La web pasó a Sol.
- Poco después, Codex dejó de ofrecer `gpt-6.2-sol` y `gpt-6.1-terra` en la cuenta; quedan `gpt-6-luna`, `gpt-5.6-terra` y `gpt-5.6-luna`. Las correcciones de Android las terminó GPT 6 Luna.
- El disco E: se llenó y el emulador `Pixel_7_Pro` se cayó. Con permiso del dueño se borró la copia desechable `fix-package` (1,9 GB). Haiku rearrancó el emulador y lo dejó en Clásico con escala 1,0.

**Aprobación 2:** https://claude.ai/artifact/UbjegjxfLSV8QAFgG9pF85

**Pendiente de decisión del dueño**
- Los subtítulos «Todo lo que te gusta, aquí» y «A tu manera».
- Si se añade una línea en Novedades de 0.8.0.
- El desvanecido bajo la cabecera en Android es sutil.
- Siguen pendientes las pruebas con Narrador, en iPhone físico y en Android 10–11.

### Cromo teñido y aprobación 2 (2026-11-28)

**Hallazgo del dueño.** En Lila Clay, las páginas de álbum y artista no aplicaban el tinte al cromo. Los demás temas sí lo hacen. Se resolvió con una regla compartida.

**Commits**
- `15b0bae`: web y contrato.
- `ceb59ad`: Android.
- `74a176f`: Windows.
- `4a0ca22`: documentación.

**La regla.** `clayTint(tinte)` deriva la familia completa de arcilla. Está implementada en tres versiones:
- `shared/utils/clay-tint.ts`;
- `Openfy.Core/ClayTint.cs`;
- `ui/ClayTint.kt`.

Las tres quedan fijadas por `tests/fixtures/clay-tint-contract.json`. Mientras el tinte se resuelve, y en las zonas fijas, se usa la arcilla oscura.

**Cómo se hizo.** Solo con Gemini 4 Hydrogen, siguiendo la regla del dueño:
- medium para leer;
- xhigh para codificar, en patrón «grill me»: un turno de preguntas que respondió el Orquestador y luego un turno de implementación.

Haiku y Sonnet quedaron deshabilitados. Si Gemini agotaba la cuota, el trabajo se pausaba; no hizo falta.

**Aprobación 2.** El dueño aprobó Lila Clay v2 con las páginas teñidas el 2026-11-28: https://claude.ai/artifact/UbjegjxfLSV8QAFgG9pF85

**Quedan abiertos, sin decisión**
- Los subtítulos de página.
- Una línea en Novedades de 0.8.0.
- La franja más oscura bajo la lista de la página de artista en el teléfono.
- Pruebas con Narrador, en iPhone físico y en Android 10–11.
