# CI only: starts the installed app (simulated keyboard), waits until its main
# window is titled "Tecla", the shell's log shows the core's state line and the screen is painted
# (at least 16 colours), and saves a screenshot of the desktop. These are signs, not a check of the
# content: the loading or the error screen would pass too, so look at the screenshot.
#   ci-screenshot-windows.ps1 -App <tecla.exe> -Out <screenshot.png> -Log <copy of the app log>
# Exit codes: 0 = screenshot taken once those signs were there, or the runner has no desktop to
# capture (explained in the log); 1 = the signs never all appeared.
param(
  [Parameter(Mandatory)] [string] $App,
  [Parameter(Mandatory)] [string] $Out,
  [Parameter(Mandatory)] [string] $Log,
  [ValidateSet("1", "blade-rgb")] [string] $Demo = "1"
)
$env:TECLA_DEMO = $Demo
$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Windows.Forms

$session = [System.Diagnostics.Process]::GetCurrentProcess().SessionId
$interactive = [Environment]::UserInteractive
$bounds = [System.Windows.Forms.SystemInformation]::VirtualScreen
Write-Output "session $session, UserInteractive=$interactive, screen $($bounds.Width)x$($bounds.Height)"

# Saves the screen to $path; returns the number of distinct colours (sampled every 4 px), or -1 if
# the screen cannot be captured.
function Save-Screen([string] $path) {
  try {
    $bmp = New-Object System.Drawing.Bitmap $bounds.Width, $bounds.Height
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.CopyFromScreen($bounds.Left, $bounds.Top, 0, 0, $bmp.Size)
    $g.Dispose()
    $seen = New-Object 'System.Collections.Generic.HashSet[int]'
    for ($y = 0; $y -lt $bmp.Height; $y += 4) {
      for ($x = 0; $x -lt $bmp.Width; $x += 4) { [void]$seen.Add($bmp.GetPixel($x, $y).ToArgb()) }
    }
    $bmp.Save($path, [System.Drawing.Imaging.ImageFormat]::Png)
    $bmp.Dispose()
    return $seen.Count
  } catch {
    Write-Host "screen capture failed: $($_.Exception.Message)"
    return -1
  }
}

# tauri-plugin-log writes to %LOCALAPPDATA%\<identifier>\logs.
$logDir = Join-Path $env:LOCALAPPDATA "local.tecla.Tecla\logs"
function Get-AppLog {
  if (Test-Path $logDir) {
    Get-ChildItem $logDir -Filter *.log | ForEach-Object { Get-Content -Raw -Encoding UTF8 $_.FullName }
  }
}

$prior = (Get-AppLog | Out-String).Length
$proc = Start-Process -FilePath $App -PassThru
$ready = $false
$n = 0
for ($i = 1; $i -le 60; $i++) {
  Start-Sleep -Seconds 1
  if ($proc.HasExited) { Write-Output "the app exited after ${i}s (code $($proc.ExitCode))"; break }
  $proc.Refresh()
  if ($proc.MainWindowTitle -ne "Tecla") { continue }
  $current = Get-AppLog | Out-String
  if ($current.Length -le $prior -or $current.Substring($prior) -notmatch "núcleo → state") { continue }
  $n = Save-Screen "$env:RUNNER_TEMP\tecla-probe.png"
  if ($n -lt 0) {
    # One retry before concluding the desktop cannot be captured.
    Start-Sleep -Seconds 2
    $n = Save-Screen "$env:RUNNER_TEMP\tecla-probe.png"
  }
  Write-Output "after ${i}s: window titled 'Tecla', state line seen in the log, $n colours on screen"
  if ($n -lt 0) {
    Write-Output "::warning::this runner has no desktop that can be captured: no screenshot"
    break
  }
  if ($n -ge 16) { $ready = $true; break }
}
$captureFailed = ($n -lt 0)
if ($ready) {
  Start-Sleep -Seconds 2
  $n = Save-Screen $Out
  Write-Output "screenshot saved ($n colours)"
}
Get-Process -Name tecla, tecla-core -ErrorAction SilentlyContinue | Stop-Process -Force
Start-Sleep -Seconds 1
$text = Get-AppLog
Set-Content -Path $Log -Value $text -Encoding UTF8
Write-Output "--- app log"
Write-Output $text
if ($ready -or $captureFailed) { exit 0 }
Write-Output "::error::never saw all of: a window titled 'Tecla', the state line in the log, a painted screen"
[void](Save-Screen $Out)
exit 1
