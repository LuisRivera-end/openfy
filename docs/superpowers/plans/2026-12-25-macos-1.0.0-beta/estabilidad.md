# Estabilidad: fugas, tirones y cierres

> **Responsable:** Opus 5.6. Bajo en cada diff, alto en la auditoría de [bloque-d.md](bloque-d.md) | **Mide:** Sonnet medio | **Alcance:** Mac y todo lo que cambie en iOS

Es un requisito bloqueante. Una función completa que pierde memoria no está terminada.

## Reglas de código

### Memoria

1. Todo `Task` guardado se cancela al cerrar su dueño. Los bucles comprueban `Task.isCancelled` y capturan `[weak self]`.
2. Todo observador, `AnyCancellable`, `NSEvent` monitor, `Timer`, `CADisplayLink` y escucha de Core Audio tiene un cierre explícito, no solo `deinit`.
3. `WKUserContentController` retiene a su manejador: se usa un intermediario débil y se retira al cerrar.
4. `URLSession` con delegado se invalida. Nunca se crea en `deinit`: fue la causa del cierre de Recap.
5. `NSWindow` y `NSPanel`: `isReleasedWhenClosed = false`, una referencia fuerte con dueño claro y `contentView = nil` al destruir.
6. Un `AVPlayer` por función. Al soltarlo: `replaceCurrentItem(with: nil)`, observadores de tiempo y tap retirados.
7. Toda caché tiene tope por coste. Portadas: 128 MB en Mac, reducidas al tamaño en pantalla. Se vacía ante presión de memoria.
8. Colas de red, mensajes y registros con tope y regla de descarte.

### Fluidez

1. El hilo principal no hace disco, red, SQLite, decodificación, SHA-256 ni JSON de más de 64 KB.
2. Nadie usa `DispatchQueue.main.sync` ni espera un semáforo en el hilo principal.
3. Las vistas observan el campo que dibujan. La posición solo la leen la barra de progreso, la letra y la escena.
4. Listas con identidad estable, sin filtrar ni ordenar dentro de `body`.
5. Desenfoques y sombras grandes no se recalculan en cada fotograma.
6. Una ventana que no se ve no dibuja.

### Cierres

1. Prohibido `try!`, `as!`, `!` e índices sin comprobar sobre datos de red, disco, JavaScript, usuario o base. Los existentes en el camino de Mac se revisan; `try! LibraryDatabase.inMemory()` queda como excepción registrada.
2. `MainActor.assumeIsolated` solo si la llamada llega al hilo principal por contrato de Apple. Si no, `Task { @MainActor in }`.
3. El código de audio en tiempo real no reserva memoria, bloquea, registra ni llama a Swift concurrente.
4. Cada `await` puede volver a un mundo distinto: se comprueba generación o identidad antes de aplicar el resultado.
5. Los punteros de C se liberan una vez y después de detener a quien los usa.

## Pruebas

### Repeticiones con `leaks`

Cinco vueltas de calentamiento, medida, 50 vueltas, medida. Mezcla calienta 20 y páginas 40: sus cachés tardan más en llenarse. Big Picture calienta 12: necesita 6 para mostrar las nueve escenas en 2D y 3D. Se ejecuta en grupos paralelos.

| Grupo | Repite |
|---|---|
| 1 | Abrir y cerrar cada página, Ajustes y cada subpágina |
| 2 | Ampliado, cola, letras, minirreproductor y barra de menús |
| 3 | Big Picture clásico y Escenas: las 9, en 2D y 3D |
| 4 | Recap, exportar y cancelar |
| 5 | Vídeo: activar, pantalla completa, cambiar de canción, solo audio |
| 6 | Siguiente canción, mezcla completa y mezcla cancelada |
| 7 | Conectar, traspasar, controlar y desconectar |
| 8 | Descargar, cancelar, importar y eliminar |

**Pasa si:** `leaks` no muestra objetos de Openfy; las referencias débiles a ventanas, modelos y reproductores son `nil`; la memoria final no supera en más del 5 % a la medida tras el calentamiento, y no sube en las últimas 25 vueltas. Se descuentan los registros de la herramienta de medida y los fotogramas del fondo animado, que el sistema conserva o suelta a su criterio; estos tienen su propio tope de 3 por capa.

Las fugas de marcos de Apple se aceptan solo con la pila completa y si aparecen también en un ejemplo mínimo.

`leaks` no ve la memoria de WebKit. `MemorySampler` suma los procesos `com.apple.WebKit.WebContent` y `GPU` que pertenecen a la app. Mismo límite. Si WebKit conserva un proceso en espera que no existía al tomar la referencia (hasta 16 MB), se le suma a esta su tamaño inicial: solo cuenta lo que crezca después.

La huella que se compara descuenta «Performance tool data» (`vmmap`): son los registros de `MallocStackLogging`, que viven dentro de la app y crecen a saltos de unos 190 MB.

**Ventana de control (decisión del dueño, 28/12/2026).** macOS conserva algo de memoria por cada campo, botón o lista que crea, aunque la vista desaparezca. En `paginas`, `expandido` y `bigpicture`, el mismo trabajo ejecuta antes `gemelo-<grupo>`: recorre el grupo real, cuenta los controles de Apple y las páginas web que aparecen en cada paso (`controles.json`) y repite esa cantidad en una ventana sin nada de Openfy. De la subida entre tramos (mitad, final y adicional) se descuenta la del control, y solo la constante: la menor de sus dos tramos. El tope del 5 % sobre el calentamiento también la descuenta (decisión del dueño, 31/12/2026): esa subida constante por cada tramo desde el calentamiento, sin pasar nunca de lo que creció el control ni de lo que creció la app o WebKit, cada uno por su lado. Si el control no termina, el grupo falla.

**Salto único (decisión del dueño, 31/12/2026).** Un salto de hasta 3 MB en la segunda mitad que luego queda plano se avisa y no falla. «Plano» es que el tramo adicional suba 0,5 MB como mucho, o que la subida completa siga dentro del ruido admitido (1 % por tramo y 2 % en total). Si sigue creciendo, o el salto pasa de 3 MB, falla. Un salto que aparece en el propio tramo adicional no se perdona, porque no hay medida posterior que muestre que se detuvo.

### Bloqueos

Biblioteca de 5000 canciones, compilación de publicación. Desplazar de arriba abajo, filtrar, ordenar, buscar escribiendo rápido, redimensionar sin parar, cambiar de tema, mezclar con el ampliado abierto y sincronizar 5000 canciones a la vez.

**Pasa si:** ningún bloqueo supera claramente al control. El runner es una máquina virtual y una ventana vacía llega a pararse más de un segundo, así que cada ejecución mide también, en el mismo proceso, una ventana sencilla (`control-*`): pantalla completa, redimensionar, cambiar de tema, abrir contenido y desplazar una lista. Se compara el trabajo de la app, es decir, el tiempo de procesador del hilo principal, no lo que espera al sistema. El contador puede arrastrar trabajo anterior al tirón, así que nunca se cuenta más de lo que duró. De cada acción se toma lo habitual: la mediana y el percentil 90 de sus tirones de 100 ms o más (el percentil, desde 10 tirones). Falla si uno de los dos pasa de 250 ms y además de 1,5 veces el de su acción equivalente. Lo ocurrido antes del punto de calentamiento es el primer uso y va aparte: ningún tirón puede pasar de 1 s de trabajo. Una parada de 5 s falla siempre, aunque sea de espera. Lo decidió el dueño el 27/12/2026. Las esperas largas no hacen fallar la prueba; el resumen lista los diez tirones más largos para revisarlos. El percentil se calcula solo entre tirones, así que al eliminar los pequeños puede subir. Lo que se bloquea hasta terminar de abrirse la app cuenta como arranque. Los de 100 a 250 ms se listan para explicarlos. Arranque hasta ventana utilizable por debajo de 2 s en el runner; si el runner no lo permite, se registra el valor y se compara entre commits.

### Sesiones

| Sesión | Contenido | Pasa si |
|---|---|---|
| Acelerada | 500 canciones de 3 s con mezclas, letras y escenas | Memoria sin tendencia y cero errores de audio |
| Larga | 120 canciones seguidas para llenar la caché de portadas y después 2 h a velocidad normal con navegación cada minuto | Pendiente de memoria menor que 2 MB por hora tras la primera media hora. El dueño lo subió de 1 a 2 el 01/01/2027: cinco horas midieron 1,46, casi todo memoria gráfica de origen no demostrado |
| Reposo | 10 min en pausa con la ventana cerrada | Procesador por debajo del 1 % de media |

### Sanitizers

Address con Undefined Behavior, y Thread, sobre todas las pruebas unitarias y un recorrido corto. Cero avisos en código propio. Una exclusión necesita motivo y enlace.

### Situaciones bruscas

| Situación | Debe |
|---|---|
| Sin red al buscar, descargar, reproducir y traspasar | Mostrar la alerta correcta y recuperarse |
| Desaparece la salida de audio | Pausar |
| Reposo y despertar | Conservar cola y posición, no reanudar solo |
| Disco lleno al descargar, importar o recibir | Avisar, limpiar el temporal y seguir |
| Base dañada | Abrir en «Biblioteca temporal» sin borrar la original |
| Cierre forzado durante descarga, migración, copia y traspaso | Reabrir sin perder datos ni duplicar |
| Reloj del sistema cambia | La escucha y el traspaso siguen correctos |
| Mensajes inválidos por el enlace | Cerrar esa conexión y nada más |
| Proceso web terminado | Respaldo nativo |
| Presión de memoria | Vaciar cachés sin cortar el audio |

## Cierres inesperados

- Tras cada trabajo se recogen `~/Library/Logs/DiagnosticReports/*.ips`, se resuelven los símbolos y se adjuntan. **Un `.ips` de Openfy hace fallar el trabajo**, aunque las pruebas pasaran.
- Ninguno se cierra como «aleatorio». Se repite 20 veces la prueba afectada. Si no vuelve, queda abierto con su pila y se cuenta en la entrega.

## Informe

`output/macos-1.0/estabilidad/informe.md`: commit, runner, tabla de cada prueba con valor y límite, gráfica de memoria, bloqueos con pantalla y pila, cierres, y qué no se pudo medir.

El runner es una máquina virtual sin la GPU de una Mac real. Los fotogramas por segundo se registran para comparar entre commits y no se presentan como la fluidez que tendrá una persona.
