# Colorful Openfy (0.9.0), Lote 4: paleta de colores por estilo

> **Categoría:** Spec de diseño · General (Temas 0.9.0) | **Plataformas:** Web/PWA, Windows, Android | **Tipo:** Especificación de diseño | **Estado:** En curso (F1) | **Referencia:** [Temas](../../general/themes.md), [Guía para nuevos temas](../../general/guia-nuevos-temas.md), [Plan](../plans/2026-12-04-colorful-openfy-lote4-paleta.md)

## Contexto y alcance

Colorful entregó Lila en cuatro estilos: Glass (0.7.0), Material 3 (solo Android, 0.7.0), Clay (0.7.3) y Minimal (0.7.4). Cada combinación es un tema cerrado, con tokens escritos a mano. Este último lote separa **estilo** y **color**: Clásico sigue sin color, y Glass, Clay, Minimal y Material aceptan un color elegido por el usuario.

### Decisiones del dueño (2026-12-04)

- **12 colores predefinidos más Personalizado:** Lila, Índigo, Azul, Turquesa, Menta, Verde, Ámbar, Arena, Coral, Rojo, Rosa y Grafito. Personalizado es un selector libre con corrección automática de contraste.
- **El color es por estilo:** cada estilo recuerda el suyo.
- **Material sigue siendo solo de Android.** Recibe la paleta y conserva «Colores del sistema».
- **El logo `lilac` pasa a ser un logo de color** teñido con el acento elegido.

### No entra

- Cambios en Clásico.
- Material en web o Windows.
- Sincronización entre dispositivos: la apariencia sigue siendo por dispositivo.
- Cambios en las zonas de color fijo, salvo que su acento oscuro sigue al color elegido: páginas teñidas, reproductor ampliado, Big Picture y fondos ambientales.

## Motor de paleta

Está en `shared/utils/palette.ts`. Sus reglas, numeradas en el comentario de cabecera para portarlas literalmente a `Openfy.Core/Palette.cs` y `ui/Palette.kt`, son estas:

1. **Referencia a mano:** la paleta Lila de cada estilo (`shared/themes/lilac-*.json`, tokens y bloque `clay`) es la referencia. Con la semilla Lila, el motor la devuelve sin cambios.
2. **Transferencia OKLCH:** cada token conserva su L; su tono gira con la semilla (`h' = h1 + (h − h0)`); su croma se escala con `k = min(C1/C0, 1.25)`, con un tope de 1,5× para los tonos de croma bajo (`C < 0.03`). Así ninguna semilla hace un estilo más estridente que Lila, y Grafito queda casi neutro.
3. **Fijos:** `danger`, `statusOffline` y todo token acromático (las líneas y velos blancos o negros con alfa) no cambian.
4. **Contraste:** cada par de `CONTRAST_RULES` tiene como mínimo `min(objetivo, contraste del mismo par en Lila)`, con objetivo 4,5 para texto y 3 para acentos, foco y contorno clay. Si un par no llega, el primer plano se mueve en L por pasos de 0,005.
5. **Aviso `adjusted`:** se activa si hubo corrección, o si la L de la semilla se aleja más de 0,25 de la de Lila. La interfaz muestra entonces «Ajustamos el tono para que todo se lea bien».
6. **Contrato:** `tests/fixtures/palette-contract.json` cubre 12 predefinidos y 11 semillas límite (negro, blanco, gris, primarios, marino, minúsculas e inválidas) × 3 estilos × 2 modos, con ±1 por canal. Vitest comprueba además los mínimos de contraste en un barrido de 6×6×6 semillas.

Material (Android) genera su `ColorScheme` en tiempo de ejecución con `SchemeTonalSpot` a partir de la semilla elegida.

## Preferencias

- El estilo es uno de `classic | glass | clay | minimal | material`; `material` solo existe en Android.
- El color de cada estilo se guarda como `{ preset: id }` o `{ custom: "#RRGGBB" }`. El valor predeterminado es Lila.
- Los ids antiguos `lilac-glass`, `lilac-clay`, `lilac-minimal` y `lilac-material` se migran a su estilo, con color Lila, en `localStorage`, en la importación de sesión, en `settings.json` de Windows y en DataStore de Android.

## Interfaz

- Bajo el selector de estilo, salvo en Clásico, va una fila «Color»: 12 muestras redondas y una muestra «Personalizado».
- La selección se marca con una marca de verificación, no solo con color.
- Accesibilidad: grupo de radio accesible con el nombre del color, foco visible y objetivos de 44×44 o más.
- Personalizado abre un selector de matiz y tono, con campo hex en web y Windows, y vista previa en vivo.
- Las tarjetas de estilo muestran el color elegido para ese estilo.
