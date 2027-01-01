<#
.SYNOPSIS
  Builds a fresh, standalone Windows distribution of CineBox.

.DESCRIPTION
  Produces dist\CineBox\CineBox.exe (a self-contained app folder with its own
  Java runtime), a zip of it and the installer. Once the installer is made the
  folder and zip are removed, so only the installer remains. Nothing about the developer's own setup is
  included: no database, no actor profiles, no keys, no settings. The first
  launch on the target machine creates a fresh empty database.

  By default both repositories are built from their committed HEAD (git
  archive), so uncommitted local edits (for example a CORS tweak) never end
  up in a distributable. Use -UseWorkingTree to build what is on disk.

  This script never starts the backend against, reads, copies, or touches the
  developer's SQLite file. The smoke test runs the built exe with a throwaway
  data folder under %TEMP%.

.PARAMETER Version   App version stamped on the exe (digits only, e.g. 1.0.0).
.PARAMETER OutDir    Where dist\CineBox and the zip are written.
.PARAMETER UseWorkingTree  Build uncommitted working-tree files, not HEAD.
.PARAMETER SkipTest  Skip the runtime probe, the smoke test and the installer tests.
.PARAMETER NoInstaller  Build only the app folder and zip, not CineBox-Setup-<Version>.exe.
.PARAMETER FfmpegZipPath  Use an already downloaded FFmpeg zip (still checksum-verified)
                  instead of downloading one into %LOCALAPPDATA%\cinebox-build-cache.
#>
[CmdletBinding()]
param(
  [string]$Version = "1.7.0",
  [string]$OutDir = "",
  [string]$BackendRepo = "",
  [string]$UiRepo = "",
  [switch]$UseWorkingTree,
  [switch]$SkipTest,
  [switch]$NoInstaller,
  [string]$FfmpegZipPath = ""
)

$ErrorActionPreference = "Stop"

$ToolDir = $PSScriptRoot
$Root = Split-Path (Split-Path $ToolDir -Parent) -Parent
if (-not $OutDir)      { $OutDir = Join-Path $Root "dist" }
if (-not $BackendRepo) { $BackendRepo = Join-Path $Root "player-api" }
if (-not $UiRepo)      { $UiRepo = Join-Path $Root "player-api-ui" }

$Work = Join-Path $env:TEMP "cinebox-exe-build"
$AppName = "CineBox"
$AppDist = Join-Path $OutDir $AppName
$DevDataDir = Join-Path $Root "data"

function Step([string]$text) { Write-Host ""; Write-Host "==> $text" -ForegroundColor Yellow }
function Fail([string]$text) { Write-Host "FAILED: $text" -ForegroundColor Red; exit 1 }
function Need([string]$command) {
  if (-not (Get-Command $command -ErrorAction SilentlyContinue)) { Fail "'$command' was not found on PATH." }
}
function Check([string]$what) {
  if ($LASTEXITCODE -ne 0) { Fail "$what (exit code $LASTEXITCODE)" }
}

# Remove a folder that may contain a junction without ever following it.
function Remove-Tree([string]$path) {
  if (-not (Test-Path $path)) { return }
  Get-ChildItem -LiteralPath $path -Recurse -Force -Directory -ErrorAction SilentlyContinue |
    Where-Object { $_.Attributes -band [IO.FileAttributes]::ReparsePoint } |
    ForEach-Object { cmd /c rmdir `"$($_.FullName)`" | Out-Null }
  Remove-Item -LiteralPath $path -Recurse -Force
}

# FFmpeg is bundled so users do not have to install it. The download is pinned
# to one version and verified against its published SHA-256 before use.
$FfmpegVersion = "9.1"
$FfmpegUrl = "https://www.gyan.dev/ffmpeg/builds/packages/ffmpeg-$FfmpegVersion-essentials_build.zip"
$FfmpegSha256 = "b9bbbb3acece000cbeec994f856649354e52c773807841e78908374b24d658fd"
$FfmpegCache = Join-Path $env:LOCALAPPDATA "cinebox-build-cache"

function Get-FfmpegZip {
  if ($FfmpegZipPath) {
    if (-not (Test-Path $FfmpegZipPath)) { Fail "FFmpeg zip not found: $FfmpegZipPath" }
    $zipFile = (Resolve-Path $FfmpegZipPath).Path
  } else {
    New-Item -ItemType Directory -Force -Path $FfmpegCache | Out-Null
    $zipFile = Join-Path $FfmpegCache "ffmpeg-$FfmpegVersion-essentials_build.zip"
    if (-not (Test-Path $zipFile)) {
      Write-Host "Downloading FFmpeg $FfmpegVersion (about 114 MB) from gyan.dev ..."
      $ProgressPreference = "SilentlyContinue"
      Invoke-WebRequest -Uri $FfmpegUrl -OutFile $zipFile -UseBasicParsing
    }
  }
  $actual = (Get-FileHash -Algorithm SHA256 -LiteralPath $zipFile).Hash.ToLowerInvariant()
  if ($actual -ne $FfmpegSha256) {
    Fail "FFmpeg zip checksum mismatch ($zipFile). Expected $FfmpegSha256 but got $actual. Delete it and retry."
  }
  return $zipFile
}

# ---------------------------------------------------------------- guards
Step "Checking tools"
foreach ($c in "git", "java", "javac", "jar", "jdeps", "jlink", "jpackage", "mvn", "node", "tar") { Need $c }
if (-not (Test-Path $BackendRepo)) { Fail "Backend repo not found: $BackendRepo" }
if (-not (Test-Path $UiRepo))      { Fail "UI repo not found: $UiRepo" }
if (-not (Test-Path (Join-Path $UiRepo "node_modules"))) {
  Fail "node_modules is missing in $UiRepo. Run 'npm ci' there once, then retry."
}
$resolvedOut = [IO.Path]::GetFullPath($OutDir)
if ($resolvedOut.StartsWith([IO.Path]::GetFullPath($DevDataDir), [StringComparison]::OrdinalIgnoreCase)) {
  Fail "OutDir must not be inside the developer data folder ($DevDataDir)."
}
if ($Version -notmatch '^\d+(\.\d+){0,2}$') { Fail "Version must be digits like 1.0.0" }

function Describe-Repo([string]$repo) {
  $branch = (git -C $repo rev-parse --abbrev-ref HEAD).Trim()
  $commit = (git -C $repo rev-parse --short HEAD).Trim()
  $dirty = ((git -C $repo status --porcelain) | Measure-Object).Count -gt 0
  return [pscustomobject]@{ Branch = $branch; Commit = $commit; Dirty = $dirty }
}
$beInfo = Describe-Repo $BackendRepo
$uiInfo = Describe-Repo $UiRepo
Write-Host ("backend : {0} @ {1}{2}" -f $beInfo.Branch, $beInfo.Commit, $(if ($beInfo.Dirty) { " (uncommitted changes present)" } else { "" }))
Write-Host ("frontend: {0} @ {1}{2}" -f $uiInfo.Branch, $uiInfo.Commit, $(if ($uiInfo.Dirty) { " (uncommitted changes present)" } else { "" }))
if ($UseWorkingTree) {
  Write-Host "Building from the WORKING TREE (uncommitted edits are included)." -ForegroundColor Yellow
} else {
  Write-Host "Building from committed HEAD (uncommitted edits are NOT included)."
}

# ---------------------------------------------------------------- sources
Step "Preparing a clean work folder"
Remove-Tree $Work
New-Item -ItemType Directory -Path $Work | Out-Null

function Get-Source([string]$repo, [string]$dest) {
  New-Item -ItemType Directory -Path $dest | Out-Null
  if ($UseWorkingTree) {
    robocopy $repo $dest /E /NFL /NDL /NJH /NJS /NP `
      /XD (Join-Path $repo "node_modules") (Join-Path $repo "target") (Join-Path $repo ".git") `
          (Join-Path $repo "dist") (Join-Path $repo "data") `
      /XF "*.log" "*.db" "*.db-wal" "*.db-shm" | Out-Null
    if ($LASTEXITCODE -ge 8) { Fail "Copying $repo failed" }
    $global:LASTEXITCODE = 0
  } else {
    $tar = Join-Path $Work ("src-" + [guid]::NewGuid().ToString("N") + ".tar")
    git -C $repo archive --format=tar -o $tar HEAD
    Check "git archive of $repo"
    tar -xf $tar -C $dest
    Check "extracting $repo"
    Remove-Item $tar -Force
  }
}

$beSrc = Join-Path $Work "backend"
$uiSrc = Join-Path $Work "ui-src"
Get-Source $BackendRepo $beSrc
Get-Source $UiRepo $uiSrc

# ---------------------------------------------------------------- frontend
Step "Building the web UI (same-origin API, no .env values)"
$uiOut = Join-Path $Work "ui-dist"
$junction = Join-Path $uiSrc "node_modules"
cmd /c mklink /J `"$junction`" `"$(Join-Path $UiRepo 'node_modules')`" | Out-Null
if (-not (Test-Path $junction)) { Fail "Could not link node_modules" }
Copy-Item (Join-Path $ToolDir "ui\vite.standalone.config.js") $uiSrc
$env:CINEBOX_UI_OUT = $uiOut
Push-Location $uiSrc
try {
  node node_modules\vite\bin\vite.js build --config vite.standalone.config.js
  Check "vite build"
} finally {
  Pop-Location
  Remove-Item Env:\CINEBOX_UI_OUT -ErrorAction SilentlyContinue
  cmd /c rmdir `"$junction`" | Out-Null   # remove the link only, never its target
}
if (-not (Test-Path (Join-Path $uiOut "index.html"))) { Fail "UI build produced no index.html" }
$leak = Get-ChildItem $uiOut -Recurse -Include *.js, *.html, *.css | Select-String -Pattern "localhost:8080" -SimpleMatch -List
if ($leak) { Fail "The UI bundle still references localhost:8080 ($($leak[0].Path))" }
if (-not (Test-Path (Join-Path $UiRepo "node_modules\vite"))) { Fail "node_modules in the UI repo looks damaged after the build" }

# ---------------------------------------------------------------- backend
Step "Building the backend jar (tests are skipped on purpose)"
Push-Location $beSrc
try {
  mvn -q -B -DskipTests package
  Check "mvn package"
} finally { Pop-Location }
$fat = Get-ChildItem (Join-Path $beSrc "target") -Filter "player-*.jar" |
  Where-Object { $_.Name -notmatch "original|sources|javadoc" } | Select-Object -First 1
if (-not $fat) { Fail "Backend jar not found" }

# ---------------------------------------------------------------- stage
Step "Unpacking into a plain classpath layout"
$fatDir = Join-Path $Work "fat"
$stage = Join-Path $Work "input"
New-Item -ItemType Directory -Path $fatDir, $stage | Out-Null
Push-Location $fatDir
try { jar xf $fat.FullName; Check "jar xf" } finally { Pop-Location }
Copy-Item (Join-Path $fatDir "BOOT-INF\lib\*.jar") $stage
Push-Location $fatDir
try { jar cf (Join-Path $stage "cinebox-app.jar") -C "BOOT-INF\classes" .; Check "jar cf app" } finally { Pop-Location }
Write-Host ("{0} dependency jars + app classes" -f (Get-ChildItem $stage -Filter *.jar).Count)

Step "Compiling the launcher and the UI-serving support class"
$classes = Join-Path $Work "launcher-classes"
New-Item -ItemType Directory -Path $classes | Out-Null
$sources = @(Get-ChildItem (Join-Path $ToolDir "launcher"), (Join-Path $ToolDir "support") -Recurse -Filter *.java | ForEach-Object FullName)
javac --release 21 -encoding UTF-8 -cp "$stage\*" -d $classes @sources
Check "javac"
Step "Preparing the CineBox brand assets (the real logo, not drawn)"
$brandOut = Join-Path $Work "brand"
& (Join-Path $ToolDir "prepare-brand.ps1") -OutDir $brandOut
$ico = Join-Path $brandOut "cinebox.ico"
# the tray icon and start-up splash are read from the launcher jar
Copy-Item (Join-Path $brandOut "mark.png") (Join-Path $classes "com\cinebox\standalone\mark.png")
Copy-Item (Join-Path $brandOut "splash.png") (Join-Path $classes "com\cinebox\standalone\splash.png")
jar cf (Join-Path $stage "cinebox-launcher.jar") -C $classes .
Check "jar launcher"

# ---------------------------------------------------------------- runtime modules
Step "Working out which Java modules the app needs"
# Classpath mode (-R follows every dependency); module mode would try to
# resolve each jar's module-info and fail on optional requirements.
$detected = (jdeps --class-path "$stage\*" -R --multi-release 21 --ignore-missing-deps --print-module-deps `
  (Join-Path $stage "cinebox-app.jar") (Join-Path $stage "cinebox-launcher.jar")) -join ""
Check "jdeps"
$available = (java --list-modules) | ForEach-Object { ($_ -split "@")[0] }
$extra = "java.desktop,java.sql,java.naming,java.management,java.xml,java.logging,java.net.http,java.instrument,java.security.jgss,java.security.sasl,jdk.unsupported,jdk.crypto.ec,jdk.zipfs,jdk.net,java.prefs".Split(",")
$modules = ($detected.Split(",") + $extra) | Where-Object { $_ -and ($available -contains $_) } | Sort-Object -Unique
Write-Host ("{0} modules: {1}" -f $modules.Count, ($modules -join ","))

# ---------------------------------------------------------------- jpackage
Step "Building the trimmed Java runtime with jlink"
$runtimeImage = Join-Path $Work "runtime"
jlink --add-modules ($modules -join ",") --output $runtimeImage --strip-debug --no-header-files --no-man-pages --compress=zip-6
Check "jlink"

Step "Packaging the exe with jpackage"
if (Test-Path $AppDist) {
  try { Remove-Tree $AppDist } catch { Fail "Could not remove the old $AppDist. Is CineBox still running from it? Quit it from the tray icon and retry." }
}
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
jpackage --type app-image `
  --name $AppName `
  --app-version $Version `
  --vendor "CineBox" `
  --description "CineBox - your personal cinematic video library" `
  --input $stage `
  --main-jar "cinebox-launcher.jar" `
  --main-class "com.cinebox.standalone.Launcher" `
  --icon $ico `
  --runtime-image $runtimeImage `
  --java-options "-Dfile.encoding=UTF-8" `
  --java-options "-Djava.awt.headless=false" `
  --dest $OutDir
Check "jpackage"
if (-not (Test-Path (Join-Path $AppDist "$AppName.exe"))) { Fail "jpackage did not produce $AppName.exe" }

$appFolder = Join-Path $AppDist "app"
Copy-Item $uiOut (Join-Path $appFolder "ui") -Recurse

# ---------------------------------------------------------------- FFmpeg
Step "Bundling FFmpeg (ffmpeg.exe and ffprobe.exe)"
$ffZip = Get-FfmpegZip
$ffExtract = Join-Path $Work "ffmpeg-extract"
Expand-Archive -LiteralPath $ffZip -DestinationPath $ffExtract -Force
$ffRoot = Get-ChildItem $ffExtract -Directory | Select-Object -First 1
$ffDest = Join-Path $appFolder "ffmpeg"
New-Item -ItemType Directory -Path $ffDest | Out-Null
foreach ($tool in "ffmpeg.exe", "ffprobe.exe") {
  $src = Join-Path $ffRoot.FullName "bin\$tool"
  if (-not (Test-Path $src)) { Fail "$tool was not found in the FFmpeg download." }
  Copy-Item $src $ffDest
}
Copy-Item (Join-Path $ffRoot.FullName "LICENSE") (Join-Path $ffDest "LICENSE.txt")
Write-Host ("FFmpeg {0} bundled ({1} MB)" -f $FfmpegVersion, [math]::Round(((Get-ChildItem $ffDest -File | Measure-Object Length -Sum).Sum) / 1MB))
@(
  "CineBox standalone build",
  "built (UTC): $((Get-Date).ToUniversalTime().ToString('yyyy-MM-dd HH:mm'))",
  "version: $Version",
  "backend: $($beInfo.Branch) @ $($beInfo.Commit)",
  "frontend: $($uiInfo.Branch) @ $($uiInfo.Commit)",
  "source: $(if ($UseWorkingTree) { 'working tree' } else { 'committed HEAD' })"
) | Set-Content (Join-Path $appFolder "BUILD-INFO.txt") -Encoding UTF8

# A distributable must never contain anyone's data.
$leaked = Get-ChildItem $AppDist -Recurse -Force -Include *.db, *.db-wal, *.db-shm, person-profiles, studio-profiles, user-profiles, wishlist-profiles -ErrorAction SilentlyContinue
if ($leaked) { Fail "Database or profile data found inside the build: $($leaked[0].FullName)" }
Write-Host "No database or profile data inside the package."

# ---------------------------------------------------------------- tests
if (-not $SkipTest) {
  Step "Probing the bundled runtime (HTTPS and WebP)"
  $probeDir = Join-Path $Work "probe"
  New-Item -ItemType Directory -Path $probeDir | Out-Null
  javac -d $probeDir (Join-Path $ToolDir "tests\RuntimeProbe.java")
  Check "javac RuntimeProbe"
  & (Join-Path $AppDist "runtime\bin\java.exe") -cp "$appFolder\*;$probeDir" RuntimeProbe
  Check "runtime probe"

  Step "Smoke test: first launch with a throwaway data folder"
  $smoke = Join-Path $env:TEMP ("cinebox-exe-smoke-" + [guid]::NewGuid().ToString("N").Substring(0, 8))
  New-Item -ItemType Directory -Path $smoke | Out-Null
  $decoyDb = Join-Path $smoke "must-not-be-used.db"
  $saved = @{}
  foreach ($n in "CINEBOX_DATA_DIR", "CINEBOX_NO_BROWSER", "CINEBOX_DB_PATH") { $saved[$n] = [Environment]::GetEnvironmentVariable($n) }
  $env:CINEBOX_DATA_DIR = $smoke
  $env:CINEBOX_NO_BROWSER = "1"
  $env:CINEBOX_DB_PATH = $decoyDb          # must be ignored by the exe
  $proc = $null
  try {
    $proc = Start-Process -FilePath (Join-Path $AppDist "$AppName.exe") -PassThru
    $portFile = Join-Path $smoke "instance.port"
    $deadline = (Get-Date).AddSeconds(120)
    while (-not (Test-Path $portFile)) {
      if ($proc.HasExited) { Fail "CineBox.exe exited during start-up (code $($proc.ExitCode)). See $smoke\logs" }
      if ((Get-Date) -gt $deadline) { Fail "CineBox did not start within 120 seconds. See $smoke\logs" }
      Start-Sleep -Milliseconds 500
    }
    $port = [int](Get-Content $portFile).Trim()
    $base = "http://127.0.0.1:$port"
    function Get-Status([string]$url) {
      try { $r = Invoke-WebRequest -Uri $url -UseBasicParsing -TimeoutSec 20; return @{ Code = [int]$r.StatusCode; Body = $r.Content } }
      catch { if ($_.Exception.Response) { return @{ Code = [int]$_.Exception.Response.StatusCode; Body = "" } } else { throw } }
    }
    $results = @()
    $auth = Get-Status "$base/api/v1/auth/status"
    $results += , @("A fresh install asks for the admin account", ($auth.Code -eq 200 -and $auth.Body -match '"setupNeeded":true' -and $auth.Body -match '"canSetUpHere":true'))
    $locked = Get-Status "$base/api/v1/collections"
    $results += , @("The library is closed until someone signs in", ($locked.Code -eq 401))
    $rootPage = Get-Status "$base/"
    $results += , @("UI is served at /", ($rootPage.Code -eq 200 -and $rootPage.Body -match 'id="root"'))
    $deep = Get-Status "$base/collections/some-id"
    $results += , @("Deep link falls back to the UI", ($deep.Code -eq 200 -and $deep.Body -match 'id="root"'))
    # Signed out, an unknown API path is refused like any other; it is never the UI.
    $missingApi = Get-Status "$base/api/v1/does-not-exist"
    $results += , @("Unknown API path is not served the UI", ($missingApi.Code -eq 401 -or $missingApi.Code -eq 404))
    $missingAsset = Get-Status "$base/assets/missing.js"
    $results += , @("Missing asset is a real 404", ($missingAsset.Code -eq 404))
    $results += , @("Fresh database created in the data folder", (Test-Path (Join-Path $smoke "data\cinebox.db")))
    $results += , @("Inherited CINEBOX_DB_PATH was ignored", (-not (Test-Path $decoyDb)))
    $results += , @("Profile storage marker created", (Test-Path (Join-Path $smoke "data\person-profiles\.cinebox-profile-storage")))
    $results += , @("Bound to this computer only", ((Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1).LocalAddress -eq "127.0.0.1"))
    $log = Join-Path $smoke "logs\cinebox.log"
    $results += , @("Backend log written", ((Test-Path $log) -and ((Get-Content $log -Raw) -match "Started CineBoxApplication")))

    foreach ($tool in "ffmpeg", "ffprobe") {
      $exe = Join-Path $appFolder "ffmpeg\$tool.exe"
      $ok = $false
      if (Test-Path $exe) { & $exe -version *> $null; $ok = ($LASTEXITCODE -eq 0) }
      $results += , @("Bundled $tool runs", $ok)
    }
    $results += , @("FFmpeg licence file shipped", (Test-Path (Join-Path $appFolder "ffmpeg\LICENSE.txt")))

    # A second launch on the same data folder must not start a second server.
    $second = Start-Process -FilePath (Join-Path $AppDist "$AppName.exe") -PassThru
    $second.WaitForExit(30000) | Out-Null
    $results += , @("Second launch hands over to the running one", ($second.HasExited -and $second.ExitCode -eq 0))

    $bad = 0
    foreach ($r in $results) {
      if ($r[1]) { Write-Host ("  PASS  {0}" -f $r[0]) -ForegroundColor Green }
      else       { Write-Host ("  FAIL  {0}" -f $r[0]) -ForegroundColor Red; $bad++ }
    }
    if ($bad -gt 0) { Fail "$bad smoke check(s) failed. Logs: $smoke\logs" }
  } finally {
    foreach ($n in $saved.Keys) { [Environment]::SetEnvironmentVariable($n, $saved[$n]) }
    if ($proc -and -not $proc.HasExited) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue; $proc.WaitForExit(15000) | Out-Null }
  }
  # Only the throwaway folder created above is removed.
  # (the just-stopped process can hold the database file for a moment, so retry)
  if ($smoke -like "$env:TEMP\cinebox-exe-smoke-*") {
    for ($try = 0; $try -lt 10 -and (Test-Path $smoke); $try++) {
      try { Remove-Item -LiteralPath $smoke -Recurse -Force -ErrorAction Stop } catch { Start-Sleep -Seconds 1 }
    }
    if (Test-Path $smoke) { Write-Host "Note: could not remove the throwaway test folder $smoke" -ForegroundColor Yellow }
  }
}

# ---------------------------------------------------------------- zip
Step "Creating the zip"
$zip = Join-Path $OutDir ("CineBox-win-x64-{0}.zip" -f $Version)
if (Test-Path $zip) { Remove-Item $zip -Force }
tar -a -cf $zip -C $OutDir $AppName
Check "zip"

Remove-Tree $Work

# ---------------------------------------------------------------- installer
$setupExe = Join-Path $OutDir ("CineBox-Setup-{0}.exe" -f $Version)
if (-not $NoInstaller) {
  Step "Building the installer (CineBox-Setup)"
  $mi = @{ Version = $Version; OutDir = $OutDir; ZipPath = $zip }
  if ($SkipTest) { $mi.SkipTest = $true }
  & (Join-Path $ToolDir "make-installer.ps1") @mi
  if ($LASTEXITCODE -ne 0) { Fail "The installer build failed (see above)." }
}

$zipMb = [math]::Round((Get-Item $zip).Length / 1MB)
$sizeMb = [math]::Round(((Get-ChildItem $AppDist -Recurse -File | Measure-Object Length -Sum).Sum) / 1MB)
# The installer carries the app inside it, so the folder and zip made above are not kept.
if (-not $NoInstaller) {
  Remove-Item -LiteralPath $zip -Force
  try { Remove-Tree $AppDist } catch { Write-Host "Note: could not remove $AppDist" -ForegroundColor Yellow }
}
Write-Host ""
Write-Host "Done." -ForegroundColor Green
if ($NoInstaller) { Write-Host "  exe : $AppDist\$AppName.exe   (folder ~$sizeMb MB)" }
if (-not $NoInstaller) {
  $setupMb = [math]::Round((Get-Item $setupExe).Length / 1MB)
  Write-Host "  setup: $setupExe   (~$setupMb MB)  <- the file to hand out"
}
if ($NoInstaller) { Write-Host "  zip : $zip   (~$zipMb MB)" }
Write-Host "  data on the target machine: %LOCALAPPDATA%\CineBox  (created on first launch)"
