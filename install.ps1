# Codex Account Switcher —— 安装 / 升级
# 用法：双击 install.cmd；或 powershell -ExecutionPolicy Bypass -File install.ps1 [-NoShortcut] [-NoPath] [-NoStart]
# 升级时会保留已保存的账户（profiles 文件夹）。
param([switch]$NoShortcut, [switch]$NoPath, [switch]$NoStart)

$ErrorActionPreference = 'Stop'
$Src     = Join-Path $PSScriptRoot 'app'
$Dest    = Join-Path $env:USERPROFILE '.codex-accounts'
$Bin     = Join-Path $Dest 'bin'
$LnkName = 'Codex 账户切换.lnk'

try {
    if (-not (Test-Path (Join-Path $Src 'cxs-core.ps1'))) { throw '找不到 app 文件夹。请先完整解压，再在解压后的文件夹里运行 install.cmd。' }

    # 升级时先关掉正在运行的托盘
    $tray = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue | Where-Object { $_.CommandLine -like '*cxs-tray.ps1*' })
    $tray | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }

    # 复制程序文件（不碰 profiles 里已保存的账户）
    New-Item -ItemType Directory -Force $Dest, $Bin, (Join-Path $Dest 'profiles') | Out-Null
    Get-ChildItem $Src -Recurse -File | ForEach-Object {
        $to = Join-Path $Dest $_.FullName.Substring($Src.Length + 1)
        New-Item -ItemType Directory -Force (Split-Path $to) | Out-Null
        Copy-Item $_.FullName $to -Force
    }
    # 从网上下载的压缩包会带“来自 Internet”标记，去掉它
    Get-ChildItem $Dest -Recurse -File -Include *.ps1, *.vbs, *.cmd | Unblock-File -ErrorAction SilentlyContinue
    Write-Host "已安装到 $Dest" -ForegroundColor Green

    # 命令行 cxs
    if (-not $NoPath) {
        $up = [Environment]::GetEnvironmentVariable('Path', 'User')
        if (-not $up) { $up = '' }
        if (($up -split ';') -notcontains $Bin) {
            [Environment]::SetEnvironmentVariable('Path', (($up.TrimEnd(';') + ";$Bin").TrimStart(';')), 'User')
            Write-Host '已把 cxs 命令加入 PATH（新开的终端窗口里可用）。' -ForegroundColor Green
        }
    }

    # 桌面和开始菜单快捷方式
    if (-not $NoShortcut) {
        & powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File (Join-Path $Dest 'cxs-tray.ps1') -WriteIcon | Out-Null
        $sh = New-Object -ComObject WScript.Shell
        foreach ($dir in [Environment]::GetFolderPath('Desktop'), [Environment]::GetFolderPath('Programs')) {
            if (-not $dir) { continue }
            $l = $sh.CreateShortcut((Join-Path $dir $LnkName))
            $l.TargetPath = Join-Path $env:WINDIR 'System32\wscript.exe'
            $l.Arguments = "`"$(Join-Path $Dest 'cxs-tray.vbs')`""
            $l.WorkingDirectory = $Dest
            $ico = Join-Path $Dest 'cxs.ico'
            if (Test-Path $ico) { $l.IconLocation = $ico }
            $l.Description = 'Codex 账户切换'
            $l.Save()
        }
        Write-Host '已创建桌面和开始菜单快捷方式「Codex 账户切换」。' -ForegroundColor Green
    }

    if (-not $NoStart) {
        Start-Process wscript.exe "`"$(Join-Path $Dest 'cxs-tray.vbs')`""
        Write-Host '托盘切换器已启动，看任务栏右下角（可能收在 ^ 里）。' -ForegroundColor Green
    }
    Write-Host ''
    Write-Host '完成。第一次使用：点托盘图标 → 保存当前登录的账户；再用「添加账户…」登录其他账户。'
} catch {
    Write-Host $_.Exception.Message -ForegroundColor Red
    exit 1
}
