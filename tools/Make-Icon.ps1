<#
.SYNOPSIS
    Draws Video Joiner and Splitter's icon: a white film strip cut in two, on a solid forest-green tile.

.DESCRIPTION
    Writes assets\Video-Joiner-and-Splitter.ico (16, 20, 24, 32, 40, 48, 64 and 256 pixels, each drawn at its own
    size so the small ones stay sharp) and assets\Video-Joiner-and-Splitter.png (256 pixels, for the README and
    About box). The tile fills the whole square, so the taskbar icon is full size and solid. Sizes up to 64 px are
    stored as plain bitmaps, not PNG: Windows' taskbar can show small PNG entries blank or washed out.

.EXAMPLE
    .\tools\Make-Icon.ps1 -Colour '#2E7D32'

.NOTES
    Copyright (c) 2026 Jason Rhodes - MIT licence (see LICENSE)
#>

#Requires -Version 5.1
[CmdletBinding()]
param(
    [ValidatePattern('^#[0-9A-Fa-f]{6}$')][string]$Colour = '#2E7D32',
    [string]$OutDir
)

$ErrorActionPreference = 'Stop'
if (-not $OutDir) { $OutDir = Join-Path (Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)) 'assets' }
Add-Type -AssemblyName System.Drawing
$base = 'Video-Joiner-and-Splitter'

function New-RoundRect([single]$X, [single]$Y, [single]$W, [single]$H, [single]$R) {
    $p = New-Object Drawing.Drawing2D.GraphicsPath
    if ($R -le 0.5) { $p.AddRectangle((New-Object Drawing.RectangleF $X, $Y, $W, $H)); return $p }
    $d = 2 * $R
    $p.AddArc($X, $Y, $d, $d, 180, 90); $p.AddArc($X + $W - $d, $Y, $d, $d, 270, 90)
    $p.AddArc($X + $W - $d, $Y + $H - $d, $d, $d, 0, 90); $p.AddArc($X, $Y + $H - $d, $d, $d, 90, 90); $p.CloseFigure()
    return $p
}

function New-IconImage([int]$Size) {
    $bmp = New-Object Drawing.Bitmap $Size, $Size, ([Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'; $g.PixelOffsetMode = 'HighQuality'
    $g.Clear([Drawing.Color]::Transparent)
    $s = [single]$Size
    $c = [Drawing.ColorTranslator]::FromHtml($Colour)
    $top  = [Drawing.Color]::FromArgb(255, [Math]::Min(255, $c.R + 28), [Math]::Min(255, $c.G + 28), [Math]::Min(255, $c.B + 28))
    $dark = [Drawing.Color]::FromArgb(255, [int]($c.R * 0.75), [int]($c.G * 0.75), [int]($c.B * 0.75))
    $small = $Size -le 24

    # The tile: the whole square, rounded corners (less rounded when tiny, so the corners stay filled).
    $r = if ($small) { $s * 0.16 } else { $s * 0.2 }
    $brush = New-Object Drawing.Drawing2D.LinearGradientBrush (New-Object Drawing.RectangleF 0, 0, $s, $s), $top, $c, 90.0
    $g.FillPath($brush, (New-RoundRect 0 0 $s $s $r))

    # The film strip: a white band across the middle, tilted a little, cut in two by a slanted gap.
    $bandH = if ($small) { [Math]::Round($s * 0.44) } else { $s * 0.38 }
    $by = if ($small) { [Math]::Round(($s - $bandH) / 2) } else { ($s - $bandH) / 2 }
    $bx = if ($small) { 1 } else { $s * 0.06 }; $bw = $s - 2 * $bx
    $gap = if ($small) { [Math]::Max(2.0, $s * 0.13) } else { $s * 0.09 }
    $slant = if ($small) { [Math]::Max(1.0, $bandH * 0.2) } else { $bandH * 0.32 }
    $mid = $s / 2
    if ($Size -ge 40) { $g.TranslateTransform($mid, $mid); $g.RotateTransform(-10); $g.TranslateTransform(-$mid, -$mid) }
    $white = [Drawing.Brushes]::White
    $leftPiece = New-Object Drawing.Drawing2D.GraphicsPath
    $leftPiece.AddPolygon([Drawing.PointF[]]@(
            (New-Object Drawing.PointF ([single]$bx), ([single]$by)),
            (New-Object Drawing.PointF ([single]($mid - $gap / 2 + $slant / 2)), ([single]$by)),
            (New-Object Drawing.PointF ([single]($mid - $gap / 2 - $slant / 2)), ([single]($by + $bandH))),
            (New-Object Drawing.PointF ([single]$bx), ([single]($by + $bandH)))))
    $rightPiece = New-Object Drawing.Drawing2D.GraphicsPath
    $rightPiece.AddPolygon([Drawing.PointF[]]@(
            (New-Object Drawing.PointF ([single]($mid + $gap / 2 + $slant / 2)), ([single]$by)),
            (New-Object Drawing.PointF ([single]($bx + $bw)), ([single]$by)),
            (New-Object Drawing.PointF ([single]($bx + $bw)), ([single]($by + $bandH))),
            (New-Object Drawing.PointF ([single]($mid + $gap / 2 - $slant / 2)), ([single]($by + $bandH)))))
    $g.FillPath($white, $leftPiece); $g.FillPath($white, $rightPiece)

    # Sprocket holes along both edges of the strip, and a picture frame in each piece (bigger sizes only).
    $holeBrush = New-Object Drawing.SolidBrush $dark
    if ($Size -ge 20) {
        $hs = [Math]::Max(1.5, $s * 0.06); $edge = [Math]::Max(1.0, $s * 0.045)
        $xs = if ($Size -ge 40) { 0.14, 0.24, 0.34, 0.64, 0.74, 0.84 } else { 0.15, 0.32, 0.66, 0.83 }
        foreach ($fx in $xs) {
            $hx = $s * $fx - $hs / 2
            $g.FillRectangle($holeBrush, [single]$hx, [single]($by + $edge), [single]$hs, [single]$hs)
            $g.FillRectangle($holeBrush, [single]$hx, [single]($by + $bandH - $edge - $hs), [single]$hs, [single]$hs)
        }
        if ($Size -ge 40) {
            $fh = $bandH - 2 * ($edge + $hs) - $s * 0.07
            $fy = $by + ($bandH - $fh) / 2
            $fw = $s * 0.22
            $fp = New-Object Drawing.SolidBrush ([Drawing.Color]::FromArgb(255, [Math]::Min(255, $c.R + 70), [Math]::Min(255, $c.G + 90), [Math]::Min(255, $c.B + 70)))
            $g.FillPath($fp, (New-RoundRect ([single]($s * 0.14)) ([single]$fy) ([single]$fw) ([single]$fh) ([single]($s * 0.02))))
            $g.FillPath($fp, (New-RoundRect ([single]($s * 0.64)) ([single]$fy) ([single]$fw) ([single]$fh) ([single]($s * 0.02))))
        }
    } else {
        # 16 px: one dark line of "holes" along each edge.
        $g.FillRectangle($holeBrush, [single]($bx + 1), [single]($by + 1), [single]($mid - $gap / 2 - $bx - 2), [single]1)
        $g.FillRectangle($holeBrush, [single]($bx + 1), [single]($by + $bandH - 2), [single]($mid - $gap / 2 - $bx - 3), [single]1)
        $g.FillRectangle($holeBrush, [single]($mid + $gap / 2 + 1), [single]($by + 1), [single]($bx + $bw - $mid - $gap / 2 - 2), [single]1)
        $g.FillRectangle($holeBrush, [single]($mid + $gap / 2), [single]($by + $bandH - 2), [single]($bx + $bw - $mid - $gap / 2 - 1), [single]1)
    }
    $g.Dispose()
    return $bmp
}

function Get-IconEntryBytes([Drawing.Bitmap]$Bmp, [int]$Size) {
    if ($Size -gt 64) {
        $ms = New-Object IO.MemoryStream
        $Bmp.Save($ms, [Drawing.Imaging.ImageFormat]::Png)
        return , $ms.ToArray()
    }
    # A plain 32-bit bitmap (BITMAPINFOHEADER, rows bottom-up, then an empty AND mask).
    $rect = New-Object Drawing.Rectangle 0, 0, $Size, $Size
    $data = $Bmp.LockBits($rect, 'ReadOnly', ([Drawing.Imaging.PixelFormat]::Format32bppArgb))
    $stride = $Size * 4
    $px = New-Object byte[] ($stride * $Size)
    for ($y = 0; $y -lt $Size; $y++) { [Runtime.InteropServices.Marshal]::Copy([IntPtr]($data.Scan0.ToInt64() + $y * $data.Stride), $px, $y * $stride, $stride) }
    $Bmp.UnlockBits($data)
    $mask = [int]([math]::Ceiling($Size / 32.0) * 4) * $Size
    $ms = New-Object IO.MemoryStream; $w = New-Object IO.BinaryWriter $ms
    $w.Write([uint32]40); $w.Write([int32]$Size); $w.Write([int32]($Size * 2)); $w.Write([uint16]1); $w.Write([uint16]32)
    $w.Write([uint32]0); $w.Write([uint32]($px.Length + $mask)); $w.Write([int32]0); $w.Write([int32]0); $w.Write([uint32]0); $w.Write([uint32]0)
    for ($y = $Size - 1; $y -ge 0; $y--) { $w.Write($px, $y * $stride, $stride) }
    $w.Write((New-Object byte[] $mask))
    $w.Flush()
    return , $ms.ToArray()
}

$sizes = 16, 20, 24, 32, 40, 48, 64, 256
$entries = foreach ($sz in $sizes) {
    $img = New-IconImage $sz
    if ($sz -eq 256) { $img.Save((Join-Path $OutDir "$base.png"), [Drawing.Imaging.ImageFormat]::Png) }
    , (Get-IconEntryBytes $img $sz)
    $img.Dispose()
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
foreach ($e in $entries) { $bw.Write([byte[]]$e) }
$bw.Flush()
[IO.File]::WriteAllBytes((Join-Path $OutDir "$base.ico"), $out.ToArray())
Write-Output "$base.ico ($($sizes -join ', ') px) and $base.png in $OutDir, colour $Colour"


