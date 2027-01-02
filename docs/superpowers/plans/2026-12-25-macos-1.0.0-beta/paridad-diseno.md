# Paridad de diseño con Windows e iOS

> **Plan:** [`../2026-12-25-macos-1.0.0-beta.md`](../2026-12-25-macos-1.0.0-beta.md) | Obligatorio en C1, C2 y D

1. Ajustes: la sección «Novedades, Contacto y Ac…» sale cortada. Ninguna etiqueta de la barra lateral se trunca: usar «Soporte» o separar las secciones.
2. `link-dispositivos`: «Continuar aquí» y «Controlando iPhone de…» aparecen a la vez. Al controlar el otro equipo, el aviso para continuar se oculta; «Cambiar aquí» queda en el selector.

## Paridad de escritorio con Windows (petición del dueño, 2026-12-26)

Regla: **estructura y funciones de escritorio como en Windows; vistas, formas, materiales y controles de iOS llevados a macOS.** Si iOS y Windows difieren en una regla, manda iOS. Si Windows muestra algo propio de una pantalla grande que iOS no tiene, la Mac lo incluye. Referencia: `windows-referencia/shots/` y `desktop/Openfy.Windows/Views/`.

| # | Hoy en el mockup | Debe quedar |
|---|---|---|
| 3 | Icono genérico de nota musical | El logotipo real de Openfy y su texto, con los colores del tema. No se puede elegir otro |
| 4 | Barra lateral de filas iguales | Bloque de navegación y bloque «Tu colección» con carátula o mosaico, nombre y subtítulo (cantidad) para Más reproducidas, Tus favoritas, Descargas y cada playlist, más «+» y el estado vacío «Crear playlist». Historial y Tu resumen se conservan |
| 5 | Buscar solo en su página | Campo «¿Qué quieres escuchar?» siempre en la barra de herramientas (⌘K y ⌘F), con sugerencias y recientes desplegables; «Importar música» y Ajustes al lado |
| 6 | Mini rectangular con pocos controles | Cápsula flotante: aleatorio, anterior, reproducir, siguiente y repetir; portada, título, artista y progreso; favorita, letras, cola, volumen, «Reproducir en…», ampliar y «···». Sin canción se encoge. Conserva el cristal de iOS |
| 7 | Tabla con Álbum, Duración y Estado | Columnas de Windows: n.º, Título, Duración, Artista, Álbum, Género, Favorita, Reproducciones, Minutos y «···»; descargada junto al título. Se ordenan y se ocultan por prioridad al estrechar |
| 8 | Artista en una tarjeta con foto pequeña | Banner a todo el ancho que llega bajo la barra de herramientas y la lateral, nombre grande centrado, botones redondos (acerca de, reproducir, aleatorio), lavado de color al desplazar y vídeo de cabecera si existe. Populares en dos columnas |
| 9 | Álbum con cabecera compacta | Portada grande, título de hasta dos líneas, descripción con «Más», y el tinte en todo el marco, barra lateral incluida |
| 10 | Letras y cola solo en el ampliado | Además se abren como panel lateral derecho sobre cualquier página, sin salir de ella, con cierre y Esc. Incluye «Siguiente vuelta» y arrastrar |
| 11 | Más reproducidas sin filtros | Totales de minutos y reproducciones, período, filtros de artista, álbum, género y fuente, solo favoritas y limpiar |
| 12 | Tarjetas de portada dentro de cajas | Portada sin caja, con texto debajo, como iOS y Windows |
| 13 | «Solo descargadas» ausente | Junto al buscador en biblioteca y colecciones |
| 14 | Datos inventados («Artista verificado», «Portada animada» como etiqueta) | Solo datos que existen en el modelo |

Las filas 3 a 14 también se programan en C1 y C2; no son solo un cambio de imagen.

## Ajustes sobre la segunda ronda de mockups

Los mockups de `output/macos-1.0/mockups/` quedan aprobados como referencia de C1 y C2, con `medidas.md` y `paridad-windows.md`. Al programar:

| # | Dónde | Cambio |
|---|---|---|
| 15 | Panel de cola y letras | Empieza debajo de la barra de herramientas y no tapa «Importar música» ni Ajustes. Con ancho suficiente el contenido se estrecha; solo a 860 pt lo cubre |
| 16 | Ajustes › Mac | Discord y «minirreproductor siempre visible» son dos interruptores separados, y ninguno muestra nombres internos como `SMAppService` |
| 17 | Tablas | Orden de columnas como en Windows. La duración no separa el título del artista |
| 18 | Estados | Los códigos `F0xx` de los mockups son notas internas y nunca aparecen en la app |
