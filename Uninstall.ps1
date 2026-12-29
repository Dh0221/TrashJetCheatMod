# TJCheatMenu - 一键卸载脚本 (保留 UE4SS 与其他 Mod)
[CmdletBinding()]
param(
    [string]$GameDir,
    [switch]$NoPause
)

$ErrorActionPreference = 'Stop'

$candidates = @()
if ($GameDir) { $candidates += $GameDir }
$candidates += @(
    'D:\Steam\steamapps\common\ALL PASSENGERS BUCKLE UP Demo',
    'C:\Program Files (x86)\Steam\steamapps\common\ALL PASSENGERS BUCKLE UP Demo'
)
$regPath = (Get-ItemProperty -Path 'HKCU:\Software\Valve\Steam' -Name 'SteamPath' -ErrorAction SilentlyContinue).SteamPath
if ($regPath) {
    $candidates += (Join-Path $regPath.Replace('/', '\') 'steamapps\common\ALL PASSENGERS BUCKLE UP Demo')
}

$gameRoot = $null
foreach ($c in ($candidates | Select-Object -Unique)) {
    if ($c -and (Test-Path -LiteralPath (Join-Path $c 'TrashJet\Binaries\Win64\TrashJet-Win64-Shipping.exe'))) {
        $gameRoot = $c
        break
    }
}

if (-not $gameRoot) {
    Write-Host "未找到游戏目录，请使用 -GameDir 指定。" -ForegroundColor Red
    if (-not $NoPause) { Read-Host "按回车键退出" }
    exit 1
}

$modsDir = Join-Path $gameRoot 'TrashJet\Binaries\Win64\ue4ss\Mods'
$targetMod = Join-Path $modsDir 'TJCheatMenu'
if (Test-Path -LiteralPath $targetMod) {
    Remove-Item -LiteralPath $targetMod -Recurse -Force
    Write-Host "已删除 Mod 目录: $targetMod"
}

$modsTxt = Join-Path $modsDir 'mods.txt'
if (Test-Path -LiteralPath $modsTxt) {
    $lines = (Get-Content -LiteralPath $modsTxt) | Where-Object { $_ -notmatch '^\s*TJCheatMenu\s*:' }
    [IO.File]::WriteAllLines($modsTxt, [string[]]$lines, [Text.Encoding]::ASCII)
    Write-Host "已从 mods.txt 移除 TJCheatMenu。"
}

Write-Host "TJCheatMenu 卸载完成。" -ForegroundColor Green
if (-not $NoPause) { Read-Host "按回车键退出" }
exit 0
