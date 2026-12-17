# Codex 多账户切换 —— 托盘版
# 独立运行，不修改 Codex 的任何安装文件，所以 Codex 更新后它照样在。
# 启动方式：双击 cxs-tray.vbs（或桌面快捷方式），或在终端运行 cxs tray。
param([switch]$SelfTest, [string]$SelfTestOut, [switch]$WriteIcon)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'cxs-core.ps1')
Add-Type -AssemblyName System.Windows.Forms, System.Drawing, Microsoft.VisualBasic
if (-not ('CxsNative.Win32' -as [type])) {
    Add-Type -Namespace CxsNative -Name Win32 -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
[DllImport("user32.dll")] public static extern bool DestroyIcon(IntPtr handle);
'@
}
[CxsNative.Win32]::SetProcessDPIAware() | Out-Null
[System.Windows.Forms.Application]::EnableVisualStyles()

$AppTitle = 'Codex 账户切换'
$Palette  = @('#10A37F', '#8B5CF6', '#F59E0B', '#3B82F6', '#EF4444', '#EC4899', '#14B8A6')
$Gray     = [System.Drawing.Color]::FromArgb(156, 163, 175)
$StartupDir = [Environment]::GetFolderPath('Startup')
if (-not $StartupDir) { $StartupDir = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Startup' }
$StartupLnk = Join-Path $StartupDir 'Codex 账户切换.lnk'
$AppIcoPath = Join-Path $PSScriptRoot 'cxs.ico'

# ---- 只允许运行一个 ----
$createdNew = $false
$mutex = New-Object System.Threading.Mutex($true, 'Local\CodexAccountSwitcherTray', [ref]$createdNew)
if (-not $createdNew -and -not $SelfTest -and -not $WriteIcon) {
    [System.Windows.Forms.MessageBox]::Show('Codex 账户切换已经在运行了，请看任务栏右下角的托盘图标（可能收在 ^ 里）。', $AppTitle) | Out-Null
    exit
}

$script:LastActive      = '<init>'
$script:WaitingNewLogin = $false
$script:LastSync        = Get-Date
$script:CurrentHIcon    = [IntPtr]::Zero

# ---- 图标 ----
$script:BaseImage = $null
try {
    $exe = Get-CodexExePath   # 每次启动都按 Codex 当前版本查找
    if ($exe) { $script:BaseImage = ([System.Drawing.Icon]::ExtractAssociatedIcon($exe)).ToBitmap() }
} catch {}

function Get-ColorFor([string]$name) {
    if (-not $name) { return $Gray }
    $names = @(Get-Profiles | ForEach-Object { $_.Name })
    $i = [Array]::IndexOf($names, $name)
    if ($i -lt 0) { return $Gray }
    [System.Drawing.ColorTranslator]::FromHtml($Palette[$i % $Palette.Count])
}

function New-BadgeBitmap([System.Drawing.Color]$color, [int]$size = 32) {
    $bmp = New-Object System.Drawing.Bitmap $size, $size
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'; $g.InterpolationMode = 'HighQualityBicubic'
    $g.Clear([System.Drawing.Color]::Transparent)
    if ($script:BaseImage) {
        # 白色圆底 + 细灰边，深色和浅色任务栏上都看得清
        $g.FillEllipse([System.Drawing.Brushes]::White, 0, 0, $size - 1, $size - 1)
        $g.DrawEllipse((New-Object System.Drawing.Pen ([System.Drawing.Color]::FromArgb(200, 200, 200)), 1), 0, 0, $size - 1, $size - 1)
        $m = [int]($size * 0.16)
        $g.DrawImage($script:BaseImage, $m, $m, $size - 2 * $m, $size - 2 * $m)
    } else {
        # 找不到 Codex 图标时自己画一个
        $bg = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(24, 24, 27))
        $g.FillEllipse($bg, 0, 0, $size - 1, $size - 1)
        $font = New-Object System.Drawing.Font('Segoe UI', [single]($size * 0.45), [System.Drawing.FontStyle]::Bold, [System.Drawing.GraphicsUnit]::Pixel)
        $sf = New-Object System.Drawing.StringFormat; $sf.Alignment = 'Center'; $sf.LineAlignment = 'Center'
        $g.DrawString('C', $font, [System.Drawing.Brushes]::White, (New-Object System.Drawing.RectangleF(0, 0, $size, $size)), $sf)
    }
    $d = [int]($size * 0.52); $x = $size - $d
    $g.FillEllipse([System.Drawing.Brushes]::White, $x, $x, $d, $d)
    $pad = [Math]::Max(2, [int]($d * 0.17))
    $g.FillEllipse((New-Object System.Drawing.SolidBrush $color), $x + $pad, $x + $pad, $d - 2 * $pad, $d - 2 * $pad)
    $g.Dispose()
    $bmp
}

function New-DotBitmap([System.Drawing.Color]$color) {
    $bmp = New-Object System.Drawing.Bitmap 16, 16
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'
    $g.FillEllipse((New-Object System.Drawing.SolidBrush $color), 3, 3, 10, 10)
    $g.Dispose()
    $bmp
}

function Save-PngIco([System.Drawing.Bitmap]$bmp, [string]$path) {
    $ms = New-Object IO.MemoryStream
    $bmp.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png)
    $png = $ms.ToArray()
    $w = New-Object IO.BinaryWriter ([IO.File]::Create($path))
    $w.Write([UInt16]0); $w.Write([UInt16]1); $w.Write([UInt16]1)
    $dim = if ($bmp.Width -ge 256) { 0 } else { $bmp.Width }
    $w.Write([byte]$dim); $w.Write([byte]$dim); $w.Write([byte]0); $w.Write([byte]0)
    $w.Write([UInt16]1); $w.Write([UInt16]32); $w.Write([UInt32]$png.Length); $w.Write([UInt32]22)
    $w.Write($png)
    $w.Close()
}

function Update-AppIco {
    try { Save-PngIco (New-BadgeBitmap ([System.Drawing.ColorTranslator]::FromHtml('#3B82F6')) 48) $AppIcoPath } catch {}
}

# 安装程序用：只生成快捷方式图标后退出
if ($WriteIcon) { Update-AppIco; exit }

function Set-TrayIcon {
    $active = Find-ActiveProfile
    $cur = Get-AuthInfo $AuthFile
    $name = if ($active) { $active.Name } else { $null }

    $bmp = New-BadgeBitmap (Get-ColorFor $name)
    $h = $bmp.GetHicon()
    $notify.Icon = [System.Drawing.Icon]::FromHandle($h)
    if ($script:CurrentHIcon -ne [IntPtr]::Zero) { [CxsNative.Win32]::DestroyIcon($script:CurrentHIcon) | Out-Null }
    $script:CurrentHIcon = $h

    $tip = if ($active) { "Codex：$name（$(Format-Plan $active.Info.Plan)）`n$($active.Info.Email)" }
           elseif ($cur) { "Codex：未保存的账户`n$($cur.Email)" }
           else { 'Codex：未登录' }
    if ($tip.Length -gt 63) { $tip = $tip.Substring(0, 62) + '…' }   # 托盘提示最长 63 字
    $notify.Text = $tip
    $script:LastActive = $name
}

function Show-Balloon([string]$msg, [string]$kind = 'Info') {
    $notify.ShowBalloonTip(3000, $AppTitle, $msg, [System.Windows.Forms.ToolTipIcon]$kind)
}

function Show-Error([string]$msg) {
    [System.Windows.Forms.MessageBox]::Show($msg, $AppTitle, 'OK', 'Error') | Out-Null
}

function Confirm-Box([string]$msg) {
    ([System.Windows.Forms.MessageBox]::Show($msg, $AppTitle, 'OKCancel', 'Question')) -eq 'OK'
}

function Invoke-Safe([scriptblock]$Action) {
    $timer.Stop()
    try { & $Action }
    catch { Show-Error $_.Exception.Message }
    finally {
        try { Set-TrayIcon } catch {}
        $timer.Start()
    }
}

# ---- 动作 ----
function Invoke-TraySwitch([string]$name) {
    $confirm = {
        if (-not (Get-CxsSetting 'confirmSwitch' $true)) { return $true }
        Confirm-Box "切换到「$name」需要重启 Codex，正在运行的任务会被中断。`n`n继续吗？"
    }
    [System.Windows.Forms.Cursor]::Current = [System.Windows.Forms.Cursors]::WaitCursor
    $r = Invoke-Switch -Target $name -ConfirmStop $confirm
    if ($r.Status -ne 'ok') { return }
    $msg = "已切换到「$name」：$(Format-Plan $r.Info.Plan) · $($r.Info.Email)"
    if ($r.Synced -and $r.Synced.IsNew) { $msg += "`n之前未保存的账户已自动存为「$($r.Synced.Name)」。" }
    if ($r.TriedOpen -and -not $r.Opened) {
        Show-Balloon "$msg`nCodex 没能自动打开，请从托盘菜单「打开 Codex」或开始菜单打开。" 'Warning'
    } else {
        Show-Balloon $msg
    }
}

function Invoke-TrayAdd {
    $msg = "将会：`n1. 保存当前账户的凭据`n2. 让 Codex 回到登录页（会重启 Codex）`n`n在 Codex 里登录新账户后，这里会自动提示你给它起名。`n`n继续吗？"
    if (-not (Confirm-Box $msg)) { return }
    $r = Invoke-AddAccount -ConfirmStop { $true }
    $script:WaitingNewLogin = $true
    $tip = '请在 Codex 中登录新账户，登录完成后会提示你命名。'
    if ($r.Synced -and $r.Synced.IsNew) { $tip = "原账户已自动存为「$($r.Synced.Name)」。`n$tip" }
    Show-Balloon $tip
}

function Request-SaveCurrent([switch]$IsNewLogin) {
    $cur = Get-AuthInfo $AuthFile
    if (-not $cur) { throw '当前没有登录的账户。' }
    $prefix = if ($IsNewLogin) { '检测到新登录的账户' } else { '当前登录的账户' }
    $n = [Microsoft.VisualBasic.Interaction]::InputBox("$prefix：`n$($cur.Email)（$(Format-Plan $cur.Plan)）`n`n给它起个名字：", $AppTitle, (Get-SuggestedName $cur))
    if (-not $n) { return }
    Save-CodexProfile -Name $n.Trim() | Out-Null
    Show-Balloon "已保存账户「$($n.Trim())」。以后点托盘图标就能切换。"
}

function Invoke-TrayRename([string]$old) {
    $n = [Microsoft.VisualBasic.Interaction]::InputBox("给「$old」改个名字：", $AppTitle, $old)
    if (-not $n -or $n.Trim() -eq $old) { return }
    Rename-CodexProfile -Old $old -New $n.Trim()
}

function Invoke-TrayRemove([string]$name) {
    $active = Find-ActiveProfile
    $extra = if ($active -and $active.Name -eq $name) { "`n（这是当前账户，Codex 仍会保持登录，只是不再出现在切换列表里。）" } else { "`n删除后再切到这个账户就需要重新登录。" }
    if (-not (Confirm-Box "删除保存的账户「$name」？$extra")) { return }
    Remove-CodexProfile -Name $name
}

function Set-Autostart([bool]$on) {
    if ($on) {
        Update-AppIco
        $sh = New-Object -ComObject WScript.Shell
        $l = $sh.CreateShortcut($StartupLnk)
        $l.TargetPath = Join-Path $env:WINDIR 'System32\wscript.exe'
        $l.Arguments = "`"$(Join-Path $PSScriptRoot 'cxs-tray.vbs')`""
        $l.WorkingDirectory = $PSScriptRoot
        $l.IconLocation = $AppIcoPath
        $l.Description = $AppTitle
        $l.Save()
    } elseif (Test-Path $StartupLnk) {
        Remove-Item $StartupLnk -Force
    }
}

# ---- 菜单 ----
function Add-MenuItem($items, [string]$text, [scriptblock]$onClick) {
    $it = New-Object System.Windows.Forms.ToolStripMenuItem $text
    if ($onClick) { $it.add_Click($onClick) }
    [void]$items.Add($it)
    $it
}

function Build-Menu {
    $menu.Items.Clear()
    $active = Find-ActiveProfile
    $cur = Get-AuthInfo $AuthFile
    $profiles = @(Get-Profiles)
    $bold = New-Object System.Drawing.Font($menu.Font, [System.Drawing.FontStyle]::Bold)

    $header = if ($active) { "当前：$($active.Name)" } elseif ($cur) { "当前：未保存的账户（$($cur.Email)）" } else { '当前：未登录' }
    if ($script:WaitingNewLogin) { $header = '等待在 Codex 中登录新账户…' }
    $h = Add-MenuItem $menu.Items $header $null
    $h.Enabled = $false
    [void]$menu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))

    if ($profiles.Count -eq 0) {
        $e = Add-MenuItem $menu.Items '还没有保存的账户' $null
        $e.Enabled = $false
    }
    foreach ($p in $profiles) {
        $isActive = $active -and $p.Name -eq $active.Name
        $it = Add-MenuItem $menu.Items "$($p.Name)    $(Format-Plan $p.Info.Plan)" { param($s, $e) Invoke-Safe { Invoke-TraySwitch $s.Tag } }
        $it.Tag = $p.Name
        $it.ShortcutKeyDisplayString = "      $($p.Info.Email)"
        $it.Image = New-DotBitmap (Get-ColorFor $p.Name)
        $it.Checked = [bool]$isActive
        if ($isActive) { $it.Font = $bold }
        if (-not $p.Info) { $it.Enabled = $false; $it.Text += '（快照损坏）' }
    }
    [void]$menu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))

    if ($cur -and -not $active) {
        [void](Add-MenuItem $menu.Items '保存当前登录的账户…' { Invoke-Safe { Request-SaveCurrent } })
    }
    [void](Add-MenuItem $menu.Items '添加账户…' { Invoke-Safe { Invoke-TrayAdd } })

    $manage = Add-MenuItem $menu.Items '管理账户' $null
    if ($profiles.Count -gt 0) {
        $ren = Add-MenuItem $manage.DropDownItems '重命名' $null
        $del = Add-MenuItem $manage.DropDownItems '删除' $null
        foreach ($p in $profiles) {
            $a = Add-MenuItem $ren.DropDownItems $p.Name { param($s, $e) Invoke-Safe { Invoke-TrayRename $s.Tag } }; $a.Tag = $p.Name
            $b = Add-MenuItem $del.DropDownItems $p.Name { param($s, $e) Invoke-Safe { Invoke-TrayRemove $s.Tag } }; $b.Tag = $p.Name
        }
    }
    [void](Add-MenuItem $manage.DropDownItems '打开账户文件夹' { Start-Process explorer.exe "`"$ProfilesDir`"" })

    $set = Add-MenuItem $menu.Items '设置' $null
    $c1 = Add-MenuItem $set.DropDownItems '切换前确认' { param($s, $e) Invoke-Safe { Set-CxsSetting 'confirmSwitch' (-not $s.Checked) } }
    $c1.Checked = [bool](Get-CxsSetting 'confirmSwitch' $true)
    $c3 = Add-MenuItem $set.DropDownItems '切换后自动打开 Codex' { param($s, $e) Invoke-Safe { Set-CxsSetting 'autoOpen' (-not $s.Checked) } }
    $c3.Checked = [bool](Get-CxsSetting 'autoOpen' $true)
    $c2 = Add-MenuItem $set.DropDownItems '开机自动启动' { param($s, $e) Invoke-Safe { Set-Autostart (-not $s.Checked) } }
    $c2.Checked = Test-Path $StartupLnk
    [void]$set.DropDownItems.Add((New-Object System.Windows.Forms.ToolStripSeparator))
    $ver = Add-MenuItem $set.DropDownItems "版本 $CxsVersion" $null
    $ver.Enabled = $false

    [void]$menu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
    [void](Add-MenuItem $menu.Items '打开 Codex' { Invoke-Safe { [System.Windows.Forms.Cursor]::Current = [System.Windows.Forms.Cursors]::WaitCursor; if (-not (Start-Codex)) { throw '没能打开 Codex（可能没有安装 Codex 桌面版），请从开始菜单打开。' } } })
    [void](Add-MenuItem $menu.Items '退出' { $timer.Stop(); $ctx.ExitThread() })
}

# ---- 定时：检测新登录、外部切换（例如命令行 cxs），并定期把刷新后的凭据存回快照 ----
function Invoke-Tick {
    $active = Find-ActiveProfile
    $name = if ($active) { $active.Name } else { $null }
    if ($script:WaitingNewLogin) {
        $cur = Get-AuthInfo $AuthFile
        if ($cur) {
            $script:WaitingNewLogin = $false
            if (-not $active) { Invoke-Safe { Request-SaveCurrent -IsNewLogin }; return }
        }
    }
    if ($name -ne $script:LastActive) { Set-TrayIcon }
    if ($active -and ((Get-Date) - $script:LastSync).TotalMinutes -ge 5) {
        $script:LastSync = Get-Date
        try { Sync-Active | Out-Null } catch {}
    }
}

# ---- 组装 ----
$notify = New-Object System.Windows.Forms.NotifyIcon
$menu   = New-Object System.Windows.Forms.ContextMenuStrip
$menu.ShowCheckMargin = $true
$menu.ShowImageMargin = $true
$timer  = New-Object System.Windows.Forms.Timer
$timer.Interval = 2000
$timer.add_Tick({ try { Invoke-Tick } catch {} })
$menu.add_Opening({ param($s, $e) try { Build-Menu } catch { Show-Error $_.Exception.Message }; $e.Cancel = $false })
$notify.ContextMenuStrip = $menu
$notify.add_MouseUp({
    param($s, $e)
    if ($e.Button -eq [System.Windows.Forms.MouseButtons]::Left) {
        $m = [System.Windows.Forms.NotifyIcon].GetMethod('ShowContextMenu', [System.Reflection.BindingFlags]'Instance,NonPublic')
        $m.Invoke($notify, $null)
    }
})

if ($SelfTest) {
    # 自检：构建菜单、渲染图标和菜单截图，不显示托盘
    Update-AppIco
    Set-TrayIcon
    Build-Menu
    function Write-Items($items, $indent) {
        foreach ($i in $items) {
            if ($i -is [System.Windows.Forms.ToolStripSeparator]) { "$indent----"; continue }
            $flags = @(); if ($i.Checked) { $flags += 'checked' }; if (-not $i.Enabled) { $flags += 'disabled' }
            $right = if ($i.ShortcutKeyDisplayString) { "  [$($i.ShortcutKeyDisplayString)]" } else { '' }
            "$indent$($i.Text)$right $(if ($flags) { '(' + ($flags -join ',') + ')' })"
            if ($i.DropDownItems.Count) { Write-Items $i.DropDownItems "$indent    " }
        }
    }
    Write-Items $menu.Items ''
    "tooltip: $($notify.Text -replace "`n", ' | ')"
    "base icon found: $([bool]$script:BaseImage)"
    if ($SelfTestOut) {
        New-Item -ItemType Directory -Force $SelfTestOut | Out-Null
        (New-BadgeBitmap (Get-ColorFor $script:LastActive) 64).Save((Join-Path $SelfTestOut 'icon.png'))
        $menu.Show(-4000, -4000)
        $bmp = New-Object System.Drawing.Bitmap $menu.Width, $menu.Height
        $menu.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle 0, 0, $menu.Width, $menu.Height))
        $menu.Close()
        $bmp.Save((Join-Path $SelfTestOut 'menu.png'))
    }
    $notify.Dispose()
    exit
}

Update-AppIco
Set-TrayIcon
$notify.Visible = $true
if (@(Get-Profiles).Count -eq 0) { Show-Balloon '点击这个图标，保存当前账户、添加新账户。' }
$timer.Start()
$ctx = New-Object System.Windows.Forms.ApplicationContext
try {
    [System.Windows.Forms.Application]::Run($ctx)
} finally {
    $notify.Visible = $false
    $notify.Dispose()
    if ($script:CurrentHIcon -ne [IntPtr]::Zero) { [CxsNative.Win32]::DestroyIcon($script:CurrentHIcon) | Out-Null }
    $mutex.ReleaseMutex()
}
