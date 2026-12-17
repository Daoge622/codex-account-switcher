# Codex 多账户切换 —— 核心逻辑（命令行 cxs 和托盘程序共用）
# 原理：Codex 的登录凭据就在 ~/.codex/auth.json。每个账户保存一份快照，切换时只换这个文件，
# 工作区、记忆、会话历史、配置都不动，所以所有账户共享。
# 切换前会先把当前凭据写回它所属的快照（Codex 会自动刷新 token），所以快照长期有效。

$script:CxsVersion   = '1.1.0'
$script:CodexHome    = if ($env:CODEX_HOME) { $env:CODEX_HOME } else { Join-Path $env:USERPROFILE '.codex' }
$script:AuthFile     = Join-Path $CodexHome 'auth.json'
$script:Root         = Join-Path $env:USERPROFILE '.codex-accounts'
$script:ProfilesDir  = Join-Path $Root 'profiles'
$script:SettingsFile = Join-Path $Root 'settings.json'
New-Item -ItemType Directory -Force $ProfilesDir | Out-Null

function Get-AuthInfo([string]$path) {
    # 只解码 id_token 中的账户字段（邮箱 / 套餐），不输出任何 token
    if (-not (Test-Path $path)) { return $null }
    try {
        $j = Get-Content $path -Raw -Encoding UTF8 | ConvertFrom-Json
        $info = [ordered]@{ AccountId = $j.tokens.account_id; Email = ''; Plan = ''; Mode = $j.auth_mode; UserId = '' }
        if ($j.tokens.id_token) {
            $p = $j.tokens.id_token.Split('.')[1].Replace('-', '+').Replace('_', '/')
            while ($p.Length % 4) { $p += '=' }
            $c = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($p)) | ConvertFrom-Json
            $a = $c.'https://api.openai.com/auth'
            $info.Email  = $c.email
            $info.Plan   = $a.chatgpt_plan_type
            $info.UserId = $a.chatgpt_user_id
            if (-not $info.AccountId) { $info.AccountId = $a.chatgpt_account_id }
        } elseif ($j.OPENAI_API_KEY) {
            $info.Email = '(API key)'; $info.Plan = 'api'; $info.AccountId = 'apikey'
        } else {
            return $null
        }
        return [pscustomobject]$info
    } catch { return $null }
}

function Get-Identity($info) { if ($info) { "$($info.UserId)|$($info.AccountId)" } else { '' } }

function Get-Profiles {
    @(Get-ChildItem $ProfilesDir -Filter '*.json' -File | Sort-Object Name | ForEach-Object {
        [pscustomobject]@{ Name = $_.BaseName; Path = $_.FullName; Info = (Get-AuthInfo $_.FullName) }
    })
}

function Find-ActiveProfile {
    $cur = Get-AuthInfo $AuthFile
    if (-not $cur) { return $null }
    $id = Get-Identity $cur
    Get-Profiles | Where-Object { (Get-Identity $_.Info) -eq $id } | Select-Object -First 1
}

function Get-ProfilePath([string]$name) { Join-Path $ProfilesDir "$name.json" }

function Copy-Atomic([string]$src, [string]$dst) {
    $tmp = "$dst.tmp-switch"
    Copy-Item $src $tmp -Force
    Move-Item $tmp $dst -Force
}

function Test-SameFile([string]$a, [string]$b) {
    (Test-Path $a) -and (Test-Path $b) -and ((Get-FileHash $a).Hash -eq (Get-FileHash $b).Hash)
}

function Assert-ProfileName([string]$n) {
    if (-not $n -or -not $n.Trim()) { throw '账户名不能为空。' }
    if ($n -match '[\\/:*?"<>|]' -or $n.StartsWith('.')) { throw "账户名不能包含 \ / : * ? `" < > |，也不能以点开头：$n" }
}

function Format-Plan([string]$p) {
    if (-not $p) { return '?' }
    switch ($p.ToLower()) {
        'plus' { 'Plus' } 'pro' { 'Pro' } 'team' { 'Team' } 'free' { 'Free' }
        'business' { 'Business' } 'enterprise' { 'Enterprise' } 'edu' { 'Edu' } 'api' { 'API Key' }
        default { (Get-Culture).TextInfo.ToTitleCase($p) }
    }
}

function Get-SuggestedName($info) {
    $base = if ($info -and $info.Plan) { $info.Plan.ToLower() } else { 'account' }
    $n = $base; $i = 2
    while (Test-Path (Get-ProfilePath $n)) { $n = "$base$i"; $i++ }
    $n
}

# ---- Codex 桌面版进程 ----
function Test-DefaultHome { $CodexHome -eq (Join-Path $env:USERPROFILE '.codex') }

# 以下都在运行时动态查找，不写死版本号或安装路径，Codex 更新后照常可用
function Get-CodexPackage {
    $pkg = Get-AppxPackage -Name 'OpenAI.Codex' -ErrorAction SilentlyContinue | Sort-Object Version -Descending | Select-Object -First 1
    if (-not $pkg) {
        # 万一以后包名变了：找 OpenAI 发布、名字带 Codex、不是运行时组件的包
        $pkg = Get-AppxPackage -ErrorAction SilentlyContinue | Where-Object {
            $_.Name -like 'OpenAI.Codex*' -and $_.Name -notlike '*Runtime*' -and -not $_.IsFramework
        } | Sort-Object Version -Descending | Select-Object -First 1
    }
    $pkg
}

function Get-CodexAppId($pkg) {
    try {
        $apps = @((Get-AppxPackageManifest $pkg).Package.Applications.Application)
        $main = $apps | Where-Object { $_.Id -eq 'App' } | Select-Object -First 1
        if (-not $main) { $main = $apps | Where-Object { $_.Executable -match '\.exe$' -and $_.Id -notmatch 'Host|Runner' } | Select-Object -First 1 }
        if ($main) { return $main.Id }
    } catch {}
    'App'
}

function Get-CodexExePath {
    $pkg = Get-CodexPackage
    if (-not $pkg) { return $null }
    try {
        $apps = @((Get-AppxPackageManifest $pkg).Package.Applications.Application)
        $id = Get-CodexAppId $pkg
        $exe = ($apps | Where-Object { $_.Id -eq $id } | Select-Object -First 1).Executable
        if ($exe) { $p = Join-Path $pkg.InstallLocation ($exe -replace '/', '\'); if (Test-Path $p) { return $p } }
    } catch {}
    $null
}

function Get-CodexProcs {
    # 桌面版只使用默认的 ~/.codex；自定义 CODEX_HOME 时不去动桌面版
    if (-not (Test-DefaultHome)) { return }
    Get-Process -ErrorAction SilentlyContinue | Where-Object {
        try { $_.Path -and ($_.Path -like '*\WindowsApps\OpenAI.Codex*') } catch { $false }
    }
}

function Stop-CodexProcs {
    $procs = @(Get-CodexProcs)
    if ($procs.Count -eq 0) { return $false }
    # 最多结束三轮：Codex 有十几个进程，偶尔会在第一轮之后又拉起子进程
    for ($round = 0; $round -lt 3; $round++) {
        @(Get-CodexProcs) | Stop-Process -Force -ErrorAction SilentlyContinue
        for ($i = 0; $i -lt 25 -and @(Get-CodexProcs).Count -gt 0; $i++) { Start-Sleep -Milliseconds 200 }
        if (@(Get-CodexProcs).Count -eq 0) { break }
    }
    # 等单实例锁和文件句柄释放，否则马上重启的新实例可能会自己退出
    Start-Sleep -Milliseconds 1500
    return $true
}

function Test-CodexMainRunning {
    $exe = Get-CodexExePath
    $name = if ($exe) { [IO.Path]::GetFileNameWithoutExtension($exe) } else { 'ChatGPT' }
    @(Get-CodexProcs | Where-Object { $_.ProcessName -eq $name }).Count -gt 0
}

function Wait-CodexMain([int]$Seconds) {
    # 等主程序出现，并确认它几秒后还在（没有启动后马上退出）
    $deadline = (Get-Date).AddSeconds($Seconds)
    while ((Get-Date) -lt $deadline) {
        if (Test-CodexMainRunning) {
            Start-Sleep -Seconds 3
            if (Test-CodexMainRunning) { return $true }
        }
        Start-Sleep -Milliseconds 500
    }
    return $false
}

function Start-Codex {
    # 打开 Codex；返回 $true 表示确认已经打开
    if (-not (Test-DefaultHome)) { return $false }
    $pkg = Get-CodexPackage
    if (-not $pkg) { return $false }
    $aumid = "$($pkg.PackageFamilyName)!$(Get-CodexAppId $pkg)"
    $wasRunning = Test-CodexMainRunning
    Start-Process explorer.exe "shell:AppsFolder\$aumid"
    if ($wasRunning) { return $true }   # 已在运行：只是把窗口切到前面
    if (Wait-CodexMain 15) { return $true }
    # 没打开就换一种方式再试一次
    try { Start-Process "shell:AppsFolder\$aumid" } catch {}
    return (Wait-CodexMain 15)
}

# ---- 账户操作 ----
function Sync-Active {
    # 把当前凭据存回它所属的快照；没保存过的账户自动备份成 unsaved-日期
    if (-not (Test-Path $AuthFile)) { return $null }
    $info = Get-AuthInfo $AuthFile
    if (-not $info) { throw 'auth.json 暂时无法读取（可能正被 Codex 写入），请稍后再试。' }
    $active = Find-ActiveProfile
    if ($active) {
        if (-not (Test-SameFile $AuthFile $active.Path)) { Copy-Atomic $AuthFile $active.Path }
        return [pscustomobject]@{ Name = $active.Name; IsNew = $false; Info = $info }
    }
    $bk = 'unsaved-' + (Get-Date -Format 'yyyyMMdd-HHmmss')
    Copy-Item $AuthFile (Get-ProfilePath $bk)
    return [pscustomobject]@{ Name = $bk; IsNew = $true; Info = $info }
}

function Save-CodexProfile([string]$Name, [switch]$Force) {
    Assert-ProfileName $Name
    if (-not (Test-Path $AuthFile)) { throw 'Codex 当前未登录，没有可保存的凭据。' }
    $info = Get-AuthInfo $AuthFile
    if (-not $info) { throw 'auth.json 暂时无法读取，请稍后再试。' }
    $dst = Get-ProfilePath $Name
    if ((Test-Path $dst) -and -not $Force) {
        $old = Get-AuthInfo $dst
        if ((Get-Identity $old) -ne (Get-Identity $info)) {
            throw "「$Name」已经保存了另一个账户（$($old.Email)），换个名字，或先删除它。"
        }
    }
    Copy-Atomic $AuthFile $dst
    return $info
}

function Rename-CodexProfile([string]$Old, [string]$New) {
    Assert-ProfileName $Old; Assert-ProfileName $New
    $src = Get-ProfilePath $Old
    if (-not (Test-Path $src)) { throw "找不到账户「$Old」。" }
    $dst = Get-ProfilePath $New
    if (Test-Path $dst) { throw "「$New」已经存在。" }
    Move-Item $src $dst
}

function Remove-CodexProfile([string]$Name) {
    Assert-ProfileName $Name
    $p = Get-ProfilePath $Name
    if (-not (Test-Path $p)) { throw "找不到账户「$Name」。" }
    Remove-Item $p -Force
}

function Invoke-Switch {
    param([string]$Target, [scriptblock]$ConfirmStop, [switch]$NoOpen)
    Assert-ProfileName $Target
    $src = Get-ProfilePath $Target
    if (-not (Test-Path $src)) { throw "找不到账户「$Target」。" }
    if (-not (Get-AuthInfo $src)) { throw "账户「$Target」的快照已损坏。" }
    $active = Find-ActiveProfile
    if ($active -and $active.Name -eq $Target) { return [pscustomobject]@{ Status = 'same' } }

    $running = @(Get-CodexProcs).Count -gt 0
    if ($running -and $ConfirmStop -and -not (& $ConfirmStop)) { return [pscustomobject]@{ Status = 'cancelled' } }
    if ($running) { Stop-CodexProcs | Out-Null }
    try {
        $sync = Sync-Active
        Copy-Atomic $src $AuthFile
    } catch {
        if ($running) { Start-Codex | Out-Null }
        throw
    }
    # 切换前在运行就重新打开；设置了“切换后自动打开 Codex”（默认开）则不管之前是否在运行都打开
    $wantOpen = $running -or ((Get-CxsSetting 'autoOpen' $true) -and -not $NoOpen)
    $opened = if ($wantOpen) { Start-Codex } else { $false }
    [pscustomobject]@{ Status = 'ok'; Synced = $sync; Info = (Get-AuthInfo $AuthFile); TriedOpen = $wantOpen; Opened = $opened }
}

function Invoke-AddAccount {
    # 保存当前账户，然后只移走本地凭据（不在服务器端注销），让 Codex 显示登录页
    param([scriptblock]$ConfirmStop)
    $running = @(Get-CodexProcs).Count -gt 0
    if ($running -and $ConfirmStop -and -not (& $ConfirmStop)) { return [pscustomobject]@{ Status = 'cancelled' } }
    if ($running) { Stop-CodexProcs | Out-Null }
    $sync = Sync-Active
    if (Test-Path $AuthFile) { Remove-Item $AuthFile -Force }
    $started = Start-Codex
    [pscustomobject]@{ Status = 'ok'; Synced = $sync; Started = $started }
}

# ---- 设置 ----
function Get-CxsSetting([string]$Key, $Default) {
    if (Test-Path $SettingsFile) {
        try {
            $s = Get-Content $SettingsFile -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($s.PSObject.Properties.Name -contains $Key) { return $s.$Key }
        } catch {}
    }
    return $Default
}

function Set-CxsSetting([string]$Key, $Value) {
    $h = @{}
    if (Test-Path $SettingsFile) {
        try { (Get-Content $SettingsFile -Raw -Encoding UTF8 | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $h[$_.Name] = $_.Value } } catch {}
    }
    $h[$Key] = $Value
    $h | ConvertTo-Json | Set-Content $SettingsFile -Encoding UTF8
}
