# 打包完整离线发布包 (包含 RE-UE4SS v4.0.0 与一键安装脚本)
[CmdletBinding()]
param(
    [string]$Version = "1.0.0"
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$srcMod = Join-Path $root 'mod\TJCheatMenu'
$ue4ssZip = Join-Path $root 'redist\UE4SS_v4.0.0.zip'
$ue4ssLic = Join-Path $root 'redist\LICENSE-UE4SS.txt'

if (-not (Test-Path -LiteralPath (Join-Path $srcMod 'Scripts\main.lua'))) {
    throw "缺少核心脚本: $srcMod\Scripts\main.lua"
}
if (-not (Test-Path -LiteralPath $ue4ssZip)) {
    throw "缺少离线包依赖: $ue4ssZip"
}

$releaseDir = Join-Path $root 'release'
$pkgName = "TJCheatMenu-v$Version"
$stagingRoot = Join-Path $releaseDir 'staging'
$stagingPkg = Join-Path $stagingRoot $pkgName
$outZip = Join-Path $releaseDir "$pkgName.zip"

if (Test-Path -LiteralPath $stagingRoot) { Remove-Item -LiteralPath $stagingRoot -Recurse -Force }
if (Test-Path -LiteralPath $outZip) { Remove-Item -LiteralPath $outZip -Force }

New-Item -ItemType Directory -Path (Join-Path $stagingPkg 'mod') -Force | Out-Null
New-Item -ItemType Directory -Path (Join-Path $stagingPkg 'redist') -Force | Out-Null

Copy-Item -LiteralPath $srcMod -Destination (Join-Path $stagingPkg 'mod\TJCheatMenu') -Recurse -Force
Copy-Item -LiteralPath $ue4ssZip -Destination (Join-Path $stagingPkg 'redist\UE4SS_v4.0.0.zip') -Force
if (Test-Path -LiteralPath $ue4ssLic) {
    Copy-Item -LiteralPath $ue4ssLic -Destination (Join-Path $stagingPkg 'redist\LICENSE-UE4SS.txt') -Force
}

foreach ($f in @('Install.bat', 'Install.ps1', 'Uninstall.bat', 'Uninstall.ps1', 'README.md', 'LICENSE')) {
    $src = Join-Path $root $f
    if (-not (Test-Path -LiteralPath $src)) {
        throw "缺少必要发布文件: $src"
    }
    Copy-Item -LiteralPath $src -Destination (Join-Path $stagingPkg $f) -Force
}

Add-Type -AssemblyName System.IO.Compression.FileSystem
[IO.Compression.ZipFile]::CreateFromDirectory($stagingRoot, $outZip, [IO.Compression.CompressionLevel]::Optimal, $false)

Remove-Item -LiteralPath $stagingRoot -Recurse -Force

$zipInfo = Get-Item -LiteralPath $outZip
$hash = (Get-FileHash -LiteralPath $outZip -Algorithm SHA256).Hash
Write-Host "打包完成: $outZip" -ForegroundColor Green
Write-Host ("  大小: {0} bytes ({1:N2} MB)" -f $zipInfo.Length, ($zipInfo.Length / 1MB))
Write-Host "  SHA256: $hash"
