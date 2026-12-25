# Paridad visual de Ajustes con Android en Windows y Web

> **Categoría:** General · Diseño UI | **Plataformas:** Windows, Web/PWA (referencia: Android) | **Tipo:** Especificación de diseño | **Estado:** Implementado (2026-12-24)

## Objetivo

Adoptar en **Windows (WinUI 3)** y **Web/PWA** el diseño visual, los iconos y la organización interna por tarjetas del apartado de **Ajustes de Android** (`SettingsScreen.kt`, `EqualizerScreen.kt`, `TransitionsSettings.kt`, `ThemeDockPreview.kt`), manteniendo las categorías y funciones propias de escritorio/web y el soporte completo de los 4 temas compartidos (**Clásico**, **Glass**, **Clay** y **Minimal**, en claro y oscuro).

## Principios de diseño

1. **Tarjetas unificadas (`SettingsSectionCard` / `.settings-panel`):** todos los bloques lógicos del Hub y de cada subpágina viven dentro de tarjetas diferenciadas (`16px` de separación entre tarjetas, `16–20px` de relleno interno):
   - **Clásico (oscuro y claro):** fondo `surface`, borde sutil (`line`), radio `16px` (con sombra sutil en Clásico claro).
   - **Glass:** superficie de cristal (`surface` / `GlassBrush`), borde `glass-border`, radio `16px–18px`.
   - **Clay:** superficie moldeada con relieve/sombra (`MoldedFill` / `--lc-molded`), radio de contenedor Clay.
   - **Minimal:** superficie plana sin relleno ni radio, delimitada con filetes hairline (`1px` físico).
2. **Iconos Lucide en color de acento:** las filas del Hub, el bloque de «Reportar un error» y las opciones de diálogo de telemetría muestran iconos Lucide (`20–22px`, tinte `accent`), generados de forma compartida en `app/components/OIcon.vue` y `scripts/create-native-icons.mjs` → `desktop/Openfy.Windows/Views/Ui.Icons.cs`.
3. **Encabezados limpios sin duplicación:** las subpáginas muestran el título principal una sola vez en la cabecera superior (junto a la acción de regreso), eliminando los `<h2>` repetidos dentro de la primera tarjeta.
4. **Controles táctiles de selección por chips:** las opciones cortas de 2–3 valores (*Idioma*, *Posición en la cola*, *Estilo de Big Picture*, *Diseño de la mezcla*, *Transparencia* y *Modo de transición*) usan grupos de chips/píldoras seleccionables (`role="radiogroup"` / `ClayChoiceGroup`) con marca activa y soporte completo de teclado.
5. **Vista previa en vivo en Personalización:** bajo las pestañas (`Tema`, `Logotipo`, `Fuente`, `Idioma`) se muestra una vista previa en vivo (`ThemeLivePreview`) con mini-reproductor y barra de navegación usando los tokens activos de tema, color y modo.

## Mapeo de iconos del Hub

| Categoría | Icono Android | Equivalente Lucide |
|---|---|---|
| Personalización | `Icons.Rounded.Palette` | `palette` |
| Tu biblioteca personal | `Icons.Rounded.MusicNote` | `music` |
| Importar desde Spotify | *(en Tu música)* | `fileMusic` (`file-music`) |
| Reproducción y apariencia | `Icons.Outlined.SmartDisplay` | `monitorPlay` (`monitor-play`) |
| Ecualizador | `Icons.Rounded.Tune` | `sliders` (`sliders-horizontal`) |
| Transiciones | `Icons.Rounded.GraphicEq` | `waveform` (`audio-waveform`) |
| Atajos de teclado | *(escritorio/web)* | `keyboard` |
| Sincronizar con Android / Openfy en tu PC | `Icons.Rounded.Sync` | `refresh` (`refresh-cw`) |
| App de Windows *(Web)* | *(web)* | `monitor` |
| Sistema *(Windows)* / Diagnóstico *(Web)* | `Icons.Rounded.Storage` | `hardDrive` (`hard-drive`) |
| Reportar un error | `Icons.Default.Email` | `mail` |

## Organización interna de subpáginas

- **Hub:** cabecera + versión → tarjeta de Actualizaciones → tarjeta de Categorías con iconos → tarjeta de Reportar un error como fila con icono `mail` y dirección seleccionable.
- **Personalización:** pestañas chip → vista previa en vivo → tarjeta de contenido por pestaña (Tema con selector de modo segmentado unificado en Windows y Web; Logotipo; Fuente; Idioma con chips seleccionables) → crédito al pie.
- **Tu biblioteca personal:** tarjeta de Biblioteca y sesión + tarjeta de Conversiones (+ tarjeta de Importaciones recientes en Web).
- **Importar desde Spotify:** descripción + contenido de fase dentro de tarjetas limpias.
- **Reproducción y apariencia:** tarjeta de Reproducción y efectos visuales (chips para cola, Big Picture, mezcla y transparencia; switches para movimiento ambiental, portadas animadas, animaciones de interfaz, y 24 FPS / letras compactas en Windows) + tarjeta secundaria (Ventanas en Windows / Descargas del dispositivo en Web).
- **Ecualizador:** 5 tarjetas separadas (interruptor maestro, selector de perfil, escenario de 10 bandas, preamplificador, y «Ajustar volumen») + fila de acciones entre preamplificador y normalización.
- **Transiciones:** descripción → tarjeta de Modo (chips) → tarjeta de Duración inteligente → tarjeta de Duración manual con lectura tabular y marcas de escala (`2 s`, `6 s`, `12 s`) → tarjeta de uso medido *(Windows)* → nota de AutoMix.
- **Atajos de teclado:** tarjeta única con nota y rejilla de atajos.
- **Sincronización con Android / Openfy en tu PC:** tarjeta de vinculación/QR + tarjeta de dispositivos vinculados (con subtarjetas por dispositivo) + iconos `clock` y `smartphone` en el diálogo de telemetría.
- **Sistema *(Windows)* / App de Windows y Diagnóstico *(Web)*:** tarjetas agrupadas por función (Integración y arranque + Conexión y diagnóstico en Windows; tarjetas individuales en Web).
