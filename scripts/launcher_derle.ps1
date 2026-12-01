# AfuDeskLauncher.exe dosyasini .NET Framework 4 csc.exe ile derler.
# Kullanim: powershell -NoProfile -ExecutionPolicy Bypass -File scripts/launcher_derle.ps1 [-OutPath <yol>]
param(
    [string]$OutPath
)

$ErrorActionPreference = 'Stop'
$kok = Split-Path $PSScriptRoot -Parent
if ([string]::IsNullOrWhiteSpace($OutPath)) {
    $OutPath = Join-Path $kok 'dist\AfuDeskLauncher.exe'
}

$csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path -LiteralPath $csc -PathType Leaf)) {
    $csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe'
}
if (-not (Test-Path -LiteralPath $csc -PathType Leaf)) {
    throw "csc.exe bulunamadi: $csc"
}

$kaynak = Join-Path $kok 'app\windows\launcher\AfuDeskLauncher.cs'
$ikon = Join-Path $kok 'app\windows\runner\resources\app_icon.ico'
$ciktiKlasoru = Split-Path -Parent ([IO.Path]::GetFullPath($OutPath))
if (-not (Test-Path -LiteralPath $ciktiKlasoru)) {
    New-Item -ItemType Directory -Force -Path $ciktiKlasoru | Out-Null
}

$args = @(
    '/nologo',
    '/optimize+',
    '/target:winexe',
    '/platform:anycpu',
    '/r:System.IO.Compression.dll',
    '/r:System.IO.Compression.FileSystem.dll',
    '/r:System.Web.Extensions.dll',
    "/out:$OutPath"
)
if (Test-Path -LiteralPath $ikon -PathType Leaf) {
    $args += "/win32icon:$ikon"
}
$args += $kaynak

& $csc @args
if ($LASTEXITCODE -ne 0) {
    throw "AfuDeskLauncher derlemesi basarisiz (cikis kodu: $LASTEXITCODE)"
}
if (-not (Test-Path -LiteralPath $OutPath -PathType Leaf)) {
    throw "Cikti olusmadi: $OutPath"
}
Write-Output "Derlendi: $OutPath"
