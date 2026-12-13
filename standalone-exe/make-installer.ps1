<#
.SYNOPSIS
  Wraps the built CineBox app into one self-extracting installer exe.

.DESCRIPTION
  Input : dist\CineBox-win-x64-<Version>.zip (made by build-exe.ps1)
  Output: dist\CineBox-Setup-<Version>.exe

  The installer is a small C# stub (compiled with the csc.exe that ships with
  Windows; no WiX or other tool needed) with the app zip and the setup wizard
  (installer\setup.ps1) embedded. Running it opens the wizard: install,
  update and uninstall, per user, no admin. Arguments are passed through, so
  "CineBox-Setup-1.0.0.exe -Silent -NoLaunch" works for unattended installs.

  Unless -SkipTest is given, the wizard's logic is first tested in a
  sandbox (own folders, own registry key, own Start Menu and data folder),
  so a failed test can never touch a real install or real library data.
#>
[CmdletBinding()]
param(
  [string]$Version = "1.0.0",
  [string]$OutDir = "",
  [string]$ZipPath = "",
  [switch]$SkipTest
)

$ErrorActionPreference = "Stop"
$ToolDir = $PSScriptRoot
$Root = Split-Path (Split-Path $ToolDir -Parent) -Parent
if (-not $OutDir)  { $OutDir = Join-Path $Root "dist" }
if (-not $ZipPath) { $ZipPath = Join-Path $OutDir ("CineBox-win-x64-{0}.zip" -f $Version) }

function Step([string]$text) { Write-Host ""; Write-Host "==> $text" -ForegroundColor Yellow }
function Fail([string]$text) { Write-Host "FAILED: $text" -ForegroundColor Red; exit 1 }

if ($Version -notmatch '^\d+(\.\d+){0,2}$') { Fail "Version must be digits like 1.0.0" }
if (-not (Test-Path $ZipPath)) { Fail "App zip not found: $ZipPath. Run build-exe.ps1 first." }
$csc = Join-Path $env:SystemRoot "Microsoft.NET\Framework64\v4.0.30319\csc.exe"
if (-not (Test-Path $csc)) { Fail "csc.exe (the .NET Framework C# compiler) was not found at $csc" }
foreach ($c in "javac", "java") { if (-not (Get-Command $c -ErrorAction SilentlyContinue)) { Fail "'$c' was not found on PATH." } }

$work = Join-Path $env:TEMP "cinebox-installer-build"
$target = Join-Path $OutDir ("CineBox-Setup-{0}.exe" -f $Version)

Step "Staging the installer files"
if (Test-Path $work) { Remove-Item -LiteralPath $work -Recurse -Force }
New-Item -ItemType Directory -Path $work | Out-Null
Copy-Item (Join-Path $ToolDir "installer\setup.ps1") $work
Copy-Item $ZipPath (Join-Path $work "CineBox.zip")
Set-Content -Path (Join-Path $work "version.txt") -Value $Version -Encoding ASCII
# CineBox's real icon, wordmark and hero photo (setup.ps1 and the stub use them).
& (Join-Path $ToolDir "prepare-brand.ps1") -OutDir $work

if (-not $SkipTest) {
  Step "Testing install, update and uninstall in a sandbox"
  & (Join-Path $ToolDir "tests\test-installer.ps1") -SetupDir $work -Version $Version
  if ($LASTEXITCODE -ne 0) { Fail "Installer tests failed. Nothing was built." }
}

Step "Building the single-file installer"
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
if (Test-Path $target) { Remove-Item -LiteralPath $target -Force }

$ico = Join-Path $work "cinebox.ico"

$four = ($Version.Split(".") + @("0", "0", "0"))[0..3] -join "."
$info = Join-Path $work "AssemblyInfo.cs"
@"
using System.Reflection;
[assembly: AssemblyTitle("CineBox Setup")]
[assembly: AssemblyProduct("CineBox")]
[assembly: AssemblyCompany("CineBox")]
[assembly: AssemblyDescription("Installs, updates and uninstalls CineBox")]
[assembly: AssemblyVersion("$four")]
[assembly: AssemblyFileVersion("$four")]
"@ | Set-Content -Path $info -Encoding UTF8

& $csc /nologo /target:winexe /optimize+ "/out:$target" "/win32icon:$ico" `
  /reference:System.Windows.Forms.dll /reference:System.Drawing.dll `
  "/resource:$(Join-Path $work 'setup.ps1'),setup.ps1" `
  "/resource:$(Join-Path $work 'version.txt'),version.txt" `
  "/resource:$(Join-Path $work 'CineBox.zip'),CineBox.zip" `
  "/resource:$(Join-Path $work 'cinebox.ico'),cinebox.ico" `
  "/resource:$(Join-Path $work 'sidebar.png'),sidebar.png" `
  "/resource:$(Join-Path $work 'mark.png'),mark.png" `
  "/resource:$(Join-Path $work 'wordmark.png'),wordmark.png" `
  (Join-Path $ToolDir "installer\SetupStub.cs") $info
if ($LASTEXITCODE -ne 0 -or -not (Test-Path $target)) { Fail "csc failed to build $target" }
$mb = [math]::Round((Get-Item $target).Length / 1MB)
if ($mb -lt 20) { Fail "The installer looks too small ($mb MB); the app files were not packed." }

Remove-Item -LiteralPath $work -Recurse -Force
Write-Host ""
Write-Host "Installer ready: $target  (~$mb MB)" -ForegroundColor Green
