# Probar Openfy en un iPhone real desde Windows

Esta guía cubre la app nativa instalada directamente en el iPhone. Para la PWA en Safari consulta [la validación web](../web-pwa/iphone-validation.md). Para compilar la IPA y ejecutar XCTest en simulador sigue [las instrucciones del proyecto](../../../AGENTS.md) y [el flujo de iOS](../../../.github/workflows/ios.yml). La prueba por USB complementa esas comprobaciones.

## Ejecutar la prueba de conexión

En el PC de desarrollo hay un entorno local de Appium en `%LOCALAPPDATA%\Openfy\ios-automation`. Los scripts, los paquetes y las IPA están fuera del repositorio. Clonar Openfy en otro equipo no instala ese entorno.

1. Conecta un único iPhone por USB, desbloquéalo y mantén abierto el acceso al equipo de confianza. Debe tener el modo desarrollador activo y las apps Openfy y WebDriverAgent (WDA) instaladas y firmadas. El lanzador inicia WDA en segundo plano.
2. Comprueba que existe el lanzador y ejecútalo desde PowerShell 7. La prueba trae Openfy al primer plano y lo deja abierto.
3. Si Windows muestra el aviso de administrador para Node, el usuario debe revisarlo y autorizarlo. Solo el ayudante del túnel requiere elevación. El desbloqueo, la confianza del equipo y la autenticación de Apple corresponden al usuario.

```powershell
$qa = Join-Path $env:LOCALAPPDATA 'Openfy\ios-automation'
$launcher = Join-Path $qa 'Probar-Openfy.ps1'
if (!(Test-Path -LiteralPath $launcher -PathType Leaf)) { throw 'Falta el lanzador local de Appium.' }
pwsh -NoProfile -File $launcher
if ($LASTEXITCODE -ne 0) { throw 'Falló la prueba de conexión al iPhone.' }
```

**Resultado esperado.** El lanzador muestra la versión de iOS y el número de compilación de Openfy, confirma que la app está en primer plano, cuenta los botones accesibles y cierra la sesión. Comprueba que la compilación coincide con la IPA que quieres evaluar. La firma con Sideloadly puede cambiar los identificadores de las apps. El lanzador los consulta en cada ejecución.

**Referencia del 19 de diciembre de 2026.** Pasaron tres sesiones con iOS 27.2.1 y Openfy `1797715997`. Cada una detectó 78 botones. Basta con detectar al menos uno. Se verificaron el cierre de WDA y la liberación de los tres puertos tras una ejecución desde cero. El número de botones puede variar por pantalla y versión.

## Qué automatiza el entorno local

| Archivo local | Función |
|---|---|
| `Probar-Openfy.ps1` | Usa el Node privado indicado por `E:\openfy\.openfy-runtime.json`, coordina las etapas y cierra el túnel que creó. Si encuentra un túnel compatible, lo reutiliza y lo deja abierto. |
| `phone.mjs` y `check.mjs` | Comprueban USB, modo desarrollador y una sola instalación de cada app. |
| `tunnel.mjs` | Crea el túnel RemoteXPC con WinTun. El registro local usa el puerto 42314. El ayudante se cierra al recibir `stop-tunnel.flag` o al alcanzar 45 minutos. |
| `mount.mjs` | Comprueba los servicios de XCTest. Si faltan, usa `pymobiledevice3` en `.venv` para montar la imagen de desarrollo. Tras reiniciar el iPhone puede necesitar internet para que Apple personalice la imagen. |
| `smoke.mjs` | Inicia Appium en `127.0.0.1:4723`, usa WDA preinstalado en el puerto 8100 y consulta la interfaz de Openfy con XCUITest. Conserva los datos de la app y cierra la sesión y el servidor temporal. |

La configuración probada usó Node 22.22.3, Appium 4.1.0, XCUITest 13.11.1, RemoteXPC 6.2.6, WDA 17.3.2 y pymobiledevice3 11.78.1. Para recuperar el entorno consulta su `README.md`, `package-lock.json` y `requirements.lock`, junto con las guías de Appium para [Windows](https://appium.github.io/appium-xcuitest-driver/latest/guides/non-macos-hosts/) y [WDA preinstalado](https://appium.github.io/appium-xcuitest-driver/latest/guides/run-preinstalled-wda/).

## Probar una IPA o un recorrido nuevo

- **Instalación.** Instalar o actualizar la IPA de Openfy es un paso aparte. Verifica el commit de GitHub Actions y el número de compilación esperado antes de comparar resultados. Si la versión instalada difiere, identifica el resultado con la versión real y repite tras instalar la correcta.
- **Interacción.** El lanzador básico solo comprueba la conexión y la accesibilidad. Para automatizar un recorrido, usa la sesión dentro de `run()` en `smoke.mjs` antes del cierre, conserva la limpieza en `finally` y comprueba la pantalla activa. Evita ejecutar dos sesiones simultáneas.
- **Audio.** Si la compilación ofrece **Ajustes → Acerca de → Prueba de YouTube**, la serie de canciones requiere un recorrido adicional. Respeta la reproducción en curso. Registra el orden, la versión, los tiempos y los fallos observados en el informe. Abrir Openfy y contar botones no prueba la reproducción, el rendimiento, la grabación de vídeo ni el funcionamiento con la pantalla bloqueada. Para esas pruebas consulta [el protocolo físico](ios-validation.md).
- **Privacidad.** Mantén los servicios en la interfaz local. Excluye de los informes públicos el UDID, las credenciales, los datos de emparejamiento, las URL firmadas y el contenido de la biblioteca personal.

## Si falla una etapa

| Síntoma | Comprobación |
|---|---|
| Falta el lanzador o el Node privado | Comprueba el perfil de Windows, la carpeta local y la ruta del repositorio que usa el lanzador. Distingue un entorno ausente de un fallo del teléfono. |
| `check.mjs` falla | Revisa el cable, el servicio Apple Mobile Device, el desbloqueo, la confianza del equipo y las dos instalaciones. Si caducó WDA, vuelve a firmar la IPA local `WDA-17.3.2-iphone.ipa` con Sideloadly conservando el complemento `.xctest`. El [paquete oficial para iPhone](https://github.com/appium/appium-ios/releases/tag/appium-webdriveragent%4017.3.2) se llama `WebDriverAgentRunner-Runner.zip`. |
| El túnel o la imagen no están disponibles | Comprueba el aviso de Windows, el registro en 42314 y los servicios de desarrollo que muestra `mount.mjs`. El modo desarrollador y la imagen montada son comprobaciones distintas. |
| Otro proceso ocupa un puerto | Consulta `Get-NetTCPConnection -LocalPort 4723,8100,42314 -State Listen -ErrorAction SilentlyContinue` e identifica al propietario. Respeta las sesiones ajenas. |
| Falla el control de la ventana de Sideloadly | Prueba el lanzador si las apps ya están instaladas. La automatización de Windows y el acceso al iPhone por Appium son independientes. |

Al entregar resultados, indica qué comando se ejecutó, qué compilación estaba instalada, qué acciones se verificaron y en qué etapa se detuvo la prueba si hubo un fallo. Incluye solo el error relevante sin identificadores personales.
