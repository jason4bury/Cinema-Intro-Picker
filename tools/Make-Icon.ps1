<#
.SYNOPSIS
    Draws Cinema Intro Picker's icon: a white film projector with its beam on a solid tangerine tile.

.DESCRIPTION
    Writes assets\Cinema-Intro-Picker.ico (16, 20, 24, 32, 40, 48, 64 and 256 pixels, each drawn at its own
    size so small ones stay sharp) and assets\Cinema-Intro-Picker.png (256 pixels, for the README and About
    box). The tile fills the whole square, so the taskbar icon is full size and solid. Sizes up to 64 px are
    stored as plain 32-bit bitmaps, not PNG (Windows' taskbar can show small PNG entries blank or faint);
    256 px is PNG. From 32 px the projector has two reels, holes in the reels and a beam of light; the
    smallest sizes show one big reel and the body, big and clear.
    The colour is read from $script:AccentColour in src\Cinema-Intro-Picker.ps1 unless -Colour is given.

.EXAMPLE
    .\tools\Make-Icon.ps1

.NOTES
    Copyright (c) 2026 Jason Rhodes - MIT licence (see LICENSE)
#>

#Requires -Version 5.1
[CmdletBinding()]
param(
    [ValidatePattern('^#[0-9A-Fa-f]{6}$')][string]$Colour,
    [string]$OutDir
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
if (-not $OutDir) { $OutDir = Join-Path $root 'assets' }
if (-not $Colour) {
    $text = [IO.File]::ReadAllText((Join-Path $root 'src\Cinema-Intro-Picker.ps1'))
    if ($text -match "AccentColour\s*=\s*'(#[0-9A-Fa-f]{6})'") { $Colour = $Matches[1] } else { $Colour = '#E8710A' }
}
Add-Type -AssemblyName System.Drawing

function New-RoundRect([single]$X, [single]$Y, [single]$W, [single]$H, [single]$R) {
    $p = New-Object Drawing.Drawing2D.GraphicsPath
    $d = 2 * $R
    $p.AddArc($X, $Y, $d, $d, 180, 90); $p.AddArc($X + $W - $d, $Y, $d, $d, 270, 90)
    $p.AddArc($X + $W - $d, $Y + $H - $d, $d, $d, 0, 90); $p.AddArc($X, $Y + $H - $d, $d, $d, 90, 90); $p.CloseFigure()
    return $p
}

function New-IconImage([int]$Size) {
    $bmp = New-Object Drawing.Bitmap $Size, $Size, ([Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'; $g.InterpolationMode = 'HighQualityBicubic'; $g.PixelOffsetMode = 'HighQuality'
    $g.Clear([Drawing.Color]::Transparent)
    $s = [single]$Size
    $base = [Drawing.ColorTranslator]::FromHtml($Colour)
    $top  = [Drawing.Color]::FromArgb(255, [Math]::Min(255, $base.R + 22), [Math]::Min(255, $base.G + 40), [Math]::Min(255, $base.B + 40))
    $deep = [Drawing.Color]::FromArgb(255, [int]($base.R * 0.78), [int]($base.G * 0.66), [int]($base.B * 0.6))
    $small = $Size -le 24
    $white = New-Object Drawing.SolidBrush ([Drawing.Color]::White)
    $hub = New-Object Drawing.SolidBrush $deep

    # The tile: the whole square, rounded corners (less rounded when tiny, so the corners stay filled).
    $r = if ($small) { $s * 0.14 } else { $s * 0.2 }
    $brush = New-Object Drawing.Drawing2D.LinearGradientBrush (New-Object Drawing.RectangleF 0, 0, $s, $s), $top, $deep, 90.0
    $g.FillPath($brush, (New-RoundRect 0 0 $s $s $r))

    if (-not $small) {
        # The beam of light, from the lens to the right edge.
        $beam = New-Object Drawing.Drawing2D.GraphicsPath
        $beam.AddPolygon([Drawing.PointF[]]@((New-Object Drawing.PointF ($s * 0.80), ($s * 0.56)), (New-Object Drawing.PointF ($s * 0.98), ($s * 0.40)), (New-Object Drawing.PointF ($s * 0.98), ($s * 0.88)), (New-Object Drawing.PointF ($s * 0.80), ($s * 0.66))))
        $g.FillPath((New-Object Drawing.SolidBrush ([Drawing.Color]::FromArgb(110, 255, 255, 255))), $beam)
    }
    # Two film reels (one when tiny), white with holes in the tile's dark colour.
    $reels = @(@(0.31, 0.29, 0.15), @(0.60, 0.29, 0.15))
    if ($small) { $reels = @(, @(0.40, 0.31, 0.21)) }
    foreach ($rl in $reels) {
        $cx = $s * $rl[0]; $cy = $s * $rl[1]; $rr = $s * $rl[2]
        $g.FillEllipse($white, $cx - $rr, $cy - $rr, 2 * $rr, 2 * $rr)
        if ($Size -ge 32) {
            for ($k = 0; $k -lt 5; $k++) {
                $a = [Math]::PI * 2 * $k / 5 - [Math]::PI / 2
                $hr = $rr * 0.24; $hx = $cx + [Math]::Cos($a) * $rr * 0.55; $hy = $cy + [Math]::Sin($a) * $rr * 0.55
                $g.FillEllipse($hub, [single]($hx - $hr), [single]($hy - $hr), [single](2 * $hr), [single](2 * $hr))
            }
        }
        $cr = $rr * $(if ($Size -ge 32) { 0.16 } else { 0.3 })
        $g.FillEllipse($hub, $cx - $cr, $cy - $cr, 2 * $cr, 2 * $cr)
    }
    # The body, the lens and the feet.
    $bx = $s * $(if ($small) { 0.10 } else { 0.13 }); $by = $s * $(if ($small) { 0.50 } else { 0.46 })
    $bw = $s * $(if ($small) { 0.62 } else { 0.58 }); $bh = $s * $(if ($small) { 0.32 } else { 0.30 })
    $g.FillPath($white, (New-RoundRect $bx $by $bw $bh ($s * 0.05)))
    $lx = $bx + $bw - $s * 0.01; $lh = $bh * 0.58; $ly = $by + ($bh - $lh) / 2
    $g.FillPath($white, (New-RoundRect $lx $ly ($s * $(if ($small) { 0.20 } else { 0.14 })) $lh ($s * 0.03)))
    if ($Size -ge 32) {
        # A little window on the body, and the feet.
        $g.FillPath($hub, (New-RoundRect ($bx + $bw * 0.14) ($by + $bh * 0.28) ($bw * 0.34) ($bh * 0.44) ($s * 0.02)))
        $g.FillRectangle($white, $bx + $bw * 0.12, $by + $bh, $s * 0.05, $s * 0.07)
        $g.FillRectangle($white, $bx + $bw * 0.80, $by + $bh, $s * 0.05, $s * 0.07)
    }
    $g.Dispose()
    return $bmp
}
function ConvertTo-IconDib([Drawing.Bitmap]$Bmp) {
    <# A plain 32-bit bitmap entry (BITMAPINFOHEADER, rows bottom-up, then an empty AND mask). #>
    $size = $Bmp.Width
    $rect = New-Object Drawing.Rectangle 0, 0, $size, $size
    $data = $Bmp.LockBits($rect, 'ReadOnly', ([Drawing.Imaging.PixelFormat]::Format32bppArgb))
    $stride = $size * 4
    $px = New-Object byte[] ($stride * $size)
    for ($y = 0; $y -lt $size; $y++) { [Runtime.InteropServices.Marshal]::Copy([IntPtr]($data.Scan0.ToInt64() + $y * $data.Stride), $px, $y * $stride, $stride) }
    $Bmp.UnlockBits($data)
    $mask = [int]([Math]::Ceiling($size / 32.0) * 4) * $size
    $ms = New-Object IO.MemoryStream; $w = New-Object IO.BinaryWriter $ms
    $w.Write([uint32]40); $w.Write([int32]$size); $w.Write([int32]($size * 2)); $w.Write([uint16]1); $w.Write([uint16]32)
    $w.Write([uint32]0); $w.Write([uint32]($px.Length + $mask)); $w.Write([int32]0); $w.Write([int32]0); $w.Write([uint32]0); $w.Write([uint32]0)
    for ($y = $size - 1; $y -ge 0; $y--) { $w.Write($px, $y * $stride, $stride) }
    $w.Write((New-Object byte[] $mask))
    $w.Flush()
    return , $ms.ToArray()
}

$sizes = 16, 20, 24, 32, 40, 48, 64, 256
$entries = foreach ($sz in $sizes) {
    $img = New-IconImage $sz
    if ($sz -eq 256) {
        $img.Save((Join-Path $OutDir 'Cinema-Intro-Picker.png'), [Drawing.Imaging.ImageFormat]::Png)
        $ms = New-Object IO.MemoryStream
        $img.Save($ms, [Drawing.Imaging.ImageFormat]::Png)
        $bytes = $ms.ToArray()
    } else { $bytes = ConvertTo-IconDib $img }
    $img.Dispose()
    , $bytes
}
$out = New-Object IO.MemoryStream
$bw = New-Object IO.BinaryWriter $out
$bw.Write([uint16]0); $bw.Write([uint16]1); $bw.Write([uint16]$sizes.Count)
$offset = 6 + 16 * $sizes.Count
for ($i = 0; $i -lt $sizes.Count; $i++) {
    $sz = $sizes[$i]; $len = $entries[$i].Length
    $bw.Write([byte]($sz % 256)); $bw.Write([byte]($sz % 256)); $bw.Write([byte]0); $bw.Write([byte]0)
    $bw.Write([uint16]1); $bw.Write([uint16]32); $bw.Write([uint32]$len); $bw.Write([uint32]$offset)
    $offset += $len
}
foreach ($e in $entries) { $bw.Write($e) }
$bw.Flush()
[IO.File]::WriteAllBytes((Join-Path $OutDir 'Cinema-Intro-Picker.ico'), $out.ToArray())
Write-Output "Cinema-Intro-Picker.ico ($($sizes -join ', ') px) and Cinema-Intro-Picker.png in $OutDir, colour $Colour"
