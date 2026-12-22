<#
    MonitorConfigUI.ps1 — ProcessMonitor 图形化配置工具 (V1.0.51.3)

    用 WinForms 可视化地管理多组检测程序：
      - 在表格中增删/编辑多组监控项（序号、标题、程序路径、参数、间隔、进程名匹配、隐藏启动）
      - 支持配置全局 AppTitle，自定义监控主窗口标题栏显示内容（V1.0.48 起整合到「设置」窗口）
      - 显示每组累计重启次数，并可一键重置计数
      - 一键"浏览"选择 exe 路径
      - "保存配置"将表格内容写入 config/config.json（对象形式 {AppTitle, Groups}）
      - "导入配置"从外部 JSON 文件载入监控组；"导出配置"将当前配置另存为带日期时间的 JSON 文件，默认存放于 export/ 目录（文件名 config.export_YYYYMMDD_HHmmss.json）
      - "停止监控"：发送停止信号（创建 monitor.stop），监控进程退出、不再检测
      - "关闭程序"：一键停止由本工具启动的监控进程，关闭所有已启动的监控目标程序，并退出本工具
      - "启动(后台)"/"停止(后台)"为同一个 Toggle 按钮：点击启动则经 run-hidden.vbs 无窗口拉起 ProcessMonitor.exe、按钮变为"停止(后台)"；点击"停止(后台)"则写入 monitor.stop 优雅停止后台监控（已启动程序不会被关闭），按钮恢复为"启动(后台)"。后台运行时「启动(窗口)」按钮被禁用，避免两个实例并存。（「启动(后台)」按钮本轮按需求隐藏（Visible=$false），预留后续开启，点击逻辑仍保留）
      - "启动(窗口)"/"停止(窗口)"为同一个 Toggle 按钮：点击启动则拉起监控窗口、按钮变为"停止(窗口)"；点击"停止(窗口)"则停止监控、关闭所有已启动的监控目标程序，按钮恢复为"启动(窗口)"
      - 「设置」窗口整合应用标题、全局定时重启、邮件预警（SMTP 服务器/端口/账号/收发件人）；可为每组开启"重启预警"开关，监控程序重启时发送预警邮件
      - "自动执行启动(窗口)"开关：勾选后，下次打开本工具会自动执行「启动(窗口)」（偏好存于 config.json 顶层 AutoStartWindow，不随配置导入/导出迁移）
      - "重启(窗口)"按钮（V1.0.64）：一键重启监控为窗口模式——先弹确认框，等价于「先停止(窗口)（已拉起的监控程序会被关闭）→ 再启动(窗口)（按最新配置重新拉起目标）」两步合一；不清零目标程序「重启次数」（停止为优雅关闭，不计入崩溃重启）。「启动(后台)」「重启(后台)」两个按钮本轮均隐藏（Visible=$false，预留后续开启，点击逻辑仍保留）
      - "监视器窗口"：以独立窗口实时展示每组被监控程序的运行情况——名称、程序位置、进程名、PID、内存占用(MB)、运行状态，默认每 3 秒自动刷新，便于运维人员掌握监控程序的实时状态
      - "帮助"按钮：点击后弹窗显示完整操作说明，替代底部说明文字，节省界面空间

    用法：
      .\MonitorConfigUI.ps1            # 打开配置窗口
      .\MonitorConfigUI.ps1 -SelfTest  # 无界面自检（验证配置读写逻辑，供自动化测试）

    编译：见 build.ps1（输出 ProcessMonitorUI.exe，-NoConsole 无黑窗口）
#>

[CmdletBinding()]
param(
    [switch] $SelfTest
)

# ps2exe 编译的 EXE 对 -switch 的传递偶有兼容问题，额外检查原始参数
if (-not $SelfTest) {
    foreach ($a in $args) {
        if ($a -match 'SelfTest') { $SelfTest = $true; break }
    }
}

$ScriptVersion = "1.0.81.32"

# ----------------------------- 基准目录 -----------------------------
function Get-BaseDir {
    $dir = $PSScriptRoot
    try {
        $main = [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
        if ($main -match '\.exe$' -and $main -notmatch 'powershell\.exe$|pwsh\.exe$') {
            $dir = Split-Path $main -Parent
        }
    } catch { }
    if (-not $dir) { $dir = $PSScriptRoot }
    return $dir
}
$BaseDir  = Get-BaseDir

# V1.0.81.1 统一窗口图标：WinForms 窗体默认用系统图标，会盖掉 EXE 内嵌图标，导致标题栏/任务栏与
# ProcessMonitor.exe 不一致。这里从当前 EXE 自身提取图标（打包后即 ProcessMonitorUI.exe 的图标），
# 不依赖外部 ico 文件路径，单文件分发也不会失效。提取失败时静默跳过，不影响界面。
if (-not ("ProcessMonitorIconExtract" -as [type])) {
    Add-Type @'
using System;
using System.Runtime.InteropServices;
public class ProcessMonitorIconExtract {
    [DllImport("shell32.dll", CharSet=CharSet.Unicode)]
    public static extern uint ExtractIconExW(string lpszFile, int nIconIndex, out IntPtr phiconLarge, out IntPtr phiconSmall, uint nIcons);
    [DllImport("user32.dll")]
    public static extern bool DestroyIcon(IntPtr hIcon);
}
'@
}
$script:AppIcon = $null
function Get-AppIcon {
    if ($null -ne $script:AppIcon) { return $script:AppIcon }
    try {
        Add-Type -AssemblyName System.Drawing
        $exe = [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
        if (-not $exe -or -not (Test-Path -LiteralPath $exe)) { return $null }
        $large = [IntPtr]::Zero; $small = [IntPtr]::Zero
        $n = [ProcessMonitorIconExtract]::ExtractIconExW($exe, 0, [ref]$large, [ref]$small, 1)
        if ($n -gt 0 -and $large -ne [IntPtr]::Zero) {
            $script:AppIcon = [System.Drawing.Icon]::FromHandle($large)
            return $script:AppIcon
        }
    } catch { }
    return $null
}
function Set-AppIcon {
    param($Form)
    try {
        $ic = Get-AppIcon
        if ($ic) { $Form.Icon = $ic }
    } catch { }
}

# V1.0.81.2 删除确认辅助：把待删项名称拼成 MessageBox 正文，超过 5 项折叠为「等 N 个」。
# 抽成纯函数便于 -SelfTest 断言，避免只能靠肉眼看弹窗。
function Format-DeleteConfirmNames {
    param([string[]]$Names, [int]$MaxShow = 5)
    $clean = @($Names | Where-Object { $_ -and $_.Trim() } | ForEach-Object { $_.Trim() })
    $n = $clean.Count
    if ($n -eq 0) { return "" }
    if ($n -le $MaxShow) { return ($clean -join '、') }
    return ((($clean | Select-Object -First $MaxShow) -join '、') + " 等 $n 个")
}

# V1.0.81.32 未保存关窗提醒：把一组配置规范化为稳定指纹字符串（纯函数，供 -SelfTest 断言）。
# 覆盖所有会写入配置的组级字段，类型统一为字符串，避免 [bool]"/"int" 差异造成假阳性。
# V1.0.81.32 未保存关窗提醒补全局字段：把全局配置规范化为稳定指纹（纯函数，供 -SelfTest 断言）。
# 覆盖会写进 config.json 的所有全局块；按固定 key 顺序取值、统一 [string]，避免 hashtable 顺序抖动造成假阳性。
# V1.0.81.32 导出脱敏：返回一份清空敏感值的邮件配置副本（不修改原对象）。纯函数供 -SelfTest 断言。
function Get-RedactedEmailConfig {
    param($EmailConfig)
    $secretKeys = @('Password','UserName','From','To')
    $out = @{}
    if ($null -eq $EmailConfig) { return $out }
    if ($EmailConfig -is [System.Collections.IDictionary]) {
        foreach ($k in $EmailConfig.Keys) { $out[$k] = $EmailConfig[$k] }
    } else {
        foreach ($p in $EmailConfig.PSObject.Properties) { $out[$p.Name] = $p.Value }
    }
    foreach ($k in $secretKeys) { if ($out.ContainsKey($k)) { $out[$k] = "" } }
    return $out
}

# V1.0.81.32 导入合并：导入文件里的密码为空时保留本地已有密码（脱敏导出再导入不丢凭据）。纯函数供 -SelfTest 断言。
function Merge-ImportedPassword {
    param([string]$ImportedPassword, [string]$LocalPassword)
    if ([string]::IsNullOrEmpty($ImportedPassword) -and -not [string]::IsNullOrEmpty($LocalPassword)) { return $LocalPassword }
    return $ImportedPassword
}

function Get-GlobalFingerprint {
    param($Config)
    if ($null -eq $Config) { return "" }
    $parts = @()
    # 逐块按固定顺序规范化；每块的键按字母序拼接，保证稳定
    foreach ($block in @('Email','ScheduledRestart','MemoryMonitor','DailyReport','ScheduledOnOff')) {
        $bv = $null
        if ($Config -is [System.Collections.IDictionary]) { if ($Config.Contains($block)) { $bv = $Config[$block] } }
        else { $p = $Config.PSObject.Properties[$block]; if ($p) { $bv = $p.Value } }
        if ($null -eq $bv) { continue }
        $inner = @()
        $keys = @()
        if ($bv -is [System.Collections.IDictionary]) { $keys = @($bv.Keys | Sort-Object) }
        elseif ($bv.PSObject.Properties) { $keys = @($bv.PSObject.Properties.Name | Sort-Object) }
        foreach ($k in $keys) {
            $v = $null
            if ($bv -is [System.Collections.IDictionary]) { $v = $bv[$k] }
            else { $vv = $bv.PSObject.Properties[$k]; if ($vv) { $v = $vv.Value } }
            if ($null -eq $v -or $v -is [DBNull]) { $v = '' }
            if ($v -is [System.Array]) { $v = ($v -join ',') }
            $inner += ($k + '=' + [string]$v)
        }
        $parts += ($block + '[' + ($inner -join ';') + ']')
    }
    # 顶层标量字段
    foreach ($k in @('AppTitle','ServerName','AppendServerNameToEmail','ManualRestartNotify','ManualRestartNotifyTo','ManualRestartNotifyPrefix','AutoStartWindow','StopOwnedOnExit')) {
        $v = $null
        if ($Config -is [System.Collections.IDictionary]) { if ($Config.Contains($k)) { $v = $Config[$k] } }
        else { $pv = $Config.PSObject.Properties[$k]; if ($pv) { $v = $pv.Value } }
        if ($null -eq $v -or $v -is [DBNull]) { $v = '' }
        $parts += ($k + '=' + [string]$v)
    }
    return ($parts -join '||')
}

# 组装当前全局配置快照（自 $script: 变量，纯读取，无副作用）
function Get-CurrentGlobalConfig {
    return @{
        Email               = $script:EmailConfig
        ScheduledRestart    = $script:ScheduledRestart
        MemoryMonitor       = $script:MemoryMonitor
        DailyReport         = $script:DailyReport
        ScheduledOnOff      = $script:OnOff
        AppTitle            = $script:AppTitle
        ServerName          = $script:ServerName
        AppendServerNameToEmail = $script:AppendServerNameToEmail
        ManualRestartNotify = $script:ManualRestartNotify
        ManualRestartNotifyTo = $script:ManualRestartNotifyTo
        ManualRestartNotifyPrefix = $script:ManualRestartNotifyPrefix
        AutoStartWindow     = $script:AutoStartWindow
        StopOwnedOnExit     = $script:StopOwnedOnExit
    }
}

function Get-ConfigFingerprint {
    param([object[]]$Groups)
    if ($null -eq $Groups -or $Groups.Count -eq 0) { return "" }
    $keys = @('ToolTitle','Enabled','TargetExePath','Arguments','PollIntervalSeconds','ProcessNameMatch',
              'RunHidden','AlertOnRestart','RestartAlertThreshold','ScheduledRestartEnabled','AutoStart',
              'MemoryLimitMB','MemoryAction','ShowPopup','AlertOnDisappear','ShowDisappearPopup',
              'FileWatchEnabled','FileWatchPath','FileWatchMethod','FileWatchInterval',
              'FileWatchUseGlobalWindow','FileWatchCooldownMin','FileWatchStaleNotify','FileWatchChangeNotify')
    $rows = @()
    foreach ($g in $Groups) {
        if ($null -eq $g) { continue }
        $parts = @()
        foreach ($k in $keys) {
            $v = $null
            if ($g -is [System.Collections.IDictionary]) { if ($g.Contains($k)) { $v = $g[$k] } }
            else { $p = $g.PSObject.Properties[$k]; if ($p) { $v = $p.Value } }
            if ($null -eq $v -or $v -is [DBNull]) { $v = '' }
            $parts += ($k + '=' + [string]$v)
        }
        # 多文件路径拍平（FileWatchPaths 每项 Path，顺序敏感）
        $paths = ''
        $pv = $null
        if ($g -is [System.Collections.IDictionary]) { if ($g.Contains('FileWatchPaths')) { $pv = $g['FileWatchPaths'] } }
        else { $p2 = $g.PSObject.Properties['FileWatchPaths']; if ($p2) { $pv = $p2.Value } }
        if ($null -ne $pv) {
            $paths = (@($pv) | ForEach-Object {
                if ($_ -is [System.Collections.IDictionary]) { [string]$_['Path'] }
                else { $p3 = $_.PSObject.Properties['Path']; if ($p3) { [string]$p3.Value } else { [string]$_ } }
            }) -join ','
        }
        $parts += ('FileWatchPaths=' + $paths)
        $rows += ($parts -join ';')
    }
    return ($rows -join '||')
}

# V1.0.81.32 未保存关窗提醒：比较当前指纹与已保存基准；无基准（首次载入）时不打扰。
function Test-ConfigUnsaved {
    param([string]$CurrentFp, $SavedFp)
    if ($null -eq $SavedFp -or [string]::IsNullOrEmpty([string]$SavedFp)) { return $false }
    return (-not [string]::Equals($CurrentFp, [string]$SavedFp, [System.StringComparison]::Ordinal))
}

# V1.0.81.32 未保存关窗提醒：生成确认文案（纯函数，便于 -SelfTest 断言）。
function Get-UnsavedClosePrompt {
    param([int]$GroupCount = 0)
    $s = "检测到 $GroupCount 个监控组的配置已修改但尚未保存到 config/config.json。`n`n现在退出会丢失这些改动（新增/删除/编辑的组与设置都不会写入配置文件）。`n`n是否仍要退出？"
    return $s
}

# ----------------------------- 子目录布局（V1.0.23 起：config / logs / export） -----------------------------
$ConfigDir = Join-Path $BaseDir "config"
$LogsDir   = Join-Path $BaseDir "logs"
$ExportDir = Join-Path $BaseDir "export"
# 确保子目录存在（首次运行新版时创建）
foreach ($d in @($ConfigDir, $LogsDir, $ExportDir)) {
    if (-not (Test-Path $d)) { try { New-Item -Path $d -ItemType Directory -Force | Out-Null } catch { } }
}
# 旧版扁平布局迁移：根目录 config.json / monitor.state.json / 导出 / monitor.log
# 首次运行新版时自动迁移到对应子目录，保证已有配置与日志不丢失。
$legacyCfg = Join-Path $BaseDir "config.json"
if ((Test-Path $legacyCfg) -and -not (Test-Path (Join-Path $ConfigDir "config.json"))) {
    try { Move-Item -Path $legacyCfg -Destination (Join-Path $ConfigDir "config.json") -Force } catch { }
}
$legacyState = Join-Path $BaseDir "monitor.state.json"
if ((Test-Path $legacyState) -and -not (Test-Path (Join-Path $ConfigDir "monitor.state.json"))) {
    try { Move-Item -Path $legacyState -Destination (Join-Path $ConfigDir "monitor.state.json") -Force } catch { }
}
try {
    Get-ChildItem -Path $BaseDir -Filter "config.export_*.json" -ErrorAction SilentlyContinue | ForEach-Object {
        $dest = Join-Path $ExportDir $_.Name
        if (-not (Test-Path $dest)) { Move-Item -Path $_.FullName -Destination $dest -Force }
    }
} catch { }
$legacyLog = Join-Path $BaseDir "monitor.log"
$todayLog  = Join-Path $LogsDir ("{0:yyyy-MM-dd}.log" -f (Get-Date))
if ((Test-Path $legacyLog) -and -not (Test-Path $todayLog)) {
    try { Move-Item -Path $legacyLog -Destination $todayLog -Force } catch { }
}

$ConfigFile = Join-Path $ConfigDir "config.json"

# V1.0.81.32 单任务操作：确认文案（纯函数，供 -SelfTest 断言，避免只能靠肉眼看弹窗）。
function Get-SingleTaskPrompt {
    param([ValidateSet('Restart','Disable')][string]$Action, [string]$GroupName, [int]$Count = 1)
    $label = if ($Count -gt 1) { "选中的 $Count 个任务" } else { "「$GroupName」" }
    if ($Action -eq 'Restart') {
        return "将重启 $label 对应的目标程序：`n1) 关闭该任务的当前进程`n2) 按当前界面配置单独重新拉起`n`n只影响该任务，其它任务与监控进程不受影响。`n`n是否继续？"
    }
    return "将停用 $label：`n1) 关闭该任务的当前进程`n2) 该组不再被监控、不再自动重启`n`n停用会写入配置文件并立即生效；可随时重新勾选启用。`n`n是否继续？"
}

# V1.0.81.32 单任务操作：从「该组匹配到的进程」中挑出真正属于看门狗已拉起的 PID（纯函数）。
# 语义与 PM 的 Select-LaunchedProcesses 一致：仅 AutoStart=true 的组可关；手动实例保留。
function Select-GroupStopPids {
    param($Group, [int[]]$LaunchedPids, $MatchedProcesses)
    $result = [System.Collections.Generic.List[int]]::new()
    if (-not $Group -or $Group.AutoStart -ne $true) { return @() }
    $pids = @($LaunchedPids)
    if ($pids.Count -eq 0) { return @() }
    foreach ($p in @($MatchedProcesses)) {
        if ($null -eq $p) { continue }
        $pidVal = 0
        try { $pidVal = [int]$p.Id } catch { continue }
        if ($pids -contains $pidVal) { [void]$result.Add($pidVal) }
    }
    return @($result.ToArray())
}

# V1.0.81.32 单任务操作：写 launched.json（把新拉起的 PID 记到该组键下，供后续停止/重启复用）。
# 与主程序 Save-LaunchedMap/Add-LaunchedPid 同格式：UTF-8 BOM + ConvertTo-Json -Depth 3。
# V1.0.81.32：保存设置时是否提示"465 不支持 CSV 附件"（纯函数，供 -SelfTest 断言）。
function Test-Need465AttachHint {
    param([int]$Port, [bool]$AttachCsv)
    return (($Port -eq 465) -and $AttachCsv)
}

# V1.0.81.32 并发加固：与 PM 同名同语义的 launched.json 独占锁（基于程序目录哈希）。
function Get-LaunchedLockName {
    $h = [System.IO.Path]::GetFullPath($BaseDir).ToLowerInvariant().GetHashCode()
    return ("Global\ProcessMonitor_Launched_" + [math]::Abs($h))
}
# 剔除已退出 PID（与 PM Prune-LaunchedPids 同语义，防 PID 复用误杀）
function Prune-LaunchedMapUi {
    param($Map)
    $result = @{}
    foreach ($k in $Map.Keys) {
        $alive = @()
        foreach ($pidVal in $Map[$k]) {
            try { if (Get-Process -Id ([int]$pidVal) -ErrorAction SilentlyContinue) { $alive += [int]$pidVal } } catch { }
        }
        if ($alive.Count -gt 0) { $result[$k] = $alive }
    }
    return $result
}

function Add-LaunchedPidForGroup {
    param([string]$Key, [int]$ProcessId)
    if ([string]::IsNullOrWhiteSpace($Key) -or $ProcessId -le 0) { return }
    $launchedFile = Join-Path $ConfigDir "monitor.launched.json"
    $map = @{}
    if (Test-Path -LiteralPath $launchedFile) {
        try {
            $o = Get-Content -Path $launchedFile -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($o -and $o.PSObject.Properties) {
                foreach ($prop in $o.PSObject.Properties) {
                    $vals = @()
                    foreach ($v in $prop.Value) { if ($v -match '^\d+$') { $vals += [int]$v } }
                    if ($vals.Count -gt 0) { $map[$prop.Name] = $vals }
                }
            }
        } catch { $map = @{} }
    }
    $mutex = $null; $owned = $false
    try {
        # 在锁内重读一次，保证"读-改-写"原子，不与 PM 互相覆盖
        try { $mutex = New-Object System.Threading.Mutex($false, (Get-LaunchedLockName)); $owned = $mutex.WaitOne(5000) } catch { $mutex = $null }
        if (Test-Path -LiteralPath $launchedFile) {
            try {
                $o2 = Get-Content -Path $launchedFile -Raw -Encoding UTF8 | ConvertFrom-Json
                if ($o2 -and $o2.PSObject.Properties) {
                    $map = @{}
                    foreach ($prop in $o2.PSObject.Properties) {
                        $vals = @(); foreach ($v in $prop.Value) { if ($v -match '^\d+$') { $vals += [int]$v } }
                        if ($vals.Count -gt 0) { $map[$prop.Name] = $vals }
                    }
                }
            } catch { }
        }
        $existing = @()
        if ($map.ContainsKey($Key)) { foreach ($x in $map[$Key]) { if ($x -match '^\d+$') { $existing += [int]$x } } }
        if ($existing -notcontains $ProcessId) { $existing += $ProcessId }
        $map[$Key] = $existing
        $map = Prune-LaunchedMapUi -Map $map
        $utf8Bom = New-Object System.Text.UTF8Encoding($true)
        $tmpFile = $launchedFile + ".tmp"
        [System.IO.File]::WriteAllText($tmpFile, ($map | ConvertTo-Json -Depth 3), $utf8Bom)
        Move-Item -LiteralPath $tmpFile -Destination $launchedFile -Force
    } catch { } finally {
        if ($owned -and $mutex) { try { $mutex.ReleaseMutex() } catch { } }
        if ($mutex) { try { $mutex.Dispose() } catch { } }
    }
}

# V1.0.81.32 重启抑制标志（与 PM 同格式同语义）：组键 -> 过期 Unix 秒，30 秒自动过期。
function Set-GroupRestartSuppress {
    param([string[]]$Keys, [int]$TtlSeconds = 30)
    if (-not $Keys -or $Keys.Count -eq 0) { return }
    $suppressFile = Join-Path $ConfigDir "monitor.suppress.json"
    $map = @{}
    if (Test-Path -LiteralPath $suppressFile) {
        try {
            $o = Get-Content -Path $suppressFile -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($o -and $o.PSObject.Properties) { foreach ($p in $o.PSObject.Properties) { $map[$p.Name] = [int]$p.Value } }
        } catch { $map = @{} }
    }
    $exp = [int][double]::Parse((Get-Date -UFormat %s)) + $TtlSeconds
    foreach ($k in $Keys) { if (-not [string]::IsNullOrWhiteSpace($k)) { $map[$k] = $exp } }
    try {
        $utf8Bom = New-Object System.Text.UTF8Encoding($true)
        [System.IO.File]::WriteAllText($suppressFile, ($map | ConvertTo-Json -Depth 3), $utf8Bom)
    } catch { }
}
function Clear-GroupRestartSuppress {
    param([string[]]$Keys)
    if (-not $Keys -or $Keys.Count -eq 0) { return }
    $suppressFile = Join-Path $ConfigDir "monitor.suppress.json"
    if (-not (Test-Path -LiteralPath $suppressFile)) { return }
    try {
        $o = Get-Content -Path $suppressFile -Raw -Encoding UTF8 | ConvertFrom-Json
        if (-not $o -or -not $o.PSObject.Properties) { return }
        $map = @{}
        foreach ($p in $o.PSObject.Properties) { $map[$p.Name] = [int]$p.Value }
        foreach ($k in $Keys) { if ($map.ContainsKey($k)) { $map.Remove($k) } }
        $utf8Bom = New-Object System.Text.UTF8Encoding($true)
        if ($map.Count -eq 0) { Remove-Item -LiteralPath $suppressFile -Force -ErrorAction SilentlyContinue }
        else { [System.IO.File]::WriteAllText($suppressFile, ($map | ConvertTo-Json -Depth 3), $utf8Bom) }
    } catch { }
}

# V1.0.81.32 单任务操作：按组拉起目标（复刻主程序 Start-Target 的关键参数）。
function Start-GroupTarget {
    param($Group)
    $sp = @{ FilePath = [string]$Group.TargetExePath; PassThru = $true; ErrorAction = "Stop" }
    if ($Group.RunHidden) { $sp.WindowStyle = "Hidden" }
    if ($Group.Arguments) {
        if ($Group.Arguments -is [System.Array]) { $sp.ArgumentList = $Group.Arguments }
        else { $sp.ArgumentList = ($Group.Arguments -split '\s+') }
    }
    try { $sp.WorkingDirectory = [System.IO.Path]::GetDirectoryName([string]$Group.TargetExePath) } catch { }
    return Start-Process @sp
}

# ----------------------------- 配置读写（GUI 与 SelfTest 共用） -----------------------------
$script:AppTitle = "ProcessMonitor"   # 全局标题默认值
# V1.0.73.3：修正为与主程序一致的状态文件路径。此前指向程序根目录（旧版扁平布局），
# 而主程序写在 config/ 子目录，导致界面读到的重启次数一直是 0。上方迁移逻辑已把旧文件搬到 config/。
$StateFile = Join-Path $ConfigDir "monitor.state.json"

# 邮件预警全局配置（默认值，载入配置时会被覆盖）
$EmailDefault = @{
    Enabled       = $false
    SmtpServer    = ""
    Port          = 25
    UseSsl        = $true
    UserName      = ""
    Password      = ""
    From          = ""
    To            = ""
    SubjectPrefix = "[进程监控预警]"
    IgnoreCertErrors = $false
}
$script:EmailConfig = @{} + $EmailDefault

# 全局定时重启配置默认值（GUI 与 SelfTest 共用；载入配置时会被覆盖）
$ScheduledRestartDefault = @{
    Enabled          = $false
    Time             = "07:00"
    Days             = @("Monday", "Tuesday", "Wednesday", "Thursday", "Friday")
    StopGraceSeconds = 10
    ForceFullRestart = $true
    ApplyToAll       = $true
    # V1.0.67 触发完成后邮件通知（复用「邮件预警」SMTP）：总开关 + 收件人覆盖 + 主题前缀覆盖
    NotifyOnComplete     = $false
    NotifyTo            = ""
    NotifySubjectPrefix = ""
}
$script:ScheduledRestart = @{} + $ScheduledRestartDefault

# V1.0.50 内存监控全局参数（判定口径/连续触发次数；载入配置时会被覆盖）
$MemoryMonitorDefault = @{ JudgeMode = "Max"; TriggerStreak = 2; PopupTimeoutSeconds = 10; PopupTopMost = $true; PopupWriteLog = $true }
$script:MemoryMonitor = @{} + $MemoryMonitorDefault
# V1.0.62 本机标识（多服务器部署区分来源）：顶层 ServerName / AppendServerNameToEmail（载入配置时会被覆盖）
$script:ServerName = ""
$script:AppendServerNameToEmail = $true
# V1.0.63 每日监控报告（汇总当天运行/异常，定时发邮件）：顶层 DailyReport（载入配置时会被覆盖）
$DailyReportDefault = @{
    Enabled         = $true   # V1.0.73.1：初始默认勾选「启用每日监控报告」
    Time            = "17:00"
    Days            = @("Monday", "Tuesday", "Wednesday", "Thursday", "Friday")
    IncludeStatus   = $true
    IncludeRestarts = $true
    IncludeMemory   = $true
    IncludeDisappear= $true
    OnlyOnAnomaly   = $false
    AttachCsv       = $true
}
$script:DailyReport = @{} + $DailyReportDefault
# V1.0.65 计划启停（定时停止窗口版监控 + 由任务计划程序定时启动）：顶层 ScheduledOnOff
$OnOffDefault = @{
    Enabled          = $false
    StopDay          = "Friday"
    StopTime         = "18:00"
    StartDay         = "Monday"
    StartTime        = "05:00"
    StartMode        = "Window"   # Window=窗口(需交互会话) | Hidden=后台(run-hidden.vbs)
    UseTaskScheduler = $false     # V1.0.73.1：初始默认不勾选「由本工具注册 Windows 任务计划程序自动启动」
    StopGraceSeconds = 10         # V1.0.65.13：计划启停停止时对已拉起目标先请求优雅退出并等待的宽限秒数
    # V1.0.67 触发完成后邮件通知（复用「邮件预警」SMTP）：启动/停止独立开关 + 收件人覆盖 + 主题前缀覆盖
    StartNotifyOnComplete = $false
    StopNotifyOnComplete  = $false
    NotifyTo             = ""
    NotifySubjectPrefix  = ""
}
$script:OnOff = @{} + $OnOffDefault
# V1.0.74.0 文件更新检测：全局时间约束（与主程序 ProcessMonitor.ps1 的 $FileWatchDefault 保持同源）
$FileWatchDefault = @{
    CalendarMode      = "TradingDay"
    Weekdays          = @("Monday","Tuesday","Wednesday","Thursday","Friday")
    Windows           = @(
        @{ Start="09:30"; End="11:30"; Enabled=$true },
        @{ Start="13:00"; End="15:00"; Enabled=$true }
    )
    HolidayFile       = "config/holidays.json"
    SkipOutsideWindow = $true
    StableMinutes     = 2
    StaleMinutes      = 5
}
$script:FileWatch = @{} + $FileWatchDefault
# 组级文件检测配置：键=组 ToolTitle，值=6 键哈希表。不放 DataTable 列，避免主表 18 列继续膨胀。
$script:FileWatchGroupCfg = @{}
# 超限动作 显示中文 <-> 存储英文 映射（表格 ComboBox 存中文，配置文件存英文）
$script:MemActionMap = @{ "无" = "None"; "发邮件" = "Email"; "重启" = "Restart"; "邮件+重启" = "EmailRestart"; "终止进程" = "Terminate"; "邮件+终止" = "EmailTerminate" }
$script:MemActionRev = @{ "None" = "无"; "Email" = "发邮件"; "Restart" = "重启"; "EmailRestart" = "邮件+重启"; "Terminate" = "终止进程"; "EmailTerminate" = "邮件+终止" }
# V1.0.51 超限动作选项集按 AutoStart 模式区分：true=看门狗管理(重启可用) / false=仅监控(终止可用)
$script:MemActionOptions = @{
    $true  = @("无", "发邮件", "重启", "邮件+重启")
    $false = @("无", "发邮件", "终止进程", "邮件+终止")
}

# ----------------------------- UI 偏好设置（自动执行启动窗口），存于 config.json 顶层 AutoStartWindow -----------------------------
# 与监控配置同文件管理，勾选/取消即写 config.json（用户预期即"写配置文件"）；
# 但导入/导出路径不读取该字段，故不会随配置导入/导出迁移，保持本机本地偏好。
$script:AutoStartWindow = $false   # 打开本工具时是否自动执行「启动(窗口)」
$script:StopOwnedOnExit = $true    # V1.0.53 停止(窗口)/关闭程序 时是否终止本程序拉起的进程（AutoStart=true）；外部进程(AutoStart=false)恒不终止
$script:ManualRestartNotify = $false       # V1.0.69 手动重启(窗口) 完成后是否发邮件通知（config.json 顶层，复用「邮件预警」SMTP）
$script:ManualRestartNotifyTo = ""         # 收件人覆盖（留空=复用邮件预警收件人）
$script:ManualRestartNotifyPrefix = ""     # 主题前缀覆盖（留空=复用邮件预警前缀）
$script:MonitorProcess = $null     # 由本工具启动的窗口版监控进程对象（用于 Toggle 停止）
$script:MonitorForm = $null        # 「监视器窗口」实例（避免重复打开，关闭时释放）

function Load-AutoStartPref {
    param([string]$Path)
    if (-not $Path) { $Path = $ConfigFile }
    if (Test-Path $Path) {
        try {
            $raw = Get-Content -Path $Path -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($raw.PSObject.Properties['AutoStartWindow']) { $script:AutoStartWindow = [bool]$raw.AutoStartWindow }
        } catch { }
    }
}

# 仅更新 config.json 顶层 AutoStartWindow，保留其余内容（AppTitle/Email/Groups），避免误触校验或覆盖监控组
function Set-AutoStartPref {
    param([string]$Path, [bool]$Value)
    if (-not $Path) { $Path = $ConfigFile }
    $script:AutoStartWindow = [bool]$Value
    if (Test-Path $Path) {
        try {
            $raw = Get-Content -Path $Path -Raw -Encoding UTF8 | ConvertFrom-Json
            # 用 Add-Member -Force 更新属性：直接 $raw.AutoStartWindow= 在本环境对 ConvertFrom-Json 对象会静默失败（catch 吞掉），导致已存在 config.json 时开关不落盘
            $raw | Add-Member -MemberType NoteProperty -Name "AutoStartWindow" -Value ([bool]$Value) -Force
            $json = $raw | ConvertTo-Json -Depth 4
            $utf8Bom = New-Object System.Text.UTF8Encoding($true)
            [System.IO.File]::WriteAllText($Path, $json, $utf8Bom)
            return $true
        } catch { }
    } else {
        # 配置文件尚不存在：仅写入含 AutoStartWindow 的骨架，避免触发完整校验
        $o = New-Object PSObject
        $o | Add-Member -MemberType NoteProperty -Name "AutoStartWindow" -Value ([bool]$Value)
        $o | Add-Member -MemberType NoteProperty -Name "Groups" -Value @()
        $json = $o | ConvertTo-Json -Depth 2
        $utf8Bom = New-Object System.Text.UTF8Encoding($true)
        try { [System.IO.File]::WriteAllText($Path, $json, $utf8Bom); return $true } catch { }
    }
    return $false
}

# V1.0.69 手动重启通知偏好（ManualRestartNotify），存于 config.json 顶层，与 AutoStartWindow 同机制
function Load-ManualRestartNotifyPref {
    param([string]$Path)
    if (-not $Path) { $Path = $ConfigFile }
    if (Test-Path $Path) {
        try {
            $raw = Get-Content -Path $Path -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($raw.PSObject.Properties['ManualRestartNotify']) { $script:ManualRestartNotify = [bool]$raw.ManualRestartNotify }
            if ($raw.PSObject.Properties['ManualRestartNotifyTo']) { $script:ManualRestartNotifyTo = [string]$raw.ManualRestartNotifyTo }
            if ($raw.PSObject.Properties['ManualRestartNotifyPrefix']) { $script:ManualRestartNotifyPrefix = [string]$raw.ManualRestartNotifyPrefix }
        } catch { }
    }
}
Load-AutoStartPref   # GUI 启动时从 config.json 载入偏好（SelfTest 中改用临时文件，不污染真实 config.json）
Load-ManualRestartNotifyPref

# V1.0.53 退出清理自有进程偏好（StopOwnedOnExit），存于 config.json 顶层，与 AutoStartWindow 同机制
function Load-StopOwnedPref {
    param([string]$Path)
    if (-not $Path) { $Path = $ConfigFile }
    if (Test-Path $Path) {
        try {
            $raw = Get-Content -Path $Path -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($raw.PSObject.Properties['StopOwnedOnExit']) { $script:StopOwnedOnExit = [bool]$raw.StopOwnedOnExit }
        } catch { }
    }
}

function Set-StopOwnedPref {
    param([string]$Path, [bool]$Value)
    if (-not $Path) { $Path = $ConfigFile }
    $script:StopOwnedOnExit = [bool]$Value
    if (Test-Path $Path) {
        try {
            $raw = Get-Content -Path $Path -Raw -Encoding UTF8 | ConvertFrom-Json
            $raw | Add-Member -MemberType NoteProperty -Name "StopOwnedOnExit" -Value ([bool]$Value) -Force
            $json = $raw | ConvertTo-Json -Depth 4
            $utf8Bom = New-Object System.Text.UTF8Encoding($true)
            [System.IO.File]::WriteAllText($Path, $json, $utf8Bom)
        } catch { }
    }
}

Load-StopOwnedPref   # GUI 启动时从 config.json 载入偏好

# V1.0.81.32 窗口几何持久化：纯函数（不依赖 GUI，供 -SelfTest 断言）
# 存 config.json 顶层 MainWindow 键 {X,Y,Width,Height,WindowState}，不动 Groups/其它偏好
function Get-MainWindowGeometryData {
    param([int]$X, [int]$Y, [int]$Width, [int]$Height, [string]$WindowState)
    if ($Width -lt 320)  { $Width = 320 }
    if ($Height -lt 240) { $Height = 240 }
    $st = [string]$WindowState
    if ($st -ne "Maximized" -and $st -ne "Minimized") { $st = "Normal" }
    $o = @{}
    $o["X"] = [int]$X; $o["Y"] = [int]$Y
    $o["Width"] = [int]$Width; $o["Height"] = [int]$Height
    $o["WindowState"] = $st
    return $o
}

# 判定窗口矩形是否与任一屏幕工作区相交（多显示器/拔屏保护）；ScreenRects 为 Rectangle[]，纯函数
function Test-GeometryOnScreen {
    param([int]$X, [int]$Y, [int]$Width, [int]$Height, $ScreenRects)
    if ($null -eq $ScreenRects) { return $false }
    foreach ($r in @($ScreenRects)) {
        if ($null -eq $r) { continue }
        $rx = [int]$r.X; $ry = [int]$r.Y
        $rw = [int]$r.Width; $rh = [int]$r.Height
        if (($X -lt ($rx + $rw)) -and (($X + $Width) -gt $rx) -and ($Y -lt ($ry + $rh)) -and (($Y + $Height) -gt $ry)) { return $true }
    }
    return $false
}

function Load-MainWindowGeometry {
    param([string]$Path)
    if (-not $Path) { $Path = $ConfigFile }
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    try {
        $raw = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($null -eq $raw) { return $null }
        if (-not $raw.PSObject.Properties['MainWindow']) { return $null }
        $g = $raw.MainWindow
        return (Get-MainWindowGeometryData -X $g.X -Y $g.Y -Width $g.Width -Height $g.Height -WindowState $g.WindowState)
    } catch { return $null }
}

function Save-MainWindowGeometry {
    param([string]$Path, $Geometry)
    if (-not $Path) { $Path = $ConfigFile }
    if ($null -eq $Geometry) { return $false }
    if ($Geometry.WindowState -eq "Minimized") { return $false }
    try {
        if (Test-Path -LiteralPath $Path) {
            $raw = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($null -eq $raw) { $raw = New-Object PSObject }
        } else {
            $raw = New-Object PSObject
        }
        $val = [ordered]@{
            X = [int]$Geometry.X; Y = [int]$Geometry.Y
            Width = [int]$Geometry.Width; Height = [int]$Geometry.Height
            WindowState = [string]$Geometry.WindowState
        }
        $raw | Add-Member -MemberType NoteProperty -Name "MainWindow" -Value $val -Force
        $json = $raw | ConvertTo-Json -Depth 6
        $utf8Bom = New-Object System.Text.UTF8Encoding($true)
        [System.IO.File]::WriteAllText($Path, $json, $utf8Bom)
        return $true
    } catch { return $false }
}

function Get-GroupKey {
    param($Group, [int]$Index)
    if ($Group.GroupId) { return [string]$Group.GroupId }
    return [string]$Index
}

# V1.0.81.32 配置表计数自动刷新：从 monitor.state.json 重读各组重启次数，只更新 RestartCount 列。
# 按行索引作键（与表格填充一致，见 2182 行 Get-GroupKey）；只改 RestartCount、不碰其它单元格，
# 避免覆盖用户正在编辑的配置。返回是否真正刷新过（供定时器按 mtime 节流）。
function Update-RestartCountColumn {
    param([System.Data.DataTable]$DataTable, [string]$StatePath)
    if ($null -eq $DataTable -or -not $StatePath -or -not (Test-Path -LiteralPath $StatePath)) { return $false }
    try {
        $raw = Get-Content -LiteralPath $StatePath -Raw -Encoding UTF8 | ConvertFrom-Json
        if (-not $raw -or -not $raw.PSObject.Properties['Groups']) { return $false }
        $changed = $false
        for ($i = 0; $i -lt $DataTable.Rows.Count; $i++) {
            $k = [string]$i
            $v = 0
            if ($raw.Groups.PSObject.Properties[$k]) { $v = [int]$raw.Groups.$k }
            $cur = [int]$DataTable.Rows[$i]["RestartCount"]
            if ($cur -ne $v) { $DataTable.Rows[$i]["RestartCount"] = $v; $changed = $true }
        }
        return $changed
    } catch { return $false }
}

# V1.0.81.32 实时状态进主表：按快照把每组 状态/PID/内存MB 写回 DataTable（纯函数，供 -SelfTest 断言）
# 快照行按「名称」= ToolTitle 匹配；只写这 3 列，不碰配置列。返回是否有变化。
function Update-LiveStatusColumns {
    param([System.Data.DataTable]$DataTable, $Snapshot)
    if ($null -eq $DataTable) { return $false }
    if ($null -eq $Snapshot) { return $false }
    $map = @{}
    foreach ($row in @($Snapshot)) {
        if ($null -eq $row) { continue }
        try {
            $nm = if ($row.PSObject.Properties["名称"]) { [string]$row.名称 } else { "" }
            if (-not $nm) { continue }
            $st = if ($row.PSObject.Properties["状态"]) { [string]$row.状态 } else { "" }
            $procId = if ($row.PSObject.Properties["PID"]) { [string]$row.PID } else { "" }
            $mem = if ($row.PSObject.Properties["内存MB"]) { [string]$row.内存MB } else { "" }
            # V1.0.81.32：同名多进程（如服务监控台 4 实例）的 PID 逗号分隔全部显示；
            # 状态/内存沿用覆盖（取快照最后一行），只聚合 PID 列。
            if ($map.ContainsKey($nm)) {
                $cur = $map[$nm]
                if ($procId -and $procId -ne "-" -and $cur.P -notlike "*,$procId*" -and $cur.P -ne $procId) {
                    if ($cur.P -and $cur.P -ne "-") { $cur.P = $cur.P + "," + $procId } else { $cur.P = $procId }
                }
                $cur.S = $st
                $cur.M = $mem
            } else {
                $map[$nm] = @{ S=$st; P=$procId; M=$mem }
            }
        } catch { }
    }
    $changed = $false
    for ($i = 0; $i -lt $DataTable.Rows.Count; $i++) {
        $title = [string]$DataTable.Rows[$i]["ToolTitle"]
        $v = $null
        if ($title -and $map.ContainsKey($title)) { $v = $map[$title] }
        $newS = if ($v) { $v.S } else { "" }
        $newP = if ($v) { $v.P } else { "" }
        $newM = if ($v) { $v.M } else { "" }
        $curS = if ($DataTable.Rows[$i]["LiveStatus"] -is [DBNull]) { "" } else { [string]$DataTable.Rows[$i]["LiveStatus"] }
        $curP = if ($DataTable.Rows[$i]["LivePid"]    -is [DBNull]) { "" } else { [string]$DataTable.Rows[$i]["LivePid"] }
        $curM = if ($DataTable.Rows[$i]["LiveMem"]    -is [DBNull]) { "" } else { [string]$DataTable.Rows[$i]["LiveMem"] }
        if ($curS -ne $newS -or $curP -ne $newP -or $curM -ne $newM) {
            $DataTable.Rows[$i]["LiveStatus"] = $newS
            $DataTable.Rows[$i]["LivePid"]    = $newP
            $DataTable.Rows[$i]["LiveMem"]    = $newM
            $changed = $true
        }
    }
    return $changed
}

# V1.0.81.32：按"名称"去重统计运行中组数（快照是一进程一行，多实例会重复）。
# 供 KPI 卡「运行中目标」显示组数；纯函数不依赖 GUI，供 -SelfTest 断言。
function Get-RunningGroupCount {
    param($Snapshot)
    $names = @{}
    foreach ($row in @($Snapshot)) {
        if (-not $row) { continue }
        try {
            $nm = if ($row.PSObject.Properties["名称"]) { [string]$row.名称 } else { "" }
            $st = if ($row.PSObject.Properties["状态"]) { [string]$row.状态 } else { "" }
            if ($nm -and $st -eq "运行中" -and -not $names.ContainsKey($nm)) { $names[$nm] = $true }
        } catch { }
    }
    return $names.Count
}

# V1.0.81.32 日志查看器纯函数：列出日志文件（纯读，供 -SelfTest 断言）
function Get-LogFileList {
    param([string]$Dir)
    $list = @()
    if (-not $Dir -or -not (Test-Path -LiteralPath $Dir)) { return $list }
    try {
        $files = Get-ChildItem -LiteralPath $Dir -File | Where-Object { $_.Name -match '\.log(\.\d+)?$' } | Sort-Object LastWriteTime -Descending
        foreach ($f in $files) { $list += $f.Name }
    } catch { }
    return $list
}

# V1.0.81.32 日志查看器纯函数：读日志尾部 N 行 + 关键词筛选（纯读，供 -SelfTest 断言）
function Get-LogTail {
    param([string]$Path, [int]$MaxLines = 2000, [string]$Keyword = "")
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return @("(文件不存在)") }
    try {
        $lines = [System.IO.File]::ReadAllLines($Path)
        if ($lines.Count -gt $MaxLines) { $lines = $lines[($lines.Count - $MaxLines)..($lines.Count - 1)] }
        if ($Keyword) {
            $lines = @($lines | Where-Object { $_ -match [regex]::Escape($Keyword) })
            if ($lines.Count -eq 0) { return @("(无匹配行)") }
        }
        return @($lines)
    } catch { return @("(读取失败: " + $_.Exception.Message + ")") }
}

# V1.0.73.3：与主程序同款的状态读取——解析失败先从 .bak 恢复，绝不静默归零
function Read-StateCounts {
    param([string]$File, [hashtable]$Target)
    $raw = Get-Content -LiteralPath $File -Raw -Encoding UTF8 | ConvertFrom-Json
    if (-not $raw -or -not $raw.PSObject.Properties['Groups']) { throw "状态文件缺少 Groups 节点" }
    foreach ($prop in $raw.Groups.PSObject.Properties) { $Target[[string]$prop.Name] = [int]$prop.Value }
}

function Load-State {
    param($Groups, [string]$Path)
    $file = if ($Path) { $Path } else { $StateFile }
    $state = @{}
    if (Test-Path $file) {
        $loaded = $false
        try {
            Read-StateCounts -File $file -Target $state
            $loaded = $true
        } catch {
            Write-Log ("状态文件损坏，尝试从备份恢复: " + $_.Exception.Message + "（" + $file + "）")
        }
        if (-not $loaded) {
            $bak = $file + ".bak"
            $state = @{}
            if (Test-Path -LiteralPath $bak) {
                try {
                    Read-StateCounts -File $bak -Target $state
                    Write-Log ("已从备份恢复重启计数: " + $bak)
                } catch {
                    Write-Log ("备份也不可用，计数将从 0 开始: " + $_.Exception.Message)
                }
            } else {
                Write-Log ("没有可用备份，计数将从 0 开始（请检查状态文件目录）")
            }
        }
    }
    for ($i = 0; $i -lt $Groups.Count; $i++) {
        $key = Get-GroupKey -Group $Groups[$i] -Index $i
        if (-not $state.ContainsKey($key)) { $state[$key] = 0 }
    }
    return $state
}

function Save-State {
    param($State, [string]$Path)
    if (-not $Path) { $Path = $StateFile }
    $o = New-Object PSObject
    $groupsObj = New-Object PSObject
    foreach ($key in $State.Keys | Sort-Object) {
        $groupsObj | Add-Member -MemberType NoteProperty -Name $key -Value $State[$key] -Force
    }
    $o | Add-Member -MemberType NoteProperty -Name "Groups" -Value $groupsObj
    $json = $o | ConvertTo-Json -Depth 3
    $utf8Bom = New-Object System.Text.UTF8Encoding($true)
    $tmp = $Path + ".tmp"
    try {
        if (Test-Path -LiteralPath $Path) {
            try {
                $probe = @{}
                Read-StateCounts -File $Path -Target $probe
                Copy-Item -LiteralPath $Path -Destination ($Path + ".bak") -Force
            } catch { }
        }
        [System.IO.File]::WriteAllText($tmp, $json, $utf8Bom)
        Move-Item -LiteralPath $tmp -Destination $Path -Force
    } catch {
        Write-Log ("保存状态文件失败，旧文件保留: " + $_.Exception.Message)
        try { if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force } } catch { }
    }
}

function Load-ConfigGroups {
    param($Path)
    $groups = @()
    $script:AppTitle = "ProcessMonitor"
    if (Test-Path $Path) {
        try {
            $raw = Get-Content -Path $Path -Raw -Encoding UTF8 | ConvertFrom-Json
            $rawGroups = $null
            if ($raw -is [System.Array]) {
                $rawGroups = $raw
            } elseif ($raw.PSObject.Properties['Groups']) {
                if ($raw.PSObject.Properties['AppTitle']) { $script:AppTitle = [string]$raw.AppTitle }
                $rawGroups = $raw.Groups
            } else {
                $rawGroups = @($raw)
            }
            foreach ($item in $rawGroups) {
                $g = @{}
                foreach ($prop in $item.PSObject.Properties) { $g[$prop.Name] = $prop.Value }
                # V1.0.74.0：把组级文件检测配置单独存字典（不进 DataTable 列）
                if ($g.ContainsKey('FileWatchEnabled') -or $g.ContainsKey('FileWatchPath') -or $g.ContainsKey('FileWatchPaths')) {
                    $key = [string]$g.ToolTitle
                    # V1.0.75.0：读 FileWatchPaths 数组，老单值 FileWatchPath 包装成单元素
                    $loadedPaths = @()
                    if ($g.ContainsKey('FileWatchPaths')) {
                        foreach ($it in @($g.FileWatchPaths)) {
                            if ($null -eq $it -or $it -is [DBNull]) { continue }
                            $pp = ""; $ee = $true
                            if ($it -is [hashtable]) {
                                $pp = [string]$it['Path']
                                if ($it.ContainsKey('Enabled')) { $ee = [bool]$it['Enabled'] }
                            } elseif ($it -is [System.Management.Automation.PSCustomObject]) {
                                $pp = [string]$it.Path
                                if ($it.PSObject.Properties['Enabled']) { $ee = [bool]$it.Enabled }
                            } elseif ($it -is [string]) { $pp = $it }
                            else { continue }
                            if ($pp.Trim()) { $loadedPaths += @{ Path=$pp.Trim(); Enabled=$ee } }
                        }
                    }
                    if ($loadedPaths.Count -eq 0 -and $g.ContainsKey('FileWatchPath') -and [string]$g.FileWatchPath) {
                        $loadedPaths += @{ Path=[string]$g.FileWatchPath; Enabled=$true }
                    }
                    $script:FileWatchGroupCfg[$key] = @{
                        FileWatchEnabled         = if ($g.ContainsKey('FileWatchEnabled')) { [bool]$g.FileWatchEnabled } else { $false }
                        FileWatchPath            = if ($loadedPaths.Count -gt 0) { [string]$loadedPaths[0].Path } else { "" }
                        FileWatchPaths           = @($loadedPaths)
                        FileWatchMethod          = if ($g.ContainsKey('FileWatchMethod') -and [string]$g.FileWatchMethod -in @('MTimeSize','Hash')) { [string]$g.FileWatchMethod } else { 'MTimeSize' }
                        FileWatchInterval        = if ($g.ContainsKey('FileWatchInterval')) { [int]$g.FileWatchInterval } else { 0 }
                        FileWatchUseGlobalWindow = if ($g.ContainsKey('FileWatchUseGlobalWindow')) { [bool]$g.FileWatchUseGlobalWindow } else { $true }
                        FileWatchCooldownMin     = if ($g.ContainsKey('FileWatchCooldownMin')) { [int]$g.FileWatchCooldownMin } else { 10 }
                        FileWatchStaleNotify     = if ($g.ContainsKey('FileWatchStaleNotify')) { [bool]$g.FileWatchStaleNotify } else { $false }
                        FileWatchChangeNotify    = if ($g.ContainsKey('FileWatchChangeNotify')) { [bool]$g.FileWatchChangeNotify } else { $false }
                    }
                }
                $groups += $g
            }
            if ($raw.PSObject.Properties['Email']) {
                foreach ($p in $raw.Email.PSObject.Properties) { $script:EmailConfig[$p.Name] = $p.Value }
            }
            if ($raw.PSObject.Properties['ScheduledRestart']) {
                foreach ($p in $raw.ScheduledRestart.PSObject.Properties) {
                    if ($p.Name -eq 'Days') { $script:ScheduledRestart['Days'] = @($p.Value) }
                    else { $script:ScheduledRestart[$p.Name] = $p.Value }
                }
            }
            if ($raw.PSObject.Properties['MemoryMonitor']) {
                foreach ($p in $raw.MemoryMonitor.PSObject.Properties) { $script:MemoryMonitor[$p.Name] = $p.Value }
            }
            if ($raw.PSObject.Properties['ServerName']) {
                try { $script:ServerName = [string]$raw.ServerName } catch { $script:ServerName = "" }
            }
            if ($raw.PSObject.Properties['AppendServerNameToEmail']) {
                try { $script:AppendServerNameToEmail = [bool]$raw.AppendServerNameToEmail } catch { $script:AppendServerNameToEmail = $true }
            }
            if ($raw.PSObject.Properties['DailyReport']) {
                foreach ($p in $raw.DailyReport.PSObject.Properties) {
                    if ($p.Name -eq 'Days') { $script:DailyReport['Days'] = @($p.Value) }
                    elseif ($p.Name -eq 'Time') {
                        # V1.0.73.1：载入防御——旧版 bug 可能把 Time 写坏成 bool(true)，非 HH:mm 格式回退默认 17:00
                        $t = [string]$p.Value
                        $script:DailyReport['Time'] = if ($t -match '^\d{1,2}:\d{2}$') { $t } else { [string]$DailyReportDefault['Time'] }
                    }
                    else { $script:DailyReport[$p.Name] = $p.Value }
                }
            }
            if ($raw.PSObject.Properties['ScheduledOnOff']) {
                foreach ($p in $raw.ScheduledOnOff.PSObject.Properties) {
                    $script:OnOff[$p.Name] = $p.Value
                }
            }
            if ($raw.PSObject.Properties['FileWatch']) {
                foreach ($p in $raw.FileWatch.PSObject.Properties) {
                    if ($p.Name -in @('Weekdays','Days')) { $script:FileWatch['Weekdays'] = @($p.Value) }
                    elseif ($p.Name -eq 'Windows') { $script:FileWatch['Windows'] = @($p.Value) }
                    else { $script:FileWatch[$p.Name] = $p.Value }
                }
            }
        } catch { }
    }
    return $groups
}

function Save-ConfigGroups {
    param($Path, $Groups, [string]$AppTitle, [switch]$IncludeAutoStart, [switch]$RedactSecrets)
    $arr = @()
    foreach ($g in $Groups) {
        $o = New-Object PSObject
        $o | Add-Member -MemberType NoteProperty -Name "ToolTitle"           -Value ([string]$g.ToolTitle)
        $o | Add-Member -MemberType NoteProperty -Name "Enabled"            -Value ([bool]$(if ($null -eq $g.Enabled) { $true } else { $g.Enabled }))
        $o | Add-Member -MemberType NoteProperty -Name "TargetExePath"      -Value ([string]$g.TargetExePath)
        $o | Add-Member -MemberType NoteProperty -Name "Arguments"          -Value ([string]$g.Arguments)
        $o | Add-Member -MemberType NoteProperty -Name "PollIntervalSeconds" -Value ([int]$g.PollIntervalSeconds)
        $o | Add-Member -MemberType NoteProperty -Name "ProcessNameMatch"   -Value ([string]$g.ProcessNameMatch)
        $o | Add-Member -MemberType NoteProperty -Name "RunHidden"          -Value ([bool]$g.RunHidden)
        $o | Add-Member -MemberType NoteProperty -Name "AlertOnRestart"     -Value ([bool]$g.AlertOnRestart)
        $o | Add-Member -MemberType NoteProperty -Name "RestartAlertThreshold" -Value ([int]$g.RestartAlertThreshold)
        $o | Add-Member -MemberType NoteProperty -Name "ScheduledRestartEnabled" -Value ([bool]$(if ($null -eq $g.ScheduledRestartEnabled) { $false } else { $g.ScheduledRestartEnabled }))
        $o | Add-Member -MemberType NoteProperty -Name "AutoStart" -Value ([bool]$(if ($null -eq $g.AutoStart -or $g.AutoStart -is [DBNull]) { $true } else { $g.AutoStart }))
        $o | Add-Member -MemberType NoteProperty -Name "MemoryLimitMB" -Value ([int]$(if ($null -eq $g.MemoryLimitMB -or $g.MemoryLimitMB -is [DBNull]) { 0 } else { $g.MemoryLimitMB }))
        $o | Add-Member -MemberType NoteProperty -Name "MemoryAction" -Value ([string]$(if ($g.MemoryAction) { $g.MemoryAction } else { "None" }))
        $o | Add-Member -MemberType NoteProperty -Name "ShowPopup" -Value ([bool]$(if ($null -eq $g.ShowPopup -or $g.ShowPopup -is [DBNull]) { $false } else { $g.ShowPopup }))
        $o | Add-Member -MemberType NoteProperty -Name "AlertOnDisappear" -Value ([bool]$(if ($null -eq $g.AlertOnDisappear -or $g.AlertOnDisappear -is [DBNull]) { $true } else { $g.AlertOnDisappear }))
        $o | Add-Member -MemberType NoteProperty -Name "ShowDisappearPopup" -Value ([bool]$(if ($null -eq $g.ShowDisappearPopup -or $g.ShowDisappearPopup -is [DBNull]) { $false } else { $g.ShowDisappearPopup }))
        # V1.0.74.0 文件更新检测（6 键）：bool 显式转换避免 [bool]"False"=$true 的坑
        $o | Add-Member -MemberType NoteProperty -Name "FileWatchEnabled" -Value ([bool]$(if ($null -eq $g.FileWatchEnabled -or $g.FileWatchEnabled -is [DBNull]) { $false } else { $g.FileWatchEnabled }))
        $o | Add-Member -MemberType NoteProperty -Name "FileWatchPath" -Value ([string]$(if ($null -eq $g.FileWatchPath -or $g.FileWatchPath -is [DBNull]) { "" } else { $g.FileWatchPath }))
        # V1.0.75.0：多文件路径数组（每项 Path/Enabled）；老单值仍保留在 FileWatchPath 便于回退
        $savePaths = @()
        if ($g.ContainsKey('FileWatchPaths')) {
        foreach ($it in @($g.FileWatchPaths)) {
            if ($null -eq $it -or $it -is [DBNull]) { continue }
            $pp = ""; $ee = $true
            if ($it -is [hashtable]) {
                # V1.0.77.0：字典里存的是真 hashtable，必须用 ['Path'] 取键；此前用 .Path 恒为空，导致保存成 [null]
                $pp = [string]$it['Path']
                if ($it.ContainsKey('Enabled')) { $ee = [bool]$it['Enabled'] }
            } elseif ($it -is [System.Management.Automation.PSCustomObject]) {
                $pp = [string]$it.Path
                if ($it.PSObject.Properties['Enabled']) { $ee = [bool]$it.Enabled }
            } elseif ($it -is [string]) { $pp = $it }
            else { continue }
            if ($pp.Trim()) { $savePaths += @{ Path=$pp.Trim(); Enabled=$ee } }
        }
        }
        $o | Add-Member -MemberType NoteProperty -Name "FileWatchPaths" -Value @($savePaths)
        $fwMethod = [string]$g.FileWatchMethod; if ($fwMethod -notin @('MTimeSize','Hash')) { $fwMethod = 'MTimeSize' }
        $o | Add-Member -MemberType NoteProperty -Name "FileWatchMethod" -Value $fwMethod
        $o | Add-Member -MemberType NoteProperty -Name "FileWatchInterval" -Value ([int]$(if ($null -eq $g.FileWatchInterval -or $g.FileWatchInterval -is [DBNull]) { 0 } else { $g.FileWatchInterval }))
        $o | Add-Member -MemberType NoteProperty -Name "FileWatchUseGlobalWindow" -Value ([bool]$(if ($null -eq $g.FileWatchUseGlobalWindow -or $g.FileWatchUseGlobalWindow -is [DBNull]) { $true } else { $g.FileWatchUseGlobalWindow }))
        $o | Add-Member -MemberType NoteProperty -Name "FileWatchCooldownMin" -Value ([int]$(if ($null -eq $g.FileWatchCooldownMin -or $g.FileWatchCooldownMin -is [DBNull]) { 10 } else { $g.FileWatchCooldownMin }))
        $o | Add-Member -MemberType NoteProperty -Name "FileWatchStaleNotify" -Value ([bool]$(if ($null -eq $g.FileWatchStaleNotify -or $g.FileWatchStaleNotify -is [DBNull]) { $false } else { $g.FileWatchStaleNotify }))
        $o | Add-Member -MemberType NoteProperty -Name "FileWatchChangeNotify" -Value ([bool]$(if ($null -eq $g.FileWatchChangeNotify -or $g.FileWatchChangeNotify -is [DBNull]) { $false } else { $g.FileWatchChangeNotify }))
        if ($g.GroupId) { $o | Add-Member -MemberType NoteProperty -Name "GroupId" -Value ([string]$g.GroupId) }
        $arr += $o
    }
    # 邮件预警全局配置
    $emailObj = New-Object PSObject
    # V1.0.81.32：-RedactSecrets 时对密码/账号/收发件人清空，避免导出文件外泄（导出走此开关）。
    $emailSource = if ($RedactSecrets) { Get-RedactedEmailConfig -EmailConfig $script:EmailConfig } else { $script:EmailConfig }
    foreach ($k in $emailSource.Keys) {
        $emailObj | Add-Member -MemberType NoteProperty -Name $k -Value $emailSource[$k] -Force
    }
    # 全局定时重启配置
    $schedObj = New-Object PSObject
    foreach ($k in $script:ScheduledRestart.Keys) {
        $schedObj | Add-Member -MemberType NoteProperty -Name $k -Value $script:ScheduledRestart[$k] -Force
    }
    # V1.0.50 内存监控全局参数
    $mmObj = New-Object PSObject
    foreach ($k in $script:MemoryMonitor.Keys) {
        $mmObj | Add-Member -MemberType NoteProperty -Name $k -Value $script:MemoryMonitor[$k] -Force
    }
    # V1.0.63 每日监控报告全局参数：归一化 bool 字段与 Days 数组，避免载入异常值写入配置
    $dailyNorm = @{} + $DailyReportDefault
    foreach ($k in $script:DailyReport.Keys) {
        if ($k -eq 'Days') {
            $v = $script:DailyReport['Days']
            $dailyNorm['Days'] = if ($v) { @($v) } else { @("Monday","Tuesday","Wednesday","Thursday","Friday") }
        } elseif ($DailyReportDefault.ContainsKey($k)) {
            # V1.0.73.1：按默认值类型归一化——bool 字段才强转 bool；Time 校验 HH:mm 格式。
            # 修复：旧版把所有非 Days 字段一律 [bool] 强转，"17:00" 被写成 true，界面发送时间显示 "True"。
            if ($DailyReportDefault[$k] -is [bool]) {
                try { $dailyNorm[$k] = [bool]$script:DailyReport[$k] } catch { $dailyNorm[$k] = $DailyReportDefault[$k] }
            } elseif ($k -eq 'Time') {
                $t = [string]$script:DailyReport[$k]
                $dailyNorm[$k] = if ($t -match '^\d{1,2}:\d{2}$') { $t } else { [string]$DailyReportDefault[$k] }
            } else {
                $dailyNorm[$k] = [string]$script:DailyReport[$k]
            }
        }
    }
    $dailyObj = New-Object PSObject
    foreach ($k in $dailyNorm.Keys) {
        $dailyObj | Add-Member -MemberType NoteProperty -Name $k -Value $dailyNorm[$k] -Force
    }
    # V1.0.74.0 文件更新检测全局配置：按默认值类型归一化，Windows 是对象数组原样保留
    $fwNorm = @{} + $FileWatchDefault
    foreach ($k in $script:FileWatch.Keys) {
        if ($k -in @('Weekdays','Windows')) {
            $fwNorm[$k] = if ($script:FileWatch[$k]) { @($script:FileWatch[$k]) } else { @($FileWatchDefault[$k]) }
        } elseif ($FileWatchDefault[$k] -is [bool]) {
            try { $fwNorm[$k] = [bool]$script:FileWatch[$k] } catch { $fwNorm[$k] = $FileWatchDefault[$k] }
        } else {
            $v = [string]$script:FileWatch[$k]
            $fwNorm[$k] = if ($v) { $v } else { [string]$FileWatchDefault[$k] }
        }
    }
    $fwObj = New-Object PSObject
    foreach ($k in $fwNorm.Keys) { $fwObj | Add-Member -MemberType NoteProperty -Name $k -Value $fwNorm[$k] -Force }
    # 顶层元信息 + 六类配置（应用标题 / 邮件设置 / 全局定时重启 / 内存监控 / 每日报告 / 文件更新检测）
    # SchemaVersion 标识当前配置文件结构（含 AppTitle + 多组 Groups + Email 预警 + ScheduledRestart + DailyReport），便于跨版本识别与兼容
    # ExportedAt 记录导出时间，便于按时间归档与核对
    $root = New-Object PSObject
    $root | Add-Member -MemberType NoteProperty -Name "SchemaVersion" -Value "4"
    $root | Add-Member -MemberType NoteProperty -Name "ExportedAt"    -Value (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
    $root | Add-Member -MemberType NoteProperty -Name "AppTitle"      -Value ([string]$AppTitle)
    $root | Add-Member -MemberType NoteProperty -Name "Email"        -Value $emailObj
    $root | Add-Member -MemberType NoteProperty -Name "ScheduledRestart" -Value $schedObj
    $root | Add-Member -MemberType NoteProperty -Name "MemoryMonitor" -Value $mmObj
    $root | Add-Member -MemberType NoteProperty -Name "DailyReport"  -Value $dailyObj
    $root | Add-Member -MemberType NoteProperty -Name "FileWatch"    -Value $fwObj
    # V1.0.65 计划启停全局参数：归一化 bool 字段，避免载入异常值写入配置
    $onOffObj = New-Object PSObject
    foreach ($k in $script:OnOff.Keys) {
        # V1.0.73.1：StartNotifyOnComplete/StopNotifyOnComplete 也按 bool 归一化（此前被存成字符串 "False"，而 [bool]"False"=$true 是隐患）
        if ($k -eq 'Enabled' -or $k -eq 'UseTaskScheduler' -or $k -eq 'StartNotifyOnComplete' -or $k -eq 'StopNotifyOnComplete') {
            try { $v = [bool]$script:OnOff[$k] } catch { $v = $false }
        } else { $v = [string]$script:OnOff[$k] }
        $onOffObj | Add-Member -MemberType NoteProperty -Name $k -Value $v -Force
    }
    $root | Add-Member -MemberType NoteProperty -Name "ScheduledOnOff" -Value $onOffObj
    # V1.0.62 本机标识（多服务器部署区分来源）：顶层字段，随主配置生效
    $root | Add-Member -MemberType NoteProperty -Name "ServerName" -Value ([string]$script:ServerName)
    $root | Add-Member -MemberType NoteProperty -Name "AppendServerNameToEmail" -Value ([bool]$script:AppendServerNameToEmail)
    $root | Add-Member -MemberType NoteProperty -Name "Groups"       -Value $arr
    # 自动执行启动(窗口) 偏好：仅在保存主配置(config.json)时写入，导入/导出不含此字段（保持本机本地偏好）
    if ($IncludeAutoStart) {
        $root | Add-Member -MemberType NoteProperty -Name "AutoStartWindow" -Value ([bool]$script:AutoStartWindow)
        # V1.0.53 退出清理自有进程偏好：仅主配置写入，导入/导出不含此字段
        $root | Add-Member -MemberType NoteProperty -Name "StopOwnedOnExit" -Value ([bool]$script:StopOwnedOnExit)
        # V1.0.69 手动重启通知偏好：仅主配置写入，导入/导出不含此字段
        $root | Add-Member -MemberType NoteProperty -Name "ManualRestartNotify" -Value ([bool]$script:ManualRestartNotify) -Force
        $root | Add-Member -MemberType NoteProperty -Name "ManualRestartNotifyTo" -Value ([string]$script:ManualRestartNotifyTo) -Force
        $root | Add-Member -MemberType NoteProperty -Name "ManualRestartNotifyPrefix" -Value ([string]$script:ManualRestartNotifyPrefix) -Force
    }
    # V1.0.77.0：Depth 3→6。结构为 root→Groups[]→组→FileWatchPaths[]→项{Path,Enabled}，需 5 层；
    # 此前 Depth 3 把 FileWatchPaths 数组成员序列化成 null，界面显示 System.Collections.Hashtable。
    $json = $root | ConvertTo-Json -Depth 6
    # V1.0.49：写主配置前备份现有文件为 config.json.bak——若保存/导入写坏，可手工回滚旧配置
    # （仅对主配置 config/config.json 备份，导出到 export/ 的独立文件不备份）
    if ($Path -and $ConfigFile -and [string]::Equals([System.IO.Path]::GetFullPath($Path), [System.IO.Path]::GetFullPath($ConfigFile), [System.StringComparison]::OrdinalIgnoreCase)) {
        if (Test-Path -LiteralPath $Path) {
            try { Copy-Item -LiteralPath $Path -Destination ($Path + ".bak") -Force -ErrorAction SilentlyContinue } catch { }
        }
    }
    # 写 UTF-8 BOM，确保 PowerShell 5.1 读取不乱码
    # V1.0.81.32：返回写盘结果——失败（磁盘满/权限/路径不存在）时明确告知调用方，不静默成功
    $utf8Bom = New-Object System.Text.UTF8Encoding($true)
    try {
        [System.IO.File]::WriteAllText($Path, $json, $utf8Bom)
        return $true
    } catch {
        Write-Log ("保存配置失败: " + $_) "ERROR"
        return $false
    }
}

# 轻量日志函数：供 UI 进程在异常/诊断路径使用，写入 logs/ 目录按日期命名的日志文件。
function Write-Log {
    param([string] $Message, [string] $Level = "INFO")
    $ts = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $line = "[$ts] [$Level] $Message"
    try {
        $logDir = Join-Path $BaseDir "logs"
        if (-not (Test-Path $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
        # V1.0.65.10：UI 进程日志独立写入 logs/UI-<日期>.log，避免与监控进程(ProcessMonitor.exe)并发写同一
        # logs/<日期>.log 时因 Add-Content 默认 FileShare.Read 互相持锁、Write-Log 又 SilentlyContinue 而静默吞掉
        # 关键条目（如「[停止(窗口)] 完成」「关闭目标程序」），导致无法通过日志核验停止结果。
        $logFile = Join-Path $logDir ("UI-" + (Get-Date -Format "yyyy-MM-dd") + ".log")
        Add-Content -Path $logFile -Value $line -Encoding UTF8 -ErrorAction SilentlyContinue
    } catch { }
}

# 获取程序基目录（exe/ps1 实际所在目录）。兼容 ps2exe 编译产物与源码运行：
# 编译后 [Assembly].Location 指向 exe 路径；源码运行时回退 $PSScriptRoot / $PSCommandPath / 当前目录。
function Get-AppDir {
    try {
        $loc = [System.Reflection.Assembly]::GetExecutingAssembly().Location
        if ($loc -and (Test-Path $loc)) { return [System.IO.Path]::GetDirectoryName($loc) }
    } catch { }
    try {
        if ($PSScriptRoot -and (Test-Path $PSScriptRoot)) { return $PSScriptRoot }
    } catch { }
    try {
        if ($PSCommandPath -and (Test-Path (Split-Path $PSCommandPath -Parent))) { return Split-Path $PSCommandPath -Parent }
    } catch { }
    return $PWD.Path
}

function Validate-Group {
    param($g, [int]$Index)
    if ($g.Enabled -ne $true) { return $null }   # 停用组跳过校验（允许停用占位、暂无路径）
    if (-not $g.TargetExePath) { return "第 $($Index+1) 组缺少 TargetExePath（程序路径）" }
    return $null
}

# V1.0.81.32 配置校验：整表校验，返回问题列表（纯函数，不依赖 GUI，供 -SelfTest 断言）
# 覆盖：启用组路径非空、组名重复、轮询间隔 1~86400、重启阈值 >=1。停用组跳过路径/间隔校验（允许占位）。
function Test-GroupConfigIssues {
    param($Groups)
    $issues = [System.Collections.ArrayList]::new()
    if ($null -eq $Groups) { return $issues }
    $seen = @{}
    for ($i = 0; $i -lt $Groups.Count; $i++) {
        $g = $Groups[$i]
        $no = $i + 1
        $title = if ($null -ne $g.ToolTitle -and $g.ToolTitle -isnot [DBNull]) { [string]$g.ToolTitle } else { "" }
        $enabled = if ($null -eq $g.Enabled -or $g.Enabled -is [DBNull]) { $true } else { [bool]$g.Enabled }
        # 组名：非空 + 不重复（含停用组，避免停用组也重名混淆）
        if ([string]::IsNullOrWhiteSpace($title)) {
            [void]$issues.Add("第 $no 组缺少组名")
        } else {
            $k = $title.Trim()
            if ($seen.ContainsKey($k)) { [void]$issues.Add("第 $no 组组名「$title」与第 $($seen[$k]) 组重复") }
            else { $seen[$k] = $no }
        }
        # 路径：仅启用组要求非空
        $path = if ($null -ne $g.TargetExePath -and $g.TargetExePath -isnot [DBNull]) { [string]$g.TargetExePath } else { "" }
        if ($enabled -and [string]::IsNullOrWhiteSpace($path)) { [void]$issues.Add("第 $no 组缺少程序路径") }
        # 间隔与阈值：仅启用组校验（停用例外允许 0）
        if ($enabled) {
            $iv = 0; try { $iv = [int]$g.PollIntervalSeconds } catch { $iv = 0 }
            if ($iv -lt 1 -or $iv -gt 86400) { [void]$issues.Add("第 $no 组间隔(秒)应为 1~86400，当前 $iv") }
            # 阈值仅当预警开启时才校验（预警关闭时该字段无意义，允许 0）
            $alertOn = if ($null -eq $g.AlertOnRestart -or $g.AlertOnRestart -is [DBNull]) { $false } else { [bool]$g.AlertOnRestart }
            if ($alertOn) {
                $th = 0; try { $th = [int]$g.RestartAlertThreshold } catch { $th = 0 }
                if ($th -lt 1) { [void]$issues.Add("第 $no 组预警阈值应 >=1，当前 $th") }
            }
        }
    }
    return $issues
}

# V1.0.81.32 导入预览：纯读配置文件，返回摘要（不调用 Load-ConfigGroups，避免副作用改全局状态）
# 返回 hashtable {Ok, Error, Count, Titles, AppTitle}，供 -SelfTest 与导入确认框使用
function Get-ConfigPreview {
    param([string]$Path)
    $res = @{ Ok=$false; Error=""; Count=0; Titles=@(); AppTitle="" }
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { $res.Error="文件不存在"; return $res }
    try {
        $raw = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($null -eq $raw) { $res.Error="文件为空或不是合法 JSON"; return $res }
        if ($raw.PSObject.Properties['AppTitle']) { $res.AppTitle = [string]$raw.AppTitle }
        $arr = @()
        if ($raw -is [System.Array]) { $arr = @($raw) }
        elseif ($raw.PSObject.Properties['Groups']) { $arr = @($raw.Groups) }
        else { $arr = @($raw) }
        $titles = @()
        foreach ($g in $arr) {
            if ($null -eq $g) { continue }
            $t = if ($g.PSObject.Properties['ToolTitle']) { [string]$g.ToolTitle } else { "(无名称)" }
            $titles += $t
        }
        $res.Titles = $titles
        $res.Count = $titles.Count
        $res.Ok = $true
    } catch { $res.Error = $_.Exception.Message }
    return $res
}


# 查找某组目标对应的运行进程（与 ProcessMonitor.ps1 的 Get-TargetProcesses 保持一致）。
# 定义在 SelfTest 之前，便于无界面自检时也能调用。
# 脚本类宿主映射（批处理/脚本不是独立进程，运行在宿主进程中，需按命令行匹配）
$ScriptHosts = @{
    '.bat'='cmd'; '.cmd'='cmd'; '.ps1'='powershell'; '.psm1'='powershell';
    '.vbs'='wscript'; '.vbe'='wscript'; '.js'='wscript'; '.jse'='wscript'; '.wsf'='wscript'
}

# 依据当前配置决定 WMI 枚举需要取回的属性：仅当存在脚本类(.bat/.ps1/.vbs 等)目标时才需要 CommandLine，
# 否则只取 Name/ProcessId/ExecutablePath。WS2016 上读取 CommandLine 极昂贵，应尽量减少。
function Get-WmiProps {
    $has = $false
    try {
        $gs = Get-GroupsFromTable
        foreach ($g in $gs) {
            $tp = if ($g.TargetExePath -is [DBNull]) { "" } else { [string]$g.TargetExePath }
            $e = [System.IO.Path]::GetExtension($tp).ToLower()
            if ($ScriptHosts.ContainsKey($e)) { $has = $true; break }
        }
    } catch { }
    $p = @('Name', 'ProcessId', 'ExecutablePath', 'WorkingSetSize')
    if ($has) { $p += 'CommandLine' }
    return $p
}

# V1.0.49：从 WMI 快照直接构建轻量进程信息（含内存占用），
# 替代原「每 PID 再 Get-Process 一次」的做法，消除 GUI 每 3 秒的冗余进程查询。
function New-ProcessLight {
    param($Wmi)
    try {
        if ($null -eq $Wmi -or $null -eq $Wmi.ProcessId) { return $null }
        $ws = 0L
        try { if ($null -ne $Wmi.WorkingSetSize) { $ws = [long]$Wmi.WorkingSetSize } } catch { $ws = 0L }
        $nm = ""
        try { if ($Wmi.Name) { $nm = [string]$Wmi.Name } } catch { }
        [PSCustomObject]@{
            Id           = [int]$Wmi.ProcessId
            Name         = $nm
            WorkingSet   = $ws
            WorkingSet64 = $ws
        }
    } catch { return $null }
}

function Find-TargetProcesses {
    param($Group, $wmiAll = $null, $wmiById = $null)
    # 对非法/空输入直接返回空数组，避免后续访问 $Group 属性或 .NET Path 类时抛 Null 异常
    if (-not $Group) { return @() }
    $target = ""
    try {
        $target = if ($Group.TargetExePath -is [DBNull]) { "" } else { [string]$Group.TargetExePath }
    } catch { }
    if ([string]::IsNullOrWhiteSpace($target)) { return @() }

    # 脚本类宿主：批处理/脚本不是独立进程，运行在宿主程序中，必须按命令行包含目标路径区分
    $ext = [System.IO.Path]::GetExtension($target).ToLower()
    $isScript = $ScriptHosts.ContainsKey($ext)

    $normTarget = $target.Trim('"').Trim()
    try { $normTarget = [System.IO.Path]::GetFullPath($normTarget) } catch { }
    $lowerTarget = $normTarget.ToLower()

    # 优先复用调用方传入的进程快照（每次刷新仅取一次）；未传入时才自行枚举
    if (-not $wmiAll) {
        $wmiAll = @(Get-CimInstance -ClassName Win32_Process -ErrorAction SilentlyContinue)
    }
    if (-not $wmiById) {
        $wmiById = @{}
        foreach ($w in $wmiAll) { if ($w.ProcessId) { $wmiById[$w.ProcessId] = $w } }
    }

    if ($isScript) {
        $matched = [System.Collections.ArrayList]::new()
        foreach ($w in $wmiAll) {
            if ($null -eq $w.ProcessId) { continue }
            $cmd = if ($w.CommandLine) { [string]$w.CommandLine } else { "" }
            if ($cmd.ToLower().Contains($lowerTarget)) {
                # V1.0.49：直接用 WMI 快照构建轻量对象，不再每 PID 调一次 Get-Process
                $obj = New-ProcessLight -Wmi $w
                if ($obj) { [void]$matched.Add($obj) }
            }
        }
        return $matched
    }

    $matchName = ""
    try { $matchName = if ($Group.ProcessNameMatch -is [DBNull]) { "" } else { [string]$Group.ProcessNameMatch } } catch { }
    $name = if ($matchName) { $matchName } else { [System.IO.Path]::GetFileNameWithoutExtension($target) }
    if ([string]::IsNullOrWhiteSpace($name)) { return @() }

    $nameMatched = [System.Collections.ArrayList]::new()
    $pathMatched = [System.Collections.ArrayList]::new()
    $nameHasExt = $name -match '\.\w{2,4}$'
    foreach ($w in $wmiAll) {
        if ($null -eq $w.ProcessId) { continue }
        $wName = if ($w.Name) { [string]$w.Name } else { "" }
        $cmp = if ($nameHasExt) { $wName } else { [System.IO.Path]::GetFileNameWithoutExtension($wName) }
        if ($cmp -and $cmp -eq $name) {
            # V1.0.49：直接用 WMI 快照构建轻量对象，不再每 PID 调一次 Get-Process
            $obj = New-ProcessLight -Wmi $w
            if (-not $obj) { continue }
            [void]$nameMatched.Add($obj)
            if (-not $target -or [string]$w.ExecutablePath -eq $target) { [void]$pathMatched.Add($obj) }
        }
    }
    if ($pathMatched.Count -gt 0) { return $pathMatched }
    return $nameMatched
}

# 按进程树整体终止：递归收集目标 PID 的所有子孙进程后逐个终止。
# 解决脚本类(.cmd/.ps1/.vbs)目标问题——真实程序常是宿主(cmd.exe/wscript)的子进程，
# 只杀宿主 PID 会遗留真实程序；WS2016 等环境也无法可靠依赖 CommandLine 反查匹配。
# 仅查询 ProcessId/ParentProcessId（廉价，不取 CommandLine），对 Server 2016 友好。
function Stop-ProcessTree {
    param([int[]]$RootPids)
    if (-not $RootPids -or $RootPids.Count -eq 0) { return 0 }
    $flat = [System.Collections.Generic.HashSet[int]]::new()
    foreach ($r in $RootPids) { if ($r -gt 0) { [void]$flat.Add($r) } }
    try {
        $procs = @(Get-CimInstance -ClassName Win32_Process -Property ProcessId, ParentProcessId -ErrorAction SilentlyContinue)
        $childrenOf = @{}
        foreach ($w in $procs) {
            if ($null -eq $w.ParentProcessId -or $null -eq $w.ProcessId) { continue }
            $pp = [int]$w.ParentProcessId
            if (-not $childrenOf.ContainsKey($pp)) { $childrenOf[$pp] = [System.Collections.Generic.List[int]]::new() }
            [void]$childrenOf[$pp].Add([int]$w.ProcessId)
        }
        $queue = [System.Collections.Queue]::new()
        foreach ($r in $RootPids) { if ($r -gt 0) { [void]$queue.Enqueue($r) } }
        while ($queue.Count -gt 0) {
            $cur = $queue.Dequeue()
            if ($childrenOf.ContainsKey($cur)) {
                foreach ($c in $childrenOf[$cur]) { if ($flat.Add($c)) { [void]$queue.Enqueue($c) } }
            }
        }
    } catch { }
    $killed = 0
    foreach ($pidv in $flat) {
        try {
            $wp = Get-CimInstance -ClassName Win32_Process -Filter ("ProcessId=" + $pidv) -ErrorAction SilentlyContinue
            if ($wp) { $null = Invoke-CimMethod -InputObject $wp -MethodName Terminate -ErrorAction SilentlyContinue; $killed++ }
        } catch { }
    }
    return $killed
}

# 看门狗已拉起集合的组键（与主程序 Get-LaunchedStateKey 算法一致），用于「停止(窗口)/关闭程序」按 PID 过滤、保留手动实例
function Get-LaunchedStateKey {
    param($Group)
    $t = if ($Group -and $Group.TargetExePath) { [string]$Group.TargetExePath } else { "" }
    $t = $t.Trim('"').Trim()
    try { $t = [System.IO.Path]::GetFullPath($t) } catch { }
    if ([string]::IsNullOrWhiteSpace($t)) { return "" }
    return $t.ToLower()
}

# 生成带日期时间的导出默认文件名（config.export_YYYYMMDD_HHmmss.json）
function Get-ExportDefaultFileName {
    $stamp = Get-Date -Format "yyyyMMdd_HHmmss"
    return "config.export_$stamp.json"
}

# ----------------------------- 停止信号清理（启动监控前调用，须定义在 SelfTest 之前） -----------------------------
# 若目录里留有上一次「停止监控/关闭程序」产生的 monitor.stop，直接拉起新监控会导致其主循环首 tick
# 即检测到停止文件而立刻退出（表现为"一闪就退出"）。因此在启动监控前先清除该文件，保证"启动"语义就是真正启动。
function Clear-StopSignal {
    $stopFile = Join-Path $BaseDir "monitor.stop"
    if (Test-Path $stopFile) {
        try { Remove-Item -Path $stopFile -Force -ErrorAction Stop } catch { }
    }
}

# V1.0.65 计划启停：Windows 任务计划程序 注册/删除 自动启动任务
# 任务名固定 ProcessMonitor_AutoStart，每周 StartDay StartTime 拉起 ProcessMonitor.exe（Window）或 run-hidden.vbs（Hidden）。
# 注：注册「无论用户是否登录都运行」通常需管理员权限；若以当前用户运行且「仅在登录时运行」则可普通权限创建。
#     窗口(Window)模式自动启动需服务器在触发时刻存在交互会话（建议自动登录），否则窗口可能进入 Session 0 不可见。
$TASK_NAME = "ProcessMonitor_AutoStart"
function Register-OnOffStartTask {
    param($StartMode, $StartDay, $StartTime)
    $exe = Join-Path $BaseDir "ProcessMonitor.exe"
    $vbs = Join-Path $BaseDir "run-hidden.vbs"
    if ($StartMode -eq "Hidden") {
        if (-not (Test-Path $vbs)) { return @{ Ok=$false; Msg="未找到 run-hidden.vbs" } }
        $action = "wscript.exe `"$vbs`""
    } else {
        if (-not (Test-Path $exe)) { return @{ Ok=$false; Msg="未找到 ProcessMonitor.exe" } }
        $action = "`"$exe`""
    }
    # V1.0.65.13：支持每天(*) / 多日(逗号列表) / 单日，映射为 schtasks 的 /SC DAILY 或 /SC WEEKLY /D ...
    if ([string]$StartDay -eq "*") {
        $sc = "DAILY"; $dPart = ""
    } elseif ([string]$StartDay -match ',') {
        $sc = "WEEKLY"; $dPart = "/D `"$([string]$StartDay)`""
    } else {
        $dow = switch ([string]$StartDay) {
            "Monday" { "MON" } "Tuesday" { "TUE" } "Wednesday" { "WED" } "Thursday" { "THU" }
            "Friday" { "FRI" } "Saturday" { "SAT" } "Sunday" { "SUN" } default { "MON" }
        }
        $sc = "WEEKLY"; $dPart = "/D $dow"
    }
    # schtasks /ST 要求 HH:mm 格式（24小时制，必须带冒号）
    $st = ([string]$StartTime).Trim()
    if ($st -match '^(\d{1,2}):(\d{2})$') {
        $h = [int]$matches[1]
        if ($h -lt 0 -or $h -gt 23) { $h = 0 }
        $st = "{0:D2}:{1:D2}" -f $h, [int]$matches[2]
    } elseif ($st -match '^(\d{1,2})(\d{2})$') {
        $h = [int]$matches[1]
        if ($h -lt 0 -or $h -gt 23) { $h = 0 }
        $st = "{0:D2}:{1:D2}" -f $h, [int]$matches[2]
    } else {
        return @{ Ok=$false; Msg="启动时间格式无效，请输入 HH:mm（如 05:00）。" }
    }
    # V1.0.65.13 账户模型：后台(Hidden)模式运行于无交互会话的服务器时，以 SYSTEM 账户注册任务，
    # 使"无论用户是否登录都运行"成立（/RU SYSTEM 无需密码）；窗口(Window)模式依赖交互会话，保持默认当前用户。
    $ruPart = if ($StartMode -eq "Hidden") { ' /RU "SYSTEM"' } else { "" }
    try {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = "schtasks.exe"
        $psi.Arguments = "/Create /TN `"$TASK_NAME`" /TR $action /SC $sc $dPart $ruPart /ST `"$st`" /F"
        $psi.UseShellExecute = $false; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.CreateNoWindow = $true
        $p = [System.Diagnostics.Process]::Start($psi)
        $out = $p.StandardOutput.ReadToEnd(); $err = $p.StandardError.ReadToEnd(); $p.WaitForExit()
        $msg = ($out + $err).Trim()
        if ($p.ExitCode -eq 0) { return @{ Ok=$true; Msg=$msg } } else { return @{ Ok=$false; Msg=$msg } }
    } catch {
        return @{ Ok=$false; Msg=("注册任务失败：" + $_) }
    }
}
function Remove-OnOffStartTask {
    try {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = "schtasks.exe"
        $psi.Arguments = "/Delete /TN `"$TASK_NAME`" /F"
        $psi.UseShellExecute = $false; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.CreateNoWindow = $true
        $p = [System.Diagnostics.Process]::Start($psi)
        $out = $p.StandardOutput.ReadToEnd(); $err = $p.StandardError.ReadToEnd(); $p.WaitForExit()
        return @{ Ok=$true; Msg=($out + $err).Trim() }
    } catch {
        return @{ Ok=$false; Msg=("删除任务失败：" + $_) }
    }
}
function Test-OnOffStartTaskExists {
    try {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = "schtasks.exe"
        $psi.Arguments = "/Query /TN `"$TASK_NAME`" /FO LIST 2>nul"
        $psi.UseShellExecute = $false; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.CreateNoWindow = $true
        $p = [System.Diagnostics.Process]::Start($psi)
        $out = $p.StandardOutput.ReadToEnd(); $p.WaitForExit()
        return ($out -match [regex]::Escape($TASK_NAME))
    } catch { return $false }
}

# 同步「启动(窗口)」按钮文本与当前进程状态
function Sync-LaunchCButton {
    if (-not $btnLaunchC) { return }
    $running = $false
    if ($script:MonitorProcess) {
        try { $running = -not $script:MonitorProcess.HasExited } catch { $running = $false }
    }
    $btnLaunchC.Text = if ($running) { "停止(窗口)" } else { "启动(窗口)" }
    # V1.0.81.32：未运行态「启动(窗口)」用主题蓝（同「保存配置」）；运行中态「停止(窗口)」保持绿
    # 令牌兜底：SelfTest 上下文在令牌定义之前调用本函数，需用字面色值
    $green = if ($script:ThemeSuccess) { $script:ThemeSuccess } else { [System.Drawing.Color]::FromArgb(22, 163, 74) }
    $blue = if ($script:ThemePrimary) { $script:ThemePrimary } else { [System.Drawing.Color]::FromArgb(37, 99, 235) }
    if ($running) {
        $btnLaunchC.BackColor = $green
        $btnLaunchC.ForeColor = [System.Drawing.Color]::White
    } else {
        $btnLaunchC.BackColor = $blue
        $btnLaunchC.ForeColor = [System.Drawing.Color]::White
    }
}

# V1.0.70 系统开机时间缓存：首次/每 5 分钟查询一次 Win32_OperatingSystem.LastBootUpTime；
# 状态栏每 3 秒刷新只读缓存值本地计算时长，避免高频 WMI 查询拖慢 UI。
$script:BootTimeCache = $null
$script:BootTimeCacheAt = [DateTime]::MinValue
# V1.0.81.32 开机时间时区修复（按 Kind 判断，见函数内说明）：与 PM 同语义（WMI LastBootUpTime 是 UTC，显式转本地）。
function Convert-WmiUtcToLocal {
    param($Value)
    if ($null -eq $Value) { return $null }
    try {
        $dt = [DateTime]$Value
        $now = [DateTime]::Now
        # V1.0.81.32：按 Kind 判断，不再无条件 SpecifyKind(Utc).ToLocalTime()。
        # 真机实测 Get-CimInstance 返回的 LastBootUpTime 已是本地墙钟(Kind=Local, 偏移+08:00)，
        # 无条件转 = 再加 8 小时 → 开机时间落到未来 → Now-boot 负数 → 状态栏显示"已开机0分钟"。
        if ($dt.Kind -eq [DateTimeKind]::Utc) {
            return $dt.ToLocalTime()
        }
        if ($dt.Kind -eq [DateTimeKind]::Local) {
            return $dt
        }
        # Unspecified：按 WMI DMTF 语义当 UTC 墙钟转本地；若转后落在未来说明该环境已给本地墙钟，
        # 退回原墙钟（当 Local），避免重复叠加时区。
        $converted = [DateTime]::SpecifyKind($dt, [DateTimeKind]::Utc).ToLocalTime()
        if ($converted -gt $now) { return [DateTime]::SpecifyKind($dt, [DateTimeKind]::Local) }
        return $converted
    } catch { return $null }
}

function Get-CachedBootTime {
    $now = [DateTime]::Now
    if ($script:BootTimeCache -and (($now - $script:BootTimeCacheAt).TotalMinutes -lt 5)) { return $script:BootTimeCache }
    try {
        $os = Get-CimInstance -ClassName Win32_OperatingSystem -Property LastBootUpTime -ErrorAction Stop
        # V1.0.81.32：显式按 UTC 转本地，修复状态栏"已开机"时间点差 8 小时
        if ($os -and $os.LastBootUpTime) {
            $bt = Convert-WmiUtcToLocal -Value $os.LastBootUpTime
            # V1.0.81.32 合理性闸门：开机时间不能在未来，也不能早于 30 天前；异常则丢弃不用
            if ($bt -and $bt -le $now -and ($now - $bt).TotalDays -le 30) {
                $script:BootTimeCache = $bt; $script:BootTimeCacheAt = $now
            }
        }
    } catch { }
    return $script:BootTimeCache
}

# V1.0.70 运行时长格式化：TimeSpan -> 「X天X小时X分」（不足 1 小时显示分钟；替代原 hh:mm:ss 超天循环问题）
function Format-SpanCn {
    param([TimeSpan]$Span)
    if ($Span.TotalMinutes -lt 1) { return "0分钟" }
    if ($Span.TotalHours -lt 1) { return ("{0}分钟" -f [int]$Span.TotalMinutes) }
    if ($Span.TotalDays -ge 1) { return ("{0}天{1}小时{2}分" -f [int]$Span.Days, [int]$Span.Hours, [int]$Span.Minutes) }
    return ("{0}小时{1}分" -f [int]$Span.Hours, [int]$Span.Minutes)
}

# 更新底部状态栏：监控进程运行/未运行、已运行时长、目标进程数量与总内存
function Update-StatusBar {
    if (-not $script:lblMonitorStatus) { return }
    # 编辑单元格期间跳过 WMI/渲染，避免阻塞输入（后台线程已持续刷新缓存）
    if (-not $SelfTest -and $script:editing) { return }
    # V1.0.81.32：配置表重启次数自动刷新——state.json 的 mtime 变化时才重读，避免每 3 秒读盘。
    if (-not $SelfTest -and $dt -and $dt.Rows.Count -gt 0) {
        try {
            $rcStatePath = Join-Path $ConfigDir "monitor.state.json"
            if (Test-Path -LiteralPath $rcStatePath) {
                $rcMtime = (Get-Item -LiteralPath $rcStatePath).LastWriteTimeUtc.Ticks
                if ($rcMtime -ne $script:RestartCountStateMtime) {
                    [void](Update-RestartCountColumn -DataTable $dt -StatePath $rcStatePath)
                    $script:RestartCountStateMtime = $rcMtime
                }
            }
        } catch { }
    }
    $running = $false
    $uptime = ""
    if ($script:MonitorProcess) {
        try { $running = -not $script:MonitorProcess.HasExited } catch { $running = $false }
        if ($running -and $script:MonitorProcess.StartTime) {
            $span = [DateTime]::Now - $script:MonitorProcess.StartTime
            $uptime = "（已持续 " + (Format-SpanCn -Span $span) + "）"
        }
    }
    $procCount = 0
    $totalMem = 0.0
    $disabledCount = 0
    $enabledCount = 0
    # V1.0.81.32：从表格统计启用组数（已有 dt，零枚举），供 KPI 卡使用
    try { foreach ($row in $dt.Rows) { if ([bool]$row["Enabled"]) { $enabledCount++ } } } catch { }
    # 今日重启次数：从当日日志统计"已重启目标程序"行数。日志可达数 MB，加 60 秒节流避免每 3 秒全读。
    $nowTick = [DateTime]::Now
    if (-not $script:TodayRestartCountAt -or ($nowTick - $script:TodayRestartCountAt).TotalSeconds -ge 60) {
        $script:TodayRestartCountAt = $nowTick
        $script:TodayRestartCount = 0
        try {
            $todayLog = Join-Path $LogsDir ((Get-Date -Format 'yyyy-MM-dd') + '.log')
            if (Test-Path -LiteralPath $todayLog) {
                $script:TodayRestartCount = @(Select-String -LiteralPath $todayLog -Pattern '已重启目标程序' -ErrorAction SilentlyContinue).Count
            }
        } catch { $script:TodayRestartCount = 0 }
    }
    if ($running) {
        # V1.0.49：监控运行中不再自行枚举/Find——聚合 Render-Once 生成的最近快照（$script:lastSnapshot）。
        # 首帧（快照未就绪）显示 0，3 秒内后台采集线程即产出首帧。
        # 兜底：快照缺失或过期（>8 秒，如 Runspace 异常）时补一次 Render-Once，避免状态栏长期为 0。
        $snap = $script:lastSnapshot
        $snapFresh = $false
        if ($script:lastSnapshotTime) {
            try { $snapFresh = (([DateTime]::Now - $script:lastSnapshotTime).TotalSeconds -le 8) } catch { $snapFresh = $false }
        }
        if ((-not $snap -or -not $snapFresh) -and -not $SelfTest) {
            try { Render-Once } catch { }
            $snap = $script:lastSnapshot
        }
        if ($snap) {
            foreach ($row in $snap) {
                if (-not $row) { continue }
                $st = ""
                try { if ($row.PSObject.Properties["状态"]) { $st = [string]$row.状态 } } catch { }
                if ($st -eq "运行中") {
                    $procCount++
                    try {
                        if ($row.PSObject.Properties["内存MB"] -and $row.内存MB -is [double]) { $totalMem += [double]$row.内存MB }
                    } catch { }
                } elseif ($st -eq "已停用") { $disabledCount++ }
            }
        }
    } else {
        # 监控未运行（方案 A，V1.0.41）：不查系统进程，状态栏只反映监控引擎未启动，进程/内存归零
        # 仍统计停用组数（基于配置，不依赖 WMI），保留"已停用 N 组"提示，与监视器窗口语义一致
        try {
            $groups = Get-GroupsFromTable
            foreach ($g in $groups) {
                if ($g.Enabled -ne $true) { $disabledCount++; continue }   # 停用组不计入（只用于提示）
            }
        } catch { }
    }
    $disabledNote = if ($disabledCount -gt 0) { "（已停用 $disabledCount 组）" } else { "" }
    if ($running) {
        # V1.0.81.32：统一术语"运行中/已停止"，去掉第2行重复的"已运行"时长（第1行已有 uptime）
        $script:lblMonitorStatus.Text = "监控：运行中 $uptime 进程：$procCount 内存：$([math]::Round($totalMem,0)) MB$disabledNote"
        if ($script:picStatus) { $script:picStatus.BackColor = [System.Drawing.Color]::LimeGreen }
    } else {
        $script:lblMonitorStatus.Text = "监控：已停止 进程：0 内存：0 MB$disabledNote"
        if ($script:picStatus) { $script:picStatus.BackColor = [System.Drawing.Color]::Gray }
    }
    # V1.0.81.32：填充 4 张 KPI 卡（复用上面已算好的 $procCount/$disabledCount/$running，零新增枚举）
    try {
        # V1.0.81.32：值未变不重绘——3秒定时器每轮无条件写 Text 会触发无效重绘，DPI 缩放下易残留渲染条纹
        $vGroups = "$($enabledCount)/$($dt.Rows.Count)"
        $vRestarts = [string]$script:TodayRestartCount
        # V1.0.81.32：KPI「运行中目标」按组去重（多实例进程只算 1 组）；状态栏"进程：N"仍显示进程总数
        $vRunning = [string](Get-RunningGroupCount -Snapshot $snap)
        $vStatus = if ($running) { "正常" } else { "停止" }
        if ($script:lblkpiGroups -and $script:lblkpiGroups.Text -ne $vGroups)       { $script:lblkpiGroups.Text = $vGroups }
        if ($script:lblkpiRestarts -and $script:lblkpiRestarts.Text -ne $vRestarts) { $script:lblkpiRestarts.Text = $vRestarts }
        if ($script:lblkpiRunning -and $script:lblkpiRunning.Text -ne $vRunning)    { $script:lblkpiRunning.Text = $vRunning }
        if ($script:lblkpiStatus) {
            $statusColor = if ($running) { [System.Drawing.Color]::FromArgb(22,163,74) } else { $script:ThemeDanger }
            if ($script:lblkpiStatus.Text -ne $vStatus)          { $script:lblkpiStatus.Text = $vStatus }
            if ($script:lblkpiStatus.ForeColor -ne $statusColor) { $script:lblkpiStatus.ForeColor = $statusColor }
        }
    } catch { }
    # V1.0.81.32：主表实时状态列——复用 Render-Once 已生成的快照，编辑态跳过（与计数刷新同款保护）
    try {
        if ($dgv -and -not $dgv.IsCurrentCellInEditMode) {
            [void](Update-LiveStatusColumns -DataTable $dt -Snapshot $script:lastSnapshot)
        }
    } catch { }
    # V1.0.70.1：第 2 行——「已开机 + 已运行」并列常显（读缓存，不发 WMI）。
    # 已运行 = 监控引擎本次启动至今；未启动时明确提示「未启动」，避免整段信息缺失。
    if ($script:lblSysUptime) {
        $boot = Get-CachedBootTime
        if ($boot) {
            $upSpan = [DateTime]::Now - $boot
            $bootText = "已开机：" + (Format-SpanCn -Span $upSpan) + " (" + $boot.ToString("yyyy-MM-dd HH:mm") + ")"
        } else {
            $bootText = "已开机：（获取失败，仅本次跳过）"
        }
        $runText = "已运行：未启动"
        if ($running -and $script:MonitorProcess) {
            try {
                $runSpan = [DateTime]::Now - $script:MonitorProcess.StartTime
                $runText = "已运行：" + (Format-SpanCn -Span $runSpan)
            } catch { $runText = "已运行：—" }
        }
        $script:lblSysUptime.Text = $bootText
    }
}

# V1.0.49：单一渲染入口。由后台采集线程（RenderRef）每 5 秒调用一次：
# 仅做一次 Get-MonitorSnapshot（单次遍历各组 + 复用 WMI 缓存），同时刷新状态栏与监视器窗口，
# 替代原「状态栏 Timer 与 Runspace 渲染各自 Find 一遍」的双份枚举。
function Render-Once {
    if ($script:rendering) { return }   # 重入保护（Update-StatusBar 兜底可能回调本函数）
    if (-not $SelfTest -and $script:editing) { return }
    $script:rendering = $true
    try {
        $wmiAll = $null; $wmiById = $null
        if ($script:wmiCache) {
            [System.Threading.Monitor]::Enter($script:cacheLock)
            try { $wmiAll = $script:wmiCache.All; $wmiById = $script:wmiCache.ById } finally { [System.Threading.Monitor]::Exit($script:cacheLock) }
        }
        try {
            $snap = @(Get-MonitorSnapshot -wmiAll $wmiAll -wmiById $wmiById)
            $script:lastSnapshot = $snap
            $script:lastSnapshotTime = [DateTime]::Now
            Update-StatusBar
            if ($script:MonitorForm -and -not $script:MonitorForm.IsDisposed -and $script:MonitorForm.Visible) {
                Update-MonitorWindow -Snapshot $snap
            }
        } catch {
            try { Write-Log -Message "Render-Once 失败：$_" -Level ERROR } catch { }
        }
    } finally { $script:rendering = $false }
}

# ----------------------------- 后台进程快照采集（脱离 UI 线程，消除编辑/输入卡顿） -----------------------------
# WMI 枚举在独立 Runspace/线程进行，UI 线程只做「读缓存 + 渲染」，彻底避免同步枚举阻塞输入。
function Start-SnapshotCollector {
    if ($script:collectRunspace) { return }  # 已启动则跳过
    if (-not $script:wmiCache) { $script:wmiCache = @{ All = $null; ById = $null } }
    if (-not $script:cacheLock) { $script:cacheLock = [object]::new() }
    if (-not $script:collectStop) { $script:collectStop = @{ Value = $false } }
    if ($null -eq $script:lastSnapshot) { $script:lastSnapshot = $null; $script:lastSnapshotTime = $null }
    if ($null -eq $script:rendering) { $script:rendering = $false }
    # 监控激活标志（V1.0.41）：仅在窗口版/后台版监控真正运行时才枚举系统进程，
    # 未运行时后台线程只 sleep，彻底避免无谓的 WMI 轮询（WS2016 WIN2016 优化）。
    if (-not $script:monitorActiveRef) { $script:monitorActiveRef = @{ Value = $false } }
    $iss = [System.Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
    $rs = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace($iss)
    $rs.ApartmentState = [System.Threading.ApartmentState]::MTA
    try { $rs.Open() } catch { return }
    $script:collectRunspace = $rs
    $cacheRef = $script:wmiCache
    $lockRef = $script:cacheLock
    $stopRef = $script:collectStop
    $activeRef = $script:monitorActiveRef
    $formRef = $form
    # V1.0.49：渲染统一走 Render-Once（一次快照同时刷状态栏与监视器窗口，避免双份 Find）
    $renderRef = [System.Windows.Forms.MethodInvoker]{ Render-Once }
    $ps = [System.Management.Automation.PowerShell]::Create()
    $ps.Runspace = $rs
    [void]$ps.AddScript(@'
param($cache, $lock, $form, $render, $stop, $active)
while (-not $stop.Value) {
    if ($active.Value) {
        try {
            # V1.0.49：附带 WorkingSetSize（内存占用），供 UI 渲染直接取用，避免再 Get-Process 查内存。
            # CommandLine 分宿主过滤：全量枚举只取廉价属性（不取 CommandLine——WS2016 上它是最贵字段）；
            # 仅对脚本类宿主进程（cmd/powershell/wscript/cscript/pwsh）补取 CommandLine，
            # 再按 PID 合并回快照。这样脚本类(.cmd/.bat)目标仍能按命令行反查，但全机枚举不再为每个进程读 CommandLine。
            $all = @(Get-CimInstance -ClassName Win32_Process -Property Name,ProcessId,ExecutablePath,WorkingSetSize -ErrorAction SilentlyContinue)
            try {
                $hosts = @(Get-CimInstance -ClassName Win32_Process -Filter "Name='cmd.exe' OR Name='powershell.exe' OR Name='wscript.exe' OR Name='cscript.exe' OR Name='pwsh.exe'" -Property ProcessId,CommandLine -ErrorAction SilentlyContinue)
                $hostCmd = @{}
                foreach ($h in $hosts) { if ($h.ProcessId -and $h.CommandLine) { $hostCmd[[int]$h.ProcessId] = [string]$h.CommandLine } }
                foreach ($w in $all) {
                    if ($w.ProcessId -and $hostCmd.ContainsKey([int]$w.ProcessId)) {
                        try { Add-Member -InputObject $w -NotePropertyName CommandLine -NotePropertyValue $hostCmd[[int]$w.ProcessId] -Force -ErrorAction SilentlyContinue } catch { }
                    }
                }
            } catch { }
            $byId = @{}
            foreach ($w in $all) { if ($w.ProcessId) { $byId[$w.ProcessId] = $w } }
            [System.Threading.Monitor]::Enter($lock)
            try { $cache.All = $all; $cache.ById = $byId } finally { [System.Threading.Monitor]::Exit($lock) }
            try { $form.BeginInvoke($render) | Out-Null } catch { }
        } catch { }
    }
    $t = 0
    while ($t -lt 5000 -and -not $stop.Value) { Start-Sleep -Milliseconds 100; $t += 100 }
}
'@)
    [void]$ps.AddParameter('cache', $cacheRef)
    [void]$ps.AddParameter('lock', $lockRef)
    [void]$ps.AddParameter('form', $formRef)
    [void]$ps.AddParameter('render', $renderRef)
    [void]$ps.AddParameter('stop', $stopRef)
    [void]$ps.AddParameter('active', $activeRef)
    try { [void]$ps.BeginInvoke() } catch { try { $ps.Dispose() } catch {}; try { $rs.Close() } catch {}; $script:collectRunspace = $null }
    $script:collectPs = $ps
}

function Stop-SnapshotCollector {
    if ($script:collectStop) { $script:collectStop.Value = $true }
    Start-Sleep -Milliseconds 200
    try { if ($script:collectPs) { $script:collectPs.Dispose() } } catch {}
    try { if ($script:collectRunspace) { $script:collectRunspace.Close(); $script:collectRunspace.Dispose() } } catch {}
    $script:collectRunspace = $null
}

# 启动监控（窗口模式）：先静默保存当前配置，再拉起 ProcessMonitor.exe；启动成功后按钮文本切为「停止(窗口)」
function Start-MonitorWindow {
    if ($script:MonitorProcess) {
        try { if (-not $script:MonitorProcess.HasExited) { Sync-LaunchCButton; return $true } } catch { }
        $script:MonitorProcess = $null
    }
    if (-not (Save-Current -Silent)) { return $false }
    $exe = Join-Path $BaseDir "ProcessMonitor.exe"
    if (Test-Path $exe) {
        Clear-StopSignal
        try {
            $script:MonitorProcess = Start-Process -FilePath $exe -PassThru
            if ($script:monitorActiveRef) { $script:monitorActiveRef.Value = $true }
            Sync-LaunchCButton
            return $true
        } catch {
            [System.Windows.Forms.MessageBox]::Show("启动监控失败：$_", "错误")
            $script:MonitorProcess = $null
            Sync-LaunchCButton
            return $false
        }
    } else {
        [System.Windows.Forms.MessageBox]::Show("未找到 ProcessMonitor.exe", "错误")
        return $false
    }
}

# 停止由本工具启动的窗口版监控，并关闭所有已启动的监控目标程序：
# 先优雅停止监控进程（避免其在关闭目标后又把目标重新拉起），再关闭所有监控目标程序
function Stop-MonitorWindow {
    # 1) 写入停止信号（同目录 monitor.stop）。若主程序与本工具同目录，会优雅退出并关闭已拉起目标。
    $stopFile = Join-Path $BaseDir "monitor.stop"
    try { New-Item -Path $stopFile -ItemType File -Force | Out-Null } catch { }
    Write-Log -Message "[停止(窗口)] 触发立即测试停止：已写入 monitor.stop 信号，等待监控进程优雅退出（≤5s）"

    $graceful = $false
    $procObj  = $null
    if ($script:MonitorProcess -and -not $script:MonitorProcess.HasExited) {
        # 本工具（启动(窗口)）拉起的实例：直接用记录的进程对象
        $procObj = $script:MonitorProcess
    } else {
        # 兜底（监控由任务计划程序/其他会话启动、本工具未持有其进程对象时）：
        # 按进程名查找 ProcessMonitor.exe。注意不能依赖 Win32_Process.ExecutablePath ——
        # 标准用户权限下该字段常为 $null，会导致按路径匹配全部失败、监控杀不掉（这也是此前"停止无效"的根因）。
        # 本工具自身是 ProcessMonitorUI.exe，不会误杀；看门狗通常单实例，按进程名终止是安全的。
        try {
            $selfPid = $PID
            $cimList = @(Get-CimInstance -ClassName Win32_Process -Filter "Name='ProcessMonitor.exe'" -ErrorAction SilentlyContinue)
            foreach ($c in $cimList) {
                if ($c.ProcessId -and $c.ProcessId -ne $selfPid) {
                    try { $procObj = Get-Process -Id $c.ProcessId -ErrorAction SilentlyContinue; if ($procObj) { break } } catch { }
                }
            }
        } catch { }
    }

    if ($procObj) {
        try {
            if (-not $procObj.HasExited) {
                # 先等主程序消费 monitor.stop 信号（1 秒粒度检测，约 1~2 秒优雅退出并执行 finally 关闭目标）；
                # 超时则强制终止。等待上限 5 秒，覆盖 WMI 慢导致的退出延迟，也避免"点停止后卡死数十秒"。
                $graceful = $procObj.WaitForExit(5000)
                if (-not $graceful) {
                    try { $procObj.Kill() } catch { }
                    # P0 (V1.0.73.0)：强杀后等待进程真正退出，避免紧接着的「重启(窗口)」拉起目标后，
                    # 旧进程仍未彻底退出（其 finally 持有单实例锁/尚未释放内核互斥锁）造成的竞态。
                    try { if (-not $procObj.HasExited) { $procObj.WaitForExit(8000) } } catch { }
                }
            } else { $graceful = $true }
        } catch { $graceful = $false }
    } else {
        # 拿不到进程对象（极少见，如跨会话）：直接按进程名强杀兜底
        try {
            $selfPid = $PID
            foreach ($c in @(Get-CimInstance -ClassName Win32_Process -Filter "Name='ProcessMonitor.exe'" -ErrorAction SilentlyContinue)) {
                if ($c.ProcessId -and $c.ProcessId -ne $selfPid) { try { $c | Invoke-CimMethod -MethodName Terminate -ErrorAction SilentlyContinue } catch { } }
            }
        } catch { }
        $graceful = $false
    }

    # 2) 关闭所有已启动的监控目标程序（必须在停止监控之后，否则监控进程会立刻把刚关闭的目标重新拉起）
    # V1.0.65.7：不再因为主程序"优雅退出"就跳过 GUI 兜底。
    # 实际场景中发现：由于 ShellExecute 默认启动导致父子关系断裂、或目标派生子进程后原 PID 失效，
    # 仅靠主程序 finally 的 Stop-OwnedTargetsOnExit 可能清不干净。因此 GUI 侧始终执行一次目标清理兜底：
    # 先等 2 秒让主程序 finally 完成清理，再按 launched 记录 + 路径/名称兜底终止仍存活的目标。
    try {
        if ($graceful) { Start-Sleep -Seconds 2 }
        $guiKilled = Stop-MonitoredPrograms -NoSyncButton -SkipTargets:$false
    } catch { }
    # 清理完成后才清空进程引用
    $script:MonitorProcess = $null
    if ($script:monitorActiveRef) { $script:monitorActiveRef.Value = $false }
    Write-Log -Message ("[停止(窗口)] 完成：监控优雅退出={0}；GUI 侧关闭目标进程 {1} 个。" -f $graceful, $guiKilled)
    Sync-LaunchCButton
    return $graceful
}

# V1.0.64 一键重启（窗口/后台）=「先停止窗口/后台 → 再启动窗口/后台」的合体，点一次达成与「停→启」两步完全相同的效果。
# 实现上直接复用既有的 Stop-MonitorWindow / Start-MonitorWindow（窗口）与 run-hidden.vbs（后台），不做任何进程级特殊处理。
# 重要语义（与用户确认一致）：
#   - 窗口模式下「停止(窗口)」会先优雅退出监控进程，并由其 finally 的 Stop-OwnedTargetsOnExit（或 GUI 兜底）关闭已拉起的监控目标程序；
#     随后「启动(窗口)」按当前最新配置重新拉起这些目标程序。即重启过程会短暂终止并重启目标程序本身。
#   - 不触碰 monitor.state.json，目标程序的「重启次数」保持不变（停止为优雅关闭，不计入崩溃重启计数）。
function Restart-Monitor {
    param(
        [ValidateSet("Window","Hidden")]
        [string]$Mode = "Window"
    )
    try {
        # V1.0.81.32 会话级计数豁免：本函数重启的是 ProcessMonitor 自身（非崩溃/非外部拉起）。
        # 写一次性标记（60 秒过期），并把当前累计计数快照一并写入，让新 PM 实例据此恢复。
        # 标记由 PM 启动消费后删除；快照让恢复不依赖 state.json 旧值，更可靠。
        try {
            $exemptPath = Join-Path $ConfigDir "monitor.restart-exempt.json"
            $expiresAt = [long][double]::Parse((Get-Date -UFormat %s)) + 60
            $snapJson = '{}'
            try {
                $statePath = Join-Path $ConfigDir "monitor.state.json"
                if (Test-Path -LiteralPath $statePath) {
                    $stateRaw = Get-Content -LiteralPath $statePath -Raw -Encoding UTF8 | ConvertFrom-Json
                    if ($stateRaw -and $stateRaw.PSObject.Properties['Groups']) {
                        $snapJson = $stateRaw.Groups | ConvertTo-Json -Compress -Depth 3
                    }
                }
            } catch { $snapJson = '{}' }
            $exemptJson = '{"ExpiresAt":' + $expiresAt + ',"Counts":' + $snapJson + '}'
            [System.IO.File]::WriteAllText($exemptPath, $exemptJson, (New-Object System.Text.UTF8Encoding($false)))
        } catch { }
        # 第一步：停止当前运行的监控（窗口/后台统一走各自停止逻辑）
        #   - 窗口：Stop-MonitorWindow 写入 monitor.stop → 监控进程优雅退出 → 关闭已拉起目标。
        #   - 后台：写入 monitor.stop 优雅退出（后台停止本身不关目标，故后台重启不会重启目标）。
        if ($script:MonitorProcess -and -not $script:MonitorProcess.HasExited) {
            # 已知窗口实例引用时，直接走窗口停止（确保先关目标再退出）
            Stop-MonitorWindow | Out-Null
        } else {
            # 无引用或后台残留：仅写 monitor.stop 让其优雅退出；后台模式目标本就不关，无需额外处理
            Stop-MonitorWindow | Out-Null
        }

        # 第二步：以目标模式重新拉起
        if ($Mode -eq "Window") {
            Start-MonitorWindow | Out-Null
        } else {
            # 后台模式：经 run-hidden.vbs 无窗口拉起（与「启动(后台)」一致）
            Clear-StopSignal
            $vbs = Join-Path $BaseDir "run-hidden.vbs"
            if (Test-Path $vbs) {
                Start-Process "wscript.exe" -ArgumentList "`"$vbs`""
                if ($script:monitorActiveRef) { $script:monitorActiveRef.Value = $true }
                if ($btnLaunchH) { $btnLaunchH.Text = "停止(后台)" }
                if ($btnLaunchC) { $btnLaunchC.Enabled = $false }
            } else {
                [System.Windows.Forms.MessageBox]::Show("未找到 run-hidden.vbs", "错误")
            }
        }
        Sync-LaunchCButton
        Update-StatusBar
        return $true
    } catch {
        [System.Windows.Forms.MessageBox]::Show("重启监控失败：$_", "错误")
        return $false
    }
}

# 采集所有监控组的实时运行状态快照（供「监视器窗口」展示，也可在无界面 SelfTest 中调用）。
# 字段：名称(配置中的 ToolTitle)、程序位置(TargetExePath)、进程名、PID、内存(MB)、状态。
# 即便某组目标未运行，也返回一行「未运行」记录，保证运维人员能看到全部配置组的存在与状态。
function Get-MonitorSnapshot {
    param($wmiAll = $null, $wmiById = $null)
    $rows = @()
    $groups = @()
    try {
        if ($dt -and $dt.Rows -and $dt.Rows.Count -gt 0) {
            $groups = Get-GroupsFromTable
        } else {
            try { $groups = Load-ConfigGroups -Path $ConfigFile } catch { $groups = @() }
        }
    } catch {
        try { Write-Log -Message "Get-MonitorSnapshot 读取组失败：$_" -Level ERROR } catch { }
    }
    # 方案 A（V1.0.41）：监控引擎未运行时，监视器窗口只展示"监控未启动"，不再枚举系统进程。
    # 这样未启动监控前不会把系统里其它途径运行的同名/同路径进程误显示为"运行中"，
    # 状态语义与状态栏的"监控状态：未运行"保持一致。
    $monitorRunning = $false
    if ($script:MonitorProcess) {
        try { $monitorRunning = -not $script:MonitorProcess.HasExited } catch { $monitorRunning = $false }
    }
    if (-not $monitorRunning) {
        foreach ($g in $groups) {
            if (-not $g) { continue }
            $title = "(未命名)"
            try { $title = if ($g.ToolTitle -is [DBNull]) { "(未命名)" } elseif ($g.ToolTitle) { [string]$g.ToolTitle } else { "(未命名)" } } catch { }
            $loc = ""
            try { $loc = if ($g.TargetExePath -is [DBNull]) { "" } elseif ($g.TargetExePath) { [string]$g.TargetExePath } else { "" } } catch { }
            $gEnabled = if ($null -eq $g.Enabled) { $true } else { [bool]$g.Enabled }
            $rows += [PSCustomObject]@{
                名称     = $title
                程序位置 = $loc
                进程名   = "-"
                PID      = "-"
                内存MB   = "-"
                上限MB   = $memLimitStr
                状态     = if ($gEnabled -ne $true) { "已停用" } else { "监控未启动" }
            }
        }
        return $rows
    }
    # 优先复用调用方传入的进程快照（由后台采集线程提供，避免 UI 线程同步枚举）；
    # 未传入时（如 SelfTest/无缓存）才自行枚举一次
    if (-not $wmiAll) {
        $wmiProps = Get-WmiProps
        $wmiAll = @(Get-CimInstance -ClassName Win32_Process -Property $wmiProps -ErrorAction SilentlyContinue)
        $wmiById = @{}; foreach ($w in $wmiAll) { if ($w.ProcessId) { $wmiById[$w.ProcessId] = $w } }
    }
    foreach ($g in $groups) {
        if (-not $g) { continue }
        $title = "(未命名)"
        try { $title = if ($g.ToolTitle -is [DBNull]) { "(未命名)" } elseif ($g.ToolTitle) { [string]$g.ToolTitle } else { "(未命名)" } } catch { }
        $loc = ""
        try { $loc = if ($g.TargetExePath -is [DBNull]) { "" } elseif ($g.TargetExePath) { [string]$g.TargetExePath } else { "" } } catch { }
        # 停用组：标记"已停用"，不参与进程查找（即便目标碰巧在运行也不计入监控）
        # 缺省 Enabled（旧版配置）按"启用"处理，与全局向后兼容策略一致
        $gEnabled = if ($null -eq $g.Enabled) { $true } else { [bool]$g.Enabled }
        # V1.0.50 内存上限展示（0=禁用显示 "-"）
        $memLimit = [int]$(if ($g.ContainsKey('MemoryLimitMB') -and $null -ne $g.MemoryLimitMB) { $g.MemoryLimitMB } else { 0 })
        $memLimitStr = if ($memLimit -gt 0) { [string]$memLimit } else { "-" }
        if ($gEnabled -ne $true) {
            $rows += [PSCustomObject]@{
                名称     = $title
                程序位置 = $loc
                进程名   = "-"
                PID      = "-"
                内存MB   = "-"
                上限MB   = $memLimitStr
                状态     = "已停用"
            }
            continue
        }
        $procs = @()
        try { $procs = @(Find-TargetProcesses -Group $g -wmiAll $wmiAll -wmiById $wmiById) } catch {
            try { Write-Log -Message "Get-MonitorSnapshot 查找进程失败（$($g.ToolTitle)）：$_" -Level ERROR } catch { }
            $procs = @()
        }
        if ($procs.Count -eq 0) {
            $rows += [PSCustomObject]@{
                名称     = $title
                程序位置 = $loc
                进程名   = "-"
                PID      = "-"
                内存MB   = "-"
                上限MB   = $memLimitStr
                状态     = "未运行"
            }
        } else {
            foreach ($p in $procs) {
                if (-not $p) { continue }
                $mem = "-"
                # V1.0.49：保留数字类型（double），状态栏聚合直接累加；灌表格时再转字符串
                try { if ($p.WorkingSet -gt 0) { $mem = [math]::Round($p.WorkingSet / 1MB, 1) } } catch { }
                $rows += [PSCustomObject]@{
                    名称     = $title
                    程序位置 = $loc
                    进程名   = if ($p.Name) { [string]$p.Name } else { "-" }
                    PID      = [string]$p.Id
                    内存MB   = $mem
                    上限MB   = $memLimitStr
                    状态     = if ($memLimit -gt 0 -and $mem -is [double] -and [double]$mem -ge [double]$memLimit) { "超限" } else { "运行中" }
                }
            }
        }
    }
    return $rows
}

# 打开「监视器窗口」：独立窗口实时展示每组被监控程序的运行情况，默认每 3 秒自动刷新。
# 采用非模态窗口（Show），主配置窗口仍可操作；重复点击仅置顶已打开的窗口，不重复创建。
# 注意：ps2exe 编译后的 EXE 对事件脚本块中的局部变量捕获不稳定，
#       所有事件处理只调用 $script: 作用域的函数/变量，不在脚本块中直接引用局部变量。
function Show-MonitorWindow {
    try {
        if ($script:MonitorForm -and -not $script:MonitorForm.IsDisposed) {
            try { $script:MonitorForm.BringToFront() } catch { }
            return
        }
        $mf = New-Object System.Windows.Forms.Form
        Set-AppIcon $mf
        $mf.Text = "监视器窗口 - $(if ($script:AppTitle) { $script:AppTitle } else { 'ProcessMonitor' })"
        $mf.Size = New-Object System.Drawing.Size(840, 440)
        $mf.StartPosition = "CenterScreen"
        $mf.MinimizeBox = $true
        $mf.MaximizeBox = $true
        $mf.FormBorderStyle = "Sizable"

        $dgvM = New-Object System.Windows.Forms.DataGridView
        $dgvM.Location = New-Object System.Drawing.Point(12, 12)
        $dgvM.Size = New-Object System.Drawing.Size(800, 340)
        $dgvM.ReadOnly = $true
        $dgvM.AllowUserToAddRows = $false
        $dgvM.AllowUserToDeleteRows = $false
        $dgvM.AutoSizeColumnsMode = "Fill"
        $dgvM.MultiSelect = $false
        $dgvM.SelectionMode = "FullRowSelect"
        # DataError 事件注册：使用 add_DataError 方法，避免 ps2exe 编译后 $dgvM.DataError 属性为 Null 导致报错
        $dgvM.add_DataError({ param($s, $e) $e.ThrowException = $false })
        # 状态列着色：运行中=绿，未运行=灰
        $dgvM.Add_CellFormatting({
            param($sender, $e)
            if ($e.RowIndex -ge 0 -and $e.ColumnIndex -ge 0) {
                try {
                    $hdr = $sender.Columns[$e.ColumnIndex].HeaderText
                    if ($hdr -eq "状态") {
                        $val = $e.Value
                        if ($val -eq "运行中") { $e.CellStyle.ForeColor = [System.Drawing.Color]::FromArgb(0,128,0); $e.CellStyle.SelectionForeColor = [System.Drawing.Color]::FromArgb(0,128,0) }
                        elseif ($val -eq "未运行") { $e.CellStyle.ForeColor = [System.Drawing.Color]::Gray; $e.CellStyle.SelectionForeColor = [System.Drawing.Color]::Gray }
                        elseif ($val -eq "超限") { $e.CellStyle.ForeColor = [System.Drawing.Color]::FromArgb(163,45,45); $e.CellStyle.SelectionForeColor = [System.Drawing.Color]::FromArgb(163,45,45); $e.CellStyle.Font = [System.Drawing.Font]::new($e.CellStyle.Font.FontFamily, $e.CellStyle.Font.Size, [System.Drawing.FontStyle]::Bold) }
                    }
                } catch { }
            }
        })

        $btnRefresh = New-Object System.Windows.Forms.Button
        $btnRefresh.Text = "立即刷新"
        $btnRefresh.Location = New-Object System.Drawing.Point(12, 360)
        $btnRefresh.Size = New-Object System.Drawing.Size(96, 28)

        $chkAuto = New-Object System.Windows.Forms.CheckBox
        $chkAuto.Text = "自动刷新(3秒)"
        $chkAuto.Location = New-Object System.Drawing.Point(120, 364)
        $chkAuto.Size = New-Object System.Drawing.Size(140, 20)
        $chkAuto.Checked = $true

        $lblStatus = New-Object System.Windows.Forms.Label
        $lblStatus.Location = New-Object System.Drawing.Point(300, 364)
        $lblStatus.Size = New-Object System.Drawing.Size(500, 20)
        $lblStatus.Text = "就绪"

        $script:dgvM = $dgvM
        $script:lblStatus = $lblStatus
        $script:chkAuto = $chkAuto

        $timer = New-Object System.Windows.Forms.Timer
        $timer.Interval = 3000
        $script:timer = $timer
        # 定时器不引用局部变量，统一进入 Update-MonitorWindow 后由它判断自动刷新开关
        $timer.Add_Tick({ Update-MonitorWindow })
        $timer.Start()

        $btnRefresh.Add_Click({ Update-MonitorWindow })
        $mf.Add_FormClosing({
            param($s, $e)
            # V1.0.49：Stop 后同时 Dispose，避免 Timer/事件链在 ps2exe 长跑下被引用持有
            try { if ($script:timer) { $script:timer.Stop(); $script:timer.Dispose() } } catch { }
            $script:MonitorForm = $null
            $script:dgvM = $null
            $script:lblStatus = $null
            $script:chkAuto = $null
            $script:timer = $null
        })
        $mf.Add_Shown({ Update-MonitorWindow })

        $mf.Controls.AddRange(@($dgvM, $btnRefresh, $chkAuto, $lblStatus))
        $script:MonitorForm = $mf
        [void]$mf.Show()
    } catch {
        $err = "打开监视器窗口失败：$_`n`n堆栈：$($_.ScriptStackTrace)"
        try { Write-Log -Message $err -Level ERROR } catch { }
        [System.Windows.Forms.MessageBox]::Show($err, "ProcessMonitorUI - 监视器窗口错误", "OK", "Error")
    }
}

# 刷新监视器窗口 DataGridView（与 Show-MonitorWindow 配套，控件变量保存在 $script: 作用域）。
# V1.0.49：支持 -Snapshot 传入 Render-Once 已生成的快照（避免重复 Find）；
# 未传入时优先复用 5 秒内的最近快照，仅当无新鲜快照才自行取一次（读缓存，不额外枚举 WMI）。
# 如果自动刷新复选框存在且未勾选，则跳过刷新（由 Timer 每秒调用，按需执行）。
function Update-MonitorWindow {
    param($Snapshot = $null)
    # ps2exe 编译后，事件脚本块中可能无法访问局部变量，统一通过 $script: 读取
    if ($script:chkAuto -and -not $script:chkAuto.Checked) { return }
    # 编辑单元格期间跳过刷新，避免阻塞输入
    if (-not $SelfTest -and $script:editing) { return }
    # 取快照：传入优先 → 最近快照（≤5 秒）→ 自行取一次
    $snap = $Snapshot
    if ($null -eq $snap) {
        $fresh = $false
        if ($script:lastSnapshotTime) {
            try { $fresh = (([DateTime]::Now - $script:lastSnapshotTime).TotalSeconds -le 5) } catch { $fresh = $false }
        }
        if ($script:lastSnapshot -and $fresh) {
            $snap = $script:lastSnapshot
        } else {
            $wmiAll = $null; $wmiById = $null
            if ($script:wmiCache) {
                [System.Threading.Monitor]::Enter($script:cacheLock)
                try { $wmiAll = $script:wmiCache.All; $wmiById = $script:wmiCache.ById } finally { [System.Threading.Monitor]::Exit($script:cacheLock) }
            }
            try { $snap = @(Get-MonitorSnapshot -wmiAll $wmiAll -wmiById $wmiById) } catch { $snap = @() }
        }
    }
    if (-not $snap) { $snap = @() }
    try {
        # V1.0.49：复用 DataTable（列结构只建一次），每 tick 仅清行 + 重灌，避免反复 New-Object 分配
        # V1.0.72.2：最左新增「序号」列（动态行号，与主表序号语义一致，随快照行序自动重排）
        if (-not $script:monitorDt) {
            $script:monitorDt = New-Object System.Data.DataTable
            [void]$script:monitorDt.Columns.Add("序号", [string])
            [void]$script:monitorDt.Columns.Add("名称", [string])
            [void]$script:monitorDt.Columns.Add("程序位置", [string])
            [void]$script:monitorDt.Columns.Add("进程名", [string])
            [void]$script:monitorDt.Columns.Add("PID", [string])
            [void]$script:monitorDt.Columns.Add("内存(MB)", [string])
            [void]$script:monitorDt.Columns.Add("上限(MB)", [string])
            [void]$script:monitorDt.Columns.Add("状态", [string])
        }
        $tbl = $script:monitorDt
        $tbl.Rows.Clear()
        $seqNo = 0
        foreach ($row in $snap) {
            if (-not $row) { continue }
            $seqNo++
            $r = $tbl.NewRow()
            $r["序号"] = [string]$seqNo
            $r["名称"] = [string]$(if ($row.PSObject.Properties["名称"]) { $row.名称 } else { "" })
            $r["程序位置"] = [string]$(if ($row.PSObject.Properties["程序位置"]) { $row.程序位置 } else { "" })
            $r["进程名"] = [string]$(if ($row.PSObject.Properties["进程名"]) { $row.进程名 } else { "" })
            $r["PID"] = [string]$(if ($row.PSObject.Properties["PID"]) { $row.PID } else { "" })
            $r["内存(MB)"] = [string]$(if ($row.PSObject.Properties["内存MB"]) { $row.内存MB } else { "" })
            $r["上限(MB)"] = [string]$(if ($row.PSObject.Properties["上限MB"]) { $row.上限MB } else { "" })
            $r["状态"] = [string]$(if ($row.PSObject.Properties["状态"]) { $row.状态 } else { "" })
            $tbl.Rows.Add($r)
        }
        if ($script:dgvM -and -not $script:dgvM.IsDisposed) {
            if ($script:dgvM.DataSource -ne $tbl) { $script:dgvM.DataSource = $tbl }
        }
        $msg = "最后刷新：$(Get-Date -Format 'HH:mm:ss')  共 $(@($snap).Count) 条记录"
        if ($script:lblStatus -and -not $script:lblStatus.IsDisposed) {
            $script:lblStatus.Text = $msg
        }
    } catch {
        if ($script:lblStatus -and -not $script:lblStatus.IsDisposed) {
            $script:lblStatus.Text = "刷新失败：$_"
        }
        try { Write-Log -Message "Update-MonitorWindow 失败：$_" -Level ERROR } catch { }
    }
}

# ----------------------------- SelfTest：无界面自检 -----------------------------
if ($SelfTest) {
    $tmpCfg = Join-Path $BaseDir "__selftest_config.json"
    $tmpState = Join-Path $BaseDir "__selftest_state.json"
    $sample = @(
        @{ ToolTitle="测试A"; TargetExePath="C:\Windows\System32\notepad.exe"; Arguments=""; PollIntervalSeconds=30; ProcessNameMatch=""; RunHidden=$false; AlertOnRestart=$false; RestartAlertThreshold=2; AutoStart=$true;  MemoryLimitMB=1024; MemoryAction="EmailRestart" },
        @{ ToolTitle="测试B"; TargetExePath="C:\Windows\System32\calc.exe";   Arguments=""; PollIntervalSeconds=20; ProcessNameMatch=""; RunHidden=$true;  AlertOnRestart=$true;  RestartAlertThreshold=5; AutoStart=$false; MemoryLimitMB=0;     MemoryAction="Terminate" }
    )
    # 邮件预警配置：事先填入测试值，Save 时应写入 Email 块，Load 后应在 $script:EmailConfig 还原
    $script:EmailConfig = @{
        Enabled=$true; SmtpServer="smtp.example.com"; Port=587; UseSsl=$true
        UserName="alert@example.com"; Password="secret"; From="alert@example.com"; To="ops@example.com"; SubjectPrefix="[T]"
    }
    Save-ConfigGroups -Path $tmpCfg -Groups $sample -AppTitle "我的测试监控"
    $loaded = Load-ConfigGroups -Path $tmpCfg
    # 立即捕获本次测试写入的 AppTitle（后续 UI 偏好测试 / 监视器快照可能回退加载真实 config 而改变全局 $script:AppTitle，故此处用局部变量锁定基准值）
    $appTitleRt = $script:AppTitle
    # 邮件预警配置往返校验
    $emailCfg = ($script:EmailConfig.Enabled -eq $true) -and ($script:EmailConfig.SmtpServer -eq "smtp.example.com") -and ([int]$script:EmailConfig.Port -eq 587) -and ($script:EmailConfig.To -eq "ops@example.com") -and ($script:EmailConfig.SubjectPrefix -eq "[T]")
    # 每组"重启预警"开关往返校验
    $alertFlag = ([bool]$loaded[1].AlertOnRestart -eq $true) -and ([bool]$loaded[0].AlertOnRestart -eq $false)
    # 每组"预警阈值"往返校验
    $thrFlag = ([int]$loaded[0].RestartAlertThreshold -eq 2) -and ([int]$loaded[1].RestartAlertThreshold -eq 5)
    # V1.0.50 每组内存监控字段往返校验（上限 + 动作）
    $memFlag = ([int]$loaded[0].MemoryLimitMB -eq 1024) -and ([string]$loaded[0].MemoryAction -eq "EmailRestart") -and ([int]$loaded[1].MemoryLimitMB -eq 0) -and ([string]$loaded[1].MemoryAction -eq "Terminate")
    # V1.0.51 AutoStart 往返校验（默认 true 向后兼容）
    $autoStartFlag = ([bool]$loaded[0].AutoStart -eq $true) -and ([bool]$loaded[1].AutoStart -eq $false)
    # 全局定时重启配置 V1.0.45 往返校验（含白名单 ApplyToAll 与每组 ScheduledRestartEnabled）
    $script:ScheduledRestart = @{ Enabled=$true; Time="08:30"; Days=@("Monday","Wednesday","Friday"); StopGraceSeconds=15; ForceFullRestart=$false; ApplyToAll=$false }
    $sampleSched = @(
        @{ ToolTitle="组A"; TargetExePath="C:\a.exe"; ScheduledRestartEnabled=$true },
        @{ ToolTitle="组B"; TargetExePath="C:\b.exe"; ScheduledRestartEnabled=$false }
    )
    Save-ConfigGroups -Path $tmpCfg -Groups $sampleSched -AppTitle "调度测试"
    $loadedSched = Load-ConfigGroups -Path $tmpCfg
    $schedRt = ($script:ScheduledRestart.Enabled -eq $true) -and ($script:ScheduledRestart.Time -eq "08:30") -and ($script:ScheduledRestart.ApplyToAll -eq $false) -and ([int]$script:ScheduledRestart.StopGraceSeconds -eq 15) -and ([string[]]$script:ScheduledRestart.Days -join ',') -eq "Monday,Wednesday,Friday" -and ([bool]$loadedSched[0].ScheduledRestartEnabled -eq $true) -and ([bool]$loadedSched[1].ScheduledRestartEnabled -eq $false) -and ($script:ScheduledRestart.ForceFullRestart -eq $false)
    # UI 偏好设置（自动启动窗口）往返校验：使用含监控组的临时 config.json，
    # 验证勾选/勾掉即时写入 config.json 且不会覆盖已有 Groups/AppTitle（即无需手动点“保存配置”即生效）
    $tmpUi = Join-Path $BaseDir "__selftest_uicfg.json"
    $seed = @{ AppTitle="种子标题"; Groups=@(@{ToolTitle="种子A";TargetExePath="C:\a.exe"},@{ToolTitle="种子B";TargetExePath="C:\b.exe"}) }
    $seed | ConvertTo-Json -Depth 4 | Out-File -FilePath $tmpUi -Encoding utf8
    Set-AutoStartPref -Path $tmpUi -Value $true
    $script:AutoStartWindow = $false
    Load-AutoStartPref -Path $tmpUi
    $uiRaw = Get-Content -Path $tmpUi -Raw -Encoding UTF8 | ConvertFrom-Json
    $autoStartCfg = ($script:AutoStartWindow -eq $true) -and ([bool]$uiRaw.AutoStartWindow -eq $true) -and ($uiRaw.Groups.Count -eq 2) -and ($uiRaw.AppTitle -eq "种子标题")
    Remove-Item $tmpUi -ErrorAction SilentlyContinue
    # 状态文件测试（V1.0.73.3）：往返 + 半截 JSON 从备份恢复 + 坏文件不污染备份
    foreach ($p in @($tmpState, ($tmpState + ".bak"), ($tmpState + ".tmp"))) {
        if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue }
    }
    Save-State -State @{ "0" = 5; "1" = 3 } -Path $tmpState
    Save-State -State @{ "0" = 6; "1" = 4 } -Path $tmpState
    $state2 = Load-State -Groups $loaded -Path $tmpState
    $stateRt = ($state2["0"] -eq 6 -and $state2["1"] -eq 4)
    # 真写半截 JSON，验证从 .bak 恢复出上次完好值而非归零
    [System.IO.File]::WriteAllText($tmpState, '{"Groups":{"0":6,"1":', (New-Object System.Text.UTF8Encoding($false)))
    $state3 = Load-State -Groups $loaded -Path $tmpState
    $stateBak = ($state3["0"] -eq 5 -and $state3["1"] -eq 3)
    Save-State -State @{ "0" = 7; "1" = 8 } -Path $tmpState
    $probeState = @{}
    Read-StateCounts -File ($tmpState + ".bak") -Target $probeState
    $bakClean = ($probeState["0"] -eq 5 -and $probeState["1"] -eq 3)
    # 导入/导出往返测试（覆盖 Import-ConfigFile/Export-ConfigFile 的核心读写路径）
    $tmpExport = Join-Path $BaseDir "__selftest_export.json"
    Save-ConfigGroups -Path $tmpExport -Groups $loaded -AppTitle $script:AppTitle
    $reimported = Load-ConfigGroups -Path $tmpExport
    $rt = ($reimported.Count -eq 2) -and ($reimported[0].ToolTitle -eq "测试A") -and ($appTitleRt -eq "我的测试监控")
    Remove-Item $tmpExport -ErrorAction SilentlyContinue
    # Find-TargetProcesses 基本校验：不存在的目标应返回空数组且不报错
    $findTest = $true
    try {
        $noneGroup = @{ TargetExePath = "C:\__nonexistent_$(Get-Random).exe" }
        $found = @(Find-TargetProcesses -Group $noneGroup)
        if ($found.Count -ne 0) { $findTest = $false }
    } catch { $findTest = $false }
    # DBNull 路径校验：表格空单元格值为 DBNull，Find-TargetProcesses 不能抛"不能对 Null 值表达式调用方法"
    $dbNullTest = $true
    try {
        $dbNullGroup = New-Object PSObject -Property @{ ToolTitle = "空路径测试"; TargetExePath = [DBNull]::Value; ProcessNameMatch = [DBNull]::Value }
        $found = @(Find-TargetProcesses -Group $dbNullGroup)
    } catch { $dbNullTest = $false }
    # 导出默认文件名带日期时间校验（config.export_YYYYMMDD_HHmmss.json）
    $expFileName = Get-ExportDefaultFileName
    $nameOk = $expFileName -match '^config\.export_\d{8}_\d{6}\.json$'
    # 启动前清除残留停止信号（monitor.stop）校验：确保 Clear-StopSignal 能移除旧停止文件，避免新启动的监控一闪即退
    $stopProbe = Join-Path $BaseDir "monitor.stop"
    try { New-Item -Path $stopProbe -ItemType File -Force | Out-Null } catch { }
    Clear-StopSignal
    $stopCleared = (-not (Test-Path $stopProbe))
    # Toggle 启动/停止窗口按钮相关函数健壮性校验：无 GUI 时调用不报错，且 MonitorProcess 为空时停止逻辑（含关闭目标程序兜底）安全
    $toggleSafe = $true
    try { Sync-LaunchCButton | Out-Null } catch { $toggleSafe = $false }
    try { Stop-MonitorWindow | Out-Null } catch { $toggleSafe = $false }
    # 监视器窗口数据快照采集校验：Get-MonitorSnapshot 在无 GUI 环境下也应返回数组（能读取配置/表格并安全处理未运行目标），不抛异常
    $monitorSafe = $true
    $monitorCount = 0
    try { $snap = Get-MonitorSnapshot; $monitorCount = @($snap).Count } catch { $monitorSafe = $false }
    # 监视器窗口刷新函数校验：Update-MonitorWindow 无 GUI 控件时应安全进入 catch 且不抛异常
    $updateSafe = $true
    try { Update-MonitorWindow | Out-Null } catch { $updateSafe = $false }
    # 应用标识 logo 软校验：Get-AppDir 能解析目录、assets/logo.png 可被 WinForms 加载且不抛异常（仅记录，不计入 $ok，缺资源不影响主流程）
    $avatarStatus = "missing"
    try {
        $appDir = Get-AppDir
        $avatarPath = Join-Path $appDir 'assets\logo.png'
        if (Test-Path $avatarPath) {
            $img = [System.Drawing.Image]::FromFile($avatarPath)
            $img.Dispose()
            $avatarStatus = "ok"
        }
    } catch { $avatarStatus = "error" }
    # V1.0.77.0：FileWatchPaths 的 JSON 往返（Depth 6 才能保住 hashtable 项；Depth 3 会变成 "System.Collections.Hashtable" 字符串）
    $jsonRtOk = $false
    try {
        $sp = @(@{ Path="D:\a.dat"; Enabled=$true }, @{ Path="D:\b.dat"; Enabled=$true })
        $gg = New-Object PSObject
        $gg | Add-Member -MemberType NoteProperty -Name "ToolTitle" -Value "G1"
        $gg | Add-Member -MemberType NoteProperty -Name "FileWatchPaths" -Value @($sp) -Force
        $rr = New-Object PSObject
        $rr | Add-Member -MemberType NoteProperty -Name "Groups" -Value @($gg)
        $jj = $rr | ConvertTo-Json -Depth 6
        $bb = $jj | ConvertFrom-Json
        $pp = @($bb.Groups[0].FileWatchPaths)
        $jsonRtOk = ($pp.Count -eq 2) -and ([string]$pp[0].Path -eq "D:\a.dat") -and ([string]$pp[1].Path -eq "D:\b.dat")
        if (-not $jsonRtOk) { $notes += "fw_paths_json_roundtrip" }
    } catch { $notes += "fw_paths_json_err" }
    # V1.0.81.2 删除确认折叠逻辑：<=5 全列，>5 折叠为「等 N 个」
    $delNameOk = $false
    try {
        $three = @("组A","组B","组C")
        $eight = @("组1","组2","组3","组4","组5","组6","组7","组8")
        $f3 = Format-DeleteConfirmNames -Names $three -MaxShow 5
        $f8 = Format-DeleteConfirmNames -Names $eight -MaxShow 5
        $delNameOk = ($f3 -eq "组A、组B、组C") -and ($f8 -eq "组1、组2、组3、组4、组5 等 8 个")
    } catch { $notes += "del_name_fold_err" }
    if (-not $delNameOk) { $notes += "del_name_fold" }
    # V1.0.81.32 未保存关窗提醒：指纹稳定性 / 变更可检出 / 首次无基准不打扰 / 文案含组数
    $unsavedOk = $false
    try {
        $fpA = @(@{ ToolTitle="A"; Enabled=$true; TargetExePath="C:\a.exe"; AlertOnRestart=$false; RestartAlertThreshold=1; AutoStart=$true; MemoryAction="None"; FileWatchPaths=@(@{Path="D:\a.dat";Enabled=$true}) })
        $fpB = @(@{ ToolTitle="A"; Enabled=$true; TargetExePath="C:\b.exe"; AlertOnRestart=$false; RestartAlertThreshold=1; AutoStart=$true; MemoryAction="None"; FileWatchPaths=@(@{Path="D:\a.dat";Enabled=$true}) })
        $f1 = Get-ConfigFingerprint -Groups $fpA
        $f2 = Get-ConfigFingerprint -Groups $fpA
        $f3 = Get-ConfigFingerprint -Groups $fpB
        $unsavedOk = ([string]::IsNullOrEmpty($f1) -eq $false) -and ($f1 -eq $f2) -and ($f1 -ne $f3) -and `
                     ((Test-ConfigUnsaved -CurrentFp $f1 -SavedFp $f1) -eq $false) -and `
                     ((Test-ConfigUnsaved -CurrentFp $f3 -SavedFp $f1) -eq $true) -and `
                     ((Test-ConfigUnsaved -CurrentFp $f1 -SavedFp $null) -eq $false) -and `
                     ((Get-UnsavedClosePrompt -GroupCount 3) -match "3 个监控组")
    } catch { $notes += "unsaved_prompt_err" }
    if (-not $unsavedOk) { $notes += "unsaved_prompt" }
    # V1.0.81.32 单任务操作：确认文案 / 按组过滤 PID（只关已拉起、保留手动、AutoStart=false 不关）
    $singleTaskOk = $false
    try {
        $gOn  = @{ ToolTitle="G"; AutoStart=$true; TargetExePath="C:\a.exe" }
        $gOff = @{ ToolTitle="G"; AutoStart=$false; TargetExePath="C:\a.exe" }
        $procs = @( [pscustomobject]@{Id=111}, [pscustomobject]@{Id=222} )
        $p1 = @(Select-GroupStopPids -Group $gOn  -LaunchedPids @(111) -MatchedProcesses $procs)
        $p2 = @(Select-GroupStopPids -Group $gOn  -LaunchedPids @(999) -MatchedProcesses $procs)
        $p3 = @(Select-GroupStopPids -Group $gOff -LaunchedPids @(111) -MatchedProcesses $procs)
        $pp1 = Get-SingleTaskPrompt -Action Restart -GroupName "行情网关"
        $pp2 = Get-SingleTaskPrompt -Action Disable  -GroupName "A" -Count 3
        $singleTaskOk = ($p1.Count -eq 1 -and $p1[0] -eq 111) -and ($p2.Count -eq 0) -and ($p3.Count -eq 0) -and `
                        ($pp1 -match "重启") -and ($pp2 -match "3 个任务")
    } catch { $notes += "single_task_err" }
    if (-not $singleTaskOk) { $notes += "single_task" }
    # V1.0.81.32：465 提示判定 + 锁名与 PM 一致
    $hintOk = $false
    try {
        $hintOk = ((Test-Need465AttachHint -Port 465 -AttachCsv $true) -eq $true) -and `
                  ((Test-Need465AttachHint -Port 587 -AttachCsv $true) -eq $false) -and `
                  ((Test-Need465AttachHint -Port 465 -AttachCsv $false) -eq $false)
    } catch { $notes += "v1819_hint_err" }
    if (-not $hintOk) { $notes += "v1819_hint" }
    # V1.0.81.32：导出脱敏 / 导入密码合并 / 全局指纹稳定性
    $v1810Ok = $false
    try {
        $sec = @{ Enabled=$true; Password="secret123"; UserName="u@x.com"; From="f@x.com"; To="t@x.com"; Port=465; SubjectPrefix="[T]" }
        $red = Get-RedactedEmailConfig -EmailConfig $sec
        $mergedKeep = Merge-ImportedPassword -ImportedPassword "" -LocalPassword "secret123"
        $mergedTake = Merge-ImportedPassword -ImportedPassword "newpwd" -LocalPassword "secret123"
        $gf1 = Get-GlobalFingerprint -Config @{ Email=$sec; AppTitle="A" }
        $gf2 = Get-GlobalFingerprint -Config @{ AppTitle="A"; Email=$sec }
        $gf3 = Get-GlobalFingerprint -Config @{ Email=$sec; AppTitle="B" }
        $v1810Ok = ([string]$red.Password -eq '') -and ([string]$red.UserName -eq '') -and ([int]$red.Port -eq 465) -and `
                   ($mergedKeep -eq "secret123") -and ($mergedTake -eq "newpwd") -and ($gf1 -eq $gf2) -and ($gf1 -ne $gf3)
        $utcProbe = [DateTime]::SpecifyKind([DateTime]"2026-12-08 16:45:49", [DateTimeKind]::Utc)
        $locProbe = Convert-WmiUtcToLocal -Value $utcProbe
        $tzOk = ($locProbe -ne $null) -and ($locProbe.Hour -eq (($utcProbe.Hour + [TimeZoneInfo]::Local.BaseUtcOffset.Hours + 24) % 24))
        if (-not $tzOk) { $notes += "tz_boot" }
    } catch { $notes += "v1810_err" }
    if (-not $v1810Ok) { $notes += "v1810" }
    # V1.0.81.32：配置表计数自动刷新——只改 RestartCount 列，不碰其它列
    $rcRefreshOk = $false
    try {
        $rcDt = New-Object System.Data.DataTable
        [void]$rcDt.Columns.Add("ToolTitle", [string]); [void]$rcDt.Columns.Add("RestartCount", [int])
        $rr1 = $rcDt.NewRow(); $rr1.ToolTitle="g0"; $rr1.RestartCount=0; $rcDt.Rows.Add($rr1)
        $rr2 = $rcDt.NewRow(); $rr2.ToolTitle="g1"; $rr2.RestartCount=99; $rcDt.Rows.Add($rr2)
        $rcStatePath = Join-Path $env:TEMP ("pm_rc_state_" + [guid]::NewGuid().ToString("N") + ".json")
        [System.IO.File]::WriteAllText($rcStatePath, '{"Groups":{"0":5,"1":2}}', (New-Object System.Text.UTF8Encoding($false)))
        [void](Update-RestartCountColumn -DataTable $rcDt -StatePath $rcStatePath)
        $rcRefreshOk = ($rcDt.Rows[0]["RestartCount"] -eq 5 -and $rcDt.Rows[1]["RestartCount"] -eq 2 -and `
                        $rcDt.Rows[0]["ToolTitle"] -eq "g0" -and $rcDt.Rows[1]["ToolTitle"] -eq "g1")
        Remove-Item $rcStatePath -ErrorAction SilentlyContinue
    } catch { $notes += "rc_refresh_err" }
    if (-not $rcRefreshOk) { $notes += "rc_refresh" }
    # V1.0.81.32 窗口几何持久化断言：规范化/越屏判定/读写往返/不破坏 Groups
    $geoOk = $false
    try {
        $gd = Get-MainWindowGeometryData -X 120 -Y 80 -Width 1425 -Height 684 -WindowState "ZoomedBogus"
        $gClamp = Get-MainWindowGeometryData -X 5 -Y 5 -Width 10 -Height 10 -WindowState "Normal"
        $r1 = New-Object System.Drawing.Rectangle(0, 0, 1920, 1080)
        $r2 = New-Object System.Drawing.Rectangle(1920, 0, 1920, 1080)
        $onOK = Test-GeometryOnScreen -X 120 -Y 80 -Width 1425 -Height 684 -ScreenRects @($r1, $r2)
        $offOK = Test-GeometryOnScreen -X 5000 -Y 80 -Width 1425 -Height 684 -ScreenRects @($r1, $r2)
        $geoPath = Join-Path $env:TEMP ("pm_geo_" + [guid]::NewGuid().ToString("N") + ".json")
        [System.IO.File]::WriteAllText($geoPath, '{"Groups":[{"ToolTitle":"keepme"}],"AutoStartWindow":true}', (New-Object System.Text.UTF8Encoding($true)))
        $savedOk = Save-MainWindowGeometry -Path $geoPath -Geometry $gd
        $loadedGeo = Load-MainWindowGeometry -Path $geoPath
        $rawAfter = Get-Content -LiteralPath $geoPath -Raw -Encoding UTF8 | ConvertFrom-Json
        $geoOk = ($gd.Width -eq 1425 -and $gd.Height -eq 684 -and $gd.WindowState -eq "Normal") -and `
                 ($gClamp.Width -eq 320 -and $gClamp.Height -eq 240) -and `
                 ($onOK -eq $true -and $offOK -eq $false) -and `
                 ($savedOk -eq $true) -and `
                 ($loadedGeo.Width -eq 1425 -and $loadedGeo.X -eq 120 -and $loadedGeo.WindowState -eq "Normal") -and `
                 ($rawAfter.Groups[0].ToolTitle -eq "keepme" -and $rawAfter.AutoStartWindow -eq $true)
        Remove-Item $geoPath -ErrorAction SilentlyContinue
    } catch { $notes += "geo_err" }
    if (-not $geoOk) { $notes += "geo" }
    # V1.0.81.32 第二批：配置校验 / 保存失败返回 / 导入预览
    $b2Ok = $false
    try {
        $good = @(
            @{ ToolTitle="A"; Enabled=$true; TargetExePath="C:\a.exe"; PollIntervalSeconds=60; AlertOnRestart=$true; RestartAlertThreshold=3 },
            @{ ToolTitle="B"; Enabled=$true; TargetExePath="C:\b.exe"; PollIntervalSeconds=30; AlertOnRestart=$false; RestartAlertThreshold=0 }
        )
        $dup = @(
            @{ ToolTitle="A"; Enabled=$true; TargetExePath="C:\a.exe"; PollIntervalSeconds=60; AlertOnRestart=$false; RestartAlertThreshold=1 },
            @{ ToolTitle="A"; Enabled=$true; TargetExePath="C:\b.exe"; PollIntervalSeconds=60; AlertOnRestart=$false; RestartAlertThreshold=1 }
        )
        $bad = @(
            @{ ToolTitle="C"; Enabled=$true; TargetExePath=""; PollIntervalSeconds=0; AlertOnRestart=$true; RestartAlertThreshold=0 },
            @{ ToolTitle="D"; Enabled=$false; TargetExePath=""; PollIntervalSeconds=0; AlertOnRestart=$false; RestartAlertThreshold=0 }
        )
        $okIssues = @(Test-GroupConfigIssues -Groups $good)   # 期望 0（预警关闭组阈值0不拦）
        $dupIssues = @(Test-GroupConfigIssues -Groups $dup)   # 期望 1（重名）
        $badIssues = @(Test-GroupConfigIssues -Groups $bad)   # 期望 3（启用组路径/间隔/阈值），停用组不报
        # 导入预览：合法文件 + 不存在文件
        $pvPath = Join-Path $env:TEMP ("pm_pv_" + [guid]::NewGuid().ToString("N") + ".json")
        [System.IO.File]::WriteAllText($pvPath, '{"AppTitle":"PV测试","Groups":[{"ToolTitle":"g1"},{"ToolTitle":"g2"},{"ToolTitle":"g3"}]}', (New-Object System.Text.UTF8Encoding($true)))
        $pv = Get-ConfigPreview -Path $pvPath
        $pvBad = Get-ConfigPreview -Path (Join-Path $env:TEMP "no_such_pm_cfg_8219.json")
        Remove-Item $pvPath -ErrorAction SilentlyContinue
        $b2Ok = ($okIssues.Count -eq 0) -and ($dupIssues.Count -eq 1) -and ($badIssues.Count -eq 3) -and `
                ($pv.Ok -eq $true -and $pv.Count -eq 3 -and $pv.AppTitle -eq "PV测试") -and `
                ($pvBad.Ok -eq $false)
    } catch { $notes += "b2err" }
    if (-not $b2Ok) { $notes += "b2" }
    # V1.0.81.32 第三批：实时状态列 / 日志查看器纯函数
    $b3Ok = $false
    try {
        $liveDt = New-Object System.Data.DataTable
        [void]$liveDt.Columns.Add("ToolTitle", [string])
        [void]$liveDt.Columns.Add("LiveStatus", [string])
        [void]$liveDt.Columns.Add("LivePid", [string])
        [void]$liveDt.Columns.Add("LiveMem", [string])
        $r1 = $liveDt.NewRow(); $r1.ToolTitle="g1"; $liveDt.Rows.Add($r1)
        $r2 = $liveDt.NewRow(); $r2.ToolTitle="g2"; $liveDt.Rows.Add($r2)
        $snap = @(
            [PSCustomObject]@{ 名称="g1"; 状态="运行中"; PID="1234"; 内存MB="88.5" },
            [PSCustomObject]@{ 名称="g2"; 状态="未运行"; PID=""; 内存MB="" }
        )
        $chg = Update-LiveStatusColumns -DataTable $liveDt -Snapshot $snap
        $liveOk = ($chg -eq $true -and $liveDt.Rows[0]["LiveStatus"] -eq "运行中" -and $liveDt.Rows[0]["LivePid"] -eq "1234" -and $liveDt.Rows[0]["LiveMem"] -eq "88.5" -and $liveDt.Rows[1]["LiveStatus"] -eq "未运行")
        # 日志纯函数：建临时日志目录
        $logDir = Join-Path $env:TEMP ("pm_logs_" + [guid]::NewGuid().ToString("N"))
        New-Item -ItemType Directory -Path $logDir -Force | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $logDir "2026-12-20.log"), "line A`n重启目标 X`nline C`n", (New-Object System.Text.UTF8Encoding($false)))
        $lf = @(Get-LogFileList -Dir $logDir)
        $tail = @(Get-LogTail -Path (Join-Path $logDir "2026-12-20.log") -MaxLines 10 -Keyword "重启")
        $miss = @(Get-LogTail -Path (Join-Path $logDir "2026-12-20.log") -MaxLines 10 -Keyword "ZZZ不存在")
        Remove-Item $logDir -Recurse -Force -ErrorAction SilentlyContinue
        $b3Ok = ($liveOk -eq $true) -and ($lf.Count -eq 1) -and ($tail.Count -eq 1 -and $tail[0] -match "重启") -and ($miss.Count -eq 1 -and $miss[0] -eq "(无匹配行)")
    } catch { $notes += "b3err" }
    if (-not $b3Ok) { $notes += "b3" }
    # V1.0.81.32：按组去重计数 + 多进程 PID 逗号分隔
    $b4Ok = $false
    try {
        $b4Dt = New-Object System.Data.DataTable
        [void]$b4Dt.Columns.Add("ToolTitle", [string])
        [void]$b4Dt.Columns.Add("LiveStatus", [string])
        [void]$b4Dt.Columns.Add("LivePid", [string])
        [void]$b4Dt.Columns.Add("LiveMem", [string])
        $b4r = $b4Dt.NewRow(); $b4r.ToolTitle="svc"; $b4Dt.Rows.Add($b4r)
        $b4r2 = $b4Dt.NewRow(); $b4r2.ToolTitle="other"; $b4Dt.Rows.Add($b4r2)
        # 同组 3 个实例(含重复PID应去重) + 另一组运行中
        $b4Snap = @(
            [PSCustomObject]@{ 名称="svc"; 状态="运行中"; PID="1111"; 内存MB="10.0" },
            [PSCustomObject]@{ 名称="svc"; 状态="运行中"; PID="2222"; 内存MB="20.0" },
            [PSCustomObject]@{ 名称="svc"; 状态="运行中"; PID="2222"; 内存MB="20.0" },
            [PSCustomObject]@{ 名称="other"; 状态="运行中"; PID="3333"; 内存MB="30.0" }
        )
        $b4GroupCount = Get-RunningGroupCount -Snapshot $b4Snap
        [void](Update-LiveStatusColumns -DataTable $b4Dt -Snapshot $b4Snap)
        $b4Pid = [string]$b4Dt.Rows[0]["LivePid"]
        $b4Ok = ($b4GroupCount -eq 2) -and ($b4Pid -eq "1111,2222") -and ([string]$b4Dt.Rows[1]["LivePid"] -eq "3333")
    } catch { $notes += "b4err" }
    if (-not $b4Ok) { $notes += "b4" }
    $ok = $v1810Ok -and $hintOk -and $singleTaskOk -and $unsavedOk -and $delNameOk -and $jsonRtOk -and ($loaded.Count -eq 2) -and ($loaded[0].ToolTitle -eq "测试A") -and ([int]$loaded[1].PollIntervalSeconds -eq 20) -and ($appTitleRt -eq "我的测试监控") -and $stateRt -and $stateBak -and $bakClean -and $rt -and $findTest -and $dbNullTest -and $nameOk -and $emailCfg -and $alertFlag -and $thrFlag -and $memFlag -and $autoStartFlag -and $schedRt -and $autoStartCfg -and $stopCleared -and $toggleSafe -and $monitorSafe -and $updateSafe -and $rcRefreshOk -and $geoOk -and $b2Ok -and $b3Ok -and $b4Ok
    Remove-Item $tmpCfg -ErrorAction SilentlyContinue
    Remove-Item $tmpState -ErrorAction SilentlyContinue
    $result = if ($ok) { "SELFTEST_OK groups=$($loaded.Count) apptitle=$appTitleRt state=ok io=ok find=ok dbnull=ok exportname=ok emailcfg=ok alertflag=ok thrflag=ok autostartcfg=ok stopcleared=ok toggle=ok monitor=ok update=ok delfold=ok unsaved=ok single=ok hint=ok redact=ok avatar=$avatarStatus" } else { "SELFTEST_FAIL notes=" + ($notes -join ",") }
    # -NoConsole 下子进程 stdout 无法被父级捕获，同时写入结果文件便于自动化校验
    $result | Out-File -FilePath (Join-Path $BaseDir "__selftest_result.txt") -Encoding utf8
    Write-Output $result
    exit 0
}

# ----------------------------- GUI -----------------------------
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# 用于在保留最小化/最大化按钮的同时，禁用系统菜单里的「关闭」项（WinForms 原生不支持只隐藏关闭按钮）
Add-Type @"
using System;
using System.Runtime.InteropServices;
public class SysMenu {
    [DllImport("user32.dll")] public static extern IntPtr GetSystemMenu(IntPtr hWnd, bool bRevert);
    [DllImport("user32.dll")] public static extern bool RemoveMenu(IntPtr hMenu, uint uPosition, uint uFlags);
    [DllImport("user32.dll")] public static extern bool DrawMenuBar(IntPtr hWnd);
}
"@
$SC_CLOSE = 0xF060
$MF_BYCOMMAND = 0x00000000

# 表格数据源
$dt = New-Object System.Data.DataTable
[void]$dt.Columns.Add("Enabled",             [bool])
[void]$dt.Columns.Add("ToolTitle",           [string])
[void]$dt.Columns.Add("TargetExePath",       [string])
[void]$dt.Columns.Add("Arguments",           [string])
[void]$dt.Columns.Add("PollIntervalSeconds", [int])
[void]$dt.Columns.Add("ProcessNameMatch",    [string])
[void]$dt.Columns.Add("RunHidden",           [bool])
[void]$dt.Columns.Add("AlertOnRestart",      [bool])
[void]$dt.Columns.Add("AlertThreshold",      [int])
[void]$dt.Columns.Add("ScheduledRestartEnabled", [bool])
[void]$dt.Columns.Add("AutoStart", [bool])
[void]$dt.Columns.Add("MemoryLimitMB", [int])
[void]$dt.Columns.Add("MemoryAction", [string])
[void]$dt.Columns.Add("RestartCount",        [int])
# V1.0.81.32 实时状态列（只读，不进配置：Get-GroupsFromTable 按白名单取字段）
[void]$dt.Columns.Add("LiveStatus",         [string])
[void]$dt.Columns.Add("LivePid",            [string])
[void]$dt.Columns.Add("LiveMem",            [string])
[void]$dt.Columns.Add("ShowPopup",          [bool])
[void]$dt.Columns.Add("AlertOnDisappear",   [bool])   # V1.0.55 仅监控组进程消失时发邮件
[void]$dt.Columns.Add("ShowDisappearPopup", [bool])   # V1.0.55 仅监控组进程消失时弹窗

# 用现有 config.json 预填
$groups = Load-ConfigGroups -Path $ConfigFile
$restartState = Load-State -Groups $groups
if ($groups.Count -eq 0) {
    # 给一个空示例行，方便上手
    $r = $dt.NewRow(); $r.ToolTitle="新监控组"; $r.Enabled=$true; $r.TargetExePath=""; $r.Arguments=""; $r.PollIntervalSeconds=60; $r.ProcessNameMatch=""; $r.RunHidden=$false; $r.AlertOnRestart=$false; $r.AlertThreshold=1; $r.ScheduledRestartEnabled=$false; $r.AutoStart=$true; $r.MemoryLimitMB=0; $r.MemoryAction="无"; $r.RestartCount=0; $r.ShowPopup=$false; $r.AlertOnDisappear=$true; $r.ShowDisappearPopup=$false
    $dt.Rows.Add($r)
} else {
    $idx = 0
    foreach ($g in $groups) {
        $r = $dt.NewRow()
        $r.ToolTitle           = [string]$g.ToolTitle
        $r.Enabled             = if ($g.ContainsKey('Enabled')) { [bool]$g.Enabled } else { $true }
        $r.TargetExePath       = [string]$g.TargetExePath
        $r.Arguments           = [string]$g.Arguments
        $r.PollIntervalSeconds = [int]$(if ($g.PollIntervalSeconds) { $g.PollIntervalSeconds } else { 60 })
        $r.ProcessNameMatch    = [string]$g.ProcessNameMatch
        $r.RunHidden           = [bool]$g.RunHidden
        $r.AlertOnRestart      = [bool]$g.AlertOnRestart
        $r.AlertThreshold      = [int]$(if ($g.RestartAlertThreshold) { $g.RestartAlertThreshold } else { 1 })
        $r.ScheduledRestartEnabled = if ($g.ContainsKey('ScheduledRestartEnabled')) { [bool]$g.ScheduledRestartEnabled } else { $false }
        $r.AutoStart = if ($g.ContainsKey('AutoStart')) { [bool]$g.AutoStart } else { $true }
        $r.MemoryLimitMB = [int]$(if ($g.ContainsKey('MemoryLimitMB') -and $null -ne $g.MemoryLimitMB) { $g.MemoryLimitMB } else { 0 })
        $r.MemoryAction  = if ($g.ContainsKey('MemoryAction') -and $script:MemActionRev.ContainsKey([string]$g.MemoryAction)) { $script:MemActionRev[[string]$g.MemoryAction] } else { "无" }
        $r.ShowPopup     = if ($g.ContainsKey('ShowPopup')) { [bool]$g.ShowPopup } else { $false }
        $r.AlertOnDisappear   = if ($g.ContainsKey('AlertOnDisappear')) { [bool]$g.AlertOnDisappear } else { $true }
        $r.ShowDisappearPopup = if ($g.ContainsKey('ShowDisappearPopup')) { [bool]$g.ShowDisappearPopup } else { $false }
        $key = Get-GroupKey -Group $g -Index $idx
        $r.RestartCount        = [int]$(if ($restartState.ContainsKey($key)) { $restartState[$key] } else { 0 })
        $dt.Rows.Add($r)
        $idx++
    }
}
# V1.0.81.32：以当前表格内容初始化"已保存基准指纹"——界面刚打开时表格=磁盘配置，不该提醒
try { $script:SavedConfigFingerprint = Get-ConfigFingerprint -Groups (Get-GroupsFromTable) } catch { $script:SavedConfigFingerprint = "" }
# V1.0.81.32：全局配置基准指纹一并初始化
try { $script:SavedGlobalFingerprint = Get-GlobalFingerprint -Config (Get-CurrentGlobalConfig) } catch { $script:SavedGlobalFingerprint = "" }

# 保存当前表格 -> config.json
function Get-GroupsFromTable {
    # V1.0.51.3：先提交 DataGridView 当前单元格未完成的编辑——ComboBox 下拉选完直接点「保存配置」时，
    # 编辑可能未提交到 DataTable，会保存到旧值（曾导致「发邮件」实际写成了「邮件+终止」而误杀进程）。
    # EndEdit 仅在存在编辑模式时执行；$dgv 未初始化（SelfTest/纯函数环境）时短路跳过。
    try { if ($dgv -and $dgv.IsCurrentCellInEditMode) { [void]$dgv.EndEdit() } } catch { }
    $gs = @()
    for ($i = 0; $i -lt $dt.Rows.Count; $i++) {
        $row = $dt.Rows[$i]
        # DataTable 空单元格为 DBNull，统一转成字符串避免后续调用 .Trim() 等方法报错
        $asStr = {
            param($v)
            if ($v -is [DBNull]) { return "" }
            return [string]$v
        }
        $asBool = {
            param($v)
            if ($v -is [DBNull]) { return $false }
            return [bool]$v
        }
        $asInt = {
            param($v)
            if ($v -is [DBNull]) { return 30 }
            try { return [int]$v } catch { return 30 }
        }
        $asThr = {
            param($v)
            if ($v -is [DBNull]) { return 1 }
            try { $x = [int]$v; if (-not $x -or $x -lt 1) { return 1 }; return $x } catch { return 1 }
        }
        $asMemLimit = {
            param($v)
            if ($v -is [DBNull]) { return 0 }
            try { return [math]::Max(0, [int]$v) } catch { return 0 }
        }
        $asMemAction = {
            param($v)
            if ($v -is [DBNull] -or -not $v) { return "None" }
            $s = [string]$v
            if ($script:MemActionMap.ContainsKey($s)) { return $script:MemActionMap[$s] }
            return $s
        }
        $g = @{
            ToolTitle           = & $asStr $row["ToolTitle"]
            TargetExePath       = & $asStr $row["TargetExePath"]
            Arguments           = & $asStr $row["Arguments"]
            PollIntervalSeconds = & $asInt $row["PollIntervalSeconds"]
            ProcessNameMatch    = & $asStr $row["ProcessNameMatch"]
            RunHidden           = & $asBool $row["RunHidden"]
            AlertOnRestart      = & $asBool $row["AlertOnRestart"]
            RestartAlertThreshold = & $asThr $row["AlertThreshold"]
            ScheduledRestartEnabled = & $asBool $row["ScheduledRestartEnabled"]
            AutoStart           = if ($row["AutoStart"] -is [DBNull]) { $true } else { [bool]$row["AutoStart"] }
            MemoryLimitMB       = & $asMemLimit $row["MemoryLimitMB"]
            MemoryAction        = & $asMemAction $row["MemoryAction"]
            Enabled             = if ($row["Enabled"] -is [DBNull]) { $true } else { [bool]$row["Enabled"] }
            ShowPopup           = & $asBool $row["ShowPopup"]
            AlertOnDisappear    = & $asBool $row["AlertOnDisappear"]
            ShowDisappearPopup  = & $asBool $row["ShowDisappearPopup"]
        }
        # V1.0.74.0：附加组级文件检测配置（来自设置对话框第 8 页；不在 DataTable 列里）
        $fwKey = [string]$g.ToolTitle
        if ($script:FileWatchGroupCfg.ContainsKey($fwKey)) {
            foreach ($kv in $script:FileWatchGroupCfg[$fwKey].Keys) { $g[$kv] = $script:FileWatchGroupCfg[$fwKey][$kv] }
        } else {
            $g.FileWatchEnabled = $false; $g.FileWatchPath = ""; $g.FileWatchPaths = @(); $g.FileWatchMethod = "MTimeSize"
            $g.FileWatchInterval = 0; $g.FileWatchUseGlobalWindow = $true; $g.FileWatchCooldownMin = 10; $g.FileWatchStaleNotify = $false; $g.FileWatchChangeNotify = $false
        }
        $gs += $g
    }
    return $gs
}

# 导出当前表格（含 AppTitle）到任意 JSON 文件
function Export-ConfigFile {
    param([string]$Path)
    $gs = Get-GroupsFromTable
    $appTitleText = if ($script:AppTitle) { $script:AppTitle.Trim() } else { "ProcessMonitor" }
    # V1.0.81.32：导出文件不携带明文 SMTP 密码/账号
    Save-ConfigGroups -Path $Path -Groups $gs -AppTitle $appTitleText -RedactSecrets
}

# 从外部 JSON 文件导入监控组到表格（覆盖当前内容）
function Import-ConfigFile {
    param([string]$Path)
    # V1.0.81.32：先记住本地密码——脱敏导出的文件密码为空，导入时不该清掉本机已有凭据
    $localPwdBeforeImport = ""
    if ($script:EmailConfig -and $script:EmailConfig.ContainsKey('Password')) { $localPwdBeforeImport = [string]$script:EmailConfig.Password }
    # 导入前先重置邮件配置为默认，确保被导入文件未含 Email 块时不会残留上次的配置
    $script:EmailConfig = @{} + $EmailDefault
    # 同样重置全局定时重启为默认，避免被导入文件未含 ScheduledRestart 块时残留上次配置
    $script:ScheduledRestart = @{} + $ScheduledRestartDefault
    # 同样重置本机标识为默认，避免被导入文件未含该字段时残留上次配置
    $script:ServerName = ""
    $script:AppendServerNameToEmail = $true
    # V1.0.63 同样重置每日报告为默认，避免被导入文件未含 DailyReport 块时残留上次配置
    $script:DailyReport = @{} + $DailyReportDefault
    $loaded = Load-ConfigGroups -Path $Path
    # V1.0.81.32：导入文件密码为空时保留本地值（脱敏导出可安全回导）
    if ($script:EmailConfig.ContainsKey('Password')) {
        $script:EmailConfig.Password = Merge-ImportedPassword -ImportedPassword ([string]$script:EmailConfig.Password) -LocalPassword $localPwdBeforeImport
    }
    $dt.Rows.Clear()
    if ($loaded.Count -eq 0) {
        $r = $dt.NewRow()
        $r.ToolTitle="新监控组";         $r.Enabled=$true; $r.TargetExePath=""; $r.Arguments=""; $r.PollIntervalSeconds=60
        $r.ProcessNameMatch=""; $r.RunHidden=$false; $r.AlertOnRestart=$false; $r.AlertThreshold=1; $r.ScheduledRestartEnabled=$false; $r.AutoStart=$true; $r.MemoryLimitMB=0; $r.MemoryAction="无"; $r.RestartCount=0; $r.ShowPopup=$false; $r.AlertOnDisappear=$true; $r.ShowDisappearPopup=$false
        $dt.Rows.Add($r)
    } else {
        $idx = 0
        $restartState = Load-State -Groups $loaded
        foreach ($g in $loaded) {
            $r = $dt.NewRow()
            $r.ToolTitle           = [string]$g.ToolTitle
            $r.Enabled             = if ($g.ContainsKey('Enabled')) { [bool]$g.Enabled } else { $true }
            $r.TargetExePath       = [string]$g.TargetExePath
            $r.Arguments           = [string]$g.Arguments
            $r.PollIntervalSeconds = [int]$(if ($g.PollIntervalSeconds) { $g.PollIntervalSeconds } else { 60 })
            $r.ProcessNameMatch    = [string]$g.ProcessNameMatch
            $r.RunHidden           = [bool]$g.RunHidden
            $r.AlertOnRestart      = [bool]$g.AlertOnRestart
            $r.AlertThreshold      = [int]$(if ($g.RestartAlertThreshold) { $g.RestartAlertThreshold } else { 1 })
            $r.ScheduledRestartEnabled = if ($g.ContainsKey('ScheduledRestartEnabled')) { [bool]$g.ScheduledRestartEnabled } else { $false }
            $r.AutoStart = if ($g.ContainsKey('AutoStart')) { [bool]$g.AutoStart } else { $true }
            $r.MemoryLimitMB = [int]$(if ($g.ContainsKey('MemoryLimitMB') -and $null -ne $g.MemoryLimitMB) { $g.MemoryLimitMB } else { 0 })
            $r.MemoryAction  = if ($g.ContainsKey('MemoryAction') -and $script:MemActionRev.ContainsKey([string]$g.MemoryAction)) { $script:MemActionRev[[string]$g.MemoryAction] } else { "无" }
            $key = Get-GroupKey -Group $g -Index $idx
            $r.RestartCount        = [int]$(if ($restartState.ContainsKey($key)) { $restartState[$key] } else { 0 })
            $r.AlertOnDisappear   = if ($g.ContainsKey('AlertOnDisappear')) { [bool]$g.AlertOnDisappear } else { $true }
            $r.ShowDisappearPopup = if ($g.ContainsKey('ShowDisappearPopup')) { [bool]$g.ShowDisappearPopup } else { $false }
            $dt.Rows.Add($r)
            $idx++
        }
    }
    if ($script:lblAppTitleValue) { $script:lblAppTitleValue.Text = $script:AppTitle }
    # 导入后立即写入 config.json，使导入的配置无需再点“保存配置”即可生效（监控主程序从 config.json 读取）。
    # 仅序列化当前表格内容（Groups/AppTitle/Email），自动启动偏好 AutoStartWindow 保留本机本地值。
    # V1.0.81.32：导入写盘失败不再静默——抛异常交由导入按钮的 catch 显示错误
    $importSaved = $false
    try { $importSaved = [bool](Save-ConfigGroups -Path $ConfigFile -Groups $loaded -AppTitle $script:AppTitle -IncludeAutoStart) } catch { $importSaved = $false }
    if (-not $importSaved) { throw "导入的配置已载入表格，但写入 config/config.json 失败（磁盘/权限），请检查后重试。" }
    # V1.0.81.32：导入已落盘，刷新双基准——否则导入后立即退出会误弹"未保存"（上轮 B2 残留）。
    try { $script:SavedConfigFingerprint = Get-ConfigFingerprint -Groups (Get-GroupsFromTable) } catch { }
    try { $script:SavedGlobalFingerprint = Get-GlobalFingerprint -Config (Get-CurrentGlobalConfig) } catch { }
}

# 关闭所有已启动的监控目标程序，并停止监控进程本身（防止被重新拉起）
function Stop-MonitoredPrograms {
    param([switch]$NoSyncButton, [switch]$SkipTargets)
    $groups = Get-GroupsFromTable
    $killed = 0
    # 单次枚举全机进程（仅取廉价属性，不取 CommandLine——WS2016 上 CommandLine 全机枚举极慢/不可靠）
    $wmiAll = @(Get-CimInstance -ClassName Win32_Process -Property Name, ProcessId, ExecutablePath, ParentProcessId -ErrorAction SilentlyContinue)
    $wmiById = @{}; foreach ($w in $wmiAll) { if ($w.ProcessId) { $wmiById[$w.ProcessId] = $w } }
    # 读取看门狗记录的"已拉起 PID"集合（config/monitor.launched.json），这是"看门狗自己拉起过"的权威清单
    $launchedFile = Join-Path $ConfigDir "monitor.launched.json"
    $launchedMap = @{}
    if (Test-Path $launchedFile) {
        try {
            $o = Get-Content -Path $launchedFile -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($o -and $o.PSObject.Properties) {
                foreach ($prop in $o.PSObject.Properties) {
                    $vals = @()
                    foreach ($v in $prop.Value) { if ($v -match '^\d+$') { $vals += [int]$v } }
                    if ($vals.Count -gt 0) { $launchedMap[$prop.Name] = $vals }
                }
            }
        } catch { $launchedMap = @{} }
    }
    # 收集待关闭 PID：
    #  - 以看门狗已拉起记录(权威)为主——即使脚本宿主进程已退出或 WS2016 读不到 CommandLine，也能稳定关闭；
    #  - 仅当本组无权威 PID 记录时，才用 Find-TargetProcesses 兜底匹配（不取 CommandLine，脚本类可能匹配不到，属可接受边界）。
    # 最终对集合做"进程树整体终止"，脚本类目标下真实程序(宿主子进程)一并被关，避免遗留遗孤。
    # V1.0.53：受 StopOwnedOnExit 开关控制；且【仅】关闭本程序看门狗拉起过的进程（AutoStart=true）。
    # 外部拉起进程（AutoStart=false，仅监控）恒不终止——即便无 launched 记录也绝不回退到全量匹配杀外部程序。
    if ($script:StopOwnedOnExit) {
        if ($SkipTargets) {
            # V1.0.54.9：主程序已优雅退出，其 finally 的 Stop-OwnedTargetsOnExit 已关闭目标程序，
            # GUI 不再重复执行 Stop-ProcessTree（避免冗余的全量 WMI 枚举，消除"停止(窗口)"卡顿）。
            $killed = 0
            try { Write-Log -Message "监控已优雅退出，目标程序由主程序退出清理负责关闭（GUI 跳过重复清理）" -Level INFO } catch { }
        } else {
        $rootPids = [System.Collections.Generic.List[int]]::new()
        foreach ($g in $groups) {
            # 注意：此处【不】按 Enabled 过滤。Enabled 仅用于看门狗循环/定时重启的"自动管理"判定；
            # 「停止(窗口)」「关闭程序」是显式关停动作，应关闭全部已启动的监控目标程序（含已停用组），
            # 否则会出现"组被停用后其程序关不掉"的回归（V1.0.42 已知问题修复）。
            if (-not $g.TargetExePath) { continue }
            # V1.0.53：外部拉起（仅监控）进程不参与关闭，避免误杀用户自管程序
            if ($g.AutoStart -ne $true) { continue }
            $lkey = Get-LaunchedStateKey -Group $g
            $haveAuth = $false
            if ($launchedMap.ContainsKey($lkey)) {
                foreach ($lp in $launchedMap[$lkey]) { if ($lp -match '^\d+$' -and $lp -gt 0) { [void]$rootPids.Add([int]$lp); $haveAuth = $true } }
            }
            if (-not $haveAuth) {
                try {
                    $procs = Find-TargetProcesses -Group $g -wmiAll $wmiAll -wmiById $wmiById
                    foreach ($p in $procs) { if ($p.Id -gt 0) { [void]$rootPids.Add($p.Id) } }
                } catch { }
            }
            # V1.0.65.10 兜底加固：若上述仍未收集到任何 PID（如受限 WMI 属性快照返回空/异常导致名称匹配失手），
            # 直接按「路径/名称」全量枚举终止（与监控退出清理 5b 同逻辑），确保残留目标不被遗漏。
            if ($rootPids.Count -eq 0) {
                try {
                    $procs = Get-TargetProcesses -Group $g
                    foreach ($p in $procs) { if ($p.Id -gt 0) { [void]$rootPids.Add($p.Id) } }
                } catch { }
            }
        }
        $killed = Stop-ProcessTree -RootPids $rootPids
        if ($killed -gt 0) {
            Write-Log -Message ("关闭目标程序：已终止 {0} 个进程（PID: {1}）" -f $killed, ([string]::Join(',', $rootPids)))
        }
        }
    } else {
        $killed = 0
        try { Write-Log -Message "StopOwnedOnExit=false：保留已启动的监控目标程序（不终止）" -Level INFO } catch { }
    }
    # 终止监控主程序自身（仅在未通过 WaitForExit 优雅退出时兜底）
    # V1.0.53.1：避免在 finally 清理期间再次 Terminate，导致窗口直接消失（看起来像异常退出）。
    $shouldStopMonitor = $true
    if ($script:MonitorProcess) {
        try { if ($script:MonitorProcess.HasExited) { $shouldStopMonitor = $false } } catch { }
    }
    if ($shouldStopMonitor) {
        try {
            $monitorPath = Join-Path $BaseDir "ProcessMonitor.exe"
            $monProcs = @(Get-CimInstance -ClassName Win32_Process -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -eq 'ProcessMonitor.exe' -and $_.ExecutablePath -eq $monitorPath })
            foreach ($mp in $monProcs) {
                try { $mp | Invoke-CimMethod -MethodName Terminate -ErrorAction SilentlyContinue } catch { }
            }
        } catch { }
    }
    # 若存在由本工具启动的窗口版进程引用，一并清理
    if ($script:MonitorProcess -and -not $script:MonitorProcess.HasExited) {
        try { $script:MonitorProcess.Kill() } catch { }
    }
    $script:MonitorProcess = $null
    # 创建停止文件作为兜底，防止被计划任务/外部再次拉起后立刻重启目标
    try { New-Item -Path (Join-Path $BaseDir "monitor.stop") -ItemType File -Force | Out-Null } catch { }
    if (-not $NoSyncButton) { Sync-LaunchCButton }
    return $killed
}

function Save-Current {
    param([switch]$Silent)
    $gs = Get-GroupsFromTable
    if ($gs.Count -eq 0) { [System.Windows.Forms.MessageBox]::Show("没有任何监控组，未保存。", "提示"); return $false }
    # V1.0.81.32：整表校验——路径/重名/间隔/阈值，一次列出全部问题
    $issues = @(Test-GroupConfigIssues -Groups $gs)
    if ($issues.Count -gt 0) {
        $msg = "配置校验未通过，请修正后再保存：`n`n" + ($issues -join "`n")
        [System.Windows.Forms.MessageBox]::Show($msg, "校验失败", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning)
        return $false
    }
    $appTitleText = if ($script:AppTitle) { $script:AppTitle.Trim() } else { "ProcessMonitor" }
    # V1.0.81.32：检查写盘结果，失败时不刷新指纹、不弹"保存成功"
    $saved = $false
    try { $saved = [bool](Save-ConfigGroups -Path $ConfigFile -Groups $gs -AppTitle $appTitleText -IncludeAutoStart) } catch { $saved = $false }
    if (-not $saved) {
        [System.Windows.Forms.MessageBox]::Show("保存失败：无法写入 config/config.json。`n`n请检查磁盘空间、文件权限与路径是否正确。已备份的旧配置在 config.json.bak。", "保存失败", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error)
        return $false
    }
    # V1.0.81.32：保存成功后刷新"已保存配置指纹"，作为关窗未保存提醒的基准
    $script:SavedConfigFingerprint = Get-ConfigFingerprint -Groups $gs
    # V1.0.81.32：全局配置基准同步刷新
    try { $script:SavedGlobalFingerprint = Get-GlobalFingerprint -Config (Get-CurrentGlobalConfig) } catch { }
    # -Silent：由「启动」类按钮调用，仅持久化配置，不弹"保存成功"提示（避免点击启动即弹窗）
    if (-not $Silent) { [System.Windows.Forms.MessageBox]::Show("已保存 $($gs.Count) 组到 config/config.json", "保存成功") }
    return $true
}

# 将 SMTP 异常转为面向用户的中文提示
function Get-FriendlySmtpError {
    param([string]$Raw)
    if (-not $Raw) { return "发送失败：未知错误" }
    $msg = $Raw
    if ($msg -match 'authentication is required|Mailbox name not allowed|5\.7\.0|5\.7\.1|cannot be relayed|Username and password not accepted') {
        return ("SMTP 服务器要求身份验证：$msg`n`n排查建议：`n" +
                "1) 用户名必须是完整邮箱地址（如 138xxxx@139.com）；`n" +
                "2) 授权码应填邮箱的「授权码」，不是网页登录密码；`n" +
                "3) 发件人(From)建议与登录邮箱一致；`n" +
                "4) 国内邮箱(139/163/QQ)通常需勾选「使用SSL/TLS」并用端口 465/587。")
    }
    if ($msg -match '操作已超时') {
        return ("SMTP 发送超时（15 秒）：$msg`n`n排查建议：`n" +
                "1) 端口 465 不用勾选 STARTTLS，本程序已自动使用隐式 SSL；端口 25/587 需勾选「使用SSL/TLS」；`n" +
                "2) 若提示证书名称不匹配/自签名，勾选「忽略证书校验」；`n" +
                "3) 确认 SMTP 服务器地址与端口正确、网络可达。")
    }
    if ($msg -match 'SSL|TLS|secure channel|trust relationship|RemoteCertificate') {
        return ("SMTP 连接的安全通道建立失败：$msg`n`n排查建议：证书名称不匹配或自签名时勾选「忽略证书校验」，并使用对应端口(465 或 587)。")
    }
    if ($msg -match 'unable to connect|no such host|timed out|连接尝试失败|refused') {
        return ("无法连接 SMTP 服务器：$msg`n`n排查建议：请检查 SMTP 服务器地址、端口、网络连通性与防火墙/杀毒软件是否拦截。")
    }
    return "发送失败：$msg"
}

# V1.0.81.0 GUI 侧统一发信函数（与 ProcessMonitor.ps1 同源，支持 465 隐式 SSL / 忽略证书 / 15 秒超时）
function Invoke-SmtpSend {
    param(
        [string]$From, [string[]]$To, [string]$Subject, [string]$Body,
        [string]$SmtpServer, [int]$Port, $Encoding, [bool]$UseSsl = $true,
        $Credential, $Attachments = @(), [bool]$IgnoreCertErrors = $false
    )
    $timeoutMs = 15000
    $ignoreCert = $false
    $ignoreCert = $IgnoreCertErrors
    if (-not $ignoreCert) { if ($script:EmailConfig -and $script:EmailConfig.ContainsKey('IgnoreCertErrors')) { $ignoreCert = [bool]$script:EmailConfig.IgnoreCertErrors } }
    $certCb = if ($ignoreCert) { [System.Net.Security.RemoteCertificateValidationCallback]{ param($s,$c,$ch,$e) return $true } } else { $null }
    $userName = ""; $password = ""
    if ($Credential) {
        $userName = [string]$Credential.UserName
        try { $password = [System.Net.NetworkCredential]::new('', $Credential.Password).Password } catch { $password = "" }
    }
    $toList = @($To | Where-Object { $_ })

    # ---- 465 隐式 SSL：手写 SMTP 对话 ----
    if ($Port -eq 465) {
        $client = $null; $ssl = $null; $reader = $null; $writer = $null
        try {
            $client = New-Object System.Net.Sockets.TcpClient
            $iar = $client.BeginConnect($SmtpServer, $Port, $null, $null)
            if (-not $iar.AsyncWaitHandle.WaitOne($timeoutMs)) { throw "连接 SMTP 服务器超时（$($timeoutMs/1000) 秒）" }
            $client.EndConnect($iar)
            $ssl = New-Object System.Net.Security.SslStream($client.GetStream(), $false, $certCb)
            $ssl.AuthenticateAsClient($SmtpServer)
            $reader = New-Object System.IO.StreamReader($ssl)
            $writer = New-Object System.IO.StreamWriter($ssl); $writer.AutoFlush = $true
            $banner = $reader.ReadLine()
            if (-not $banner -or -not $banner.StartsWith('220')) { throw "SMTP 横幅异常：$banner" }
            # EHLO
            $writer.WriteLine("EHLO localhost")
            $ehloOk = $false
            for ($i=0; $i -lt 20; $i++) {
                $line = $reader.ReadLine()
                if ($null -eq $line) { break }
                if ($line -match '^250 ') { $ehloOk = $true; break }
            }
            if (-not $ehloOk) { throw "SMTP EHLO 失败" }
            # AUTH LOGIN
            if ($userName) {
                $writer.WriteLine("AUTH LOGIN")
                $r = $reader.ReadLine()
                if ($r -notmatch '^334') { throw "SMTP 不支持 AUTH LOGIN：$r" }
                $writer.WriteLine([Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($userName)))
                $r = $reader.ReadLine()
                if ($r -notmatch '^334') { throw "SMTP 用户名被拒：$r" }
                $writer.WriteLine([Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($password)))
                $r = $reader.ReadLine()
                if ($r -notmatch '^235') { throw "SMTP 认证失败（检查授权码）：$r" }
            }
            # MAIL FROM / RCPT TO
            $writer.WriteLine("MAIL FROM:<$From>")
            $r = $reader.ReadLine(); if ($r -notmatch '^250') { throw "MAIL FROM 被拒：$r" }
            foreach ($t in $toList) {
                $writer.WriteLine("RCPT TO:<$t>")
                $r = $reader.ReadLine(); if ($r -notmatch '^(250|251)') { throw "RCPT TO 被拒（$t）：$r" }
            }
            $writer.WriteLine("DATA")
            $r = $reader.ReadLine(); if ($r -notmatch '^354') { throw "SMTP DATA 失败：$r" }
            # MIME 头：主题/发件人/收件人做 UTF-8 Base64 编码，正文 quoted-printable 简化为 UTF-8 Base64
            $subjB64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($Subject))
            $writer.WriteLine("From: =?UTF-8?B?$( [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($From)) )?= <$From>")
            $writer.WriteLine("To: " + (($toList | ForEach-Object { "<$_>" }) -join ", "))
            # V1.0.81.5：用 ${subjB64} 避免 $subjB64? 被当成变量名导致空主题
            $writer.WriteLine("Subject: =?UTF-8?B?${subjB64}?=")
            $writer.WriteLine("MIME-Version: 1.0")
            $writer.WriteLine("Content-Type: text/plain; charset=UTF-8")
            $writer.WriteLine("Content-Transfer-Encoding: base64")
            $writer.WriteLine("")
            $bodyB64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($Body))
            for ($i=0; $i -lt $bodyB64.Length; $i += 76) { $writer.WriteLine($bodyB64.Substring($i, [Math]::Min(76, $bodyB64.Length - $i))) }
            $writer.WriteLine(".")
            $r = $reader.ReadLine(); if ($r -notmatch '^250') { throw "邮件投递失败：$r" }
            $writer.WriteLine("QUIT")
            return $true
        } catch {
            throw $_
        } finally {
            if ($writer) { try { $writer.Dispose() } catch {} }
            if ($reader) { try { $reader.Dispose() } catch {} }
            if ($ssl) { try { $ssl.Dispose() } catch {} }
            if ($client) { try { $client.Close() } catch {} }
        }
    }

    # ---- 25/587 等端口：SmtpClient（STARTTLS），短超时 + 可选证书回调 ----
    $prevCb = $null
    try {
        if ($certCb) {
            $prevCb = [System.Net.ServicePointManager]::ServerCertificateValidationCallback
            [System.Net.ServicePointManager]::ServerCertificateValidationCallback = $certCb
        }
        $c = New-Object System.Net.Mail.SmtpClient($SmtpServer, $Port)
        try {
            $c.Timeout = $timeoutMs
            $c.EnableSsl = [bool]$UseSsl
            if ($Credential) { $c.Credentials = $Credential } else { $c.UseDefaultCredentials = $false }
            $msg = New-Object System.Net.Mail.MailMessage
            try {
                $msg.From = [System.Net.Mail.MailAddress]::new($From)
                foreach ($t in $toList) { [void]$msg.To.Add([System.Net.Mail.MailAddress]::new($t)) }
                $msg.Subject = $Subject; $msg.Body = $Body
                $msg.SubjectEncoding = [Text.Encoding]::UTF8; $msg.BodyEncoding = [Text.Encoding]::UTF8
                if ($Attachments) { foreach ($a in $Attachments) { if (Test-Path -LiteralPath $a) { [void]$msg.Attachments.Add([System.Net.Mail.Attachment]::new($a)) } } }
                $c.Send($msg)
                return $true
            } finally { if ($msg) { $msg.Dispose() } }
        } finally { if ($c) { $c.Dispose() } }
    } finally {
        if ($certCb) { [System.Net.ServicePointManager]::ServerCertificateValidationCallback = $prevCb }
    }
}

# 用当前邮件配置直接发送一封测试邮件（验证 SMTP 设置）
function Send-TestEmailMessage {
    param($Cfg)
    if (-not $Cfg.Enabled) { return "邮件预警未启用（请先勾选'启用'）" }
    if (-not $Cfg.SmtpServer -or -not $Cfg.From -or -not $Cfg.To) { return "缺少 SMTP服务器 / 发件人 / 收件人" }
    $subject = "$($Cfg.SubjectPrefix) 测试邮件"
    $body = "这是一封来自 ProcessMonitor 的测试预警邮件。`n时间: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
    $toArr = @($Cfg.To -split '[;,]' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    $params = @{
        From=$Cfg.From; To=$toArr; Subject=$subject; Body=$body
        SmtpServer=$Cfg.SmtpServer; Port=[int]$Cfg.Port; Encoding=[System.Text.Encoding]::UTF8
    }
    if ($Cfg.UseSsl) { $params.UseSsl = $true }
    if ($Cfg.UserName) {
        $sec = ConvertTo-SecureString ([string]$Cfg.Password) -AsPlainText -Force
        $params.Credential = New-Object System.Management.Automation.PSCredential($Cfg.UserName, $sec)
    }
    $params.IgnoreCertErrors = [bool]$Cfg.IgnoreCertErrors
    try { Invoke-SmtpSend @params; return "ok" } catch { return (Get-FriendlySmtpError -Raw $_) }
}

# V1.0.67 触发通知测试邮件：用当前「邮件预警」SMTP 发一封模拟触发通知，验证链路是否通畅
function Send-TriggerTestEmailMessage {
    param([string]$EventLabel, [string]$NotifyTo, [string]$NotifySubjectPrefix)
    $cfg = $script:EmailConfig
    if (-not $cfg.Enabled) { return "邮件预警未启用（请先勾选'启用'并填好 SMTP）" }
    if (-not $cfg.SmtpServer -or -not $cfg.From -or -not $cfg.To) { return "缺少 SMTP服务器 / 发件人 / 收件人" }
    $to = if ($NotifyTo) { $NotifyTo.Trim() } else { [string]$cfg.To }
    $prefix = if ($NotifySubjectPrefix) { $NotifySubjectPrefix.Trim() } else { [string]$cfg.SubjectPrefix }
    if (-not $prefix) { $prefix = "[进程监控预警]" }
    $ts = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    $subject = "$prefix [测试] $EventLabel · $ts"
    $body = "进程监控触发通知（测试邮件）`n`n触发类型: $EventLabel`n时间: $ts`n`n这是一封测试邮件，用于验证触发通知的 SMTP 链路是否正常。`n若收到说明配置可用。实际触发时本邮件会自动携带目标程序列表与执行结果。`n`n(本邮件由 ProcessMonitor 配置工具自动发送)"
    $toArr = @($to -split '[;,]' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    $params = @{ From=$cfg.From; To=$toArr; Subject=$subject; Body=$body; SmtpServer=$cfg.SmtpServer; Port=[int]$cfg.Port; Encoding=[System.Text.Encoding]::UTF8 }
    if ($cfg.UseSsl) { $params.UseSsl = $true }
    if ($cfg.UserName) { $sec = ConvertTo-SecureString ([string]$cfg.Password) -AsPlainText -Force; $params.Credential = New-Object System.Management.Automation.PSCredential($cfg.UserName, $sec) }
    $params.IgnoreCertErrors = [bool]$cfg.IgnoreCertErrors
    try { Invoke-SmtpSend @params; return "ok" } catch { return (Get-FriendlySmtpError -Raw $_) }
}

# V1.0.69 手动重启(窗口) 完成后通知邮件：复用「邮件预警」SMTP，发真实触发邮件（非测试）
function Send-ManualRestartNotifyEmail {
    param([string]$EventLabel, [string]$Summary, [string]$DetailLines, [string]$NotifyTo, [string]$NotifySubjectPrefix)
    $cfg = $script:EmailConfig
    if (-not $cfg.Enabled) { return "邮件预警未启用（请先勾选'启用'并填好 SMTP）" }
    if (-not $cfg.SmtpServer -or -not $cfg.From -or -not $cfg.To) { return "缺少 SMTP服务器 / 发件人 / 收件人" }
    $to = if ($NotifyTo) { $NotifyTo.Trim() } else { [string]$cfg.To }
    $prefix = if ($NotifySubjectPrefix) { $NotifySubjectPrefix.Trim() } else { [string]$cfg.SubjectPrefix }
    if (-not $prefix) { $prefix = "[进程监控预警]" }
    $ts = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    $subject = "$prefix $EventLabel · $ts"
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine("进程监控触发通知")
    [void]$sb.AppendLine("")
    [void]$sb.AppendLine("触发类型: $EventLabel")
    [void]$sb.AppendLine("时间: $ts")
    if ($Summary) { [void]$sb.AppendLine(""); [void]$sb.AppendLine("摘要: $Summary") }
    if ($DetailLines) { [void]$sb.AppendLine(""); [void]$sb.AppendLine($DetailLines) }
    [void]$sb.AppendLine("")
    [void]$sb.AppendLine("(本邮件由 ProcessMonitor 配置工具在手动重启(窗口)操作后自动发送)")
    $body = $sb.ToString()
    $toArr = @($to -split '[;,]' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    $params = @{ From=$cfg.From; To=$toArr; Subject=$subject; Body=$body; SmtpServer=$cfg.SmtpServer; Port=[int]$cfg.Port; Encoding=[System.Text.Encoding]::UTF8 }
    if ($cfg.UseSsl) { $params.UseSsl = $true }
    if ($cfg.UserName) { $sec = ConvertTo-SecureString ([string]$cfg.Password) -AsPlainText -Force; $params.Credential = New-Object System.Management.Automation.PSCredential($cfg.UserName, $sec) }
    $params.IgnoreCertErrors = [bool]$cfg.IgnoreCertErrors
    try { Invoke-SmtpSend @params; return "ok" } catch { return (Get-FriendlySmtpError -Raw $_) }
}

# 综合设置对话框（V1.0.48）：将应用标题、定时重启、邮件预警整合到一个窗口
# V1.0.74.0：交易日/时段设置弹窗的辅助函数
# V1.0.76.0：识别「监控自己的日志」（与主程序 Test-IsOwnLogFile 同规则），界面保存时给出明确提示
function Test-IsOwnLogFileUi {
    param([string]$Path)
    if (-not $Path) { return $false }
    try {
        $full = [System.IO.Path]::GetFullPath($Path)
        $logDir = [System.IO.Path]::GetFullPath($LogsDir)
        if ($full.StartsWith($logDir + [System.IO.Path]::DirectorySeparatorChar, [System.StringComparison]::OrdinalIgnoreCase)) { return $true }
        $name = [System.IO.Path]::GetFileName($full)
        if ($name -match '^\d{4}-\d{2}-\d{2}\.log(\.\d+)?$' -or $name -match '^UI-\d{4}-\d{2}-\d{2}\.log(\.\d+)?$' -or $name -eq 'monitor.log' -or $name -eq 'monitor.instance.log') { return $true }
    } catch { }
    return $false
}

function Get-FileWatchWindowTip {
    $year = (Get-Date).Year.ToString()
    $path = [string]$script:FileWatch.HolidayFile
    if (-not $path) { $path = "config/holidays.json" }
    $full = $path
    if (-not [System.IO.Path]::IsPathRooted($full)) { $full = Join-Path $BaseDir $full }
    if (-not (Test-Path -LiteralPath $full)) { return "节假日文件缺失：请放置 $path 并提供 $year 年休市区间" }
    try {
        $raw = Get-Content -LiteralPath $full -Raw -Encoding UTF8 | ConvertFrom-Json
        if (-not $raw.PSObject.Properties[$year]) { return "$year 年未配置，将按普通工作日处理" }
        $cnt = @($raw.$year).Count
        return "$year 年已配置 $cnt 段休市区间"
    } catch { return "节假日文件解析失败：$path" }
}

function Show-FileWatchTimeDialog {
    $dlg = New-Object System.Windows.Forms.Form
    Set-AppIcon $dlg
    $dlg.Text = "检测时间设置"
    # V1.0.77.2：原高 470，按钮 y=418+28=446 超出客户区(约 432)被贴边裁切；高度加到 510，按钮下移到 450，底部留 32px
    $dlg.Size = New-Object System.Drawing.Size(540, 510)
    $dlg.StartPosition = "CenterParent"
    $dlg.FormBorderStyle = "FixedDialog"
    $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false

    $lblMode = New-Object System.Windows.Forms.Label; $lblMode.Text = "日历模式："; $lblMode.Location = New-Object System.Drawing.Point(14,18); $lblMode.Size = New-Object System.Drawing.Size(88,20)
    $cmbMode = New-Object System.Windows.Forms.ComboBox; $cmbMode.Location = New-Object System.Drawing.Point(108,14); $cmbMode.Size = New-Object System.Drawing.Size(240,22); $cmbMode.DropDownStyle = "DropDownList"
    [void]$cmbMode.Items.Add("交易日（排除节假日）"); [void]$cmbMode.Items.Add("每天"); [void]$cmbMode.Items.Add("工作日（周一至周五）"); [void]$cmbMode.Items.Add("自定义星期")
    $modeMap = @{ "交易日（排除节假日）"='TradingDay'; "每天"='Always'; "工作日（周一至周五）"='Weekday'; "自定义星期"='Custom' }
    $revMap = @{}; foreach ($k in $modeMap.Keys) { $revMap[$modeMap[$k]] = $k }
    $cmbMode.SelectedItem = $revMap[[string]$script:FileWatch.CalendarMode]
    if (-not $cmbMode.SelectedItem) { $cmbMode.SelectedIndex = 0 }

    $grpWin = New-Object System.Windows.Forms.GroupBox; $grpWin.Text = "检测时段（可多段，左闭右开）"; $grpWin.Location = New-Object System.Drawing.Point(14,54); $grpWin.Size = New-Object System.Drawing.Size(500,150)
    $dgvWin = New-Object System.Windows.Forms.DataGridView
    $dgvWin.Location = New-Object System.Drawing.Point(12,22); $dgvWin.Size = New-Object System.Drawing.Size(476,80)
    $dgvWin.AllowUserToAddRows = $false; $dgvWin.AllowUserToDeleteRows = $false; $dgvWin.RowHeadersVisible = $false
    $cOn = New-Object System.Windows.Forms.DataGridViewCheckBoxColumn; $cOn.HeaderText = "启用"; $cOn.Name = "Enabled"; $cOn.Width = 50
    $cSt = New-Object System.Windows.Forms.DataGridViewTextBoxColumn; $cSt.HeaderText = "开始"; $cSt.Name = "Start"; $cSt.Width = 90
    $cEn = New-Object System.Windows.Forms.DataGridViewTextBoxColumn; $cEn.HeaderText = "结束"; $cEn.Name = "End"; $cEn.Width = 90
    [void]$dgvWin.Columns.Add($cOn); [void]$dgvWin.Columns.Add($cSt); [void]$dgvWin.Columns.Add($cEn)
    foreach ($w in @($script:FileWatch.Windows)) {
        $ri = $dgvWin.Rows.Add([bool]$w.Enabled, [string]$w.Start, [string]$w.End)
    }
    $btnWinAdd = New-Object System.Windows.Forms.Button; $btnWinAdd.Text = "添加时段"; $btnWinAdd.Location = New-Object System.Drawing.Point(12,110); $btnWinAdd.Size = New-Object System.Drawing.Size(90,26)
    $btnWinDel = New-Object System.Windows.Forms.Button; $btnWinDel.Text = "删除选中"; $btnWinDel.Location = New-Object System.Drawing.Point(110,110); $btnWinDel.Size = New-Object System.Drawing.Size(90,26)
    $btnWinAdd.Add_Click({ [void]$dgvWin.Rows.Add($true, "09:00", "10:00") })
    $btnWinDel.Add_Click({
        if (-not $dgvWin.CurrentRow) { return }
        # V1.0.81.2：删除时段前确认，文案带时段名称与「需点确定生效」
        $st = ""; $en = ""
        try { $st = [string]$dgvWin.CurrentRow.Cells[1].Value } catch { }
        try { $en = [string]$dgvWin.CurrentRow.Cells[2].Value } catch { }
        $label = if ($st -or $en) { "「$st - $en」" } else { "选中的时段" }
        $msg = "确定删除时段 $label ？`n`n删除后该时段不再参与交易时段判定，需点「确定」后生效。"
        $ans = [System.Windows.Forms.MessageBox]::Show($msg, "确认删除", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
        if ($ans -ne [System.Windows.Forms.DialogResult]::Yes) { return }
        $dgvWin.Rows.Remove($dgvWin.CurrentRow)
    })
    $grpWin.Controls.AddRange(@($dgvWin, $btnWinAdd, $btnWinDel))

    $lblHol = New-Object System.Windows.Forms.Label; $lblHol.Text = "节假日："; $lblHol.Location = New-Object System.Drawing.Point(14,216); $lblHol.Size = New-Object System.Drawing.Size(88,20)
    $txtHol = New-Object System.Windows.Forms.TextBox; $txtHol.Location = New-Object System.Drawing.Point(108,212); $txtHol.Size = New-Object System.Drawing.Size(280,22); $txtHol.Text = [string]$script:FileWatch.HolidayFile
    $btnHol = New-Object System.Windows.Forms.Button; $btnHol.Text = "编辑…"; $btnHol.Location = New-Object System.Drawing.Point(396,210); $btnHol.Size = New-Object System.Drawing.Size(80,26)
    $btnHolInit = New-Object System.Windows.Forms.Button; $btnHolInit.Text = "生成2026"; $btnHolInit.Location = New-Object System.Drawing.Point(396,240); $btnHolInit.Size = New-Object System.Drawing.Size(80,26)
    # V1.0.77.1：原宽 400 到 x=508，与「生成2026」按钮(x=396-476, y=240)重叠；收窄到 280 避开
    $lblHolTip = New-Object System.Windows.Forms.Label; $lblHolTip.Text = (Get-FileWatchWindowTip); $lblHolTip.Location = New-Object System.Drawing.Point(108,240); $lblHolTip.Size = New-Object System.Drawing.Size(280,20); $lblHolTip.ForeColor = [System.Drawing.Color]::DimGray
    $chkSkip = New-Object System.Windows.Forms.CheckBox; $chkSkip.Text = "时段外跳过检测、不写事件"; $chkSkip.Location = New-Object System.Drawing.Point(108,266); $chkSkip.Size = New-Object System.Drawing.Size(300,22); $chkSkip.Checked = [bool]$script:FileWatch.SkipOutsideWindow
    # V1.0.77.1：150% DPI 实测——标签 92px 装不下「静默阈值(分钟)：」折成两行被截断，改 120px 右对齐；
    # 提示从 x=196+280=476 会超弹窗客户区右缘被裁，缩短文案并收窄到 210px。
    $lblStable = New-Object System.Windows.Forms.Label; $lblStable.Text = "静默阈值(分)："; $lblStable.Location = New-Object System.Drawing.Point(14,294); $lblStable.Size = New-Object System.Drawing.Size(120,22); $lblStable.TextAlign = "MiddleRight"
    $numStable = New-Object System.Windows.Forms.NumericUpDown; $numStable.Location = New-Object System.Drawing.Point(140,291); $numStable.Size = New-Object System.Drawing.Size(90,24); $numStable.Minimum = 0; $numStable.Maximum = 1440
    try { $numStable.Value = [math]::Min(1440, [math]::Max(0, [int]$script:FileWatch.StableMinutes)) } catch { $numStable.Value = 2 }
    $lblStableHint = New-Object System.Windows.Forms.Label; $lblStableHint.Text = "连续无变化超过该时长即判定停止"; $lblStableHint.Location = New-Object System.Drawing.Point(238,295); $lblStableHint.Size = New-Object System.Drawing.Size(210,20); $lblStableHint.ForeColor = [System.Drawing.Color]::Gray
    # V1.0.78.0：停滞阈值——时段内文件超过该时长未更新即发预警邮件
    $lblStale = New-Object System.Windows.Forms.Label; $lblStale.Text = "未更新预警(分)："; $lblStale.Location = New-Object System.Drawing.Point(14,326); $lblStale.Size = New-Object System.Drawing.Size(120,22); $lblStale.TextAlign = "MiddleRight"
    $numStale = New-Object System.Windows.Forms.NumericUpDown; $numStale.Location = New-Object System.Drawing.Point(140,323); $numStale.Size = New-Object System.Drawing.Size(90,24); $numStale.Minimum = 0; $numStale.Maximum = 1440
    try { $numStale.Value = [math]::Min(1440, [math]::Max(0, [int]$script:FileWatch.StaleMinutes)) } catch { $numStale.Value = 5 }
    $lblStaleHint = New-Object System.Windows.Forms.Label; $lblStaleHint.Text = "超时未更新发邮件，每阈值重复"; $lblStaleHint.Location = New-Object System.Drawing.Point(238,327); $lblStaleHint.Size = New-Object System.Drawing.Size(210,20); $lblStaleHint.ForeColor = [System.Drawing.Color]::Gray

    $btnHol.Add_Click({
        $hp = $txtHol.Text.Trim(); if (-not $hp) { $hp = "config/holidays.json" }
        $full = $hp; if (-not [System.IO.Path]::IsPathRooted($full)) { $full = Join-Path $BaseDir $full }
        if (-not (Test-Path -LiteralPath $full)) {
            [System.Windows.Forms.MessageBox]::Show(("节假日文件不存在：`n$full`n请先点「生成2026」，或手工放置该文件。"), "提示")
            return
        }
        try { Start-Process -FilePath "notepad.exe" -ArgumentList ('"' + $full + '"') -ErrorAction Stop }
        catch { [System.Windows.Forms.MessageBox]::Show(("无法打开节假日文件：" + $_ + "`n路径：" + $full), "提示") }
    })
    $btnHolInit.Add_Click({
        $hp = $txtHol.Text.Trim(); if (-not $hp) { $hp = "config/holidays.json" }
        $full = $hp; if (-not [System.IO.Path]::IsPathRooted($full)) { $full = Join-Path $BaseDir $full }
        try {
            $dir = [System.IO.Path]::GetDirectoryName($full)
            if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
            $json = '{"2026":["20260101,20260103","20260215,20260223","20260404,20260406","20260501,20260505","20260619,20260621","20260925,20260927","20261001,20261007"]}'
            [System.IO.File]::WriteAllText($full, $json, (New-Object System.Text.UTF8Encoding($false)))
            $lblHolTip.Text = (Get-FileWatchWindowTip)
            [System.Windows.Forms.MessageBox]::Show("已生成节假日文件（2026 年 7 段 / 33 天休市区间）：`n$full", "生成成功")
        } catch {
            [System.Windows.Forms.MessageBox]::Show(("生成失败：" + $_ + "`n路径：" + $full), "错误")
        }
    })

    # V1.0.77.2：按钮下移留底部空白，右缘 500（客户区约 524）留 24px 边距，不再贴边
    $btnOk = New-Object System.Windows.Forms.Button; $btnOk.Text = "确定"; $btnOk.Location = New-Object System.Drawing.Point(330,450); $btnOk.Size = New-Object System.Drawing.Size(80,28); $btnOk.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $btnCancel = New-Object System.Windows.Forms.Button; $btnCancel.Text = "取消"; $btnCancel.Location = New-Object System.Drawing.Point(420,450); $btnCancel.Size = New-Object System.Drawing.Size(80,28); $btnCancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.Controls.AddRange(@($lblMode,$cmbMode,$grpWin,$lblHol,$txtHol,$btnHol,$btnHolInit,$lblHolTip,$chkSkip,$lblStable,$numStable,$lblStableHint,$lblStale,$numStale,$lblStaleHint,$btnOk,$btnCancel))
    $dlg.AcceptButton = $btnOk; $dlg.CancelButton = $btnCancel

    if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        $script:FileWatch.CalendarMode = $modeMap[[string]$cmbMode.SelectedItem]
        $script:FileWatch.SkipOutsideWindow = [bool]$chkSkip.Checked
        $script:FileWatch.StableMinutes = [int]$numStable.Value
        $script:FileWatch.StaleMinutes = [int]$numStale.Value
        $hp = $txtHol.Text.Trim(); if (-not $hp) { $hp = "config/holidays.json" }
        $script:FileWatch.HolidayFile = $hp
        $wins = @()
        for ($i = 0; $i -lt $dgvWin.Rows.Count; $i++) {
            $r = $dgvWin.Rows[$i]
            $st = [string]$r.Cells["Start"].Value; $en = [string]$r.Cells["End"].Value
            if ($st -notmatch '^\d{1,2}:\d{2}$' -or $en -notmatch '^\d{1,2}:\d{2}$' -or $st -ge $en) {
                [System.Windows.Forms.MessageBox]::Show("第 $($i+1) 段时段无效：开始/结束须为 HH:mm 且开始早于结束。", "检测时间设置")
                return
            }
            $wins += @{ Start=$st; End=$en; Enabled=[bool]$r.Cells["Enabled"].Value }
        }
        $script:FileWatch.Windows = @($wins)
    }
    $dlg.Dispose()
}

function Show-SettingsDialog {
    $dlg = New-Object System.Windows.Forms.Form
    Set-AppIcon $dlg
    $dlg.Text = "设置"
    # V1.0.68.0：480×600 → 576×692（150% DPI 实际 864×1038px，1080p 工作区内完整显示）。
    # 修复：定时重启/计划启停页内容超出 Tab 高度只能滚动、说明 Label AutoSize 无限增长压住
    # 「触发时邮件通知」分组标题。加高后两页内容（定时重启 482 / 计划启停 586）全部常驻可视。
    $dlg.Size = New-Object System.Drawing.Size(576, 692)
    $dlg.StartPosition = "CenterParent"
    $dlg.FormBorderStyle = "FixedDialog"
    $dlg.MaximizeBox = $false
    $dlg.MinimizeBox = $false

    $tab = New-Object System.Windows.Forms.TabControl
    $tab.Location = New-Object System.Drawing.Point(12, 12)
    $tab.Size = New-Object System.Drawing.Size(536, 590)

    # ===== TabPage 1: 应用标题 =====
    $pageAppTitle = New-Object System.Windows.Forms.TabPage
    $pageAppTitle.Text = "应用标题"

    $lblAppTitleDlg = New-Object System.Windows.Forms.Label
    $lblAppTitleDlg.Text = "应用标题："; $lblAppTitleDlg.Location = New-Object System.Drawing.Point(12, 20); $lblAppTitleDlg.Size = New-Object System.Drawing.Size(80, 20)
    $txtAppTitleDlg = New-Object System.Windows.Forms.TextBox
    $txtAppTitleDlg.Location = New-Object System.Drawing.Point(100, 17); $txtAppTitleDlg.Size = New-Object System.Drawing.Size(320, 20); $txtAppTitleDlg.Text = $script:AppTitle
    $lblAppTitleHint = New-Object System.Windows.Forms.Label
    $lblAppTitleHint.Location = New-Object System.Drawing.Point(12, 60)
    $lblAppTitleHint.Size = New-Object System.Drawing.Size(410, 60)
    $lblAppTitleHint.AutoSize = $true
    $lblAppTitleHint.MaximumSize = New-Object System.Drawing.Size(410, 0)
    $lblAppTitleHint.Text = "应用标题会显示在监控主窗口的标题栏（如：`我的监控 v$ScriptVersion (2 组)`），并作为日志前缀。"

    $pageAppTitle.Controls.AddRange(@($lblAppTitleDlg, $txtAppTitleDlg, $lblAppTitleHint))

    # ===== TabPage 2: 定时重启 =====
    $pageSched = New-Object System.Windows.Forms.TabPage
    $pageSched.Text = "定时重启"

    $cfg = $script:ScheduledRestart
    $allDays = @("Monday","Tuesday","Wednesday","Thursday","Friday","Saturday","Sunday")
    $dayCn = @{ Monday="周一"; Tuesday="周二"; Wednesday="周三"; Thursday="周四"; Friday="周五"; Saturday="周六"; Sunday="周日" }

    $chkSchedEnabled = New-Object System.Windows.Forms.CheckBox
    $chkSchedEnabled.Text = "启用全局定时重启"; $chkSchedEnabled.Location = New-Object System.Drawing.Point(12,14)
    $chkSchedEnabled.AutoSize = $true; $chkSchedEnabled.Checked = [bool]$cfg.Enabled

    $lblTime = New-Object System.Windows.Forms.Label; $lblTime.Text="重启时间(HH:mm):"; $lblTime.Location=New-Object System.Drawing.Point(12,46); $lblTime.Size=New-Object System.Drawing.Size(110,20)
    $txtTime = New-Object System.Windows.Forms.TextBox; $txtTime.Location=New-Object System.Drawing.Point(128,43); $txtTime.Size=New-Object System.Drawing.Size(80,20); $txtTime.Text=[string]$cfg.Time

    # 星期多选（周一~周日）
    $lblDays = New-Object System.Windows.Forms.Label; $lblDays.Text="生效星期:"; $lblDays.Location=New-Object System.Drawing.Point(12,76); $lblDays.Size=New-Object System.Drawing.Size(110,20)
    $dayChecks = @()
    $curDays = @()
    try { foreach ($d in $cfg.Days) { $curDays += [string]$d } } catch { }
    $x = 12; $y = 100
    foreach ($d in $allDays) {
        $c = New-Object System.Windows.Forms.CheckBox
        $c.Text = $dayCn[$d]; $c.Location = New-Object System.Drawing.Point($x, $y); $c.AutoSize = $true
        $c.Checked = ($curDays -contains $d)
        $c.Tag = $d
        $dayChecks += $c
        $x += 56
        # V1.0.68.0：页宽 440→536，7 个星期一排放得下（阈值 300→360，消除第二行换行）
        if ($x -gt 360) { $x = 12; $y += 26 }
    }

    $lblGrace = New-Object System.Windows.Forms.Label; $lblGrace.Text="停止宽限(秒):"; $lblGrace.Location=New-Object System.Drawing.Point(12,134); $lblGrace.Size=New-Object System.Drawing.Size(110,20)
    $txtGrace = New-Object System.Windows.Forms.TextBox; $txtGrace.Location=New-Object System.Drawing.Point(128,131); $txtGrace.Size=New-Object System.Drawing.Size(70,20)
    $grace = 10; try { $grace = [int]$cfg.StopGraceSeconds } catch { if (-not $grace -or $grace -lt 0) { $grace = 10 } }
    $txtGrace.Text = [string]$grace

    $chkForce = New-Object System.Windows.Forms.CheckBox
    $chkForce.Text = "强制全停全起（杀掉手动启动的实例，再拉起一个干净实例）"; $chkForce.Location = New-Object System.Drawing.Point(12,164)
    $chkForce.AutoSize = $true; $chkForce.Checked = if ($cfg.ForceFullRestart -eq $true) { $true } else { $false }

    $chkApplyAll = New-Object System.Windows.Forms.CheckBox
    $chkApplyAll.Text = "应用于全部启用组"; $chkApplyAll.Location = New-Object System.Drawing.Point(12,190)
    $chkApplyAll.AutoSize = $true; $chkApplyAll.Checked = if ($cfg.ApplyToAll -eq $true) { $true } else { $false }

    $lblSchedHint = New-Object System.Windows.Forms.Label
    # V1.0.68.0：AutoSize=$false + 固定高度 + 显式预折行（页宽 536，每行 ≤42 个汉字）。
    # 根因修复：原 AutoSize=$true 且高度不限，长行超宽二次折行导致实际高度膨胀，压住下方分组框标题。
    $lblSchedHint.Location = New-Object System.Drawing.Point(12, 218)
    $lblSchedHint.Size = New-Object System.Drawing.Size(508, 104)
    $lblSchedHint.AutoSize = $false
    $lblSchedHint.Text = "说明：`n· 勾选「应用于全部启用组」后，到时对表格中所有启用组执行 停止->启动。`n· 不勾选时进入白名单模式：仅对表格中「定时重启」列勾选了的目标程序生效。`n· 到达设定时间后，主程序会先停止目标窗口/进程，等待其退出（最多停`n  止宽限秒），再重新启动。`n· 每日幂等：同一天只会触发一次。"

    $pageSched.Controls.AddRange(@($chkSchedEnabled, $lblTime, $txtTime, $lblDays))
    foreach ($c in $dayChecks) { $pageSched.Controls.Add($c) }
    $pageSched.Controls.AddRange(@($lblGrace, $txtGrace, $chkForce, $chkApplyAll, $lblSchedHint))

    # V1.0.67 定时重启：触发完成后邮件通知（复用「邮件预警」SMTP）；V1.0.68.0 加宽至 508 并上移至 y330（说明底缘 322 之后），整体可见
    $grpSchedNotify = New-Object System.Windows.Forms.GroupBox
    $grpSchedNotify.Text = "触发时邮件通知"
    $grpSchedNotify.Location = New-Object System.Drawing.Point(12,330)
    $grpSchedNotify.Size = New-Object System.Drawing.Size(508,152)
    $chkSchedNotify = New-Object System.Windows.Forms.CheckBox
    $chkSchedNotify.Text = "完成后发送邮件通知（复用「邮件预警」SMTP）"; $chkSchedNotify.Location = New-Object System.Drawing.Point(12,20); $chkSchedNotify.AutoSize = $true
    $chkSchedNotify.Checked = if ($cfg.NotifyOnComplete -eq $true) { $true } else { $false }
    $lblSchedNTo = New-Object System.Windows.Forms.Label; $lblSchedNTo.Text="收件人(留空=复用邮件预警):"; $lblSchedNTo.Location=New-Object System.Drawing.Point(12,54); $lblSchedNTo.Size=New-Object System.Drawing.Size(170,18)
    $txtSchedNTo = New-Object System.Windows.Forms.TextBox; $txtSchedNTo.Location=New-Object System.Drawing.Point(188,51); $txtSchedNTo.Size=New-Object System.Drawing.Size(300,20); $txtSchedNTo.Text=if($cfg.NotifyTo){[string]$cfg.NotifyTo}else{""}
    $lblSchedNPre = New-Object System.Windows.Forms.Label; $lblSchedNPre.Text="主题前缀(可选):"; $lblSchedNPre.Location=New-Object System.Drawing.Point(12,82); $lblSchedNPre.Size=New-Object System.Drawing.Size(170,18)
    $txtSchedNPre = New-Object System.Windows.Forms.TextBox; $txtSchedNPre.Location=New-Object System.Drawing.Point(188,79); $txtSchedNPre.Size=New-Object System.Drawing.Size(300,20); $txtSchedNPre.Text=if($cfg.NotifySubjectPrefix){[string]$cfg.NotifySubjectPrefix}else{""}
    $btnSchedNTest = New-Object System.Windows.Forms.Button; $btnSchedNTest.Text="发送测试邮件"; $btnSchedNTest.Location=New-Object System.Drawing.Point(12,112); $btnSchedNTest.Size=New-Object System.Drawing.Size(100,24)
    $grpSchedNotify.Controls.AddRange(@($chkSchedNotify,$lblSchedNTo,$txtSchedNTo,$lblSchedNPre,$txtSchedNPre,$btnSchedNTest))
    $pageSched.Controls.Add($grpSchedNotify)
    # V1.0.68.0：内容全部常驻可视（定时重启页内容底缘 482 ≤ 590），关闭 AutoScroll
    $pageSched.AutoScroll = $false

    # ===== TabPage 3: 邮件预警 =====
    $pageEmail = New-Object System.Windows.Forms.TabPage
    $pageEmail.Text = "邮件预警"

    $emailCfg = $script:EmailConfig

    $chkEmailEnabled = New-Object System.Windows.Forms.CheckBox
    $chkEmailEnabled.Text = "启用邮件预警"; $chkEmailEnabled.Location = New-Object System.Drawing.Point(12,14)
    $chkEmailEnabled.AutoSize = $true; $chkEmailEnabled.Checked = [bool]$emailCfg.Enabled

    $lblSmtp = New-Object System.Windows.Forms.Label; $lblSmtp.Text="SMTP服务器:"; $lblSmtp.Location=New-Object System.Drawing.Point(12,46); $lblSmtp.Size=New-Object System.Drawing.Size(92,20)
    $txtSmtp = New-Object System.Windows.Forms.TextBox; $txtSmtp.Location=New-Object System.Drawing.Point(110,43); $txtSmtp.Size=New-Object System.Drawing.Size(310,20); $txtSmtp.Text=[string]$emailCfg.SmtpServer

    $lblPort = New-Object System.Windows.Forms.Label; $lblPort.Text="端口:"; $lblPort.Location=New-Object System.Drawing.Point(12,76); $lblPort.Size=New-Object System.Drawing.Size(92,20)
    $txtPort = New-Object System.Windows.Forms.TextBox; $txtPort.Location=New-Object System.Drawing.Point(110,73); $txtPort.Size=New-Object System.Drawing.Size(70,20); $txtPort.Text=[string]$emailCfg.Port
    $chkSsl = New-Object System.Windows.Forms.CheckBox; $chkSsl.Text="使用SSL/TLS"; $chkSsl.Location=New-Object System.Drawing.Point(195,75); $chkSsl.AutoSize=$true; $chkSsl.Checked=[bool]$emailCfg.UseSsl
    # V1.0.81.0：忽略 TLS 证书校验（自签名/名称不匹配的内网 SMTP）。放在 UseSsl 同一行右侧，不挂 CheckedChanged 事件
    $chkIgnoreCert = New-Object System.Windows.Forms.CheckBox; $chkIgnoreCert.Text="忽略证书校验"; $chkIgnoreCert.Location=New-Object System.Drawing.Point(290,75); $chkIgnoreCert.Size=New-Object System.Drawing.Size(130,20); $chkIgnoreCert.Checked=[bool]$emailCfg.IgnoreCertErrors

    $lblUser = New-Object System.Windows.Forms.Label; $lblUser.Text="用户名:"; $lblUser.Location=New-Object System.Drawing.Point(12,106); $lblUser.Size=New-Object System.Drawing.Size(92,20)
    $txtUser = New-Object System.Windows.Forms.TextBox; $txtUser.Location=New-Object System.Drawing.Point(110,103); $txtUser.Size=New-Object System.Drawing.Size(310,20); $txtUser.Text=[string]$emailCfg.UserName

    $lblPwd = New-Object System.Windows.Forms.Label; $lblPwd.Text="授权码:"; $lblPwd.Location=New-Object System.Drawing.Point(12,136); $lblPwd.Size=New-Object System.Drawing.Size(92,20)
    $txtPwd = New-Object System.Windows.Forms.TextBox; $txtPwd.Location=New-Object System.Drawing.Point(110,133); $txtPwd.Size=New-Object System.Drawing.Size(310,20); $txtPwd.Text=[string]$emailCfg.Password; $txtPwd.PasswordChar = '*'

    $lblFrom = New-Object System.Windows.Forms.Label; $lblFrom.Text="发件人:"; $lblFrom.Location=New-Object System.Drawing.Point(12,166); $lblFrom.Size=New-Object System.Drawing.Size(92,20)
    $txtFrom = New-Object System.Windows.Forms.TextBox; $txtFrom.Location=New-Object System.Drawing.Point(110,163); $txtFrom.Size=New-Object System.Drawing.Size(310,20); $txtFrom.Text=[string]$emailCfg.From

    $lblTo = New-Object System.Windows.Forms.Label; $lblTo.Text="收件人:"; $lblTo.Location=New-Object System.Drawing.Point(12,196); $lblTo.Size=New-Object System.Drawing.Size(92,20)
    $txtTo = New-Object System.Windows.Forms.TextBox; $txtTo.Location=New-Object System.Drawing.Point(110,193); $txtTo.Size=New-Object System.Drawing.Size(310,20); $txtTo.Text=[string]$emailCfg.To

    $lblSubj = New-Object System.Windows.Forms.Label; $lblSubj.Text="主题前缀:"; $lblSubj.Location=New-Object System.Drawing.Point(12,226); $lblSubj.Size=New-Object System.Drawing.Size(92,20)
    $txtSubj = New-Object System.Windows.Forms.TextBox; $txtSubj.Location=New-Object System.Drawing.Point(110,223); $txtSubj.Size=New-Object System.Drawing.Size(310,20); $txtSubj.Text=[string]$emailCfg.SubjectPrefix

    $btnTestEmail = New-Object System.Windows.Forms.Button; $btnTestEmail.Text="测试发送"; $btnTestEmail.Location=New-Object System.Drawing.Point(12,270); $btnTestEmail.Size=New-Object System.Drawing.Size(110,28)

    $lblEmailHint = New-Object System.Windows.Forms.Label
    $lblEmailHint.Location = New-Object System.Drawing.Point(12, 308)
    $lblEmailHint.Size = New-Object System.Drawing.Size(410, 60)
    $lblEmailHint.AutoSize = $true
    $lblEmailHint.MaximumSize = New-Object System.Drawing.Size(410, 0)
    $lblEmailHint.Text = "提示：`n· 139/163/QQ 等邮箱需先开启 SMTP 服务并获取「授权码」（不是登录密码）。`n· 国内邮箱通常需勾选「使用SSL/TLS」并使用端口 465（或 587）。`n· 用户名与发件人(From)建议填同一完整邮箱地址。"

    # V1.0.69 手动操作通知（方案A：复用「邮件预警」SMTP，config.json 顶层 ManualRestartNotify）
    $grpManualNotify = New-Object System.Windows.Forms.GroupBox
    $grpManualNotify.Text = "手动操作通知"
    $grpManualNotify.Location = New-Object System.Drawing.Point(12, 378)
    $grpManualNotify.Size = New-Object System.Drawing.Size(508, 190)

    $chkManualRestartNotify = New-Object System.Windows.Forms.CheckBox
    $chkManualRestartNotify.Text = "手动重启(窗口)后发邮件通知（复用『邮件预警』SMTP）"
    $chkManualRestartNotify.Location = New-Object System.Drawing.Point(24, 400)
    $chkManualRestartNotify.AutoSize = $true
    $chkManualRestartNotify.Checked = [bool]$script:ManualRestartNotify

    $lblMTo = New-Object System.Windows.Forms.Label; $lblMTo.Text="收件人(留空=复用邮件预警):"; $lblMTo.Location=New-Object System.Drawing.Point(24,436); $lblMTo.Size=New-Object System.Drawing.Size(180,18)
    $txtMTo = New-Object System.Windows.Forms.TextBox; $txtMTo.Location=New-Object System.Drawing.Point(210,433); $txtMTo.Size=New-Object System.Drawing.Size(290,20); $txtMTo.Text=[string]$script:ManualRestartNotifyTo

    $lblMPre = New-Object System.Windows.Forms.Label; $lblMPre.Text="主题前缀(留空=复用邮件预警):"; $lblMPre.Location=New-Object System.Drawing.Point(24,466); $lblMPre.Size=New-Object System.Drawing.Size(180,18)
    $txtMPre = New-Object System.Windows.Forms.TextBox; $txtMPre.Location=New-Object System.Drawing.Point(210,463); $txtMPre.Size=New-Object System.Drawing.Size(290,20); $txtMPre.Text=[string]$script:ManualRestartNotifyPrefix

    $btnMTest = New-Object System.Windows.Forms.Button; $btnMTest.Text="发送测试邮件"; $btnMTest.Location=New-Object System.Drawing.Point(24,498); $btnMTest.Size=New-Object System.Drawing.Size(110,26)

    $lblMHint = New-Object System.Windows.Forms.Label
    $lblMHint.Location = New-Object System.Drawing.Point(24, 532)
    $lblMHint.Size = New-Object System.Drawing.Size(470, 30)
    $lblMHint.AutoSize = $true
    $lblMHint.MaximumSize = New-Object System.Drawing.Size(470, 0)
    $lblMHint.ForeColor = [System.Drawing.Color]::Gray
    $lblMHint.Text = "邮件由 GUI 在本机重启(窗口)完成后发出（复用同一 SMTP，不依赖监控进程）。`n邮件预警未启用时勾选此项，保存将被拦截并提示。"

    # 勾选 SSL 时，若端口仍是 25 则自动建议改为 465
    $chkSsl.Add_CheckedChanged({
        if ($chkSsl.Checked) {
            $p = 25
            try { $p = [int]$txtPort.Text } catch { $p = 25 }
            if ($p -eq 25) { $txtPort.Text = "465" }
        }
    })

    $pageEmail.Controls.AddRange(@($chkEmailEnabled, $lblSmtp, $txtSmtp, $lblPort, $txtPort, $chkSsl, $chkIgnoreCert, $lblUser, $txtUser, $lblPwd, $txtPwd, $lblFrom, $txtFrom, $lblTo, $txtTo, $lblSubj, $txtSubj, $btnTestEmail, $lblEmailHint, $grpManualNotify, $chkManualRestartNotify, $lblMTo, $txtMTo, $lblMPre, $txtMPre, $btnMTest, $lblMHint))

    # ===== TabPage 4: 内存监控（V1.0.50） =====
    $pageMem = New-Object System.Windows.Forms.TabPage
    $pageMem.Text = "内存监控"

    $memCfg = $script:MemoryMonitor

    $lblJudge = New-Object System.Windows.Forms.Label; $lblJudge.Text="判定口径:"; $lblJudge.Location=New-Object System.Drawing.Point(12,18); $lblJudge.Size=New-Object System.Drawing.Size(120,20)
    $cmbJudge = New-Object System.Windows.Forms.ComboBox
    $cmbJudge.Location = New-Object System.Drawing.Point(138,15); $cmbJudge.Size = New-Object System.Drawing.Size(240,22); $cmbJudge.DropDownStyle = "DropDownList"
    [void]$cmbJudge.Items.AddRange(@("组内最大进程占用（默认）", "组内全部进程占用总和"))
    $cmbJudge.SelectedIndex = if ($memCfg.JudgeMode -eq "Total") { 1 } else { 0 }

    $lblStreak = New-Object System.Windows.Forms.Label; $lblStreak.Text="连续检测次数:"; $lblStreak.Location=New-Object System.Drawing.Point(12,52); $lblStreak.Size=New-Object System.Drawing.Size(120,20)
    $numStreak = New-Object System.Windows.Forms.NumericUpDown
    $numStreak.Location = New-Object System.Drawing.Point(138,49); $numStreak.Size = New-Object System.Drawing.Size(60,22); $numStreak.Minimum = 1; $numStreak.Maximum = 10
    $numStreak.Value = [int]$(if ($memCfg.TriggerStreak -ge 1) { $memCfg.TriggerStreak } else { 2 })

    $lblMemHint = New-Object System.Windows.Forms.Label
    $lblMemHint.Location = New-Object System.Drawing.Point(12, 86)
    $lblMemHint.Size = New-Object System.Drawing.Size(420, 110)
    $lblMemHint.AutoSize = $true
    $lblMemHint.MaximumSize = New-Object System.Drawing.Size(420, 0)
    $lblMemHint.Text = "说明：`n· 两种模式由表格「自动拉起」区分——勾选=看门狗管理（未运行自动拉起，内存超限可「重启」）；`n   取消=仅监控（独立运行，本程序不启动它，未运行不拉起，内存超限可「终止进程」）。`n· 每组设「内存上限(MB)」（0=禁用）与「超限动作」；达到上限且连续 N 次检测超限后触发，`n   内存回落即复位，可再次触发。`n· 「重启」只关看门狗拉起的实例（保留手动）、进程树终止、不计入崩溃次数；`n   「终止进程」杀全部匹配实例且不重新拉起（防 OOM）。`n· 脚本类(.cmd/.bat)目标内存是宿主(cmd.exe)的，建议配 ProcessNameMatch 指向真实程序。"

    # V1.0.52 弹窗提醒全局配置（表格每组的「弹窗提醒」勾选后才生效）
    $lblPopupSec = New-Object System.Windows.Forms.Label
    $lblPopupSec.Text = "弹窗提醒（表格每组「弹窗提醒」勾选后生效）"; $lblPopupSec.Location = New-Object System.Drawing.Point(12,224); $lblPopupSec.Size = New-Object System.Drawing.Size(400,20); $lblPopupSec.Font = New-Object System.Drawing.Font("Microsoft YaHei", 9, [System.Drawing.FontStyle]::Bold)

    $lblPopupTimeout = New-Object System.Windows.Forms.Label; $lblPopupTimeout.Text="自动关闭(秒):"; $lblPopupTimeout.Location=New-Object System.Drawing.Point(12,252); $lblPopupTimeout.Size=New-Object System.Drawing.Size(120,20)
    $numPopupTimeout = New-Object System.Windows.Forms.NumericUpDown; $numPopupTimeout.Location=New-Object System.Drawing.Point(138,249); $numPopupTimeout.Size=New-Object System.Drawing.Size(60,22); $numPopupTimeout.Minimum=1; $numPopupTimeout.Maximum=300; $numPopupTimeout.Value=[int]$(if ($memCfg.PopupTimeoutSeconds -ge 1) { $memCfg.PopupTimeoutSeconds } else { 10 })

    $chkPopupTopMost = New-Object System.Windows.Forms.CheckBox; $chkPopupTopMost.Text="弹窗置顶显示（避免被遮挡）"; $chkPopupTopMost.Location=New-Object System.Drawing.Point(12,282); $chkPopupTopMost.AutoSize=$true; $chkPopupTopMost.Checked=if ($null -ne $memCfg.PopupTopMost) { [bool]$memCfg.PopupTopMost } else { $true }
    $chkPopupWriteLog = New-Object System.Windows.Forms.CheckBox; $chkPopupWriteLog.Text="弹窗同时写入日志"; $chkPopupWriteLog.Location=New-Object System.Drawing.Point(12,308); $chkPopupWriteLog.AutoSize=$true; $chkPopupWriteLog.Checked=if ($null -ne $memCfg.PopupWriteLog) { [bool]$memCfg.PopupWriteLog } else { $true }

    $pageMem.Controls.AddRange(@($lblJudge, $cmbJudge, $lblStreak, $numStreak, $lblMemHint, $lblPopupSec, $lblPopupTimeout, $numPopupTimeout, $chkPopupTopMost, $chkPopupWriteLog))

    # ===== TabPage 5: 本机标识（V1.0.62） =====
    $pageServer = New-Object System.Windows.Forms.TabPage
    $pageServer.Text = "本机标识"

    $lblServerName = New-Object System.Windows.Forms.Label
    $lblServerName.Text = "本机标识（服务器名称）："; $lblServerName.Location = New-Object System.Drawing.Point(12,18); $lblServerName.Size = New-Object System.Drawing.Size(170,20)
    $txtServerName = New-Object System.Windows.Forms.TextBox
    $txtServerName.Location = New-Object System.Drawing.Point(12,42); $txtServerName.Size = New-Object System.Drawing.Size(320,20)
    $txtServerName.Text = if ($script:ServerName) { [string]$script:ServerName } else { "" }
    if ($txtServerName.PSObject.Properties['PlaceholderText']) { $txtServerName.PlaceholderText = "留空则自动使用本机计算机名" }

    $lblServerHint1 = New-Object System.Windows.Forms.Label
    $lblServerHint1.Location = New-Object System.Drawing.Point(12,70)
    $lblServerHint1.AutoSize = $true
    $lblServerHint1.MaximumSize = New-Object System.Drawing.Size(410,0)
    $lblServerHint1.Text = "该名称会出现在全部预警邮件标题/正文中，用于多服务器部署时区分来源。`n留空则自动使用本机计算机名（当前：$env:COMPUTERNAME）；建议填易识别的业务名，如 WEB-01 / DB-MASTER。"

    $chkAppendServer = New-Object System.Windows.Forms.CheckBox
    $chkAppendServer.Text = "在预警邮件标题/正文附加本机标识（推荐开启）"; $chkAppendServer.Location = New-Object System.Drawing.Point(12,128)
    $chkAppendServer.AutoSize = $true; $chkAppendServer.Checked = if ($script:AppendServerNameToEmail -eq $true) { $true } else { $false }

    $lblServerHint2 = New-Object System.Windows.Forms.Label
    $lblServerHint2.Location = New-Object System.Drawing.Point(12,154)
    $lblServerHint2.AutoSize = $true
    $lblServerHint2.MaximumSize = New-Object System.Drawing.Size(410,0)
    $lblServerHint2.Text = "关闭后，邮件标题/正文保持原样（不附加标识）。该开关与标识值都存于 config.json 顶层，随配置生效。"

    $lblServerPreview = New-Object System.Windows.Forms.Label
    $lblServerPreview.Text = "当前生效标识："; $lblServerPreview.Location = New-Object System.Drawing.Point(12,214); $lblServerPreview.Size = New-Object System.Drawing.Size(120,20)
    $txtServerPreview = New-Object System.Windows.Forms.TextBox
    $txtServerPreview.Location = New-Object System.Drawing.Point(138,211); $txtServerPreview.Size = New-Object System.Drawing.Size(200,20)
    $txtServerPreview.ReadOnly = $true
    $txtServerPreview.BackColor = [System.Drawing.SystemColors]::Window
    $updatePreview = {
        if (-not $chkAppendServer.Checked) {
            $txtServerPreview.Text = "（未启用：邮件不附加标识）"
            return
        }
        $n = if ($txtServerName.Text.Trim()) { $txtServerName.Text.Trim() } else { [string]$env:COMPUTERNAME }
        if (-not $n) { $n = "ProcessMonitor" }
        $txtServerPreview.Text = "[" + $n + "]"
    }
    & $updatePreview
    $txtServerName.Add_TextChanged($updatePreview)
    $chkAppendServer.Add_CheckedChanged($updatePreview)

    $pageServer.Controls.AddRange(@($lblServerName, $txtServerName, $lblServerHint1, $chkAppendServer, $lblServerHint2, $lblServerPreview, $txtServerPreview))

    # ===== TabPage 6: 每日报告（V1.0.63） =====
    $pageDaily = New-Object System.Windows.Forms.TabPage
    $pageDaily.Text = "每日报告"

    $dcfg = $script:DailyReport
    $chkDailyEnabled = New-Object System.Windows.Forms.CheckBox
    $chkDailyEnabled.Text = "启用每日监控报告（定时汇总当天运行/异常并发邮件）"; $chkDailyEnabled.Location = New-Object System.Drawing.Point(12,14)
    $chkDailyEnabled.AutoSize = $true; $chkDailyEnabled.Checked = if ($dcfg.Enabled -eq $true) { $true } else { $false }

    $lblDailyTime = New-Object System.Windows.Forms.Label; $lblDailyTime.Text="发送时间(HH:mm):"; $lblDailyTime.Location=New-Object System.Drawing.Point(12,46); $lblDailyTime.Size=New-Object System.Drawing.Size(110,20)
    $txtDailyTime = New-Object System.Windows.Forms.TextBox; $txtDailyTime.Location=New-Object System.Drawing.Point(128,43); $txtDailyTime.Size=New-Object System.Drawing.Size(80,20); $txtDailyTime.Text=[string]$dcfg.Time

    # 星期多选（周一~周日）
    $lblDailyDays = New-Object System.Windows.Forms.Label; $lblDailyDays.Text="发送星期:"; $lblDailyDays.Location=New-Object System.Drawing.Point(12,76); $lblDailyDays.Size=New-Object System.Drawing.Size(110,20)
    $dailyDayChecks = @()
    $curDailyDays = @()
    try { foreach ($d in $dcfg.Days) { $curDailyDays += [string]$d } } catch { }
    $dx = 12; $dy = 100
    foreach ($d in $allDays) {
        $c = New-Object System.Windows.Forms.CheckBox
        $c.Text = $dayCn[$d]; $c.Location = New-Object System.Drawing.Point($dx, $dy); $c.AutoSize = $true
        $c.Checked = ($curDailyDays -contains $d)
        $c.Tag = $d
        $dailyDayChecks += $c
        $dx += 56
        if ($dx -gt 300) { $dx = 12; $dy += 26 }
    }

    $lblDailyScope = New-Object System.Windows.Forms.Label; $lblDailyScope.Text="报告内容范围:"; $lblDailyScope.Location=New-Object System.Drawing.Point(12,160); $lblDailyScope.Size=New-Object System.Drawing.Size(110,20)
    $chkDailyStatus = New-Object System.Windows.Forms.CheckBox;    $chkDailyStatus.Text="各组运行状态"; $chkDailyStatus.Location=New-Object System.Drawing.Point(12,184); $chkDailyStatus.AutoSize=$true; $chkDailyStatus.Checked=if ($dcfg.IncludeStatus -eq $true) { $true } else { $false }
    $chkDailyRestarts = New-Object System.Windows.Forms.CheckBox; $chkDailyRestarts.Text="重启汇总";     $chkDailyRestarts.Location=New-Object System.Drawing.Point(160,184); $chkDailyRestarts.AutoSize=$true; $chkDailyRestarts.Checked=if ($dcfg.IncludeRestarts -eq $true) { $true } else { $false }
    $chkDailyMemory = New-Object System.Windows.Forms.CheckBox;    $chkDailyMemory.Text="内存超限";     $chkDailyMemory.Location=New-Object System.Drawing.Point(12,210); $chkDailyMemory.AutoSize=$true; $chkDailyMemory.Checked=if ($dcfg.IncludeMemory -eq $true) { $true } else { $false }
    $chkDailyDisappear = New-Object System.Windows.Forms.CheckBox;$chkDailyDisappear.Text="进程消失";   $chkDailyDisappear.Location=New-Object System.Drawing.Point(160,210); $chkDailyDisappear.AutoSize=$true; $chkDailyDisappear.Checked=if ($dcfg.IncludeDisappear -eq $true) { $true } else { $false }

    $chkDailyOnlyAnomaly = New-Object System.Windows.Forms.CheckBox
    $chkDailyOnlyAnomaly.Text = "仅当当日有异常时才发送（不勾选则每天发送完整报告）"; $chkDailyOnlyAnomaly.Location = New-Object System.Drawing.Point(12,240)
    $chkDailyOnlyAnomaly.AutoSize = $true; $chkDailyOnlyAnomaly.Checked = if ($dcfg.OnlyOnAnomaly -eq $true) { $true } else { $false }

    $chkDailyAttachCsv = New-Object System.Windows.Forms.CheckBox
    $chkDailyAttachCsv.Text = "将当天明细导出为 CSV 附件"; $chkDailyAttachCsv.Location = New-Object System.Drawing.Point(12,266)
    $chkDailyAttachCsv.AutoSize = $true; $chkDailyAttachCsv.Checked = if ($dcfg.AttachCsv -eq $true) { $true } else { $false }

    $btnDailyTest = New-Object System.Windows.Forms.Button; $btnDailyTest.Text="立即发送测试报告"; $btnDailyTest.Location=New-Object System.Drawing.Point(12,300); $btnDailyTest.Size=New-Object System.Drawing.Size(120,28)

    $lblDailyHint = New-Object System.Windows.Forms.Label
    $lblDailyHint.Location = New-Object System.Drawing.Point(12,336)
    $lblDailyHint.AutoSize = $true; $lblDailyHint.MaximumSize = New-Object System.Drawing.Size(410,0)
    $lblDailyHint.Text = "收件人复用「邮件预警」中的收件人列表（无需单独维护）。`n报告标题形如：[进程监控预警][本机标识] 每日监控报告 2026-09-04。`n到点后主程序自动汇总当天各组状态/重启/内存超限/进程消失并发送；每日幂等，监控重启不会当天重复发送。"

    $pageDaily.Controls.AddRange(@($chkDailyEnabled, $lblDailyTime, $txtDailyTime, $lblDailyDays, $lblDailyScope, $chkDailyStatus, $chkDailyRestarts, $chkDailyMemory, $chkDailyDisappear, $chkDailyOnlyAnomaly, $chkDailyAttachCsv, $btnDailyTest, $lblDailyHint))
    foreach ($c in $dailyDayChecks) { $pageDaily.Controls.Add($c) }

    # ===== TabPage 7: 计划启停（V1.0.65） =====
    $pageOnOff = New-Object System.Windows.Forms.TabPage
    $pageOnOff.Text = "计划启停"

    $ocfg = $script:OnOff
    $allDays = @("Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday")
    $dayCn = @{ Monday="周一"; Tuesday="周二"; Wednesday="周三"; Thursday="周四"; Friday="周五"; Saturday="周六"; Sunday="周日"; "*"="每天"; "MON,TUE,WED,THU,FRI"="工作日" }
    $cnToEn = @{ "周一"="Monday"; "周二"="Tuesday"; "周三"="Wednesday"; "周四"="Thursday"; "周五"="Friday"; "周六"="Saturday"; "周日"="Sunday"; "每天"="*"; "工作日"="MON,TUE,WED,THU,FRI" }
    $modeEn = @{ "Window"="窗口"; "Hidden"="后台" }
    $modeCnToEn = @{ "窗口"="Window"; "后台"="Hidden" }

    $chkOnOffEnabled = New-Object System.Windows.Forms.CheckBox
    $chkOnOffEnabled.Text = "启用计划启停（定时停止窗口版监控 + 由任务计划程序定时启动）"; $chkOnOffEnabled.Location = New-Object System.Drawing.Point(12,14)
    $chkOnOffEnabled.AutoSize = $true; $chkOnOffEnabled.Checked = if ($ocfg.Enabled -eq $true) { $true } else { $false }

    $lblOnOffStop = New-Object System.Windows.Forms.Label; $lblOnOffStop.Text="① 停止（看门狗内部定时，零外部依赖）"; $lblOnOffStop.Location=New-Object System.Drawing.Point(12,44); $lblOnOffStop.AutoSize=$true
    $lblOnOffStop.Font = New-Object System.Drawing.Font($lblOnOffStop.Font, [System.Drawing.FontStyle]::Bold)
    $lblStopDay = New-Object System.Windows.Forms.Label; $lblStopDay.Text="停止星期:"; $lblStopDay.Location=New-Object System.Drawing.Point(12,72); $lblStopDay.Size=New-Object System.Drawing.Size(70,20)
    $cmbStopDay = New-Object System.Windows.Forms.ComboBox; $cmbStopDay.Location=New-Object System.Drawing.Point(90,69); $cmbStopDay.Size=New-Object System.Drawing.Size(60,20); $cmbStopDay.DropDownStyle=[System.Windows.Forms.ComboBoxStyle]::DropDownList   # V1.0.70.2：宽度 90→60
    foreach ($d in $allDays) { [void]$cmbStopDay.Items.Add($dayCn[$d]) }
    [void]$cmbStopDay.Items.Add("每天"); [void]$cmbStopDay.Items.Add("工作日")   # V1.0.65.13：支持每天停/工作日停
    $stopDayVal = [string]$ocfg.StopDay
    $cmbStopDay.Text = if ($dayCn.ContainsKey($stopDayVal)) { $dayCn[$stopDayVal] } else { $stopDayVal }
    $lblStopTime = New-Object System.Windows.Forms.Label; $lblStopTime.Text="停止时间:"; $lblStopTime.Location=New-Object System.Drawing.Point(200,72); $lblStopTime.Size=New-Object System.Drawing.Size(70,20)
    $txtStopTime = New-Object System.Windows.Forms.TextBox; $txtStopTime.Location=New-Object System.Drawing.Point(276,69); $txtStopTime.Size=New-Object System.Drawing.Size(47,20); $txtStopTime.Text=[string]$ocfg.StopTime   # V1.0.70.2：宽度 70→47
    # V1.0.65.13：停止宽限（秒）——到点后先请求目标优雅退出、等待该秒数，超时再强杀
    $graceVal = 10; try { if ($ocfg.StopGraceSeconds) { $graceVal = [int]$ocfg.StopGraceSeconds } } catch { if (-not $graceVal -or $graceVal -lt 0) { $graceVal = 10 } }
    $lblStopGrace = New-Object System.Windows.Forms.Label; $lblStopGrace.Text="宽限(秒)"; $lblStopGrace.Location=New-Object System.Drawing.Point(352,72); $lblStopGrace.Size=New-Object System.Drawing.Size(54,20)
    $numStopGrace = New-Object System.Windows.Forms.NumericUpDown; $numStopGrace.Location=New-Object System.Drawing.Point(410,69); $numStopGrace.Size=New-Object System.Drawing.Size(40,20); $numStopGrace.Minimum=0; $numStopGrace.Maximum=300; $numStopGrace.Value=$graceVal
    $lblStopHint = New-Object System.Windows.Forms.Label; $lblStopHint.Location=New-Object System.Drawing.Point(12,96); $lblStopHint.AutoSize=$true; $lblStopHint.MaximumSize=New-Object System.Drawing.Size(420,0)
    $lblStopHint.Text="到点后进程优雅退出并关闭已拉起目标（=手动停止(窗口)）。每日幂等。"

    $lblOnOffStart = New-Object System.Windows.Forms.Label; $lblOnOffStart.Text="② 启动（需外部触发器：进程已退出无法自启）"; $lblOnOffStart.Location=New-Object System.Drawing.Point(12,124); $lblOnOffStart.AutoSize=$true
    $lblOnOffStart.Font = New-Object System.Drawing.Font($lblOnOffStart.Font, [System.Drawing.FontStyle]::Bold)
    $lblStartDay = New-Object System.Windows.Forms.Label; $lblStartDay.Text="启动星期:"; $lblStartDay.Location=New-Object System.Drawing.Point(12,152); $lblStartDay.Size=New-Object System.Drawing.Size(70,20)
    $cmbStartDay = New-Object System.Windows.Forms.ComboBox; $cmbStartDay.Location=New-Object System.Drawing.Point(90,149); $cmbStartDay.Size=New-Object System.Drawing.Size(60,20); $cmbStartDay.DropDownStyle=[System.Windows.Forms.ComboBoxStyle]::DropDownList   # V1.0.70.2：宽度 90→60
    foreach ($d in $allDays) { [void]$cmbStartDay.Items.Add($dayCn[$d]) }
    [void]$cmbStartDay.Items.Add("每天"); [void]$cmbStartDay.Items.Add("工作日")   # V1.0.65.13：支持每天启/工作日启
    $startDayVal = [string]$ocfg.StartDay
    $cmbStartDay.Text = if ($dayCn.ContainsKey($startDayVal)) { $dayCn[$startDayVal] } else { $startDayVal }
    $lblStartTime = New-Object System.Windows.Forms.Label; $lblStartTime.Text="启动时间:"; $lblStartTime.Location=New-Object System.Drawing.Point(200,152); $lblStartTime.Size=New-Object System.Drawing.Size(70,20)
    $txtStartTime = New-Object System.Windows.Forms.TextBox; $txtStartTime.Location=New-Object System.Drawing.Point(276,149); $txtStartTime.Size=New-Object System.Drawing.Size(47,20); $txtStartTime.Text=[string]$ocfg.StartTime   # V1.0.70.2：宽度 70→47
    $lblStartMode = New-Object System.Windows.Forms.Label; $lblStartMode.Text="启动模式:"; $lblStartMode.Location=New-Object System.Drawing.Point(344,152); $lblStartMode.Size=New-Object System.Drawing.Size(70,20)   # V1.0.70.3：宽 54→70 修复「启动模式」换行截断
    # V1.0.68.0：x436+90=526 超出旧页宽 432 被右缘裁切；页宽 536 后收进 x400（400+90=490）
    # V1.0.70.3：下拉 90→45（用户要求减半），x400→418 避让加宽后的标签（418+45=463 ≤ 536）
    $cmbStartMode = New-Object System.Windows.Forms.ComboBox; $cmbStartMode.Location=New-Object System.Drawing.Point(418,149); $cmbStartMode.Size=New-Object System.Drawing.Size(45,20); $cmbStartMode.DropDownStyle=[System.Windows.Forms.ComboBoxStyle]::DropDownList
    [void]$cmbStartMode.Items.Add($modeEn["Window"]); [void]$cmbStartMode.Items.Add($modeEn["Hidden"])
    $startModeVal = [string]$ocfg.StartMode
    $cmbStartMode.Text = if ($modeEn.ContainsKey($startModeVal)) { $modeEn[$startModeVal] } else { $startModeVal }

    $chkUseTask = New-Object System.Windows.Forms.CheckBox
    $chkUseTask.Text = "由本工具注册 Windows 任务计划程序自动启动（每周 $($dayCn[[string]$ocfg.StartDay]) $($ocfg.StartTime)）"; $chkUseTask.Location = New-Object System.Drawing.Point(12,182)
    $chkUseTask.AutoSize = $true; $chkUseTask.Checked = if ($ocfg.UseTaskScheduler -eq $true) { $true } else { $false }
    $btnOnOffTask = New-Object System.Windows.Forms.Button; $btnOnOffTask.Text="立即创建/更新任务"; $btnOnOffTask.Location=New-Object System.Drawing.Point(12,206); $btnOnOffTask.Size=New-Object System.Drawing.Size(130,26)
    $lblOnOffTaskStatus = New-Object System.Windows.Forms.Label; $lblOnOffTaskStatus.Location=New-Object System.Drawing.Point(152,210); $lblOnOffTaskStatus.AutoSize=$true; $lblOnOffTaskStatus.MaximumSize=New-Object System.Drawing.Size(360,0); $lblOnOffTaskStatus.Text=""

    $btnOnOffTestStop = New-Object System.Windows.Forms.Button; $btnOnOffTestStop.Text="立即测试停止"; $btnOnOffTestStop.Location=New-Object System.Drawing.Point(12,244); $btnOnOffTestStop.Size=New-Object System.Drawing.Size(110,26)
    $btnOnOffTestStart = New-Object System.Windows.Forms.Button; $btnOnOffTestStart.Text="立即测试启动"; $btnOnOffTestStart.Location=New-Object System.Drawing.Point(134,244); $btnOnOffTestStart.Size=New-Object System.Drawing.Size(110,26)

    $lblOnOffHint = New-Object System.Windows.Forms.Label
    # V1.0.68.0：AutoSize=$false + 固定高度 120（7 行预折行）+ 上移至 y276（测试按钮 270 之后），
    # 分组框上移至 y408，内容底缘 586 ≤ 页高 590。根因同定时重启页：AutoSize 无限增长压住分组框标题。
    $lblOnOffHint.Location = New-Object System.Drawing.Point(12, 276)
    $lblOnOffHint.Size = New-Object System.Drawing.Size(508, 120)
    $lblOnOffHint.AutoSize = $false
    $lblOnOffHint.Text = "说明：`n· 停止：看门狗内部定时触发，与手动「停止(窗口)」完全等价（关闭已拉起目标）。`n· 启动：程序到点已退出，必须由 Windows 任务计划程序在启动时间拉起。`n  窗口(Window)模式需服务器有交互会话（建议自动登录），`n  否则改用后台(Hidden)模式最稳。`n· 保存配置即自动按当前设置注册/更新（或删除）任务计划；关闭总开关则删除任务。"

    $pageOnOff.Controls.AddRange(@($chkOnOffEnabled, $lblOnOffStop, $lblStopDay, $cmbStopDay, $lblStopTime, $txtStopTime, $lblStopGrace, $numStopGrace, $lblStopHint, $lblOnOffStart, $lblStartDay, $cmbStartDay, $lblStartTime, $txtStartTime, $lblStartMode, $cmbStartMode, $chkUseTask, $btnOnOffTask, $lblOnOffTaskStatus, $btnOnOffTestStop, $btnOnOffTestStart, $lblOnOffHint))

    # V1.0.67 计划启停：触发完成后邮件通知（启动/停止独立开关，复用「邮件预警」SMTP）；V1.0.68.0 加宽至 508 并上移至 y408，整体可见
    $grpOnOffNotify = New-Object System.Windows.Forms.GroupBox
    $grpOnOffNotify.Text = "触发时邮件通知"
    $grpOnOffNotify.Location = New-Object System.Drawing.Point(12,408)
    $grpOnOffNotify.Size = New-Object System.Drawing.Size(508,178)
    $chkOnOffStartNotify = New-Object System.Windows.Forms.CheckBox
    $chkOnOffStartNotify.Text = "启动时发送邮件通知（复用「邮件预警」SMTP）"; $chkOnOffStartNotify.Location = New-Object System.Drawing.Point(12,20); $chkOnOffStartNotify.AutoSize = $true
    $chkOnOffStartNotify.Checked = if ($ocfg.StartNotifyOnComplete -eq $true) { $true } else { $false }
    $chkOnOffStopNotify = New-Object System.Windows.Forms.CheckBox
    $chkOnOffStopNotify.Text = "停止时发送邮件通知（复用「邮件预警」SMTP）"; $chkOnOffStopNotify.Location = New-Object System.Drawing.Point(12,46); $chkOnOffStopNotify.AutoSize = $true
    $chkOnOffStopNotify.Checked = if ($ocfg.StopNotifyOnComplete -eq $true) { $true } else { $false }
    $lblOnOffNTo = New-Object System.Windows.Forms.Label; $lblOnOffNTo.Text="收件人(留空=复用邮件预警):"; $lblOnOffNTo.Location=New-Object System.Drawing.Point(12,82); $lblOnOffNTo.Size=New-Object System.Drawing.Size(170,18)
    $txtOnOffNTo = New-Object System.Windows.Forms.TextBox; $txtOnOffNTo.Location=New-Object System.Drawing.Point(188,79); $txtOnOffNTo.Size=New-Object System.Drawing.Size(300,20); $txtOnOffNTo.Text=if($ocfg.NotifyTo){[string]$ocfg.NotifyTo}else{""}
    $lblOnOffNPre = New-Object System.Windows.Forms.Label; $lblOnOffNPre.Text="主题前缀(可选):"; $lblOnOffNPre.Location=New-Object System.Drawing.Point(12,110); $lblOnOffNPre.Size=New-Object System.Drawing.Size(170,18)
    $txtOnOffNPre = New-Object System.Windows.Forms.TextBox; $txtOnOffNPre.Location=New-Object System.Drawing.Point(188,107); $txtOnOffNPre.Size=New-Object System.Drawing.Size(300,20); $txtOnOffNPre.Text=if($ocfg.NotifySubjectPrefix){[string]$ocfg.NotifySubjectPrefix}else{""}
    $btnOnOffNTest = New-Object System.Windows.Forms.Button; $btnOnOffNTest.Text="发送测试邮件"; $btnOnOffNTest.Location=New-Object System.Drawing.Point(12,142); $btnOnOffNTest.Size=New-Object System.Drawing.Size(100,24)
    $grpOnOffNotify.Controls.AddRange(@($chkOnOffStartNotify,$chkOnOffStopNotify,$lblOnOffNTo,$txtOnOffNTo,$lblOnOffNPre,$txtOnOffNPre,$btnOnOffNTest))
    $pageOnOff.Controls.Add($grpOnOffNotify)
    # V1.0.68.0：内容全部常驻可视（计划启停页内容底缘 586 ≤ 590），关闭 AutoScroll
    $pageOnOff.AutoScroll = $false

    # ===== TabPage 8: 文件更新检测（V1.0.74.0 P0：仅记录，不自动重启/发邮件） =====
    $pageFileWatch = New-Object System.Windows.Forms.TabPage
    $pageFileWatch.Text = "文件更新检测"
    $lblFwHint = New-Object System.Windows.Forms.Label
    # V1.0.74.1：按 150% DPI 截图实测修正——标签统一 104px 右对齐、说明/提示加高、下拉加宽并缩短文案
    $lblFwHint.Text = "按组监控文件更新（默认交易日 09:30-11:30、13:00-15:00）。`nP0 仅记录日志，不重启、不发信。"
    $lblFwHint.Location = New-Object System.Drawing.Point(12,12); $lblFwHint.Size = New-Object System.Drawing.Size(500,52)
    $lblFwHint.AutoSize = $false
    $lblFwEnable = New-Object System.Windows.Forms.Label; $lblFwEnable.Text = "当前组："; $lblFwEnable.Location = New-Object System.Drawing.Point(12,72); $lblFwEnable.Size = New-Object System.Drawing.Size(104,20); $lblFwEnable.TextAlign = "MiddleRight"
    $lblFwWhich = New-Object System.Windows.Forms.Label; $lblFwWhich.Text = ""; $lblFwWhich.Location = New-Object System.Drawing.Point(124,72); $lblFwWhich.Size = New-Object System.Drawing.Size(396,20)
    $chkFwEnabled = New-Object System.Windows.Forms.CheckBox; $chkFwEnabled.Text = "启用本组文件更新检测"; $chkFwEnabled.Location = New-Object System.Drawing.Point(124,100); $chkFwEnabled.Size = New-Object System.Drawing.Size(230,22)
    # V1.0.78.0：未更新预警（P1）——与启用开关同一行右侧，页宽内 360+170=530 ≤ 532
    $chkFwStaleNotify = New-Object System.Windows.Forms.CheckBox; $chkFwStaleNotify.Text = "未更新时发预警邮件"; $chkFwStaleNotify.Location = New-Object System.Drawing.Point(360,100); $chkFwStaleNotify.Size = New-Object System.Drawing.Size(170,22)
    # V1.0.75.0：单路径输入框 → 文件列表（4 列合计 482px ≤ 页宽 532px，标签 104px 宽保持一致）
    $grpFwFiles = New-Object System.Windows.Forms.GroupBox; $grpFwFiles.Text = "监控文件"; $grpFwFiles.Location = New-Object System.Drawing.Point(12,130); $grpFwFiles.Size = New-Object System.Drawing.Size(512,158)
    $dgvFwFiles = New-Object System.Windows.Forms.DataGridView
    $dgvFwFiles.Location = New-Object System.Drawing.Point(12,20); $dgvFwFiles.Size = New-Object System.Drawing.Size(488,88)
    $dgvFwFiles.AllowUserToAddRows = $false; $dgvFwFiles.AllowUserToDeleteRows = $false; $dgvFwFiles.RowHeadersVisible = $false
    $dgvFwFiles.SelectionMode = "FullRowSelect"; $dgvFwFiles.MultiSelect = $false
    $cFwOn = New-Object System.Windows.Forms.DataGridViewCheckBoxColumn; $cFwOn.HeaderText = "启用"; $cFwOn.Name = "Enabled"; $cFwOn.Width = 44
    $cFwPath = New-Object System.Windows.Forms.DataGridViewTextBoxColumn; $cFwPath.HeaderText = "文件路径"; $cFwPath.Name = "Path"; $cFwPath.Width = 250
    $cFwBase = New-Object System.Windows.Forms.DataGridViewTextBoxColumn; $cFwBase.HeaderText = "基线状态"; $cFwBase.Name = "Baseline"; $cFwBase.Width = 100; $cFwBase.ReadOnly = $true
    $cFwLast = New-Object System.Windows.Forms.DataGridViewTextBoxColumn; $cFwLast.HeaderText = "最近事件"; $cFwLast.Name = "Last"; $cFwLast.Width = 88; $cFwLast.ReadOnly = $true
    [void]$dgvFwFiles.Columns.Add($cFwOn); [void]$dgvFwFiles.Columns.Add($cFwPath); [void]$dgvFwFiles.Columns.Add($cFwBase); [void]$dgvFwFiles.Columns.Add($cFwLast)
    $btnFwAdd = New-Object System.Windows.Forms.Button; $btnFwAdd.Text = "＋ 添加文件"; $btnFwAdd.Location = New-Object System.Drawing.Point(12,114); $btnFwAdd.Size = New-Object System.Drawing.Size(100,26)
    $btnFwDel = New-Object System.Windows.Forms.Button; $btnFwDel.Text = "删除选中"; $btnFwDel.Location = New-Object System.Drawing.Point(120,114); $btnFwDel.Size = New-Object System.Drawing.Size(90,26)
    $btnFwBrowse = New-Object System.Windows.Forms.Button; $btnFwBrowse.Text = "浏览…"; $btnFwBrowse.Location = New-Object System.Drawing.Point(218,114); $btnFwBrowse.Size = New-Object System.Drawing.Size(70,26)
    $lblFwFilesHint = New-Object System.Windows.Forms.Label; $lblFwFilesHint.Text = "首次检测后显示「已记录」；留空行将被忽略"; $lblFwFilesHint.Location = New-Object System.Drawing.Point(298,118); $lblFwFilesHint.Size = New-Object System.Drawing.Size(205,18); $lblFwFilesHint.ForeColor = [System.Drawing.Color]::Gray
    $grpFwFiles.Controls.AddRange(@($dgvFwFiles,$btnFwAdd,$btnFwDel,$btnFwBrowse,$lblFwFilesHint))
    $lblFwMethod = New-Object System.Windows.Forms.Label; $lblFwMethod.Text = "判定方式："; $lblFwMethod.Location = New-Object System.Drawing.Point(12,296); $lblFwMethod.Size = New-Object System.Drawing.Size(104,20); $lblFwMethod.TextAlign = "MiddleRight"
    $cmbFwMethod = New-Object System.Windows.Forms.ComboBox; $cmbFwMethod.Location = New-Object System.Drawing.Point(124,292); $cmbFwMethod.Size = New-Object System.Drawing.Size(270,22); $cmbFwMethod.DropDownStyle = "DropDownList"
    [void]$cmbFwMethod.Items.Add("修改时间+大小（MTimeSize）"); [void]$cmbFwMethod.Items.Add("哈希校验（Hash，P1）")
    $lblFwInterval = New-Object System.Windows.Forms.Label; $lblFwInterval.Text = "检测间隔(秒)："; $lblFwInterval.Location = New-Object System.Drawing.Point(12,326); $lblFwInterval.Size = New-Object System.Drawing.Size(104,20); $lblFwInterval.TextAlign = "MiddleRight"
    $numFwInterval = New-Object System.Windows.Forms.NumericUpDown; $numFwInterval.Location = New-Object System.Drawing.Point(124,322); $numFwInterval.Size = New-Object System.Drawing.Size(100,22); $numFwInterval.Minimum = 0; $numFwInterval.Maximum = 86400
    $lblFwIntervalHint = New-Object System.Windows.Forms.Label; $lblFwIntervalHint.Text = "0=用该组轮询间隔"; $lblFwIntervalHint.Location = New-Object System.Drawing.Point(234,326); $lblFwIntervalHint.Size = New-Object System.Drawing.Size(220,18); $lblFwIntervalHint.ForeColor = [System.Drawing.Color]::Gray
    # V1.0.79.0：跟随全局勾选缩到 210px，右侧让位给「变化时发通知」
    $chkFwUseGlobal = New-Object System.Windows.Forms.CheckBox; $chkFwUseGlobal.Text = "跟随全局交易日/时段设置"; $chkFwUseGlobal.Location = New-Object System.Drawing.Point(124,354); $chkFwUseGlobal.Size = New-Object System.Drawing.Size(210,22); $chkFwUseGlobal.Checked = $true
    $chkFwChangeNotify = New-Object System.Windows.Forms.CheckBox; $chkFwChangeNotify.Text = "变化时发通知"; $chkFwChangeNotify.Location = New-Object System.Drawing.Point(360,354); $chkFwChangeNotify.Size = New-Object System.Drawing.Size(170,22)
    $btnFwTime = New-Object System.Windows.Forms.Button; $btnFwTime.Text = "检测时间设置…"; $btnFwTime.Location = New-Object System.Drawing.Point(12,390); $btnFwTime.Size = New-Object System.Drawing.Size(140,30)
    $lblFwWindow = New-Object System.Windows.Forms.Label; $lblFwWindow.Text = ""; $lblFwWindow.Location = New-Object System.Drawing.Point(162,386); $lblFwWindow.Size = New-Object System.Drawing.Size(360,60); $lblFwWindow.AutoSize = $false
    $pageFileWatch.Controls.AddRange(@($lblFwHint,$lblFwEnable,$lblFwWhich,$chkFwEnabled,$grpFwFiles,$lblFwMethod,$cmbFwMethod,$lblFwInterval,$numFwInterval,$lblFwIntervalHint,$chkFwUseGlobal,$chkFwStaleNotify,$chkFwChangeNotify,$btnFwTime,$lblFwWindow))

    # V1.0.74.0 文件更新检测页：当前组 = 主表格选中行（没选则第 0 行）
    # V1.0.74.1：必须用 $script: 作用域——脚本块内对局部变量的赋值不外泄，曾导致保存时读不到当前组、配置无法写入
    $script:fwCurrentGroup = ""
    $getFwGroupKey = {
        try {
            if ($dgv -and $dgv.CurrentRow -and $dgv.CurrentRow.Cells["ToolTitle"].Value -ne $null) {
                return [string]$dgv.CurrentRow.Cells["ToolTitle"].Value
            }
        } catch { }
        try { if ($dt.Rows.Count -gt 0) { return [string]$dt.Rows[0]["ToolTitle"] } } catch { }
        return ""
    }
    # V1.0.77.0：读四态 + 最近事件时间（从 monitor.filewatch.json），键 = 组key|完整路径；老键兼容
    # 返回 @(状态文本, 最近事件文本)
    $getFwBaseline = {
        param([string]$GroupKey, [string]$FilePath)
        $empty = @("首次待记录", "—")
        $statePath = Join-Path $ConfigDir "monitor.filewatch.json"
        if (-not (Test-Path -LiteralPath $statePath)) { return $empty }
        try {
            $raw = Get-Content -LiteralPath $statePath -Raw -Encoding UTF8 | ConvertFrom-Json
            if (-not $raw.PSObject.Properties['Files']) { return $empty }
            $k = $GroupKey + "|" + $FilePath
            $v = $null
            if ($raw.Files.PSObject.Properties[$k]) { $v = $raw.Files.$k }
            elseif ($raw.Files.PSObject.Properties[$GroupKey] -and [string]$raw.Files.$GroupKey.Path -eq $FilePath) { $v = $raw.Files.$GroupKey }
            if (-not $v) { return $empty }
            $lastChange = if ($v.PSObject.Properties['LastChange']) { [string]$v.LastChange } else { [string]$v.LastFired }
            $stable = if ($v.PSObject.Properties['StableSince']) { [string]$v.StableSince } else { "" }
            $cnt = 0
            if ($v.PSObject.Properties['ChangeCount']) { try { $cnt = [int]$v.ChangeCount } catch { $cnt = 0 } }
            $evt = if ($lastChange -and $lastChange.Length -ge 16) { $lastChange.Substring(5, 11) } else { "—" }
            if (-not $lastChange) { return @("首次待记录", "—") }
            if ($stable) { return @("已稳定", $stable.Substring(5, 11)) }
            if ($cnt -gt 0) { return @("更新中 · $cnt 次", $evt) }
            return @("稳定 · 未变化", $evt)
        } catch { return $empty }
    }
    $loadFwPage = {
        $script:fwCurrentGroup = & $getFwGroupKey
        $lblFwWhich.Text = if ($script:fwCurrentGroup) { "【" + $script:fwCurrentGroup + "】" } else { "（无监控组）" }
        $cfg = $null
        if ($script:fwCurrentGroup -and $script:FileWatchGroupCfg.ContainsKey($script:fwCurrentGroup)) { $cfg = $script:FileWatchGroupCfg[$script:fwCurrentGroup] }
        $chkFwEnabled.Checked = if ($cfg) { [bool]$cfg.FileWatchEnabled } else { $false }
        $cmbFwMethod.SelectedIndex = if ($cfg -and [string]$cfg.FileWatchMethod -eq 'Hash') { 1 } else { 0 }
        $numFwInterval.Value = if ($cfg) { [math]::Min(86400, [math]::Max(0, [int]$cfg.FileWatchInterval)) } else { 0 }
        $chkFwUseGlobal.Checked = if ($cfg) { [bool]$cfg.FileWatchUseGlobalWindow } else { $true }
        $chkFwStaleNotify.Checked = if ($cfg -and $cfg.ContainsKey('FileWatchStaleNotify')) { [bool]$cfg.FileWatchStaleNotify } else { $false }
        $chkFwChangeNotify.Checked = if ($cfg -and $cfg.ContainsKey('FileWatchChangeNotify')) { [bool]$cfg.FileWatchChangeNotify } else { $false }
        # 文件列表：新数组优先；老单值包装成一行
        [void]$dgvFwFiles.Rows.Clear()
        $paths = @()
        if ($cfg -and $cfg.ContainsKey('FileWatchPaths')) { $paths = @($cfg.FileWatchPaths) }
        if ($paths.Count -eq 0 -and $cfg -and $cfg.FileWatchPath) { $paths = @(@{ Path=[string]$cfg.FileWatchPath; Enabled=$true }) }
        foreach ($item in $paths) {
            # V1.0.77.0：null/DBNull 直接跳过（老配置序列化坏了会留 null 元素），避免字符串化成 System.Collections.Hashtable 混进列表
            if ($null -eq $item -or $item -is [DBNull]) { continue }
            $p = ""; $en = $true
            if ($item -is [hashtable]) {
                $p = [string]$item['Path']
                if ($item.ContainsKey('Enabled')) { $en = [bool]$item['Enabled'] }
            } elseif ($item -is [System.Management.Automation.PSCustomObject]) {
                $p = [string]$item.Path
                if ($item.PSObject.Properties['Enabled']) { $en = [bool]$item.Enabled }
            } elseif ($item -is [string]) { $p = $item }
            else { continue }
            if (-not $p -or $p -eq 'System.Collections.Hashtable') { continue }
            if (Test-IsOwnLogFileUi -Path $p) {
                [void]$dgvFwFiles.Rows.Add([bool]$en, $p, "自身日志·跳过", "禁止自监控")
                continue
            }
            $fwStat = @(& $getFwBaseline $script:fwCurrentGroup $p)
            [void]$dgvFwFiles.Rows.Add([bool]$en, $p, [string]$fwStat[0], [string]$fwStat[1])
        }
        $modeMapShort = @{ TradingDay='交易日'; Always='每天'; Weekday='工作日'; Custom='自定义' }
        $mode = $modeMapShort[[string]$script:FileWatch.CalendarMode]
        if (-not $mode) { $mode = [string]$script:FileWatch.CalendarMode }
        $winTxt = @($script:FileWatch.Windows | ForEach-Object { "$($_.Start)-$($_.End)" }) -join "、"
        $lblFwWindow.Text = "生效：$mode｜$winTxt`n" + (Get-FileWatchWindowTip)
    }
    $collectFwPage = {
        if (-not $script:fwCurrentGroup) { return }
        $paths = @()
        for ($r = 0; $r -lt $dgvFwFiles.Rows.Count; $r++) {
            $row = $dgvFwFiles.Rows[$r]
            $p = [string]$row.Cells["Path"].Value
            if (-not $p.Trim()) { continue }
            $paths += @{ Path = $p.Trim(); Enabled = [bool]$row.Cells["Enabled"].Value }
        }
        $script:FileWatchGroupCfg[$script:fwCurrentGroup] = @{
            FileWatchEnabled         = [bool]$chkFwEnabled.Checked
            FileWatchPath            = if ($paths.Count -gt 0) { [string]$paths[0].Path } else { "" }
            FileWatchPaths           = @($paths)
            FileWatchMethod          = if ($cmbFwMethod.SelectedIndex -eq 1) { 'Hash' } else { 'MTimeSize' }
            FileWatchInterval        = [int]$numFwInterval.Value
            FileWatchUseGlobalWindow = [bool]$chkFwUseGlobal.Checked
            FileWatchStaleNotify     = [bool]$chkFwStaleNotify.Checked
            FileWatchChangeNotify    = [bool]$chkFwChangeNotify.Checked
            FileWatchCooldownMin     = 10
        }
    }
    # 列表增删与浏览
    $btnFwAdd.Add_Click({ [void]$dgvFwFiles.Rows.Add($true, "", "首次待记录", "—") })
    $btnFwDel.Add_Click({ if ($dgvFwFiles.CurrentRow) { $dgvFwFiles.Rows.Remove($dgvFwFiles.CurrentRow) } })
    $btnFwBrowse.Add_Click({
        $ofd = New-Object System.Windows.Forms.OpenFileDialog
        $ofd.Title = "选择要监控的文件（可多选，按住 Ctrl）"; $ofd.Multiselect = $true; $ofd.Filter = "所有文件 (*.*)|*.*"
        if ($ofd.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
            foreach ($fn in $ofd.FileNames) { [void]$dgvFwFiles.Rows.Add($true, $fn, "首次待记录", "—") }
        }
    })
    $tab.Add_SelectedIndexChanged({ if ($tab.SelectedTab -eq $pageFileWatch) { & $loadFwPage } })
    $btnFwTime.Add_Click({
        & $collectFwPage
        Show-FileWatchTimeDialog
        & $loadFwPage
    })

    $tab.TabPages.Add($pageAppTitle)
    $tab.TabPages.Add($pageSched)
    $tab.TabPages.Add($pageEmail)
    $tab.TabPages.Add($pageMem)
    $tab.TabPages.Add($pageServer)
    $tab.TabPages.Add($pageDaily)
    $tab.TabPages.Add($pageOnOff)
    # V1.0.80.0 起暂停提供文件更新检测功能：不再显示第 8 页签。
    # 页签对象与 $loadFwPage 等代码全部保留，仅不加入 TabPages；将来恢复只需取消本行注释。
    # 按对象引用判断（$tab.SelectedTab -eq $pageFileWatch），不按数字索引，故隐藏后其余页签不受影响。
    # $tab.TabPages.Add($pageFileWatch)

    $btnSaveDlg = New-Object System.Windows.Forms.Button; $btnSaveDlg.Text="保存"; $btnSaveDlg.Location=New-Object System.Drawing.Point(12,610); $btnSaveDlg.Size=New-Object System.Drawing.Size(110,28)
    $btnCancelDlg = New-Object System.Windows.Forms.Button; $btnCancelDlg.Text="取消"; $btnCancelDlg.Location=New-Object System.Drawing.Point(250,610); $btnCancelDlg.Size=New-Object System.Drawing.Size(110,28)

    $dlg.Controls.AddRange(@($tab, $btnSaveDlg, $btnCancelDlg))

    # 从邮件页收集临时配置
    $collectEmail = {
        $portVal = 25
        try { $portVal = [int]$txtPort.Text } catch { $portVal = 25 }
        return @{
            Enabled=$chkEmailEnabled.Checked; SmtpServer=$txtSmtp.Text.Trim(); Port=$portVal; UseSsl=$chkSsl.Checked; IgnoreCertErrors=$chkIgnoreCert.Checked
            UserName=$txtUser.Text.Trim(); Password=$txtPwd.Text; From=$txtFrom.Text.Trim(); To=$txtTo.Text.Trim()
            SubjectPrefix=$(if($txtSubj.Text.Trim()){$txtSubj.Text.Trim()}else{"[进程监控预警]"})
        }
    }

    # 从定时重启页收集临时配置
    $collectSched = {
        $g = 10
        try { $g = [int]$txtGrace.Text } catch { $g = 10 }
        if (-not $g -or $g -lt 0) { $g = 10 }
        $selDays = @()
        foreach ($c in $dayChecks) { if ($c.Checked) { $selDays += $c.Tag } }
        # 未选任何星期时默认工作日，避免配置后永不触发
        if ($selDays.Count -eq 0) { $selDays = @("Monday","Tuesday","Wednesday","Thursday","Friday") }
        return @{
            Enabled=$chkSchedEnabled.Checked; Time=$txtTime.Text.Trim(); Days=$selDays
            StopGraceSeconds=$g; ForceFullRestart=$chkForce.Checked; ApplyToAll=$chkApplyAll.Checked
            NotifyOnComplete=$chkSchedNotify.Checked
            NotifyTo=$txtSchedNTo.Text.Trim()
            NotifySubjectPrefix=$(if($txtSchedNPre.Text.Trim()){$txtSchedNPre.Text.Trim()}else{""})
        }
    }

    # 从每日报告页收集临时配置（V1.0.63）
    $collectDaily = {
        $selDays = @()
        foreach ($c in $dailyDayChecks) { if ($c.Checked) { $selDays += $c.Tag } }
        # 未选任何星期时默认工作日，避免配置后永不触发
        if ($selDays.Count -eq 0) { $selDays = @("Monday","Tuesday","Wednesday","Thursday","Friday") }
        return @{
            Enabled=$chkDailyEnabled.Checked; Time=$txtDailyTime.Text.Trim(); Days=$selDays
            IncludeStatus=$chkDailyStatus.Checked; IncludeRestarts=$chkDailyRestarts.Checked
            IncludeMemory=$chkDailyMemory.Checked; IncludeDisappear=$chkDailyDisappear.Checked
            OnlyOnAnomaly=$chkDailyOnlyAnomaly.Checked; AttachCsv=$chkDailyAttachCsv.Checked
        }
    }

    # 从计划启停页收集临时配置（V1.0.65）
    $collectOnOff = {
        $sdRaw = [string]$cmbStopDay.Text; if (-not $sdRaw) { $sdRaw = "Friday" }
        $stRaw = [string]$cmbStartDay.Text; if (-not $stRaw) { $stRaw = "Monday" }
        $smRaw = [string]$cmbStartMode.Text; if (-not $smRaw) { $smRaw = "Window" }
        $sd = if ($cnToEn.ContainsKey($sdRaw)) { $cnToEn[$sdRaw] } else { $sdRaw }
        $st = if ($cnToEn.ContainsKey($stRaw)) { $cnToEn[$stRaw] } else { $stRaw }
        $sm = if ($modeCnToEn.ContainsKey($smRaw)) { $modeCnToEn[$smRaw] } else { $smRaw }
        return @{
            Enabled=$chkOnOffEnabled.Checked
            StopDay=$sd; StopTime=$txtStopTime.Text.Trim()
            StartDay=$st; StartTime=$txtStartTime.Text.Trim()
            StartMode=$sm
            UseTaskScheduler=$chkUseTask.Checked
            StopGraceSeconds=[int]$numStopGrace.Value
            StartNotifyOnComplete=$chkOnOffStartNotify.Checked
            StopNotifyOnComplete=$chkOnOffStopNotify.Checked
            NotifyTo=$txtOnOffNTo.Text.Trim()
            NotifySubjectPrefix=$(if($txtOnOffNPre.Text.Trim()){$txtOnOffNPre.Text.Trim()}else{""})
        }
    }

    $btnTestEmail.Add_Click({
        $tmp = & $collectEmail
        $r = Send-TestEmailMessage -Cfg $tmp
        if ($r -eq "ok") { [System.Windows.Forms.MessageBox]::Show("测试邮件已发送，请检查收件箱。", "测试发送") }
        else { [System.Windows.Forms.MessageBox]::Show($r, "测试发送") }
    })

    # V1.0.67 触发通知：发送测试邮件（用当前「邮件预警」SMTP 发一封模拟触发通知，验证链路）
    $btnSchedNTest.Add_Click({
        $r = Send-TriggerTestEmailMessage -EventLabel "定时重启" -NotifyTo $txtSchedNTo.Text.Trim() -NotifySubjectPrefix $txtSchedNPre.Text.Trim()
        if ($r -eq "ok") { [System.Windows.Forms.MessageBox]::Show("测试邮件已发送，请检查收件箱。", "触发通知·测试") }
        else { [System.Windows.Forms.MessageBox]::Show($r, "触发通知·测试") }
    })
    $btnOnOffNTest.Add_Click({
        $r = Send-TriggerTestEmailMessage -EventLabel "计划启停-启动/停止" -NotifyTo $txtOnOffNTo.Text.Trim() -NotifySubjectPrefix $txtOnOffNPre.Text.Trim()
        if ($r -eq "ok") { [System.Windows.Forms.MessageBox]::Show("测试邮件已发送，请检查收件箱。", "触发通知·测试") }
        else { [System.Windows.Forms.MessageBox]::Show($r, "触发通知·测试") }
    })
    # V1.0.69 手动重启通知：发送测试邮件（复用「邮件预警」SMTP 发真实触发邮件模板，验证链路）
    $btnMTest.Add_Click({
        $r = Send-ManualRestartNotifyEmail -EventLabel "手动重启(窗口)" -Summary "手动重启(窗口)测试（未真正重启）" -DetailLines "这是一封测试邮件，用于验证手动重启通知的 SMTP 链路。" -NotifyTo $txtMTo.Text.Trim() -NotifySubjectPrefix $txtMPre.Text.Trim()
        if ($r -eq "ok") { [System.Windows.Forms.MessageBox]::Show("测试邮件已发送，请检查收件箱。", "手动重启通知·测试") }
        else { [System.Windows.Forms.MessageBox]::Show($r, "手动重启通知·测试") }
    })

    # V1.0.63 立即发送测试报告：先把本面板最新值写入主配置（含每日报告/邮件预警），再调用 ProcessMonitor.exe -SendDailyReport 强制发一份
    $btnDailyTest.Add_Click({
        $exe = Join-Path $BaseDir "ProcessMonitor.exe"
        if (-not (Test-Path $exe)) { [System.Windows.Forms.MessageBox]::Show("未找到 ProcessMonitor.exe", "每日报告·测试发送"); return }
        if (-not $script:EmailConfig.Enabled) { [System.Windows.Forms.MessageBox]::Show("邮件预警未启用（请先在『邮件预警』页勾选启用并填好 SMTP/发件人/收件人）。", "每日报告·测试发送"); return }
        if (-not $script:EmailConfig.To) { [System.Windows.Forms.MessageBox]::Show("邮件预警收件人为空（每日报告复用该收件人）。", "每日报告·测试发送"); return }
        # 持久化当前面板值，确保 EXE 读到的是最新设置
        try {
            $tmpDaily = & $collectDaily
            foreach ($k in $tmpDaily.Keys) { $script:DailyReport[$k] = $tmpDaily[$k] }
            Save-ConfigGroups -Path $ConfigFile -Groups (Get-GroupsFromTable) -AppTitle $script:AppTitle -IncludeAutoStart
        } catch { [System.Windows.Forms.MessageBox]::Show(("保存配置失败：" + $_), "每日报告·测试发送"); return }
        $tmpOut = Join-Path $env:TEMP ("pm_daily_test_" + [guid]::NewGuid().ToString("N") + ".txt")
        try {
            $p = Start-Process -FilePath $exe -ArgumentList "-SendDailyReport" -Wait -NoNewWindow -PassThru -RedirectStandardOutput $tmpOut -ErrorAction Stop
            $txt = ""
            if (Test-Path $tmpOut) {
                # V1.0.81.32：Start-Process -RedirectStandardOutput 抓到的是控制台 OEM 编码（本机 GBK/cp936），
                # 不是 UTF-8。实测字节 0xc8d5... 用 GBK 解码才是「每日报告...」，用 UTF8 读会得到一串问号。
                $rawBytes = [System.IO.File]::ReadAllBytes($tmpOut)
                $gbk = [System.Text.Encoding]::GetEncoding(936)
                $txt = $gbk.GetString($rawBytes)
                # 兼容：若子进程将来改成 UTF-8 输出（带 BOM 或合法 UTF-8 中文），GBK 解出来会是乱码，
                # 这里检测 UTF-8 解码不抛异常且含中文时优先用 UTF-8。
                if ($rawBytes.Length -ge 3 -and $rawBytes[0] -eq 0xEF -and $rawBytes[1] -eq 0xBB -and $rawBytes[2] -eq 0xBF) {
                    $txt = (New-Object System.Text.UTF8Encoding($false)).GetString($rawBytes, 3, $rawBytes.Length - 3)
                }
            }
            [System.Windows.Forms.MessageBox]::Show($txt.Trim(), "每日报告·测试发送")
        } catch {
            [System.Windows.Forms.MessageBox]::Show(("发送失败：" + $_), "每日报告·测试发送")
        } finally {
            try { [System.IO.File]::Delete($tmpOut) } catch { }
        }
    })

    # V1.0.65 计划启停：立即创建/更新任务计划程序
    $btnOnOffTask.Add_Click({
        $o = & $collectOnOff
        if ($o.Enabled -ne $true) { [System.Windows.Forms.MessageBox]::Show("请先勾选「启用计划启停」再创建任务。", "计划启停·任务"); return }
        if ($o.UseTaskScheduler -ne $true) { [System.Windows.Forms.MessageBox]::Show("「由本工具注册任务计划程序」未勾选，已跳过。", "计划启停·任务"); return }
        $r = Register-OnOffStartTask -StartMode $o.StartMode -StartDay $o.StartDay -StartTime $o.StartTime
        if ($r.Ok) {
            $lblOnOffTaskStatus.Text = "● 已创建/更新：$([string]$dayCn[[string]$o.StartDay]) $($o.StartTime)（模式 $($o.StartMode)）"
            [System.Windows.Forms.MessageBox]::Show("任务计划程序已注册/更新成功。$(if($o.StartMode -eq 'Window'){'窗口模式需在触发时刻有交互会话（建议自动登录）。'})", "计划启停·任务")
        } else {
            $lblOnOffTaskStatus.Text = "● 失败：" + $r.Msg
            [System.Windows.Forms.MessageBox]::Show(("注册失败：" + $r.Msg + "`n若提示需要管理员权限，请以管理员身份运行本工具后再创建。"), "计划启停·任务")
        }
    })

    # V1.0.65.6 计划启停：立即测试停止（与手动「停止(窗口)」完全等价，共用修复后的 Stop-MonitorWindow）
    $btnOnOffTestStop.Add_Click({
        $ans = [System.Windows.Forms.MessageBox]::Show("确定立即执行一次「停止」测试？`n将优雅退出当前运行的监控进程并关闭已拉起目标（等同手动停止(窗口)）。", "计划启停·测试停止", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
        # V1.0.65.11 修复：MessageBox::Show 返回的是 [DialogResult]，此前误比 [MessageBoxButtons]::Yes（该枚举无 Yes 成员 → 恒为 $null），
        # 导致 $ans -ne $null 永远为真、点击「是」后仍直接 return，Stop-MonitorWindow 从未被调用（即"立即测试停止无效"的真正根因，自 V1.0.65.6 起潜伏）。
        if ($ans -ne [System.Windows.Forms.DialogResult]::Yes) { return }
        try {
            $g = Stop-MonitorWindow
            if ($g) {
                [System.Windows.Forms.MessageBox]::Show("监控进程已优雅退出，已拉起目标已关闭（与手动停止(窗口)同效）。", "计划启停·测试停止")
            } else {
                [System.Windows.Forms.MessageBox]::Show("监控进程已停止（强制终止），已拉起目标已关闭（与手动停止(窗口)同效）。", "计划启停·测试停止")
            }
        }
        catch { [System.Windows.Forms.MessageBox]::Show(("停止测试失败：" + $_), "计划启停·测试停止") }
    })

    # V1.0.65 计划启停：立即测试启动（=按当前启动模式拉起监控，与任务计划程序自动启动同效）
    $btnOnOffTestStart.Add_Click({
        $o = & $collectOnOff
        if ($o.StartMode -eq "Hidden") {
            $vbs = Join-Path $BaseDir "run-hidden.vbs"
            if (-not (Test-Path $vbs)) { [System.Windows.Forms.MessageBox]::Show("未找到 run-hidden.vbs", "计划启停·测试启动"); return }
            Clear-StopSignal
            Start-Process "wscript.exe" -ArgumentList "`"$vbs`""
        } else {
            if (-not (Start-MonitorWindow)) { return }
        }
        [System.Windows.Forms.MessageBox]::Show("已按当前启动模式拉起监控（与任务计划程序自动启动同效）。", "计划启停·测试启动")
    })

    $btnSaveDlg.Add_Click({
        $newTitle = if ($txtAppTitleDlg.Text.Trim()) { $txtAppTitleDlg.Text.Trim() } else { "ProcessMonitor" }
        $script:AppTitle = $newTitle
        if ($script:lblAppTitleValue) { $script:lblAppTitleValue.Text = $newTitle }

        $tmpEmail = & $collectEmail
        foreach ($k in $tmpEmail.Keys) { $script:EmailConfig[$k] = $tmpEmail[$k] }

        $tmpSched = & $collectSched
        foreach ($k in $tmpSched.Keys) { $script:ScheduledRestart[$k] = $tmpSched[$k] }

        # V1.0.50 内存监控全局参数收集
        $script:MemoryMonitor['JudgeMode'] = if ($cmbJudge.SelectedIndex -eq 1) { "Total" } else { "Max" }
        $script:MemoryMonitor['TriggerStreak'] = [int]$numStreak.Value
        # V1.0.52 弹窗提醒全局配置
        $script:MemoryMonitor['PopupTimeoutSeconds'] = [int]$numPopupTimeout.Value
        $script:MemoryMonitor['PopupTopMost'] = [bool]$chkPopupTopMost.Checked
        $script:MemoryMonitor['PopupWriteLog'] = [bool]$chkPopupWriteLog.Checked

        # V1.0.62 本机标识（多服务器部署区分来源）
        $script:ServerName = if ($txtServerName.Text.Trim()) { $txtServerName.Text.Trim() } else { "" }
        $script:AppendServerNameToEmail = [bool]$chkAppendServer.Checked

        # V1.0.69 手动重启通知（持久化 config.json 顶层）
        $script:ManualRestartNotify = [bool]$chkManualRestartNotify.Checked
        $script:ManualRestartNotifyTo = $txtMTo.Text.Trim()
        $script:ManualRestartNotifyPrefix = $txtMPre.Text.Trim()

        # V1.0.63 每日监控报告
        $tmpDaily = & $collectDaily
        foreach ($k in $tmpDaily.Keys) { $script:DailyReport[$k] = $tmpDaily[$k] }

        # V1.0.81.32：465 端口 + 勾选 CSV 附件 → 明确提示附件不会发送（说真话，避免用户以为发了）
        $portValCheck = 0
        try { $portValCheck = [int]$txtPort.Text.Trim() } catch { }
        if (Test-Need465AttachHint -Port $portValCheck -AttachCsv ([bool]$tmpDaily.AttachCsv)) {
            [System.Windows.Forms.MessageBox]::Show("当前 SMTP 端口是 465，程序在这种模式下不发送 CSV 附件。`n`n日报正文会正常发送，但勾选的「将当天明细导出为 CSV 附件」不会生效。`n如需附件，请改用 25/587 端口（SmtpClient 路径支持附件）。", "465 模式不支持附件", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information)
        }

        # V1.0.65 计划启停：收集并同步任务计划程序（启用+勾选则注册/更新，否则删除）
        $tmpOnOff = & $collectOnOff
        foreach ($k in $tmpOnOff.Keys) { $script:OnOff[$k] = $tmpOnOff[$k] }

        # V1.0.74.0 文件更新检测：收集第 8 页当前组的配置到字典
        & $collectFwPage
        # V1.0.76.0 校验：监控自己的日志会自我循环刷屏，给出明确提示（主程序侧也会硬跳过）
        $selfLogHits = @()
        foreach ($gk in $script:FileWatchGroupCfg.Keys) {
            if ($script:FileWatchGroupCfg[$gk].FileWatchEnabled -ne $true) { continue }
            foreach ($it in @($script:FileWatchGroupCfg[$gk].FileWatchPaths)) {
                if ($null -eq $it -or $it -is [DBNull]) { continue }
                $pp = ""
                if ($it -is [hashtable]) { $pp = [string]$it['Path'] }
                elseif ($it -is [PSCustomObject]) { $pp = [string]$it.Path }
                elseif ($it -is [string]) { $pp = $it }
                if ($pp -and $pp -ne 'System.Collections.Hashtable' -and (Test-IsOwnLogFileUi -Path $pp)) { $selfLogHits += ($gk + "：" + $pp) }
            }
        }
        if ($selfLogHits.Count -gt 0) {
            $shown = @($selfLogHits | Select-Object -First 5) -join "`n"
            [System.Windows.Forms.MessageBox]::Show("以下文件是 ProcessMonitor 自己的日志，监控它们会造成「检测写日志 → 日志变化 → 又检出更新」的自我循环：`n`n$shown`n`n主程序会跳过这些文件（只写一次警告日志）。请改监控真正的业务文件。", "文件更新检测·配置提示")
        }

        # V1.0.67 触发通知保存校验：邮件预警未启用时，禁止保存触发通知并提示（避免配置了却发不出）
        $notifyWanted = ($tmpSched.NotifyOnComplete -eq $true) -or ($tmpOnOff.StartNotifyOnComplete -eq $true) -or ($tmpOnOff.StopNotifyOnComplete -eq $true) -or ($script:ManualRestartNotify -eq $true)
        if ($notifyWanted -and $script:EmailConfig.Enabled -ne $true) {
            [System.Windows.Forms.MessageBox]::Show("触发通知邮件需要『邮件预警』已启用（SMTP/发件人/收件人已配置）。`n请先在『邮件预警』页勾选启用并填好 SMTP 设置，再保存触发通知。", "保存被阻止")
            return
        }
        if ($script:OnOff.Enabled -eq $true -and $script:OnOff.UseTaskScheduler -eq $true) {
            $r = Register-OnOffStartTask -StartMode $script:OnOff.StartMode -StartDay $script:OnOff.StartDay -StartTime $script:OnOff.StartTime
            if (-not $r.Ok) {
                [System.Windows.Forms.MessageBox]::Show(("保存成功，但注册自动启动任务失败：" + $r.Msg + "`n若提示需要管理员权限，请以管理员身份运行本工具后重新保存，或手动在任务计划程序中创建。"), "计划启停")
            }
        } else {
            # 关闭总开关或未勾选任务计划时，清理残留任务，避免旧任务继续拉起
            Remove-OnOffStartTask | Out-Null
        }

        # V1.0.81.32：设置页点「保存」即写盘（此前只改内存变量、不写 config.json，
        # 用户以为保存了、退出时又无提醒 → 全局配置静默丢失）。直接调 Save-ConfigGroups 写盘并刷新双基准，
        # 不经 Save-Current 的组校验/空组阻断/"保存成功"弹窗（那些属于主表「保存配置」按钮的语义）。
        try {
            $setGs = @(Get-GroupsFromTable)
            $setTitle = if ($script:AppTitle) { $script:AppTitle.Trim() } else { "ProcessMonitor" }
            Save-ConfigGroups -Path $ConfigFile -Groups $setGs -AppTitle $setTitle -IncludeAutoStart
            $script:SavedConfigFingerprint = Get-ConfigFingerprint -Groups $setGs
            $script:SavedGlobalFingerprint = Get-GlobalFingerprint -Config (Get-CurrentGlobalConfig)
        } catch { }

        $dlg.DialogResult = [System.Windows.Forms.DialogResult]::OK
        $dlg.Close()
    })

    $btnCancelDlg.Add_Click({ $dlg.DialogResult = [System.Windows.Forms.DialogResult]::Cancel; $dlg.Close() })

    [void]$dlg.ShowDialog()
}

# 帮助弹窗：集中展示操作说明，替代底部固定说明文字以节省空间
function Show-HelpDialog {
    $help = New-Object System.Windows.Forms.Form
    Set-AppIcon $help
    $help.Text = "ProcessMonitor 使用说明"
    $help.Size = New-Object System.Drawing.Size(640, 480)
    $help.StartPosition = "CenterParent"
    $help.FormBorderStyle = "Sizable"
    $help.MinimizeBox = $false
    $help.MaximizeBox = $true

    $txt = New-Object System.Windows.Forms.TextBox
    $txt.Multiline = $true
    $txt.ReadOnly = $true
    $txt.ScrollBars = "Vertical"
    $txt.Location = New-Object System.Drawing.Point(12, 12)
    $txt.Size = New-Object System.Drawing.Size(600, 400)
    $txt.Anchor = "Top, Bottom, Left, Right"
    $txt.Font = New-Object System.Drawing.Font("Microsoft YaHei", 10)
    $txt.BackColor = [System.Drawing.SystemColors]::Window
    $txt.Text = @"
ProcessMonitor 使用说明

配置操作：
· 在表格中编辑每组监控项：标题、程序路径、启动参数、间隔(秒)、进程名匹配、隐藏启动、重启预警、预警阈值。
· 点「浏览exe...」可在选中行时快速选择 exe 路径。
· 点「添加组」新增一行；选中行后点「删除选中」移除。
· 点「保存配置」将表格内容写入 config/config.json。
· 点「导入配置」从外部 JSON 文件载入监控组（会覆盖当前表格）；点「导出配置」将当前配置另存为 export/ 目录下的 JSON 文件。

启动与停止：
·「启动(后台)」无窗口运行监控（配合 run-hidden.vbs）；启动后该按钮变为「停止(后台)」，再次点击可优雅停止后台监控（已启动的程序不会被关闭）。后台运行期间「启动(窗口)」按钮被禁用，避免误触并存。（「启动(后台)」按钮本轮已隐藏，预留后续开启）
·「启动(窗口)」运行监控并显示控制台；启动后该按钮变为「停止(窗口)」，再次点击可停止监控并关闭所有已启动的监控目标程序。
·「重启(窗口)」一键重启监控为窗口模式：先弹确认框，等价于「先停止(窗口)（已拉起的监控程序会被关闭）→ 再启动(窗口)（按最新配置重新拉起目标）」两步合一；不触碰 monitor.state.json，不清零目标程序「重启次数」（停止为优雅关闭，不计入崩溃重启计数）。
·「停止监控」向监控进程发送停止信号（monitor.stop），已启动的程序不会被关闭。
·「关闭程序」停止监控、关闭所有监控目标程序并退出本工具。

其他：
·「监视器窗口」实时查看各监控程序的运行状态、PID、内存占用。
·「设置」整合应用标题、全局定时重启、邮件预警 SMTP 配置、「本机标识」（多服务器部署时区分预警来源）与「每日报告」（定时汇总当天各组运行状态/重启/内存超限/进程消失并发邮件，收件人复用邮件预警列表）；为每组勾选「重启预警」后，在发生真实重启时按「预警阈值」发送邮件。
·「自动执行启动(窗口)」勾选后，下次打开本工具会自动启动窗口版监控。
·「计划启停」（V1.0.65，设置内）：定时停止窗口版监控并定时启动。停止由看门狗内部触发（到点优雅退出+关闭已拉起目标，等同手动停止(窗口)）；启动需 Windows 任务计划程序在设定时间拉起（程序已退出无法自启）。窗口模式自动启动需服务器有交互会话（建议自动登录），否则改用后台(Hidden)模式最稳。保存配置即自动注册/删除任务计划。
· 配置存于 config/，日志存于 logs/，导出存于 export/。
"@

    $btn = New-Object System.Windows.Forms.Button
    $btn.Text = "关闭"
    $btn.Size = New-Object System.Drawing.Size(80, 28)
    $btn.Location = New-Object System.Drawing.Point(532, 420)
    $btn.Anchor = "Bottom, Right"
    $btn.DialogResult = [System.Windows.Forms.DialogResult]::OK

    $help.Controls.AddRange(@($txt, $btn))
    $help.AcceptButton = $btn
    [void]$help.ShowDialog()
}

# V1.0.81.32 内置日志查看器：替代外部记事本，选文件 + 关键词筛选 + 只读显示（DPI 上限内：760x560，客户区522）
function Show-LogViewer {
    $v = New-Object System.Windows.Forms.Form
    Set-AppIcon $v
    $v.Text = "ProcessMonitor 日志查看器"
    $v.Size = New-Object System.Drawing.Size(760, 560)
    $v.StartPosition = "CenterParent"
    $v.MinimizeBox = $false
    $v.MaximizeBox = $true

    $cmbLabel = New-Object System.Windows.Forms.Label
    $cmbLabel.Text = "日志文件："; $cmbLabel.Location = New-Object System.Drawing.Point(12, 14); $cmbLabel.Size = New-Object System.Drawing.Size(70, 22)
    $cmb = New-Object System.Windows.Forms.ComboBox
    $cmb.Location = New-Object System.Drawing.Point(84, 12); $cmb.Size = New-Object System.Drawing.Size(400, 24); $cmb.DropDownStyle = "DropDownList"
    $files = @(Get-LogFileList -Dir $LogsDir)
    [void]$cmb.Items.AddRange($files)
    if ($files.Count -gt 0) { $cmb.SelectedIndex = 0 }

    $kwLabel = New-Object System.Windows.Forms.Label
    $kwLabel.Text = "关键词："; $kwLabel.Location = New-Object System.Drawing.Point(494, 14); $kwLabel.Size = New-Object System.Drawing.Size(60, 22)
    $kw = New-Object System.Windows.Forms.TextBox
    $kw.Location = New-Object System.Drawing.Point(556, 12); $kw.Size = New-Object System.Drawing.Size(120, 24)

    $txt = New-Object System.Windows.Forms.TextBox
    $txt.Multiline = $true; $txt.ReadOnly = $true; $txt.ScrollBars = "Both"
    $txt.Location = New-Object System.Drawing.Point(12, 44); $txt.Size = New-Object System.Drawing.Size(720, 420)
    $txt.Anchor = "Top,Bottom,Left,Right"
    $txt.Font = New-Object System.Drawing.Font("Consolas", 9)
    $txt.BackColor = [System.Drawing.SystemColors]::Window

    function Refresh-LogView {
        try {
            if ($cmb.SelectedItem) {
                $p = Join-Path $LogsDir ([string]$cmb.SelectedItem)
                $lines = @(Get-LogTail -Path $p -MaxLines 2000 -Keyword ([string]$kw.Text).Trim())
                $txt.Text = ($lines -join [Environment]::NewLine)
            } else { $txt.Text = "(无日志文件)" }
        } catch { $txt.Text = "(读取失败: " + $_.Exception.Message + ")" }
    }
    [void]$txt.Focus()
    Refresh-LogView

    $btnRefresh = New-Object System.Windows.Forms.Button
    $btnRefresh.Text = "刷新"; $btnRefresh.Size = New-Object System.Drawing.Size(72, 28)
    $btnRefresh.Location = New-Object System.Drawing.Point(12, 476); $btnRefresh.Anchor = "Bottom,Left"
    $btnRefresh.Add_Click({ Refresh-LogView })
    $btnDir = New-Object System.Windows.Forms.Button
    $btnDir.Text = "打开目录"; $btnDir.Size = New-Object System.Drawing.Size(84, 28)
    $btnDir.Location = New-Object System.Drawing.Point(92, 476); $btnDir.Anchor = "Bottom,Left"
    $btnDir.Add_Click({ if (Test-Path $LogsDir) { Start-Process "explorer.exe" -ArgumentList "`"$LogsDir`"" } })
    $kw.Add_KeyDown({ if ($_.KeyCode -eq [System.Windows.Forms.Keys]::Enter) { Refresh-LogView } })
    $cmb.Add_SelectedIndexChanged({ Refresh-LogView })
    $btnClose = New-Object System.Windows.Forms.Button
    $btnClose.Text = "关闭"; $btnClose.Size = New-Object System.Drawing.Size(80, 28)
    $btnClose.Location = New-Object System.Drawing.Point(652, 476); $btnClose.Anchor = "Bottom,Right"
    $btnClose.DialogResult = [System.Windows.Forms.DialogResult]::OK

    $v.Controls.AddRange(@($cmbLabel, $cmb, $kwLabel, $kw, $txt, $btnRefresh, $btnDir, $btnClose))
    $v.AcceptButton = $btnClose
    [void]$v.ShowDialog()
}

# V1.0.81.32 关于页：版本/技术栈/关联仓库，独立弹窗
function Show-AboutDialog {
    $a = New-Object System.Windows.Forms.Form
    Set-AppIcon $a
    $a.Text = "关于 ProcessMonitor"
    $a.Size = New-Object System.Drawing.Size(520, 380)
    $a.StartPosition = "CenterParent"
    $a.MinimizeBox = $false
    $a.MaximizeBox = $false
    $a.FormBorderStyle = "FixedDialog"

    $txt = New-Object System.Windows.Forms.TextBox
    $txt.Multiline = $true; $txt.ReadOnly = $true; $txt.ScrollBars = "Vertical"
    $txt.Location = New-Object System.Drawing.Point(12, 12); $txt.Size = New-Object System.Drawing.Size(480, 250)
    $txt.Anchor = "Top,Bottom,Left,Right"
    $txt.Font = New-Object System.Drawing.Font("Microsoft YaHei", 10)
    $txt.BackColor = [System.Drawing.SystemColors]::Window
    $txt.Text = @"
ProcessMonitor — Windows 进程看门狗
版本 V$ScriptVersion

监控配置中指定的目标程序是否存活，异常消失时自动拉起，
并按阈值发预警邮件；附带内存阈值、每日报告、定时重启、
计划启停、配置热重载与运行概览。

技术栈：PowerShell 5.1 + ps2exe + WinForms（零第三方运行时依赖）

源码仓库：https://github.com/84866/ProcessMonitor-src
发布说明与体检报告：https://github.com/84866/2026-12-11-14-25-28

注意：配置中的邮件密码以明文保存，请控制 config.json 文件权限。
"@

    $btn = New-Object System.Windows.Forms.Button
    $btn.Text = "关闭"; $btn.Size = New-Object System.Drawing.Size(80, 28)
    $btn.Location = New-Object System.Drawing.Point(412, 272); $btn.Anchor = "Bottom,Right"
    $btn.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $a.Controls.AddRange(@($txt, $btn))
    $a.AcceptButton = $btn
    [void]$a.ShowDialog()
}

# 主窗口（无人值守监控工具：保留最小化/最大化按钮，但禁用右上角关闭按钮，仅能通过右下角「退出」按钮退出）
$script:AllowClose = $false
$form = New-Object System.Windows.Forms.Form
Set-AppIcon $form
$form.Text = "ProcessMonitor 配置工具 V$ScriptVersion  -  $script:AppTitle"
$form.Size = New-Object System.Drawing.Size(840, 684)   # V1.0.81.32：624->684，容纳顶部 KPI 卡（状态栏底 620 < 客户区 646）；150% DPI 物理约 1026 < 1040
$form.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::Dpi
$form.StartPosition = "CenterScreen"
$form.MinimumSize = New-Object System.Drawing.Size(700, 640)   # V1.0.81.32：最小高度需容纳状态栏底 620，否则被裁
$form.ControlBox = $true
$form.MinimizeBox = $true
$form.MaximizeBox = $true
# V1.0.81.32 界面专业化：统一全局字体（原先 form.Font 未赋值，默认 8.25pt 渲染中文发虚）
$form.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 9)
# 主题色令牌（WinForms 可落地：控件 Flat 填色 + 1px 边框，不用 WPF 的圆角阴影）
$script:ThemePrimary = [System.Drawing.Color]::FromArgb(37, 99, 235)
$script:ThemeDanger  = [System.Drawing.Color]::FromArgb(220, 38, 38)
$script:ThemeText2   = [System.Drawing.Color]::FromArgb(91, 101, 119)
$script:ThemeSuccess = [System.Drawing.Color]::FromArgb(22, 163, 74)   # V1.0.81.32：与状态栏运行中绿色一致

# 窗口显示后从系统菜单移除「关闭」项，使右上角关闭按钮不可用，同时保留最小化/最大化
$form.Add_Shown({
    $hMenu = [SysMenu]::GetSystemMenu($form.Handle, $false)
    if ($hMenu -ne [IntPtr]::Zero) {
        [void][SysMenu]::RemoveMenu($hMenu, $SC_CLOSE, $MF_BYCOMMAND)
        [void][SysMenu]::DrawMenuBar($form.Handle)
    }
    # 自动执行启动(窗口)：勾选后，下次打开本工具会自动拉起监控窗口，并同步按钮文本
    if ($script:AutoStartWindow) {
        try { Start-MonitorWindow | Out-Null } catch { }
    }
    Sync-LaunchCButton
    # V1.0.49：首屏渲染一次（生成首帧快照，避免状态栏首帧为 0）
    try { Render-Once } catch { }
})

# 兜底：拦截 Alt+F4 / 任务栏关闭等其余关闭请求
$form.Add_FormClosing({
    param($sender, $e)
    # V1.0.81.32：窗口几何持久化——三条关闭路径都汇入 FormClosing，静默存盘
    # 🚨 修复 V1.0.81.32 bug：normal 态必须用 Location+Width/Height（当前真实几何）；
    #    RestoreBounds 在 AutoScaleMode=Dpi 下被拖边框/拉宽后不刷新，会返回过时的初始值(默认840×684@0,0)！
    #    只有 Maximized/Minimized 态才用 RestoreBounds 取 normal 几何（这时它才可靠）。
    try {
        $st = [string]$form.WindowState
        if ($st -eq "Maximized" -or $st -eq "Minimized") {
            $rb = $form.RestoreBounds
            $geoNow = Get-MainWindowGeometryData -X $rb.X -Y $rb.Y -Width $rb.Width -Height $rb.Height -WindowState $st
        } else {
            $geoNow = Get-MainWindowGeometryData -X $form.Location.X -Y $form.Location.Y -Width $form.Width -Height $form.Height -WindowState $st
        }
        [void](Save-MainWindowGeometry -Path $ConfigFile -Geometry $geoNow)
    } catch { }
    if (-not $script:AllowClose) {
        $e.Cancel = $true
        [System.Windows.Forms.MessageBox]::Show("本工具用于无人值守监控，请使用右下角「退出」按钮安全退出。", "提示", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
    }
})

# 应用标识 logo（六段伞形红白）：窗口左上角，作为应用标识；文件缺省/损坏时安全跳过，不影响其余功能
$picAvatar = New-Object System.Windows.Forms.PictureBox
$picAvatar.Location = New-Object System.Drawing.Point(12, 10)
$picAvatar.Size = New-Object System.Drawing.Size(48, 48)
$picAvatar.SizeMode = [System.Windows.Forms.PictureBoxSizeMode]::Zoom
$picAvatar.Visible = $false  # V1.0.81.32：两行工具栏腾位
$picAvatar.BackColor = [System.Drawing.SystemColors]::Control
$picAvatar.BorderStyle = [System.Windows.Forms.BorderStyle]::None
try {
    $avatarPath = Join-Path (Get-AppDir) 'assets\logo.png'
    if (Test-Path $avatarPath) { $picAvatar.Image = [System.Drawing.Image]::FromFile($avatarPath) }
} catch { }

# 全局标题显示（V1.0.48 整合到「设置」窗口中编辑，主界面只读展示）
$lblAppTitle = New-Object System.Windows.Forms.Label
$lblAppTitle.Location = New-Object System.Drawing.Point(70, 15)
$lblAppTitle.Size = New-Object System.Drawing.Size(70, 20)
$lblAppTitle.Text = "应用标题："
$lblAppTitle.Visible = $false  # V1.0.81.32：两行工具栏腾位

$lblAppTitleValue = New-Object System.Windows.Forms.Label
$lblAppTitleValue.Location = New-Object System.Drawing.Point(140, 15)
$lblAppTitleValue.Size = New-Object System.Drawing.Size(280, 20)
$lblAppTitleValue.Text = $script:AppTitle
$lblAppTitleValue.Visible = $false  # V1.0.81.32：标题并入窗体标题栏（见下）
$lblAppTitleValue.AutoEllipsis = $true
$script:lblAppTitleValue = $lblAppTitleValue

# 应用标题行右侧按钮：浏览exe / 添加组 / 监视器窗口（置于标题显示右方）
$btnBrowse = New-Object System.Windows.Forms.Button; $btnBrowse.Text="浏览exe..."; $btnBrowse.Location=New-Object System.Drawing.Point(12,8);   $btnBrowse.Size=New-Object System.Drawing.Size(70,26)  # V1.0.81.32 行1
$btnAdd    = New-Object System.Windows.Forms.Button; $btnAdd.Text="添加组";        $btnAdd.Location=New-Object System.Drawing.Point(85,8);  $btnAdd.Size=New-Object System.Drawing.Size(54,26)  # V1.0.81.32 行1
$btnMonitor = New-Object System.Windows.Forms.Button; $btnMonitor.Text="监视器窗口";     $btnMonitor.Location=New-Object System.Drawing.Point(235,38); $btnMonitor.Size=New-Object System.Drawing.Size(78,26)  # V1.0.81.32 行2

$dgv = New-Object System.Windows.Forms.DataGridView
$dgv.Location = New-Object System.Drawing.Point(12, 140)  # V1.0.81.32：KPI卡移到上方，表格下移（原66）
$dgv.Size = New-Object System.Drawing.Size(816, 408)  # V1.0.81.32：KPI上移后表格y140，底缘548<开关556
$dgv.AllowUserToAddRows = $false
# V1.0.81.2：禁用 Delete 键直接删行——它走 DataGridView 自身路径，会绕过按钮的确认逻辑。
# 删除只能经「删除选中」按钮，确保每次删除都有人工确认。
$dgv.AllowUserToDeleteRows = $false
$dgv.SelectionMode = "FullRowSelect"
$dgv.MultiSelect = $true
$dgv.AutoGenerateColumns = $false
# V1.0.81.32：主表列自适应填充——原先 18 列合计 1576px 塞进 700px，重启次数等 12 列常年需横滚。
# 设 Fill 后路径列拉伸吃掉剩余宽度；配合下方列重排，高频列进首屏。
$dgv.AutoSizeColumnsMode = [System.Windows.Forms.DataGridViewAutoSizeColumnsMode]::Fill
# V1.0.81.32 方案B：主表锚定四边——窗口拉宽/拉高时表格跟随伸缩，配合 Fill 让路径列吃掉多出宽度。
$dgv.Anchor = [System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Left -bor [System.Windows.Forms.AnchorStyles]::Right -bor [System.Windows.Forms.AnchorStyles]::Bottom
# V1.0.81.32 界面美化：表格空白区白底、浅灰网格、表头浅蓝加粗、偶数行斑马纹
$dgv.BackgroundColor = [System.Drawing.Color]::White
$dgv.GridColor = [System.Drawing.Color]::FromArgb(230, 232, 236)
$dgv.EnableHeadersVisualStyles = $false
$dgv.ColumnHeadersDefaultCellStyle.BackColor = [System.Drawing.Color]::FromArgb(230, 241, 251)
$dgv.ColumnHeadersDefaultCellStyle.ForeColor = [System.Drawing.Color]::FromArgb(12, 68, 124)
$dgv.ColumnHeadersDefaultCellStyle.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 9, [System.Drawing.FontStyle]::Bold)
$dgv.AlternatingRowsDefaultCellStyle.BackColor = [System.Drawing.Color]::FromArgb(248, 250, 252)

# 手动创建列，避免 PowerShell 5.1 / ps2exe 下自动生成列的属性访问问题
# 序号列（最左侧，不绑定 DataTable，仅展示行号，由 CellFormatting 动态填充）
$colSeq = New-Object System.Windows.Forms.DataGridViewTextBoxColumn
$colSeq.Name = "Seq"; $colSeq.HeaderText = "序号"; $colSeq.Width = 50; $colSeq.ReadOnly = $true
$colEnabled = New-Object System.Windows.Forms.DataGridViewCheckBoxColumn
$colEnabled.Name = "Enabled"; $colEnabled.DataPropertyName = "Enabled"; $colEnabled.HeaderText = "启用"; $colEnabled.Width = 56
$colEnabled.DefaultCellStyle.NullValue = $false
$colTitle = New-Object System.Windows.Forms.DataGridViewTextBoxColumn
$colTitle.Name = "ToolTitle"; $colTitle.DataPropertyName = "ToolTitle"; $colTitle.HeaderText = "标题"; $colTitle.Width = 130  # V1.0.81.32
$colExe = New-Object System.Windows.Forms.DataGridViewTextBoxColumn
$colExe.Name = "TargetExePath"; $colExe.DataPropertyName = "TargetExePath"; $colExe.HeaderText = "程序路径"; $colExe.Width = 280; $colExe.MinimumWidth = 220; $colExe.FillWeight = 400  # V1.0.81.32：路径列优先吃满余量
$colArgs = New-Object System.Windows.Forms.DataGridViewTextBoxColumn
$colArgs.Name = "Arguments"; $colArgs.DataPropertyName = "Arguments"; $colArgs.HeaderText = "启动参数"; $colArgs.Width = 130
$colInterval = New-Object System.Windows.Forms.DataGridViewTextBoxColumn
$colInterval.Name = "PollIntervalSeconds"; $colInterval.DataPropertyName = "PollIntervalSeconds"; $colInterval.HeaderText = "间隔(秒)"; $colInterval.Width = 70
$colMatch = New-Object System.Windows.Forms.DataGridViewTextBoxColumn
$colMatch.Name = "ProcessNameMatch"; $colMatch.DataPropertyName = "ProcessNameMatch"; $colMatch.HeaderText = "进程名匹配"; $colMatch.Width = 100
$colHidden = New-Object System.Windows.Forms.DataGridViewCheckBoxColumn
$colHidden.Name = "RunHidden"; $colHidden.DataPropertyName = "RunHidden"; $colHidden.HeaderText = "隐藏启动"; $colHidden.Width = 70
$colHidden.DefaultCellStyle.NullValue = $false
$colAlert = New-Object System.Windows.Forms.DataGridViewCheckBoxColumn
$colAlert.Name = "AlertOnRestart"; $colAlert.DataPropertyName = "AlertOnRestart"; $colAlert.HeaderText = "重启预警"; $colAlert.Width = 70
$colAlert.DefaultCellStyle.NullValue = $false
$colThr = New-Object System.Windows.Forms.DataGridViewTextBoxColumn
$colThr.Name = "AlertThreshold"; $colThr.DataPropertyName = "AlertThreshold"; $colThr.HeaderText = "预警阈值"; $colThr.Width = 70
$colSchedRestart = New-Object System.Windows.Forms.DataGridViewCheckBoxColumn
$colSchedRestart.Name = "ScheduledRestartEnabled"; $colSchedRestart.DataPropertyName = "ScheduledRestartEnabled"; $colSchedRestart.HeaderText = "定时重启"; $colSchedRestart.Width = 70
$colSchedRestart.DefaultCellStyle.NullValue = $false
# V1.0.50 内存资源监控列：内存上限(MB)（0=禁用）+ 超限动作（ComboBox，存中文显示值，保存时映射英文）
# V1.0.51 自动拉起（AutoStart）：勾选=看门狗管理（场景1）/ 取消=仅监控（场景2，独立运行不自动拉起）
$colAutoStart = New-Object System.Windows.Forms.DataGridViewCheckBoxColumn
$colAutoStart.Name = "AutoStart"; $colAutoStart.DataPropertyName = "AutoStart"; $colAutoStart.HeaderText = "自动拉起"; $colAutoStart.Width = 64
$colAutoStart.DefaultCellStyle.NullValue = $false
$colMemLimit = New-Object System.Windows.Forms.DataGridViewTextBoxColumn
$colMemLimit.Name = "MemoryLimitMB"; $colMemLimit.DataPropertyName = "MemoryLimitMB"; $colMemLimit.HeaderText = "内存上限(MB)"; $colMemLimit.Width = 84
$colMemAction = New-Object System.Windows.Forms.DataGridViewComboBoxColumn
$colMemAction.Name = "MemoryAction"; $colMemAction.DataPropertyName = "MemoryAction"; $colMemAction.HeaderText = "超限动作"; $colMemAction.Width = 90
[void]$colMemAction.Items.AddRange(@("无", "发邮件", "重启", "邮件+重启", "终止进程", "邮件+终止"))
$colCount = New-Object System.Windows.Forms.DataGridViewTextBoxColumn
$colCount.Name = "RestartCount"; $colCount.DataPropertyName = "RestartCount"; $colCount.HeaderText = "重启次数"; $colCount.Width = 70; $colCount.ReadOnly = $true
# V1.0.81.32 实时状态列：运行中/PID/内存MB，绑定 dt 只读列
$colLiveStatus = New-Object System.Windows.Forms.DataGridViewTextBoxColumn
$colLiveStatus.Name = "LiveStatus"; $colLiveStatus.DataPropertyName = "LiveStatus"; $colLiveStatus.HeaderText = "状态"; $colLiveStatus.Width = 72; $colLiveStatus.ReadOnly = $true
$colLivePid = New-Object System.Windows.Forms.DataGridViewTextBoxColumn
$colLivePid.Name = "LivePid"; $colLivePid.DataPropertyName = "LivePid"; $colLivePid.HeaderText = "PID"; $colLivePid.Width = 64; $colLivePid.ReadOnly = $true
$colLiveMem = New-Object System.Windows.Forms.DataGridViewTextBoxColumn
$colLiveMem.Name = "LiveMem"; $colLiveMem.DataPropertyName = "LiveMem"; $colLiveMem.HeaderText = "内存(MB)"; $colLiveMem.Width = 80; $colLiveMem.ReadOnly = $true
# V1.0.52 内存超限弹窗提醒：独立复选列，与「超限动作」解耦——任意动作（含无动作仅记录）都可叠加弹窗
$colShowPopup = New-Object System.Windows.Forms.DataGridViewCheckBoxColumn
$colShowPopup.Name = "ShowPopup"; $colShowPopup.DataPropertyName = "ShowPopup"; $colShowPopup.HeaderText = "弹窗提醒"; $colShowPopup.Width = 64
$colShowPopup.DefaultCellStyle.NullValue = $false
# V1.0.55 进程消失预警列（仅对"仅监控" AutoStart=false 组有意义；自动拉起组用"重启预警"列，不重复）
$colDisappearAlert = New-Object System.Windows.Forms.DataGridViewCheckBoxColumn
$colDisappearAlert.Name = "AlertOnDisappear"; $colDisappearAlert.DataPropertyName = "AlertOnDisappear"; $colDisappearAlert.HeaderText = "消失邮件"; $colDisappearAlert.Width = 64
$colDisappearAlert.DefaultCellStyle.NullValue = $false
$colDisappearPopup = New-Object System.Windows.Forms.DataGridViewCheckBoxColumn
$colDisappearPopup.Name = "ShowDisappearPopup"; $colDisappearPopup.DataPropertyName = "ShowDisappearPopup"; $colDisappearPopup.HeaderText = "消失弹窗"; $colDisappearPopup.Width = 64
$colDisappearPopup.DefaultCellStyle.NullValue = $false

# 逐个添加列，避免数组类型解析问题
# V1.0.71.1 显示顺序调整（仅改 Add 顺序，数据绑定/配置不变）：
#   ① 自动拉起 → 移至「启用」右侧（启动相关开关聚集）；
#   ② 弹窗提醒 / 消失邮件 / 消失弹窗 → 移至「重启预警」右侧（预警·提醒类聚集；重启预警与其阈值成对保留）。
# V1.0.72.2：撤销 V1.0.72.1 的主表列序调整（序号还原到最左、启用第二）；「序号」需求实际针对监视器窗口，已在 $script:monitorDt 落地。
# V1.0.81.32 列序重排：首屏高频列顺序调整为 序号/启用/自动拉起/标题/程序路径/间隔(秒)/重启次数，
# 即「程序路径」后紧跟「间隔(秒)」再跟「重启次数」。仅改 Add 顺序，DataPropertyName 与保存逻辑完全不变。
[void]$dgv.Columns.Add($colSeq)              # 序号（最左，动态行号）
[void]$dgv.Columns.Add($colEnabled)          # 启用
[void]$dgv.Columns.Add($colAutoStart)        # 自动拉起
[void]$dgv.Columns.Add($colTitle)            # 名称(标题)
[void]$dgv.Columns.Add($colExe)              # 程序路径（Fill 拉伸列）
[void]$dgv.Columns.Add($colInterval)         # 间隔(秒)
[void]$dgv.Columns.Add($colCount)            # 重启次数
[void]$dgv.Columns.Add($colLiveStatus)       # 状态（实时）
[void]$dgv.Columns.Add($colLivePid)          # PID（实时）
[void]$dgv.Columns.Add($colLiveMem)          # 内存(MB)（实时）
[void]$dgv.Columns.Add($colAlert)            # 重启预警
[void]$dgv.Columns.Add($colThr)              # 预警阈值（与重启预警成对）
[void]$dgv.Columns.Add($colShowPopup)        # 弹窗提醒
[void]$dgv.Columns.Add($colDisappearAlert)   # 消失邮件
[void]$dgv.Columns.Add($colDisappearPopup)   # 消失弹窗
[void]$dgv.Columns.Add($colMemLimit)         # 内存上限(MB)
[void]$dgv.Columns.Add($colMemAction)        # 超限动作
[void]$dgv.Columns.Add($colArgs)             # 启动参数
[void]$dgv.Columns.Add($colMatch)            # 进程名匹配
[void]$dgv.Columns.Add($colHidden)           # 隐藏启动
[void]$dgv.Columns.Add($colSchedRestart)     # 定时重启

$dgv.DataSource = $dt

# V1.0.81.32：主表右键菜单——对单个/多个选中任务执行 重启 或 停用；不动右侧按钮区（已排到 y=462）
$script:MenuTaskContext = New-Object System.Windows.Forms.ContextMenuStrip
$script:MenuRestartTask = $script:MenuTaskContext.Items.Add("重启此任务")
$script:MenuDisableTask = $script:MenuTaskContext.Items.Add("停用此任务")
$dgv.ContextMenuStrip = $script:MenuTaskContext
# V1.0.81.32：右键数据行时先选中该行——避免"已选 A、右键 B、重启/停用却作用于 A"的错行。
# 若右键的行已在多选集合内则保留多选（支持对已选多行批量操作）；否则清掉旧选只选该行。
$dgv.Add_CellMouseDown({
    param($sender, $e)
    if ($e.Button -ne [System.Windows.Forms.MouseButtons]::Right) { return }
    if ($e.RowIndex -lt 0 -or $e.ColumnIndex -lt 0) { return }
    $row = $dgv.Rows[$e.RowIndex]
    if (-not $row) { return }
    if (-not $row.Selected) {
        $dgv.ClearSelection()
        $row.Selected = $true
        $dgv.CurrentCell = $dgv.Rows[$e.RowIndex].Cells[$e.ColumnIndex]
    }
})
# 表头/空白区右键不弹菜单（无数据行可操作）。
$script:MenuTaskContext.Add_Opening({
    param($sender, $e)
    $pt = $dgv.PointToClient([System.Windows.Forms.Cursor]::Position)
    $hit = $dgv.HitTest($pt.X, $pt.Y)
    if ($hit.RowIndex -lt 0) { $e.Cancel = $true }
})

# 序号列动态显示行号（从 1 开始），新增/删除/导入后自动重排
$seqColIndex = $colSeq.Index
$dgv.Add_CellFormatting({
    param($sender, $e)
    if ($e.ColumnIndex -eq $seqColIndex -and $e.RowIndex -ge 0) {
        # TextBoxColumn 的 FormattedValue 类型应为 string，返回 int 会在某些环境下触发 FormatException
        $e.Value = [string]($e.RowIndex + 1)
        $e.FormattingApplied = $true
    }
})

# V1.0.51：切换「自动拉起」时校验该行「超限动作」值是否仍在当前模式候选集中，
# 不再触碰 cell.Items/column.Items 集合本身——DataGridViewComboBoxCell.Items 默认与列共享同一 ObjectCollection 实例，
# 任何 Clear/AddRange/= 赋值在列共享状态都会触发「Item 是只读属性」异常或状态风暴。
# UX：列 Items 固定为 6 项全集（场景1 4 + 场景2 专属 2），场景2 行下拉可看到全部 6 项，
# 但选了场景1 专属的「重启/邮件+重启」会被 CellValueChanged 立即重置为「无」以引导选场景2 专属项；
# 主程序再做一层防御降级（仅监控模式误配重启→忽略），双保险。
function Sync-MemActionValue {
    param($rowIdx)
    if ($rowIdx -lt 0) { return }
    $r = $dt.Rows[$rowIdx]
    if ($null -eq $r) { return }
    $as = if ($r["AutoStart"] -is [DBNull]) { $true } else { [bool]$r["AutoStart"] }
    $cur = if ($r["MemoryAction"] -is [DBNull]) { "" } else { [string]$r["MemoryAction"] }
    if ($script:MemActionOptions[$as] -notcontains $cur) { $r["MemoryAction"] = "无" }
}
$dgv.Add_CellValueChanged({
    param($sender, $e)
    if ($e.ColumnIndex -eq $colAutoStart.Index -and $e.RowIndex -ge 0) {
        Sync-MemActionValue -rowIdx $e.RowIndex
    }
})
# V1.0.51：表格初次填充完成后遍历各行校正动作值
for ($i = 0; $i -lt $dgv.Rows.Count; $i++) { Sync-MemActionValue -rowIdx $i }

# 编辑单元格期间标记，供状态刷新函数跳过 WMI 枚举，避免输入卡顿
$script:editing = $false
$dgv.Add_CellBeginEdit({ $script:editing = $true })
$dgv.Add_CellEndEdit({ $script:editing = $false })

# 兜底：屏蔽 DataGridView 数据格式化异常弹窗，避免列值类型/空值导致启动即报错
$dgv.Add_DataError({
    param($sender, $e)
    $e.ThrowException = $false
})

# 右侧按钮（首行为「设置」，其余依次下移；定时重启与邮件设置整合进「设置」窗口）
$btnSettings = New-Object System.Windows.Forms.Button; $btnSettings.Text="设置";     $btnSettings.Location=New-Object System.Drawing.Point(454,38);  $btnSettings.Size=New-Object System.Drawing.Size(41,26)
$btnHelp   = New-Object System.Windows.Forms.Button; $btnHelp.Text="帮助";          $btnHelp.Location=New-Object System.Drawing.Point(498,38);  $btnHelp.Size=New-Object System.Drawing.Size(41,26)
$btnDel    = New-Object System.Windows.Forms.Button; $btnDel.Text="删除选中";      $btnDel.Location=New-Object System.Drawing.Point(142,8);  $btnDel.Size=New-Object System.Drawing.Size(66,26)
# V1.0.71：任务顺序调整——上移/下移按钮（插入「删除选中」下方，其余右侧按钮整体下移 60px 让位）
$btnUp     = New-Object System.Windows.Forms.Button; $btnUp.Text="上移 ▲";         $btnUp.Location=New-Object System.Drawing.Point(211,8); $btnUp.Size=New-Object System.Drawing.Size(57,26)
$btnDown   = New-Object System.Windows.Forms.Button; $btnDown.Text="下移 ▼";       $btnDown.Location=New-Object System.Drawing.Point(271,8); $btnDown.Size=New-Object System.Drawing.Size(57,26)

# V1.0.71：移动选中行（整块优先，非连续逐行碰撞避免）。$dir=-1 上移 / +1 下移。
# 仅调整 DataTable 行序，不自动保存（与「删除选中」一致，由用户点「保存配置」落盘）。
function Move-SelectedRows {
    param([int]$dir)
    if ($script:editing) { return }
    if ($dgv.SelectedRows.Count -eq 0) { [System.Windows.Forms.MessageBox]::Show("请先选中一行", "提示"); return }
    $last = $dt.Rows.Count - 1
    if ($last -lt 0) { return }
    $idxs = @($dgv.SelectedRows | ForEach-Object { $_.Index })
    $min = ($idxs | Measure-Object -Minimum).Minimum
    $max = ($idxs | Measure-Object -Maximum).Maximum
    if ($dir -eq 1 -and $max -ge $last) { return }   # 已到最底，无法下移
    if ($dir -eq -1 -and $min -le 0) { return }       # 已到最顶，无法上移
    $isContiguous = (($max - $min + 1) -eq $idxs.Count)
    if ($isContiguous) {
        # 整块平移：操作块外侧相邻的一行即可带动整块
        if ($dir -eq 1) {
            $nb = $dt.NewRow(); $nb.ItemArray = $dt.Rows[$max + 1].ItemArray
            $dt.Rows.RemoveAt($max + 1)
            $dt.Rows.InsertAt($nb, $min)
        } else {
            $na = $dt.NewRow(); $na.ItemArray = $dt.Rows[$min - 1].ItemArray
            $dt.Rows.RemoveAt($min - 1)
            $dt.Rows.InsertAt($na, $max)
        }
        $dgv.ClearSelection()
        for ($k = $min; $k -le $max; $k++) { $dgv.Rows[$k + $dir].Selected = $true }
    } else {
        # 非连续多选：逐行向目标方向挪一格（目标槽被选中则跳过，避免互相覆盖）
        $selSet = @{}; foreach ($i in $idxs) { $selSet[$i] = $true }
        $order = if ($dir -eq 1) { $idxs | Sort-Object -Descending } else { $idxs | Sort-Object }
        $moved = @()
        foreach ($i in $order) {
            $j = $i + $dir
            if ($j -lt 0 -or $j -gt $last) { continue }
            if ($selSet.ContainsKey($j)) { continue }
            $tmp = $dt.Rows[$j].ItemArray
            $dt.Rows[$j].ItemArray = $dt.Rows[$i].ItemArray
            $dt.Rows[$i].ItemArray = $tmp
            $moved += $j
        }
        $dgv.ClearSelection()
        foreach ($m in $moved) { $dgv.Rows[$m].Selected = $true }
    }
}
# V1.0.56 统计信息中心：独立只读弹窗，解析 config/monitor.state.json（重启次数）与 logs/*.log（事件明细）。
# 不改动核心监控逻辑；仅读取现有产物，窗口打开时一次性解析，不影响运行中的监控进程。
function Show-StatisticsWindow {
    $win = New-Object System.Windows.Forms.Form
    Set-AppIcon $win
    $win.Text = "ProcessMonitor 统计信息中心 V$ScriptVersion"
    $win.Size = New-Object System.Drawing.Size(840, 560)
    $win.MinimumSize = New-Object System.Drawing.Size(720, 460)
    $win.StartPosition = "CenterParent"
    $win.Font = $form.Font

    # 顶部摘要卡片
    $pnlSum = New-Object System.Windows.Forms.Panel
    $pnlSum.Location = New-Object System.Drawing.Point(12,12)
    $pnlSum.Size = New-Object System.Drawing.Size(800, 60)
    $lblSumRestart = New-Object System.Windows.Forms.Label; $lblSumRestart.Location=New-Object System.Drawing.Point(8,6);  $lblSumRestart.Size=New-Object System.Drawing.Size(250,48)
    $lblSumMem = New-Object System.Windows.Forms.Label;    $lblSumMem.Location=New-Object System.Drawing.Point(268,6); $lblSumMem.Size=New-Object System.Drawing.Size(250,48)
    $lblSumDis = New-Object System.Windows.Forms.Label;     $lblSumDis.Location=New-Object System.Drawing.Point(528,6); $lblSumDis.Size=New-Object System.Drawing.Size(264,48)
    $pnlSum.Controls.AddRange(@($lblSumRestart,$lblSumMem,$lblSumDis))

    # Tab 控件
    $tab = New-Object System.Windows.Forms.TabControl
    $tab.Location = New-Object System.Drawing.Point(12,80)
    $tab.Size = New-Object System.Drawing.Size(800, 400)
    $pageRestart = New-Object System.Windows.Forms.TabPage; $pageRestart.Text="重启统计"
    $pageMem = New-Object System.Windows.Forms.TabPage;     $pageMem.Text="内存超限"
    $pageDis = New-Object System.Windows.Forms.TabPage;     $pageDis.Text="进程消失"
    # V1.0.79.0：第 4 页签——文件更新事件（复用同尺寸 Grid，不改变窗口/Tab 尺寸）
    $pageFw = New-Object System.Windows.Forms.TabPage;       $pageFw.Text="文件更新事件"
    # V1.0.80.0 起暂停提供文件更新检测功能：统计中心不再显示第 4 页签。
    # 页签对象与解析/导出代码全部保留，仅不加入 TabPages；将来恢复改回 AddRange 即可。
    # $tab.TabPages.AddRange(@($pageRestart,$pageMem,$pageDis,$pageFw))
    $tab.TabPages.AddRange(@($pageRestart,$pageMem,$pageDis))

    function New-StatsGrid { param($cols)
        $g = New-Object System.Windows.Forms.DataGridView
        $g.Location = New-Object System.Drawing.Point(6,6)
        $g.Size = New-Object System.Drawing.Size(788, 368)
        $g.ReadOnly = $true; $g.AllowUserToAddRows = $false; $g.RowHeadersVisible = $false
        $g.AutoSizeColumnsMode = [System.Windows.Forms.DataGridViewAutoSizeColumnsMode]::Fill
        $g.BackgroundColor = [System.Drawing.Color]::White
        foreach ($c in $cols) {
            $col = New-Object System.Windows.Forms.DataGridViewTextBoxColumn
            $col.HeaderText = $c; $g.Columns.Add($col) | Out-Null
        }
        return $g
    }
    $dgR = New-StatsGrid @("监控组","目标程序","重启次数","最后重启时间","预警阈值","自动拉起")
    $dgM = New-StatsGrid @("监控组","发生时间","当前内存(MB)","上限(MB)","连续次数","执行动作","通知方式")
    $dgD = New-StatsGrid @("监控组","目标程序","消失时间","通知方式","状态")
    # V1.0.79.0：类型/时间/文件/详情/结果——一页看全更新、完成、停滞预警三类事件
    $dgFw = New-StatsGrid @("类型","时间","文件","详情","通知结果")
    $pageRestart.Controls.Add($dgR); $pageMem.Controls.Add($dgM); $pageDis.Controls.Add($dgD); $pageFw.Controls.Add($dgFw)

    # 底部按钮
    $btnRefresh = New-Object System.Windows.Forms.Button; $btnRefresh.Text="刷新";   $btnRefresh.Location=New-Object System.Drawing.Point(472,494); $btnRefresh.Size=New-Object System.Drawing.Size(80,26)
    $btnExport  = New-Object System.Windows.Forms.Button; $btnExport.Text="导出CSV"; $btnExport.Location=New-Object System.Drawing.Point(558,494); $btnExport.Size=New-Object System.Drawing.Size(80,26)
    $btnClose   = New-Object System.Windows.Forms.Button; $btnClose.Text="关闭";     $btnClose.Location=New-Object System.Drawing.Point(732,494); $btnClose.Size=New-Object System.Drawing.Size(80,26)
    $lblHint = New-Object System.Windows.Forms.Label; $lblHint.Location=New-Object System.Drawing.Point(12,498); $lblHint.Size=New-Object System.Drawing.Size(440,20)
    $lblHint.ForeColor = [System.Drawing.Color]::Gray
    $lblHint.Text = "数据来源：config/monitor.state.json（重启次数）、logs/*.log（事件明细）"
    $win.Controls.AddRange(@($pnlSum,$tab,$btnRefresh,$btnExport,$btnClose,$lblHint))

    # 当前组配置（按行构建，供关联日志组名/取阈值/动作/通知设置）
    function Get-GroupsArr {
        $arr = @()
        for ($i=0; $i -lt $dt.Rows.Count; $i++) {
            $r = $dt.Rows[$i]
            $o = New-Object PSObject
            $o | Add-Member -MemberType NoteProperty -Name "GroupId" -Value $(if ($r["GroupId"] -is [DBNull]) { "" } else { [string]$r["GroupId"] })
            $o | Add-Member -MemberType NoteProperty -Name "ToolTitle" -Value ([string]$r["ToolTitle"])
            $o | Add-Member -MemberType NoteProperty -Name "TargetExePath" -Value $(if ($r["TargetExePath"] -is [DBNull]) { "" } else { [string]$r["TargetExePath"] })
            $o | Add-Member -MemberType NoteProperty -Name "AlertThreshold" -Value ([int]$r["AlertThreshold"])
            $o | Add-Member -MemberType NoteProperty -Name "AutoStart" -Value ([bool]$r["AutoStart"])
            $o | Add-Member -MemberType NoteProperty -Name "MemoryAction" -Value ([string]$r["MemoryAction"])
            $o | Add-Member -MemberType NoteProperty -Name "ShowPopup" -Value ([bool]$r["ShowPopup"])
            $o | Add-Member -MemberType NoteProperty -Name "AlertOnDisappear" -Value ([bool]$r["AlertOnDisappear"])
            $o | Add-Member -MemberType NoteProperty -Name "ShowDisappearPopup" -Value ([bool]$r["ShowDisappearPopup"])
            $arr += $o
        }
        return $arr
    }
    function Build-TitleMap {
        $m = @{}; $arr = Get-GroupsArr
        for ($i=0; $i -lt $arr.Count; $i++) { $m[[string]$arr[$i].ToolTitle] = $arr[$i] }
        return $m
    }

    # 日志行正则（日志格式：[yyyy-MM-dd HH:mm:ss] [组名] 内容）
    $reMem = [regex]::new('\[(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2})\]\s*\[([^\]]+)\]\s*内存超限：当前\s*([\d.]+)\s*MB\s*[≥=]\s*上限\s*([\d.]+)\s*MB')
    $reMemStreak = [regex]::new('（连续\s*(\d+)')
    $reDis = [regex]::new('\[(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2})\]\s*\[([^\]]+)\]\s*仅监控模式：目标进程已消失')
    $reDisNotify = [regex]::new('触发进程消失预警（邮件:\s*(True|False),\s*弹窗:\s*(True|False)）')
    # V1.0.73.2：邮件真实发送结果日志；旧日志没有这行时状态列显示「未记录发送结果」
    $reDisMail = [regex]::new('进程消失预警邮件发送结果：(成功|失败|无需发送)')
    # V1.0.73.2：最后重启时间取「已重启成功」而非「准备重启」，与主程序日报口径一致
    $reRestart = [regex]::new('\[(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2})\]\s*\[([^\]]+)\]\s*已重启目标程序，新进程 PID')
    # V1.0.79.0 文件更新事件（主程序用 Write-Log "ProcessMonitor" 写，故组名固定为 ProcessMonitor，实际组名在 组= 字段）
    $reFwChange = [regex]::new('\[(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2})\].*?【文件更新事件】组=([^\s]+)\s+文件=(.+?)\s+修改时间=')
    $reFwStable = [regex]::new('\[(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2})\].*?【文件更新完成】组=([^\s]+)\s+文件=(.+?)\s+共')
    $reFwStale = [regex]::new('\[(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2})\].*?【文件停滞预警】组=([^\s]+)\s+文件=(.+?)\s+已停滞\s*([\d.]+)\s*分钟，邮件发送：(.+)$')
    $reFwNotify = [regex]::new('\[(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2})\].*?【文件更新通知】组=([^\s]+)\s+文件=(.+?)\s+邮件发送：(.+)$')

    function Load-StatsData {
        $dgR.Rows.Clear(); $dgM.Rows.Clear(); $dgD.Rows.Clear(); $dgFw.Rows.Clear()
        $groups = Get-GroupsArr
        $state = Load-State -Groups $groups
        $restartLast = @{}
        $memList = New-Object System.Collections.ArrayList
        $disList = New-Object System.Collections.ArrayList
        # V1.0.79.0：文件更新事件列表（更新/完成/停滞预警/更新通知）
        $fwList = New-Object System.Collections.ArrayList
        # V1.0.73.2：把轮转出来的 .log.1 也纳入统计；同一天先读 .log.1（旧）再读 .log（新），保持时间正序
        $logFiles = @(Get-ChildItem -Path $LogsDir -Filter "*.log*" -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -match '\.log(\.\d+)?$' } |
            Sort-Object @{Expression={ $_.Name -replace '\.\d+$','' }},
                        @{Expression={ $rt = [regex]::Match($_.Name, '\.log\.(\d+)$'); if ($rt.Success) { [int]$rt.Groups[1].Value } else { 0 } }; Descending=$true})
        $lastDisEntry = $null
        foreach ($lf in $logFiles) {
            $lines = @(Get-Content -Path $lf.FullName -Encoding UTF8 -ErrorAction SilentlyContinue)
            foreach ($line in $lines) {
                $m = $reMem.Match($line)
                if ($m.Success) {
                    $streak = ""
                    $sm = $reMemStreak.Match($line); if ($sm.Success) { $streak = $sm.Groups[1].Value }
                    [void]$memList.Add(@{ time=$m.Groups[1].Value; grp=$m.Groups[2].Value; cur=$m.Groups[3].Value; lim=$m.Groups[4].Value; streak=$streak })
                    continue
                }
                $d = $reDis.Match($line)
                if ($d.Success) {
                    $notify = "邮件/弹窗"
                    $dn = $reDisNotify.Match($line); if ($dn.Success) { $notify = ("邮件:" + $dn.Groups[1].Value + " 弹窗:" + $dn.Groups[2].Value) }
                    $status = "无需邮件通知"
                    if ($notify -match '邮件:True') { $status = "未记录发送结果" }
                    $lastDisEntry = @{ time=$d.Groups[1].Value; grp=$d.Groups[2].Value; notify=$notify; status=$status }
                    [void]$disList.Add($lastDisEntry)
                    continue
                }
                # V1.0.73.2：发送结果紧跟在消失事件之后，回填到该条记录；旧日志无此行时保持「未记录发送结果」
                $dm = $reDisMail.Match($line)
                if ($dm.Success -and $null -ne $lastDisEntry) {
                    $result = $dm.Groups[1].Value
                    if ($result -eq "失败") { $lastDisEntry["status"] = "通知失败" }
                    elseif ($result -eq "成功") { $lastDisEntry["status"] = "已通知" }
                    else { $lastDisEntry["status"] = "无需邮件通知" }
                    continue
                }
                $rr = $reRestart.Match($line)
                if ($rr.Success) { $restartLast[[string]$rr.Groups[2].Value] = $rr.Groups[1].Value }
                # V1.0.79.0：文件更新类事件
                $fc = $reFwChange.Match($line)
                if ($fc.Success) {
                    [void]$fwList.Add(@{ type="文件更新"; time=$fc.Groups[1].Value; key=$fc.Groups[2].Value; path=$fc.Groups[3].Value.Trim(); detail="检测到变化"; result="—" })
                    continue
                }
                $fs = $reFwStable.Match($line)
                if ($fs.Success) {
                    [void]$fwList.Add(@{ type="更新完成"; time=$fs.Groups[1].Value; key=$fs.Groups[2].Value; path=$fs.Groups[3].Value.Trim(); detail="静默达标，判定停止变化"; result="—" })
                    continue
                }
                $fq = $reFwStale.Match($line)
                if ($fq.Success) {
                    [void]$fwList.Add(@{ type="未更新预警"; time=$fq.Groups[1].Value; key=$fq.Groups[2].Value; path=$fq.Groups[3].Value.Trim(); detail=("停滞 " + $fq.Groups[4].Value + " 分钟"); result=$fq.Groups[5].Value.Trim() })
                    continue
                }
                $fn = $reFwNotify.Match($line)
                if ($fn.Success) {
                    [void]$fwList.Add(@{ type="更新通知"; time=$fn.Groups[1].Value; key=$fn.Groups[2].Value; path=$fn.Groups[3].Value.Trim(); detail="检出更新，已按节流发送"; result=$fn.Groups[4].Value.Trim() })
                    continue
                }
            }
        }
        # 重启统计：按重启次数降序
        $rowsR = New-Object System.Collections.ArrayList
        for ($i=0; $i -lt $groups.Count; $i++) {
            $g = $groups[$i]; $key = Get-GroupKey -Group $g -Index $i
            $cnt = 0; if ($state.ContainsKey($key)) { $cnt = [int]$state[$key] }
            $last = ""; if ($restartLast.ContainsKey($g.ToolTitle)) { $last = $restartLast[$g.ToolTitle] }
            [void]$rowsR.Add(@{ title=$g.ToolTitle; target=$g.TargetExePath; cnt=$cnt; last=$last; thr=$g.AlertThreshold; auto=$g.AutoStart })
        }
        $rowsR = $rowsR | Sort-Object -Property @{Expression={$_.cnt};Descending=$true}
        foreach ($r in $rowsR) {
            $dgR.Rows.Add(@($r.title, $r.target, $r.cnt, $r.last, $r.thr, $(if ($r.auto) { "是" } else { "否(仅监控)" }))) | Out-Null
        }
        # V1.0.73.2：裁剪前先记全量总数，避免把「最近 500 条」当成总数
        $win.Tag = @{ MemTotal = $memList.Count; DisTotal = $disList.Count; FwTotal = $fwList.Count }
        # 内存超限：最近 500 条倒序
        $tmap = Build-TitleMap
        $memList = $memList | Sort-Object -Property @{Expression={$_.time};Descending=$true} | Select-Object -First 500
        foreach ($mm in $memList) {
            $action = "无"; $notify = ""
            if ($tmap.ContainsKey($mm.grp)) {
                $g = $tmap[$mm.grp]; $action = $g.MemoryAction
                if ($action -match "Email") { $notify += "邮件 " }
                if ($g.ShowPopup) { $notify += "弹窗" }
            }
            if ($notify -eq "") { $notify = "—" }
            $dgM.Rows.Add(@($mm.grp, $mm.time, $mm.cur, $mm.lim, $(if ($mm.streak -eq "") { "—" } else { $mm.streak }), $action, $notify.Trim())) | Out-Null
        }
        # 进程消失：最近 500 条倒序
        $disList = $disList | Sort-Object -Property @{Expression={$_.time};Descending=$true} | Select-Object -First 500
        foreach ($dd in $disList) {
            $target = ""; if ($tmap.ContainsKey($dd.grp)) { $target = $tmap[$dd.grp].TargetExePath }
            $dgD.Rows.Add(@($dd.grp, $(if ($target -eq "") { "—" } else { $target }), $dd.time, $dd.notify, $dd.status)) | Out-Null
        }
        # V1.0.79.0：文件更新事件，最近 500 条倒序；key 形如「8|D:\...」，取 | 前序号映射到组名，取不到则显示原 key
        $fwList = $fwList | Sort-Object -Property @{Expression={$_.time};Descending=$true} | Select-Object -First 500
        foreach ($fe in $fwList) {
            $fk = [string]$fe.key
            $gname = $fk
            $bar = $fk.IndexOf('|')
            if ($bar -gt 0) {
                $prefix = $fk.Substring(0, $bar)
                $num = 0
                if ([int]::TryParse($prefix, [ref]$num) -and $num -lt $groups.Count) { $gname = [string]$groups[$num].ToolTitle }
            }
            $dgFw.Rows.Add(@($fe.type, $fe.time, $fe.path, ($gname + " · " + $fe.detail), $fe.result)) | Out-Null
        }
        # 摘要卡三个位置已满，文件事件总数显示在页签标题上
        $pageFw.Text = "文件更新事件 (" + $win.Tag.FwTotal + ")"
        # 摘要
        $restartGroups = ($rowsR | Where-Object { $_.cnt -gt 0 }).Count
        $lblSumRestart.Text = "累计发生重启的组：`n" + $restartGroups
        $lblSumMem.Text = "内存超限事件：`n共 " + $win.Tag.MemTotal + " 次（显示最近 " + $dgM.Rows.Count + " 条）"
        $lblSumDis.Text = "第三方程序消失事件：`n共 " + $win.Tag.DisTotal + " 次（显示最近 " + $dgD.Rows.Count + " 条）"
    }

    $btnRefresh.Add_Click({ Load-StatsData })
    $btnClose.Add_Click({ $win.Close() })
    $btnExport.Add_Click({
        $dlg = New-Object System.Windows.Forms.SaveFileDialog
        $dlg.Filter = "CSV 文件 (*.csv)|*.csv|所有文件 (*.*)|*.*"
        $dlg.Title = "导出统计为 CSV"
        $dlg.FileName = "ProcessMonitor_统计_" + (Get-Date -Format "yyyyMMdd_HHmmss") + ".csv"
        $dlg.DefaultExt = "csv"
        if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
            try {
                # V1.0.73.2：CSV 分节标题带上全量总数，避免导出后只看到最近 500 条被误当成总数
                $statTag = $win.Tag
                if (-not $statTag) { $statTag = @{ MemTotal = $dgM.Rows.Count; DisTotal = $dgD.Rows.Count; FwTotal = $dgFw.Rows.Count } }
                $csvEsc = { param($v) $s = [string]$v; if ($s -match '[",]') { '"' + ($s -replace '"','""') + '"' } else { $s } }
                $sb = New-Object System.Text.StringBuilder
                $sb.AppendLine("【重启统计】") | Out-Null
                $sb.AppendLine("监控组,目标程序,重启次数,最后重启时间,预警阈值,自动拉起") | Out-Null
                foreach ($row in $dgR.Rows) { $sb.AppendLine(($row.Cells | ForEach-Object { [string]$_.Value }) -join ",") | Out-Null }
                $sb.AppendLine("") | Out-Null
                $sb.AppendLine("【内存超限】共 " + $statTag.MemTotal + " 次，以下为最近 " + $dgM.Rows.Count + " 条") | Out-Null
                $sb.AppendLine("监控组,发生时间,当前内存(MB),上限(MB),连续次数,执行动作,通知方式") | Out-Null
                foreach ($row in $dgM.Rows) { $sb.AppendLine(($row.Cells | ForEach-Object { [string]$_.Value }) -join ",") | Out-Null }
                $sb.AppendLine("") | Out-Null
                $sb.AppendLine("【进程消失】共 " + $statTag.DisTotal + " 次，以下为最近 " + $dgD.Rows.Count + " 条") | Out-Null
                $sb.AppendLine("监控组,目标程序,消失时间,通知方式,状态") | Out-Null
                foreach ($row in $dgD.Rows) { $sb.AppendLine(($row.Cells | ForEach-Object { [string]$_.Value }) -join ",") | Out-Null }
                $sb.AppendLine("") | Out-Null
                $sb.AppendLine("【文件更新事件】共 " + $statTag.FwTotal + " 次，以下为最近 " + $dgFw.Rows.Count + " 条") | Out-Null
                $sb.AppendLine("类型,时间,文件,详情,通知结果") | Out-Null
                foreach ($row in $dgFw.Rows) { $sb.AppendLine(($row.Cells | ForEach-Object { & $csvEsc $_.Value }) -join ",") | Out-Null }
                [System.IO.File]::WriteAllText($dlg.FileName, $sb.ToString(), (New-Object System.Text.UTF8Encoding($true)))
                [System.Windows.Forms.MessageBox]::Show("已导出到：`n" + $dlg.FileName, "导出成功")
            } catch { [System.Windows.Forms.MessageBox]::Show("导出失败：" + $_, "错误") }
        }
    })

    Load-StatsData
    $win.ShowDialog() | Out-Null
}

$btnResetCount = New-Object System.Windows.Forms.Button; $btnResetCount.Text="重置计数"; $btnResetCount.Location=New-Object System.Drawing.Point(538,8); $btnResetCount.Size=New-Object System.Drawing.Size(66,26)
$btnSave   = New-Object System.Windows.Forms.Button; $btnSave.Text="保存配置";     $btnSave.Location=New-Object System.Drawing.Point(331,8); $btnSave.Size=New-Object System.Drawing.Size(66,26)
# V1.0.81.32：主按钮填主题蓝（Flat 填色，WinForms 可落地）；保存是最常用主操作
$btnSave.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnSave.BackColor = $script:ThemePrimary
$btnSave.ForeColor = [System.Drawing.Color]::White
$btnSave.FlatAppearance.BorderSize = 0
# V1.0.64「启动(后台)」按钮：本轮按需求隐藏（Visible=$false），预留后续开启；点击逻辑见下方 $btnLaunchH.Add_Click（仍保留）。
# 隐藏后其下方按钮整体上移 30px、主窗体高度 630→600，避免顶部留空隙。
$btnLaunchH = New-Object System.Windows.Forms.Button; $btnLaunchH.Text="启动(后台)"; $btnLaunchH.Location=New-Object System.Drawing.Point(12,200); $btnLaunchH.Size=New-Object System.Drawing.Size(96,26); $btnLaunchH.Visible=$false
$btnLaunchC = New-Object System.Windows.Forms.Button; $btnLaunchC.Text="启动(窗口)"; $btnLaunchC.Location=New-Object System.Drawing.Point(12,38); $btnLaunchC.Size=New-Object System.Drawing.Size(74,26)
$btnRestartC = New-Object System.Windows.Forms.Button; $btnRestartC.Text="重启(窗口)"; $btnRestartC.Location=New-Object System.Drawing.Point(89,38); $btnRestartC.Size=New-Object System.Drawing.Size(74,26)
$btnImport = New-Object System.Windows.Forms.Button; $btnImport.Text="导入配置";    $btnImport.Location=New-Object System.Drawing.Point(400,8); $btnImport.Size=New-Object System.Drawing.Size(66,26)
$btnExport = New-Object System.Windows.Forms.Button; $btnExport.Text="导出配置";    $btnExport.Location=New-Object System.Drawing.Point(469,8); $btnExport.Size=New-Object System.Drawing.Size(66,26)
$btnStop   = New-Object System.Windows.Forms.Button; $btnStop.Text="停止监控";     $btnStop.Location=New-Object System.Drawing.Point(166,38); $btnStop.Size=New-Object System.Drawing.Size(66,26)
$btnClose  = New-Object System.Windows.Forms.Button; $btnClose.Text="关闭程序";     $btnClose.Location=New-Object System.Drawing.Point(692,200); $btnClose.Size=New-Object System.Drawing.Size(84,26); $btnClose.Visible = $false  # V1.0.81.32：危险操作隐藏
$btnClose.ForeColor = $script:ThemeDanger
$btnOpenLogs = New-Object System.Windows.Forms.Button; $btnOpenLogs.Text="打开日志"; $btnOpenLogs.Location=New-Object System.Drawing.Point(316,38); $btnOpenLogs.Size=New-Object System.Drawing.Size(66,26)
$btnStats  = New-Object System.Windows.Forms.Button; $btnStats.Text="统计信息";     $btnStats.Location=New-Object System.Drawing.Point(385,38); $btnStats.Size=New-Object System.Drawing.Size(66,26)
$btnExit   = New-Object System.Windows.Forms.Button; $btnExit.Text="退出";         $btnExit.Location=New-Object System.Drawing.Point(586,38); $btnExit.Size=New-Object System.Drawing.Size(41,26)
# V1.0.81.32：危险操作（退出/关闭程序）标红，与主操作区分
$btnExit.ForeColor = $script:ThemeDanger
# V1.0.81.32：「启动(窗口)」参考「保存配置」主按钮配色（Flat 主题蓝 + 白字 + 无边框）
$btnLaunchC.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnLaunchC.BackColor = $script:ThemePrimary
$btnLaunchC.ForeColor = [System.Drawing.Color]::White
$btnLaunchC.FlatAppearance.BorderSize = 0
# V1.0.81.32 按钮主次分色：重启绿（实心）、退出红（实心），其余保持中性
foreach ($b in @($btnRestartC)) {
    if ($b) {
        $b.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
        $b.BackColor = $script:ThemeSuccess
        $b.ForeColor = [System.Drawing.Color]::White
        $b.FlatAppearance.BorderSize = 0
    }
}
if ($btnExit) {
    $btnExit.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnExit.BackColor = $script:ThemeDanger
    $btnExit.ForeColor = [System.Drawing.Color]::White
    $btnExit.FlatAppearance.BorderSize = 0
}
# V1.0.81.32 关于按钮（客户区 646，底缘 522+26=548 < 630 安全）
$btnAbout  = New-Object System.Windows.Forms.Button; $btnAbout.Text="关于";         $btnAbout.Location=New-Object System.Drawing.Point(542,38); $btnAbout.Size=New-Object System.Drawing.Size(41,26)
# V1.0.64「重启(后台)」按钮：本轮按需求隐藏（Visible=$false），预留后续开启；点击复用 Restart-Monitor -Mode Hidden
$btnRestartH = New-Object System.Windows.Forms.Button; $btnRestartH.Text="重启(后台)"; $btnRestartH.Location=New-Object System.Drawing.Point(692,200); $btnRestartH.Size=New-Object System.Drawing.Size(96,26); $btnRestartH.Visible=$false

# V1.0.81.32：15 个中性按钮统一 FlatStyle=Flat，与彩色主按钮同一渲染路径——
# 消除 Standard 按钮在 26px 高 + 9pt 字体 + 150% DPI 下文字视觉偏上的问题。
# 保留中性浅灰底 + 深色字 + 1px 边框（区别于彩色实心按钮的 BorderSize=0）。
# 不动字样/位置/尺寸/Click，也不覆盖已设色的彩色按钮。
$neutralBtns = @($btnBrowse, $btnAdd, $btnDel, $btnUp, $btnDown, $btnResetCount, $btnImport, $btnExport, $btnStop, $btnOpenLogs, $btnStats, $btnSettings, $btnHelp, $btnAbout)
foreach ($b in $neutralBtns) {
    if ($b) {
        $b.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
        $b.BackColor = [System.Drawing.Color]::FromArgb(240, 242, 245)
        $b.ForeColor = [System.Drawing.Color]::FromArgb(31, 41, 55)
        $b.FlatAppearance.BorderSize = 1
        $b.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(203, 213, 225)
    }
}

# V1.0.81.32 顶部运行概览卡：利用表格下方原空白区（表格底 474，开关原 494），
# 4 张只读 Label 显示"启用/总数、今日重启、运行中目标、状态"，数据复用 Update-StatusBar 已算好的值，零新增枚举。
$script:kpiLabels = @()
# V1.0.81.32 方案C：4 张 KPI 卡用 TableLayoutPanel 四列等分，随窗口均匀拉伸（替代方案B的首末锚定留缝）
$script:kpiTable = New-Object System.Windows.Forms.TableLayoutPanel
$script:kpiTable.Location = New-Object System.Drawing.Point(12, 68)  # V1.0.81.32：移到表格上方（原482在表格下方）
$script:kpiTable.Size = New-Object System.Drawing.Size(828, 66)  # V1.0.81.32：表格上方，宽随窗口
$script:kpiTable.ColumnCount = 4
$script:kpiTable.RowCount = 1
$script:kpiTable.Dock = [System.Windows.Forms.DockStyle]::None
for ($ci = 0; $ci -lt 4; $ci++) {
    [void]$script:kpiTable.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle([System.Windows.Forms.SizeType]::Percent, 25)))
}
[void]$script:kpiTable.RowStyles.Add((New-Object System.Windows.Forms.RowStyle([System.Windows.Forms.SizeType]::Percent, 100)))
$script:kpiTable.Margin = New-Object System.Windows.Forms.Padding(0)
$script:kpiTable.Padding = New-Object System.Windows.Forms.Padding(0)
$kpiDefs = @(
    @{ Name="kpiGroups";  Col=0; Label="启用 / 总组数"; TopColor=$script:ThemePrimary },
    @{ Name="kpiRestarts"; Col=1; Label="今日重启";    TopColor=$script:ThemeText2 },
    @{ Name="kpiRunning";  Col=2; Label="运行中目标"; TopColor=$script:ThemeSuccess },
    @{ Name="kpiStatus";   Col=3; Label="状态";        TopColor=$script:ThemeDanger }
)
foreach ($kd in $kpiDefs) {
    $card = New-Object System.Windows.Forms.Panel
    $card.Dock = [System.Windows.Forms.DockStyle]::Fill
    $card.Margin = New-Object System.Windows.Forms.Padding(4, 0, 4, 0)
    $card.BackColor = [System.Drawing.Color]::FromArgb(248, 250, 252)
    # V1.0.81.32：顶部彩色细线（3px）——蓝/灰/绿/红，对标设计稿卡片效果
    $topBar = New-Object System.Windows.Forms.Panel
    $topBar.Dock = [System.Windows.Forms.DockStyle]::Top
    $topBar.Height = 3
    $topBar.BackColor = $kd.TopColor
    $card.Controls.Add($topBar)
    # V1.0.81.32：开双缓冲，消除 DPI 缩放下 KPI 卡重绘残留的竖条纹（DoubleBuffered 是 Protected，用反射设）
    try {
        $prop = [System.Windows.Forms.Control].GetProperty("DoubleBuffered", [System.Reflection.BindingFlags]::Instance -bor [System.Reflection.BindingFlags]::NonPublic)
        if ($prop) { $prop.SetValue($card, $true, $null) }
    } catch { }
    $cap = New-Object System.Windows.Forms.Label
    $cap.Location = New-Object System.Drawing.Point(8, 6)
    $cap.Size = New-Object System.Drawing.Size(134, 18)
    $cap.Text = $kd.Label
    $cap.ForeColor = $script:ThemeText2
    $cap.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 8)
    $cap.AutoSize = $false
    $cap.UseCompatibleTextRendering = $false
    $val = New-Object System.Windows.Forms.Label
    $val.Location = New-Object System.Drawing.Point(8, 26)
    $val.Size = New-Object System.Drawing.Size(134, 32)
    $val.Text = "—"
    $val.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 15, [System.Drawing.FontStyle]::Bold)
    $val.AutoSize = $false
    $val.UseCompatibleTextRendering = $false
    $val.Tag = $kd.Name
    $card.Controls.Add($cap); $card.Controls.Add($val)
    [void]$script:kpiTable.Controls.Add($card, [int]$kd.Col, 0)
    $script:kpiLabels += $card
    # 同时把 Panel 与值 Label 设为脚本作用域变量：Controls.AddRange 用 $script:kpiXXX，
    # Update-StatusBar 用 $script:lblkpiXXX。两者缺一 KPI 卡就不显示。
    Set-Variable -Name $kd.Name -Value $card -Scope Script
    Set-Variable -Name ("lbl" + $kd.Name) -Value $val -Scope Script
}

# 「自动执行启动(窗口)」开关：勾选并保存后，下次打开本工具会自动执行「启动(窗口)」
$chkAutoStart = New-Object System.Windows.Forms.CheckBox
$chkAutoStart.Text = "自动执行启动(窗口)"
$chkAutoStart.Location = New-Object System.Drawing.Point(12, 556)
$chkAutoStart.Size = New-Object System.Drawing.Size(220, 20)
$chkAutoStart.Checked = $script:AutoStartWindow
$chkAutoStart.Add_CheckedChanged({
    param($s, $e)
    # 勾选/取消即时写入 config.json 顶层 AutoStartWindow（保留其余配置，仅更新该字段），无需再点“保存配置”
    Set-AutoStartPref -Value $s.Checked
})

# V1.0.53「退出时清理自有进程」开关：勾选并保存后，停止(窗口)/关闭程序 会终止本程序拉起的进程；
# 取消则保留孤儿（调试用）。外部进程（AutoStart=false）无论是否勾选都不终止。
$chkStopOwned = New-Object System.Windows.Forms.CheckBox
$chkStopOwned.Text = "退出时清理自有进程"
$chkStopOwned.Location = New-Object System.Drawing.Point(240, 556)
$chkStopOwned.Size = New-Object System.Drawing.Size(220, 20)
$chkStopOwned.Checked = $script:StopOwnedOnExit
$chkStopOwned.Add_CheckedChanged({
    param($s, $e)
    # 勾选/取消即时写入 config.json 顶层 StopOwnedOnExit（保留其余配置，仅更新该字段），无需再点“保存配置”
    Set-StopOwnedPref -Value $s.Checked
})

# 底部状态栏：监控状态指示灯 + 文本（监控状态/已运行/进程数/内存），由 timerStatus 每秒刷新
$picStatus = New-Object System.Windows.Forms.Label
$picStatus.Location = New-Object System.Drawing.Point(12, 582)
$picStatus.Size = New-Object System.Drawing.Size(14, 14)
$picStatus.BackColor = [System.Drawing.Color]::Gray
$picStatus.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle

$lblMonitorStatus = New-Object System.Windows.Forms.Label
$lblMonitorStatus.Location = New-Object System.Drawing.Point(32, 580)
$lblMonitorStatus.Size = New-Object System.Drawing.Size(640, 20)
$lblMonitorStatus.Text = "监控状态：未运行"

# V1.0.70 状态栏第 2 行：系统已开机时长 + 最近开机时间点（文本由 Update-StatusBar 刷新）
$lblSysUptime = New-Object System.Windows.Forms.Label
$lblSysUptime.Location = New-Object System.Drawing.Point(32, 600)
$lblSysUptime.Size = New-Object System.Drawing.Size(640, 20)
$lblSysUptime.ForeColor = [System.Drawing.Color]::DimGray
$lblSysUptime.Text = "已开机："

$form.Controls.AddRange(@($script:kpiTable) + @($picAvatar, $lblAppTitle, $lblAppTitleValue, $dgv, $btnHelp, $btnBrowse, $btnAdd, $btnSettings, $btnDel, $btnUp, $btnDown, $btnResetCount, $btnSave, $btnImport, $btnExport, $btnLaunchH, $btnLaunchC, $btnRestartC, $btnStop, $btnClose, $btnMonitor, $btnOpenLogs, $btnStats, $btnExit, $btnAbout, $btnRestartH, $chkAutoStart, $chkStopOwned, $picStatus, $lblMonitorStatus, $lblSysUptime))

# V1.0.81.32：工具栏按钮悬浮提示——四个"停"类按钮说清后果，降低误操作
$toolTip = New-Object System.Windows.Forms.ToolTip
$toolTip.SetToolTip($btnStop, "停止看门狗监控（已启动的目标程序不会被关闭）")
$toolTip.SetToolTip($btnLaunchC, "启动/停止窗口版监控；点「停止」会关闭本工具拉起的目标程序")
$toolTip.SetToolTip($btnClose, "停止监控 + 关闭所有监控目标 + 退出配置工具（影响最大，已隐藏）")
$toolTip.SetToolTip($btnExit, "关闭配置工具窗口，监控进程在后台继续运行")
$toolTip.SetToolTip($btnResetCount, "清零所有监控组的重启计数（下次 PM 重启也会清零）")
$toolTip.SetToolTip($btnDel, "删除选中的监控组；未点保存前关闭窗口可放弃")
$toolTip.SetToolTip($btnSave, "把当前表格的监控组与全局配置写入 config.json")

# ============ V1.0.81.32 方案B：主界面控件锚定（窗口缩放自适应）============
# 背景：主界面原有 0 处 Anchor，所有控件绝对坐标——窗口拉宽后右侧空出约 640px。
# 原则(V1.0.81.32)：工具栏按钮锚 Top+Left、状态栏锚 Bottom+Left+Right、指示灯/开关锚 Bottom+Left。
# ⚠️ 重名变量说明：btnExport/btnClose 在统计窗口(4164-4166)也定义过，但主界面定义在后(4389/4391)，
#    此处变量指向的是主界面实例；统计窗按钮在弹窗函数内另行局部定义，不受此处影响。
$anchorTopRight = [System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Right
$anchorBottomLeftRight = [System.Windows.Forms.AnchorStyles]::Bottom -bor [System.Windows.Forms.AnchorStyles]::Left -bor [System.Windows.Forms.AnchorStyles]::Right
$anchorBottomLeft = [System.Windows.Forms.AnchorStyles]::Bottom -bor [System.Windows.Forms.AnchorStyles]::Left
$anchorTopLeft = [System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Left
$anchorTopLeftRight = [System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Left -bor [System.Windows.Forms.AnchorStyles]::Right

# 右侧按钮栏（18 个，含 2 个隐藏按钮）——锚右上，始终贴窗口右侧
$rightButtons = @($btnSettings, $btnHelp, $btnDel, $btnUp, $btnDown, $btnResetCount, $btnSave, $btnLaunchH, $btnLaunchC, $btnRestartC, $btnImport, $btnExport, $btnStop, $btnClose, $btnOpenLogs, $btnStats, $btnExit, $btnAbout, $btnRestartH)
foreach ($b in $rightButtons) { if ($b) { $b.Anchor = $anchorTopLeft } }  # V1.0.81.32：工具栏从左排

# 顶部按钮（浏览/添加/监视器）——锚右上，跟随窗口右移
foreach ($b in @($btnBrowse, $btnAdd, $btnMonitor)) { if ($b) { $b.Anchor = $anchorTopLeft } }  # V1.0.81.32

# 底部状态栏文字区——锚底+左右，跟随窗口变宽
foreach ($l in @($lblMonitorStatus, $lblSysUptime)) { if ($l) { $l.Anchor = $anchorBottomLeftRight } }

# 指示灯与两个开关——锚底左，缩窗时贴在状态栏上方
foreach ($c in @($picStatus, $chkAutoStart, $chkStopOwned)) { if ($c) { $c.Anchor = $anchorBottomLeft } }

# KPI 卡：方案C——TableLayoutPanel 四列等分，锚四边随窗口均匀拉伸（不再用方案B的首末锚定留缝）
if ($script:kpiTable) { $script:kpiTable.Anchor = $anchorTopLeftRight }

# 应用标题与 logo——保持左上（默认锚左上，无需显式设置）
# ============================================================================

# 脚本作用域引用，供状态刷新函数 Update-StatusBar 使用
$script:lblMonitorStatus = $lblMonitorStatus
$script:picStatus = $picStatus
$script:lblSysUptime = $lblSysUptime

# 底部状态栏每 3 秒刷新（单次枚举共享快照，避免高频 WMI 枚举拖慢 UI）
$timerStatus = New-Object System.Windows.Forms.Timer
$timerStatus.Interval = 3000
$timerStatus.Add_Tick({ Update-StatusBar })
$timerStatus.Start()

# 后台进程快照采集：WMI 枚举在独立 Runspace/线程进行，UI 线程仅做渲染，彻底消除编辑/输入卡顿
Start-SnapshotCollector
$form.Add_FormClosing({ Stop-SnapshotCollector })

$btnBrowse.Add_Click({
    if ($dgv.SelectedRows.Count -eq 0) { [System.Windows.Forms.MessageBox]::Show("请先选中一行", "提示"); return }
    $dlg = New-Object System.Windows.Forms.OpenFileDialog
    $dlg.Filter = "可执行文件 (*.exe)|*.exe|所有文件 (*.*)|*.*"
    $dlg.Title = "选择要监控的程序"
    if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        $idx = $dgv.SelectedRows[0].Index
        $dt.Rows[$idx]["TargetExePath"] = $dlg.FileName
    }
})
$btnAdd.Add_Click({
    $r = $dt.NewRow()
    $r.ToolTitle="新监控组";     $r.Enabled=$true; $r.TargetExePath=""; $r.Arguments=""; $r.PollIntervalSeconds=60; $r.ProcessNameMatch=""; $r.RunHidden=$false; $r.AlertOnRestart=$false; $r.AlertThreshold=1; $r.ScheduledRestartEnabled=$false; $r.AutoStart=$true; $r.MemoryLimitMB=0; $r.MemoryAction="无"; $r.RestartCount=0; $r.ShowPopup=$false
    $dt.Rows.Add($r)
})
$btnDel.Add_Click({
    if ($dgv.SelectedRows.Count -eq 0) {
        [System.Windows.Forms.MessageBox]::Show("请先选中一行。", "删除选中", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information)
        return
    }
    # V1.0.81.2：删除前人工确认——列出将删的组名+路径，说明后果与「未保存可放弃」
    $labels = @($dgv.SelectedRows | ForEach-Object {
        $t = ""; $p = ""
        try { $t = [string]$_.Cells['ToolTitle'].Value } catch { }
        try { $p = [string]$_.Cells['TargetExePath'].Value } catch { }
        if (-not $t) { $t = "(未命名组)" }
        if ($p) { "$t($p)" } else { $t }
    })
    $cnt = $labels.Count
    $show = Format-DeleteConfirmNames -Names $labels -MaxShow 5
    $msg = "确定删除选中的 $cnt 个监控组？`n`n将删除：$show`n`n删除后这些组将不再被监控，也不会自动重启。`n改动尚未写入配置文件——未点「保存配置」前关闭窗口可放弃本次删除。"
    $ans = [System.Windows.Forms.MessageBox]::Show($msg, "确认删除", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
    if ($ans -ne [System.Windows.Forms.DialogResult]::Yes) { return }
    # 逆序删除，避免索引错位
    $idxs = @($dgv.SelectedRows | ForEach-Object { $_.Index } | Sort-Object -Descending)
    foreach ($ix in $idxs) { $dt.Rows.RemoveAt($ix) }
})
# V1.0.81.32：右键「重启此任务」——关掉该组已拉起进程，再按当前界面配置单独拉起并写 launched.json。
# 关键：只动选中组；按 AutoStart + launched PID 过滤，保留手动实例；不重启监控进程、不影响其它组。
$script:MenuRestartTask.Add_Click({
    if ($dgv.SelectedRows.Count -eq 0) {
        [System.Windows.Forms.MessageBox]::Show("请先选中一行。", "重启此任务", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information)
        return
    }
    $allGroups = @(Get-GroupsFromTable)
    $rows = @($dgv.SelectedRows | Sort-Object Index)
    $targets = @()
    foreach ($r in $rows) { if ($r.Index -ge 0 -and $r.Index -lt $allGroups.Count) { $targets += $allGroups[$r.Index] } }
    if ($targets.Count -eq 0) { return }
    $names = @($targets | ForEach-Object { [string]$_.ToolTitle })
    $prompt = Get-SingleTaskPrompt -Action Restart -GroupName ($names -join '、') -Count $targets.Count
    $ans = [System.Windows.Forms.MessageBox]::Show($prompt, "重启此任务", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
    if ($ans -ne [System.Windows.Forms.DialogResult]::Yes) { return }

    # V1.0.81.32：置抑制标志——在关进程前让 PM 让位，避免其把主动关闭误判为崩溃重启。
    $suppressKeys = @($targets | ForEach-Object { Get-LaunchedStateKey -Group $_ } | Where-Object { $_ })
    Set-GroupRestartSuppress -Keys $suppressKeys -TtlSeconds 30
    # launched 权威 PID 表
    $launchedFile = Join-Path $ConfigDir "monitor.launched.json"
    $launchedMap = @{}
    if (Test-Path -LiteralPath $launchedFile) {
        try {
            $o = Get-Content -Path $launchedFile -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($o -and $o.PSObject.Properties) {
                foreach ($prop in $o.PSObject.Properties) {
                    $vals = @(); foreach ($v in $prop.Value) { if ($v -match '^\d+$') { $vals += [int]$v } }
                    if ($vals.Count -gt 0) { $launchedMap[$prop.Name] = $vals }
                }
            }
        } catch { $launchedMap = @{} }
    }
    $wmiAll = @(Get-CimInstance -ClassName Win32_Process -Property Name, ProcessId, ExecutablePath -ErrorAction SilentlyContinue)
    $wmiById = @{}; foreach ($w in $wmiAll) { if ($w.ProcessId) { $wmiById[$w.ProcessId] = $w } }

    $stopPids = [System.Collections.Generic.List[int]]::new()
    $restarted = 0
    foreach ($g in $targets) {
        if (-not $g.TargetExePath) { continue }
        $lkey = Get-LaunchedStateKey -Group $g
        $lpids = @(); if ($launchedMap.ContainsKey($lkey)) { $lpids = @($launchedMap[$lkey]) }
        $matched = @(Find-TargetProcesses -Group $g -wmiAll $wmiAll -wmiById $wmiById)
        foreach ($pidv in @(Select-GroupStopPids -Group $g -LaunchedPids $lpids -MatchedProcesses $matched)) { [void]$stopPids.Add($pidv) }
    }
    $killed = 0
    if ($stopPids.Count -gt 0) { $killed = Stop-ProcessTree -RootPids $stopPids.ToArray() }
    Start-Sleep -Milliseconds 700
    foreach ($g in $targets) {
        if (-not $g.TargetExePath -or -not (Test-Path -LiteralPath $g.TargetExePath)) { continue }
        try {
            $np = Start-GroupTarget -Group $g
            if ($np -and $np.Id -gt 0) { Add-LaunchedPidForGroup -Key (Get-LaunchedStateKey -Group $g) -ProcessId $np.Id; $restarted++ }
        } catch { }
    }
    # 拉起完成，清除抑制标志，让 PM 恢复正常巡检
    Clear-GroupRestartSuppress -Keys $suppressKeys
    try { Write-Log -Message ("单任务重启：关闭 {0} 个进程，重新拉起 {1} 个（组：{2}）" -f $killed, $restarted, ($names -join '、')) } catch { }
    [System.Windows.Forms.MessageBox]::Show("已重启 $restarted 个任务（关闭 $killed 个旧进程）。`n`n其它任务与监控进程不受影响。", "重启完成")
})

# V1.0.81.32：右键「停用此任务」——关掉该组已拉起进程，把 Enabled 置 false 并保存配置。
$script:MenuDisableTask.Add_Click({
    if ($dgv.SelectedRows.Count -eq 0) {
        [System.Windows.Forms.MessageBox]::Show("请先选中一行。", "停用此任务", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information)
        return
    }
    $allGroups = @(Get-GroupsFromTable)
    $rows = @($dgv.SelectedRows | Sort-Object Index)
    $targets = @()
    foreach ($r in $rows) { if ($r.Index -ge 0 -and $r.Index -lt $allGroups.Count) { $targets += $allGroups[$r.Index] } }
    if ($targets.Count -eq 0) { return }
    $names = @($targets | ForEach-Object { [string]$_.ToolTitle })
    $prompt = Get-SingleTaskPrompt -Action Disable -GroupName ($names -join '、') -Count $targets.Count
    $ans = [System.Windows.Forms.MessageBox]::Show($prompt, "停用此任务", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
    if ($ans -ne [System.Windows.Forms.DialogResult]::Yes) { return }

    $launchedFile = Join-Path $ConfigDir "monitor.launched.json"
    $launchedMap = @{}
    if (Test-Path -LiteralPath $launchedFile) {
        try {
            $o = Get-Content -Path $launchedFile -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($o -and $o.PSObject.Properties) {
                foreach ($prop in $o.PSObject.Properties) {
                    $vals = @(); foreach ($v in $prop.Value) { if ($v -match '^\d+$') { $vals += [int]$v } }
                    if ($vals.Count -gt 0) { $launchedMap[$prop.Name] = $vals }
                }
            }
        } catch { $launchedMap = @{} }
    }
    $wmiAll = @(Get-CimInstance -ClassName Win32_Process -Property Name, ProcessId, ExecutablePath -ErrorAction SilentlyContinue)
    $wmiById = @{}; foreach ($w in $wmiAll) { if ($w.ProcessId) { $wmiById[$w.ProcessId] = $w } }
    $stopPids = [System.Collections.Generic.List[int]]::new()
    foreach ($g in $targets) {
        if (-not $g.TargetExePath) { continue }
        $lkey = Get-LaunchedStateKey -Group $g
        $lpids = @(); if ($launchedMap.ContainsKey($lkey)) { $lpids = @($launchedMap[$lkey]) }
        $matched = @(Find-TargetProcesses -Group $g -wmiAll $wmiAll -wmiById $wmiById)
        foreach ($pidv in @(Select-GroupStopPids -Group $g -LaunchedPids $lpids -MatchedProcesses $matched)) { [void]$stopPids.Add($pidv) }
    }
    $killed = 0
    if ($stopPids.Count -gt 0) { $killed = Stop-ProcessTree -RootPids $stopPids.ToArray() }
    # 把选中行 Enabled 置 false（逆序按行索引），再保存落盘
    foreach ($r in @($rows | Sort-Object Index -Descending)) { if ($r.Index -ge 0) { $dt.Rows[$r.Index]["Enabled"] = $false } }
    $saved = Save-Current
    try { Write-Log -Message ("单任务停用：关闭 {0} 个进程，已停用 {1} 个组（{2}）" -f $killed, $targets.Count, ($names -join '、')) } catch { }
    $tail = if ($saved) { "配置已保存。" } else { "配置保存失败，请手动点「保存配置」。" }
    [System.Windows.Forms.MessageBox]::Show("已停用 $($targets.Count) 个任务（关闭 $killed 个进程）。`n$tail`n`n需重新启用时，勾选该行的「启用」并保存即可。", "停用完成")
})

$btnUp.Add_Click({ Move-SelectedRows -dir -1 })
$btnDown.Add_Click({ Move-SelectedRows -dir 1 })
# V1.0.71：键盘快捷键 Ctrl+↑ / Ctrl+↓ 移动选中行（沿用 Move-SelectedRows，拦截默认行导航）
$dgv.Add_KeyDown({
    param($sender, $e)
    if ($e.Control -and -not $e.Alt -and -not $e.Shift) {
        if ($e.KeyCode -eq [System.Windows.Forms.Keys]::Up) {
            $e.Handled = $true; $e.SuppressKeyPress = $true; Move-SelectedRows -dir -1
        } elseif ($e.KeyCode -eq [System.Windows.Forms.Keys]::Down) {
            $e.Handled = $true; $e.SuppressKeyPress = $true; Move-SelectedRows -dir 1
        }
    }
})
$btnResetCount.Add_Click({
    for ($i = 0; $i -lt $dt.Rows.Count; $i++) { $dt.Rows[$i]["RestartCount"] = 0 }
    $state = @{}
    for ($i = 0; $i -lt $dt.Rows.Count; $i++) { $state[[string]$i] = 0 }
    Save-State -State $state
    [System.Windows.Forms.MessageBox]::Show("已清空所有组的重启计数。", "重置成功")
})
$btnStats.Add_Click({ Show-StatisticsWindow })
$btnSave.Add_Click({ Save-Current | Out-Null })
$btnExport.Add_Click({
    $dlg = New-Object System.Windows.Forms.SaveFileDialog
    $dlg.Filter = "配置文件 (*.json)|*.json|所有文件 (*.*)|*.*"
    $dlg.Title = "导出配置为 JSON 文件"
    $dlg.FileName = Get-ExportDefaultFileName
    $dlg.InitialDirectory = $ExportDir
    $dlg.DefaultExt = "json"
    if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        try {
            Export-ConfigFile -Path $dlg.FileName
            [System.Windows.Forms.MessageBox]::Show("已导出配置到：$($dlg.FileName)", "导出成功")
        } catch {
            [System.Windows.Forms.MessageBox]::Show("导出失败：$_", "错误")
        }
    }
})
$btnImport.Add_Click({
    $dlg = New-Object System.Windows.Forms.OpenFileDialog
    $dlg.Filter = "配置文件 (*.json)|*.json|所有文件 (*.*)|*.*"
    $dlg.Title = "选择要导入的配置文件"
    $dlg.InitialDirectory = $ExportDir
    if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        # V1.0.81.32：先预览文件内容（只读，不改状态），展示将导入的组数与标题，再确认覆盖
        $preview = Get-ConfigPreview -Path $dlg.FileName
        if (-not $preview.Ok) {
            [System.Windows.Forms.MessageBox]::Show("无法读取配置文件：$($preview.Error)", "导入预览失败", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error)
            return
        }
        $sample = @($preview.Titles | Select-Object -First 8) -join "`n· "
        if ($preview.Count -gt 8) { $sample += "`n· ... 及其余 $($preview.Count - 8) 组" }
        $pmsg = "导入预览：`n`n· 文件：$($dlg.FileName)`n· 应用标题：$($preview.AppTitle)`n· 监控组数：$($preview.Count)`n· 组名：`n· $sample`n`n"
        if ($dt.Rows.Count -gt 0) { $pmsg += "导入将覆盖当前表格中的全部 $($dt.Rows.Count) 组，是否继续？" }
        else { $pmsg += "是否导入以上配置？" }
        $ans = [System.Windows.Forms.MessageBox]::Show($pmsg, "确认导入", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
        if ($ans -ne [System.Windows.Forms.DialogResult]::Yes) { return }
        try {
            Import-ConfigFile -Path $dlg.FileName
            $emailOn = if ($script:EmailConfig.Enabled) { "已启用 (SMTP: $($script:EmailConfig.SmtpServer):$($script:EmailConfig.Port))" } else { "未启用" }
            $summary = "已导入并写入 config/config.json：$($dlg.FileName)`n`n" +
                       "· 应用标题：$($script:AppTitle)`n" +
                       "· 监控检测程序：$($dt.Rows.Count) 组`n" +
                       "· 邮件设置：$emailOn" +
                       "`n`n配置已立即生效，无需再点保存配置按钮即可生效。"
            [System.Windows.Forms.MessageBox]::Show($summary, "导入成功")
        } catch {
            [System.Windows.Forms.MessageBox]::Show("导入失败：$_", "错误")
        }
    }
})
$btnLaunchH.Add_Click({
    if ($btnLaunchH.Text -eq "启动(后台)") {
        # 避免与窗口版并存：若窗口版正在运行，先提示停止窗口版
        if ($btnLaunchC.Text -eq "停止(窗口)") {
            [System.Windows.Forms.MessageBox]::Show("窗口版监控正在运行，请先点击「停止(窗口)」再启动后台监控。", "提示")
            return
        }
        if (-not (Save-Current -Silent)) { return }
        Clear-StopSignal
        $vbs = Join-Path $BaseDir "run-hidden.vbs"
        if (Test-Path $vbs) {
            Start-Process "wscript.exe" -ArgumentList "`"$vbs`""
            if ($script:monitorActiveRef) { $script:monitorActiveRef.Value = $true }
            # 切换为停止态，并禁用「启动(窗口)」避免误触再拉起窗口版造成并存
            $btnLaunchH.Text = "停止(后台)"
            $btnLaunchC.Enabled = $false
        } else { [System.Windows.Forms.MessageBox]::Show("未找到 run-hidden.vbs", "错误") }
    } else {
        # 停止后台：写入 monitor.stop，主循环下一轮检测前优雅退出（已启动程序不会被关闭）
        $stopFile = Join-Path $BaseDir "monitor.stop"
        try { New-Item -Path $stopFile -ItemType File -Force | Out-Null } catch { }
        if ($script:monitorActiveRef) { $script:monitorActiveRef.Value = $false }
        $btnLaunchH.Text = "启动(后台)"
        $btnLaunchC.Enabled = $true
        [System.Windows.Forms.MessageBox]::Show("已发送停止信号，后台监控进程将退出（已启动的程序不会被关闭）。`n停止文件：$stopFile", "停止(后台)")
    }
})
$btnLaunchC.Add_Click({
    if ($btnLaunchC.Text -eq "启动(窗口)") {
        # 避免与后台版并存：若后台版正在运行，先提示停止后台
        if ($btnLaunchH.Text -eq "停止(后台)") {
            [System.Windows.Forms.MessageBox]::Show("后台监控正在运行，请先点击「停止(后台)」再启动窗口版监控。", "提示")
            return
        }
        Start-MonitorWindow | Out-Null
    } else {
        Stop-MonitorWindow | Out-Null
    }
})
$btnRestartC.Add_Click({
    # V1.0.64 重启(窗口)：先确认，避免误触
    $ans = [System.Windows.Forms.MessageBox]::Show(
        "确定重启窗口版监控？`n重启将先停止窗口版监控（已拉起的监控程序会被关闭），再以窗口模式重新拉起（目标程序重新启动），并自动应用当前最新配置。`n此过程监控会短暂中断（约数秒，最长 5 秒），目标程序也会被短暂关闭后重启。",
        "重启窗口版监控",
        [System.Windows.Forms.MessageBoxButtons]::YesNo,
        [System.Windows.Forms.MessageBoxIcon]::Question)
    if ($ans -ne [System.Windows.Forms.DialogResult]::Yes) { return }
    # V1.0.72.0 手动重启(窗口) 通知邮件：成功与失败均发送（复用「邮件预警」SMTP），开关见「设置→邮件预警→手动重启通知」
    # 失败时的弹框由 Restart-Monitor 内部 catch 负责（此处不再重复弹框，避免双重弹窗）
    $ok = Restart-Monitor -Mode Window
    if ($script:ManualRestartNotify -eq $true) {
        $groups = @()
        try { foreach ($g in $script:Groups) { if ([bool]$g.AutoStart -eq $true) { $groups += [string]$g.ToolTitle } } } catch { }
        $detail = if ($groups.Count -gt 0) { "受影响目标组（AutoStart）: " + ($groups -join " / ") } else { "（无 AutoStart 组，本次未拉起目标程序）" }
        if ($ok) {
            $r = Send-ManualRestartNotifyEmail -EventLabel "手动重启(窗口)" -Summary "手动重启(窗口)已完成，监控已按最新配置重新拉起。" -DetailLines $detail -NotifyTo ([string]$script:ManualRestartNotifyTo) -NotifySubjectPrefix ([string]$script:ManualRestartNotifyPrefix)
        } else {
            $r = Send-ManualRestartNotifyEmail -EventLabel "手动重启(窗口)失败" -Summary "手动重启(窗口)失败，监控未成功重启。请检查配置（程序路径/启动参数）与目标程序状态。" -DetailLines $detail -NotifyTo ([string]$script:ManualRestartNotifyTo) -NotifySubjectPrefix ([string]$script:ManualRestartNotifyPrefix)
        }
        if ($r -ne "ok") { try { Write-Log -Message ("手动重启(窗口)通知邮件发送失败: " + $r) -Level WARN } catch { } }
    }
})
$btnRestartH.Add_Click({
    # V1.0.64 重启(后台)（当前隐藏，预留）：确认后重启为后台模式
    $ans = [System.Windows.Forms.MessageBox]::Show(
        "确定重启后台版监控？`n重启过程中监控会短暂中断（约数秒），期间目标程序仍由自身运行、不会被关闭。`n重启后将以后台(无窗口)模式重新拉起监控。",
        "重启后台版监控",
        [System.Windows.Forms.MessageBoxButtons]::YesNo,
        [System.Windows.Forms.MessageBoxIcon]::Question)
    if ($ans -ne [System.Windows.Forms.DialogResult]::Yes) { return }
    Restart-Monitor -Mode Hidden | Out-Null
})
$btnExit.Add_Click({
    # V1.0.81.32：未保存关窗提醒——只在确实有改动时才追加提示，不改原有退出确认流程
    try {
        $curFp = Get-ConfigFingerprint -Groups (Get-GroupsFromTable)
        $curGlobalFp = Get-GlobalFingerprint -Config (Get-CurrentGlobalConfig)
        $globalDirty = Test-ConfigUnsaved -CurrentFp $curGlobalFp -SavedFp $script:SavedGlobalFingerprint
        if ((Test-ConfigUnsaved -CurrentFp $curFp -SavedFp $script:SavedConfigFingerprint) -or $globalDirty) {
            $prompt = if ($globalDirty) { "全局配置（邮件/标题/日报/定时等）或监控组配置已修改但尚未保存。`n`n现在退出会丢失这些改动。`n`n是否仍要退出？" } else { Get-UnsavedClosePrompt -GroupCount $dt.Rows.Count }
            $ans2 = [System.Windows.Forms.MessageBox]::Show($prompt, "未保存的改动", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Warning)
            if ($ans2 -ne [System.Windows.Forms.DialogResult]::Yes) { return }
        }
    } catch { }
    $running = ($script:MonitorProcess -and -not $script:MonitorProcess.HasExited)
    $msg = "确定要退出 ProcessMonitor 配置工具吗？"
    if ($running) { $msg = "窗口版监控正在运行，退出后监控进程仍会继续工作。`n`n是否继续退出？" }
    $ans = [System.Windows.Forms.MessageBox]::Show($msg, "确认退出", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
    if ($ans -eq [System.Windows.Forms.DialogResult]::Yes) {
        $script:AllowClose = $true
        $form.Close()
    }
})
$btnHelp.Add_Click({ Show-HelpDialog })
$btnAbout.Add_Click({ Show-AboutDialog })
$btnSettings.Add_Click({ Show-SettingsDialog })
$btnMonitor.Add_Click({ Show-MonitorWindow })
$btnOpenLogs.Add_Click({
    # V1.0.81.32：内置日志查看器（可用"打开目录"按钮回到 explorer）
    if (Test-Path $LogsDir) { Show-LogViewer }
    else { [System.Windows.Forms.MessageBox]::Show("日志目录不存在：$LogsDir", "提示") }
})
$btnStop.Add_Click({
    # V1.0.81.32：停止监控补确认——原无确认，误点会停掉守护而界面无明显反馈
    $ansStop = [System.Windows.Forms.MessageBox]::Show("将停止看门狗监控。`n已启动的目标程序不会被关闭，配置工具也不退出。`n`n继续停止？", "停止监控", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
    if ($ansStop -ne [System.Windows.Forms.DialogResult]::Yes) { return }
    # 创建停止文件，正在运行的监控循环会在下一轮检测前优雅退出（已启动程序不会被关闭）
    $stopFile = Join-Path $BaseDir "monitor.stop"
    try { New-Item -Path $stopFile -ItemType File -Force | Out-Null } catch { }
    $script:MonitorProcess = $null
    if ($script:monitorActiveRef) { $script:monitorActiveRef.Value = $false }
    Sync-LaunchCButton
    # 全局停止信号也会停掉后台实例，同步复位「启动(后台)」按钮与「启动(窗口)」可用性
    if ($btnLaunchH) { $btnLaunchH.Text = "启动(后台)" }
    if ($btnLaunchC) { $btnLaunchC.Enabled = $true }
    [System.Windows.Forms.MessageBox]::Show("已发送停止信号，监控进程将退出（已启动的程序不会被关闭）。`n停止文件：$stopFile", "停止监控")
})
$btnClose.Add_Click({
    # V1.0.81.32：未保存关窗提醒（与「退出」同口径）
    try {
        $curFp2 = Get-ConfigFingerprint -Groups (Get-GroupsFromTable)
        $curGlobalFp2 = Get-GlobalFingerprint -Config (Get-CurrentGlobalConfig)
        $globalDirty2 = Test-ConfigUnsaved -CurrentFp $curGlobalFp2 -SavedFp $script:SavedGlobalFingerprint
        if ((Test-ConfigUnsaved -CurrentFp $curFp2 -SavedFp $script:SavedConfigFingerprint) -or $globalDirty2) {
            $prompt2 = if ($globalDirty2) { "全局配置（邮件/标题/日报/定时等）或监控组配置已修改但尚未保存。`n`n现在退出会丢失这些改动。`n`n是否仍要退出？" } else { Get-UnsavedClosePrompt -GroupCount $dt.Rows.Count }
            $ans2 = [System.Windows.Forms.MessageBox]::Show($prompt2, "未保存的改动", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Warning)
            if ($ans2 -ne [System.Windows.Forms.DialogResult]::Yes) { return }
        }
    } catch { }
    $ans = [System.Windows.Forms.MessageBox]::Show("将停止监控、关闭所有已启动的监控目标程序，并退出本工具。是否继续？", "确认关闭", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
    if ($ans -ne [System.Windows.Forms.DialogResult]::Yes) { return }
    $killed = Stop-MonitoredPrograms
    [System.Windows.Forms.MessageBox]::Show("已关闭 $killed 个监控目标程序，并停止监控。", "关闭完成")
    $script:AllowClose = $true
    $form.Close()
})

# V1.0.81.32：窗口几何启动恢复——读回上次尺寸/位置；越屏(拔显示器)则保留尺寸但居中
try {
    $savedGeo = Load-MainWindowGeometry -Path $ConfigFile
    if ($null -ne $savedGeo) {
        $screenRects = @([System.Windows.Forms.Screen]::AllScreens | ForEach-Object { $_.WorkingArea })
        $onScreen = Test-GeometryOnScreen -X $savedGeo.X -Y $savedGeo.Y -Width $savedGeo.Width -Height $savedGeo.Height -ScreenRects $screenRects
        $form.Size = New-Object System.Drawing.Size([int]$savedGeo.Width, [int]$savedGeo.Height)
        if ($onScreen) {
            $form.StartPosition = "Manual"
            $form.Location = New-Object System.Drawing.Point([int]$savedGeo.X, [int]$savedGeo.Y)
        }
        if ($savedGeo.WindowState -eq "Maximized") { $form.WindowState = [System.Windows.Forms.FormWindowState]::Maximized }
    }
} catch { }

[void]$form.ShowDialog()


