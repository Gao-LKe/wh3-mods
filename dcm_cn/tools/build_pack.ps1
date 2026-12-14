param(
    [string]$SrcDir = "$PSScriptRoot\..\src",
    [string]$OutPack = "$PSScriptRoot\..\dist\!pwd5032_dynamic_movement_cn.pack"
)

$ErrorActionPreference = "Stop"

$srcFull = (Resolve-Path $SrcDir).Path
$outFull = [System.IO.Path]::GetFullPath($OutPack)
$outDir = [System.IO.Path]::GetDirectoryName($outFull)
if (-not (Test-Path $outDir)) {
    New-Item -ItemType Directory -Force -Path $outDir | Out-Null
}

$files = Get-ChildItem -Path $srcFull -Recurse -File | Sort-Object FullName
if ($files.Count -eq 0) {
    throw "源码目录为空: $srcFull"
}

$indexStream = New-Object System.IO.MemoryStream
$indexWriter = New-Object System.IO.BinaryWriter($indexStream)
$dataStream = New-Object System.IO.MemoryStream
$utf8 = New-Object System.Text.UTF8Encoding($false)

foreach ($f in $files) {
    $rel = $f.FullName.Substring($srcFull.Length).TrimStart('\', '/').Replace('/', '\')
    $bytes = [System.IO.File]::ReadAllBytes($f.FullName)
    $relBytes = $utf8.GetBytes($rel)

    $indexWriter.Write([uint32]$bytes.Length)
    $indexWriter.Write([byte]0) # uncompressed
    $indexWriter.Write($relBytes)
    $indexWriter.Write([byte]0) # NUL terminator

    $dataStream.Write($bytes, 0, $bytes.Length)
}

$indexBytes = $indexStream.ToArray()
$dataBytes = $dataStream.ToArray()
$unixTs = [uint32][DateTimeOffset]::UtcNow.ToUnixTimeSeconds()

$packStream = New-Object System.IO.MemoryStream
$packWriter = New-Object System.IO.BinaryWriter($packStream)
$packWriter.Write([System.Text.Encoding]::ASCII.GetBytes("PFH5"))
$packWriter.Write([uint32]3)                 # PFH_TYPE_MOD
$packWriter.Write([uint32]0)                 # dep_count
$packWriter.Write([uint32]0)                 # dep_size
$packWriter.Write([uint32]$files.Count)      # file_count
$packWriter.Write([uint32]$indexBytes.Length)# index_size
$packWriter.Write($unixTs)                   # header_timestamp
$packWriter.Write($indexBytes)
$packWriter.Write($dataBytes)

[System.IO.File]::WriteAllBytes($outFull, $packStream.ToArray())
Write-Host "Built: $outFull ($($files.Count) files, $($packStream.Length) bytes)"
