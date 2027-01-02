# Openfy para macOS 1.0.0 beta · reglas y encargos

> **Plan maestro:** [`../2026-12-25-macos-1.0.0-beta.md`](../2026-12-25-macos-1.0.0-beta.md) | **Diseños:** [Mac](../../specs/2026-12-25-macos-nativo-design.md) · [Openfy Link](../../specs/2026-12-25-openfy-link-design.md)

| Archivo | Para qué |
|---|---|
| [matriz.md](matriz.md) | Todas las funciones y todos los archivos de iOS, con su destino y prueba |
| [contratos.md](contratos.md) | Interfaces congeladas y quién escribe cada archivo |
| [bloque-a.md](bloque-a.md) | Base, requisitos y comprobación de herramientas |
| [bloque-b.md](bloque-b.md) | Motor en Mac, diario, pruebas y mockups |
| [bloque-c1.md](bloque-c1.md) | Ventana, páginas y Ajustes |
| [bloque-c2.md](bloque-c2.md) | Reproductor, Big Picture, Escenas y Recap |
| [bloque-c3.md](bloque-c3.md) | Menús, atajos, minirreproductor, Discord y actualizaciones |
| [bloque-c4.md](bloque-c4.md) | Openfy Link en la Mac |
| [bloque-c5.md](bloque-c5.md) | Openfy Link en el iPhone |
| [bloque-d.md](bloque-d.md) | Integración, vídeos, estabilidad y corrección |
| [bloque-e.md](bloque-e.md) | Versión, paquetes y documentación |
| [estabilidad.md](estabilidad.md) | Fugas, tirones y cierres |
| [videos.md](videos.md) | Recorridos y análisis de Astra |
| [macos-validation.md](../../../platforms/macos/macos-validation.md) | Guion para probar en una Mac real |

## Modelos

| Papel | Modelo | Cómo se lanza |
|---|---|---|
| Orquestador, integración, commits | Opus 5.6, esfuerzo bajo | Sesión principal |
| Revisión profunda y auditoría de estabilidad | Opus 5.6, esfuerzo alto | `Agent`, `model: opus`, `effort: high` |
| Lógica nativa | GPT 6.3 Astra, medio o alto según el encargo | `codex exec` |
| Análisis de vídeo | GPT 6.3 Astra alto, sesión nueva | `codex exec` |
| Interfaz y diseño | Gemini Neon alto | `agy` |
| Depuración, CI y pruebas | Sonnet 5.6, esfuerzo medio | `Agent`, `model: sonnet`, `effort: medium` |
| Información | Muse Ember 1.1 MAX; si no está disponible, Sonnet 5.6 bajo | OpenCode; `Agent`, `model: sonnet`, `effort: low` |

No se usan otros modelos.

```bash
# Astra
CODEX="$(powershell.exe -NoProfile -Command "(Get-AppxPackage OpenAI.Codex).InstallLocation" | tr -d '\r')/app/resources/codex.exe"
"$CODEX" exec -m gpt-6.3-astra -c model_reasoning_effort="high" --sandbox workspace-write \
  -c sandbox_workspace_write.network_access=true -C <worktree> -o <salida.md> "$(cat encargo.md)" < /dev/null > run.log 2>&1

# Neon
agy -p "$(cat encargo.md)" --model gemini-4-neon-high --mode accept-edits --add-dir <worktree> --print-timeout 3600s < /dev/null > run.log 2>&1

# Muse
B=$(ls -d /c/Users/lelie/AppData/Roaming/ai.opencode.desktop/cli/*-x64/opencode-cli.exe | tail -1)
cd <worktree> && "$B" run -m "opencode/muse-ember-1.1-free#max" "$(cat encargo.md)" < /dev/null > run.log 2>&1
```

## Cuota agotada

Se aplica a **todos** los modelos, también a Muse. «No disponible» no es lo mismo que «sin cuota»: el secundario de Muse solo entra si el modelo no existe o no responde.

1. No se lanza ningún encargo nuevo. Los que están en marcha terminan.
2. El Orquestador guarda en `output/macos-1.0/estado.md`: bloque, encargos hechos, en curso y pendientes, ramas, commits, archivos sin terminar y el comando exacto para continuar.
3. Avisa al dueño: qué modelo, qué quedó a medias y cuándo vuelve la cuota si se conoce.
4. Al volver, relee `estado.md`, comprueba cada árbol de trabajo y continúa en el mismo punto.

**No se cambia de modelo.** Un fallo de red o un modelo lento no es falta de cuota: se reintenta una vez.

## Reglas comunes

Se pegan al principio de cada encargo.

1. **Lee primero** los dos diseños, `contratos.md`, tu bloque y las filas de `matriz.md` que te tocan. Después lee el archivo de iOS que sustituyes, **entero**.
2. **Una duda se resuelve en el código:** iOS, después Android, después Windows. No preguntes al dueño ni dejes `TODO`. Si inventas una regla, está mal.
3. **Escribe solo tus archivos.** Si necesitas otro, dilo en el mensaje final.
4. **Sin git.** Nada de commits, ramas, push ni índice.
5. **iOS no cambia** salvo donde el diseño lo dice. En archivos compartidos, todo lo de Mac va dentro de `#if os(macOS)` o en `Platform/`.
6. `#available(iOS 26, *)` siempre se cumple en Mac. Escribe `#available(iOS 26, macOS 26, *)` y comprueba que la rama anterior existe.
7. **Swift no compila en Windows.** Revisa a mano imports, firmas, opcionales y aislamiento de actores. La CI compila después de cada entrega.
8. **Estabilidad:** cumple las reglas de `estabilidad.md`. En el mensaje final indica quién posee y cierra cada tarea, observador, temporizador, reproductor, `WKWebView` y conexión que hayas creado.
9. **Textos** en español con tuteo y en inglés, entregados en `strings-<bloque>.json`. Código y comentarios en inglés. UTF-8 sin mojibake.
10. **Colores y radios** solo desde `openfyColors` y `ThemeTokens`. Nada fijo en el código.
11. **Privacidad:** nunca la biblioteca del dueño. Datos de prueba sintéticos. Los registros no llevan títulos, enlaces, tokens ni direcciones.
12. **Interfaz:** aplica `ios-design`, `ui-taste`, `frontend-design` y `accessibility-review`, adaptadas a escritorio.
13. **Mensaje final:** archivos, filas de la matriz cubiertas con su prueba, filas sin cubrir y por qué, objeciones, y recursos con su cierre.

Cada encargo se guarda en `output/macos-1.0/encargos/<bloque>.md` con su registro.

## Ramas

```text
codex/macos-1.0            integración; solo el Orquestador
codex/macos-1.0-b1 … -b5   bloque B
codex/macos-1.0-c1 … -c5   bloque C
codex/macos-1.0-ci-<n>     subidas para GitHub Actions
```

Un worktree por bloque en `E:/openfy-macos/<bloque>`. El Orquestador los crea desde `codex/macos-1.0` y elimina **solo los que creó**, después de integrar y comprobar que no tienen cambios.

La orden de arranque autoriza commits y subidas a ramas `codex/macos-1.0*`. **No** autoriza subir a `dev` o `main`, abrir el PR, crear etiquetas ni publicar. Eso se pide al final.

## Máquina del dueño

- Las pruebas locales usan `OPENFY_DATA_DIR`, `--data-dir` y `--state-dir` aislados.
- No se detiene la app instalada de Windows ni procesos ajenos.
- Como máximo una compilación pesada local a la vez. Lo de Apple va a GitHub.
- Lo generado va a `output/macos-1.0/`.
