# Bloque D · Integración, comprobación y corrección

> **Agentes:** Orquestador (Opus bajo), Sonnet medio, Astra alto (vídeo), Opus alto (revisión), y el autor de cada pieza | **Depende de:** C1 a C5

## D1. Integrar · Orquestador

- [ ] Orden: C4, C5, C1, C2, C3. Compilar Mac e iOS después de cada una.
- [ ] Sustituir `LinkModel.preview` y los cuerpos mínimos. Buscar los que queden: `rg "fatalError\(|TODO|FIXME|\.preview" macos ios/Openfy/Link`.
- [ ] Incorporar textos y comprobar que las dos lenguas tienen las mismas claves.
- [ ] Comprobar que ningún bloque escribió fuera de su alcance.

## D2. Primera ejecución completa · Sonnet

Lanza todo a la vez y guarda el porcentaje de esta primera ejecución: es el dato del 95 %.

- [ ] `macos.yml` completo e `ios.yml` con capturas.
- [ ] Web, .NET y Android según `AGENTS.md`.
- [ ] `ecosistema`: vincular, copiar, sincronizar, traspasar en los dos sentidos, controlar, copiar un archivo, y cortes de red.
- [ ] Vídeos de todos los recorridos de [videos.md](videos.md), en Mac e iPhone.
- [ ] Informe de una página: qué falló, con enlace al registro. Sin suponer causas.

## D3. Analizar los vídeos · Astra alto, sesión nueva

Encargo y plantilla en [videos.md](videos.md). Entrega `informe-video.md` al Orquestador.

## D4. Clasificar · Orquestador

- [ ] Cruza el informe con memoria, bloqueos, cierres y registros del mismo minuto.
- [ ] Cada hallazgo recibe causa demostrada o «por investigar», gravedad, autor y prueba que lo fijará.
- [ ] Un hallazgo que contradiga a iOS se resuelve como iOS. Uno que critique el diseño aprobado se registra como opinión.

| Gravedad | Ejemplos | ¿Bloquea? |
|---|---|---|
| Alta | Cierre, bloqueo, fuga, pérdida de datos, función que no funciona, contenido ilegible | Sí |
| Media | Salto visible, elemento cortado o fuera de lugar, estado equivocado, texto incorrecto | Sí |
| Baja | Diferencia pequeña de separación o ritmo | No, pero se corrige si no arriesga nada |

## D5. Corregir · autor de cada pieza

- [ ] Todos los hallazgos de un autor van juntos en un encargo.
- [ ] Los fallos se corrigen con una prueba que falla antes y pasa después.
- [ ] Fugas, bloqueos y cierres: Sonnet los reproduce primero. Sin reproducción no hay arreglo a ciegas; se añade medición y se repite.
- [ ] Un fallo de código compartido se corrige en iOS y Mac a la vez.

## D6. Revisión profunda · Opus alto

Dos encargos separados, los dos de solo lectura.

**Código:** contrato, seguridad del enlace, migración, tres equipos, reglas iguales a iOS, pérdida de datos y aislamiento de actores.

**Estabilidad:** sigue [estabilidad.md](estabilidad.md) archivo por archivo:

1. Quién crea, retiene y cierra cada recurso.
2. Qué se ejecuta en el hilo principal y cuánto puede tardar con 5000 canciones.
3. Qué pasa si se cancela, se cierra o se corta en cada `await`.
4. Qué crece sin tope.
5. Qué entrada externa puede provocar un cierre.

Entrega hallazgos con archivo, línea, situación concreta y consecuencia. Vuelven a D5.

## D7. Repetir

- [ ] Se repite solo lo afectado durante las correcciones.
- [ ] Al terminar, **una** ejecución completa sobre el commit candidato, con vídeos nuevos y Astra viéndolos enteros.
- [ ] `sesion-larga` de 2 h sobre ese mismo commit.
- [ ] Si `dev` avanzó, se integra aquí una vez y se repite la ejecución completa.

El ciclo sigue hasta cumplir el criterio. Si la misma causa resiste tres intentos, el Orquestador detiene ese punto, conserva la evidencia y lo cuenta al dueño con las opciones; el resto continúa.

## Terminado

Los criterios del [plan maestro](../2026-12-25-macos-1.0.0-beta.md#cuándo-está-terminado), salvo los de E.
