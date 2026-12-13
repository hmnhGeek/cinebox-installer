<#
.SYNOPSIS
  Tests the CineBox setup wizard's install, update and uninstall logic.

.DESCRIPTION
  Everything happens in a throwaway sandbox under %TEMP%: its own install
  folder, Start Menu and Desktop folders, library-data folder and Windows
  Apps & features registry key. The real %LOCALAPPDATA%\CineBox, real
  shortcuts and the real "CineBox" uninstall entry are never used.

  It also proves the safety rules: setup refuses to write into a folder
  that holds someone's files (a stand-in "movies" folder), uninstall never
  touches that folder, keeps library data by default, and removes only the
  files it installed.
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory)][string]$SetupDir,   # folder with setup.ps1, CineBox.zip, version.txt
  [string]$Version = "1.0.0"
)

$ErrorActionPreference = "Stop"
$id = [guid]::NewGuid().ToString("N").Substring(0, 8)
$sb = Join-Path $env:TEMP "cinebox-installer-test-$id"
$regName = "CineBoxInstallerTest-$id"
$regPath = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\$regName"

$installDir = Join-Path $sb "apps\CineBox"
$startMenu = Join-Path $sb "startmenu"
$desktop = Join-Path $sb "desktop"
$dataDir = Join-Path $sb "libdata"
$media = Join-Path $sb "My Movies"
$setup = Join-Path $SetupDir "setup.ps1"

$results = New-Object System.Collections.ArrayList
function Check([string]$name, [bool]$ok) {
  [void]$results.Add(@($name, $ok))
  if ($ok) { Write-Host "  PASS  $name" -ForegroundColor Green } else { Write-Host "  FAIL  $name" -ForegroundColor Red }
}

# Runs the wizard silently with sandbox paths and returns its exit code.
function Run-Setup([string]$script, [string[]]$extra) {
  $a = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "`"$script`"", "-Silent",
         "-RegistryName", $regName, "-StartMenuDir", "`"$startMenu`"", "-DesktopDir", "`"$desktop`"", "-DataDir", "`"$dataDir`"") + $extra
  $p = Start-Process powershell.exe -ArgumentList $a -Wait -PassThru -WindowStyle Hidden
  return $p.ExitCode
}

$started = $null
$saved = @{}
try {
  New-Item -ItemType Directory -Force -Path $sb, $media | Out-Null
  Set-Content (Join-Path $media "Some Movie (2020).mkv") "pretend video bytes"
  $mediaBefore = (Get-FileHash (Join-Path $media "Some Movie (2020).mkv")).Hash

  # --- safety: refuses folders that are not ours --------------------------------
  $code = Run-Setup $setup @("-InstallDir", "`"$media`"", "-NoLaunch")
  Check "Refuses to install into a folder that holds other files" ($code -eq 1)
  Check "...and leaves those files untouched" ((Test-Path (Join-Path $media "Some Movie (2020).mkv")) -and ((Get-FileHash (Join-Path $media "Some Movie (2020).mkv")).Hash -eq $mediaBefore) -and (@(Get-ChildItem $media).Count -eq 1))
  $code = Run-Setup $setup @("-InstallDir", "`"$env:USERPROFILE`"", "-NoLaunch")
  Check "Refuses a personal/system folder (user profile)" ($code -eq 1)
  $code = Run-Setup $setup @("-InstallDir", "`"$dataDir\inside`"", "-NoLaunch")
  Check "Refuses a folder inside the library-data folder" ($code -eq 1)

  # --- fresh install -----------------------------------------------------------
  $code = Run-Setup $setup @("-InstallDir", "`"$installDir`"", "-NoLaunch")
  Check "Fresh install succeeds" ($code -eq 0)
  Check "CineBox.exe, runtime and app were installed" ((Test-Path "$installDir\CineBox.exe") -and (Test-Path "$installDir\runtime") -and (Test-Path "$installDir\app\ui\index.html"))
  Check "Install marker written" (Test-Path "$installDir\.cinebox-install")
  Check "Start Menu shortcut created" (Test-Path "$startMenu\CineBox.lnk")
  Check "Desktop shortcut created" (Test-Path "$desktop\CineBox.lnk")
  $reg = if (Test-Path $regPath) { Get-ItemProperty $regPath } else { $null }
  Check "Apps & features entry registered" ($reg -and $reg.DisplayName -eq "CineBox" -and $reg.InstallLocation -eq $installDir -and $reg.UninstallString -like "*-Uninstall*")
  Check "Uninstaller copy kept inside the install" (Test-Path "$installDir\uninstall\setup.ps1")
  Check "No library data was created by installing" (-not (Test-Path "$dataDir\data"))
  Check "Network access is on by default for a new install" ((Get-Content "$dataDir\settings.properties" -ErrorAction SilentlyContinue) -contains "allowLan=true")
  $code = Run-Setup $setup @("-InstallDir", "`"$installDir`"", "-NoLaunch", "-LocalOnly")
  $sb0 = [IO.File]::ReadAllBytes("$dataDir\settings.properties")
  Check "The settings file has no byte-order mark (Java would misread the key)" ($sb0[0] -eq [byte][char]'a')
  Check "-LocalOnly turns network access off" ($code -eq 0 -and (Get-Content "$dataDir\settings.properties") -contains "allowLan=false")

  # --- the installed app runs (and stays running for the update test) -----------
  foreach ($n in "CINEBOX_DATA_DIR", "CINEBOX_NO_BROWSER", "CINEBOX_DB_PATH") { $saved[$n] = [Environment]::GetEnvironmentVariable($n) }
  $env:CINEBOX_DATA_DIR = $dataDir; $env:CINEBOX_NO_BROWSER = "1"; Remove-Item Env:\CINEBOX_DB_PATH -ErrorAction SilentlyContinue
  $started = Start-Process "$installDir\CineBox.exe" -PassThru
  $portFile = Join-Path $dataDir "instance.port"
  $deadline = (Get-Date).AddSeconds(120)
  while (-not (Test-Path $portFile) -and -not $started.HasExited -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 500 }
  $apiOk = $false
  if (Test-Path $portFile) {
    $port = (Get-Content $portFile).Trim()
    try { $apiOk = ((Invoke-WebRequest "http://127.0.0.1:$port/api/v1/collections" -UseBasicParsing -TimeoutSec 20).StatusCode -eq 200) } catch { }
  }
  Check "The installed app starts and serves its API" $apiOk
  Check "...and created its fresh database in the data folder" (Test-Path "$dataDir\data\cinebox.db")
  $dbSizeBefore = if (Test-Path "$dataDir\data\cinebox.db") { (Get-Item "$dataDir\data\cinebox.db").Length } else { -1 }

  # --- update while it is running -----------------------------------------------
  $code = Run-Setup $setup @("-InstallDir", "`"$installDir`"", "-NoLaunch")
  Check "Update over a running install succeeds (it closes the app)" ($code -eq 0)
  Check "...the running app was stopped" ($started.HasExited)
  Check "...the library data was kept" ((Test-Path "$dataDir\data\cinebox.db") -and ((Get-Item "$dataDir\data\cinebox.db").Length -ge $dbSizeBefore))
  Check "...the network-access choice was kept (silent update)" ((Get-Content "$dataDir\settings.properties") -contains "allowLan=false")
  Check "...and the app is still installed" ((Test-Path "$installDir\CineBox.exe") -and (Test-Path $regPath))

  # --- uninstall (data kept) ----------------------------------------------------
  Set-Content "$installDir\my-notes.txt" "not part of CineBox"
  $code = Run-Setup "$installDir\uninstall\setup.ps1" @("-Uninstall")
  Check "Uninstall (from the installed copy) succeeds" ($code -eq 0)
  Check "Program files removed" (-not (Test-Path "$installDir\CineBox.exe") -and -not (Test-Path "$installDir\app") -and -not (Test-Path "$installDir\runtime") -and -not (Test-Path "$installDir\uninstall"))
  Check "A file that is not CineBox's was left alone (folder kept)" ((Test-Path "$installDir\my-notes.txt"))
  Check "Shortcuts removed" (-not (Test-Path "$startMenu\CineBox.lnk") -and -not (Test-Path "$desktop\CineBox.lnk"))
  Check "Apps & features entry removed" (-not (Test-Path $regPath))
  Check "Library data KEPT by default" (Test-Path "$dataDir\data\cinebox.db")
  Check "Movie folder untouched" ((Get-FileHash (Join-Path $media "Some Movie (2020).mkv")).Hash -eq $mediaBefore)
  Remove-Item "$installDir\my-notes.txt" -Force; Remove-Item $installDir -Force -ErrorAction SilentlyContinue

  # --- reinstall keeps the data; uninstall with data deletion -------------------
  $code = Run-Setup $setup @("-InstallDir", "`"$installDir`"", "-NoLaunch", "-NoDesktopShortcut")
  Check "Reinstall succeeds and picks the kept data back up" ($code -eq 0 -and (Test-Path "$dataDir\data\cinebox.db"))
  Check "-NoDesktopShortcut is honoured" (-not (Test-Path "$desktop\CineBox.lnk"))
  $code = Run-Setup $setup @("-InstallDir", "`"$installDir`"", "-NoLaunch", "-NoDesktopShortcut", "-AllowLan")
  Check "-AllowLan turns network access on" ($code -eq 0 -and (Get-Content "$dataDir\settings.properties") -contains "allowLan=true")
  $code = Run-Setup "$installDir\uninstall\setup.ps1" @("-Uninstall", "-DeleteData")
  Check "Uninstall with 'delete my data' succeeds" ($code -eq 0)
  Check "Library data deleted only when asked" (-not (Test-Path $dataDir))
  Check "Install folder gone when nothing else was in it" (-not (Test-Path $installDir))
  Check "Movie folder still untouched" ((Get-FileHash (Join-Path $media "Some Movie (2020).mkv")).Hash -eq $mediaBefore)
}
finally {
  foreach ($n in $saved.Keys) { [Environment]::SetEnvironmentVariable($n, $saved[$n]) }
  if ($started -and -not $started.HasExited) { Stop-Process -Id $started.Id -Force -ErrorAction SilentlyContinue; [void]$started.WaitForExit(15000) }
  if (Test-Path $regPath) { Remove-Item $regPath -Recurse -Force -ErrorAction SilentlyContinue }
  # Only the sandbox this script created.
  if ($sb -like "$env:TEMP\cinebox-installer-test-*") {
    for ($i = 0; $i -lt 10 -and (Test-Path $sb); $i++) {
      try { Remove-Item -LiteralPath $sb -Recurse -Force -ErrorAction Stop } catch { Start-Sleep -Seconds 1 }
    }
  }
}

$failed = @($results | Where-Object { -not $_[1] }).Count
Write-Host ""
if ($failed -gt 0) { Write-Host "$failed installer check(s) failed. Log: $env:TEMP\cinebox-setup.log" -ForegroundColor Red; exit 1 }
Write-Host "All $($results.Count) installer checks passed." -ForegroundColor Green
exit 0
