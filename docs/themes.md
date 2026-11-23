# Temas (Colorful Openfy)

Desde la 0.7.0, **Ajustes → Personalización** permite elegir el aspecto de Openfy. Cada tema combina un color con una filosofía visual. El primer lote es el lila:

| Tema | Filosofía | Modos | Plataformas |
|---|---|---|---|
| **Clásico** (predeterminado) | Minimalista: zinc y verde (`#1ED760` en oscuro, `#117A37` en claro) | Claro, Oscuro, Sistema | Web/PWA, Windows, Android |
| **Lila Glass** | Cristal lila | Claro, Oscuro, Sistema | Web/PWA, Windows, Android |
| **Lila Material 3** | Material You con semilla `#B5A6D6` | Claro, Oscuro, Sistema | Solo Android |

En Android, **Colores del sistema** (Android 12 o posterior) es un interruptor de Lila Material 3 que usa el esquema de tu fondo de pantalla. En Android 10 y 11 el interruptor no aparece.

Para crear otro tema o diseño, sigue la [Guía para nuevos temas y diseños](guia-nuevos-temas.md): incluye la lista de puntos a tocar, el proceso por fases y las lecciones de este lote.

El tema y el modo se guardan **en cada dispositivo**: no se sincronizan ni se guardan en el servidor. Quien no cambia nada sigue viendo Clásico, idéntico al de la 0.6.x.

## Fuente única

- `shared/themes/*.json`: los tokens semánticos de cada tema y modo (`bg`, `surface`, `raised`, `text`, `textMuted`, `accent`, `onAccent`, `focus`, `line`, `glass`, `glassSolid`, `glassBorder`, `frame*`, `sidebarGlass`, `playerGlass`…) y la semilla de Material.
- `npm run themes` (`scripts/generate-themes.mjs`) genera estos archivos, que no se editan a mano:
  - `app/assets/themes.css`: un bloque `:root[data-theme][data-mode]` por modo;
  - `android/.../ui/ThemesGenerated.kt`: las paletas `LilacGlass*` y los esquemas M3 `LilacMaterial*`, calculados con `@material/material-color-utilities`.

  Con `--check`, el script falla si los generados están desactualizados.
- `Openfy.Core` incrusta los JSON (`Themes.cs`, registro `ThemePalette`).
- Los tests de las tres plataformas comprueban paridad y contraste WCAG AA: 4,5:1 en texto y 3:1 en iconos y bordes de componentes.

## Qué conserva sus colores

Las páginas de álbum y artista teñidas, el reproductor ampliado, Big Picture, las ventanas de reproductor de Windows (mini, widget, pantalla completa) y los fondos ambientales mantienen sus colores en todos los temas. Solo el marco que las rodea sigue al tema. En Lila claro esas páginas siguen oscuras.

## Por plataforma

**Web/PWA**
- `data-theme` y `data-mode` en `<html>`; Clásico no lleva atributos.
- Se guarda en las claves de `localStorage` `openfy-theme` y `openfy-theme-mode`.
- El script de arranque de `nuxt.config.ts` restaura tema, modo y transparencia antes de pintar. `theme-color`, `color-scheme` y la barra de estado del iPhone siguen al tema.
- La capa de cristal está en `app/assets/themes/lilac-glass.css`, cargada después de `main.css`. Con «Efectos de transparencia» desactivado (`.transparency-off`), o sin `backdrop-filter`, usa superficies sólidas con el mismo borde.

**Windows**
- El tema se guarda en `settings.json` (`theme`, `themeMode`) y se aplica al momento reconstruyendo la ventana principal dentro del mismo proceso (sin cortar la música, la cola ni Node); el modo «Sistema» sigue los cambios de claro u oscuro de Windows con la app abierta. Si el cambio en caliente falla, Personalización ofrece «Reiniciar ahora» como alternativa.
- Al reconstruir se conservan la página actual (Ajustes vuelve a Personalización), el desplazamiento, los paneles de Cola y Letras, el texto de búsqueda y el historial Atrás/Adelante.
- `ThemeResources` recolorea en su sitio los pinceles de `App.xaml` (restaurando una instantánea inicial al volver a Clásico) y aplica las claves por ventana (`ToggleSwitch*`, `SystemAccentColor`) en `root.Resources`; `Ui.Themed` protege cada rama que no es Clásico.
- Con un tema, el logotipo y la atmósfera siguen al acento, la cápsula y el panel lateral llevan `glassBorder`, y la línea de tiempo, los deslizadores y los interruptores usan el acento.
- En los temas claros, el panel de cola y letras es sólido.
- Diferencia conocida: en Lila claro, una página de álbum o artista tiñe todo el marco, porque en Windows el tinte es el propio marco.

**Android**
- Se guarda en su propio DataStore (`themePreferences`: `theme`, `themeMode`, `themeDynamic`).
- `resolveTheme` decide colores, esquema, modo y si es Material. Lo usan tanto `MainActivity` (primer fotograma y barras del sistema) como `OpenfyApp`.
- Lila Glass (`ui/LilacGlass.kt`): dock y minirreproductor de cristal, tarjetas con borde y la barra de 3 dp en la fila activa. El desenfoque real es de API 31+; en API 29–30 las superficies son translúcidas sólidas.
- Lila Material 3 (`ui/LilacMaterial.kt`): `NavigationBar`, minirreproductor como tarjeta tonal, y los interruptores, chips y botones estándar de Material 3. Su paleta sale del `ColorScheme` (`materialOpenfyColors`). `isLilacGlass` solo es verdadero para las dos paletas de cristal.

## Accesibilidad

- Todo elemento interactivo tiene un anillo de foco de 2 px con el token `focus`.
- La fila activa se marca con algo más que el color: barra de acento y peso.
- La pestaña seleccionada lleva píldora y etiqueta.
- Con letra grande y 360 dp, el selector de modo de Material pasa a una lista de opciones.

## Verificación

Los registros por fase están en `docs/superpowers/plans/2026-11-22-colorful-openfy-f3…f5-*.md` (notas de ejecución), y las capturas finales en `output/colorful-qa/f6/`.

Pendiente:
- revisión en un iPhone físico (barra de estado y cristal), que WebKit emulado no sustituye;
- cambio de fondo de pantalla con la app abierta;
- dispositivos Android 10–11 reales.
