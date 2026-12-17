# Codex Account Switcher —— 卸载
# 默认保留已保存的账户快照；加 -RemoveProfiles 连同快照一起删除。
# 不会动 Codex 本身，当前在 Codex 里登录的账户保持登录。
param([switch]$RemoveProfiles, [switch]$Yes, [switch]$NoShortcut)

$ErrorActionPreference = 'Stop'
$Dest    = Join-Path $env:USERPROFILE '.codex-accounts'
$Bin     = Join-Path $Dest 'bin'
$LnkName = 'Codex 账户切换.lnk'

try {
    $tray = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue | Where-Object { $_.CommandLine -like '*cxs-tray.ps1*' })
    $tray | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }

    if (-not $NoShortcut) { foreach ($dir in [Environment]::GetFolderPath('Desktop'), [Environment]::GetFolderPath('Programs'), [Environment]::GetFolderPath('Startup')) {
        if ($dir -and (Test-Path (Join-Path $dir $LnkName))) { Remove-Item (Join-Path $dir $LnkName) -Force }
    } }

    $up = [Environment]::GetEnvironmentVariable('Path', 'User')
    if ($up -and (($up -split ';') -contains $Bin)) {
        [Environment]::SetEnvironmentVariable('Path', ((($up -split ';') | Where-Object { $_ -and $_ -ne $Bin }) -join ';'), 'User')
    }

    foreach ($f in 'cxs-core.ps1', 'codex-switch.ps1', 'cxs-tray.ps1', 'cxs-tray.vbs', 'cxs.ico', 'settings.json', 'uninstall.ps1') {
        $p = Join-Path $Dest $f
        if (Test-Path $p) { Remove-Item $p -Force }
    }
    if (Test-Path $Bin) { Remove-Item $Bin -Recurse -Force }
    Write-Host '程序已卸载。' -ForegroundColor Green

    $profiles = Join-Path $Dest 'profiles'
    if ($RemoveProfiles -and (Test-Path $profiles)) {
        $ok = $Yes
        if (-not $ok) { $ok = (Read-Host '同时删除所有已保存的账户快照？删除后切回这些账户需要重新登录。[y/N]') -match '^[Yy]' }
        if ($ok) {
            Remove-Item $profiles -Recurse -Force
            if (-not (Get-ChildItem $Dest -Force -ErrorAction SilentlyContinue)) { Remove-Item $Dest -Force }
            Write-Host '已删除账户快照。' -ForegroundColor Green
        }
    } elseif (Test-Path $profiles) {
        Write-Host "已保存的账户快照保留在 $profiles（重新安装后可直接使用）。"
    }
} catch {
    Write-Host $_.Exception.Message -ForegroundColor Red
    exit 1
}
