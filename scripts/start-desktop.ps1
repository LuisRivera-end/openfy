$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$executable = Join-Path $projectRoot 'desktop\Openfy.Windows\bin\Release\net10.0-windows10.0.26100.0\win-x64\Openfy.exe'
if (-not (Test-Path -LiteralPath $executable)) { throw 'Primero ejecuta .\scripts\setup-desktop.ps1' }
if (Test-Path -LiteralPath (Join-Path $projectRoot '.openfy.pid')) { & (Join-Path $PSScriptRoot 'stop.ps1') }
. (Join-Path $PSScriptRoot 'resolve-node.ps1')
Push-Location $projectRoot
try {
  & $openfyNode scripts/build-recap-player.mjs desktop/Openfy.Windows/Assets/RecapPlayer
  if ($LASTEXITCODE -ne 0) { throw 'Falló la compilación del reproductor de Tu resumen.' }
  & $openfyNode scripts/build-scenes-player.mjs (Join-Path (Split-Path -Parent $executable) 'Assets\ScenesPlayer')
  if ($LASTEXITCODE -ne 0) { throw 'Falló la compilación del estudio de escenas.' }
  & $openfyNode scripts/build-social.mjs (Join-Path (Split-Path -Parent $executable) 'Assets\Social')
  if ($LASTEXITCODE -ne 0) { throw 'Falló la compilación de Amigos.' }
} finally { Pop-Location }
Start-Process -FilePath $executable -ArgumentList @('--workspace', "`"$projectRoot`"") -WindowStyle Hidden
Write-Host 'Abriendo Openfy nativo. Cerrar la ventana lo mantiene en la bandeja; Salir detiene también el servidor del iPhone.'
