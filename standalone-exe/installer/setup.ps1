<#
.SYNOPSIS
  CineBox setup wizard: install, update and uninstall.

.DESCRIPTION
  Runs from the self-extracting CineBox-Setup-<version>.exe, and again from
  Windows "Apps & features" (a copy is kept in <install>\uninstall\).

  Installs per user (no administrator rights): by default into
  %LOCALAPPDATA%\Programs\CineBox, with a Start Menu shortcut, an optional
  Desktop shortcut and an Apps & features entry.

  SAFETY, in plain terms
  * Media is never touched. CineBox never copies or moves your movies or
    photos, and this script never looks at the folders your collections point
    to. (While running, CineBox saves small photo thumbnails in a hidden
    ".cinebox-thumbs" folder beside your photos, and hover previews beside your
    movies; the originals are never changed.)
  * The install folder is only ever written to if it is empty or already a
    CineBox install (marked by .cinebox-install). That stops anyone choosing
    a folder that holds their own files.
  * Uninstall removes exactly the files this installer put there (never a
    recursive delete of the install folder), and removes the folder itself
    only if it is then empty.
  * Library data (database, actor profiles, settings, logs) lives in
    %LOCALAPPDATA%\CineBox and is KEPT on uninstall unless you tick the box
    to delete it. Updating never touches it.

  Parameters other than -Uninstall exist for silent use and for tests:
  -Silent, -InstallDir, -NoDesktopShortcut, -NoLaunch, -DeleteData,
  -AllowLan / -LocalOnly (let other devices on the network open CineBox, or
  not; silent default: allow on a new install, keep the choice on an update),
  -DataDir, -RegistryName, -StartMenuDir, -DesktopDir, -PayloadZip.
  Exit codes: 0 done, 1 error, 2 cancelled.
#>
[CmdletBinding()]
param(
  [switch]$Uninstall,
  [switch]$Silent,
  [string]$InstallDir = "",
  [switch]$NoDesktopShortcut,
  [switch]$NoLaunch,
  [switch]$DeleteData,
  [switch]$AllowLan,
  [switch]$LocalOnly,
  [string]$DataDir = "",
  [string]$RegistryName = "CineBox",
  [string]$StartMenuDir = "",
  [string]$DesktopDir = "",
  [string]$PayloadZip = "",
  [switch]$Relaunched
)

$ErrorActionPreference = "Stop"

$ScriptPath = $MyInvocation.MyCommand.Path
$ScriptDir = Split-Path $ScriptPath -Parent
$AppName = "CineBox"
$MarkerName = ".cinebox-install"
$RegPath = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\$RegistryName"

if (-not $DataDir)      { $DataDir = Join-Path $env:LOCALAPPDATA "CineBox" }
if (-not $StartMenuDir) { $StartMenuDir = [Environment]::GetFolderPath("Programs") }
if (-not $DesktopDir)   { $DesktopDir = [Environment]::GetFolderPath("DesktopDirectory") }
if (-not $PayloadZip)   { $PayloadZip = Join-Path $ScriptDir "CineBox.zip" }
$DefaultInstallDir = Join-Path $env:LOCALAPPDATA "Programs\CineBox"

$NewVersion = "1.0.0"
$versionFile = Join-Path $ScriptDir "version.txt"
if (Test-Path $versionFile) { $NewVersion = (Get-Content $versionFile -Raw).Trim() }

$LogFile = Join-Path $env:TEMP "cinebox-setup.log"
function Log([string]$text) {
  try { Add-Content -Path $LogFile -Value ("{0:s}  {1}" -f (Get-Date), $text) } catch { }
}
Log "---- start (uninstall=$Uninstall silent=$Silent registry=$RegistryName) from $ScriptPath"

# Loaded even for silent runs: the colour table below uses System.Drawing.
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
if (-not $Silent) { [System.Windows.Forms.Application]::EnableVisualStyles() }

# ====================================================================
# Small helpers
# ====================================================================

function Say([string]$text, [string]$title = "CineBox", [string]$icon = "Information") {
  Log "say: $text"
  if ($Silent) { Write-Host $text; return }
  [void][System.Windows.Forms.MessageBox]::Show($text, $title, "OK", $icon)
}

function Ask-YesNo([string]$text, [string]$title = "CineBox") {
  if ($Silent) { return $true }
  return ([System.Windows.Forms.MessageBox]::Show($text, $title, "YesNo", "Question") -eq "Yes")
}

function Full([string]$path) { return [IO.Path]::GetFullPath($path).TrimEnd('\') }

# Network access is stored in <data folder>\settings.properties as
# allowLan=true|false, which the launcher reads at start. Only this one file
# is written here; the database and profiles are never touched.
$SettingsFile = Join-Path $DataDir "settings.properties"

# $true / $false, or $null when nothing has been chosen yet.
function Get-LanSetting {
  if (-not (Test-Path -LiteralPath $SettingsFile)) { return $null }
  foreach ($line in (Get-Content -LiteralPath $SettingsFile -ErrorAction SilentlyContinue)) {
    if ($line -match '^\s*allowLan\s*=\s*(\w+)\s*$') { return ($Matches[1] -ieq "true") }
  }
  return $null
}

function Set-LanSetting([bool]$allow) {
  New-Item -ItemType Directory -Force -Path $DataDir | Out-Null
  $kept = @()
  if (Test-Path -LiteralPath $SettingsFile) {
    $kept = @(Get-Content -LiteralPath $SettingsFile | Where-Object { $_ -notmatch '^\s*allowLan\s*=' })
  }
  $value = if ($allow) { "true" } else { "false" }
  # ASCII: Windows PowerShell's "UTF8" adds a byte-order mark that Java would read as part of the key.
  Set-Content -LiteralPath $SettingsFile -Value (@($kept) + "allowLan=$value") -Encoding ASCII
  Log "allowLan=$value"
}

function Is-Inside([string]$child, [string]$parent) {
  $c = (Full $child) + '\'
  $p = (Full $parent) + '\'
  return $c.StartsWith($p, [StringComparison]::OrdinalIgnoreCase)
}

function Read-Marker([string]$dir) {
  $file = Join-Path $dir $MarkerName
  if (-not (Test-Path -LiteralPath $file)) { return $null }
  try { return (Get-Content -LiteralPath $file -Raw | ConvertFrom-Json) } catch { return $null }
}

# The install folder recorded by Windows (or by where this script lives).
function Get-InstalledDir {
  $parent = Split-Path $ScriptDir -Parent
  if ((Split-Path $ScriptDir -Leaf) -eq "uninstall" -and (Test-Path -LiteralPath (Join-Path $parent $MarkerName))) {
    return $parent
  }
  if (Test-Path $RegPath) {
    $loc = (Get-ItemProperty $RegPath -ErrorAction SilentlyContinue).InstallLocation
    if ($loc -and (Test-Path -LiteralPath (Join-Path $loc $MarkerName))) { return $loc }
  }
  return $null
}

# A folder we may write into: new, empty, or already a CineBox install.
function Test-TargetFolder([string]$dir) {
  if ([string]::IsNullOrWhiteSpace($dir)) { return "Please choose an install folder." }
  try { $full = Full $dir } catch { return "That folder path isn't valid." }
  if (-not [IO.Path]::IsPathRooted($full)) { return "Please choose a full folder path, such as C:\Apps\CineBox." }
  if ($full -eq (Full ([IO.Path]::GetPathRoot($full)))) { return "Please choose a folder, not a whole drive." }

  $protected = @($env:USERPROFILE, $env:LOCALAPPDATA, $env:APPDATA, $env:SystemRoot, $env:ProgramFiles,
                 ${env:ProgramFiles(x86)}, $env:ProgramData, ([Environment]::GetFolderPath("Desktop")),
                 ([Environment]::GetFolderPath("MyDocuments")), ([Environment]::GetFolderPath("MyVideos"))) |
               Where-Object { $_ }
  foreach ($p in $protected) {
    if ($full -ieq (Full $p)) { return "That is a system or personal folder. Choose a dedicated folder such as $DefaultInstallDir." }
  }
  if ((Is-Inside $full $DataDir) -or (Is-Inside $DataDir $full)) {
    return "The install folder can't overlap CineBox's library-data folder ($DataDir)."
  }

  if (Test-Path -LiteralPath $full) {
    if (-not (Test-Path -LiteralPath $full -PathType Container)) { return "That path is a file, not a folder." }
    $hasItems = [bool](Get-ChildItem -LiteralPath $full -Force -ErrorAction SilentlyContinue | Select-Object -First 1)
    if ($hasItems -and -not (Test-Path -LiteralPath (Join-Path $full $MarkerName))) {
      return "That folder isn't empty and wasn't created by CineBox, so setup won't write into it. Choose a new or empty folder, for example $DefaultInstallDir."
    }
  }
  return $null
}

function Get-RunningApps([string]$dir) {
  $prefix = (Full $dir) + '\'
  return @(Get-Process -Name CineBox -ErrorAction SilentlyContinue | Where-Object {
    try { $_.Path -and $_.Path.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase) } catch { $false }
  })
}

function Stop-RunningApps([string]$dir) {
  $running = Get-RunningApps $dir
  if ($running.Count -eq 0) { return $true }
  if (-not (Ask-YesNo "CineBox is running and has to be closed first.`n`nClose it now? (Your library is safe; nothing is lost.)")) { return $false }
  foreach ($proc in $running) {
    Log "stopping CineBox pid $($proc.Id)"
    Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue
    [void]$proc.WaitForExit(15000)
  }
  Start-Sleep -Milliseconds 600   # let Windows release the files
  return ((Get-RunningApps $dir).Count -eq 0)
}

function New-Shortcut([string]$lnk, [string]$target, [string]$workDir, [string]$icon = "") {
  $shell = New-Object -ComObject WScript.Shell
  $s = $shell.CreateShortcut($lnk)
  $s.TargetPath = $target
  $s.WorkingDirectory = $workDir
  # A dedicated .ico file: Windows caches icons by path, so an exe reinstalled
  # over an older one can keep showing its old icon on the desktop.
  if ($icon -and (Test-Path -LiteralPath $icon)) { $s.IconLocation = "$icon,0" } else { $s.IconLocation = "$target,0" }
  $s.Description = "CineBox - your personal cinematic video library"
  $s.Save()
}

# Tells Explorer to drop its cached icons so new shortcuts show the right one now.
function Refresh-IconCache {
  try {
    Add-Type -Namespace CineBoxSetup -Name Shell -MemberDefinition '[System.Runtime.InteropServices.DllImport("shell32.dll")] public static extern void SHChangeNotify(int eventId, uint flags, System.IntPtr item1, System.IntPtr item2);' -ErrorAction Stop
    [CineBoxSetup.Shell]::SHChangeNotify(0x08000000, 0, [IntPtr]::Zero, [IntPtr]::Zero)   # SHCNE_ASSOCCHANGED
  } catch { Log "icon cache refresh skipped: $($_.Exception.Message)" }
}

function Get-ShortcutTarget([string]$lnk) {
  try { return (New-Object -ComObject WScript.Shell).CreateShortcut($lnk).TargetPath } catch { return $null }
}

# Exactly what the installer puts in the install folder. Nothing else.
function Remove-OwnedFiles([string]$dir) {
  foreach ($name in "CineBox.exe", "app", "runtime", "uninstall", $MarkerName) {
    $p = Join-Path $dir $name
    if (Test-Path -LiteralPath $p) {
      for ($i = 0; $i -lt 8; $i++) {
        try { Remove-Item -LiteralPath $p -Recurse -Force -ErrorAction Stop; break }
        catch { if ($i -eq 7) { throw }; Start-Sleep -Milliseconds 700 }
      }
    }
  }
  # The folder itself only if nothing else is inside it (never recursive).
  if ((Test-Path -LiteralPath $dir) -and -not (Get-ChildItem -LiteralPath $dir -Force -ErrorAction SilentlyContinue | Select-Object -First 1)) {
    Remove-Item -LiteralPath $dir -Force -ErrorAction SilentlyContinue
  }
}

# ====================================================================
# Install / update
# ====================================================================

function Install-App([string]$dir, [bool]$desktop, [scriptblock]$pump) {
  $problem = Test-TargetFolder $dir
  if ($problem) { throw $problem }
  if (-not (Test-Path -LiteralPath $PayloadZip)) { throw "The installer package (CineBox.zip) is missing." }
  $dir = Full $dir

  if (-not (Stop-RunningApps $dir)) { throw "Setup was cancelled because CineBox is still running." }

  New-Item -ItemType Directory -Force -Path $dir | Out-Null
  Remove-OwnedFiles $dir            # an older install, if any (data is elsewhere)
  New-Item -ItemType Directory -Force -Path $dir | Out-Null

  $tar = Join-Path $env:SystemRoot "System32\tar.exe"
  $p = Start-Process -FilePath $tar -WindowStyle Hidden -PassThru `
        -ArgumentList @("-xf", "`"$PayloadZip`"", "-C", "`"$dir`"", "--strip-components=1")
  while (-not $p.HasExited) { & $pump; Start-Sleep -Milliseconds 60 }
  if ($p.ExitCode -ne 0 -or -not (Test-Path -LiteralPath (Join-Path $dir "CineBox.exe"))) {
    Remove-OwnedFiles $dir
    throw "Copying the CineBox files failed (tar exit code $($p.ExitCode))."
  }

  # Keep a copy of this script so Windows can uninstall without the installer.
  $unDir = Join-Path $dir "uninstall"
  New-Item -ItemType Directory -Force -Path $unDir | Out-Null
  Copy-Item -LiteralPath $ScriptPath -Destination (Join-Path $unDir "setup.ps1") -Force
  Set-Content -LiteralPath (Join-Path $unDir "version.txt") -Value $NewVersion -Encoding ASCII
  foreach ($asset in $BrandFiles) {   # so the uninstaller from Windows Settings is branded too
    $a = Join-Path $ScriptDir $asset
    if (Test-Path -LiteralPath $a) { Copy-Item -LiteralPath $a -Destination (Join-Path $unDir $asset) -Force }
  }

  $exe = Join-Path $dir "CineBox.exe"
  $shortcuts = @()
  New-Item -ItemType Directory -Force -Path $StartMenuDir | Out-Null
  $startLnk = Join-Path $StartMenuDir "CineBox.lnk"
  New-Shortcut $startLnk $exe $dir (Join-Path $unDir "cinebox.ico")
  $shortcuts += $startLnk
  if ($desktop) {
    New-Item -ItemType Directory -Force -Path $DesktopDir | Out-Null
    $deskLnk = Join-Path $DesktopDir "CineBox.lnk"
    New-Shortcut $deskLnk $exe $dir (Join-Path $unDir "cinebox.ico")
    $shortcuts += $deskLnk
  }

  @{ version = $NewVersion; registryName = $RegistryName; shortcuts = $shortcuts; installedUtc = (Get-Date).ToUniversalTime().ToString("s") } |
    ConvertTo-Json | Set-Content -LiteralPath (Join-Path $dir $MarkerName) -Encoding UTF8

  $sizeKb = [int]((Get-ChildItem -LiteralPath $dir -Recurse -File -Force | Measure-Object Length -Sum).Sum / 1KB)
  $uninstallCmd = "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$unDir\setup.ps1`" -Uninstall -RegistryName `"$RegistryName`""
  New-Item -Path $RegPath -Force | Out-Null
  $values = [ordered]@{
    DisplayName = $AppName; DisplayVersion = $NewVersion; Publisher = "CineBox"
    InstallLocation = $dir; DisplayIcon = $exe; UninstallString = $uninstallCmd
    QuietUninstallString = "$uninstallCmd -Silent"
  }
  foreach ($k in $values.Keys) { Set-ItemProperty -Path $RegPath -Name $k -Value $values[$k] -Type String }
  foreach ($k in "NoModify", "NoRepair", "EstimatedSize") {
    $v = if ($k -eq "EstimatedSize") { $sizeKb } else { 1 }
    Set-ItemProperty -Path $RegPath -Name $k -Value $v -Type DWord
  }
  Refresh-IconCache
  Log "installed to $dir"
  return $dir
}

# ====================================================================
# Uninstall
# ====================================================================

function Uninstall-App([string]$dir, [bool]$deleteData) {
  $dir = Full $dir
  $marker = Read-Marker $dir
  if (-not $marker -and -not (Test-Path -LiteralPath (Join-Path $dir $MarkerName))) {
    throw "$dir doesn't look like a CineBox install, so nothing was removed."
  }
  if (-not (Stop-RunningApps $dir)) { throw "Uninstall was cancelled because CineBox is still running." }

  # Shortcuts: only the ones we made, and only if they still point at this install.
  $links = @()
  if ($marker -and $marker.shortcuts) { $links = @($marker.shortcuts) }
  foreach ($lnk in $links) {
    if ((Test-Path -LiteralPath $lnk) -and ((Get-ShortcutTarget $lnk) -ieq (Join-Path $dir "CineBox.exe"))) {
      Remove-Item -LiteralPath $lnk -Force -ErrorAction SilentlyContinue
    }
  }

  Remove-OwnedFiles $dir

  if ($deleteData) {
    Log "deleting library data in $DataDir"
    foreach ($name in "data", "logs", "instance.port", "settings.properties") {
      $p = Join-Path $DataDir $name
      if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Recurse -Force -ErrorAction Stop }
    }
    if ((Test-Path -LiteralPath $DataDir) -and -not (Get-ChildItem -LiteralPath $DataDir -Force | Select-Object -First 1)) {
      Remove-Item -LiteralPath $DataDir -Force -ErrorAction SilentlyContinue
    }
  }

  if (Test-Path $RegPath) { Remove-Item -Path $RegPath -Recurse -Force }
  Log "uninstalled $dir (deleteData=$deleteData)"
}

# ====================================================================
# Wizard UI
# ====================================================================

$Ink = @{
  Bg      = [System.Drawing.Color]::FromArgb(0x14, 0x14, 0x13)
  Surface = [System.Drawing.Color]::FromArgb(0x1C, 0x1B, 0x19)
  Gold    = [System.Drawing.Color]::FromArgb(0xC4, 0xA6, 0x6A)
  Text    = [System.Drawing.Color]::FromArgb(0xF0, 0xEE, 0xE8)
  Muted   = [System.Drawing.Color]::FromArgb(0xA5, 0xA1, 0x97)
  Danger  = [System.Drawing.Color]::FromArgb(0xD9, 0x84, 0x7C)
}

# CineBox's real artwork (icon, wordmark, hero-photo side panel), shipped next
# to this script. Every use is optional so a missing file never breaks setup.
$BrandFiles = "cinebox.ico", "sidebar.png", "mark.png", "wordmark.png"
$SideWidth = 220
$PageHeight = 440

function Load-Image([string]$name) {
  $file = Join-Path $ScriptDir $name
  if (-not (Test-Path -LiteralPath $file)) { return $null }
  try {
    $raw = [System.Drawing.Image]::FromFile($file)
    $copy = New-Object System.Drawing.Bitmap($raw)   # no file lock on the temp folder
    $raw.Dispose(); return $copy
  } catch { return $null }
}

$AppIcon = $null
try {
  $icoFile = Join-Path $ScriptDir "cinebox.ico"
  if (Test-Path -LiteralPath $icoFile) { $AppIcon = New-Object System.Drawing.Icon($icoFile) }
} catch { }

# A wizard window. With $side, a 220px CineBox panel sits on the left and all
# controls are shifted right by it (Add-* helpers read the offset from Tag).
function New-Page([int]$height, [bool]$side = $true) {
  $f = New-Object System.Windows.Forms.Form
  $f.Text = "CineBox Setup"
  $f.StartPosition = "CenterScreen"
  $f.FormBorderStyle = "FixedDialog"
  $f.MaximizeBox = $false; $f.MinimizeBox = $false
  if ($AppIcon) { $f.Icon = $AppIcon }
  $off = if ($side) { $SideWidth } else { 0 }
  $f.Tag = $off
  $f.ClientSize = New-Object System.Drawing.Size((560 + $off), $height)
  $f.BackColor = $Ink.Bg; $f.ForeColor = $Ink.Text
  $f.Font = New-Object System.Drawing.Font("Segoe UI", 9.5)
  if ($side) {
    $img = Load-Image "sidebar.png"
    $pic = New-Object System.Windows.Forms.PictureBox
    $pic.Location = New-Object System.Drawing.Point(0, 0)
    $pic.Size = New-Object System.Drawing.Size($SideWidth, $height)
    $pic.BackColor = $Ink.Bg
    if ($img) { $pic.Image = $img }
    $f.Controls.Add($pic)
  }
  return $f
}

function Add-Text($form, [string]$text, [int]$x, [int]$y, [int]$w, [int]$h, $color, [float]$size = 9.5, [bool]$bold = $false) {
  $l = New-Object System.Windows.Forms.Label
  $l.Text = $text; $l.Location = New-Object System.Drawing.Point(($x + $form.Tag), $y)
  $l.Size = New-Object System.Drawing.Size($w, $h)
  $l.ForeColor = $color; $l.BackColor = [System.Drawing.Color]::Transparent
  $style = if ($bold) { [System.Drawing.FontStyle]::Bold } else { [System.Drawing.FontStyle]::Regular }
  $l.Font = New-Object System.Drawing.Font("Segoe UI", $size, $style)
  $form.Controls.Add($l); return $l
}

function Add-Btn($form, [string]$text, [int]$x, [int]$y, [int]$w, [bool]$primary) {
  $b = New-Object System.Windows.Forms.Button
  $b.Text = $text; $b.Location = New-Object System.Drawing.Point(($x + $form.Tag), $y)
  $b.Size = New-Object System.Drawing.Size($w, 34)
  $b.FlatStyle = "Flat"; $b.Cursor = "Hand"
  $b.FlatAppearance.BorderColor = $Ink.Gold
  if ($primary) { $b.BackColor = $Ink.Gold; $b.ForeColor = $Ink.Bg; $b.Font = New-Object System.Drawing.Font("Segoe UI", 9.5, [System.Drawing.FontStyle]::Bold) }
  else { $b.BackColor = $Ink.Surface; $b.ForeColor = $Ink.Text }
  $form.Controls.Add($b); return $b
}

function Add-Check($form, [string]$text, [int]$x, [int]$y, [int]$w, [bool]$checked) {
  $c = New-Object System.Windows.Forms.CheckBox
  $c.Text = $text; $c.Location = New-Object System.Drawing.Point(($x + $form.Tag), $y)
  $c.Size = New-Object System.Drawing.Size($w, 24)
  $c.Checked = $checked; $c.ForeColor = $Ink.Text; $c.BackColor = [System.Drawing.Color]::Transparent
  $form.Controls.Add($c); return $c
}

function Add-Header($form, [string]$title, [string]$subtitle) {
  [void](Add-Text $form $title 32 26 500 40 $Ink.Gold 20 $true)
  $sub = Add-Text $form $subtitle 34 68 492 22 $Ink.Muted 10
  $sub.AutoEllipsis = $true
  $line = New-Object System.Windows.Forms.Panel
  $line.Location = New-Object System.Drawing.Point((34 + $form.Tag), 98); $line.Size = New-Object System.Drawing.Size(492, 1)
  $line.BackColor = $Ink.Gold
  $form.Controls.Add($line)
}

# Page 1 (fresh machine): choose folder and options.
function Show-InstallPage([string]$initialDir) {
  $f = New-Page $PageHeight
  Add-Header $f "Install CineBox" "Your personal cinematic video library."
  [void](Add-Text $f "Install location" 34 116 300 20 $Ink.Text 9.5 $true)
  $box = New-Object System.Windows.Forms.TextBox
  $box.Text = $initialDir; $box.Location = New-Object System.Drawing.Point((34 + $SideWidth), 140); $box.Size = New-Object System.Drawing.Size(386, 26)
  $box.BackColor = $Ink.Surface; $box.ForeColor = $Ink.Text; $box.BorderStyle = "FixedSingle"
  $f.Controls.Add($box)
  $browse = Add-Btn $f "Browse..." 430 137 96 $false
  $desk = Add-Check $f "Create a desktop shortcut" 34 182 300 $true
  $run = Add-Check $f "Start CineBox when setup finishes" 34 210 320 $true
  $lanBox = Add-Check $f "Let other devices on my network open CineBox (phone, TV, other PCs)" 34 238 492 $true
  [void](Add-Text $f ("Your movies and photos stay exactly where they are: CineBox never copies or moves them, and setup never touches your media folders.`n`nYour library data is kept separately in $DataDir, so updating or removing the app never erases it.`n`nNetwork access has no sign-in: only turn it on for a network you trust.") 34 276 492 100 $Ink.Muted 9)
  $install = Add-Btn $f "Install" 328 388 96 $true
  $cancel = Add-Btn $f "Cancel" 430 388 96 $false
  $state = @{ Result = "cancel" }
  $browse.Add_Click({
    $d = New-Object System.Windows.Forms.FolderBrowserDialog
    $d.Description = "Choose an empty folder for CineBox"
    if ($d.ShowDialog() -eq "OK") { $box.Text = Join-Path $d.SelectedPath "CineBox" }
  })
  $install.Add_Click({
    $problem = Test-TargetFolder $box.Text
    if ($problem) { [void][System.Windows.Forms.MessageBox]::Show($problem, "CineBox Setup", "OK", "Warning"); return }
    $state.Result = "install"; $f.Close()
  })
  $cancel.Add_Click({ $f.Close() })
  $f.AcceptButton = $install; $f.CancelButton = $cancel
  $f.ActiveControl = $install
  [void]$f.ShowDialog()
  return @{ Result = $state.Result; Dir = $box.Text.Trim(); Desktop = $desk.Checked; Launch = $run.Checked; Lan = $lanBox.Checked }
}

# Page 1 (already installed): update, uninstall or cancel.
function Show-ManagePage([string]$dir, [string]$oldVersion) {
  $f = New-Page $PageHeight
  Add-Header $f "CineBox is installed" "Version $oldVersion at $dir"
  [void](Add-Text $f ("Update installs version $NewVersion over the existing one and keeps all your library data.`n`nUninstall removes the app. Your movies are never touched.") 34 118 492 80 $Ink.Muted 9.5)
  $current = Get-LanSetting
  $lanBox = Add-Check $f "Let other devices on my network open CineBox" 34 210 492 ($current -ne $false)
  [void](Add-Text $f "Applies the next time CineBox starts. There is no sign-in, so only use it on a network you trust." 56 238 470 40 $Ink.Muted 9)
  $update = Add-Btn $f "Update to $NewVersion" 190 388 150 $true
  $remove = Add-Btn $f "Uninstall" 348 388 100 $false
  $cancel = Add-Btn $f "Cancel" 456 388 70 $false
  $state = @{ Result = "cancel" }
  $update.Add_Click({ $state.Result = "update"; $f.Close() })
  $remove.Add_Click({ $state.Result = "uninstall"; $f.Close() })
  $cancel.Add_Click({ $f.Close() })
  $f.CancelButton = $cancel
  [void]$f.ShowDialog()
  return @{ Result = $state.Result; Lan = $lanBox.Checked }
}

# Uninstall confirmation, with the data choice (kept by default).
function Show-UninstallPage([string]$dir) {
  $f = New-Page $PageHeight
  Add-Header $f "Uninstall CineBox" "This removes the app from $dir"
  [void](Add-Text $f "Your movies and the folders they live in are never touched." 34 116 492 22 $Ink.Text 9.5 $true)
  [void](Add-Text $f ("Your library data (collections, watch progress, actor profiles, settings and saved keys) is kept in:`n$DataDir`n`nKeep it if you might reinstall later; CineBox will pick up exactly where you left off.") 34 144 492 90 $Ink.Muted 9.5)
  $wipe = Add-Check $f "Also delete my library data (cannot be undone)" 34 246 480 $false
  $wipe.ForeColor = $Ink.Danger
  $go = Add-Btn $f "Uninstall" 328 388 96 $true
  $cancel = Add-Btn $f "Cancel" 430 388 96 $false
  $state = @{ Result = "cancel" }
  $go.Add_Click({
    if ($wipe.Checked) {
      $sure = [System.Windows.Forms.MessageBox]::Show("This permanently deletes your CineBox database, watch progress, actor profiles and settings.`n`nYour movie files are not affected.`n`nDelete the library data?", "CineBox Setup", "YesNo", "Warning")
      if ($sure -ne "Yes") { return }
    }
    $state.Result = "uninstall"; $f.Close()
  })
  $cancel.Add_Click({ $f.Close() })
  $f.CancelButton = $cancel
  [void]$f.ShowDialog()
  return @{ Result = $state.Result; DeleteData = $wipe.Checked }
}

# Small non-modal window with a moving bar; returns a pump scriptblock.
function Show-Working([string]$text) {
  if ($Silent) { return @{ Form = $null; Pump = { } } }
  $f = New-Page 120 $false
  $f.ControlBox = $false
  $markImg = Load-Image "mark.png"
  if ($markImg) {
    $mp = New-Object System.Windows.Forms.PictureBox
    $mp.Image = $markImg; $mp.SizeMode = "Zoom"
    $mp.Location = New-Object System.Drawing.Point(34, 26); $mp.Size = New-Object System.Drawing.Size(48, 48)
    $f.Controls.Add($mp)
  }
  [void](Add-Text $f $text 96 28 440 28 $Ink.Gold 13 $true)
  $bar = New-Object System.Windows.Forms.ProgressBar
  $bar.Style = "Marquee"; $bar.MarqueeAnimationSpeed = 28
  $bar.Location = New-Object System.Drawing.Point(96, 68); $bar.Size = New-Object System.Drawing.Size(430, 14)
  $f.Controls.Add($bar)
  $f.Show(); $f.Refresh()
  return @{ Form = $f; Pump = { [System.Windows.Forms.Application]::DoEvents() } }
}

# ====================================================================
# Main
# ====================================================================

function Invoke-Uninstall-Flow([string]$dir) {
  $deleteData = $DeleteData.IsPresent
  if (-not $Silent) {
    $choice = Show-UninstallPage $dir
    if ($choice.Result -ne "uninstall") { exit 2 }
    $deleteData = [bool]$choice.DeleteData
  }
  $w = Show-Working "Uninstalling CineBox..."
  try { Uninstall-App $dir $deleteData } finally { if ($w.Form) { $w.Form.Close() } }
  $kept = if ($deleteData) { "Your library data was deleted." } else { "Your library data was kept in $DataDir." }
  Say "CineBox was uninstalled.`n`nYour movies were not touched. $kept"
}

try {
  $installedDir = Get-InstalledDir

  if ($Uninstall) {
    if (-not $installedDir) { Say "CineBox doesn't appear to be installed." "CineBox Setup" "Information"; exit 0 }

    # Run from a temporary copy when this script lives inside the folder it is about to remove.
    if (-not $Relaunched -and (Is-Inside $ScriptPath $installedDir)) {
      $tmp = Join-Path $env:TEMP ("cinebox-uninstall-" + [guid]::NewGuid().ToString("N").Substring(0, 8) + ".ps1")
      Copy-Item -LiteralPath $ScriptPath -Destination $tmp
      $argList = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-WindowStyle", "Hidden", "-File", "`"$tmp`"", "-Uninstall", "-Relaunched",
                   "-RegistryName", "`"$RegistryName`"", "-DataDir", "`"$DataDir`"", "-StartMenuDir", "`"$StartMenuDir`"", "-DesktopDir", "`"$DesktopDir`"")
      if ($Silent)     { $argList += "-Silent" }
      if ($DeleteData) { $argList += "-DeleteData" }
      $child = Start-Process powershell.exe -ArgumentList $argList -PassThru -WindowStyle Hidden
      if ($Silent) { $child.WaitForExit(); exit $child.ExitCode }
      exit 0
    }

    Invoke-Uninstall-Flow $installedDir
    if ($Relaunched) { Start-Sleep -Milliseconds 300; Remove-Item -LiteralPath $ScriptPath -Force -ErrorAction SilentlyContinue }
    exit 0
  }

  # ---- install / update ------------------------------------------------
  $targetDir = if ($InstallDir) { $InstallDir } elseif ($installedDir) { $installedDir } else { $DefaultInstallDir }
  $desktop = -not $NoDesktopShortcut
  $launch = -not $NoLaunch
  # Network access: $null means "leave the saved choice alone".
  $lan = $null
  if ($AllowLan) { $lan = $true } elseif ($LocalOnly) { $lan = $false }
  elseif ($null -eq (Get-LanSetting) -and -not $installedDir) { $lan = $true }

  if (-not $Silent) {
    if ($installedDir) {
      $oldVersion = (Read-Marker $installedDir).version
      $choice = Show-ManagePage $installedDir $oldVersion
      if ($choice.Result -eq "uninstall") { Invoke-Uninstall-Flow $installedDir; exit 0 }
      if ($choice.Result -ne "update") { exit 2 }
      $lan = [bool]$choice.Lan
      $targetDir = $installedDir
      $marker = Read-Marker $installedDir
      $desktop = [bool](@($marker.shortcuts) | Where-Object { $_ -and ((Split-Path $_ -Parent) -ieq (Full $DesktopDir)) })
    } else {
      $page = Show-InstallPage $targetDir
      if ($page.Result -ne "install") { exit 2 }
      $targetDir = $page.Dir; $desktop = $page.Desktop; $launch = $page.Launch; $lan = [bool]$page.Lan
    }
  }

  $w = Show-Working "Installing CineBox..."
  try { $finalDir = Install-App $targetDir $desktop $w.Pump } finally { if ($w.Form) { $w.Form.Close() } }
  if ($null -ne $lan) { Set-LanSetting $lan }

  if (-not $Silent) {
    [void][System.Windows.Forms.MessageBox]::Show("CineBox $NewVersion is installed.`n`nFind it in the Start menu. Your library data lives in $DataDir.$(if ((Get-LanSetting) -eq $true) { "`n`nOther devices on your network can open CineBox: the tray icon's menu shows the address to type." })", "CineBox Setup", "OK", "Information")
  } else {
    Write-Host "CineBox $NewVersion installed to $finalDir"
  }
  if ($launch -and -not $Silent) { Start-Process -FilePath (Join-Path $finalDir "CineBox.exe") -WorkingDirectory $finalDir }
  exit 0
}
catch {
  Log "ERROR: $($_.Exception.Message)"
  if ($Silent) { [Console]::Error.WriteLine($_.Exception.Message) }
  else { [void][System.Windows.Forms.MessageBox]::Show($_.Exception.Message + "`n`nDetails: $LogFile", "CineBox Setup", "OK", "Error") }
  exit 1
}
