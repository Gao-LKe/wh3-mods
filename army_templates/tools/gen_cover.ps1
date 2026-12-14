param(
    [string]$OutPath = "$PSScriptRoot\..\dist\!army_templates.png"
)

$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.Drawing

$w = 512
$h = 512
$b = 26
$wb = $w - $b
$hb = $h - $b

$bmp = New-Object System.Drawing.Bitmap($w, $h)
$g = [System.Drawing.Graphics]::FromImage($bmp)
$g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
$g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::AntiAliasGridFit

# 1. 暖金色羊皮纸底 + 径向暗角
$pathBg = New-Object System.Drawing.Drawing2D.GraphicsPath
$pathBg.AddEllipse(-90, -90, $w + 180, $h + 180)
$pgb = New-Object System.Drawing.Drawing2D.PathGradientBrush($pathBg)
$pgb.CenterColor = [System.Drawing.Color]::FromArgb(255, 250, 228, 146)
$pgb.SurroundColors = [System.Drawing.Color[]]@([System.Drawing.Color]::FromArgb(255, 142, 80, 16))
$g.FillRectangle($pgb, 0, 0, $w, $h)
$pgb.Dispose()
$pathBg.Dispose()

# 细腻羊皮纸斑驳质感
$rng = New-Object System.Random(108)
for ($i = 0; $i -lt 3500; $i++) {
    $px = $rng.Next($b, $wb)
    $py = $rng.Next($b, $hb)
    $sz = $rng.Next(2, 9)
    $alpha = $rng.Next(7, 24)
    if ($rng.Next(2) -eq 0) {
        $br = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb($alpha, 108, 54, 8))
    } else {
        $br = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb($alpha, 255, 246, 205))
    }
    $g.FillEllipse($br, $px, $py, $sz, $sz)
    $br.Dispose()
}

# 2. 经典斜角立体金色相框
[System.Drawing.Point[]]$topPoly = @(
    [System.Drawing.Point]::new(0, 0),
    [System.Drawing.Point]::new($w, 0),
    [System.Drawing.Point]::new($wb, $b),
    [System.Drawing.Point]::new($b, $b)
)
[System.Drawing.Point[]]$botPoly = @(
    [System.Drawing.Point]::new($b, $hb),
    [System.Drawing.Point]::new($wb, $hb),
    [System.Drawing.Point]::new($w, $h),
    [System.Drawing.Point]::new(0, $h)
)
[System.Drawing.Point[]]$leftPoly = @(
    [System.Drawing.Point]::new(0, 0),
    [System.Drawing.Point]::new($b, $b),
    [System.Drawing.Point]::new($b, $hb),
    [System.Drawing.Point]::new(0, $h)
)
[System.Drawing.Point[]]$rightPoly = @(
    [System.Drawing.Point]::new($wb, $b),
    [System.Drawing.Point]::new($w, 0),
    [System.Drawing.Point]::new($w, $h),
    [System.Drawing.Point]::new($wb, $hb)
)

$brTop = New-Object System.Drawing.Drawing2D.LinearGradientBrush(
    [System.Drawing.Point]::new(0, 0), [System.Drawing.Point]::new($w, 0),
    [System.Drawing.Color]::FromArgb(255, 255, 242, 148),
    [System.Drawing.Color]::FromArgb(255, 212, 152, 24)
)
$brBot = New-Object System.Drawing.Drawing2D.LinearGradientBrush(
    [System.Drawing.Point]::new(0, $h), [System.Drawing.Point]::new($w, $h),
    [System.Drawing.Color]::FromArgb(255, 165, 102, 14),
    [System.Drawing.Color]::FromArgb(255, 248, 204, 72)
)
$brLeft = New-Object System.Drawing.Drawing2D.LinearGradientBrush(
    [System.Drawing.Point]::new(0, 0), [System.Drawing.Point]::new(0, $h),
    [System.Drawing.Color]::FromArgb(255, 255, 232, 126),
    [System.Drawing.Color]::FromArgb(255, 148, 86, 12)
)
$brRight = New-Object System.Drawing.Drawing2D.LinearGradientBrush(
    [System.Drawing.Point]::new($w, 0), [System.Drawing.Point]::new($w, $h),
    [System.Drawing.Color]::FromArgb(255, 208, 145, 20),
    [System.Drawing.Color]::FromArgb(255, 255, 228, 105)
)

$g.FillPolygon($brTop, $topPoly)
$g.FillPolygon($brBot, $botPoly)
$g.FillPolygon($brLeft, $leftPoly)
$g.FillPolygon($brRight, $rightPoly)
$brTop.Dispose(); $brBot.Dispose(); $brLeft.Dispose(); $brRight.Dispose()

# 内侧压暗细框
$innerPen = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(185, 92, 48, 8), 3)
$g.DrawRectangle($innerPen, $b, $b, $w - 2 * $b, $h - 2 * $b)
$innerPen.Dispose()

# 3. 渐变+投影文字绘制
function Draw-StyledText {
    param(
        [System.Drawing.Graphics]$Graphics,
        [string]$Text,
        [string]$FontFamilyName,
        [float]$SizePx,
        [float]$YCenter
    )
    $sf = New-Object System.Drawing.StringFormat
    $sf.Alignment = [System.Drawing.StringAlignment]::Center
    $sf.LineAlignment = [System.Drawing.StringAlignment]::Center

    $rectTop = [float]($YCenter - 65)
    $rect = New-Object System.Drawing.RectangleF(28, $rectTop, 456, 130)
    $path = New-Object System.Drawing.Drawing2D.GraphicsPath
    $ff = New-Object System.Drawing.FontFamily($FontFamilyName)
    $path.AddString($Text, $ff, [int][System.Drawing.FontStyle]::Bold, $SizePx, $rect, $sf)

    # 柔和阴影
    $shadowMatrix = New-Object System.Drawing.Drawing2D.Matrix
    $shadowMatrix.Translate(4, 5)
    $shadowPath = $path.Clone()
    $shadowPath.Transform($shadowMatrix)
    $shadowBrush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(175, 58, 28, 5))
    $Graphics.FillPath($shadowBrush, $shadowPath)

    # 细腻外描边
    $outlinePen = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(145, 82, 44, 8), 3.0)
    $outlinePen.LineJoin = [System.Drawing.Drawing2D.LineJoin]::Round
    $Graphics.DrawPath($outlinePen, $path)

    # 白 -> 淡金垂直渐变（留出上下余量避免 p/g/y 下伸部回卷）
    $gradTop = [float]($YCenter - ($SizePx * 0.65))
    $gradBot = [float]($YCenter + ($SizePx * 0.75))
    $textBrush = New-Object System.Drawing.Drawing2D.LinearGradientBrush(
        [System.Drawing.PointF]::new(0, $gradTop),
        [System.Drawing.PointF]::new(0, $gradBot),
        [System.Drawing.Color]::FromArgb(255, 255, 255, 252),
        [System.Drawing.Color]::FromArgb(255, 246, 210, 112)
    )
    $Graphics.FillPath($textBrush, $path)

    $textBrush.Dispose(); $outlinePen.Dispose(); $shadowBrush.Dispose()
    $shadowPath.Dispose(); $shadowMatrix.Dispose(); $path.Dispose(); $ff.Dispose(); $sf.Dispose()
}

# 上部中文
Draw-StyledText -Graphics $g -Text "军队模板" -FontFamilyName "Microsoft YaHei" -SizePx 78 -YCenter 158

# 中间细分割线
$linePen = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(150, 118, 64, 14), 3)
$g.DrawLine($linePen, 92, 232, 420, 232)
$linePen.Dispose()

# 下部英文
Draw-StyledText -Graphics $g -Text "ARMY" -FontFamilyName "Segoe UI" -SizePx 76 -YCenter 308
Draw-StyledText -Graphics $g -Text "Templates" -FontFamilyName "Segoe UI" -SizePx 64 -YCenter 386

$outFull = [System.IO.Path]::GetFullPath($OutPath)
$outDir = [System.IO.Path]::GetDirectoryName($outFull)
if (-not (Test-Path $outDir)) {
    New-Item -ItemType Directory -Force -Path $outDir | Out-Null
}
$bmp.Save($outFull, [System.Drawing.Imaging.ImageFormat]::Png)
$g.Dispose()
$bmp.Dispose()
Get-Item $outFull | Select-Object FullName, Length
