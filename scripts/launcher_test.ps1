# AfuDeskLauncher birim ve entegrasyon testlerini derler, calistirir ve winexe derlemesini dogrular.
# Kullanim: powershell -NoProfile -ExecutionPolicy Bypass -File scripts/launcher_test.ps1
$ErrorActionPreference = 'Stop'
$kok = Split-Path $PSScriptRoot -Parent

$csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
if (-not (Test-Path -LiteralPath $csc -PathType Leaf)) {
    $csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe'
}
if (-not (Test-Path -LiteralPath $csc -PathType Leaf)) {
    throw "csc.exe bulunamadi: $csc"
}

$dist = Join-Path $kok 'dist'
New-Item -ItemType Directory -Force -Path $dist | Out-Null

$testExe = Join-Path $dist 'AfuDeskLauncherTests.exe'
$launcherCs = Join-Path $kok 'app\windows\launcher\AfuDeskLauncher.cs'
$testsCs = Join-Path $kok 'app\windows\launcher\AfuDeskLauncherTests.cs'

& $csc /nologo /debug+ /target:exe /platform:anycpu /main:AfuDeskLauncherTests.TestRunner `
    /r:System.IO.Compression.dll /r:System.IO.Compression.FileSystem.dll /r:System.Web.Extensions.dll `
    "/out:$testExe" $launcherCs $testsCs
if ($LASTEXITCODE -ne 0) {
    throw "Test derlemesi basarisiz (cikis kodu: $LASTEXITCODE)"
}

& $testExe
if ($LASTEXITCODE -ne 0) {
    throw "Launcher testleri basarisiz (cikis kodu: $LASTEXITCODE)"
}

& (Join-Path $PSScriptRoot 'launcher_derle.ps1') -OutPath (Join-Path $dist 'AfuDeskLauncher.exe')
if ($LASTEXITCODE -ne 0) {
    throw "Production launcher derlemesi basarisiz"
}
