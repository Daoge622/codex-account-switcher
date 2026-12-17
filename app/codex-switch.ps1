# Codex 多账户切换 —— 命令行版 (cxs)。逻辑在 cxs-core.ps1，托盘版是 cxs-tray.ps1。
param(
    [Parameter(Position = 0)][string]$Command,
    [Parameter(Position = 1)][string]$Name,
    [Parameter(Position = 2)][string]$NewName,
    [switch]$Yes,
    [switch]$NoOpen
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'cxs-core.ps1')

function Write-Info($msg)  { Write-Host $msg -ForegroundColor Cyan }
function Write-Ok($msg)    { Write-Host $msg -ForegroundColor Green }
function Write-Warn2($msg) { Write-Host $msg -ForegroundColor Yellow }

$ConfirmStop = {
    if ($Yes) { return $true }
    $ans = Read-Host 'Codex 正在运行，需要先关闭它才能安全切换（否则它可能把旧账户的凭据写回去）。现在关闭并在切换后重新打开？[Y/n]'
    return (-not $ans -or $ans -match '^[Yy]')
}

function Write-SyncResult($sync) {
    if (-not $sync) { return }
    if ($sync.IsNew) {
        Write-Warn2 "之前登录的账户（$($sync.Info.Email)）还没保存过，已自动存为「$($sync.Name)」。可用 cxs rename $($sync.Name) <新名字> 改名。"
    } else {
        Write-Info "已把「$($sync.Name)」的最新凭据存回。"
    }
}

function Show-List {
    $active = Find-ActiveProfile
    $list = @(Get-Profiles)
    if ($list.Count -eq 0) {
        Write-Warn2 '还没有保存任何账户。先运行：cxs save <名字>   （保存当前登录的账户）'
    } else {
        Write-Host ''
        foreach ($p in $list) {
            $isActive = $active -and $p.Name -eq $active.Name
            $mark = if ($isActive) { '*' } else { ' ' }
            $line = ' {0} {1,-14} {2,-10} {3}' -f $mark, $p.Name, (Format-Plan $p.Info.Plan), $p.Info.Email
            if ($isActive) { Write-Host $line -ForegroundColor Green } else { Write-Host $line }
        }
        Write-Host ''
    }
    if (-not $active) {
        $cur = Get-AuthInfo $AuthFile
        if ($cur) { Write-Warn2 "当前登录：$($cur.Email)（$(Format-Plan $cur.Plan)），尚未保存。用 cxs save <名字> 保存。" }
        else { Write-Warn2 '当前 Codex 未登录。' }
    }
}

function Show-Help {
@'
Codex 账户切换 (cxs)

  cxs                     列出已保存账户（* = 当前）
  cxs <名字>              切换到该账户（同 cxs use <名字>）
  cxs save <名字>         把当前登录的账户保存为 <名字>
  cxs add                 保存当前账户后退出登录，让 Codex 显示登录页，用来登录新账户
  cxs rename <旧> <新>    重命名
  cxs remove <名字>       删除某个保存的账户快照
  cxs tray                打开托盘切换器（图形界面）
  cxs autoopen on|off     切换后是否自动打开 Codex（默认开）
  cxs version             显示版本
  cxs help                显示帮助

  加 -Yes 可跳过确认；切换时加 -NoOpen 本次不自动打开 Codex。
'@ | Write-Host
}

try {
    switch -Regex ($Command) {
        '^$|^(list|ls)$' { Show-List; break }
        '^(help|-h|--help|/\?)$' { Show-Help; break }
        '^(version|-v|--version)$' { Write-Host "Codex Account Switcher $CxsVersion"; break }

        '^tray$' {
            Start-Process wscript.exe "`"$(Join-Path $PSScriptRoot 'cxs-tray.vbs')`""
            Write-Ok '托盘切换器已启动，看任务栏右下角。'
            break
        }

        '^autoopen$' {
            if ($Name -match '^(on|off)$') { Set-CxsSetting 'autoOpen' ($Name -eq 'on') }
            elseif ($Name) { throw '用法：cxs autoopen on 或 cxs autoopen off' }
            $state = if (Get-CxsSetting 'autoOpen' $true) { '开' } else { '关' }
            Write-Ok "切换后自动打开 Codex：$state"
            break
        }

        '^save$' {
            $dup = Find-ActiveProfile
            $info = Save-CodexProfile -Name $Name -Force:$Yes
            if ($dup -and $dup.Name -ne $Name) { Write-Warn2 "提示：这个账户也保存在「$($dup.Name)」里。" }
            Write-Ok "已保存「$Name」：$($info.Email)（$(Format-Plan $info.Plan)）"
            break
        }

        '^add$' {
            $r = Invoke-AddAccount -ConfirmStop $ConfirmStop
            if ($r.Status -eq 'cancelled') { Write-Info '已取消，未做任何更改。'; break }
            Write-SyncResult $r.Synced
            Write-Info '已退出登录（只移走了本地凭据，没有在服务器端注销，已存的快照仍然有效）。'
            Write-Info '请在 Codex 中登录新账户，完成后运行：cxs save <名字>'
            break
        }

        '^rename$' {
            Rename-CodexProfile -Old $Name -New $NewName
            Write-Ok "已重命名「$Name」->「$NewName」"
            break
        }

        '^(remove|rm|delete)$' {
            Assert-ProfileName $Name
            if (-not $Yes) {
                $ans = Read-Host "删除保存的账户「$Name」？之后要切到它就得重新登录。[y/N]"
                if ($ans -notmatch '^[Yy]') { Write-Info '已取消。'; break }
            }
            Remove-CodexProfile -Name $Name
            Write-Ok "已删除「$Name」"
            break
        }

        default {
            $target = if ($Command -eq 'use') { $Name } else { $Command }
            Assert-ProfileName $target
            if (-not (Test-Path (Get-ProfilePath $target))) { Show-List; throw "找不到账户「$target」。用 cxs save $target 先保存。" }
            $r = Invoke-Switch -Target $target -ConfirmStop $ConfirmStop -NoOpen:$NoOpen
            switch ($r.Status) {
                'same'      { Write-Ok "已经是「$target」了。" }
                'cancelled' { Write-Info '已取消，未做任何更改。' }
                'ok' {
                    Write-SyncResult $r.Synced
                    Write-Ok "已切换到「$target」：$($r.Info.Email)（$(Format-Plan $r.Info.Plan)）"
                    if ($r.Opened) { Write-Info 'Codex 已打开。' }
                    elseif ($r.TriedOpen) { Write-Warn2 'Codex 没能自动打开，请手动打开它。' }
                }
            }
        }
    }
} catch {
    Write-Host $_.Exception.Message -ForegroundColor Red
    exit 1
}
