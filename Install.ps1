# TJCheatMenu - 《胡闹航班 / ALL PASSENGERS BUCKLE UP》一键安装脚本
[CmdletBinding()]
param(
    [string]$GameDir,
    [switch]$NoPause
)

$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot

function Find-TrashJetRoot {
    param([string]$Explicit)
    if ($Explicit -and (Test-Path -LiteralPath (Join-Path $Explicit 'TrashJet\Binaries\Win64\TrashJet-Win64-Shipping.exe'))) {
        return $Explicit
    }
    $candidates = @(
        'D:\Steam\steamapps\common\ALL PASSENGERS BUCKLE UP Demo',
        'C:\Program Files (x86)\Steam\steamapps\common\ALL PASSENGERS BUCKLE UP Demo'
    )
    $regPath = (Get-ItemProperty -Path 'HKCU:\Software\Valve\Steam' -Name 'SteamPath' -ErrorAction SilentlyContinue).SteamPath
    if ($regPath) {
        $steamRoot = $regPath.Replace('/', '\')
        $vdf = Join-Path $steamRoot 'steamapps\libraryfolders.vdf'
        if (Test-Path -LiteralPath $vdf) {
            $raw = Get-Content -LiteralPath $vdf -Raw
            foreach ($m in [regex]::Matches($raw, '"path"\s+"([^"]+)"')) {
                $lib = $m.Groups[1].Value.Replace('\\', '\')
                $candidates += (Join-Path $lib 'steamapps\common\ALL PASSENGERS BUCKLE UP Demo')
            }
        }
        $candidates += (Join-Path $steamRoot 'steamapps\common\ALL PASSENGERS BUCKLE UP Demo')
    }
    foreach ($c in ($candidates | Select-Object -Unique)) {
        if ($c -and (Test-Path -LiteralPath (Join-Path $c 'TrashJet\Binaries\Win64\TrashJet-Win64-Shipping.exe'))) {
            return $c
        }
    }
    return $null
}

try {
    $gameRoot = Find-TrashJetRoot -Explicit $GameDir
    if (-not $gameRoot) {
        throw "未找到《ALL PASSENGERS BUCKLE UP Demo》安装目录，请通过 -GameDir 指定。"
    }
    $win64 = Join-Path $gameRoot 'TrashJet\Binaries\Win64'
    $ue4ssDir = Join-Path $win64 'ue4ss'
    $srcMod = Join-Path $root 'mod\TJCheatMenu'
    if (-not (Test-Path -LiteralPath (Join-Path $srcMod 'Scripts\main.lua'))) {
        throw "Mod 源文件不完整: 缺少 $srcMod\Scripts\main.lua"
    }

    # 1. 若缺少 RE-UE4SS 则从 redist 解压；若本地无 ZIP 则自动下载官方 v4.0.0
    $hasUe4ss = (Test-Path -LiteralPath (Join-Path $ue4ssDir 'UE4SS.dll')) -and (Test-Path -LiteralPath (Join-Path $win64 'dwmapi.dll'))
    if (-not $hasUe4ss) {
        $redistDir = Join-Path $root 'redist'
        if (-not (Test-Path -LiteralPath $redistDir)) {
            New-Item -ItemType Directory -Path $redistDir -Force | Out-Null
        }
        $zip = Join-Path $redistDir 'UE4SS_v4.0.0.zip'
        if (-not (Test-Path -LiteralPath $zip)) {
            $url = 'https://github.com/UE4SS-RE/RE-UE4SS/releases/download/v4.0.0/UE4SS_v4.0.0.zip'
            Write-Host "本地未找到 UE4SS_v4.0.0.zip，正在从 GitHub 自动下载 RE-UE4SS v4.0.0 ..."
            & curl.exe -L --fail --retry 3 -o $zip $url
            if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $zip)) {
                throw "自动下载 RE-UE4SS v4.0.0 失败，请前往 Releases 页面下载完整离线包。"
            }
        }
        Write-Host "正在解压 RE-UE4SS v4.0.0 到 $win64 ..."
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [IO.Compression.ZipFile]::ExtractToDirectory($zip, $win64)

        $iniPath = Join-Path $ue4ssDir 'UE4SS-settings.ini'
        if (Test-Path -LiteralPath $iniPath) {
            $iniRaw = [IO.File]::ReadAllText($iniPath)
            $iniNew = $iniRaw -replace 'EnableHotReloadSystem\s*=\s*0', 'EnableHotReloadSystem = 1'
            if ($iniNew -ne $iniRaw) {
                [IO.File]::WriteAllText($iniPath, $iniNew, [Text.Encoding]::ASCII)
            }
        }
    }

    # 2. 部署 TJCheatMenu
    $modsDir = Join-Path $ue4ssDir 'Mods'
    if (-not (Test-Path -LiteralPath $modsDir)) {
        New-Item -ItemType Directory -Path $modsDir -Force | Out-Null
    }
    $destMod = Join-Path $modsDir 'TJCheatMenu'
    if (Test-Path -LiteralPath $destMod) {
        Remove-Item -LiteralPath $destMod -Recurse -Force
    }
    Copy-Item -LiteralPath $srcMod -Destination $destMod -Recurse -Force

    $enabledFile = Join-Path $destMod 'enabled.txt'
    if (-not (Test-Path -LiteralPath $enabledFile)) {
        New-Item -ItemType File -Path $enabledFile -Force | Out-Null
    }

    # 2.5 清理临时反射导出器 TJReflectDumper（防止因 enabled.txt 自动启动）
    $dumperDir = Join-Path $modsDir 'TJReflectDumper'
    if (Test-Path -LiteralPath $dumperDir) {
        Remove-Item -LiteralPath $dumperDir -Recurse -Force
    }

    # 3. 更新 mods.txt：顶部启用 TJCheatMenu : 1
    $modsTxt = Join-Path $modsDir 'mods.txt'
    $lines = @()
    if (Test-Path -LiteralPath $modsTxt) {
        $lines = (Get-Content -LiteralPath $modsTxt) | Where-Object {
            $_ -notmatch '^\s*TJCheatMenu\s*:' -and
            $_ -notmatch '^\s*TJReflectDumper\s*:' -and
            $_ -ne ''
        }
    }
    $outLines = @('TJCheatMenu : 1', 'TJReflectDumper : 0') + @($lines)
    [IO.File]::WriteAllLines($modsTxt, [string[]]$outLines, [Text.Encoding]::ASCII)

    Write-Host "TJCheatMenu 安装成功！" -ForegroundColor Green
    Write-Host "  游戏目录: $gameRoot"
    Write-Host "  Mod 目录: $destMod"
    Write-Host "  进入游戏后按 F8 打开中文悬浮修改器面板（按 Esc 可逐层退出）。"
}
catch {
    Write-Host ("安装失败: " + $_.Exception.Message) -ForegroundColor Red
    if (-not $NoPause) { Read-Host "按回车键退出" }
    exit 1
}
if (-not $NoPause) { Read-Host "按回车键退出" }
exit 0
