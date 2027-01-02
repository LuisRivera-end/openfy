# Compares resource use of isolated Openfy instances, visible and hidden. Takes about a minute.
# Needs a library created beforehand (-Seed). Never pass the personal library.
param([Parameter(Mandatory)][string]$Executable, [Parameter(Mandatory)][string]$Seed, [Parameter(Mandatory)][string]$Report,
  [string[]]$Scenarios = @('idle','playback'), [int]$Seconds = 12, [int]$FirstPort = 4401, [string]$Workspace = '', [string]$Settings = '{"effects":true,"transparency":"on"}')
$ErrorActionPreference = 'Stop'
Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices;
public static class Footprint {
  [StructLayout(LayoutKind.Sequential)] public struct Memory { public uint Size, Faults; public UIntPtr PeakWs, Ws, A, B, C, D, Pagefile, PeakPagefile, PrivateUsage, PrivateWs; public ulong Shared; }
  [DllImport("kernel32.dll")] static extern bool K32GetProcessMemoryInfo(IntPtr p, ref Memory m, uint size);
  [DllImport("kernel32.dll")] static extern bool QueryProcessCycleTime(IntPtr p, out ulong cycles);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
  delegate bool Each(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] static extern bool EnumWindows(Each e, IntPtr l);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr h, System.Text.StringBuilder s, int n);
  public static Memory Read(IntPtr p) { var m = new Memory(); m.Size = (uint)Marshal.SizeOf(typeof(Memory)); if (!K32GetProcessMemoryInfo(p, ref m, m.Size)) throw new System.ComponentModel.Win32Exception(); return m; }
  public static ulong Cycles(IntPtr p) { ulong c; QueryProcessCycleTime(p, out c); return c; }
  public static int Hide(uint pid) { int n = 0; EnumWindows((h, l) => { uint o; GetWindowThreadProcessId(h, out o); var s = new System.Text.StringBuilder(80); GetClassName(h, s, 80); if (o == pid && IsWindowVisible(h) && s.ToString() == "WinUIDesktopWin32WindowClass") { ShowWindow(h, 0); n++; } return true; }, IntPtr.Zero); return n; }
}
'@
$work = Join-Path ([IO.Path]::GetTempPath()) ('openfy-footprint-' + [Guid]::NewGuid().ToString('N'))
$rows = [Collections.Generic.List[object]]::new(); $runs = @(); $index = 0
function Measure-Phase([string]$Phase) {
  $start = @{}; foreach ($run in $runs) { foreach ($p in $run.Processes) { $start[$p.Id] = @([Footprint]::Cycles($p.Handle), $p.TotalProcessorTime.TotalMilliseconds) } }
  $clock = [Diagnostics.Stopwatch]::StartNew(); $samples = @{}
  while ($clock.Elapsed.TotalSeconds -lt $Seconds) { Start-Sleep 1; foreach ($run in $runs) { foreach ($p in $run.Processes) { $samples[$p.Id] = @($samples[$p.Id]) + ,([Footprint]::Read($p.Handle)) } } }
  $elapsed = $clock.Elapsed.TotalSeconds
  $gpu = @{}; $load = @{}
  foreach ($c in (Get-Counter '\GPU Process Memory(*)\Dedicated Usage','\GPU Engine(*)\Utilization Percentage' -ErrorAction SilentlyContinue).CounterSamples) {
    if ($c.Path -match 'pid_(\d+)_') { $id = [int]$Matches[1]; if ($c.Path -match 'dedicated') { $gpu[$id] += $c.CookedValue } else { $load[$id] += $c.CookedValue } }
  }
  foreach ($run in $runs) { foreach ($p in $run.Processes) {
    $p.Refresh(); $all = @($samples[$p.Id] | Where-Object { $_ })
    $middle = { param($name) $v = @($all | ForEach-Object { [double]$_.$name.ToUInt64() } | Sort-Object); [Math]::Round($v[[int][Math]::Floor($v.Count / 2)] / 1MB, 1) }
    $rows.Add([pscustomobject]@{ scenario=$run.Scenario; phase=$Phase; process=$p.Name; privateWsMiB=(& $middle 'PrivateWs'); wsMiB=(& $middle 'Ws'); commitMiB=(& $middle 'PrivateUsage')
      cpuPct=[Math]::Round(($p.TotalProcessorTime.TotalMilliseconds - $start[$p.Id][1]) / $elapsed / 10, 2); mcyclesPerSec=[Math]::Round(([Footprint]::Cycles($p.Handle) - $start[$p.Id][0]) / $elapsed / 1e6, 1); gpuMiB=[Math]::Round($gpu[$p.Id] / 1MB, 1); gpuPct=[Math]::Round($load[$p.Id], 1); threads=$p.Threads.Count })
  } }
}
try {
  foreach ($scenario in $Scenarios) {
    $root = Join-Path $work $scenario; $state = Join-Path $root 'state'; $data = Join-Path $root 'data'
    New-Item -ItemType Directory -Force $state | Out-Null
    Copy-Item -LiteralPath $Seed -Destination $data -Recurse
    Remove-Item -LiteralPath (Join-Path $data '.openfy-library.lock') -ErrorAction SilentlyContinue
    [IO.File]::WriteAllText((Join-Path $state 'settings.json'), $Settings)
    $arguments = @('--state-dir',"`"$state`"",'--data-dir',"`"$data`"",'--port',($FirstPort + $index++),'--benchmark-mode',$scenario)
    if ($Workspace) { $arguments = @('--workspace',"`"$Workspace`"") + $arguments }
    $runs += [pscustomobject]@{ Scenario=$scenario; State=$state; App=(Start-Process $Executable -ArgumentList $arguments -PassThru); Processes=@() }
  }
  foreach ($run in $runs) {
    $ready = Join-Path $run.State 'benchmark-ready.json'; $clock = [Diagnostics.Stopwatch]::StartNew()
    while (-not (Test-Path -LiteralPath $ready)) { if ($run.App.HasExited -or $clock.Elapsed.TotalSeconds -gt 25) { throw "No inició $($run.Scenario)" }; Start-Sleep -Milliseconds 100 }
    Start-Sleep -Milliseconds 200; $info = Get-Content -LiteralPath $ready -Raw | ConvertFrom-Json
    $run.Processes = @((Get-Process -Id $run.App.Id), (Get-Process -Id $info.node))
  }
  Start-Sleep 5; Measure-Phase 'visible'
  foreach ($run in $runs) { if ([Footprint]::Hide([uint32]$run.App.Id) -eq 0) { throw "No se encontró la ventana de $($run.Scenario)" } }
  Start-Sleep 14; Measure-Phase 'hidden'
  $rows | ConvertTo-Json | Set-Content -LiteralPath $Report -Encoding utf8
  $rows | Format-Table -AutoSize | Out-String -Width 200
} finally {
  foreach ($run in $runs) { if (-not $run.App.HasExited) { $q = Start-Process $Executable -ArgumentList @('--state-dir',"`"$($run.State)`"",'--shutdown') -PassThru; [void]$q.WaitForExit(5000) } }
  foreach ($run in $runs) { if (-not $run.App.WaitForExit(10000)) { Stop-Process -Id $run.App.Id -Force } }
  Start-Sleep -Milliseconds 500; Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
