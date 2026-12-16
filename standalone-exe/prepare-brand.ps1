<#
.SYNOPSIS
  Turns CineBox's own brand files (in .\brand) into everything the exe and
  installer need. Nothing is drawn from scratch: the app icon, wordmark and
  hero photo are the same files the CineBox UI uses.

.DESCRIPTION
  Inputs (.\brand, copied from player-api-ui):
    app-icon-source.png  public\logo.png          (C + play mark on black)
    wordmark.png         src\assets\logo.png      ("CineBox" wordmark)
    hero.jpg             src\assets\libhero.jpg   (cinema artwork)

  Outputs (into -OutDir):
    cinebox.ico   multi-size Windows icon (exe, installer, shortcuts)
    mark.png      256px mark with transparent rounded corners (tray, wizard)
    wordmark.png  the wordmark, unchanged
    sidebar.png   220x440 wizard side panel: hero photo, dark gradient,
                  mark, wordmark, tagline
#>
param([Parameter(Mandatory)][string]$OutDir)

$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.Drawing
$Brand = Join-Path $PSScriptRoot "brand"
foreach ($f in "app-icon-source.png", "wordmark.png", "hero.jpg") {
  if (-not (Test-Path (Join-Path $Brand $f))) { throw "Missing brand file: $Brand\$f" }
}
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null

function New-Canvas([int]$w, [int]$h) {
  $bmp = New-Object System.Drawing.Bitmap($w, $h, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
  $g = [System.Drawing.Graphics]::FromImage($bmp)
  $g.SmoothingMode = "AntiAlias"; $g.InterpolationMode = "HighQualityBicubic"
  $g.PixelOffsetMode = "HighQuality"; $g.TextRenderingHint = "AntiAliasGridFit"
  return @{ Bmp = $bmp; G = $g }
}

function Round-Path([float]$x, [float]$y, [float]$w, [float]$h, [float]$r) {
  $p = New-Object System.Drawing.Drawing2D.GraphicsPath
  $d = $r * 2
  $p.AddArc($x, $y, $d, $d, 180, 90); $p.AddArc($x + $w - $d, $y, $d, $d, 270, 90)
  $p.AddArc($x + $w - $d, $y + $h - $d, $d, $d, 0, 90); $p.AddArc($x, $y + $h - $d, $d, $d, 90, 90)
  $p.CloseFigure(); return $p
}

# ---- mark: crop the rounded square out of the 1254px source, round its corners
$src = [System.Drawing.Image]::FromFile((Join-Path $Brand "app-icon-source.png"))
$cropX = 362; $cropY = 332; $cropSize = 526      # the gold-rimmed square plus a hair
function Get-Mark([int]$size) {
  $c = New-Canvas $size $size
  $c.G.SetClip((Round-Path 0 0 $size $size ($size * 0.225)))
  $c.G.DrawImage($src, (New-Object System.Drawing.Rectangle(0, 0, $size, $size)),
                 $cropX, $cropY, $cropSize, $cropSize, [System.Drawing.GraphicsUnit]::Pixel)
  $c.G.Dispose(); return $c.Bmp
}

# ---- ico (PNG-compressed entries)
$sizes = 16, 24, 32, 48, 64, 128, 256
$pngs = foreach ($s in $sizes) {
  $b = Get-Mark $s; $ms = New-Object System.IO.MemoryStream
  $b.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png); $b.Dispose(); , $ms.ToArray()
}
$ms = New-Object System.IO.MemoryStream; $bw = New-Object System.IO.BinaryWriter($ms)
$bw.Write([uint16]0); $bw.Write([uint16]1); $bw.Write([uint16]$sizes.Count)
$offset = 6 + 16 * $sizes.Count
for ($i = 0; $i -lt $sizes.Count; $i++) {
  $dim = if ($sizes[$i] -ge 256) { 0 } else { $sizes[$i] }
  $bw.Write([byte]$dim); $bw.Write([byte]$dim); $bw.Write([byte]0); $bw.Write([byte]0)
  $bw.Write([uint16]1); $bw.Write([uint16]32); $bw.Write([uint32]$pngs[$i].Length); $bw.Write([uint32]$offset)
  $offset += $pngs[$i].Length
}
foreach ($p in $pngs) { $bw.Write($p) }
[IO.File]::WriteAllBytes((Join-Path $OutDir "cinebox.ico"), $ms.ToArray())

# ---- mark.png
$m = Get-Mark 256; $m.Save((Join-Path $OutDir "mark.png"), [System.Drawing.Imaging.ImageFormat]::Png)

# ---- wordmark.png: the real wordmark with its black backdrop turned transparent
# (so it sits on the photo and on any page colour without a visible box).
$wmSrc = New-Object System.Drawing.Bitmap((Join-Path $Brand "wordmark.png"))
$wmOut = New-Object System.Drawing.Bitmap($wmSrc.Width, $wmSrc.Height, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
for ($y = 0; $y -lt $wmSrc.Height; $y++) {
  for ($x = 0; $x -lt $wmSrc.Width; $x++) {
    $p = $wmSrc.GetPixel($x, $y)
    $mx = [math]::Max($p.R, [math]::Max($p.G, $p.B))
    $a = [int][math]::Min(255, [math]::Max(0, ($mx - 14) * 255 / 130))
    $wmOut.SetPixel($x, $y, [System.Drawing.Color]::FromArgb($a, $p.R, $p.G, $p.B))
  }
}
$wmOut.Save((Join-Path $OutDir "wordmark.png"), [System.Drawing.Imaging.ImageFormat]::Png)
$wmSrc.Dispose()

# ---- sidebar.png
$W = 220; $H = 440
$c = New-Canvas $W $H; $g = $c.G
$hero = [System.Drawing.Image]::FromFile((Join-Path $Brand "hero.jpg"))
$srcH = $hero.Height; $srcW = [int]($srcH * $W / $H)               # full height, 1:2 slice
$srcX = [int]([math]::Min($hero.Width - $srcW, [math]::Max(0, $hero.Width * 0.38 - $srcW / 2)))  # a whole film frame, clear of the play mark
$g.DrawImage($hero, (New-Object System.Drawing.Rectangle(0, 0, $W, $H)), $srcX, 0, $srcW, $srcH, [System.Drawing.GraphicsUnit]::Pixel)
# darken: heavier at the top (behind the logo) and bottom (behind the tagline)
$rect = New-Object System.Drawing.Rectangle(0, 0, $W, $H)
$grad = New-Object System.Drawing.Drawing2D.LinearGradientBrush($rect, [System.Drawing.Color]::Black, [System.Drawing.Color]::Black, 90)
$blend = New-Object System.Drawing.Drawing2D.ColorBlend
$blend.Positions = [single[]](0, 0.35, 0.65, 1)
$blend.Colors = @([System.Drawing.Color]::FromArgb(235, 10, 10, 9), [System.Drawing.Color]::FromArgb(120, 10, 10, 9),
                  [System.Drawing.Color]::FromArgb(150, 10, 10, 9), [System.Drawing.Color]::FromArgb(245, 10, 10, 9))
$grad.InterpolationColors = $blend
$g.FillRectangle($grad, $rect)
# mark, wordmark, tagline
$g.DrawImage($m, 70, 34, 80, 80)
$wm = $wmOut
$g.DrawImage($wm, 30, 128, 160, [int](160 * $wm.Height / $wm.Width))
$font = New-Object System.Drawing.Font("Segoe UI", 9)
$fmt = New-Object System.Drawing.StringFormat; $fmt.Alignment = "Center"
$g.DrawString("Your personal cinematic`nvideo library", $font,
  (New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(0xD8, 0xD3, 0xC6))),
  (New-Object System.Drawing.RectangleF(0, 380, $W, 44)), $fmt)
# fine gold edge against the content area
$g.FillRectangle((New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(0xC4, 0xA6, 0x6A))), $W - 1, 0, 1, $H)
$g.Dispose()
$c.Bmp.Save((Join-Path $OutDir "sidebar.png"), [System.Drawing.Imaging.ImageFormat]::Png)

# ---- splash.png: the app's start-up window artwork (1280x800, shown at 640x400).
# Photo + dark vignette + real mark + real wordmark. The launcher adds the status
# text and the animated bar on top.
$SW = 1280; $SH = 800
$sc = New-Canvas $SW $SH; $sg = $sc.G
$cropH = [int]($hero.Width * $SH / $SW)                      # full width, 8:5 slice
$cropY = [int][math]::Min($hero.Height - $cropH, [math]::Max(0, $hero.Height * 0.55 - $cropH / 2))
$sg.DrawImage($hero, (New-Object System.Drawing.Rectangle(0, 0, $SW, $SH)), 0, $cropY, $hero.Width, $cropH, [System.Drawing.GraphicsUnit]::Pixel)
$ell = New-Object System.Drawing.Drawing2D.GraphicsPath
$ell.AddEllipse(-$SW * 0.25, -$SH * 0.35, $SW * 1.5, $SH * 1.7)
$pg = New-Object System.Drawing.Drawing2D.PathGradientBrush($ell)
$pg.CenterColor = [System.Drawing.Color]::FromArgb(225, 10, 10, 9)          # calm, dark behind the logo
$pg.SurroundColors = @([System.Drawing.Color]::FromArgb(120, 10, 10, 9))     # photo glows at the edges
$sg.FillRectangle($pg, 0, 0, $SW, $SH)
$sg.DrawImage($m, ($SW - 220) / 2, 120, 220, 220)
$sg.DrawImage($wmOut, ($SW - 560) / 2, 372, 560, [int](560 * $wmOut.Height / $wmOut.Width))
$sg.Dispose()
$sc.Bmp.Save((Join-Path $OutDir "splash.png"), [System.Drawing.Imaging.ImageFormat]::Png)
$sc.Bmp.Dispose()

$src.Dispose(); $hero.Dispose(); $wmOut.Dispose(); $m.Dispose(); $c.Bmp.Dispose()
Write-Host "Brand assets written to $OutDir"
