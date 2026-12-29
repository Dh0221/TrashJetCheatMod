# 打包更新包 (-update.zip) 或完整离线包 (-Full)
[CmdletBinding()]
param(
    [string]$Version = "1.1.0",
    [switch]$Full
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$srcMod = Join-Path $root 'mod\TJCheatMenu'
$enabledTxt = Join-Path $srcMod 'enabled.txt'

if (-not (Test-Path -LiteralPath (Join-Path $srcMod 'Scripts\main.lua'))) {
    throw "缺少核心脚本: $srcMod\Scripts\main.lua"
}
if (-not (Test-Path -LiteralPath $enabledTxt)) {
    throw "缺少启用标记文件: $enabledTxt"
}

$releaseDir = Join-Path $root 'release'
Add-Type -AssemblyName System.IO.Compression.FileSystem

function Build-PackageZip {
    param([string]$PkgName, [bool]$IncludeRedist)

    $stagingRoot = Join-Path $releaseDir 'staging'
    $stagingPkg = Join-Path $stagingRoot $PkgName
    $outZip = Join-Path $releaseDir "$PkgName.zip"

    if (Test-Path -LiteralPath $stagingRoot) { Remove-Item -LiteralPath $stagingRoot -Recurse -Force }
    if (Test-Path -LiteralPath $outZip) { Remove-Item -LiteralPath $outZip -Force }

    New-Item -ItemType Directory -Path (Join-Path $stagingPkg 'mod') -Force | Out-Null
    Copy-Item -LiteralPath $srcMod -Destination (Join-Path $stagingPkg 'mod\TJCheatMenu') -Recurse -Force

    # 仅打包文档与 Mod 本体；如果本地存在运行时生成的 config.lua 也不带入发行包
    $staleCfg = Join-Path $stagingPkg 'mod\TJCheatMenu\config.lua'
    if (Test-Path -LiteralPath $staleCfg) { Remove-Item -LiteralPath $staleCfg -Force }

    foreach ($f in @('README.md', 'LICENSE')) {
        $src = Join-Path $root $f
        if (-not (Test-Path -LiteralPath $src)) { throw "缺少必要文件: $src" }
        Copy-Item -LiteralPath $src -Destination (Join-Path $stagingPkg $f) -Force
    }

    if ($IncludeRedist) {
        $ue4ssZip = Join-Path $root 'redist\UE4SS_v4.0.0.zip'
        $ue4ssLic = Join-Path $root 'redist\LICENSE-UE4SS.txt'
        if (-not (Test-Path -LiteralPath $ue4ssZip)) {
            throw "生成完整包需要本地存在 $ue4ssZip"
        }
        New-Item -ItemType Directory -Path (Join-Path $stagingPkg 'redist') -Force | Out-Null
        Copy-Item -LiteralPath $ue4ssZip -Destination (Join-Path $stagingPkg 'redist\UE4SS_v4.0.0.zip') -Force
        if (Test-Path -LiteralPath $ue4ssLic) {
            Copy-Item -LiteralPath $ue4ssLic -Destination (Join-Path $stagingPkg 'redist\LICENSE-UE4SS.txt') -Force
        }
        foreach ($f in @('Install.bat', 'Install.ps1', 'Uninstall.bat', 'Uninstall.ps1')) {
            $src = Join-Path $root $f
            if (Test-Path -LiteralPath $src) {
                Copy-Item -LiteralPath $src -Destination (Join-Path $stagingPkg $f) -Force
            }
        }
    }

    [IO.Compression.ZipFile]::CreateFromDirectory($stagingRoot, $outZip, [IO.Compression.CompressionLevel]::Optimal, $false)
    Remove-Item -LiteralPath $stagingRoot -Recurse -Force

    $zipInfo = Get-Item -LiteralPath $outZip
    $hash = (Get-FileHash -LiteralPath $outZip -Algorithm SHA256).Hash
    Write-Host "打包完成: $outZip" -ForegroundColor Green
    Write-Host ("  大小: {0} bytes ({1:N2} KB)" -f $zipInfo.Length, ($zipInfo.Length / 1KB))
    Write-Host "  SHA256: $hash"
}

Build-PackageZip -PkgName "TJCheatMenu-v$Version-update" -IncludeRedist $false
if ($Full) {
    Build-PackageZip -PkgName "TJCheatMenu-v$Version-full" -IncludeRedist $true
}
