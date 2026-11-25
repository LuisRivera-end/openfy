# Iniciar Openfy con Windows

> **Categoría:** Plataforma · Windows | **Tipo:** Funcionalidad y ciclo de vida | **Estado:** Vigente | **Código:** `desktop/Openfy.Windows/Services/StartupEntry.cs`, `desktop/Openfy.Core/LaunchAtLogin.cs`

La aplicación instalada puede abrirse sola al iniciar sesión, igual que Discord, mostrando la pantalla de apertura y luego la ventana principal para que la biblioteca y el servidor del iPhone estén disponibles desde el inicio. Se activa en **Ajustes › Aplicación para Windows › Abrir al iniciar sesión**. Está desactivado de forma predeterminada.

## Cómo funciona

- El interruptor escribe el valor `Openfy` en `HKCU\Software\Microsoft\Windows\CurrentVersion\Run` con `"%LOCALAPPDATA%\Openfy\installer\Openfy.Setup.exe" --launch --background`. Es el mismo lanzador que el acceso directo del menú Inicio: recupera una actualización interrumpida y abre `Openfy.exe` con el perfil guardado (estado, biblioteca y puerto), así que la instancia de inicio de sesión es la misma que abre el acceso directo. No requiere permisos de administrador ni crea tareas programadas.
- El registro es la única fuente de verdad; no se guarda en `settings.json`. Si el inicio se desactiva desde el Administrador de tareas o desde **Configuración › Aplicaciones › Inicio**, Windows lo marca en `Explorer\StartupApproved\Run` (primer byte impar) sin borrar la entrada. El interruptor aparece apagado y Ajustes lo indica. Volver a activarlo desde Openfy escribe el valor de «habilitado» (`02` seguido de ceros).
- Cada inicio de la aplicación instalada corrige una entrada existente que apunte a otro ejecutable. Nunca crea una entrada que el usuario no activó ni cambia su aprobación.
- El desinstalador borra ambos valores. Solo se registra la instalación personal (`%LOCALAPPDATA%\Programs\Openfy`): nunca la copia del espacio de trabajo (`--workspace`), una instalación de pruebas (`OPENFY_INSTALL_TEST_ROOT`) ni las comprobaciones (`--startup-check`, `--smoke-test`…). En ellas el interruptor está desactivado con el aviso «Disponible en la aplicación instalada».
- Ajustes vuelve a leer el registro cada vez que la ventana recupera el foco, por si se cambió desde el Administrador de tareas.

## Arranque al iniciar sesión

Con `--background`:

- Se muestra la ventana de apertura con el logo mientras se prepara el backend y la biblioteca, y al terminar se revela la ventana principal igual que en un arranque manual (como en Discord). El backend, la sesión del reproductor, la bandeja, los controles multimedia y Discord se inician como siempre.
- El minirreproductor, el widget y las Novedades pendientes se muestran una vez que la ventana principal está visible y cargada (`FirstShownAsync`).
- Si Windows retrasa la entrada y el usuario ya abrió Openfy, la instancia de `--background` sale sin mostrar nada ni reactivar una ventana ya minimizada en la bandeja.
- Si la apertura falla, aparece la pantalla habitual con **Reintentar** y **Salir**.
- Abrir Openfy desde el menú Inicio o el icono de la bandeja mientras aún carga activa la pantalla de apertura existente; una vez abierto, muestra la ventana principal.

## Linux

El paquete de Linux es solo el servidor. `openfy install-service` lo instala como servicio de usuario de systemd (`WantedBy=default.target`, `enable --now`), que arranca al iniciar sesión; con `loginctl enable-linger "$USER"` arranca también al encender el equipo sin sesión. Ver [linux.md](../linux/linux.md).

## Diagnóstico

El registro de sesión nativo anota `startup.window` con resultado `revealed` (y destino `sign-in` cuando arrancó con `--background`), y `startup.entry` con `enabled`, `disabled`, `repaired` o `failed`.
