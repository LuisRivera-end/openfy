# Emuladores Android para agentes

> **Categoría:** Plataforma · Android | **Tipo:** Guía operativa para agentes | **Estado:** Vigente | **Entorno:** `D:\SDK`, `scripts/test-android.ps1`

Guía para que cualquier agente (Claude Code, Codex, Antigravity/Gemini u otro) arranque, use y apague los emuladores Android instalados en esta máquina sin intervención del usuario. Comprobado el 22/11/2026: los tres AVD arrancan desde un agente, incluso dos a la vez y sin ventana.

**Regla general:** antes de escribir «el emulador no se conectó», ejecuta el [diagnóstico](#diagnóstico-paso-a-paso) completo e informa del paso exacto que falló y de su salida. «No se pudo» sin evidencia no es un resultado válido.

## Inventario

| Elemento | Ruta / valor |
| --- | --- |
| SDK | `D:\SDK` (también en `android/local.properties`, `sdk.dir`). No hay `ANDROID_HOME` global: defínelo en cada sesión. |
| adb | `D:\SDK\platform-tools\adb.exe` (1.0.41, 37.0.1) |
| emulator | `D:\SDK\emulator\emulator.exe` (37.2.13) |
| avdmanager / sdkmanager | `D:\SDK\cmdline-tools\openfy\bin\*.bat` (no está en `latest\`) |
| JDK | `D:\Android\jbr` (`JAVA_HOME`; lo necesitan Gradle y `avdmanager`) |
| AVD (índices `.ini`) | `%USERPROFILE%\.android\avd\` |
| Aceleración | WHPX (Windows Hypervisor Platform), comprobado con `emulator -accel-check` |

| Nombre AVD (`-avd`) | API | Imagen | Perfil | Carpeta de datos | Puerto habitual |
| --- | --- | --- | --- | --- | --- |
| `Openfy_API29` | 29 (Android 10) | `google_apis/x86_64`, sin Play Store, GPU desactivada | Pixel 2, 1080×1920 | `E:\openfy\output\android-avd\Openfy_API29.avd` | 5554 |
| `Medium_Phone_API_37.0` | 37 | `google_apis_playstore/x86_64` | Medium Phone, 1080×2400 | `%USERPROFILE%\.android\avd\Medium_Phone.avd` | 5556 |
| `Pixel_7_Pro` | 37 | `google_apis_playstore/x86_64` | Pixel 7 Pro, 1440×3120 | `%USERPROFILE%\.android\avd\Pixel_7_Pro.avd` | 5558 |

- El nombre que acepta `-avd` es el del archivo `.ini`, no el de la carpeta: es `Medium_Phone_API_37.0`, no `Medium_Phone`. Lista los nombres reales con `emulator -list-avds`.
- `Openfy_API29` vive dentro de `output/`. Aunque `output/` se considera regenerable, **no borres `output/android-avd/`**: es el único AVD de API 29 (el `minSdk` de la app).
- Las imágenes de sistema instaladas son solo `android-29/google_apis/x86_64` y `android-37.0/google_apis_playstore/x86_64`. Otra versión requiere `sdkmanager` (descarga: pide permiso al usuario).

Los puertos son una convención, no algo fijo. El número de serie de adb siempre es `emulator-<puerto>`. Usa puertos pares entre 5554 y 5584 y asígnalos explícitamente con `-port` para que el número de serie sea predecible.

## Preparar la sesión

PowerShell:

```powershell
$env:ANDROID_HOME = 'D:\SDK'
$env:ANDROID_SDK_ROOT = 'D:\SDK'
$env:JAVA_HOME = 'D:\Android\jbr'
$env:Path = "D:\SDK\platform-tools;D:\SDK\emulator;D:\SDK\cmdline-tools\openfy\bin;$env:Path"
$adb = 'D:\SDK\platform-tools\adb.exe'
$emu = 'D:\SDK\emulator\emulator.exe'
```

Git Bash (Claude Code, Antigravity):

```bash
export ANDROID_HOME=/d/SDK ANDROID_SDK_ROOT=/d/SDK JAVA_HOME=/d/Android/jbr
export PATH="/d/SDK/platform-tools:/d/SDK/emulator:$PATH"
```

Las variables solo duran lo que dura el proceso del shell. Si la herramienta del agente abre un shell nuevo en cada comando, usa siempre las rutas absolutas en lugar de depender de `PATH`.

## Arrancar un emulador

El emulador **debe lanzarse desacoplado** del comando del agente. Si se ejecuta en primer plano (`emulator -avd X` a secas), el comando no termina nunca, la herramienta lo corta por tiempo y al cortarlo mata el emulador. Esa es la causa más probable de «no se conectó en esta sesión».

PowerShell (recomendado):

```powershell
# Con ventana (para que el usuario lo vea)
Start-Process $emu -ArgumentList '-avd','Pixel_7_Pro','-port','5558','-no-snapshot-save','-no-boot-anim' -WindowStyle Minimized

# Sin ventana (pruebas automáticas; las capturas siguen funcionando)
Start-Process $emu -ArgumentList '-avd','Openfy_API29','-port','5554','-no-window','-no-audio','-no-snapshot-save','-no-boot-anim' -WindowStyle Hidden
```

Git Bash:

```bash
nohup /d/SDK/emulator/emulator.exe -avd Pixel_7_Pro -port 5558 -no-snapshot-save -no-boot-anim >/dev/null 2>&1 &
```

Si la herramienta tiene un modo de ejecución en segundo plano (`run_in_background` en Claude Code), también vale, siempre que el proceso no quede ligado a un comando que la herramienta vaya a matar.

Opciones útiles:

| Opción | Para qué |
| --- | --- |
| `-no-snapshot-save` | No sobrescribe el snapshot de arranque rápido al cerrar. Úsala siempre en pruebas. |
| `-no-snapshot-load` | Arranque en frío (tras un cuelgue o un snapshot corrupto). |
| `-wipe-data` | Restablece el dispositivo de fábrica. Borra lo instalado y la configuración: pide permiso antes. |
| `-no-window` / `-no-audio` | Sin interfaz / sin audio (pruebas automáticas; no para pruebas de reproducción). |
| `-gpu swiftshader_indirect` | Renderizado por software si la GPU del host falla o el agente corre sin sesión gráfica. |
| `-read-only` | Permite una segunda instancia del mismo AVD (no guarda cambios). |

## Esperar a que esté listo

`adb devices` muestra `device` antes de que Android termine de arrancar. Espera a `sys.boot_completed=1`:

**No uses `adb wait-for-device` sin límite.** No tiene tiempo de espera: si el emulador murió o nunca apareció, se queda bloqueado para siempre y el límite del bucle nunca llega a aplicarse. Pregunta por el estado dentro del mismo bucle con límite, y comprueba que el proceso `qemu-system*` sigue vivo:

```powershell
$serial = 'emulator-5558'
$sw = [Diagnostics.Stopwatch]::StartNew()
$b = ''
do {
  $state = ((& $adb -s $serial get-state 2>$null) -join '').Trim()
  if ($state -eq 'device') {
    $b = ((& $adb -s $serial shell getprop sys.boot_completed 2>$null) -join '').Trim()
    if ($b -eq '1') { break }
  }
  if ($sw.Elapsed.TotalSeconds -gt 20 -and -not (Get-Process qemu-system* -ErrorAction SilentlyContinue)) {
    throw "El emulador terminó antes de arrancar ($serial). Ver diagnóstico, paso 5."
  }
  Start-Sleep 3
} while ($sw.Elapsed.TotalSeconds -lt 300)
"state=$state boot_completed=$b tras $([int]$sw.Elapsed.TotalSeconds)s"
& $adb -s $serial emu avd name          # confirma qué AVD es
& $adb -s $serial shell getprop ro.build.version.sdk
```

```bash
for i in $(seq 100); do
  [ "$(adb -s emulator-5558 shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = "1" ] && break
  sleep 3
done
```

Tiempos medidos: unos 12 s con snapshot y algo más en frío o con dos emuladores a la vez; un arranque en frío normal no pasa de 2 minutos. Si a los 3 minutos no ha terminado, no sigas esperando: ve al diagnóstico.

## Usarlo con Openfy

- Instrumentadas: `.\scripts\test-android.ps1 -Serial emulator-5554` (ya define `ANDROID_HOME` y `JAVA_HOME`). Repítelo por cada API que haya que validar (29 y 37).
- Instalar a mano: `& $adb -s $serial install -r android\app\build\outputs\apk\debug\app-debug.apk` (paquete `app.openfy.android.debug`).
- Abrir la app: `& $adb -s $serial shell monkey -p app.openfy.android.debug -c android.intent.category.LAUNCHER 1`.
- Servidor de sincronización de pruebas: `scripts/android-sync-host.ts` es HTTPS con su propia identidad autofirmada (biblioteca aislada en `output/android-sync/state`) y escucha en el puerto 4438. Al arrancar imprime `ANDROID_SYNC_HOST_READY port=… serviceId=… pin=… secret=…`. Las rutas `/test/*` exigen la cabecera `X-Openfy-Test-Secret` (el secreto también está en `output/android-sync/secret.txt`). Arráncalo con `npx vite-node scripts/android-sync-host.ts` usando el Node privado. Enlázalo con `& $adb -s $serial reverse tcp:4438 tcp:4438` y ejecuta `.\scripts\test-android.ps1 -Serial $serial -SyncHost 127.0.0.1:4438 -SyncSecret <secreto>` (o `am instrument -e class app.openfy.android.SyncSmokeTest -e syncHost 127.0.0.1:4438 -e syncSecret <secreto>`). Nunca apuntes un emulador a la biblioteca personal: usa una biblioteca aislada (`OPENFY_DATA_DIR` temporal), como el resto de pruebas.
- Logs: `& $adb -s $serial logcat -d -v time *:W` (con `-d` vuelca y termina; sin él, el comando no acaba).
- Siempre pasa `-s <serial>` si hay más de un dispositivo; sin él adb falla con «more than one device/emulator».

### Capturas de pantalla

En **Windows PowerShell 5.1 no redirijas binarios** (`adb exec-out screencap -p > a.png` produce un PNG corrupto, re-codificado como texto). Usa:

```powershell
& $adb -s $serial shell screencap -p /data/local/tmp/openfy-shot.png
& $adb -s $serial pull /data/local/tmp/openfy-shot.png output\android-shots\shot.png
& $adb -s $serial shell rm /data/local/tmp/openfy-shot.png
```

En Git Bash la redirección sí es segura: `adb -s emulator-5558 exec-out screencap -p > shot.png`.

**Nunca guardes capturas en `/sdcard` (ni en `Pictures`):** MediaStore las indexa como fotos recientes y contaminan cualquier selector de fotos del sistema (p. ej. al probar la imagen de reposo del fondo animado en Ajustes → Fondo animado): la propia captura del selector aparece primera y desplaza las miniaturas entre que la miras y tocas, así que acabas importando tu captura en lugar de la foto buscada. `/data/local/tmp/` no se indexa y `adb pull` lee de ahí sin problema. Los volcados `uiautomator dump` a `/sdcard/*.xml` no contaminan (no son imágenes). Antes de tocar una miniatura de un selector, confirma su aspecto en la captura más reciente y, si algo pudo indexarse entretanto, vuelve a capturar.

Luego revisa la imagen con la visión del propio agente. Una validación visual sin captura no cuenta como hecha.

### Interacción

```powershell
& $adb -s $serial shell input tap 540 1200
& $adb -s $serial shell input swipe 540 1800 540 600 300
& $adb -s $serial shell input text 'hola'
& $adb -s $serial shell input keyevent KEYCODE_BACK
& $adb -s $serial shell uiautomator dump /sdcard/ui.xml; & $adb -s $serial pull /sdcard/ui.xml output\android-shots\ui.xml
```

Las coordenadas son píxeles físicos del perfil (tabla de inventario). `uiautomator dump` da los límites de cada vista para no adivinar.

## Apagar

```powershell
& $adb -s $serial emu kill
```

Apaga solo los emuladores que arrancaste tú. Si el usuario ya tenía uno abierto al empezar (míralo con `adb devices` antes de lanzar nada), reutilízalo y déjalo encendido.

## Diagnóstico paso a paso

Ejecuta en orden y copia la salida en el informe:

1. **Herramientas:** `Test-Path D:\SDK\emulator\emulator.exe, D:\SDK\platform-tools\adb.exe`. Si `D:` no existe o no es accesible, el agente está en un sandbox sin esa unidad: dilo así.
2. **AVD visibles:** `& $emu -list-avds` debe listar los tres. Si no aparece ninguno, el agente usa otro perfil de usuario u otro `HOME`: fija `$env:ANDROID_AVD_HOME = "$env:USERPROFILE\.android\avd"` (o `C:\Users\<usuario>\.android\avd` en Bash) y repite.
3. **Aceleración:** `& $emu -accel-check` debe decir `WHPX ... is installed and usable`. Si no, el sandbox no permite el hipervisor; el emulador x86_64 no arrancará ahí.
4. **Servidor adb:** `& $adb kill-server; & $adb start-server; & $adb devices -l`. Varias versiones de adb (Android Studio, Antigravity, scrcpy) se pelean por el puerto 5037; usa siempre `D:\SDK\platform-tools\adb.exe`.
5. **Proceso vivo:** tras lanzarlo, `Get-Process qemu-system* -ErrorAction SilentlyContinue`. Si no existe, lanza en primer plano unos segundos para leer el error: `& $emu -avd Pixel_7_Pro -port 5558 -verbose 2>&1 | Select-Object -First 80` (luego ciérralo).
6. **Estado del dispositivo:**
   - `offline`: aún arrancando, o adb de otra versión. Espera o repite el paso 4.
   - `unauthorized`: no debería pasar en emuladores; borra `%USERPROFILE%\.android\adbkey*` solo con permiso del usuario.
   - No aparece: puerto ocupado por otro emulador; usa otro `-port`.
7. **Bloqueo de AVD** («another emulator instance is running» / `multiinstance.lock`): comprueba primero si de verdad hay un `qemu-system*` vivo con ese AVD. Si lo hay, conéctate a él en vez de lanzar otro (`-read-only` si necesitas una segunda instancia). Si no hay ningún proceso, el `.lock` es residual y se puede borrar.
8. **Arranque colgado** (sin `boot_completed` en 5 min): `emu kill` y relanza con `-no-snapshot-load`. Si sigue, `-gpu swiftshader_indirect`.

### Antigravity y otros entornos aislados

- Ejecuta los comandos desde el shell del propio entorno (Bash) con rutas absolutas a `D:\SDK`; no des por hecho que hereda `PATH` o `ANDROID_HOME`.
- Lanza el emulador desacoplado (`Start-Process` o `nohup … &`) y espera en un comando aparte. Un emulador lanzado en primer plano muere cuando la herramienta corta el comando.
- Si el entorno corre con otro usuario o sin acceso a `C:\Users\<usuario>\.android`, el paso 2 lo mostrará: define `ANDROID_AVD_HOME`.
- Si el sandbox bloquea el hipervisor (paso 3) o la unidad `D:` (paso 1), no lo puede resolver el agente: informa del paso y de la salida exacta.

## Crear otro AVD

Solo si el usuario lo pide (crea estado persistente y, si falta la imagen, descarga). Con las imágenes ya instaladas:

```powershell
$env:JAVA_HOME = 'D:\Android\jbr'; $env:ANDROID_HOME = 'D:\SDK'
& D:\SDK\cmdline-tools\openfy\bin\avdmanager.bat create avd -n Openfy_API37_Small -k 'system-images;android-37.0;google_apis_playstore;x86_64' -d pixel_5
```

Añádelo después a la tabla de inventario de esta guía.
