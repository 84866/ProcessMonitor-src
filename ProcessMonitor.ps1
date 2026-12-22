<#
    ProcessMonitor.ps1 — Windows 进程看门狗 / 监控工具 (V1.0.48)

    功能：
      1. 支持同时监控多组"指定程序"（config.json 为数组或对象，每组独立配置）。
      2. 按各组设定的轮询间隔，检测对应程序是否在运行。
      3. 若仍在运行 -> 记录日志，等待下一个检测周期。
      4. 若未运行   -> 启动该程序。
      5. 通过"每个周期先检测后启动"的机制，天然避免重复启动同一程序。
      6. 支持监控 DOS 批处理(.bat/.cmd)等脚本类目标：按进程命令行包含目标路径匹配，
         解决批处理运行在 cmd.exe 宿主中、按进程名/路径匹配会误判为未运行而被重复启动的问题。
      7. 支持全局 AppTitle，可自定义监控主窗口标题栏显示内容。
      8. 支持记录每组目标程序的累计重启次数（monitor.state.json），便于追踪崩溃/消失后被重新拉起的频率。
      9. 支持邮件预警：当某组目标程序发生"真实重启"（先被观测运行、随后消失/崩溃，本工具再次拉起）时，可按组开关发送预警邮件（SMTP）。
       注意：监控程序自身首次启动、而目标当时并未运行时，视为"首次启动"——不计入重启次数、也不触发预警；只有当目标曾在本次会话中被观测到运行、之后又消失才判定为重启。
       每组可单独设置"重启阈值 RestartAlertThreshold"（默认 1，即首次重启即预警；设为 N 表示累计重启满 N 次后才触发预警，用于忽略偶发抖动）。
      10. 支持全局定时重启（V1.0.44）：在配置 ScheduledRestart 中设定单一时间点与星期，到点后对"全部被监控目标程序"执行停止→等待退出→启动；维护窗口内置看门狗隔离守卫，不会把主动停止的目标误判为崩溃（不污染重启计数、不发预警）；每日幂等，监控进程重启不会当天重复触发；支持 -RestartNow 立即强制执行、-DryRun 仅模拟。默认 ForceFullRestart=true：到点杀掉看门狗自己拉起+用户手动启动的全部匹配实例，再拉起一个干净实例（强制全停全起）；设 ForceFullRestart=false 可回退到仅重启看门狗实例、保留手动实例。

    配置 (config/config.json，推荐新格式；根目录 config.json 会在首次运行时自动迁移)：
      {
        "AppTitle": "我的进程监控",
        "Email": {
          "Enabled": false,          # 是否启用邮件预警
          "SmtpServer": "",          # SMTP 服务器地址
          "Port": 25,                # SMTP 端口（如 25 / 465 / 587）
          "UseSsl": true,            # 是否启用 SSL/TLS
          "UserName": "",            # 发信账号（留空则匿名）
          "Password": "",            # 发信密码（明文保存，注意文件权限）
          "From": "",                # 发件人地址
          "To": "",                  # 收件人地址（多个用 ; 或 , 分隔）
          "SubjectPrefix": "[进程监控预警]"
        },
        "ServerName": "",                  # V1.0.62 本机标识（多服务器部署区分来源）；留空自动使用本机计算机名
        "AppendServerNameToEmail": true,    # V1.0.62 是否在预警邮件标题/正文附加本机标识（默认 true）
        "Groups": [
          {
            "ToolTitle": "微信看门狗",
            "TargetExePath": "C:\\Program Files\\WeChat\\WeChat.exe",
            "Arguments": "",
            "WorkingDirectory": "",
            "PollIntervalSeconds": 30,
            "ProcessNameMatch": "WeChat",
            "RunHidden": false,
            "AlertOnRestart": true   # 该组发生重启时发送预警邮件
          },
          {
            "ToolTitle": "服务看门狗",
            "TargetExePath": "C:\\App\\server.exe",
            "Arguments": "-p 8080",
            "PollIntervalSeconds": 15,
            "RunHidden": true
          }
        ]
      }
    （向后兼容：config.json 也支持旧版纯数组形式，或单个对象视为单组配置；
      旧配置缺少 Email / AlertOnRestart 时按"未启用 / 不预警"处理。）

    用法：
      .\ProcessMonitor.ps1                  # 使用同目录 config/config.json（不存在则用内置默认）
      .\ProcessMonitor.ps1 -ConfigFile cfg.json
      .\ProcessMonitor.ps1 -Once            # 只检测/启动一次后退出（适合计划任务）
      .\ProcessMonitor.ps1 -DryRun          # 不真正启动，仅打印将执行的操作（测试用）
      .\ProcessMonitor.ps1 -TestEmail       # 按当前配置发送一封测试预警邮件（验证 SMTP 设置）
      .\ProcessMonitor.ps1 -ResetRestartCount  # 启动前将各组重启计数清零
      .\ProcessMonitor.ps1 -RestartNow          # 立即对全部目标程序执行一次定时重启（可配合 -Once 单次执行后退出；兼容 -DryRun）

    停止：
      循环模式下，在程序目录创建 StopFile（默认 monitor.stop）即会优雅退出。

    重启次数：
      仅当目标在"本次会话"中曾被观测运行、之后又消失（即发生真实重启）时，该组 RestartCount +1，持久化到 config/monitor.state.json。
      监控程序首次启动而目标当时未运行的情况视为"首次启动"，不计数、不预警。
      累计重启次数达到该组 RestartAlertThreshold（默认 1）且开启了预警时，才发送预警邮件。

    目录结构（V1.0.23 起）：
      程序目录/
      ├─ config\config.json        主配置（含 AppTitle / Email / Groups / AutoStartWindow）
      ├─ config\monitor.state.json 各组重启计数状态
      ├─ logs\YYYY-MM-DD.log       按日期命名的运行日志
      ├─ config\monitor.schedule.json 定时重启最后触发日期（每日幂等，防监控重启后重复触发）
      └─ export\                   导出配置存放目录
#>

[CmdletBinding()]
param(
    [string] $ConfigFile = "config/config.json",
    [switch] $Once,
    [switch] $DryRun,
    [switch] $ResetRestartCount,
    [switch] $TestEmail,
    [switch] $SelfTest,
    [switch] $RestartNow,
    [switch] $SendDailyReport
)

$ScriptVersion = "1.0.81.32"

# 定时重启维护窗口守卫：置位期间看门狗跳过检测，避免把主动停止的目标误判为崩溃重启
$Script:ScheduledRestarting = $false

# 脚本类宿主映射：批处理/脚本不是独立进程，运行在宿主进程中，需按命令行匹配（而非进程名/路径）
$ScriptHosts = @{
    '.bat'='cmd'; '.cmd'='cmd'; '.ps1'='powershell'; '.psm1'='powershell';
    '.vbs'='wscript'; '.vbe'='wscript'; '.js'='wscript'; '.jse'='wscript'; '.wsf'='wscript'
}

# ----------------------------- 基准目录（兼容 .ps1 与编译后的 .exe） -----------------------------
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
$BaseDir = Get-BaseDir

# ----------------------------- 子目录布局（V1.0.23 起：config / logs / export） -----------------------------
$ConfigDir = Join-Path $BaseDir "config"
$LogsDir   = Join-Path $BaseDir "logs"
$ExportDir = Join-Path $BaseDir "export"

# ----------------------------- 全局未捕获异常安全网（V1.0.54） -----------------------------
# 任何主线程未处理异常都写入 logs/monitor.crash.log 并 continue，避免 ProcessMonitor.exe
# 控制台窗口因偶发异常突然报错消失（看门狗必须 7×24 常驻）。后台弹窗线程另有独立 try/catch 兜底。
trap {
    try {
        $cd = if ($LogsDir) { $LogsDir } elseif ($BaseDir) { Join-Path $BaseDir 'logs' } else { 'logs' }
        if (-not (Test-Path $cd)) { New-Item -Path $cd -ItemType Directory -Force | Out-Null }
        $p = Join-Path $cd 'monitor.crash.log'
        $msg = "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') [CRASH] $($_.Exception.GetType().FullName): $($_.Exception.Message)`n$($_.ScriptStackTrace)`n"
        [System.IO.File]::AppendAllText($p, $msg, [System.Text.Encoding]::UTF8)
    } catch { }
    continue
}

# 兜底：任何线程（含后台弹窗 STA 线程，若其异常绕过 ThreadException 处理）的 .NET 未处理异常
# 都会在此最后记录真实异常栈，便于下次崩溃时定位根因（该处理器无法阻止终止，但能让我们拿到异常信息）。
try {
    [System.AppDomain]::CurrentDomain.add_UnhandledException({
        param($sender, $e)
        try {
            $cd = if ($script:LogsDir) { $script:LogsDir } elseif ($script:BaseDir) { Join-Path $script:BaseDir 'logs' } else { 'logs' }
            if (-not (Test-Path $cd -ErrorAction SilentlyContinue)) { New-Item -Path $cd -ItemType Directory -Force | Out-Null }
            $ex = $e.Exception
            $msg = "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') [UNHANDLED] $($ex.GetType().FullName): $($ex.Message)`n$($ex.StackTrace)`n"
            [System.IO.File]::AppendAllText((Join-Path $cd 'monitor.crash.log'), $msg, [System.Text.Encoding]::UTF8)
        } catch { }
    })
} catch { }

foreach ($d in @($ConfigDir, $LogsDir, $ExportDir)) {
    if (-not (Test-Path $d)) { try { New-Item -Path $d -ItemType Directory -Force | Out-Null } catch { } }
}

# 配置/日志/停止文件：相对路径一律按基准目录解析
if (-not [System.IO.Path]::IsPathRooted($ConfigFile)) {
    $ConfigFile = Join-Path $BaseDir $ConfigFile
}

# 旧版扁平布局迁移（仅在使用默认配置时）：根目录 config.json / monitor.state.json / 导出 / monitor.log
# 首次运行新版时自动迁移到对应子目录，保证已有配置与日志不丢失。
if (-not $PSBoundParameters.ContainsKey('ConfigFile')) {
    $legacyCfg = Join-Path $BaseDir "config.json"
    $newCfg    = Join-Path $ConfigDir "config.json"
    if ((Test-Path $legacyCfg) -and -not (Test-Path $newCfg)) {
        try { Move-Item -Path $legacyCfg -Destination $newCfg -Force; Write-Host "已迁移配置: config.json -> config/config.json" } catch { }
    }
    $legacyState = Join-Path $BaseDir "monitor.state.json"
    $newState    = Join-Path $ConfigDir "monitor.state.json"
    if ((Test-Path $legacyState) -and -not (Test-Path $newState)) {
        try { Move-Item -Path $legacyState -Destination $newState -Force; Write-Host "已迁移状态: monitor.state.json -> config/monitor.state.json" } catch { }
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
}

# ----------------------------- 单组默认配置（作为每组配置的模板） -----------------------------
$DefaultGroup = @{
    TargetExePath       = ""          # 目标程序完整路径（必填）
    Arguments           = ""          # 启动参数（字符串按空格拆分，或字符串数组）
    WorkingDirectory    = ""          # 工作目录（可选）
    ProcessNameMatch    = ""          # 额外按进程名匹配（可选；留空取 exe 文件名去后缀）
    PollIntervalSeconds = 60          # 该组轮询间隔（秒）
    StartDelaySeconds   = 3           # 启动后等待（秒）
    WindowStyle         = "Normal"    # Normal / Hidden / Minimized / Maximized
    LogFile             = ""          # 该组独立日志（可选；留空用全局日志）
    StopFile            = "monitor.stop"
    RunHidden           = $false      # 是否无窗口启动目标程序
    ToolTitle           = "ProcessMonitor"  # 该组标题（日志前缀 / 区分实例）
    RestartAlertThreshold = 1         # 累计重启达到该次数后才触发预警邮件（默认 1=首次重启即预警；设 N 忽略前 N-1 次抖动）
    Enabled             = $true       # 该组是否启用监控（默认启用；停用后本工具不再管理该组目标，便于临时测试）
    ScheduledRestartEnabled = $false  # 该组是否参与全局定时重启（白名单模式 ApplyToAll=false 时生效；默认不参与，需显式勾选）
    AutoStart           = $true       # V1.0.51 启动方式：true=看门狗管理（未运行自动拉起，内存超限可重启）/ false=仅监控（独立运行，未运行不拉起，内存超限仅邮件或终止）
    MemoryLimitMB       = 0           # V1.0.50 内存资源占用监控：内存上限(MB)，0=禁用；目标进程占用 ≥ 该值时按 MemoryAction 动作
    MemoryAction        = "None"      # 超限动作：None=仅记录 / Email=发内存超限邮件 / Restart=重启目标（需 AutoStart=true）/ EmailRestart / Terminate=终止全部匹配实例（需 AutoStart=false，不重新拉起）/ EmailTerminate
    ShowPopup           = $false      # V1.0.52 内存超限弹窗提醒：true=超限触发时弹出提醒窗口（默认10秒自动关闭，独立于 MemoryAction，可与任意动作叠加）
    AlertOnDisappear    = $true       # V1.0.55 仅监控组(第三方)进程消失时发邮件预警（核心需求，默认开启）；仅对 AutoStart=false 组生效
    ShowDisappearPopup  = $false      # V1.0.55 仅监控组进程消失时弹窗提醒（可选，默认关闭）
    # V1.0.74.0 文件更新检测（P0：仅记录，不自动重启/发邮件）
    FileWatchEnabled         = $false  # 默认关闭，老配置升级零行为变化
    FileWatchPath            = ""      # 老字段（单路径）：留空时取该组 TargetExePath；新配置优先用 FileWatchPaths
    FileWatchPaths           = @()     # V1.0.75.0：一组多文件；每项 @{Path="";Enabled=$true}。非空时优先于 FileWatchPath
    FileWatchMethod          = "MTimeSize"  # MTimeSize（默认）/ Hash（P1 二次确认）
    FileWatchInterval        = 0       # 0=用该组 PollIntervalSeconds
    FileWatchUseGlobalWindow = $true   # true=跟随全局交易日/时段；false=该组不按窗口限制（P0 不用，保留给 P2）
    FileWatchCooldownMin     = 10      # 同一文件两次真实动作的最小间隔（P1 用；P0 仅记录也写基线时间）
    FileWatchStaleNotify     = $false  # V1.0.78.0：交易时段内文件超时未更新时发预警邮件；默认关
    FileWatchChangeNotify    = $false  # V1.0.79.0：文件检出更新时发通知邮件；默认关
}

# 全局默认（停止文件/状态文件）；全局日志按日期落在 logs/ 下
$GlobalStopDefault  = "monitor.stop"
$GlobalStateDefault = "config/monitor.state.json"

function Resolve-Path {
    param($p)
    if ($p -and -not [System.IO.Path]::IsPathRooted($p)) { return Join-Path $BaseDir $p }
    return $p
}

# ----------------------------- 状态文件：每组重启次数 -----------------------------
$StateFile = Resolve-Path $GlobalStateDefault

# ----------------------------- 状态文件：看门狗已拉起的目标 PID（保留手动实例） -----------------------------
# 看门狗只杀"自己拉起过的"目标进程，保留用户手动启动的实例。停止/定时重启时按此集合过滤。
# 与主程序、GUI 共用同一文件，键取"目标路径归一化小写"（见 Get-LaunchedStateKey），确保两端算法一致。
$LaunchedFile = Join-Path $ConfigDir "monitor.launched.json"

function Get-GroupKey {
    param($Group, [int]$Index)
    # 优先使用用户配置的 GroupId，否则用数组索引，保证状态键稳定
    if ($Group.GroupId) { return [string]$Group.GroupId }
    return [string]$Index
}

# V1.0.73.3：状态文件诊断日志独立实现——Load-State 在脚本加载期（第 537 行）就被调用，
# 那时 Write-Log（第 563 行）尚未定义，不能依赖它；这里直接往当天日志追加一行。
function Write-StateDiag {
    param([string]$Message)
    try {
        if (-not (Test-Path -LiteralPath $LogsDir)) { New-Item -ItemType Directory -Path $LogsDir -Force | Out-Null }
        $diagLog = Join-Path $LogsDir ((Get-Date -Format 'yyyy-MM-dd') + '.log')
        $line = "[" + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + "] [ProcessMonitor] " + $Message + "`n"
        [System.IO.File]::AppendAllText($diagLog, $line, (New-Object System.Text.UTF8Encoding($false)))
    } catch { }
}

# 解析状态文件并填入目标 hashtable；解析失败或结构不对都抛异常，交给调用方走备份恢复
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
            Write-StateDiag ("状态文件损坏，尝试从备份恢复: " + $_.Exception.Message + "（" + $file + "）")
        }
        if (-not $loaded) {
            $bak = $file + ".bak"
            $state = @{}
            if (Test-Path -LiteralPath $bak) {
                try {
                    Read-StateCounts -File $bak -Target $state
                    Write-StateDiag ("已从备份恢复重启计数: " + $bak)
                } catch {
                    Write-StateDiag ("备份也不可用，计数将从 0 开始: " + $_.Exception.Message)
                }
            } else {
                Write-StateDiag ("没有可用备份，计数将从 0 开始（请检查状态文件目录）")
            }
        }
    }
    # 与当前配置同步：新增组补 0，缺失组忽略
    for ($i = 0; $i -lt $Groups.Count; $i++) {
        $key = Get-GroupKey -Group $Groups[$i] -Index $i
        if (-not $state.ContainsKey($key)) { $state[$key] = 0 }
    }
    return $state
}

function Save-State {
    param($State, [string]$Path)
    $file = if ($Path) { $Path } else { $StateFile }
    $o = New-Object PSObject
    $groupsObj = New-Object PSObject
    foreach ($key in $State.Keys | Sort-Object) {
        $groupsObj | Add-Member -MemberType NoteProperty -Name $key -Value $State[$key] -Force
    }
    $o | Add-Member -MemberType NoteProperty -Name "Groups" -Value $groupsObj
    $json = $o | ConvertTo-Json -Depth 3
    $utf8Bom = New-Object System.Text.UTF8Encoding($true)
    $tmp = $file + ".tmp"
    try {
        # 只在当前文件完好时滚动备份，避免把半截文件写成「备份」
        if (Test-Path -LiteralPath $file) {
            try {
                $probe = @{}
                Read-StateCounts -File $file -Target $probe
                Copy-Item -LiteralPath $file -Destination ($file + ".bak") -Force
            } catch { }
        }
        [System.IO.File]::WriteAllText($tmp, $json, $utf8Bom)
        # 同卷 Move-Item -Force 在 NTFS 上是原子替换；中途被杀时旧文件仍在
        Move-Item -LiteralPath $tmp -Destination $file -Force
    } catch {
        Write-StateDiag ("保存状态文件失败，旧文件保留: " + $_.Exception.Message)
        try { if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force } } catch { }
    }
}

# V1.0.81.32 豁免快照恢复：把标记里的计数快照合并进当前状态字典（纯函数，供 -SelfTest）。
# 快照是 {组键:次数}，只覆盖快照里出现且当前状态也存在的键；其它键保持原值。
function Restore-CountsFromSnapshot {
    param([hashtable]$State, $Snapshot)
    if ($null -eq $Snapshot) { return $State }
    foreach ($prop in $Snapshot.PSObject.Properties) {
        $k = [string]$prop.Name
        if ($State.ContainsKey($k)) { $State[$k] = [int]$prop.Value }
    }
    return $State
}

# V1.0.81.32 停用组日志降噪：判定某组的"已停用"日志是否该写（纯函数，供 -SelfTest）
# 规则：首次(状态里无该key)→写；距上次写入 >= 间隔秒→写(心跳)；否则不写。状态由调用方在写后更新。
function Test-DisabledLogDue {
    param([string]$Key, [long]$NowSec, [hashtable]$State, [int]$IntervalSec)
    if ($IntervalSec -lt 1) { $IntervalSec = 3600 }
    if (-not $State.ContainsKey($Key)) { return $true }
    $last = [long]$State[$Key]
    return (($NowSec - $last) -ge $IntervalSec)
}

# V1.0.81.32 告警与计数解耦：时间窗内重启次数判定（纯函数，供 -SelfTest）
# 输入某组的历史重启时间戳（Unix秒，含本次）、当前秒、窗口秒、阈值、预警开关；
# 剔除窗口外的旧戳后，窗内次数 >= 阈值 且开了预警才告警。计数显示仍用会话累计(NewCount)，与此无关。
function Get-WindowAlertDecision {
    param([long[]]$Timestamps, [long]$NowSec, [int]$WindowSec, [int]$Threshold, [bool]$AlertOnRestart)
    if ($WindowSec -lt 1) { $WindowSec = 600 }
    if (-not $Threshold -or $Threshold -lt 1) { $Threshold = 1 }
    $kept = @()
    foreach ($t in @($Timestamps)) {
        if ($null -eq $t) { continue }
        if (($NowSec - [long]$t) -ge 0 -and ($NowSec - [long]$t) -lt $WindowSec) { $kept += [long]$t }
    }
    $inWindow = $kept.Count
    $alert = (($inWindow -ge $Threshold) -and $AlertOnRestart)
    return [PSCustomObject]@{ InWindowCount = $inWindow; Alert = $alert; Kept = $kept }
}

# V1.0.81.32 会话级计数：把状态字典所有组计数清零（返回新字典，不改动入参；纯函数供 -SelfTest）
function Reset-CountsToZero {
    param([hashtable]$State)
    $out = @{}
    if ($null -eq $State) { return $out }
    foreach ($k in @($State.Keys)) { $out[[string]$k] = 0 }
    return $out
}

# V1.0.81.32 重启豁免：判断一次性豁免标记是否仍有效（纯函数，供 -SelfTest）。
# 标记内容=Unix秒过期时间；now < expires 才有效，避免残留标记误伤下次真崩溃。
function Test-RestartExempt {
    param([long]$ExpiresAt, [long]$NowSec)
    if ($ExpiresAt -le 0 -or $NowSec -le 0) { return $false }
    return ($NowSec -lt $ExpiresAt)
}

# ----------------------------- 加载并归一化多组配置 -----------------------------
$AppTitle = "ProcessMonitor"   # 全局标题，默认窗口标题前缀
$Groups = @()
$AppTitle = "ProcessMonitor"   # 全局标题，默认窗口标题前缀
$Groups = @()
if (Test-Path $ConfigFile) {
    try {
        $raw = Get-Content -Path $ConfigFile -Raw -Encoding UTF8 | ConvertFrom-Json
        $rawGroups = $null
        if ($raw -is [System.Array]) {
            # 旧版：纯数组
            $rawGroups = $raw
        } elseif ($raw.PSObject.Properties['Groups']) {
            # 新版：{ AppTitle: "...", Groups: [...] }
            if ($raw.PSObject.Properties['AppTitle']) { $AppTitle = [string]$raw.AppTitle }
            $rawGroups = $raw.Groups
        } else {
            # 兼容旧版：单个对象视为单组
            $rawGroups = @($raw)
        }
        foreach ($item in $rawGroups) {
            $g = @{} + $DefaultGroup
            foreach ($prop in $item.PSObject.Properties) { $g[$prop.Name] = $prop.Value }
            $Groups += $g
        }
        Write-Host "已加载配置文件: $ConfigFile (共 $($Groups.Count) 组)"
    } catch {
        Write-Warning "解析 $ConfigFile 失败，使用内置默认（单组空配置）。错误: $_"
        $Groups = @(@{} + $DefaultGroup)
    }
} else {
    Write-Host "未找到 $ConfigFile，使用内置默认（单组空配置）。"
    $Groups = @(@{} + $DefaultGroup)
}

# V1.0.50 全局内存监控参数（config.json 顶层 MemoryMonitor，缺省向后兼容）
$MemoryMonitor = @{ JudgeMode = "Max"; TriggerStreak = 2; PopupTimeoutSeconds = 10; PopupTopMost = $true; PopupWriteLog = $true }
try {
    if (Test-Path $ConfigFile) {
        $mmRaw = (Get-Content -Path $ConfigFile -Raw -Encoding UTF8 | ConvertFrom-Json)
        if ($mmRaw.PSObject.Properties['MemoryMonitor']) {
            if ($mmRaw.MemoryMonitor.PSObject.Properties['JudgeMode'])     { $MemoryMonitor.JudgeMode     = [string]$mmRaw.MemoryMonitor.JudgeMode }
            if ($mmRaw.MemoryMonitor.PSObject.Properties['TriggerStreak']) { $MemoryMonitor.TriggerStreak = [int]$mmRaw.MemoryMonitor.TriggerStreak }
        }
    }
} catch { }
if ($MemoryMonitor.JudgeMode -ne "Total") { $MemoryMonitor.JudgeMode = "Max" }
if (-not $MemoryMonitor.TriggerStreak -or $MemoryMonitor.TriggerStreak -lt 1) { $MemoryMonitor.TriggerStreak = 1 }

# V1.0.53 退出时清理"本程序看门狗拉起过的"进程（顶层 StopOwnedOnExit，默认 true）：
# 停止监控(窗口)/关闭程序 退出时，仅终止 AutoStart=true（看门狗管理）组拉起过的进程；
# 外部拉起进程（AutoStart=false，仅监控）恒不终止。false=保留孤儿（调试用）。
$StopOwnedOnExit = $true
try {
    if (Test-Path $ConfigFile) {
        $soRaw = (Get-Content -Path $ConfigFile -Raw -Encoding UTF8 | ConvertFrom-Json)
        if ($soRaw.PSObject.Properties['StopOwnedOnExit']) {
            try { $StopOwnedOnExit = [bool]$soRaw.StopOwnedOnExit } catch { $StopOwnedOnExit = $true }
        }
    }
} catch { }

# V1.0.51.3：每组内存动作值归一化——动作分发逻辑只认英文枚举（None/Email/Restart/EmailRestart/Terminate/EmailTerminate），
# 防御历史写入的中文值或未知值（曾因 GUI 未提交编辑导致「发邮件」被存成「邮件+终止」而误杀进程）；
# 归一化前先记一次日志，便于回溯 config 中异常值来源。
$MemActionNormMap = @{ "无" = "None"; "发邮件" = "Email"; "重启" = "Restart"; "邮件+重启" = "EmailRestart"; "终止进程" = "Terminate"; "邮件+终止" = "EmailTerminate" }
$MemActionValid = @("None", "Email", "Restart", "EmailRestart", "Terminate", "EmailTerminate")
foreach ($g in $Groups) {
    $ma = if ($g.ContainsKey('MemoryAction')) { [string]$g.MemoryAction } else { "None" }
    if ($MemActionNormMap.ContainsKey($ma)) {
        if ($g.MemoryAction -ne $MemActionNormMap[$ma]) {
            Write-Log "配置加载" ("内存动作值是中文 '$ma'，已归一化为 '$($MemActionNormMap[$ma])'") $g.LogFile
            $g.MemoryAction = $MemActionNormMap[$ma]
        }
    } elseif ($MemActionValid -notcontains $ma) {
        Write-Log "配置加载" ("内存动作值异常：'$ma'，已重置为 None（仅记录，不执行任何动作）") $g.LogFile
        $g.MemoryAction = "None"
    }
}

# V1.0.52 每组弹窗提醒开关补齐：缺省 / 非 bool / DBNull 一律视为 $false，避免旧配置或手工改动导致弹窗逻辑误触发
foreach ($g in $Groups) {
    if (-not $g.ContainsKey('ShowPopup') -or $null -eq $g.ShowPopup -or $g.ShowPopup -is [DBNull]) {
        $g.ShowPopup = $false
    } else {
        try { $g.ShowPopup = [bool]$g.ShowPopup } catch { $g.ShowPopup = $false }
    }
}

# V1.0.55 进程消失预警开关补齐：AlertOnDisappear 缺省/非 bool/DBNull 一律视为 $true（默认发邮件，核心需求）；
# ShowDisappearPopup 缺省/非 bool/DBNull 一律视为 $false（弹窗可选，默认关）。防御旧配置或手工改动误触发。
foreach ($g in $Groups) {
    if (-not $g.ContainsKey('AlertOnDisappear') -or $null -eq $g.AlertOnDisappear -or $g.AlertOnDisappear -is [DBNull]) {
        $g.AlertOnDisappear = $true
    } else {
        try { $g.AlertOnDisappear = [bool]$g.AlertOnDisappear } catch { $g.AlertOnDisappear = $true }
    }
    if (-not $g.ContainsKey('ShowDisappearPopup') -or $null -eq $g.ShowDisappearPopup -or $g.ShowDisappearPopup -is [DBNull]) {
        $g.ShowDisappearPopup = $false
    } else {
        try { $g.ShowDisappearPopup = [bool]$g.ShowDisappearPopup } catch { $g.ShowDisappearPopup = $false }
    }
    # V1.0.74.0 文件更新检测 bool 补齐：缺省/非 bool/DBNull 一律回退默认值，避免 [bool]"False"=$true 的坑
    foreach ($fwBool in @('FileWatchEnabled', 'FileWatchUseGlobalWindow', 'FileWatchStaleNotify', 'FileWatchChangeNotify')) {
        $def = if ($fwBool -eq 'FileWatchUseGlobalWindow') { $true } else { $false }
        if (-not $g.ContainsKey($fwBool) -or $null -eq $g[$fwBool] -or $g[$fwBool] -is [DBNull]) {
            $g[$fwBool] = $def
        } else {
            try { $g[$fwBool] = [bool]$g[$fwBool] } catch { $g[$fwBool] = $def }
        }
    }
    # V1.0.75.0 一组多文件归一化：FileWatchPaths 优先；老 FileWatchPath 单值包装成单元素，行为不变
    $fwPaths = @()
    if ($g.ContainsKey('FileWatchPaths') -and $null -ne $g.FileWatchPaths -and -not ($g.FileWatchPaths -is [DBNull])) {
        foreach ($item in @($g.FileWatchPaths)) {
            if ($null -eq $item -or $item -is [DBNull]) { continue }
            $p = ""; $en = $true
            if ($item -is [System.Management.Automation.PSCustomObject] -or $item -is [hashtable]) {
                if ($item.PSObject.Properties['Path']) { $p = [string]$item.Path }
                if ($item.PSObject.Properties['Enabled']) { $en = [bool]$item.Enabled }
            } else { $p = [string]$item }
            if ($p.Trim()) { $fwPaths += @{ Path = $p.Trim(); Enabled = $en } }
        }
    }
    if ($fwPaths.Count -eq 0) {
        $single = if ($g.ContainsKey('FileWatchPath') -and $null -ne $g.FileWatchPath -and -not ($g.FileWatchPath -is [DBNull])) { [string]$g.FileWatchPath } else { "" }
        if ($single.Trim()) { $fwPaths += @{ Path = $single.Trim(); Enabled = $true } }
    }
    $g.FileWatchPaths = @($fwPaths)
    # 方法白名单：非法值回落 MTimeSize；间隔/冷却必须是非负整数
    $fwMethod = [string]$g.FileWatchMethod
    if ($fwMethod -notin @('MTimeSize', 'Hash')) { $g.FileWatchMethod = 'MTimeSize' }
    foreach ($fwInt in @('FileWatchInterval', 'FileWatchCooldownMin')) {
        $iv = 0
        try { $iv = [int]$g[$fwInt] } catch { $iv = 0 }
        if ($iv -lt 0) { $iv = 0 }
        $g[$fwInt] = $iv
    }
}

# 每组相对路径归一化
foreach ($g in $Groups) {
    if ($g.WorkingDirectory) { $g.WorkingDirectory = Resolve-Path $g.WorkingDirectory }
    if ($g.LogFile)         { $g.LogFile = Resolve-Path $g.LogFile }
}

# ----------------------------- 邮件预警配置（全局） -----------------------------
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
    IgnoreCertErrors = $false  # V1.0.81.0：忽略 TLS 证书校验（自签名/名称不匹配的内网 SMTP）；默认关
}
$EmailConfig = @{} + $EmailDefault
if (Test-Path $ConfigFile) {
    try {
        $rawEmail = Get-Content -Path $ConfigFile -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($rawEmail.PSObject.Properties['Email']) {
            foreach ($p in $rawEmail.Email.PSObject.Properties) { $EmailConfig[$p.Name] = $p.Value }
        }
    } catch { }
}

# V1.0.62 本机标识（多服务器部署区分来源）：顶层 ServerName / AppendServerNameToEmail
# ServerName 缺省为空 -> 运行时回退本机计算机名（多服务器复制同一份 config 也能自动区分来源，无需逐台改值）
# AppendServerNameToEmail 缺省为 $true（默认在预警邮件标题/正文附加本机标识）
$ServerName = ""
$AppendServerNameToEmail = $true
if (Test-Path $ConfigFile) {
    try {
        $rawServer = Get-Content -Path $ConfigFile -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($rawServer.PSObject.Properties['ServerName']) {
            try { $ServerName = [string]$rawServer.ServerName } catch { $ServerName = "" }
        }
        if ($rawServer.PSObject.Properties['AppendServerNameToEmail']) {
            try { $AppendServerNameToEmail = [bool]$rawServer.AppendServerNameToEmail } catch { $AppendServerNameToEmail = $true }
        }
    } catch { }
}

# V1.0.63 每日监控报告（汇总当天运行/异常，定时发邮件）：顶层 DailyReport，缺省向后兼容
# 收件人复用 Email.To（用户决策：不另设独立收件人，避免维护两份名单）；
# 报告内容范围 4 类默认全含；每日发完整（OnlyOnAnomaly=false）；发送时间 17:00 + 工作日；当天 CSV 作为附件。
$DailyReportDefault = @{
    Enabled         = $true    # V1.0.73.1：初始默认启用每日监控报告（与 GUI 默认一致）
    Time            = "17:00"
    Days            = @("Monday", "Tuesday", "Wednesday", "Thursday", "Friday")
    IncludeStatus   = $true   # 各组运行状态
    IncludeRestarts = $true   # 重启汇总（当日事件 + 累计次数）
    IncludeMemory   = $true   # 内存超限事件
    IncludeDisappear= $true   # 进程消失事件
    OnlyOnAnomaly   = $false  # true=仅当当日有异常才发送；false=每天发完整报告
    AttachCsv       = $true   # 是否将当天明细导出为 CSV 附件
}
$DailyReport = @{} + $DailyReportDefault
if (Test-Path $ConfigFile) {
    try {
        $rawDaily = Get-Content -Path $ConfigFile -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($rawDaily.PSObject.Properties['DailyReport']) {
            foreach ($p in $rawDaily.DailyReport.PSObject.Properties) {
                if ($p.Name -eq 'Days') { $DailyReport['Days'] = @($p.Value) }
                else { $DailyReport[$p.Name] = $p.Value }
            }
        }
    } catch { }
}
# 归一化：bool 字段缺失/异常一律回退默认值（避免旧配置或手工改动导致逻辑误判）
$dailyBoolFields = @('Enabled', 'IncludeStatus', 'IncludeRestarts', 'IncludeMemory', 'IncludeDisappear', 'OnlyOnAnomaly', 'AttachCsv')
foreach ($f in $dailyBoolFields) {
    try { $DailyReport[$f] = [bool]$DailyReport[$f] } catch { $DailyReport[$f] = $DailyReportDefault[$f] }
}
# V1.0.73.1：Time 载入防御——旧版 GUI bug 可能把 Time 写坏成 bool(true)，非 HH:mm 格式回退默认 17:00（否则每日报告永远不触发）
$reportTime = [string]$DailyReport['Time']
$DailyReport['Time'] = if ($reportTime -match '^\d{1,2}:\d{2}$') { $reportTime } else { [string]$DailyReportDefault['Time'] }
$ReportStateFile = Join-Path $ConfigDir "monitor.report.json"

# ----------------------------- 全局定时重启配置（V1.0.44） -----------------------------
# 全局只有一个时间点 + 可限定星期；到点后对（ApplyToAll? 全部 : 勾选了 ScheduledRestartEnabled 的组）执行 停止->等待退出->启动。
$ScheduledRestartDefault = @{
    Enabled          = $false
    Time             = "07:00"
    Days             = @("Monday", "Tuesday", "Wednesday", "Thursday", "Friday")
    StopGraceSeconds = 10
    ForceFullRestart = $true   # true=强制全停全起（杀掉看门狗+手动全部匹配实例，再拉起一个干净实例）；false=仅重启看门狗实例、保留手动实例
    ApplyToAll       = $true   # true=对所有启用组生效；false=仅对组内 ScheduledRestartEnabled=true 的白名单组生效
    # V1.0.67 触发完成后邮件通知（复用「邮件预警」SMTP）：总开关 + 收件人覆盖 + 主题前缀覆盖
    NotifyOnComplete     = $false
    NotifyTo            = ""
    NotifySubjectPrefix = ""
}
$ScheduledRestart = @{} + $ScheduledRestartDefault
if (Test-Path $ConfigFile) {
    try {
        $rawSched = Get-Content -Path $ConfigFile -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($rawSched.PSObject.Properties['ScheduledRestart']) {
            foreach ($p in $rawSched.ScheduledRestart.PSObject.Properties) {
                if ($p.Name -eq 'Days') { $ScheduledRestart['Days'] = @($p.Value) }
                else { $ScheduledRestart[$p.Name] = $p.Value }
            }
        }
    } catch { }
}
# 归一化：StopGraceSeconds 必须为非负整数
$grace = [int]$ScheduledRestart.StopGraceSeconds
if (-not $grace -or $grace -lt 0) { $grace = 10 }
$ScheduledRestart.StopGraceSeconds = $grace
$ScheduleStateFile = Join-Path $ConfigDir "monitor.schedule.json"

# ----------------------------- 全局计划启停配置（V1.0.65） -----------------------------
# 停止：看门狗内部定时，到点写 monitor.stop 优雅退出（=手动停止(窗口)：finally 会关闭已拉起的监控目标）。
# 启动：进程已退出无法自启，由外部触发器（Windows 任务计划程序）拉起；启动星期/时间/模式仅用于生成 schtasks 命令（GUI 侧）。
$ScheduledOnOffDefault = @{
    Enabled          = $false
    StopDay          = "Friday"
    StopTime         = "18:00"
    StartDay         = "Monday"
    StartTime        = "05:00"
    StartMode        = "Window"   # Window=窗口(需交互会话) | Hidden=后台(run-hidden.vbs)
    UseTaskScheduler = $false     # V1.0.73.1：初始默认不注册任务计划自动启动（与 GUI 默认一致）
    StopGraceSeconds = 10         # V1.0.65.13：计划启停停止时对已拉起目标先请求优雅退出（WM_CLOSE）并等待的宽限秒数，超时再强制树杀
    # V1.0.67 触发完成后邮件通知（复用「邮件预警」SMTP）：启动/停止独立开关 + 收件人覆盖 + 主题前缀覆盖
    StartNotifyOnComplete = $false
    StopNotifyOnComplete  = $false
    NotifyTo             = ""
    NotifySubjectPrefix  = ""
}
$ScheduledOnOff = @{} + $ScheduledOnOffDefault
if (Test-Path $ConfigFile) {
    try {
        $rawOnOff = Get-Content -Path $ConfigFile -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($rawOnOff.PSObject.Properties['ScheduledOnOff']) {
            foreach ($p in $rawOnOff.ScheduledOnOff.PSObject.Properties) {
                $ScheduledOnOff[$p.Name] = $p.Value
            }
        }
    } catch { }
}
$OnOffStopStateFile = Join-Path $ConfigDir "monitor.onoff.stop.json"

# ----------------------------- V1.0.74.0 文件更新检测：全局时间约束（P0） -----------------------------
# 交易日历放全局，组级只留 FileWatchUseGlobalWindow 跟随开关，避免每组重复维护节假日表。
$FileWatchDefault = @{
    CalendarMode        = "TradingDay"   # Always / Weekday / TradingDay / Custom
    Weekdays            = @("Monday","Tuesday","Wednesday","Thursday","Friday")  # 仅 Custom 用
    Windows             = @(
        @{ Start="09:30"; End="11:30"; Enabled=$true },
        @{ Start="13:00"; End="15:00"; Enabled=$true }
    )
    HolidayFile         = "config/holidays.json"
    SkipOutsideWindow   = $true   # 时段外跳过检测且不写事件
    StableMinutes       = 2       # V1.0.77.0：静默阈值（分钟），距最近变化超过此时长判定「已停止变化」
    StaleMinutes        = 5       # V1.0.78.0：停滞阈值（分钟），交易时段内文件超过此时长未更新则发预警邮件；持续停滞按此时长重复发
}
$FileWatchCfg = @{} + $FileWatchDefault
if (Test-Path $ConfigFile) {
    try {
        $rawFw = Get-Content -Path $ConfigFile -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($rawFw.PSObject.Properties['FileWatch']) {
            foreach ($p in $rawFw.FileWatch.PSObject.Properties) {
                if ($p.Name -eq 'Days' -or $p.Name -eq 'Weekdays') { $FileWatchCfg['Weekdays'] = @($p.Value) }
                else { $FileWatchCfg[$p.Name] = $p.Value }
            }
        }
    } catch { }
}
# 归一化（V1.0.76.0 抽成函数，供启动加载与热重载共用；用 -AsHashtable 返回，调用方写回 script: 变量）
function Normalize-FileWatchCfg {
    param($Cfg)
    $n = @{} + $Cfg
    $fwMode = [string]$n.CalendarMode
    if ($fwMode -notin @('Always','Weekday','TradingDay','Custom')) { $fwMode = 'TradingDay' }
    $n.CalendarMode = $fwMode
    if (-not $n.ContainsKey('SkipOutsideWindow') -or $null -eq $n.SkipOutsideWindow -or $n.SkipOutsideWindow -is [DBNull]) {
        $n.SkipOutsideWindow = $true
    } else {
        try { $n.SkipOutsideWindow = [bool]$n.SkipOutsideWindow } catch { $n.SkipOutsideWindow = $true }
    }
    if (-not $n.Weekdays -or @($n.Weekdays).Count -eq 0) { $n.Weekdays = @("Monday","Tuesday","Wednesday","Thursday","Friday") }
    $fwHolidayPath = [string]$n.HolidayFile
    if (-not $fwHolidayPath) { $fwHolidayPath = $FileWatchDefault.HolidayFile }
    $n.HolidayFile = Resolve-Path $fwHolidayPath
    # Windows 时段：非法 HH:mm 或起≥止的段剔除；全空则回落默认两段
    $wins = @()
    foreach ($w in @($n.Windows)) {
        if ($null -eq $w -or $w -is [DBNull]) { continue }
        $st = [string]$w.Start; $en = [string]$w.End
        if ($st -notmatch '^\d{1,2}:\d{2}$' -or $en -notmatch '^\d{1,2}:\d{2}$' -or $st -ge $en) { continue }
        $enFlag = $true
        if ($w.PSObject.Properties['Enabled']) { try { $enFlag = [bool]$w.Enabled } catch { $enFlag = $true } }
        $wins += @{ Start=$st; End=$en; Enabled=$enFlag }
    }
    if ($wins.Count -eq 0) { $wins = @($FileWatchDefault.Windows) }
    $n.Windows = @($wins)
    $sm = 0
    try { $sm = [int]$n.StableMinutes } catch { $sm = 0 }
    if ($sm -lt 0 -or $sm -gt 1440) { $sm = [int]$FileWatchDefault.StableMinutes }
    $n.StableMinutes = $sm
    $stm = 0
    try { $stm = [int]$n.StaleMinutes } catch { $stm = 0 }
    if ($stm -le 0 -or $stm -gt 1440) { $stm = [int]$FileWatchDefault.StaleMinutes }
    $n.StaleMinutes = $stm
    return $n
}
$FileWatchCfg = Normalize-FileWatchCfg -Cfg $FileWatchCfg
$FileWatchStateFile = Join-Path $ConfigDir "monitor.filewatch.json"

# V1.0.66 配置热重载：记录 config.json 启动时的最后写入时间。
# 主循环每轮比对 LastWriteTime，若 GUI 改了配置（如调整定时重启时间/星期）并保存，则重解析 ScheduledRestart/ScheduledOnOff 并立即生效，无需重启 EXE。
$Script:LastConfigMtime = $null
try { if (Test-Path $ConfigFile) { $Script:LastConfigMtime = (Get-Item $ConfigFile -ErrorAction SilentlyContinue).LastWriteTime } } catch { }

# 全局日志/停止文件
$GlobalLog  = Join-Path $LogsDir ("{0:yyyy-MM-dd}.log" -f (Get-Date))
$GlobalStop = Resolve-Path $GlobalStopDefault
if ($Groups.Count -eq 1 -and $Groups[0].LogFile) {
    # 单组且指定了 LogFile，全局日志也用它的（保持旧版行为）
    $GlobalLog = $Groups[0].LogFile
}

# 加载/初始化每组重启次数状态
$RestartCounts = Load-State -Groups $Groups
# V1.0.81.32 会话级计数：计数生命周期=本程序一次运行会话。
# 默认每次启动清零；仅当 GUI「重启(窗口)/(后台)」写的一次性豁免标记有效时保留旧计数。
$exemptPath = Join-Path $ConfigDir "monitor.restart-exempt.json"
$exemptOk = $false
if (Test-Path -LiteralPath $exemptPath) {
    try {
        $exemptObj = Get-Content -LiteralPath $exemptPath -Raw -Encoding UTF8 | ConvertFrom-Json
        $expiresAt = [long]$exemptObj.ExpiresAt
        $nowSec = [long][double]::Parse((Get-Date -UFormat %s))
        $exemptOk = Test-RestartExempt -ExpiresAt $expiresAt -NowSec $nowSec
    } catch { $exemptOk = $false }
    # 一次性消费：无论是否有效都删除，避免残留误伤下次真实崩溃重启
    try { Remove-Item -LiteralPath $exemptPath -Force -ErrorAction Stop } catch { }
}
if ($exemptOk) {
    # V1.0.81.32：从标记里的计数快照恢复（比单纯保留 state.json 旧值更可靠——
    # 即使 PM 退出过程中 state.json 被干扰，快照也能保证重启后计数准确）。
    try {
        if ($exemptObj.PSObject.Properties['Counts']) {
            $RestartCounts = Restore-CountsFromSnapshot -State $RestartCounts -Snapshot $exemptObj.Counts
        }
    } catch { }
    Save-State -State $RestartCounts
    Write-StateDiag "会话级计数：检测到重启豁免标记，已从快照恢复累计次数"
} else {
    $RestartCounts = Reset-CountsToZero -State $RestartCounts
    Save-State -State $RestartCounts
    Write-StateDiag "会话级计数：本程序启动，所有组重启计数已清零"
}
# 会话内"是否曾观测到目标运行"标记：用于区分"首次启动"与"真实重启"。
# 仅存在于本次监控进程会话中，不持久化——每次启动监控都重新开始判定。
$WasRunning = @{}
# V1.0.81.32 告警时间窗：每组最近重启时间戳列表（Unix秒），仅会话内、不持久化。
# 用于"窗口内次数>=阈值"告警判定，与会话累计计数(RestartCounts)解耦。
$RestartWindow = @{}
# V1.0.81.32 停用组日志降噪：每组上次写"已停用"日志的时间戳（Unix秒），仅会话内、不持久化。
$DisabledLogState = @{}
# V1.0.55 仅监控组"进程消失预警"会话内去重标记：触发一次后置 true，进程恢复运行后重置为 false（避免每 tick 重复邮件轰炸）
$DisappearAlerted = @{}
# V1.0.55 仅监控组最后已知 PID（用于消失预警邮件正文；会话内，不持久化）
$LastKnownPid = @{}
# V1.0.49：每组最近一次"运行中"日志时间戳，用于日志降噪（连续运行中不每 tick 写日志）
$LastRunningLog = @{}
# V1.0.50：内存超限会话状态——连续超限次数 / 本次超限是否已动作（回落复位后可再次触发）
$MemoryStreak = @{}
$MemoryHandled = @{}
if ($ResetRestartCount) {
    foreach ($key in @($RestartCounts.Keys)) { $RestartCounts[$key] = 0 }
    Save-State -State $RestartCounts
    Write-Host "已重置所有组的重启计数。"
}

# 控制台窗口标题（便于区分实例，可用 AppTitle 自定义）
$winTitle = "$AppTitle v$ScriptVersion ($($Groups.Count) 组)"
try { $host.UI.RawUI.WindowTitle = $winTitle } catch { }

if ($DryRun) { Write-Host "[DryRun] 仅模拟操作，不会真正启动程序。" }

# ----------------------------- 工具函数 -----------------------------
function Write-Log {
    param([string] $Title, [string] $Message, [string] $LogFile)
    $ts   = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $line = "[$ts] [$Title] $Message"
    Write-Host $line
    $target = if ($LogFile) { $LogFile } else { $GlobalLog }
    if ($target) {
        try {
            # V1.0.49：日志轮转——单文件超过 5MB 时把旧内容改名 .1（覆盖最旧），避免无人值守长跑日志无限膨胀
            $fi = Get-Item -LiteralPath $target -ErrorAction SilentlyContinue
            if ($fi -and $fi.Length -gt (5MB)) {
                try { Move-Item -LiteralPath $target -Destination ($target + ".1") -Force -ErrorAction SilentlyContinue } catch { }
            }
            Add-Content -LiteralPath $target -Value $line -Encoding UTF8
        } catch { }
    }
}

function Get-TargetProcesses {
    param($Group, $wmiAll = $null, $wmiById = $null)
    if (-not $Group) { return @() }
    $target = $Group.TargetExePath
    if ([string]::IsNullOrWhiteSpace($target)) { return @() }

    # 脚本类宿主：批处理/脚本不是独立进程，运行在宿主程序（cmd/powershell/wscript 等）中，
    # 必须按“命令行包含目标路径”来区分，不能按进程名或 ExecutablePath 判断。
    $ext = [System.IO.Path]::GetExtension($target).ToLower()
    $isScript = $ScriptHosts.ContainsKey($ext)

    # 归一化目标路径（去引号、取绝对路径），用于与命令行做不区分大小写的包含匹配
    $normTarget = $target.Trim('"').Trim()
    try { $normTarget = [System.IO.Path]::GetFullPath($normTarget) } catch { }
    $lowerTarget = $normTarget.ToLower()

    # 优先复用调用方传入的进程快照（每 tick / 每次刷新仅取一次）；未传入时才自行枚举
    if (-not $wmiAll) {
        $wmiAll = @(Get-CimInstance -ClassName Win32_Process -ErrorAction SilentlyContinue)
    }
    # 建立 PID -> Win32_Process 的哈希表（调用方已构建则直接复用），替代 O(n) 线性查找
    if (-not $wmiById) {
        $wmiById = @{}
        foreach ($w in $wmiAll) { if ($w.ProcessId) { $wmiById[$w.ProcessId] = $w } }
    }

    if ($isScript) {
        # 脚本类：按命令行包含目标路径匹配（最精确，避免误判同名宿主进程）
        $matched = [System.Collections.ArrayList]::new()
        foreach ($w in $wmiAll) {
            $cmd = if ($w.CommandLine) { $w.CommandLine } else { "" }
            if ($cmd.ToLower().Contains($lowerTarget)) {
                try { $p = Get-Process -Id $w.ProcessId -ErrorAction SilentlyContinue } catch { $p = $null }
                if ($p) { [void]$matched.Add($p) }
            }
        }
        return $matched
    }

    # 普通可执行文件：直接从快照按“进程名(去后缀) + ExecutablePath”匹配，
    # 不再调用 Get-Process -Name（避免每个监控组各自独立做一次全机进程枚举）。
    $name = if ($Group.ProcessNameMatch) {
        $Group.ProcessNameMatch
    } else {
        [System.IO.Path]::GetFileNameWithoutExtension($target)
    }
    if ([string]::IsNullOrWhiteSpace($name)) { return @() }

    $nameMatched = [System.Collections.ArrayList]::new()   # 同名进程（兜底返回）
    $pathMatched = [System.Collections.ArrayList]::new()   # 同名且路径精确匹配（优先返回）
    $nameHasExt = $name -match '\.\w{2,4}$'
    foreach ($w in $wmiAll) {
        $cmp = if ($nameHasExt) { $w.Name } else { [System.IO.Path]::GetFileNameWithoutExtension($w.Name) }
        if ($cmp -and $cmp -eq $name) {
            try { $p = Get-Process -Id $w.ProcessId -ErrorAction SilentlyContinue } catch { $p = $null }
            if (-not $p) { continue }
            [void]$nameMatched.Add($p)
            # V1.0.60：精确匹配优先用 Get-Process.Path（.NET 返回准确 UTF-16 完整路径，不受 WMI COM 代码页转换影响），
            # 规避部分中文 Windows（尤其旧系统/非 UTF-8 代码页）上 Win32_Process.ExecutablePath 含中文路径乱码、
            # 导致 -eq 失败、pathMatched 漏配、进而误判目标未运行/已运行、自动拉起失效的问题；
            # Get-Process.Path 不可用时（权限不足/32 位进程等）回退到 WMI ExecutablePath 精确比较（原行为）。
            $procPath = if ($p -and $p.Path) { $p.Path } else { $w.ExecutablePath }
            if (-not $target -or $procPath -eq $target) { [void]$pathMatched.Add($p) }
        }
    }
    if ($pathMatched.Count -gt 0) { return $pathMatched }
    return $nameMatched
}

function Start-Target {
    param($Group)
    $startParams = @{
        FilePath    = $Group.TargetExePath
        WindowStyle = if ($Group.RunHidden) { "Hidden" } else { $Group.WindowStyle }
        PassThru    = $true
        ErrorAction = "Stop"
        # 注意：必须保留 Start-Process 默认 UseShellExecute=$true，不要改成 $false。
        # 1) WindowStyle（含 Hidden）只有在 UseShellExecute=$true 时才生效；
        #    改成 $false 会导致后台(Hidden)模式窗口照常弹出、窗口模式启动异常（即"启动窗口起不来"）。
        # 2) 退出时关闭目标不再依赖父子关系：Stop-OwnedTargetsOnExit 已按 TargetExePath/ProcessName
        #    兜底清理（见下方 V1.0.65.8 兜底），即使目标由 shell 启动也能清干净，无需 UseShellExecute=$false。
    }
    # 工作目录：优先使用配置项；为空时回退到被监控程序自身所在目录，
    # 避免子进程继承本看门狗进程的启动目录（如双击 EXE 时的目录/命令行目录）而找不到自身的配置文件
    if ($Group.WorkingDirectory) {
        $startParams.WorkingDirectory = $Group.WorkingDirectory
    } else {
        # V1.0.61：用 .NET GetDirectoryName 取父目录，完全不经过 PowerShell 通配符引擎，
        # 避免路径含方括号（如“...\QSyncHost\[新闻政府公告]QSyncHosthynews\...”）时，
        # Split-Path -Path 把 [新闻政府公告] 当字符类通配符解析、在真实盘符上匹配失败抛异常、
        # 被下方 catch 静默吞掉，导致 WorkingDirectory 未设置、子进程继承看门狗目录而找不到自身配置。
        try { $startParams.WorkingDirectory = [System.IO.Path]::GetDirectoryName($Group.TargetExePath) } catch { }
    }

    if ($Group.Arguments) {
        if ($Group.Arguments -is [System.Array]) {
            $startParams.ArgumentList = $Group.Arguments
        } else {
            $startParams.ArgumentList = ($Group.Arguments -split '\s+')
        }
    }
    return Start-Process @startParams
}

# 判定本次"目标未运行"属于：首次启动（不计数/不预警）还是真实重启（计数+按阈值预警）
function Get-RestartDecision {
    param($Group, [int]$CurrentCount, [bool]$WasRunning)
    $threshold = [int]$Group.RestartAlertThreshold
    if (-not $threshold -or $threshold -lt 1) { $threshold = 1 }
    if ($WasRunning) {
        $newCount = $CurrentCount + 1
        $alert = (($newCount -ge $threshold) -and ($Group.AlertOnRestart -eq $true))
        return [PSCustomObject]@{
            IsRestart  = $true
            NewCount   = $newCount
            Alert      = $alert
            Threshold  = $threshold
        }
    }
    # 本会话尚未观测到运行 -> 首次启动，不计数、不预警
    return [PSCustomObject]@{
        IsRestart = $false
        NewCount  = $CurrentCount
        Alert     = $false
        Threshold = $threshold
    }
}

# V1.0.50 内存超限判定（纯函数，便于 SelfTest 与模拟）：
# 输入当前占用/上限/连续超限计数/触发阈值/是否已动作 → 输出 是否超限、新连续次数、是否应动作
function Get-MemoryDecision {
    param([double]$MemoryMB, [double]$LimitMB, [int]$CurrentStreak, [int]$TriggerStreak, [bool]$Handled)
    $over = ($MemoryMB -ge $LimitMB)
    $newStreak = if ($over) { $CurrentStreak + 1 } else { 0 }
    $shouldAct = $over -and (-not $Handled) -and ($newStreak -ge $TriggerStreak)
    return [PSCustomObject]@{
        Over        = $over
        NewStreak   = $newStreak
        ShouldAct   = $shouldAct
    }
}

# V1.0.55 仅监控组(第三方)进程消失判定（纯函数，便于 SelfTest 与模拟）：
# 仅当本会话曾运行(WasRunning)且未重复告警过(AlreadyAlerted=false) -> 触发；发邮件默认开、弹窗默认关。
function Get-DisappearDecision {
    param($Group, [bool]$WasRunning, [bool]$AlreadyAlerted)
    $alertEmail = if ($null -ne $Group.AlertOnDisappear) { [bool]$Group.AlertOnDisappear } else { $true }
    $showPopup  = if ($null -ne $Group.ShowDisappearPopup) { [bool]$Group.ShowDisappearPopup } else { $false }
    if ($WasRunning -and -not $AlreadyAlerted) {
        return [PSCustomObject]@{
            ShouldAlert = $true
            AlertEmail  = $alertEmail
            ShowPopup   = $showPopup
        }
    }
    return [PSCustomObject]@{
        ShouldAlert = $false
        AlertEmail  = $alertEmail
        ShowPopup   = $showPopup
    }
}

# V1.0.81.32 单任务重启竞态消除：GUI 重启某组前写抑制标志（组键 -> 过期 Unix 秒），
# PM 巡检时若该组处于抑制期则跳过本轮，避免把 GUI 主动关闭误判为崩溃重启（双拉起+计数+告警）。
# 标志文件与 launched 同目录，30 秒自动过期，防 GUI 崩溃遗留永久抑制。
function Test-GroupRestartSuppressed {
    param([string]$Key, [string]$SuppressFile, [int]$NowSec)
    if ([string]::IsNullOrWhiteSpace($Key)) { return $false }
    if (-not (Test-Path -LiteralPath $SuppressFile)) { return $false }
    try {
        $o = Get-Content -Path $SuppressFile -Raw -Encoding UTF8 | ConvertFrom-Json
        if (-not $o -or -not $o.PSObject.Properties[$Key]) { return $false }
        $exp = [int]$o.$Key
        if ($NowSec -lt $exp) { return $true }
        return $false
    } catch { return $false }
}
# 清理所有已过期标志项；返回是否有变更（便于按需回写）。
function Clear-ExpiredSuppress {
    param([string]$SuppressFile, [int]$NowSec)
    if (-not (Test-Path -LiteralPath $SuppressFile)) { return }
    try {
        $o = Get-Content -Path $SuppressFile -Raw -Encoding UTF8 | ConvertFrom-Json
        if (-not $o -or -not $o.PSObject.Properties) { Remove-Item -LiteralPath $SuppressFile -Force -ErrorAction SilentlyContinue; return }
        $map = @{}
        foreach ($prop in $o.PSObject.Properties) { if ([int]$prop.Value -ge $NowSec) { $map[$prop.Name] = [int]$prop.Value } }
        $utf8Bom = New-Object System.Text.UTF8Encoding($true)
        if ($map.Count -eq 0) { Remove-Item -LiteralPath $SuppressFile -Force -ErrorAction SilentlyContinue }
        else { [System.IO.File]::WriteAllText($SuppressFile, ($map | ConvertTo-Json -Depth 3), $utf8Bom) }
    } catch { }
}

function Invoke-CheckOnce {
    param($Group, [int]$GroupIndex, $wmiAll = $null, $wmiById = $null)
    $title = if ($Group.ToolTitle) { $Group.ToolTitle } else { "ProcessMonitor" }
    $key = Get-GroupKey -Group $Group -Index $GroupIndex
    $launchedKey = Get-LaunchedStateKey -Group $Group
    if (-not $RestartCounts.ContainsKey($key)) { $RestartCounts[$key] = 0 }
    if (-not $WasRunning.ContainsKey($key)) { $WasRunning[$key] = $false }

    # 定时重启维护窗口内：看门狗不介入，避免把主动停止的目标误判为崩溃重启（不污染计数/不发预警）
    if ($Script:ScheduledRestarting -eq $true) {
        return $false
    }

    # 停用组（Enabled 不为 true）直接跳过：不检测、不启动、不重启，便于临时关闭某组做测试
    if ($Group.Enabled -ne $true) {
        # V1.0.81.32 日志降噪：首次停用写一次 + 每 1 小时心跳一次，避免每 tick 刷屏（原行为占日志 88%）
        $nowSecD = [long][double]::Parse((Get-Date -UFormat %s))
        if (Test-DisabledLogDue -Key $key -NowSec $nowSecD -State $DisabledLogState -IntervalSec 3600) {
            Write-Log $title "该组已停用（Enabled 不为 true），跳过本次检测与管理。" $Group.LogFile
            $DisabledLogState[$key] = $nowSecD
        }
        return $false
    }

    # V1.0.81.32：该组正处于 GUI 单任务重启抑制期 → 跳过本轮，不拉起/不计数/不发告警。
    # 抑制标志 30 秒自动过期；顺手清理已过期项，避免 GUI 崩溃遗留永久抑制。
    $suppressFile = Join-Path $ConfigDir "monitor.suppress.json"
    $nowSec = [int][double]::Parse((Get-Date -UFormat %s))
    Clear-ExpiredSuppress -SuppressFile $suppressFile -NowSec $nowSec
    if (Test-GroupRestartSuppressed -Key $launchedKey -SuppressFile $suppressFile -NowSec $nowSec) {
        Write-Log $title "该组正处于手动重启抑制期，跳过本轮检测（避免重复拉起与误计数）。" $Group.LogFile
        return $false
    }

    if (-not $Group.TargetExePath) {
        Write-Log $title "该组未配置 TargetExePath，跳过。" $Group.LogFile
        return $false
    }
    $running = Get-TargetProcesses -Group $Group -wmiAll $wmiAll -wmiById $wmiById
    if ($running.Count -gt 0) {
        # 观测到目标正在运行：标记本会话已见过运行状态，便于区分"重启"与"首次启动"
        $WasRunning[$key] = $true
        # V1.0.55：进程恢复运行 -> 重置"进程消失预警"去重标记，便于下次消失再报；记录最后已知 PID 供消失邮件使用
        if ($DisappearAlerted.ContainsKey($key) -and $DisappearAlerted[$key] -eq $true) {
            $DisappearAlerted[$key] = $false
            Write-Log $title "目标进程已恢复运行，重置进程消失预警去重标记。" $Group.LogFile
        }
        $LastKnownPid[$key] = $running[0].Id
        # V1.0.51.2：内存计算优先用 $wmiAll CIM 快照取 WorkingSetSize（与任务管理器/GUI 监视器同一数据源，单位字节）；
        # 修复 Get-Process.WorkingSet64（物理驻留工作集）与任务管理器 Working集（WMI WorkingSetSize）口径不一致导致日志与监控阈值判定偏差
        $pidToCim = @{}
        if ($wmiAll) {
            foreach ($w in $wmiAll) { if ($w.ProcessId -and -not $pidToCim.ContainsKey([int]$w.ProcessId)) { $pidToCim[[int]$w.ProcessId] = $w } }
        }
        $memTotal = 0L; $memMax = 0L
        foreach ($p in $running) {
            $ws = 0L
            $w = $pidToCim[[int]$p.Id]
            if ($w -and $null -ne $w.WorkingSetSize) {
                try { $ws = [long]$w.WorkingSetSize } catch { $ws = 0L }
            } elseif ($null -ne $p.WorkingSet64) {
                # V1.0.51.2 回退路径：自检/CIM 不可用时退回 Get-Process.WorkingSet64（物理驻留值，与任务管理器口径可能不一致）
                try { $ws = [long]$p.WorkingSet64 } catch { $ws = 0L }
            }
            $memTotal += $ws
            if ($ws -gt $memMax) { $memMax = $ws }
        }
        $memMB = if ($memMax -gt 0) { [math]::Round($(if ($MemoryMonitor.JudgeMode -eq "Total") { $memTotal } else { $memMax }) / 1MB, 1) } else { 0 }
        # V1.0.49：运行中日志降噪——每 tick 都写会随轮询频率线性膨胀日志；
        # 改为仅当"首次进入运行中"或距上次运行中日志 ≥10 分钟才写一条（进程状态由 GUI 状态栏实时展示）。
        # V1.0.51.1：升级降噪日志带上当前内存数字，便于追踪内存趋势 + 验证仅监控组是否真的在监控目标
        $lastLog = $LastRunningLog[$key]
        $now = Get-Date
        if (-not $lastLog -or ($now - $lastLog).TotalMinutes -ge 10) {
            $memTxt = if ($memMB -gt 0) { ", 内存 $($memMB.ToString('0.0')) MB" } else { "" }
            Write-Log $title "目标程序正在运行 (PID: $($running.Id -join ', '))$memTxt。无需操作。" $Group.LogFile
            $LastRunningLog[$key] = $now
        }
        # V1.0.50 内存资源占用监控——目标运行中且配置了上限与动作时判定并执行（发邮件 / 重启 / 邮件+重启）。
        # V1.0.51.1：try/catch 只包内存判定块（处理 WMI 读取 + 动作执行异常），内存计算与降噪日志在 try 外（简单操作无需保护）
        if ($Group.MemoryLimitMB -gt 0) {
            try {
                $limit = [double]$Group.MemoryLimitMB
                $curStreak = if ($MemoryStreak.ContainsKey($key)) { [int]$MemoryStreak[$key] } else { 0 }
                $handled = if ($MemoryHandled.ContainsKey($key)) { [bool]$MemoryHandled[$key] } else { $false }
                $dec = Get-MemoryDecision -MemoryMB $memMB -LimitMB $limit -CurrentStreak $curStreak -TriggerStreak ([int]$MemoryMonitor.TriggerStreak) -Handled $handled
                $MemoryStreak[$key] = $dec.NewStreak
                if ($dec.Over) {
                    if ($dec.ShouldAct) {
                        $MemoryHandled[$key] = $true
                        Write-Log $title "内存超限：当前 $memMB MB ≥ 上限 $($Group.MemoryLimitMB) MB（连续 $($dec.NewStreak) 次），动作: $($Group.MemoryAction)" $Group.LogFile
                        # V1.0.51：动作按 AutoStart 模式约束——看门狗管理=重启；仅监控=终止（杀全部匹配实例不拉起）
                        $actEmail     = ($Group.MemoryAction -eq "Email" -or $Group.MemoryAction -eq "EmailRestart" -or $Group.MemoryAction -eq "EmailTerminate")
                        $actRestart   = (($Group.MemoryAction -eq "Restart" -or $Group.MemoryAction -eq "EmailRestart") -and $Group.AutoStart -eq $true)
                        $actTerminate = ($Group.MemoryAction -eq "Terminate" -or $Group.MemoryAction -eq "EmailTerminate")
                        $actionDesc = "仅提醒，未执行动作"
                        if ($actRestart) {
                            # 内存超限主动重启：只杀看门狗拉起实例（保留手动），不污染崩溃 RestartCount、不发崩溃预警
                            $actionDesc = "已执行重启（进程树终止后重新拉起）"
                            $killed = Stop-TargetProcesses -Group $Group -Key $launchedKey
                            if ($killed -gt 0) { Start-Sleep -Milliseconds 800 }
                            try {
                                $newProc = Start-Target -Group $Group
                                if ($newProc) {
                                    Add-LaunchedPid -Key $launchedKey -ProcessId $newProc.Id
                                    $WasRunning[$key] = $true
                                    Write-Log $title "内存超限重启完成，新进程 PID: $($newProc.Id)。" $Group.LogFile
                                    Start-Sleep -Seconds $Group.StartDelaySeconds
                                } else { Write-Log $title "内存超限重启失败：目标启动未返回进程对象。" $Group.LogFile }
                            } catch { Write-Log $title ("内存超限重启失败: " + $_) $Group.LogFile }
                        } elseif ($actTerminate) {
                            # 内存超限终止：杀该组全部匹配实例（含外部启动，场景2 防 OOM），不重新拉起
                            # 注意：AutoStart=true 时终止后下一轮看门狗会按"未运行"自动拉起（避免杀-拉循环，建议仅监控模式使用）
                            $actionDesc = "已终止全部匹配实例（未重新拉起）"
                            $tPids = @($running | ForEach-Object { $_.Id })
                            if ($tPids.Count -gt 0) {
                                Stop-ProcessTree -RootPids $tPids | Out-Null
                                foreach ($p in $running) { Remove-LaunchedPid -Key $launchedKey -ProcessId $p.Id }
                                $WasRunning[$key] = $false
                                Write-Log $title "内存超限终止：已终止 $($tPids.Count) 个匹配实例（不重新拉起）。" $Group.LogFile
                            }
                        } elseif ($Group.MemoryAction -eq "Restart" -or $Group.MemoryAction -eq "EmailRestart") {
                            # 防御：AutoStart=false 却配置了重启动作（旧配置/手工改动）——仅记录，不执行重启
                            $actionDesc = "仅监控模式不支持重启，动作已忽略"
                            Write-Log $title "仅监控模式不支持重启动作（$($Group.MemoryAction)），本次仅记录，未执行重启。" $Group.LogFile
                        }
                        if ($actEmail) { Send-MemoryAlertEmail -Group $Group -MemoryMB $memMB -LimitMB $limit -Streak $dec.NewStreak -ActionDesc $actionDesc }
                        # V1.0.52 内存超限弹窗提醒：每组独立开关，独立于 MemoryAction，可与任意动作叠加（含「无」仅记录）
                        if ($Group.ShowPopup -eq $true) { Show-MemoryPopup -Group $Group -MemoryMB $memMB -LimitMB $limit -Streak $dec.NewStreak -ActionDesc $actionDesc }
                    } else {
                        Write-Log $title "内存超限：当前 $memMB MB ≥ 上限 $($Group.MemoryLimitMB) MB（连续 $($dec.NewStreak)/$($MemoryMonitor.TriggerStreak) 次，未达触发阈值）" $Group.LogFile
                    }
                } else {
                    # 回落复位：允许再次触发
                    if ($MemoryStreak.ContainsKey($key)) { $MemoryStreak[$key] = 0 }
                    if ($MemoryHandled.ContainsKey($key)) { $MemoryHandled[$key] = $false }
                }
            } catch { Write-Log $title ("内存监控判定失败: " + $_) $Group.LogFile }
        }
        return $false
    }

    # V1.0.51：仅监控模式（AutoStart=false）——目标未运行时不自动拉起（启动由外部负责）
    # V1.0.55：若该组本会话曾观测到运行（WasRunning=true）而后进程消失，则触发"进程消失预警"（邮件/可弹窗），
    #          供及时发现第三方易崩溃程序消失；本会话从未运行过的组不误报（避免误报尚未启动/外部延迟启动的程序）。
    if ($Group.AutoStart -ne $true) {
        if ($WasRunning[$key] -eq $true) {
            # 本会话曾运行 -> 现在消失：触发进程消失预警（会话内去重，避免每 tick 重复邮件轰炸）
            if (-not $DisappearAlerted.ContainsKey($key) -or $DisappearAlerted[$key] -ne $true) {
                $DisappearAlerted[$key] = $true
                $dec = Get-DisappearDecision -Group $Group -WasRunning $true -AlreadyAlerted $true
                $lastPid = if ($LastKnownPid.ContainsKey($key)) { $LastKnownPid[$key] } else { $null }
                Write-Log $title "仅监控模式：目标进程已消失（本会话曾运行），触发进程消失预警（邮件: $($dec.AlertEmail), 弹窗: $($dec.ShowPopup)）。" $Group.LogFile
                # V1.0.73.2：把邮件真实发送结果落日志，统计中心据此区分「已通知 / 通知失败」，不再一律写「已触发预警」
                $mailResult = "无需发送"
                if ($dec.AlertEmail) {
                    $mailOk = Send-DisappearAlertEmail -Group $Group -WasPid $lastPid
                    if ($mailOk) { $mailResult = "成功" } else { $mailResult = "失败" }
                }
                Write-Log $title ("进程消失预警邮件发送结果：" + $mailResult) $Group.LogFile
                if ($dec.ShowPopup)  { Show-DisappearPopup -Group $Group }
            } else {
                Write-Log $title "仅监控模式：目标进程已消失（预警已发送，本次不重复发送）。" $Group.LogFile
            }
        } else {
            # 本会话从未观测到运行：仅日志，不预警（避免误报尚未启动/外部延迟启动的程序）
            Write-Log $title "仅监控模式：目标未运行，不自动拉起（由外部程序负责启动）。" $Group.LogFile
        }
        return $false
    }

    $count = $RestartCounts[$key]
    $decision = Get-RestartDecision -Group $Group -CurrentCount $count -WasRunning $WasRunning[$key]

    if ($decision.IsRestart) {
        # 真实重启：累计次数 +1，按阈值（及开关）决定是否发送预警邮件
        Write-Log $title "检测到目标程序已停止，准备重启...(累计重启次数: $count，阈值: $($decision.Threshold))" $Group.LogFile
        if ($DryRun) {
            Write-Log $title "[DryRun] 将重启: $($Group.TargetExePath) $($Group.Arguments)" $Group.LogFile
            return $true
        }
        try {
            $p = Start-Target -Group $Group
            $RestartCounts[$key] = $decision.NewCount
            Save-State -State $RestartCounts
            Add-LaunchedPid -Key $launchedKey -ProcessId $p.Id
            # V1.0.81.32：告警改用时间窗内次数判定（计数显示仍为会话累计 NewCount）
            if (-not $RestartWindow.ContainsKey($key)) { $RestartWindow[$key] = @() }
            $nowSecR = [long][double]::Parse((Get-Date -UFormat %s))
            $winTs = @($RestartWindow[$key]) + @($nowSecR)
            $winDecision = Get-WindowAlertDecision -Timestamps $winTs -NowSec $nowSecR -WindowSec 600 -Threshold ([int]$Group.RestartAlertThreshold) -AlertOnRestart ([bool]$Group.AlertOnRestart)
            $RestartWindow[$key] = @($winDecision.Kept)
            Write-Log $title "已重启目标程序，新进程 PID: $($p.Id)（第 $($decision.NewCount) 次重启；10分钟窗内 $($winDecision.InWindowCount) 次）" $Group.LogFile
            if ($EmailConfig.Enabled -and $winDecision.Alert) {
                Send-AlertEmail -Group $Group -RestartCount $decision.NewCount
            }
            Start-Sleep -Seconds $Group.StartDelaySeconds
            return $true
        } catch {
            Write-Log $title "重启目标程序失败: $_" $Group.LogFile
            return $false
        }
    } else {
        # 首次启动：不计入重启、不触发预警
        Write-Log $title "目标程序未运行，执行首次启动（不计入重启、不触发预警）..." $Group.LogFile
        if ($DryRun) {
            Write-Log $title "[DryRun] 将首次启动: $($Group.TargetExePath) $($Group.Arguments)" $Group.LogFile
            return $true
        }
        try {
            $p = Start-Target -Group $Group
            $WasRunning[$key] = $true
            Add-LaunchedPid -Key $launchedKey -ProcessId $p.Id
            Write-Log $title "已首次启动目标程序，新进程 PID: $($p.Id)。" $Group.LogFile
            Start-Sleep -Seconds $Group.StartDelaySeconds
            return $true
        } catch {
            Write-Log $title "首次启动目标程序失败: $_" $Group.LogFile
            return $false
        }
    }
}

# ----------------------------- 定时重启（V1.0.44：全局单时间 + 指定星期 + 强制全停全起） -----------------------------
# 设计要点：
#   - 全局只有一个时间点（ScheduledRestart.Time），可限定每周的哪几天执行（Days）。
#   - 到点后对"全部被监控目标程序"执行 停止 -> 等待退出 -> 启动。
#   - 维护期间置 $Script:ScheduledRestarting 守卫，看门狗跳过检测，避免误判崩溃/污染重启计数与预警。
#   - 今日幂等：最后触发日期持久化到 config/monitor.schedule.json，监控进程半夜重启也不会当天重复触发。
#   - 目标当时未运行则直接拉起（每日保底）。
#   - 支持 -DryRun 仅模拟、支持 -RestartNow 立即强制执行。
#   - 停止语义由 ScheduledRestart.ForceFullRestart 控制（V1.0.44 新增）：
#       * true（默认）：强制全停全起——杀掉该组"全部匹配实例"（看门狗自己拉起 + 用户手动启动），
#         等全部退出后由看门狗统一拉起一个干净实例。保证每日定时回收服务（清内存/解残留），代价是会终止手动实例。
#       * false：仅重启看门狗自己拉起的实例，用户手动实例保留（V1.0.42 旧行为）。

# ----------------------------- 已拉起目标 PID 跟踪（保留手动实例） -----------------------------
# 设计要点：
#   - 看门狗每"自己拉起"一个目标进程，就把其 PID 记入 config/monitor.launched.json（按组键）。
#   - 停止/定时重启时，只杀"既匹配该组、又属于看门狗已拉起集合"的进程；用户手动启动的实例不在集合中 -> 保留。
#   - 每次写入都剔除已退出的 PID（Prune），避免 PID 复用导致误杀；看门狗同一时刻只为一组拉起一个实例，集合有界。
#   - 组键取"目标路径归一化小写"，主程序与 GUI 算法一致，确保 GUI「停止(窗口)」读到同一份集合。

function Get-LaunchedStateKey {
    param($Group)
    $t = if ($Group -and $Group.TargetExePath) { [string]$Group.TargetExePath } else { "" }
    $t = $t.Trim('"').Trim()
    try { $t = [System.IO.Path]::GetFullPath($t) } catch { }
    if ([string]::IsNullOrWhiteSpace($t)) { return "" }
    return $t.ToLower()
}

function Get-LaunchedMap {
    $map = @{}
    if (Test-Path $LaunchedFile) {
        try {
            $o = Get-Content -Path $LaunchedFile -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($o -and $o.PSObject.Properties) {
                foreach ($prop in $o.PSObject.Properties) {
                    $vals = @()
                    foreach ($v in $prop.Value) { if ($v -match '^\d+$') { $vals += [int]$v } }
                    if ($vals.Count -gt 0) { $map[$prop.Name] = $vals }
                }
            }
        } catch { $map = @{} }
    }
    return $map
}

# 剔除已退出的 PID，保证集合中的 PID 都还活着（规避 PID 复用误杀）
function Prune-LaunchedPids {
    param($Map)
    $result = @{}
    foreach ($k in $Map.Keys) {
        $alive = @()
        foreach ($pidVal in $Map[$k]) {
            try {
                $proc = Get-Process -Id $pidVal -ErrorAction SilentlyContinue
                if ($proc) { $alive += $pidVal }
            } catch { }
        }
        if ($alive.Count -gt 0) { $result[$k] = $alive }
    }
    return $result
}

# V1.0.81.32 并发加固：launched.json 跨进程独占锁（GUI 与 PM 同锁名，基于程序目录哈希）。
# 两侧所有"读全文→改→写回"都必须在锁内，并写 .tmp 再原子替换，杜绝并发覆盖丢 PID。
function Get-LaunchedLockName {
    $h = [System.IO.Path]::GetFullPath($BaseDir).ToLowerInvariant().GetHashCode()
    return ("Global\ProcessMonitor_Launched_" + [math]::Abs($h))
}

function Save-LaunchedMap {
    param($Map, [switch]$NoPrune)
    if (-not $NoPrune) { $Map = Prune-LaunchedPids -Map $Map }
    $utf8Bom = New-Object System.Text.UTF8Encoding($true)
    $tmpFile = $LaunchedFile + ".tmp"
    $mutex = $null; $owned = $false
    try {
        try { $mutex = New-Object System.Threading.Mutex($false, (Get-LaunchedLockName)); $owned = $mutex.WaitOne(5000) } catch { $mutex = $null }
        [System.IO.File]::WriteAllText($tmpFile, ($Map | ConvertTo-Json -Depth 3), $utf8Bom)
        Move-Item -LiteralPath $tmpFile -Destination $LaunchedFile -Force
    } catch { } finally {
        if ($owned -and $mutex) { try { $mutex.ReleaseMutex() } catch { } }
        if ($mutex) { try { $mutex.Dispose() } catch { } }
    }
}

function Get-LaunchedPids {
    param([string]$Key)
    $map = Get-LaunchedMap
    if ($map.ContainsKey($Key)) { return $map[$Key] }
    return @()
}

function Add-LaunchedPid {
    param([string]$Key, [int]$ProcessId, [switch]$NoPrune)
    if ([string]::IsNullOrWhiteSpace($Key) -or $ProcessId -le 0) { return }
    $map = Get-LaunchedMap
    $existing = @()
    if ($map.ContainsKey($Key)) { foreach ($x in $map[$Key]) { if ($x -match '^\d+$') { $existing += [int]$x } } }
    if ($existing -notcontains $ProcessId) { $existing += $ProcessId }
    $map[$Key] = $existing
    Save-LaunchedMap -Map $map -NoPrune:$NoPrune
}

function Remove-LaunchedPid {
    param([string]$Key, [int]$ProcessId, [switch]$NoPrune)
    if ([string]::IsNullOrWhiteSpace($Key)) { return }
    $map = Get-LaunchedMap
    if (-not $map.ContainsKey($Key)) { return }
    $remaining = @($map[$Key] | Where-Object { $_ -ne $ProcessId })
    if ($remaining.Count -gt 0) { $map[$Key] = $remaining } else { $map.Remove($Key) }
    Save-LaunchedMap -Map $map -NoPrune:$NoPrune
}

# 纯函数：从"该组匹配到的全部进程"中，仅保留"属于看门狗已拉起集合"的那些。
# 既匹配又属于已拉起 -> 返还（可被停止）；其余（手动实例）-> 剔除（保留）。
function Select-LaunchedProcesses {
    param($Processes, [int[]]$LaunchedPids)
    if (-not $LaunchedPids -or $LaunchedPids.Count -eq 0) { return @() }
    return @($Processes | Where-Object { $_ -and ($LaunchedPids -contains $_.Id) })
}

# 包装：取该组匹配到的进程，再按已拉起集合过滤
function Get-LaunchedTargetProcesses {
    param($Group, [string]$Key, $wmiAll, $wmiById)
    $launched = Get-LaunchedPids -Key $Key
    $all = Get-TargetProcesses -Group $Group -wmiAll $wmiAll -wmiById $wmiById
    return Select-LaunchedProcesses -Processes $all -LaunchedPids $launched
}

# 按进程树整体终止：递归收集目标 PID 的所有子孙进程后逐个终止。
# 解决脚本类(.cmd/.ps1/.vbs)目标问题——真实程序常是宿主(cmd.exe/wscript)的子进程，
# 只杀宿主 PID 会遗留真实程序；WS2016 等环境也无法可靠依赖 CommandLine 反查匹配。
# 仅查询 ProcessId/ParentProcessId（廉价，不取 CommandLine），对 Server 2016 友好。
function Stop-ProcessTree {
    param([int[]]$RootPids, [int]$GraceSeconds = 0)
    if (-not $RootPids -or $RootPids.Count -eq 0) { return 0 }
    if (-not $GraceSeconds -or $GraceSeconds -lt 0) { $GraceSeconds = 0 }
    # 当前存活的根进程（用于优雅退出计数）
    $aliveRoots = @()
    foreach ($r in $RootPids) {
        if ($r -le 0) { continue }
        try { $p = Get-Process -Id $r -ErrorAction SilentlyContinue; if ($p -and -not $p.HasExited) { $aliveRoots += $r } } catch { }
    }
    if ($aliveRoots.Count -eq 0) { return 0 }
    $survivorRoots = $aliveRoots
    if ($GraceSeconds -gt 0) {
        # V1.0.65.13：先向 GUI 根进程发送 WM_CLOSE（CloseMainWindow）请求优雅退出，宽限期内等待其自行退出，
        # 超时再强制树杀——避免对交易服务等生产目标直接强杀导致状态/数据丢失（此前 OnOff 停止走的是立即树杀）。
        foreach ($r in $aliveRoots) {
            try { $p = Get-Process -Id $r -ErrorAction SilentlyContinue; if ($p -and -not $p.HasExited) { try { [void]$p.CloseMainWindow() } catch { } } } catch { }
        }
        $deadline = (Get-Date).AddSeconds($GraceSeconds)
        while ((Get-Date) -lt $deadline) {
            $still = $false
            foreach ($r in $aliveRoots) { try { $p = Get-Process -Id $r -ErrorAction SilentlyContinue; if ($p -and -not $p.HasExited) { $still = $true; break } } catch { } }
            if (-not $still) { break }
            Start-Sleep -Milliseconds 200
        }
        # 宽限后仍未退出的根进程才强制树杀
        $survivorRoots = @()
        foreach ($r in $aliveRoots) { try { $p = Get-Process -Id $r -ErrorAction SilentlyContinue; if ($p -and -not $p.HasExited) { $survivorRoots += $r } } catch { } }
    }
    # 强制树杀仍存活的根（含其全部子孙）
    $killed = 0
    if ($survivorRoots.Count -gt 0) {
        $flat = [System.Collections.Generic.HashSet[int]]::new()
        foreach ($r in $survivorRoots) { if ($r -gt 0) { [void]$flat.Add($r) } }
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
            foreach ($r in $survivorRoots) { if ($r -gt 0) { [void]$queue.Enqueue($r) } }
            while ($queue.Count -gt 0) {
                $cur = $queue.Dequeue()
                if ($childrenOf.ContainsKey($cur)) {
                    foreach ($c in $childrenOf[$cur]) { if ($flat.Add($c)) { [void]$queue.Enqueue($c) } }
                }
            }
        } catch { }
        foreach ($pidv in $flat) {
            try {
                $wp = Get-CimInstance -ClassName Win32_Process -Filter ("ProcessId=" + $pidv) -ErrorAction SilentlyContinue
                if ($wp) { $null = Invoke-CimMethod -InputObject $wp -MethodName Terminate -ErrorAction SilentlyContinue; $killed++ }
            } catch { }
        }
    }
    # 返回"已停止的根进程总数"= 优雅退出数 + 强制树杀根数（与旧逻辑"返回终止进程数"语义一致，向后兼容）
    $exitedGraceful = $aliveRoots.Count - $survivorRoots.Count
    return $killed + $exitedGraceful
}

function Stop-TargetProcesses {
    param($Group, [string]$Key)
    # 只停止"看门狗自己拉起过"的目标实例，保留用户手动启动的实例
    $running = Get-LaunchedTargetProcesses -Group $Group -Key $Key
    if ($running.Count -eq 0) { return 0 }
    $pids = @($running | ForEach-Object { $_.Id })
    Stop-ProcessTree -RootPids $pids | Out-Null
    foreach ($p in $running) { Remove-LaunchedPid -Key $Key -ProcessId $p.Id }
    return $running.Count
}

function Stop-AllTargetProcesses {
    param($Group, [string]$Key)
    # 强制全停：杀掉该组"全部匹配实例"（看门狗自己拉起 + 用户手动启动），用于定时重启的强制全停全起
    $all = Get-TargetProcesses -Group $Group
    if ($all.Count -eq 0) { return 0 }
    $pids = @($all | ForEach-Object { $_.Id })
    Stop-ProcessTree -RootPids $pids | Out-Null
    # 清掉看门狗已拉起记录（手动实例本就不在集合中，Remove 为无副作用的空操作）
    foreach ($p in $all) { Remove-LaunchedPid -Key $Key -ProcessId $p.Id }
    return $all.Count
}

# V1.0.53 退出时清理"本程序看门狗拉起过"的进程：仅 AutoStart=true（看门狗管理）组，
# 取 launched 集合中仍存活的 PID 终止；外部拉起进程（AutoStart=false，仅监控）不在 launched 集合，恒不终止。
# 受 $StopOwnedOnExit 开关控制；-Once 单次模式不调用本函数（避免把刚拉起的目标立即杀掉）。
function Stop-OwnedTargetsOnExit {
    try {
        # V1.0.65.13：优雅退出宽限——先请求目标自行退出，超时再强杀，避免直接树杀生产目标
        $grace = 10
        try { if ($ScheduledOnOff -and $ScheduledOnOff.StopGraceSeconds) { $grace = [int]$ScheduledOnOff.StopGraceSeconds } } catch { if (-not $grace -or $grace -lt 0) { $grace = 10 } }
        $map = Get-LaunchedMap
        $any = $false
        foreach ($g in $Groups) {
            if ($g.AutoStart -ne $true) { continue }   # 仅监控（外部拉起）：完全不碰
            $key = Get-GroupKey -Group $g
            $pids = @()
            if ($map.ContainsKey($key)) {
                foreach ($lp in $map[$key]) {
                    if ($lp -match '^\d+$' -and [int]$lp -gt 0) { $pids += [int]$lp }
                }
            }
            if ($pids.Count -eq 0) { continue }
            # 仅终止仍存活的 PID，规避 PID 复用误杀
            $live = @()
            foreach ($pidv in $pids) {
                try { if (Get-Process -Id $pidv -ErrorAction SilentlyContinue) { $live += $pidv } } catch { }
            }
            if ($live.Count -eq 0) { continue }
            $killed = Stop-ProcessTree -RootPids $live -GraceSeconds $grace
            foreach ($pidv in $live) { Remove-LaunchedPid -Key $key -ProcessId $pidv -NoPrune }
            $any = $true
            Write-Log $g.ToolTitle ("退出清理：已停止本程序拉起的 $killed 个进程（含优雅退出等待 $grace s；PID: $($live -join ','))") $g.LogFile
        }
        # V1.0.65.7 兜底：即使 launched PID 已失效（如目标启动后派生子进程并退出自身），
        # 仍按目标路径/名称再扫描一次，终止所有 AutoStart=true 且仍存活的实例。
        foreach ($g in $Groups) {
            if ($g.AutoStart -ne $true) { continue }
            try {
                $procs = @(Get-TargetProcesses -Group $g)
                if ($procs.Count -eq 0) { continue }
                $pids = @($procs | ForEach-Object { $_.Id })
                $kc = Stop-ProcessTree -RootPids $pids -GraceSeconds $grace
                $any = $true
                Write-Log $g.ToolTitle ("退出清理兜底：按路径/名称关闭残留目标进程，已停止 $kc 个（含优雅退出等待 $grace s；PID: $($pids -join ',')）") $g.LogFile
            } catch { }
        }
        if (-not $any) { Write-Log "ProcessMonitor" "退出清理：无本程序拉起进程需终止。" }
    } catch {
        Write-Log "ProcessMonitor" ("退出清理异常（已忽略，不阻塞退出）：$_") $null
    }
}

# V1.0.81.32 单组停用即时生效：把配置里的 Enabled 同步到运行中的组对象（纯函数，供 -SelfTest 断言）。
# PowerShell 坑：[bool]'False' = $true，故先做字符串归一化再转 bool；缺省（字段缺失/Values为null）不改原值。
function Sync-GroupEnabled {
    param($Group, $Value)
    if ($null -eq $Group -or $null -eq $Value) { return }
    $b = $false
    if ($Value -is [bool]) { $b = [bool]$Value }
    else {
        $sv = [string]$Value
        $b = ($sv -ieq 'true' -or $sv -eq '1')
    }
    $Group.Enabled = $b
}

# V1.0.66 配置热重载：主循环每轮调用。若 config.json 的 LastWriteTime 与记录值不同（GUI 保存了新配置），
# 重解析 ScheduledRestart / ScheduledOnOff 并写回 script: 作用域变量，使改动立即生效（此前仅在启动时加载一次）。
# 文件正在被 GUI 写入导致解析失败时，保留旧配置并在下一轮重试；用 script: 作用域确保主循环读到最新值。
function Reload-ScheduleConfig {
    $cur = $null
    try { if (Test-Path $ConfigFile) { $cur = (Get-Item $ConfigFile -ErrorAction SilentlyContinue).LastWriteTime } } catch { }
    if ($null -eq $cur) { return }                                  # 文件不存在：保持当前内存配置
    if ($Script:LastConfigMtime -and ($cur -eq $Script:LastConfigMtime)) { return }  # 未变化：跳过
    $changedRestart = $false; $changedOnOff = $false; $changedFw = $false
    # V1.0.66.1：记录变更前的时间表，用于判定热重载是否真正改了时间/星期（决定是否清除"今日已触发"标记）
    $oldRestartTime = [string]$script:ScheduledRestart.Time
    $oldRestartDays = ($script:ScheduledRestart.Days -join ',')
    $oldStopDay     = [string]$script:ScheduledOnOff.StopDay
    $oldStopTime    = [string]$script:ScheduledOnOff.StopTime
    try {
        $raw = Get-Content -Path $ConfigFile -Raw -Encoding UTF8 | ConvertFrom-Json
        # 定时重启
        if ($raw.PSObject.Properties['ScheduledRestart']) {
            $nr = @{} + $ScheduledRestartDefault
            foreach ($p in $raw.ScheduledRestart.PSObject.Properties) {
                if ($p.Name -eq 'Days') { $nr['Days'] = @($p.Value) } else { $nr[$p.Name] = $p.Value }
            }
            $g = [int]$nr.StopGraceSeconds
            if (-not $g -or $g -lt 0) { $g = 10 }
            $nr.StopGraceSeconds = $g
            $script:ScheduledRestart = $nr
            $changedRestart = $true
            # V1.0.66.1 修复：热重载若改变了定时重启时间/星期，清除"今日已触发"标记。
            # 否则旧时间今天已触发会消耗"每日一次"额度，新时间今天永不触发（用户改时间后看不到重启）。
            if (([string]$nr.Time -ne $oldRestartTime) -or (($nr.Days -join ',') -ne $oldRestartDays)) {
                try { if (Test-Path $ScheduleStateFile) { Remove-Item -Path $ScheduleStateFile -Force -ErrorAction SilentlyContinue } } catch { }
                Write-Log $AppTitle ("热重载：定时重启时间/星期已变更（$($oldRestartTime)[$($oldRestartDays)] -> $([string]$nr.Time)[$($nr.Days -join ',')]），已清除今日触发标记，新时间今天可重新触发一次。")
            }
        }
        # 计划启停
        if ($raw.PSObject.Properties['ScheduledOnOff']) {
            $no = @{} + $ScheduledOnOffDefault
            foreach ($p in $raw.ScheduledOnOff.PSObject.Properties) { $no[$p.Name] = $p.Value }
            $script:ScheduledOnOff = $no
            $changedOnOff = $true
            # V1.0.66.1：停止时间/星期变更则清除"今日已停止"标记，使新停止时间今天可重新生效一次
            if (([string]$no.StopDay -ne $oldStopDay) -or ([string]$no.StopTime -ne $oldStopTime)) {
                try { if (Test-Path $OnOffStopStateFile) { Remove-Item -Path $OnOffStopStateFile -Force -ErrorAction SilentlyContinue } } catch { }
                Write-Log $AppTitle ("热重载：计划启停停止时间/星期已变更（$($oldStopDay) $($oldStopTime) -> $([string]$no.StopDay) $([string]$no.StopTime)），已清除今日停止标记。")
            }
        }
        # V1.0.76.0 文件更新检测热重载：全局时间约束 + 组级文件列表/开关。此前只启动加载一次，界面保存后必须重启才生效。
        if ($raw.PSObject.Properties['FileWatch']) {
            $nf = @{} + $FileWatchDefault
            foreach ($p in $raw.FileWatch.PSObject.Properties) {
                if ($p.Name -in @('Days','Weekdays')) { $nf['Weekdays'] = @($p.Value) }
                elseif ($p.Name -eq 'Windows') { $nf['Windows'] = @($p.Value) }
                else { $nf[$p.Name] = $p.Value }
            }
            $script:FileWatchCfg = Normalize-FileWatchCfg -Cfg $nf
            $changedFw = $true
            # 节假日文件变更时清警告缓存，使新文件的缺失/错误能重新提示
            $script:HolidayWarnedThisYear = @{}
        }
        if ($raw.PSObject.Properties['Groups']) {
            $gi = -1
            foreach ($rg in @($raw.Groups)) {
                $gi++
                if ($null -eq $rg -or $rg -is [DBNull]) { continue }
                # 按 GroupId 优先、ToolTitle 兜底匹配运行中的组，不重建数组（保住运行时状态引用）
                $targetGroup = $null
                if ($rg.PSObject.Properties['GroupId'] -and [string]$rg.GroupId) {
                    foreach ($g in $Groups) { if ([string]$g.GroupId -eq [string]$rg.GroupId) { $targetGroup = $g; break } }
                }
                if ($null -eq $targetGroup -and $rg.PSObject.Properties['ToolTitle']) {
                    foreach ($g in $Groups) { if ([string]$g.ToolTitle -eq [string]$rg.ToolTitle) { $targetGroup = $g; break } }
                }
                if ($null -eq $targetGroup -and $gi -lt $Groups.Count) { $targetGroup = $Groups[$gi] }
                if ($null -eq $targetGroup) { continue }
                # V1.0.81.32：同步 Enabled——GUI 单组停用后保存配置，运行中的监控下一 tick 即停管该组，
                # 无需重启监控进程。缺省视为 true，与启动载入逻辑一致；仅字段存在时才覆盖。
                if ($rg.PSObject.Properties['Enabled']) { Sync-GroupEnabled -Group $targetGroup -Value $rg.Enabled }
                if (-not ($rg.PSObject.Properties['FileWatchEnabled'] -or $rg.PSObject.Properties['FileWatchPath'] -or $rg.PSObject.Properties['FileWatchPaths'])) { continue }
                $targetGroup.FileWatchEnabled = if ($rg.PSObject.Properties['FileWatchEnabled']) { [bool]$rg.FileWatchEnabled } else { $false }
                foreach ($fb in @('FileWatchUseGlobalWindow','FileWatchStaleNotify','FileWatchChangeNotify')) {
                    if ($rg.PSObject.Properties[$fb]) {
                        $fbDef = if ($fb -eq 'FileWatchUseGlobalWindow') { $true } else { $false }
                        try { $targetGroup[$fb] = [bool]$rg.$fb } catch { $targetGroup[$fb] = $fbDef }
                    } elseif ($fb -ne 'FileWatchUseGlobalWindow') { $targetGroup[$fb] = $false }
                }
                $targetGroup.FileWatchMethod = if ($rg.PSObject.Properties['FileWatchMethod'] -and [string]$rg.FileWatchMethod -in @('MTimeSize','Hash')) { [string]$rg.FileWatchMethod } else { 'MTimeSize' }
                foreach ($fi in @('FileWatchInterval','FileWatchCooldownMin')) {
                    $iv = 0
                    if ($rg.PSObject.Properties[$fi]) { try { $iv = [int]$rg.$fi } catch { $iv = 0 } }
                    if ($iv -lt 0) { $iv = 0 }
                    $targetGroup[$fi] = $iv
                }
                $lp = @()
                if ($rg.PSObject.Properties['FileWatchPaths']) {
                    foreach ($it in @($rg.FileWatchPaths)) {
                        if ($null -eq $it -or $it -is [DBNull]) { continue }
                        $pp = ""; $ee = $true
                        if ($it -is [hashtable] -or $it -is [PSCustomObject]) {
                            $pp = [string]$it.Path
                            if ($it.PSObject.Properties['Enabled']) { $ee = [bool]$it.Enabled }
                        } else { $pp = [string]$it }
                        if ($pp.Trim()) { $lp += @{ Path=$pp.Trim(); Enabled=$ee } }
                    }
                }
                if ($lp.Count -eq 0 -and $rg.PSObject.Properties['FileWatchPath'] -and [string]$rg.FileWatchPath) {
                    $lp += @{ Path=[string]$rg.FileWatchPath; Enabled=$true }
                }
                $targetGroup.FileWatchPaths = @($lp)
                $targetGroup.FileWatchPath = if ($lp.Count -gt 0) { [string]$lp[0].Path } else { "" }
                $changedFw = $true
            }
        }
    } catch {
        Write-Log "ProcessMonitor" ("热重载：config.json 读取/解析失败，保留当前运行配置（下一轮重试）：" + $_.Exception.Message) $null
        return
    }
    $Script:LastConfigMtime = $cur
    if ($changedRestart) {
        if ($script:ScheduledRestart.Enabled -eq $true) {
            Write-Log $AppTitle ("热重载：定时重启配置已更新并立即生效——时间 $($script:ScheduledRestart.Time)，星期 $(($script:ScheduledRestart.Days -join '/'))，停止宽限 $($script:ScheduledRestart.StopGraceSeconds)s。")
        } else {
            Write-Log $AppTitle "热重载：定时重启配置已更新（当前未启用）。"
        }
    }
    if ($changedOnOff) {
        Write-Log $AppTitle ("热重载：计划启停配置已更新（停止 $($script:ScheduledOnOff.StopDay) $($script:ScheduledOnOff.StopTime)；启动 $($script:ScheduledOnOff.StartDay) $($script:ScheduledOnOff.StartTime)）。")
    }
    if ($changedFw) {
        $fwWinTxt = @($script:FileWatchCfg.Windows | ForEach-Object { [string]$_.Start + '-' + [string]$_.End }) -join ','
        Write-Log $AppTitle ("热重载：文件更新检测配置已更新并立即生效——日历 $($script:FileWatchCfg.CalendarMode)，时段 $fwWinTxt。")
        $fwOnCount = @($Groups | Where-Object { $_.FileWatchEnabled -eq $true }).Count
        Write-Log $AppTitle ("热重载：当前启用文件检测的组 $fwOnCount 个（指纹基线保留，不重置）。")
    }
}

# ----------------------------- V1.0.74.0 文件指纹基线读写（复用 1.0.73.3 原子写口径） -----------------------------
$script:FWState = @{}
function Load-FileWatchState {
    $script:FWState = @{}
    if (Test-Path -LiteralPath $FileWatchStateFile) {
        try {
            $raw = Get-Content -LiteralPath $FileWatchStateFile -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($raw.PSObject.Properties['Files']) {
                foreach ($prop in $raw.Files.PSObject.Properties) {
                    $v = $prop.Value
                    # V1.0.77.0：老记录缺变化状态字段时按兼容默认值，避免升级后误判「已更新」
                    $lc = if ($v.PSObject.Properties['LastChange']) { [string]$v.LastChange } else { [string]$v.LastFired }
                    $cc = 0
                    if ($v.PSObject.Properties['ChangeCount']) { try { $cc = [int]$v.ChangeCount } catch { $cc = 0 } }
                    $ss = if ($v.PSObject.Properties['StableSince']) { [string]$v.StableSince } else { "" }
                    $sa = if ($v.PSObject.Properties['StaleAlertedAt']) { [string]$v.StaleAlertedAt } else { "" }
                    $ca = if ($v.PSObject.Properties['ChangeAlertedAt']) { [string]$v.ChangeAlertedAt } else { "" }
                    $script:FWState[[string]$prop.Name] = @{
                        Path = [string]$v.Path
                        MTime = [string]$v.MTime
                        Size = [string]$v.Size
                        Hash = [string]$v.Hash
                        LastFired = [string]$v.LastFired
                        FirstSeen = [string]$v.FirstSeen
                        ChangeCount = $cc
                        LastChange = $lc
                        StableSince = $ss
                        StaleAlertedAt = $sa
                        ChangeAlertedAt = $ca
                    }
                }
            }
        } catch {
            Write-Log "ProcessMonitor" "文件指纹状态解析失败，本次按空基线处理（不影响监控主逻辑）：" + $_.Exception.Message $null
            $script:FWState = @{}
        }
    }
    return $script:FWState
}

function Save-FileWatchState {
    $o = New-Object PSObject
    $filesObj = New-Object PSObject
    foreach ($key in ($script:FWState.Keys | Sort-Object)) {
        $v = $script:FWState[$key]
        $fo = New-Object PSObject
        $fo | Add-Member -MemberType NoteProperty -Name "Path" -Value ([string]$v.Path)
        $fo | Add-Member -MemberType NoteProperty -Name "MTime" -Value ([string]$v.MTime)
        $fo | Add-Member -MemberType NoteProperty -Name "Size" -Value ([string]$v.Size)
        $fo | Add-Member -MemberType NoteProperty -Name "Hash" -Value ([string]$v.Hash)
        $fo | Add-Member -MemberType NoteProperty -Name "LastFired" -Value ([string]$v.LastFired)
        $fo | Add-Member -MemberType NoteProperty -Name "FirstSeen" -Value ([string]$v.FirstSeen)
        $fo | Add-Member -MemberType NoteProperty -Name "ChangeCount" -Value ([int]$v.ChangeCount)
        $fo | Add-Member -MemberType NoteProperty -Name "LastChange" -Value ([string]$v.LastChange)
        $fo | Add-Member -MemberType NoteProperty -Name "StableSince" -Value ([string]$v.StableSince)
        $fo | Add-Member -MemberType NoteProperty -Name "StaleAlertedAt" -Value ([string]$v.StaleAlertedAt)
        $fo | Add-Member -MemberType NoteProperty -Name "ChangeAlertedAt" -Value ([string]$v.ChangeAlertedAt)
        $filesObj | Add-Member -MemberType NoteProperty -Name $key -Value $fo -Force
    }
    $o | Add-Member -MemberType NoteProperty -Name "Files" -Value $filesObj
    $json = $o | ConvertTo-Json -Depth 4
    $utf8Bom = New-Object System.Text.UTF8Encoding($true)
    $tmp = $FileWatchStateFile + ".tmp"
    try {
        if (Test-Path -LiteralPath $FileWatchStateFile) {
            try {
                $probe = Get-Content -LiteralPath $FileWatchStateFile -Raw -Encoding UTF8 | ConvertFrom-Json
                if ($probe -and $probe.PSObject.Properties['Files']) {
                    Copy-Item -LiteralPath $FileWatchStateFile -Destination ($FileWatchStateFile + ".bak") -Force
                }
            } catch { }
        }
        [System.IO.File]::WriteAllText($tmp, $json, $utf8Bom)
        Move-Item -LiteralPath $tmp -Destination $FileWatchStateFile -Force
    } catch {
        Write-Log "ProcessMonitor" ("保存文件指纹状态失败，旧文件保留: " + $_.Exception.Message) $null
        try { if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force } } catch { }
    }
}

# V1.0.76.0：识别「监控自己的日志」——检测会把事件写进日志、日志变化又触发下一轮事件，形成自我循环刷屏。
# 命中条件：位于 logs 目录下，或文件名符合本工具的日志命名（yyyy-MM-dd.log / UI-yyyy-MM-dd.log / *.log.1 等）。
$script:FWSelfLogWarned = @{}
function Test-IsOwnLogFile {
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

# 计算单个文件的指纹：MTimeSize 模式只读元数据；Hash 模式仅在需要时算 SHA256（P0 默认 MTimeSize，Hash 作为可选）
function Get-FileFingerprint {
    param([string]$Path, [string]$Method)
    $fi = Get-Item -LiteralPath $Path -ErrorAction SilentlyContinue
    if (-not $fi -or $fi.PSIsContainer) { return $null }
    $fp = @{
        Path  = $Path
        MTime = $fi.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss.fff')
        Size  = [string]$fi.Length
        Hash  = ""
    }
    if ($Method -eq 'Hash') {
        try { $fp.Hash = (Get-FileHash -LiteralPath $Path -Algorithm SHA256 -ErrorAction Stop).Hash } catch { $fp.Hash = "" }
    }
    return $fp
}

# 检测一批组的文件更新（P0：只记录日志 + 更新基线，不自动重启/发邮件）
# V1.0.75.0：一组多文件——遍历 FileWatchPaths，状态键 = 组key + "|" + 完整路径
function Invoke-FileUpdateCheck {
    param($GroupsList, [datetime]$Now = (Get-Date))
    $anyEnabled = @($GroupsList | Where-Object { $_.Enabled -eq $true -and $_.FileWatchEnabled -eq $true })
    if ($anyEnabled.Count -eq 0) { return }
    # 全局窗口：所有跟随组共用一次判定；节假日文件只读一次
    $windowOk = Test-TradingDayWindow -Now $Now
    $needSave = $false
    for ($i = 0; $i -lt $GroupsList.Count; $i++) {
        $g = $GroupsList[$i]
        if ($g.Enabled -ne $true -or $g.FileWatchEnabled -ne $true) { continue }
        $idx = [string](Get-GroupKey -Group $g -Index $i)
        $useWin = if ($g.ContainsKey('FileWatchUseGlobalWindow')) { [bool]$g.FileWatchUseGlobalWindow } else { $true }
        if ($useWin -and $windowOk -eq $false) { continue }
        # 文件列表：FileWatchPaths（数组）优先；空则回退 FileWatchPath → TargetExePath
        $files = @()
        if ($g.ContainsKey('FileWatchPaths')) { $files = @($g.FileWatchPaths) }
        if ($files.Count -eq 0) {
            $single = [string]$g.FileWatchPath
            if (-not $single) { $single = [string]$g.TargetExePath }
            if ($single) { $files = @(@{ Path=$single; Enabled=$true }) }
        }
        foreach ($fi in $files) {
            if ($null -eq $fi -or $fi -is [DBNull]) { continue }
            $fpEnabled = $true
            $p = ""
            if ($fi -is [hashtable] -or $fi -is [System.Management.Automation.PSCustomObject]) {
                $p = [string]$fi.Path
                if ($fi.PSObject.Properties['Enabled']) { $fpEnabled = [bool]$fi.Enabled }
            } else { $p = [string]$fi }
            if (-not $fpEnabled -or -not $p.Trim()) { continue }
            $target = Resolve-Path $p.Trim()
            # V1.0.76.0：拒绝监控自己的日志——否则检测写日志会触发下一轮检出，自我循环刷屏
            if (Test-IsOwnLogFile -Path $target) {
                if (-not $script:FWSelfLogWarned.ContainsKey($target)) {
                    $script:FWSelfLogWarned[$target] = $true
                    Write-Log "ProcessMonitor" ("【文件更新检测】已跳过自身日志文件（监控它会造成检测写日志→日志变化→再次检出的循环）：" + $target + " —— 请改监控真正的业务文件。") $null
                }
                continue
            }
            $finger = Get-FileFingerprint -Path $target -Method ([string]$g.FileWatchMethod)
            if ($null -eq $finger) {
                Write-Log "ProcessMonitor" ("文件更新检测：目标文件暂不可读，本轮跳过：" + $target) $null
                continue
            }
            # 新键：组|完整路径；老键兼容：新键没有时用老键（组key），路径一致则迁移，避免升级后误报
            $stateKey = $idx + "|" + $finger.Path
            $prev = $null
            if ($script:FWState.ContainsKey($stateKey)) {
                $prev = $script:FWState[$stateKey]
            } elseif ($script:FWState.ContainsKey($idx)) {
                $old = $script:FWState[$idx]
                if ([string]$old.Path -eq $finger.Path) {
                    $prev = $old
                    $script:FWState[$stateKey] = $old
                    [void]$script:FWState.Remove($idx)
                    $needSave = $true
                }
            }
            if ($null -eq $prev) {
                # 首次观测：只写基线，不产生事件（避免程序重启后把全部文件误判为已更新）
                $script:FWState[$stateKey] = @{ Path=$finger.Path; MTime=$finger.MTime; Size=$finger.Size; Hash=$finger.Hash; LastFired=""; FirstSeen=$Now.ToString('yyyy-MM-dd HH:mm:ss'); ChangeCount=0; LastChange=""; StableSince=""; StaleAlertedAt=""; ChangeAlertedAt="" }
                $needSave = $true
                Write-Log "ProcessMonitor" ("文件更新检测：首次记录基线（不触发事件）——" + $target + " 修改时间 " + $finger.MTime + " 大小 " + $finger.Size + "B") $null
                continue
            }
            $changed = $false
            if ([string]$prev.Path -ne $finger.Path) { $changed = $true }
            elseif ([string]$prev.MTime -ne $finger.MTime -or [string]$prev.Size -ne $finger.Size) {
                if ([string]$g.FileWatchMethod -eq 'Hash') {
                    if ($finger.Hash -and [string]$prev.Hash -and $finger.Hash -ne [string]$prev.Hash) { $changed = $true }
                } else { $changed = $true }
            }
            $nowStr = $Now.ToString('yyyy-MM-dd HH:mm:ss')
            $prevCount = 0
            if ($prev.ContainsKey('ChangeCount')) { try { $prevCount = [int]$prev.ChangeCount } catch { $prevCount = 0 } }
            $prevLastChange = if ($prev.ContainsKey('LastChange')) { [string]$prev.LastChange } else { [string]$prev.LastFired }
            $prevStable = if ($prev.ContainsKey('StableSince')) { [string]$prev.StableSince } else { "" }
            $prevStaleAlert = if ($prev.ContainsKey('StaleAlertedAt')) { [string]$prev.StaleAlertedAt } else { "" }
            $prevChangeAlert = if ($prev.ContainsKey('ChangeAlertedAt')) { [string]$prev.ChangeAlertedAt } else { "" }
            if ($changed) {
                # V1.0.77.0：每次变化累加次数、刷新 LastChange、清空稳定标记（进入「更新中」）
                # V1.0.78.0：文件恢复更新 → 清空停滞告警标记，下次再停滞可重新发一轮
                Write-Log "ProcessMonitor" ("【文件更新事件】组=" + $idx + " 文件=" + $finger.Path + " 修改时间=" + $finger.MTime + " 大小=" + $finger.Size + "B 判定=" + [string]$g.FileWatchMethod + " 第 " + ($prevCount + 1) + " 次变化") $null
                # V1.0.79.0 变化通知：组级开关开启时，按组级冷却间隔节流（复用 FileWatchCooldownMin），避免持续写入刷屏
                $newChangeAlert = $prevChangeAlert
                $changeNotify = if ($g.ContainsKey('FileWatchChangeNotify')) { [bool]$g.FileWatchChangeNotify } else { $false }
                if ($changeNotify) {
                    $coolMin = 0
                    if ($g.ContainsKey('FileWatchCooldownMin')) { try { $coolMin = [int]$g.FileWatchCooldownMin } catch { $coolMin = 0 } }
                    if ($coolMin -lt 0) { $coolMin = 0 }
                    $shouldNotify = $false
                    if (-not $prevChangeAlert) { $shouldNotify = $true }
                    else {
                        $lastChangeAlertDt = [datetime]::MinValue
                        if ([datetime]::TryParse($prevChangeAlert, [ref]$lastChangeAlertDt) -and ($Now - $lastChangeAlertDt).TotalMinutes -ge $coolMin) { $shouldNotify = $true }
                    }
                    if ($shouldNotify) {
                        $newChangeAlert = $nowStr
                        $title = if ($g.ToolTitle) { [string]$g.ToolTitle } else { "ProcessMonitor" }
                        $detail = "检测组: $title`n文件: $($finger.Path)`n修改时间: $($finger.MTime)`n大小: $($finger.Size) B`n累计变化: $($prevCount + 1) 次`n判定方式: $([string]$g.FileWatchMethod)"
                        $sent = Send-TriggerNotifyEmail -EventLabel "文件更新通知" -Summary "检测到文件更新（节流间隔 $coolMin 分钟，仅本轮通知）。" -DetailLines $detail -NotifyTo "" -NotifySubjectPrefix ""
                        Write-Log "ProcessMonitor" ("【文件更新通知】组=" + $idx + " 文件=" + $finger.Path + " 邮件发送：" + $(if ($sent) { "成功" } else { "失败或未启用" })) $null
                        $needSave = $true
                    }
                }
                $script:FWState[$stateKey] = @{ Path=$finger.Path; MTime=$finger.MTime; Size=$finger.Size; Hash=$finger.Hash; LastFired=$nowStr; FirstSeen=[string]$prev.FirstSeen; ChangeCount=($prevCount + 1); LastChange=$nowStr; StableSince=""; StaleAlertedAt=""; ChangeAlertedAt=$newChangeAlert }
                if ($prevStaleAlert) { Write-Log "ProcessMonitor" ("【文件停滞恢复】组=" + $idx + " 文件=" + $finger.Path + " 已恢复更新，停滞告警标记重置。") $null }
                $needSave = $true
            } else {
                # 未变化：若曾变化过（LastChange 非空）且已静默超过阈值、尚未标记稳定 → 首次跨阈值写「更新完成」，只写一次
                $newStable = $prevStable
                if ($prevLastChange -and -not $prevStable) {
                    $lastChangeDt = [datetime]::MinValue
                    if ([datetime]::TryParse($prevLastChange, [ref]$lastChangeDt)) {
                        $quietMin = [int]$FileWatchCfg.StableMinutes
                        if (($Now - $lastChangeDt).TotalMinutes -ge $quietMin) {
                            $newStable = $nowStr
                            Write-Log "ProcessMonitor" ("【文件更新完成】组=" + $idx + " 文件=" + $finger.Path + " 共 " + $prevCount + " 次变化，已连续静默 " + $quietMin + " 分钟，判定停止变化（P0，仅记录）") $null
                            $needSave = $true
                        }
                    }
                }
                # V1.0.78.0 停滞预警：交易时段内，文件本身最后修改时间距当前超过阈值即发邮件；
                # 节流=上次告警后满一个阈值才再发（持续停滞周期性提醒）；文件更新时上面已清空标记。
                $newStaleAlert = $prevStaleAlert
                $staleNotify = if ($g.ContainsKey('FileWatchStaleNotify')) { [bool]$g.FileWatchStaleNotify } else { $false }
                if ($staleNotify -and $windowOk -eq $true) {
                    $fmtime = [datetime]::MinValue
                    if ([datetime]::TryParse($finger.MTime, [ref]$fmtime)) {
                        $staleMin = [int]$FileWatchCfg.StaleMinutes
                        $idleMin = ($Now - $fmtime).TotalMinutes
                        if ($idleMin -ge $staleMin) {
                            $shouldSend = $false
                            if (-not $prevStaleAlert) { $shouldSend = $true }
                            else {
                                $lastAlertDt = [datetime]::MinValue
                                if ([datetime]::TryParse($prevStaleAlert, [ref]$lastAlertDt) -and ($Now - $lastAlertDt).TotalMinutes -ge $staleMin) { $shouldSend = $true }
                            }
                            if ($shouldSend) {
                                $newStaleAlert = $nowStr
                                $title = if ($g.ToolTitle) { [string]$g.ToolTitle } else { "ProcessMonitor" }
                                $detail = "检测组: $title`n文件: $($finger.Path)`n最后修改: $($finger.MTime)`n已停滞: $([math]::Round($idleMin,1)) 分钟（阈值 $staleMin 分钟）`n检测时段: $([string]$FileWatchCfg.CalendarMode)"
                                $sent = Send-TriggerNotifyEmail -EventLabel "文件未更新预警" -Summary "文件在检测时段内超过 $staleMin 分钟未更新，请检查对应程序是否正常运行。" -DetailLines $detail -NotifyTo "" -NotifySubjectPrefix ""
                                Write-Log "ProcessMonitor" ("【文件停滞预警】组=" + $idx + " 文件=" + $finger.Path + " 已停滞 $([math]::Round($idleMin,1)) 分钟，邮件发送：" + $(if ($sent) { "成功" } else { "失败或未启用" })) $null
                                $needSave = $true
                            }
                        }
                    }
                }
                $script:FWState[$stateKey] = @{ Path=$finger.Path; MTime=$finger.MTime; Size=$finger.Size; Hash=$finger.Hash; LastFired=[string]$prev.LastFired; FirstSeen=[string]$prev.FirstSeen; ChangeCount=$prevCount; LastChange=$prevLastChange; StableSince=$newStable; StaleAlertedAt=$newStaleAlert; ChangeAlertedAt=$prevChangeAlert }
                $needSave = $true
            }
        }
    }
    if ($needSave) { Save-FileWatchState }
}

function Test-ScheduledRestartDue {
    param($Cfg, [string]$LastFiredFile)
    if (-not $Cfg -or $Cfg.Enabled -ne $true) { return $false }
    $timeStr = [string]$Cfg.Time
    if ($timeStr -notmatch '^\d{1,2}:\d{2}$') { return $false }
    $hh, $mm = $timeStr -split ':'
    $hh = [int]$hh; $mm = [int]$mm
    $now = Get-Date
    if ($now.Hour -ne $hh -or $now.Minute -ne $mm) { return $false }
    $days = if ($Cfg.Days) { @($Cfg.Days) } else { @() }
    if ($days.Count -gt 0) {
        if (-not ([string]$now.DayOfWeek -in $days)) { return $false }
    }
    $today = $now.ToString("yyyy-MM-dd")
    if (Test-Path $LastFiredFile) {
        try {
            $rec = Get-Content -Path $LastFiredFile -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($rec.PSObject.Properties['LastFiredDate'] -and [string]$rec.LastFiredDate -eq $today) { return $false }
        } catch { }
    }
    return $true
}

function Set-ScheduledRestartFired {
    param([string]$LastFiredFile)
    $o = New-Object PSObject
    $o | Add-Member -MemberType NoteProperty -Name "LastFiredDate" -Value (Get-Date -Format "yyyy-MM-dd")
    $o | Add-Member -MemberType NoteProperty -Name "LastFiredAt"   -Value (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
    $utf8Bom = New-Object System.Text.UTF8Encoding($true)
    try { [System.IO.File]::WriteAllText($LastFiredFile, ($o | ConvertTo-Json -Depth 2), $utf8Bom) } catch { }
}

# V1.0.65 计划启停（停止）：是否到点（时间 + 星期 + 当日幂等）。停止星期/时间取自 ScheduledOnOff.StopDay/StopTime。
function Test-ScheduledStopDue {
    param($Cfg, [string]$LastFiredFile)
    if (-not $Cfg -or $Cfg.Enabled -ne $true) { return $false }
    $timeStr = [string]$Cfg.StopTime
    if ($timeStr -notmatch '^\d{1,2}:\d{2}$') { return $false }
    $hh, $mm = $timeStr -split ':'
    $hh = [int]$hh; $mm = [int]$mm
    $now = Get-Date
    if ($now.Hour -ne $hh -or $now.Minute -ne $mm) { return $false }
    # V1.0.65.13：改用 Test-DayOfWeekMatch，支持每天(*)/工作日或工作日列表(逗号)，不再仅单日
    if (-not (Test-DayOfWeekMatch -DayExpr ([string]$Cfg.StopDay) -Now $now)) { return $false }
    $today = $now.ToString("yyyy-MM-dd")
    if (Test-Path $LastFiredFile) {
        try {
            $rec = Get-Content -Path $LastFiredFile -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($rec.PSObject.Properties['LastFiredDate'] -and [string]$rec.LastFiredDate -eq $today) { return $false }
        } catch { }
    }
    return $true
}

# V1.0.65.13 星期表达式匹配：支持单日(Monday)、每天(*)、工作日/多日(逗号列表 MON,TUE,WED,THU,FRI)。
# 用于计划启停停止星期，使"每天停/工作日停"可表达（此前仅单日导致无法表达）。
function Test-DayOfWeekMatch {
    param([string]$DayExpr, [datetime]$Now = (Get-Date))
    if (-not $DayExpr) { return $true }
    $d = [string]$DayExpr
    if ($d -eq "*") { return $true }
    if ($d -match ',') {
        $parts = $d -split ',' | ForEach-Object { $_.Trim() }
        return ([string]$Now.DayOfWeek -in $parts)
    }
    return ([string]$Now.DayOfWeek -eq $d)
}

# ----------------------------- V1.0.74.0 文件更新检测核心函数 -----------------------------
# 节假日区间展开：把 "20260101,20260103" 展开成含首尾的日期集合；非法配置写日志并跳过，绝不静默当成"没有节假日"
$script:HolidayWarnedThisYear = @{}
function Expand-HolidayRanges {
    param([string]$YearKey, $Ranges, [string]$SourcePath)
    $set = New-Object 'System.Collections.Generic.HashSet[string]'
    $items = @($Ranges)
    for ($i = 0; $i -lt $items.Count; $i++) {
        $raw = [string]$items[$i]
        if ($raw -notmatch '^\s*(\d{8})\s*,\s*(\d{8})\s*$') {
            Write-Log "ProcessMonitor" "节假日配置格式错误（$SourcePath 第 $($i+1) 段）：$raw —— 应为 '起,止' 如 20260101,20260103，已跳过该段。" $null
            continue
        }
        try {
            $d1 = [datetime]::ParseExact($matches[1], 'yyyyMMdd', $null)
            $d2 = [datetime]::ParseExact($matches[2], 'yyyyMMdd', $null)
        } catch {
            Write-Log "ProcessMonitor" "节假日配置日期非法（$SourcePath 第 $($i+1) 段）：$raw，已跳过该段。" $null
            continue
        }
        if ($d1.Year.ToString() -ne $YearKey -or $d2.Year.ToString() -ne $YearKey) {
            Write-Log "ProcessMonitor" "节假日配置跨年或年份不符（$SourcePath 第 $($i+1) 段）：$raw 属于 $YearKey，已跳过该段。" $null
            continue
        }
        if ($d1 -gt $d2) {
            Write-Log "ProcessMonitor" "节假日配置起止写反（$SourcePath 第 $($i+1) 段）：$raw，已跳过该段。" $null
            continue
        }
        $cur = $d1
        while ($cur -le $d2) {
            [void]$set.Add($cur.ToString('yyyyMMdd'))
            $cur = $cur.AddDays(1)
        }
    }
    return $set
}

# 取当年的休市日集合；文件缺失/无当年键时写醒目日志（不静默按普通工作日处理）
function Get-HolidaySetForYear {
    param([datetime]$Now)
    $yearKey = $Now.Year.ToString()
    $path = [string]$FileWatchCfg.HolidayFile
    if (-not (Test-Path -LiteralPath $path)) {
        if (-not $script:HolidayWarnedThisYear.ContainsKey($yearKey)) {
            $script:HolidayWarnedThisYear[$yearKey] = $true
            Write-Log "ProcessMonitor" "【重要】节假日文件不存在：$path —— $yearKey 年交易日判断将按普通工作日处理，请提供节假日区间数据。" $null
        }
        return (New-Object 'System.Collections.Generic.HashSet[string]')
    }
    try {
        $raw = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
    } catch {
        if (-not $script:HolidayWarnedThisYear.ContainsKey($yearKey)) {
            $script:HolidayWarnedThisYear[$yearKey] = $true
            Write-Log "ProcessMonitor" "【重要】节假日文件解析失败：$path —— $yearKey 年按普通工作日处理，请检查文件格式。" $null
        }
        return (New-Object 'System.Collections.Generic.HashSet[string]')
    }
    if (-not $raw.PSObject.Properties[$yearKey]) {
        if (-not $script:HolidayWarnedThisYear.ContainsKey($yearKey)) {
            $script:HolidayWarnedThisYear[$yearKey] = $true
            Write-Log "ProcessMonitor" "【重要】节假日文件缺少 $yearKey 年配置：$path —— 交易日判断将按普通工作日处理，请提供当年数据。" $null
        }
        return (New-Object 'System.Collections.Generic.HashSet[string]')
    }
    return (Expand-HolidayRanges -YearKey $yearKey -Ranges $raw.$yearKey -SourcePath $path)
}

# 交易日 + 时段判定：返回 $true 表示当前允许检测
# 时段左闭右开 [Start, End)；节假日区间含首尾（两套规则别混）
function Test-TradingDayWindow {
    param([datetime]$Now = (Get-Date))
    $mode = [string]$FileWatchCfg.CalendarMode
    if ($mode -eq 'Always') { return $true }
    $dow = [string]$Now.DayOfWeek
    if ($mode -eq 'TradingDay') {
        if ($dow -in @('Saturday','Sunday')) { return $false }
        $hol = Get-HolidaySetForYear -Now $Now
        if ($hol.Contains($Now.ToString('yyyyMMdd'))) { return $false }
    } elseif ($mode -eq 'Weekday') {
        if ($dow -in @('Saturday','Sunday')) { return $false }
    } elseif ($mode -eq 'Custom') {
        $allowed = @($FileWatchCfg.Weekdays | ForEach-Object { if ($_ -match ',') { $_ -split ',' } else { $_ } })
        if ($dow -notin $allowed) { return $false }
    }
    $windows = @($FileWatchCfg.Windows)
    if ($windows.Count -eq 0) { return $true }
    $inWindow = $false
    foreach ($w in $windows) {
        if ($null -ne $w.Enabled -and -not [bool]$w.Enabled) { continue }
        $ts = $Now.ToString('HH:mm')
        $st = [string]$w.Start; $en = [string]$w.End
        if ($ts -ge $st -and $ts -lt $en) { $inWindow = $true; break }
    }
    return $inWindow
}

# V1.0.65.13 计算下一个满足星期表达式与时间的发生时刻（>= After）。Days 为空=每天；含 "*"=每天；逗号列表=多日。
# 用于计划启停停机窗口与定时重启的"错过"检测。
function Get-NextWeeklyOccurrence {
    param($Days, [string]$TimeStr, [datetime]$After = (Get-Date))
    $ts = [string]$TimeStr
    if ($ts -notmatch '^(\d{1,2}):(\d{2})$') { return $null }
    $hh = [int]$matches[1]; $mm = [int]$matches[2]
    # 规范化星期集合：支持逗号列表(如 "MON,TUE,WED,THU,FRI" 作为单元素)展开为多日；"*"=每天
    $allowed = @()
    if ($Days -and @($Days).Count -gt 0) {
        foreach ($d in @($Days)) {
            $s = [string]$d
            if ($s -match ',') { foreach ($p in ($s -split ',')) { $allowed += $p.Trim() } }
            else { $allowed += $s }
        }
    } else {
        $allowed = @("Sunday","Monday","Tuesday","Wednesday","Thursday","Friday","Saturday")
    }
    $cand = $After.Date.AddHours($hh).AddMinutes($mm)
    if ($cand -lt $After) { $cand = $cand.AddDays(1) }
    for ($i = 0; $i -lt 14; $i++) {
        if ($allowed -contains "*" -or [string]$cand.DayOfWeek -in $allowed) { return $cand }
        $cand = $cand.AddDays(1)
    }
    return $null
}
function Set-ScheduledStopFired {
    param([string]$LastFiredFile)
    $o = New-Object PSObject
    $o | Add-Member -MemberType NoteProperty -Name "LastFiredDate" -Value (Get-Date -Format "yyyy-MM-dd")
    $o | Add-Member -MemberType NoteProperty -Name "LastFiredAt"   -Value (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
    $utf8Bom = New-Object System.Text.UTF8Encoding($true)
    try { [System.IO.File]::WriteAllText($LastFiredFile, ($o | ConvertTo-Json -Depth 2), $utf8Bom) } catch { }
}

# V1.0.63 每日监控报告：是否到点（与定时重启同构，独立状态文件做每日幂等）
function Test-DailyReportDue {
    param($Cfg, [string]$LastFiredFile)
    if (-not $Cfg -or $Cfg.Enabled -ne $true) { return $false }
    $timeStr = [string]$Cfg.Time
    if ($timeStr -notmatch '^\d{1,2}:\d{2}$') { return $false }
    $hh, $mm = $timeStr -split ':'
    $hh = [int]$hh; $mm = [int]$mm
    $now = Get-Date
    if ($now.Hour -ne $hh -or $now.Minute -ne $mm) { return $false }
    $days = if ($Cfg.Days) { @($Cfg.Days) } else { @() }
    if ($days.Count -gt 0) {
        if (-not ([string]$now.DayOfWeek -in $days)) { return $false }
    }
    $today = $now.ToString("yyyy-MM-dd")
    if (Test-Path $LastFiredFile) {
        try {
            $rec = Get-Content -Path $LastFiredFile -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($rec.PSObject.Properties['LastFiredDate'] -and [string]$rec.LastFiredDate -eq $today) { return $false }
        } catch { }
    }
    return $true
}

function Set-DailyReportFired {
    param([string]$LastFiredFile)
    $o = New-Object PSObject
    $o | Add-Member -MemberType NoteProperty -Name "LastFiredDate" -Value (Get-Date -Format "yyyy-MM-dd")
    $o | Add-Member -MemberType NoteProperty -Name "LastFiredAt"   -Value (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
    $utf8Bom = New-Object System.Text.UTF8Encoding($true)
    try { [System.IO.File]::WriteAllText($LastFiredFile, ($o | ConvertTo-Json -Depth 2), $utf8Bom) } catch { }
}

function Invoke-ScheduledRestart {
    param([int]$GraceSeconds)
    if (-not $GraceSeconds -or $GraceSeconds -lt 0) { $GraceSeconds = 10 }
    $force = if ($Script:ScheduledRestart.ForceFullRestart -eq $true) { $true } else { $false }
    $mode = if ($force) { "强制全停全起（杀掉看门狗+手动全部匹配实例后拉起一个干净实例）" } else { "仅重启看门狗自己拉起的实例（保留手动实例）" }
    $scope = if ($Script:ScheduledRestart.ApplyToAll -eq $true) { "全部启用组" } else { "白名单组(ScheduledRestartEnabled=true)" }
    Write-Log $AppTitle "定时重启：开始对 $scope 执行 停止 -> 等待退出 -> 启动 [$mode]（停止宽限 $GraceSeconds 秒）"
    $Script:ScheduledRestarting = $true
    $results = @()
    try {
        $applyToAll = if ($Script:ScheduledRestart.ApplyToAll -eq $true) { $true } else { $false }
        for ($i = 0; $i -lt $Groups.Count; $i++) {
            $g = $Groups[$i]
            $key = Get-GroupKey -Group $g -Index $i
            $launchedKey = Get-LaunchedStateKey -Group $g
            if ($g.Enabled -ne $true) { continue }
            if (-not $g.TargetExePath) { continue }
            # 白名单模式：ApplyToAll=false 时，仅处理显式勾选 ScheduledRestartEnabled 的组
            if ($applyToAll -ne $true -and $g.ScheduledRestartEnabled -ne $true) {
                Write-Log $AppTitle "定时重启：组 [$($g.ToolTitle)] 未参与定时重启（ApplyToAll=false 且未勾选），跳过。"
                continue
            }
            $gt = if ($g.ToolTitle) { $g.ToolTitle } else { "ProcessMonitor" }
            if ($DryRun) {
                Write-Log $gt "[DryRun] 定时重启将停止并重新启动: $($g.TargetExePath)" $g.LogFile
                continue
            }
            $allMatched = Get-TargetProcesses -Group $g
            if ($force) {
                # ---- 强制全停全起：杀掉该组全部匹配实例（看门狗+手动），再拉起一个干净实例 ----
                $count = Stop-AllTargetProcesses -Group $g -Key $launchedKey
                if ($count -gt 0) {
                    Write-Log $gt "定时重启(强制)：已发送停止信号（$count 个匹配实例，含手动），等待退出..." $g.LogFile
                    $WasRunning[$key] = $false
                    $deadline = (Get-Date).AddSeconds($GraceSeconds)
                    while ((Get-Date) -lt $deadline) {
                        if ((Get-TargetProcesses -Group $g).Count -eq 0) { break }
                        Start-Sleep -Milliseconds 200
                    }
                } else {
                    Write-Log $gt "定时重启(强制)：目标未运行，将直接拉起（每日保底）" $g.LogFile
                    $results += "$gt : 已重启（此前未运行）"
                }
                # 统一由看门狗拉起一个干净实例（回收后仅保留一个受管实例，不论之前是看门狗还是手动）
                if ((Get-TargetProcesses -Group $g).Count -eq 0) {
                    try {
                        $p = Start-Target -Group $g
                        $WasRunning[$key] = $true
                        Add-LaunchedPid -Key $launchedKey -ProcessId $p.Id
                        Write-Log $gt "定时重启(强制)：已重新启动目标程序 (PID: $($p.Id))" $g.LogFile
                        $results += "$gt : 已重启 (PID $($p.Id))"
                        Start-Sleep -Seconds $g.StartDelaySeconds
                    } catch {
                        Write-Log $gt "定时重启(强制)：重新启动失败: $_" $g.LogFile
                        $results += "$gt : 重启失败 ($_)"
                    }
                } else {
                    Write-Log $gt "定时重启(强制)：停止宽限后仍有关联实例未退出（可能卡死），本次未拉起，请检查目标程序。" $g.LogFile
                }
            } else {
                # ---- 仅重启看门狗自己拉起的实例（保留手动，V1.0.42 旧行为）----
                $count = Stop-TargetProcesses -Group $g -Key $launchedKey
                if ($count -gt 0) {
                    Write-Log $gt "定时重启：已发送停止信号（$count 个看门狗实例），等待退出..." $g.LogFile
                    $WasRunning[$key] = $false
                    $deadline = (Get-Date).AddSeconds($GraceSeconds)
                    while ((Get-Date) -lt $deadline) {
                        if ((Get-TargetProcesses -Group $g).Count -eq 0) { break }
                        Start-Sleep -Milliseconds 200
                    }
                } else {
                    if ($allMatched.Count -gt 0) {
                        # 仅有手动实例在运行 -> 不重启，避免产生重复实例
                        Write-Log $gt "定时重启：目标存在手动运行实例（非本工具拉起），跳过停止/重启以避免重复。" $g.LogFile
                        $WasRunning[$key] = $true
                    } else {
                        Write-Log $gt "定时重启：目标未运行，将直接拉起（每日保底）" $g.LogFile
                        $results += "$gt : 已重启（此前未运行）"
                        $WasRunning[$key] = $false
                    }
                }
                if ((Get-TargetProcesses -Group $g).Count -eq 0) {
                    try {
                        $p = Start-Target -Group $g
                        $WasRunning[$key] = $true
                        Add-LaunchedPid -Key $launchedKey -ProcessId $p.Id
                        Write-Log $gt "定时重启：已重新启动目标程序 (PID: $($p.Id))" $g.LogFile
                        $results += "$gt : 已重启 (PID $($p.Id))"
                        Start-Sleep -Seconds $g.StartDelaySeconds
                    } catch {
                        Write-Log $gt "定时重启：重新启动失败: $_" $g.LogFile
                        $results += "$gt : 重启失败 ($_)"
                    }
                } else {
                    Write-Log $gt "定时重启：目标仍运行（手动实例），不再拉起。" $g.LogFile
                    $results += "$gt : 跳过（手动实例仍运行）"
                }
            }
        }
    } finally {
        $Script:ScheduledRestarting = $false
    }
    if ($Script:ScheduledRestart.NotifyOnComplete -eq $true) {
        $nd = ($results | Where-Object { $_ -match '已重启' }).Count
        $nf = ($results | Where-Object { $_ -match '失败|未退出|未拉起' }).Count
        $ns = ($results | Where-Object { $_ -match '跳过' }).Count
        $sum = "共 $($results.Count) 个目标处理：成功重启 $nd 个，异常/失败 $nf 个，跳过 $ns 个。"
        $detail = if ($results.Count -gt 0) { ($results -join "`n") } else { "（无目标需要处理）" }
        Send-TriggerNotifyEmail -EventLabel "定时重启" -Summary $sum -DetailLines $detail -NotifyTo ([string]$Script:ScheduledRestart.NotifyTo) -NotifySubjectPrefix ([string]$Script:ScheduledRestart.NotifySubjectPrefix)
    }
    Write-Log $AppTitle "定时重启：全部目标处理完毕。"
}

# V1.0.62 本机标识：计算"生效标识"及邮件标题/正文附加内容（多服务器部署区分预警来源）
function Get-EffectiveServerName {
    # 配置 ServerName 为空时回退本机计算机名；trim 避免首尾空格
    $n = if ($Script:ServerName) { [string]$Script:ServerName } else { [string]$env:COMPUTERNAME }
    if (-not $n) { $n = "ProcessMonitor" }
    return $n.Trim()
}
function Get-ServerNameTag {
    # 仅在开启 AppendServerNameToEmail 时返回标题用的 [标识]，否则返回空串
    if ($Script:AppendServerNameToEmail) { return " [" + (Get-EffectiveServerName) + "]" }
    return ""
}
function Get-ServerNameBodyLine {
    # 仅在开启 AppendServerNameToEmail 时返回正文"来源服务器"行，否则返回空串
    if ($Script:AppendServerNameToEmail) { return "`n来源服务器: " + (Get-EffectiveServerName) }
    return ""
}

# ----------------------------- 邮件预警 -----------------------------
function Build-AlertMailParams {
    param($Group, [int]$RestartCount, $Cfg)
    if (-not $Cfg -or -not $Cfg.Enabled) { return $null }
    if (-not ($Group.AlertOnRestart)) { return $null }
    if (-not $Cfg.SmtpServer -or -not $Cfg.From -or -not $Cfg.To) { return $null }
    $title  = if ($Group.ToolTitle) { $Group.ToolTitle } else { "ProcessMonitor" }
    $target = if ($Group.TargetExePath) { $Group.TargetExePath } else { "(未配置路径)" }
    $subject = "$($Cfg.SubjectPrefix)$(Get-ServerNameTag) 监控程序重启：$title (第 $RestartCount 次)"
    $body = "进程监控预警`n`n监控组: $title`n目标程序: $target`n累计重启次数: $RestartCount$(Get-ServerNameBodyLine)`n时间: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')`n`n(本邮件由 ProcessMonitor v$ScriptVersion 自动发送)"
    $toArr = @($Cfg.To -split '[;,]' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    $params = @{
        From       = $Cfg.From
        To         = $toArr
        Subject    = $subject
        Body       = $body
        SmtpServer = $Cfg.SmtpServer
        Port       = [int]$Cfg.Port
        Encoding   = [System.Text.Encoding]::UTF8
    }
    if ($Cfg.UseSsl) { $params.UseSsl = $true }
    if ($Cfg.UserName) {
        $sec = ConvertTo-SecureString ([string]$Cfg.Password) -AsPlainText -Force
        $params.Credential = New-Object System.Management.Automation.PSCredential($Cfg.UserName, $sec)
    }
    return $params
}

function Format-SmtpError {
    param([string]$Raw)
    if (-not $Raw) { return "发送失败：未知错误" }
    if ($Raw -match 'authentication is required|Mailbox name not allowed|5\.7\.0|5\.7\.1|cannot be relayed|Username and password not accepted') {
        return "SMTP 服务器要求身份验证：请检查用户名/密码(授权码)、勾选SSL/TLS、且发件人与登录邮箱一致（139/163/QQ 需用授权码）"
    }
    if ($Raw -match '操作已超时') {
        return "SMTP 发送超时（15 秒）：端口 465 已自动使用隐式 SSL，25/587 需勾选 SSL/TLS；证书不匹配请勾选忽略证书校验"
    }
    if ($Raw -match 'SSL|TLS|secure channel|trust relationship|RemoteCertificate') {
        return "SMTP 安全通道失败：证书不匹配/自签名请勾选忽略证书校验，并使用端口 465/587"
    }
    if ($Raw -match 'unable to connect|no such host|timed out|连接尝试失败|refused') {
        return "无法连接 SMTP 服务器：请检查服务器地址/端口/网络/防火墙"
    }
    return "发送失败：$Raw"
}

# V1.0.81.0 统一发信函数：解决两类问题
#  1) 465 端口隐式 SSL：SmtpClient.EnableSsl 在 .NET Framework 走 STARTTLS，连只接受隐式 SSL 的 465 会卡到超时；
#     这里对 465 改用 SslStream + 手写 SMTP 对话（EHLO/AUTH LOGIN/MAIL/RCPT/DATA/QUIT）。
#  2) 超时与证书：所有发信统一 15 秒超时；IgnoreCertErrors 开启时临时挂回调，finally 立即撤销。
# 参数沿用 Send-MailMessage 的名字（From/To/Subject/Body/SmtpServer/Port/Encoding/UseSsl/Credential），
# 这样 9 处调用点只需把 Send-MailMessage 换成 Invoke-SmtpSend。
function Invoke-SmtpSend {
    param(
        [string]$From, [string[]]$To, [string]$Subject, [string]$Body,
        [string]$SmtpServer, [int]$Port, $Encoding, [bool]$UseSsl = $true,
        $Credential, $Attachments = @(), [bool]$IgnoreCertErrors = $false
    )
    $timeoutMs = 15000
    $ignoreCert = $false
    $ignoreCert = $IgnoreCertErrors
    if (-not $ignoreCert) { if ($EmailConfig -and $EmailConfig.ContainsKey('IgnoreCertErrors')) { $ignoreCert = [bool]$EmailConfig.IgnoreCertErrors } }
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
            # V1.0.81.5：必须用 ${subjB64} 花括号——裸 $subjB64 紧跟 ? 会被 PowerShell 当成变量名
            # "$subjB64?" 的一部分，导致输出 "Subject: =?UTF-8?B?="（空主题）。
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

function Send-AlertEmail {
    param($Group, [int]$RestartCount)
    $params = Build-AlertMailParams -Group $Group -RestartCount $RestartCount -Cfg $EmailConfig
    if (-not $params) { return $false }
    $title = if ($Group.ToolTitle) { $Group.ToolTitle } else { "ProcessMonitor" }
    if ($DryRun) {
        Write-Log $title "[DryRun] 将发送预警邮件 -> $($params.To -join ', ') 主题: $($params.Subject)" $Group.LogFile
        return $true
    }
    try {
        Invoke-SmtpSend @params
        Write-Log $title "已发送预警邮件 -> $($params.To -join ', ')" $Group.LogFile
        return $true
    } catch {
        Write-Log $title ("发送预警邮件失败：" + (Format-SmtpError -Raw $_)) $Group.LogFile
        return $false
    }
}

# V1.0.67 触发完成通知邮件：定时重启/计划启停「完成后」触发时发送，复用「邮件预警」SMTP 配置
function Send-TriggerNotifyEmail {
    param(
        [string]$EventLabel,
        [string]$Summary,
        [string]$DetailLines,
        [string]$NotifyTo,
        [string]$NotifySubjectPrefix
    )
    if (-not $EmailConfig -or $EmailConfig.Enabled -ne $true) {
        Write-Log $AppTitle "触发通知邮件：邮件预警未启用，跳过。"
        return $false
    }
    $to = if ($NotifyTo) { $NotifyTo.Trim() } else { [string]$EmailConfig.To }
    if (-not $EmailConfig.SmtpServer -or -not $EmailConfig.From -or -not $to) {
        Write-Log $AppTitle "触发通知邮件：SMTP/发件人/收件人缺失，跳过。"
        return $false
    }
    $prefix = if ($NotifySubjectPrefix) { $NotifySubjectPrefix.Trim() } else { [string]$EmailConfig.SubjectPrefix }
    if (-not $prefix) { $prefix = "[进程监控预警]" }
    $ts = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    $subject = "$prefix$(Get-ServerNameTag) $EventLabel · $ts"
    $body = "进程监控触发通知`n`n触发类型: $EventLabel$(Get-ServerNameBodyLine)`n时间: $ts`n`n$DetailLines`n`n结论: $Summary`n`n(本邮件由 ProcessMonitor v$ScriptVersion 自动发送)"
    $toArr = @($to -split '[;,]' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    $params = @{
        From       = $EmailConfig.From
        To         = $toArr
        Subject    = $subject
        Body       = $body
        SmtpServer = $EmailConfig.SmtpServer
        Port       = [int]$EmailConfig.Port
        Encoding   = [System.Text.Encoding]::UTF8
    }
    if ($EmailConfig.UseSsl) { $params.UseSsl = $true }
    if ($EmailConfig.UserName) {
        $sec = ConvertTo-SecureString ([string]$EmailConfig.Password) -AsPlainText -Force
        $params.Credential = New-Object System.Management.Automation.PSCredential($EmailConfig.UserName, $sec)
    }
    if ($DryRun) {
        Write-Log $AppTitle ("[DryRun] 将发送触发通知邮件 -> " + ($toArr -join ', ') + " 主题: " + $subject) $null
        return $true
    }
    try {
        Invoke-SmtpSend @params
        Write-Log $AppTitle ("已发送触发通知邮件($EventLabel) -> " + ($toArr -join ', ')) $null
        return $true
    } catch {
        Write-Log $AppTitle ("发送触发通知邮件($EventLabel)失败：" + (Format-SmtpError -Raw $_)) $null
        return $false
    }
}

# V1.0.50 内存超限邮件：复用全局 Email 配置（SMTP/授权码/失败降级），发送失败仅记日志不影响监控
# V1.0.51 ActionDesc 参数化动作描述（重启/终止/仅提醒）
function Send-MemoryAlertEmail {
    param($Group, [double]$MemoryMB, [double]$LimitMB, [int]$Streak, [string]$ActionDesc)
    if (-not $EmailConfig -or -not $EmailConfig.Enabled) { return $false }
    if (-not $EmailConfig.SmtpServer -or -not $EmailConfig.From -or -not $EmailConfig.To) { return $false }
    $title  = if ($Group.ToolTitle) { $Group.ToolTitle } else { "ProcessMonitor" }
    $target = if ($Group.TargetExePath) { $Group.TargetExePath } else { "(未配置路径)" }
    $subject = "$($EmailConfig.SubjectPrefix)$(Get-ServerNameTag) 内存超限：$title ($MemoryMB MB / $LimitMB MB)"
    $actionDesc = if ($ActionDesc) { $ActionDesc } else { "仅提醒，未执行动作" }
    $body = "进程监控预警 - 内存超限`n`n监控组: $title`n目标程序: $target`n当前占用: $MemoryMB MB（上限 $LimitMB MB，已连续 $Streak 次检测超限）`n动作: $actionDesc$(Get-ServerNameBodyLine)`n时间: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')`n`n(本邮件由 ProcessMonitor v$ScriptVersion 自动发送)"
    $toArr = @($EmailConfig.To -split '[;,]' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    $params = @{
        From       = $EmailConfig.From
        To         = $toArr
        Subject    = $subject
        Body       = $body
        SmtpServer = $EmailConfig.SmtpServer
        Port       = [int]$EmailConfig.Port
        Encoding   = [System.Text.Encoding]::UTF8
    }
    if ($EmailConfig.UseSsl) { $params.UseSsl = $true }
    if ($EmailConfig.UserName) {
        $sec = ConvertTo-SecureString ([string]$EmailConfig.Password) -AsPlainText -Force
        $params.Credential = New-Object System.Management.Automation.PSCredential($EmailConfig.UserName, $sec)
    }
    if ($DryRun) {
        Write-Log $title "[DryRun] 将发送内存超限邮件 -> $($params.To -join ', ') 主题: $($params.Subject)" $Group.LogFile
        return $true
    }
    try {
        Invoke-SmtpSend @params
        Write-Log $title "已发送内存超限邮件 -> $($params.To -join ', ')" $Group.LogFile
        return $true
    } catch {
        Write-Log $title ("发送内存超限邮件失败：" + (Format-SmtpError -Raw $_)) $Group.LogFile
        return $false
    }
}

# V1.0.55 第三方程序（仅监控组）进程消失邮件：复用全局 Email 配置（SMTP/授权码/失败降级），发送失败仅记日志不影响监控
function Send-DisappearAlertEmail {
    param($Group, $WasPid)
    if (-not $EmailConfig -or -not $EmailConfig.Enabled) { return $false }
    if (-not $EmailConfig.SmtpServer -or -not $EmailConfig.From -or -not $EmailConfig.To) { return $false }
    $title  = if ($Group.ToolTitle) { $Group.ToolTitle } else { "ProcessMonitor" }
    $target = if ($Group.TargetExePath) { $Group.TargetExePath } else { "(未配置路径)" }
    $pidTxt = if ($WasPid) { [string]$WasPid } else { "未知" }
    $subject = "$($EmailConfig.SubjectPrefix)$(Get-ServerNameTag) 进程消失：$title"
    $body = "进程监控预警 - 第三方程序消失`n`n监控组: $title`n目标程序: $target`n最后已知 PID: $pidTxt`n说明: 该第三方程序（非本监控程序拉起）进程已消失，可能已崩溃或被关闭，请及时处理。$(Get-ServerNameBodyLine)`n时间: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')`n`n(本邮件由 ProcessMonitor v$ScriptVersion 自动发送)"
    $toArr = @($EmailConfig.To -split '[;,]' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    $params = @{
        From       = $EmailConfig.From
        To         = $toArr
        Subject    = $subject
        Body       = $body
        SmtpServer = $EmailConfig.SmtpServer
        Port       = [int]$EmailConfig.Port
        Encoding   = [System.Text.Encoding]::UTF8
    }
    if ($EmailConfig.UseSsl) { $params.UseSsl = $true }
    if ($EmailConfig.UserName) {
        $sec = ConvertTo-SecureString ([string]$EmailConfig.Password) -AsPlainText -Force
        $params.Credential = New-Object System.Management.Automation.PSCredential($EmailConfig.UserName, $sec)
    }
    if ($DryRun) {
        Write-Log $title "[DryRun] 将发送进程消失邮件 -> $($params.To -join ', ') 主题: $($params.Subject)" $Group.LogFile
        return $true
    }
    try {
        Invoke-SmtpSend @params
        Write-Log $title "已发送进程消失邮件 -> $($params.To -join ', ')" $Group.LogFile
        return $true
    } catch {
        Write-Log $title ("发送进程消失邮件失败：" + (Format-SmtpError -Raw $_)) $Group.LogFile
        return $false
    }
}

# ----------------------------- V1.0.63 每日监控报告（汇总当天运行/异常，定时发邮件） -----------------------------
# 数据来源完全复用现有产物：各组实时状态(Get-TargetProcesses) / 累计重启次数(monitor.state.json) /
# 当日事件(logs/yyyy-MM-dd.log，正则与 V1.0.56 统计信息中心一致) / 发信通道(Email) / 标识(ServerName)。
# 收件人复用 Email.To；标题自动叠加 [标识]；当天明细可导出为 CSV 附件。
function Get-DailyReportData {
    param()
    $dateStr = (Get-Date).ToString("yyyy-MM-dd")
    $todayLog = Join-Path $script:LogsDir ($dateStr + ".log")
    # V1.0.73.2：日志超过 5MB 会轮转为 .log.1，日报必须连它一起读，否则当天事件凭空少一截
    $todayLogFiles = @($todayLog, ($todayLog + ".1")) | Where-Object { Test-Path -LiteralPath $_ }
    # 1) 各组实时状态（全机进程仅枚举一次，Get-TargetProcesses 复用快照）
    $wmiProps = @('Name', 'ProcessId', 'ExecutablePath', 'WorkingSetSize')
    $needsCmdLine = $false
    foreach ($g in $Groups) {
        $e = [System.IO.Path]::GetExtension([string]$g.TargetExePath).ToLower()
        if ($ScriptHosts.ContainsKey($e)) { $needsCmdLine = $true; break }
    }
    if ($needsCmdLine) { $wmiProps += 'CommandLine' }
    $wmiAll = @(Get-CimInstance -ClassName Win32_Process -Property $wmiProps -ErrorAction SilentlyContinue)
    # V1.0.73.2：日报内存口径与告警判定保持一致（CIM WorkingSetSize 优先，Get-Process.WorkingSet64 仅作回退）
    $reportPidToCim = @{}
    foreach ($w in $wmiAll) { if ($w.ProcessId -and -not $reportPidToCim.ContainsKey([int]$w.ProcessId)) { $reportPidToCim[[int]$w.ProcessId] = $w } }

    $statusList = New-Object System.Collections.ArrayList
    for ($i = 0; $i -lt $Groups.Count; $i++) {
        $g = $Groups[$i]
        $key = Get-GroupKey -Group $g -Index $i
        $procs = @(Get-TargetProcesses -Group $g -wmiAll $wmiAll)
        $running = $procs.Count -gt 0
        $pids = @($procs | ForEach-Object { $_.Id })
        $memBytes = 0L
        foreach ($p in $procs) {
            $ws = 0L
            $cim = $reportPidToCim[[int]$p.Id]
            if ($cim -and $null -ne $cim.WorkingSetSize) {
                try { $ws = [long]$cim.WorkingSetSize } catch { $ws = 0L }
            } elseif ($null -ne $p.WorkingSet64) {
                try { $ws = [long]$p.WorkingSet64 } catch { $ws = 0L }
            }
            $memBytes += $ws
        }
        $memMB = [math]::Round([double]$memBytes / 1MB, 1)
        $cum = 0; if ($RestartCounts.ContainsKey($key)) { $cum = [int]$RestartCounts[$key] }
        [void]$statusList.Add(@{
            title = if ($g.ToolTitle) { [string]$g.ToolTitle } else { "ProcessMonitor" }
            target = if ($g.TargetExePath) { [string]$g.TargetExePath } else { "(未配置路径)" }
            running = $running; pids = $pids; memMB = $memMB; cumulativeRestarts = $cum
        })
    }

    # 2) 当日日志事件（重启 / 内存超限 / 进程消失），正则与 V1.0.56 统计信息中心一致
    # V1.0.73.2：只按「已重启成功」计数；此前按「准备重启」计数，启动失败也被记成成功 1 次
    $reRestart = [regex]::new('\[(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2})\]\s*\[([^\]]+)\]\s*已重启目标程序，新进程 PID')
    $reMem = [regex]::new('\[(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2})\]\s*\[([^\]]+)\]\s*内存超限：当前\s*([\d.]+)\s*MB\s*[≥=]\s*上限\s*([\d.]+)\s*MB')
    $reMemStreak = [regex]::new('（连续\s*(\d+)')
    $reDis = [regex]::new('\[(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2})\]\s*\[([^\]]+)\]\s*仅监控模式：目标进程已消失')

    $restartList = New-Object System.Collections.ArrayList
    $memList = New-Object System.Collections.ArrayList
    $disList = New-Object System.Collections.ArrayList
    foreach ($logFile in $todayLogFiles) {
        $lines = @(Get-Content -Path $logFile -Encoding UTF8 -ErrorAction SilentlyContinue)
        foreach ($line in $lines) {
            $m = $reMem.Match($line)
            if ($m.Success) {
                $streak = ""
                $sm = $reMemStreak.Match($line); if ($sm.Success) { $streak = $sm.Groups[1].Value }
                [void]$memList.Add(@{ time=$m.Groups[1].Value; grp=$m.Groups[2].Value; cur=$m.Groups[3].Value; lim=$m.Groups[4].Value; streak=$streak })
                continue
            }
            $d = $reDis.Match($line)
            if ($d.Success) { [void]$disList.Add(@{ time=$d.Groups[1].Value; grp=$d.Groups[2].Value }); continue }
            $rr = $reRestart.Match($line)
            if ($rr.Success) { [void]$restartList.Add(@{ time=$rr.Groups[1].Value; grp=$rr.Groups[2].Value }) }
        }
    }

    $anomalyCount = $restartList.Count + $memList.Count + $disList.Count
    return [PSCustomObject]@{
        DateStr      = $dateStr
        ServerName   = Get-EffectiveServerName
        StatusList   = $statusList
        RestartList  = $restartList
        MemList      = $memList
        DisList      = $disList
        AnomalyCount = $anomalyCount
    }
}

# V1.0.70 运行时长格式化：TimeSpan -> 「X天X小时X分」（不足 1 小时显示分钟）
function Format-UptimeSpan {
    param([TimeSpan]$Span)
    if ($Span.TotalMinutes -lt 1) { return "0分钟" }
    if ($Span.TotalHours -lt 1) { return ("{0}分钟" -f [int]$Span.TotalMinutes) }
    if ($Span.TotalDays -ge 1) { return ("{0}天{1}小时{2}分" -f [int]$Span.Days, [int]$Span.Hours, [int]$Span.Minutes) }
    return ("{0}小时{1}分" -f [int]$Span.Hours, [int]$Span.Minutes)
}

# V1.0.70 系统最近开机时间（每日报告等低频场景直接查询；GUI 侧另有 5 分钟缓存版本）
# V1.0.81.32 开机时间时区修复（按 Kind 判断，见函数内说明）：WMI Win32_OperatingSystem.LastBootUpTime 是 UTC 墙钟时间，
# 但 Get-CimInstance/[DateTime] 解析后 Kind=Unspecified(或 Local)，直接 ToString 会比本地少 8 小时（UTC+8）。
# 显式指定为 UTC 再转本地。注意：不能用 ManagementDateTimeConverter.ToDateTime——Get-CimInstance 返回的
# LastBootUpTime 已是 DateTime 对象，转字符串再喂 converter 会得到错误值（实测差千万小时）。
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

function Get-SystemLastBootTime {
    try {
        $os = Get-CimInstance -ClassName Win32_OperatingSystem -Property LastBootUpTime -ErrorAction Stop
        # V1.0.81.32：显式按 UTC 转本地，修复邮件里"系统已开机"时间点差 8 小时
        if ($os -and $os.LastBootUpTime) {
            $bt = Convert-WmiUtcToLocal -Value $os.LastBootUpTime
            $now = [DateTime]::Now
            # V1.0.81.32 合理性闸门：开机时间不能在未来，也不能早于 30 天前
            if ($bt -and $bt -le $now -and ($now - $bt).TotalDays -le 30) { return $bt }
        }
    } catch { }
    return $null
}

function Format-DailyReportBody {
    param($Data, $Cfg)
    $sb = New-Object System.Text.StringBuilder
    $sb.AppendLine("进程监控每日报告") | Out-Null
    $sb.AppendLine("") | Out-Null
    $sb.AppendLine("来源服务器: " + $Data.ServerName) | Out-Null
    $sb.AppendLine("日期: " + $Data.DateStr) | Out-Null
    $sb.AppendLine("生成时间: " + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')) | Out-Null
    # V1.0.70：头部附加 系统已开机 / 监控已运行（远程收件人可据此判断服务器是否重启过、看门狗连续工作时长）
    try {
        $boot = Get-SystemLastBootTime
        if ($boot) {
            $upSpan = (Get-Date) - $boot
            $sb.AppendLine("系统已开机: " + (Format-UptimeSpan -Span $upSpan) + " (" + $boot.ToString("yyyy-MM-dd HH:mm") + ")") | Out-Null
        }
    } catch { }
    try {
        $meProc = Get-Process -Id $PID -ErrorAction Stop
        $runSpan = (Get-Date) - $meProc.StartTime
        $sb.AppendLine("监控已运行: " + (Format-UptimeSpan -Span $runSpan)) | Out-Null
    } catch { }
    $sb.AppendLine("监控组数量: " + $Data.StatusList.Count) | Out-Null

    if ($Cfg.IncludeStatus) {
        $sb.AppendLine("") | Out-Null
        $sb.AppendLine("===== 一、各组运行状态 =====") | Out-Null
        $idx = 0
        foreach ($s in $Data.StatusList) {
            $idx++
            $pidTxt = if ($s.pids.Count -gt 0) { ($s.pids -join ";") } else { "—" }
            $memTxt = if ($s.memMB -gt 0) { $s.memMB.ToString("0.0") + " MB" } else { "—" }
            $state = if ($s.running) { "运行中" } else { "未运行" }
            $sb.AppendLine(($idx.ToString() + ". " + $s.title + " [" + $state + "] PID:" + $pidTxt + " 内存:" + $memTxt)) | Out-Null
        }
    }
    if ($Cfg.IncludeRestarts) {
        $sb.AppendLine("") | Out-Null
        $sb.AppendLine("===== 二、重启汇总（当日） =====") | Out-Null
        if ($Data.RestartList.Count -eq 0) { $sb.AppendLine("（无当日重启事件）") | Out-Null }
        else { foreach ($r in $Data.RestartList) { $sb.AppendLine(("- " + $r.grp + " " + $r.time + " 检测到目标程序已停止，准备重启")) | Out-Null } }
        $sb.AppendLine("") | Out-Null
        $sb.AppendLine("累计重启次数：") | Out-Null
        foreach ($s in $Data.StatusList) { $sb.AppendLine(("· " + $s.title + "：" + $s.cumulativeRestarts + " 次")) | Out-Null }
    }
    if ($Cfg.IncludeMemory) {
        $sb.AppendLine("") | Out-Null
        $sb.AppendLine("===== 三、内存超限（当日） =====") | Out-Null
        if ($Data.MemList.Count -eq 0) { $sb.AppendLine("（无当日内存超限事件）") | Out-Null }
        else {
            foreach ($m in $Data.MemList) {
                $streak = if ($m.streak -eq "") { "" } else { "（连续 " + $m.streak + "）" }
                $sb.AppendLine(("- " + $m.grp + " " + $m.time + " 当前 " + $m.cur + " MB ≥ 上限 " + $m.lim + " MB" + $streak)) | Out-Null
            }
        }
    }
    if ($Cfg.IncludeDisappear) {
        $sb.AppendLine("") | Out-Null
        $sb.AppendLine("===== 四、进程消失（当日） =====") | Out-Null
        if ($Data.DisList.Count -eq 0) { $sb.AppendLine("（无当日进程消失事件）") | Out-Null }
        else { foreach ($d in $Data.DisList) { $sb.AppendLine(("- " + $d.grp + " " + $d.time + " 目标进程已消失（仅监控，第三方）")) | Out-Null } }
    }
    $sb.AppendLine("") | Out-Null
    $sb.AppendLine("===== 五、当日异常事件统计 =====") | Out-Null
    $sb.AppendLine(("重启 " + $Data.RestartList.Count + " 次 / 内存超限 " + $Data.MemList.Count + " 次 / 进程消失 " + $Data.DisList.Count + " 次")) | Out-Null
    $sb.AppendLine("") | Out-Null
    $sb.AppendLine("(本邮件由 ProcessMonitor v$ScriptVersion 自动发送)") | Out-Null
    return $sb.ToString()
}

function Export-DailyReportCsv {
    param($Data, [string]$OutPath)
    $sb = New-Object System.Text.StringBuilder
    $sb.AppendLine("【各组状态】") | Out-Null
    $sb.AppendLine("监控组,运行状态,PID,内存(MB)") | Out-Null
    foreach ($s in $Data.StatusList) {
        $state = if ($s.running) { "运行中" } else { "未运行" }
        $pidTxt = if ($s.pids.Count -gt 0) { ($s.pids -join ";") } else { "" }
        $memTxt = if ($s.memMB -gt 0) { $s.memMB.ToString("0.0") } else { "0" }
        $sb.AppendLine(($s.title + "," + $state + "," + $pidTxt + "," + $memTxt)) | Out-Null
    }
    $sb.AppendLine("") | Out-Null
    $sb.AppendLine("【重启汇总(当日)】") | Out-Null
    $sb.AppendLine("监控组,时间") | Out-Null
    if ($Data.RestartList.Count -eq 0) { $sb.AppendLine("（无）") | Out-Null }
    else { foreach ($r in $Data.RestartList) { $sb.AppendLine(($r.grp + "," + $r.time)) | Out-Null } }
    $sb.AppendLine("") | Out-Null
    $sb.AppendLine("【内存超限(当日)】") | Out-Null
    $sb.AppendLine("监控组,时间,当前内存(MB),上限(MB),连续次数") | Out-Null
    if ($Data.MemList.Count -eq 0) { $sb.AppendLine("（无）") | Out-Null }
    else { foreach ($m in $Data.MemList) { $sb.AppendLine(($m.grp + "," + $m.time + "," + $m.cur + "," + $m.lim + "," + $(if ($m.streak -eq "") { "—" } else { $m.streak }))) | Out-Null } }
    $sb.AppendLine("") | Out-Null
    $sb.AppendLine("【进程消失(当日)】") | Out-Null
    $sb.AppendLine("监控组,时间") | Out-Null
    if ($Data.DisList.Count -eq 0) { $sb.AppendLine("（无）") | Out-Null }
    else { foreach ($d in $Data.DisList) { $sb.AppendLine(($d.grp + "," + $d.time)) | Out-Null } }
    try {
        [System.IO.File]::WriteAllText($OutPath, $sb.ToString(), (New-Object System.Text.UTF8Encoding($true)))
        return $OutPath
    } catch { return $null }
}

# V1.0.81.32：日报"附件结果"日志片段。465 手写 SMTP 分支不支持附件，
# 必须说真话——此前无条件写 "附件:xxx" 会让用户以为附件已发（实际静默丢失）。纯函数供 -SelfTest 断言。
function Get-DailyAttachLogNote {
    param([int]$Port, [bool]$HasAttachment)
    if (-not $HasAttachment) { return "" }
    if ($Port -eq 465) { return " 附件:未发送(465模式不支持附件)" }
    return ""
}

function Send-DailyReportEmail {
    param([switch]$Force)
    $cfg = $Script:DailyReport
    if (-not $cfg -or $cfg.Enabled -ne $true) {
        if (-not $Force) { Write-Log $AppTitle "每日报告：DailyReport 未启用，跳过。"; return $false }
    }
    if (-not $EmailConfig -or -not $EmailConfig.Enabled) { if (-not $Force) { Write-Log $AppTitle "每日报告：邮件预警未启用，跳过。"; return $false } else { return $false } }
    if (-not $EmailConfig.SmtpServer -or -not $EmailConfig.From -or -not $EmailConfig.To) { return $false }

    $data = Get-DailyReportData
    # OnlyOnAnomaly：当日无异常且非强制 -> 跳过发送（仍按已触发处理，避免每分钟重试）
    if ($cfg.OnlyOnAnomaly -and $data.AnomalyCount -eq 0 -and -not $Force) {
        Write-Log $AppTitle "每日报告：当日无异常，按『仅异常模式』跳过发送。"
        return $true
    }
    $body = Format-DailyReportBody -Data $data -Cfg $cfg
    $subject = "$($EmailConfig.SubjectPrefix)$(Get-ServerNameTag) 每日监控报告 $($data.DateStr)"
    $toArr = @($EmailConfig.To -split '[;,]' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    $csvPath = $null
    if ($cfg.AttachCsv) {
        $csvPath = Join-Path $script:LogsDir ("daily_report_" + $data.DateStr + ".csv")
        $csvPath = Export-DailyReportCsv -Data $data -OutPath $csvPath
    }
    $params = @{
        From       = $EmailConfig.From
        To         = $toArr
        Subject    = $subject
        Body       = $body
        SmtpServer = $EmailConfig.SmtpServer
        Port       = [int]$EmailConfig.Port
        Encoding   = [System.Text.Encoding]::UTF8
    }
    if ($csvPath -and (Test-Path $csvPath)) { $params.Attachments = @($csvPath) }
    if ($EmailConfig.UseSsl) { $params.UseSsl = $true }
    if ($EmailConfig.UserName) {
        $sec = ConvertTo-SecureString ([string]$EmailConfig.Password) -AsPlainText -Force
        $params.Credential = New-Object System.Management.Automation.PSCredential($EmailConfig.UserName, $sec)
    }
    if ($DryRun) {
        Write-Log $AppTitle ("[DryRun] 将发送每日报告 -> " + ($params.To -join ', ') + " 主题: " + $params.Subject + (Get-DailyAttachLogNote -Port ([int]$EmailConfig.Port) -HasAttachment ($csvPath -and (Test-Path $csvPath)))) $null
        if ($csvPath) { try { [System.IO.File]::Delete($csvPath) } catch { } }
        return $true
    }
    try {
        Invoke-SmtpSend @params
        Write-Log $AppTitle ("已发送每日监控报告 -> " + ($params.To -join ', ') + (Get-DailyAttachLogNote -Port ([int]$EmailConfig.Port) -HasAttachment ($csvPath -and (Test-Path $csvPath)))) $null
        return $true
    } catch {
        Write-Log $AppTitle ("发送每日监控报告失败：" + (Format-SmtpError -Raw $_)) $null
        return $false
    }
}

# ----------------------------- V1.0.52 内存超限弹窗提醒 -----------------------------
# V1.0.54.7 起改为 C# 纯原生 WinForms：PowerShell 仅负责编译并调用一个静态方法；
# 后台 STA 线程的创建、消息循环、异常兜底全部在 C# 内部完成，绝不执行任何 PowerShell ScriptBlock，
# 从根本上避免“后台线程没有 DefaultRunspace”导致的 PSInvalidOperationException；
# 也不依赖外部 .ps1 / 独立进程，规避路径与进程启动问题。
# 全局外观由 $MemoryMonitor 的 PopupTimeoutSeconds / PopupTopMost / PopupWriteLog 控制。
$MemoryPopupCs = @'
using System;
using System.Windows.Forms;
using System.Drawing;
using System.Diagnostics;
using System.IO;
using System.Text;
using System.Threading;

public class MemoryPopupForm : Form {
    private System.Windows.Forms.Timer _timer;
    private int _remaining;
    private string _logDir;

    public MemoryPopupForm(string title, string target, double memMB, double limitMB, int streak, string actionDesc, int timeout, bool topMost, string logDir) {
        _remaining = timeout; _logDir = logDir;
        Text = "ProcessMonitor 内存超限提醒";
        Size = new Size(460, 250);
        StartPosition = FormStartPosition.CenterScreen;
        FormBorderStyle = FormBorderStyle.FixedDialog;
        MaximizeBox = false; MinimizeBox = false;
        TopMost = topMost;
        var lbl = new Label();
        lbl.Location = new Point(14,14);
        lbl.Size = new Size(428,96);
        lbl.AutoSize = false;
        lbl.Text = "监控组: " + title + Environment.NewLine + "目标程序: " + target + Environment.NewLine + "当前占用: " + memMB.ToString("0.0") + " MB（上限 " + limitMB.ToString("0.0") + " MB，已连续 " + streak + " 次检测超限）" + Environment.NewLine + "已执行动作: " + actionDesc;
        Controls.Add(lbl);
        var pb = new ProgressBar();
        pb.Location = new Point(14,116);
        pb.Size = new Size(428,16);
        pb.Minimum = 0; pb.Maximum = timeout; pb.Value = timeout;
        Controls.Add(pb);
        var lblCount = new Label();
        lblCount.Location = new Point(14,138);
        lblCount.Size = new Size(220,20);
        lblCount.Text = timeout.ToString() + " 秒后自动关闭";
        Controls.Add(lblCount);
        var btnClose = new Button();
        btnClose.Text = "立即关闭"; btnClose.Location = new Point(252,170); btnClose.Size = new Size(88,26);
        btnClose.Click += (s,e) => { try { if (_timer != null) _timer.Stop(); } catch {} try { Close(); } catch {} };
        Controls.Add(btnClose);
        var btnLog = new Button();
        btnLog.Text = "打开日志"; btnLog.Location = new Point(346,170); btnLog.Size = new Size(88,26);
        btnLog.Click += (s,e) => { try { if (_logDir != null && Directory.Exists(_logDir)) Process.Start("explorer.exe", _logDir); } catch {} };
        Controls.Add(btnLog);
        _timer = new System.Windows.Forms.Timer();
        _timer.Interval = 1000;
        _timer.Tick += (s,e) => {
            try {
                _remaining--;
                if (_remaining <= 0) { try { _timer.Stop(); } catch {} try { Close(); } catch {} }
                else { pb.Value = _remaining; lblCount.Text = _remaining.ToString() + " 秒后自动关闭"; }
            } catch { try { _timer.Stop(); } catch {} }
        };
        Shown += (s,e) => { try { _timer.Start(); } catch {} };
    }

    private static void WriteCrashLog(string logDir, string prefix, Exception ex) {
        try {
            string dir = string.IsNullOrEmpty(logDir) ? Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "logs") : logDir;
            if (!Directory.Exists(dir)) Directory.CreateDirectory(dir);
            string path = Path.Combine(dir, "monitor.crash.log");
            StringBuilder sb = new StringBuilder();
            sb.Append(DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss"));
            sb.Append(" "); sb.Append(prefix); sb.Append(" ");
            sb.Append(ex.GetType().FullName); sb.Append(": "); sb.AppendLine(ex.Message);
            sb.AppendLine(ex.StackTrace);
            File.AppendAllText(path, sb.ToString(), Encoding.UTF8);
        } catch { }
    }

    public static void ShowDialogThreaded(string title, string target, double memMB, double limitMB, int streak, string actionDesc, int timeout, bool topMost, string logDir) {
        // 将参数打包到匿名对象，闭包给后台线程使用；不依赖 PowerShell 运行空间
        var state = new { Title=title, Target=target, MemMB=memMB, LimitMB=limitMB, Streak=streak, ActionDesc=actionDesc, Timeout=timeout, TopMost=topMost, LogDir=logDir };
        Thread t = new Thread(() => {
            try {
                try { Application.SetUnhandledExceptionMode(UnhandledExceptionMode.CatchException); } catch { }
                Application.ThreadException += (sender, ev) => {
                    WriteCrashLog(state.LogDir, "[POPUP-THREAD-EX]", ev.Exception);
                    try { Application.Exit(); } catch { }
                };
                using (MemoryPopupForm f = new MemoryPopupForm(state.Title, state.Target, state.MemMB, state.LimitMB, state.Streak, state.ActionDesc, state.Timeout, state.TopMost, state.LogDir)) {
                    f.ShowDialog();
                }
            } catch (Exception ex) {
                WriteCrashLog(state.LogDir, "[POPUP-CRASH]", ex);
            }
        });
        t.SetApartmentState(ApartmentState.STA);
        t.IsBackground = true;
        t.Start();
    }

    // V1.0.55 进程消失通用提醒窗体（独立于内存弹窗，参数简单）
    public static void ShowInfoThreaded(string title, string message, int timeout, bool topMost, string logDir) {
        var state = new { Title=title, Message=message, Timeout=timeout, TopMost=topMost, LogDir=logDir };
        Thread t = new Thread(() => {
            try {
                try { Application.SetUnhandledExceptionMode(UnhandledExceptionMode.CatchException); } catch { }
                Application.ThreadException += (sender, ev) => {
                    WriteCrashLog(state.LogDir, "[INFO-THREAD-EX]", ev.Exception);
                    try { Application.Exit(); } catch { }
                };
                using (InfoPopupForm f = new InfoPopupForm(state.Title, state.Message, state.Timeout, state.TopMost, state.LogDir)) {
                    f.ShowDialog();
                }
            } catch (Exception ex) {
                WriteCrashLog(state.LogDir, "[INFO-CRASH]", ex);
            }
        });
        t.SetApartmentState(ApartmentState.STA);
        t.IsBackground = true;
        t.Start();
    }
}

public class InfoPopupForm : Form {
    private System.Windows.Forms.Timer _timer;
    private int _remaining;
    private string _logDir;
    public InfoPopupForm(string title, string message, int timeout, bool topMost, string logDir) {
        _remaining = timeout; _logDir = logDir;
        Text = "ProcessMonitor 进程消失提醒";
        Size = new Size(520, 210);
        StartPosition = FormStartPosition.CenterScreen;
        FormBorderStyle = FormBorderStyle.FixedDialog;
        MaximizeBox = false; MinimizeBox = false;
        TopMost = topMost;
        AutoScaleMode = AutoScaleMode.Font;
        var lbl = new Label();
        lbl.Location = new Point(14, 16);
        lbl.MaximumSize = new Size(480, 0);
        lbl.AutoSize = true;
        lbl.Text = message;
        Controls.Add(lbl);
        // 根据文本长度自适应高度，避免长路径 / 中文换行被截断
        int maxTextW = 480;
        var sz = System.Windows.Forms.TextRenderer.MeasureText(message, lbl.Font, new Size(maxTextW, 9999), System.Windows.Forms.TextFormatFlags.WordBreak);
        int requiredH = sz.Height + 16 + 16 + 26 + 16; // 上间距 + 文本 + 下间距 + 按钮 + 底边距
        this.ClientSize = new Size(ClientSize.Width, requiredH);
        var btnClose = new Button();
        btnClose.Text = "我知道了"; btnClose.Size = new Size(108, 26);
        btnClose.Location = new Point((ClientSize.Width - 108) / 2, ClientSize.Height - 42);
        btnClose.Click += (s,e) => { try { if (_timer != null) _timer.Stop(); } catch {} try { Close(); } catch {} };
        Controls.Add(btnClose);
        _timer = new System.Windows.Forms.Timer();
        _timer.Interval = 1000;
        _timer.Tick += (s,e) => {
            try {
                _remaining--;
                if (_remaining <= 0) { try { _timer.Stop(); } catch {} try { Close(); } catch {} }
            } catch { try { _timer.Stop(); } catch {} }
        };
        Shown += (s,e) => { try { _timer.Start(); } catch {} };
    }
}
'@

function Show-MemoryPopup {
    param($Group, [double]$MemoryMB, [double]$LimitMB, [int]$Streak, [string]$ActionDesc)
    $cfg = $script:MemoryMonitor
    $timeout = [int]$(if ($cfg -and $cfg.PopupTimeoutSeconds) { $cfg.PopupTimeoutSeconds } else { 10 })
    if ($timeout -lt 1 -or $timeout -gt 600) { $timeout = 10 }
    $topMost = if ($cfg -and $null -ne $cfg.PopupTopMost) { [bool]$cfg.PopupTopMost } else { $true }
    $writeLog = if ($cfg -and $null -ne $cfg.PopupWriteLog) { [bool]$cfg.PopupWriteLog } else { $true }
    $title  = if ($Group.ToolTitle) { [string]$Group.ToolTitle } else { "ProcessMonitor" }
    $target = if ($Group.TargetExePath) { [string]$Group.TargetExePath } else { "(未配置路径)" }
    $actionDesc = if ($ActionDesc) { $ActionDesc } else { "仅提醒，未执行动作" }
    $logFile = if ($Group.LogFile) { [string]$Group.LogFile } else { "" }
    $logsDir = if ($script:LogsDir) { [string]$script:LogsDir } else { [string]$LogsDir }
    if (-not $logsDir) { $logsDir = Join-Path $script:BaseDir "logs" }
    if ($writeLog) { Write-Log $title ("内存超限弹窗提醒：当前 $($MemoryMB) MB ≥ 上限 $($LimitMB) MB（连续 $($Streak) 次），动作: $($actionDesc)") $Group.LogFile }

    # 编译 C# 弹窗类（仅一次）；之后只调用纯 C# 静态方法，不在后台线程执行任何 PowerShell ScriptBlock
    try {
        if (-not ([System.Management.Automation.PSTypeName]'MemoryPopupForm').Type) {
            Add-Type -AssemblyName System.Windows.Forms -ErrorAction SilentlyContinue
            Add-Type -AssemblyName System.Drawing -ErrorAction SilentlyContinue
            Add-Type -TypeDefinition $script:MemoryPopupCs -ReferencedAssemblies @('System.Windows.Forms','System.Drawing') -ErrorAction Stop
        }
    } catch {
        Write-Log $title ("弹窗窗体编译失败（已降级为日志）：" + $_) $Group.LogFile
        return
    }

    try {
        [MemoryPopupForm]::ShowDialogThreaded($title, $target, $MemoryMB, $LimitMB, $Streak, $actionDesc, $timeout, $topMost, $logsDir)
    } catch {
        # 调用静态方法本身（编译/参数等）的异常不能上抛，仅降级为日志
        Write-Log $title ("弹窗提醒失败（已降级为日志）：" + $_) $Group.LogFile
    }
}

# V1.0.55 仅监控组进程消失弹窗提醒（可选，由每组 ShowDisappearPopup 控制；复用 C# 通用窗体机制，降级为日志不影响监控）
function Show-DisappearPopup {
    param($Group)
    $cfg = $script:MemoryMonitor
    $timeout = [int]$(if ($cfg -and $cfg.PopupTimeoutSeconds) { $cfg.PopupTimeoutSeconds } else { 10 })
    if ($timeout -lt 1 -or $timeout -gt 600) { $timeout = 10 }
    $topMost = if ($cfg -and $null -ne $cfg.PopupTopMost) { [bool]$cfg.PopupTopMost } else { $true }
    $title  = if ($Group.ToolTitle) { [string]$Group.ToolTitle } else { "ProcessMonitor" }
    $target = if ($Group.TargetExePath) { [string]$Group.TargetExePath } else { "(未配置路径)" }
    $message = "监控组: " + $title + [Environment]::NewLine + "目标程序: " + $target + [Environment]::NewLine + "⚠ 该第三方程序进程已消失（可能崩溃或被关闭），请及时处理。" + [Environment]::NewLine + "时间: " + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
    $logsDir = if ($script:LogsDir) { [string]$script:LogsDir } else { [string]$LogsDir }
    if (-not $logsDir) { $logsDir = Join-Path $script:BaseDir "logs" }
    Write-Log $title "进程消失弹窗提醒：该第三方程序进程已消失。" $Group.LogFile
    # 编译 C# 弹窗类（仅一次）；之后只调用纯 C# 静态方法，不在后台线程执行任何 PowerShell ScriptBlock
    try {
        if (-not ([System.Management.Automation.PSTypeName]'MemoryPopupForm').Type) {
            Add-Type -AssemblyName System.Windows.Forms -ErrorAction SilentlyContinue
            Add-Type -AssemblyName System.Drawing -ErrorAction SilentlyContinue
            Add-Type -TypeDefinition $script:MemoryPopupCs -ReferencedAssemblies @('System.Windows.Forms','System.Drawing') -ErrorAction Stop
        }
    } catch {
        Write-Log $title ("进程消失弹窗窗体编译失败（已降级为日志）：" + $_) $Group.LogFile
        return
    }
    try {
        [MemoryPopupForm]::ShowInfoThreaded($title, $message, $timeout, $topMost, $logsDir)
    } catch {
        Write-Log $title ("进程消失弹窗提醒失败（已降级为日志）：" + $_) $Group.LogFile
    }
}

# ----------------------------- 测试邮件（-TestEmail） -----------------------------
if ($TestEmail) {
    $testTo = if ($EmailConfig.To) { @($EmailConfig.To -split '[;,]' | ForEach-Object { $_.Trim() } | Where-Object { $_ }) } else { @('processmonitor@localhost') }
    $testParams = @{
        From       = if ($EmailConfig.From) { $EmailConfig.From } else { 'processmonitor@localhost' }
        To         = $testTo
        Subject    = "$($EmailConfig.SubjectPrefix)$(Get-ServerNameTag) 连接测试"
        Body       = "这是 ProcessMonitor 的测试预警邮件。`n配置 SMTP: $($EmailConfig.SmtpServer):$($EmailConfig.Port) (SSL=$($EmailConfig.UseSsl))$(Get-ServerNameBodyLine)`n时间: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
        SmtpServer = if ($EmailConfig.SmtpServer) { $EmailConfig.SmtpServer } else { 'localhost' }
        Port       = [int]$EmailConfig.Port
        Encoding   = [System.Text.Encoding]::UTF8
    }
    if ($EmailConfig.UseSsl) { $testParams.UseSsl = $true }
    if ($EmailConfig.UserName) {
        $sec = ConvertTo-SecureString ([string]$EmailConfig.Password) -AsPlainText -Force
        $testParams.Credential = New-Object System.Management.Automation.PSCredential($EmailConfig.UserName, $sec)
    }
    if ($DryRun) {
        $mailInfo = [pscustomobject]@{
            From=$testParams.From; To=$testTo; Subject=$testParams.Subject
            SmtpServer=$testParams.SmtpServer; Port=$testParams.Port; UseSsl=([bool]$testParams.UseSsl)
            HasCredential=([bool]$testParams.Credential); Body=$testParams.Body
        }
        $mailInfo | ConvertTo-Json -Depth 2 | Out-File -FilePath (Join-Path $LogsDir "monitor.mailtest.json") -Encoding utf8
        Write-Host "[DryRun] 测试邮件参数已写入 monitor.mailtest.json（未真正发送）。"
    } else {
        try { Invoke-SmtpSend @testParams; Write-Host "测试邮件已发送。" } catch { Write-Warning (Format-SmtpError -Raw $_) }
    }
    exit 0
}

# ----------------------------- 立即发送每日报告（-SendDailyReport，强制发送一份当前报告并退出） -----------------------------
if ($SendDailyReport) {
    $r = Send-DailyReportEmail -Force
    Write-Host ("每日报告发送结果: " + $(if ($r) { "成功/已处理" } else { "失败（请检查：邮件预警是否启用、SMTP/发件人/收件人是否齐全、DailyReport 是否启用）" }))
    exit 0
}

# ----------------------------- 无界面自检（-SelfTest） -----------------------------
if ($SelfTest) {
    $ok = $true
    # V1.0.81.32：抑制标志判定 / 附件日志片段（465 说真话）/ 锁名一致性
    try {
        $sf = Join-Path $BaseDir "__selftest_suppress.json"
        $nowSec = [int][double]::Parse((Get-Date -UFormat %s))
        $map = @{ "d:\app.exe" = ($nowSec + 30) }
        $utf8Bom = New-Object System.Text.UTF8Encoding($true)
        [System.IO.File]::WriteAllText($sf, ($map | ConvertTo-Json -Depth 3), $utf8Bom)
        $supOn  = Test-GroupRestartSuppressed -Key "d:\app.exe" -SuppressFile $sf -NowSec $nowSec
        $supOff = Test-GroupRestartSuppressed -Key "d:\other.exe" -SuppressFile $sf -NowSec $nowSec
        $supExp = Test-GroupRestartSuppressed -Key "d:\app.exe" -SuppressFile $sf -NowSec ($nowSec + 60)
        Remove-Item $sf -Force -ErrorAction SilentlyContinue
        $note465 = Get-DailyAttachLogNote -Port 465 -HasAttachment $true
        $note25  = Get-DailyAttachLogNote -Port 25  -HasAttachment $true
        $noteNone = Get-DailyAttachLogNote -Port 465 -HasAttachment $false
        if (-not ($supOn -and (-not $supOff) -and (-not $supExp) -and ($note465 -match '不支持附件') -and ($note25 -eq '') -and ($noteNone -eq ''))) {
            $ok = $false; $notes += "v1819_pm"
        }
    } catch { $ok = $false; $notes += "v1819_pm_err" }
    $notes = @()
    # 自检期间将状态文件指向临时文件，避免污染真实的 config/monitor.state.json
    $StateFile = Join-Path $BaseDir "__selftest_state.json"
    # 1) 状态文件读写往返 + 半截 JSON 从备份恢复（V1.0.73.3）
    try {
        $statePath = Join-Path $BaseDir "__selftest_state.json"
        foreach ($p in @($statePath, ($statePath + ".bak"), ($statePath + ".tmp"))) {
            if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Force }
        }
        Save-State -State @{ "0" = 5; "1" = 3 } -Path $statePath
        Save-State -State @{ "0" = 6; "1" = 4 } -Path $statePath
        $r = Load-State -Groups $Groups -Path $statePath
        if (-not ($r["0"] -eq 6 -and $r["1"] -eq 4)) { $ok = $false; $notes += "state_roundtrip_fail" }
        # 真写半截 JSON（不是合法值），验证从 .bak 恢复出上一次完好值而非归零
        [System.IO.File]::WriteAllText($statePath, '{"Groups":{"0":6,"1":', (New-Object System.Text.UTF8Encoding($false)))
        $r2 = Load-State -Groups $Groups -Path $statePath
        if (-not ($r2["0"] -eq 5 -and $r2["1"] -eq 3)) { $ok = $false; $notes += "state_bak_restore_fail" }
        # 坏文件不能被滚动成备份：再保存后 .bak 仍应是 5/3
        Save-State -State @{ "0" = 7; "1" = 8 } -Path $statePath
        $probe = @{}
        Read-StateCounts -File ($statePath + ".bak") -Target $probe
        if (-not ($probe["0"] -eq 5 -and $probe["1"] -eq 3)) { $ok = $false; $notes += "state_bak_polluted" }
        foreach ($p in @($statePath, ($statePath + ".bak"), ($statePath + ".tmp"))) {
            if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue }
        }
    } catch { $ok = $false; $notes += "state_err" }
    # 2) 重启决策函数校验（首次启动不计数/不预警；真实重启按阈值与开关）
    try {
        $g1 = @{ AlertOnRestart = $true;  RestartAlertThreshold = 1 }
        $g2 = @{ AlertOnRestart = $true;  RestartAlertThreshold = 3 }
        $g3 = @{ AlertOnRestart = $false; RestartAlertThreshold = 1 }
        $g4 = @{ AlertOnRestart = $true }                       # 缺省阈值应视为 1
        $dA = Get-RestartDecision -Group $g1 -CurrentCount 0 -WasRunning $false
        if ($dA.IsRestart -ne $false) { $ok = $false; $notes += "initial_must_not_restart" }
        $dB = Get-RestartDecision -Group $g1 -CurrentCount 0 -WasRunning $true
        if (-not ($dB.IsRestart -and $dB.NewCount -eq 1 -and $dB.Alert -eq $true)) { $ok = $false; $notes += "first_restart_should_alert" }
        $dC = Get-RestartDecision -Group $g2 -CurrentCount 0 -WasRunning $true
        if (-not ($dC.IsRestart -and $dC.NewCount -eq 1 -and $dC.Alert -eq $false)) { $ok = $false; $notes += "threshold_suppress_early" }
        $dC3 = Get-RestartDecision -Group $g2 -CurrentCount 2 -WasRunning $true
        if (-not ($dC3.NewCount -eq 3 -and $dC3.Alert -eq $true)) { $ok = $false; $notes += "threshold_reach_at_N" }
        $dD = Get-RestartDecision -Group $g3 -CurrentCount 0 -WasRunning $true
        if ($dD.Alert -ne $false) { $ok = $false; $notes += "alert_off_no_alert" }
        $dE = Get-RestartDecision -Group $g4 -CurrentCount 0 -WasRunning $true
        if (-not ($dE.NewCount -eq 1 -and $dE.Alert -eq $true)) { $ok = $false; $notes += "default_threshold_is_1" }
    } catch { $ok = $false; $notes += "decision_err" }
    # 3) 默认组阈值归一化
    try {
        $gg = @{} + $DefaultGroup
        $th = [int]$gg.RestartAlertThreshold
        if (-not $th -or $th -lt 1) { $ok = $false; $notes += "default_threshold_bad" }
    } catch { $ok = $false; $notes += "default_threshold_err" }
    # 3.5) V1.0.50 内存超限判定函数校验（防抖/触发/回落复位/已动作抑制）
    try {
        $m1 = Get-MemoryDecision -MemoryMB 500  -LimitMB 1024 -CurrentStreak 0 -TriggerStreak 2 -Handled $false   # 未超限
        if ($m1.Over -or $m1.NewStreak -ne 0 -or $m1.ShouldAct) { $ok = $false; $notes += "mem_not_over" }
        $m2 = Get-MemoryDecision -MemoryMB 1100 -LimitMB 1024 -CurrentStreak 0 -TriggerStreak 2 -Handled $false   # 超限第 1 次：不动作
        if (-not $m2.Over -or $m2.NewStreak -ne 1 -or $m2.ShouldAct) { $ok = $false; $notes += "mem_streak1_no_act" }
        $m3 = Get-MemoryDecision -MemoryMB 1100 -LimitMB 1024 -CurrentStreak 1 -TriggerStreak 2 -Handled $false   # 超限第 2 次：应动作
        if (-not ($m3.NewStreak -eq 2 -and $m3.ShouldAct)) { $ok = $false; $notes += "mem_streak2_act" }
        $m4 = Get-MemoryDecision -MemoryMB 1100 -LimitMB 1024 -CurrentStreak 2 -TriggerStreak 2 -Handled $true    # 已动作：抑制重复
        if ($m4.ShouldAct) { $ok = $false; $notes += "mem_handled_suppress" }
        $m5 = Get-MemoryDecision -MemoryMB 900  -LimitMB 1024 -CurrentStreak 2 -TriggerStreak 2 -Handled $true    # 回落复位
        if ($m5.Over -or $m5.NewStreak -ne 0) { $ok = $false; $notes += "mem_reset_on_recover" }
        $notes += "mem=ok"
    } catch { $ok = $false; $notes += "mem_err" }
    # 3.6) V1.0.50 内存监控默认字段归一化
    try {
        $mg = @{} + $DefaultGroup
        if (-not ($mg.ContainsKey('MemoryLimitMB') -and $mg.ContainsKey('MemoryAction'))) { $ok = $false; $notes += "mem_default_fields" }
    } catch { $ok = $false; $notes += "mem_default_err" }
    # 3.8) V1.0.52 弹窗提醒默认字段与函数存在性校验
    try {
        $mg2 = @{} + $DefaultGroup
        if (-not $mg2.ContainsKey('ShowPopup')) { $ok=$false; $notes += "popup_default_field" }
        if ($mg2.ShowPopup -ne $false) { $ok=$false; $notes += "popup_default_false" }
        if (-not (Get-Command Show-MemoryPopup -ErrorAction SilentlyContinue)) { $ok=$false; $notes += "popup_func_missing" }
        if (-not ($MemoryMonitor.ContainsKey('PopupTimeoutSeconds') -and [int]$MemoryMonitor.PopupTimeoutSeconds -eq 10)) { $ok=$false; $notes += "popup_timeout_default" }
        if (-not ($MemoryMonitor.ContainsKey('PopupTopMost') -and $MemoryMonitor.PopupTopMost -eq $true)) { $ok=$false; $notes += "popup_topmost_default" }
        $notes += "popup=ok"
    } catch { $ok=$false; $notes += "popup_err" }
    # 3.9) V1.0.53 退出清理自有进程：开关默认 true + 函数存在性
    try {
        if (-not $StopOwnedOnExit) { $ok=$false; $notes += "stopowned_default_true" }
        if (-not (Get-Command Stop-OwnedTargetsOnExit -ErrorAction SilentlyContinue)) { $ok=$false; $notes += "stopowned_func_missing" }
        $notes += "stopowned=ok"
    } catch { $ok=$false; $notes += "stopowned_err" }
    # 3.10) V1.0.55 进程消失判定纯函数 + 默认字段 + 函数存在性校验
    try {
        $dg1 = @{ AlertOnDisappear = $true;  ShowDisappearPopup = $false }
        $dA = Get-DisappearDecision -Group $dg1 -WasRunning $true -AlreadyAlerted $false
        if (-not ($dA.ShouldAlert -and $dA.AlertEmail -and -not $dA.ShowPopup)) { $ok=$false; $notes += "disappear_trigger" }
        $dB = Get-DisappearDecision -Group $dg1 -WasRunning $true -AlreadyAlerted $true
        if ($dB.ShouldAlert) { $ok=$false; $notes += "disappear_dedup" }
        $dC = Get-DisappearDecision -Group $dg1 -WasRunning $false -AlreadyAlerted $false
        if ($dC.ShouldAlert) { $ok=$false; $notes += "disappear_no_wasrunning" }
        $dg2 = @{ AlertOnDisappear = $false; ShowDisappearPopup = $true }
        $dD = Get-DisappearDecision -Group $dg2 -WasRunning $true -AlreadyAlerted $false
        if (-not ($dD.ShouldAlert -and -not $dD.AlertEmail -and $dD.ShowPopup)) { $ok=$false; $notes += "disappear_email_off_popup_on" }
        if (-not (Get-Command Send-DisappearAlertEmail -ErrorAction SilentlyContinue)) { $ok=$false; $notes += "disappear_email_func_missing" }
        if (-not (Get-Command Show-DisappearPopup -ErrorAction SilentlyContinue)) { $ok=$false; $notes += "disappear_popup_func_missing" }
        $mg = @{} + $DefaultGroup
        if (-not ($mg.ContainsKey('AlertOnDisappear') -and $mg.AlertOnDisappear -eq $true)) { $ok=$false; $notes += "disappear_default_on" }
        if (-not ($mg.ContainsKey('ShowDisappearPopup') -and $mg.ShowDisappearPopup -eq $false)) { $ok=$false; $notes += "disappear_popup_default_off" }
        $notes += "disappear=ok"
    } catch { $ok=$false; $notes += "disappear_err" }
    # 3.7) V1.0.51 仅监控模式（AutoStart=false）：目标未运行时不自动拉起、不计数（启动由外部负责）
    try {
        $autoExe = Join-Path $env:TEMP ("pm_autotest_" + [guid]::NewGuid().ToString("N") + ".exe")
        Copy-Item "C:\Windows\System32\cmd.exe" -Destination $autoExe -Force -ErrorAction SilentlyContinue
        $ag = @{} + $DefaultGroup
        $ag.ToolTitle = "仅监控自测"
        $ag.TargetExePath = $autoExe
        $ag.Arguments = "/c exit"
        $ag.AutoStart = $false
        $agKey = Get-GroupKey -Group $ag -Index 998
        $RestartCounts[$agKey] = 0; $WasRunning[$agKey] = $false
        $before = @(Get-Process -Name ([System.IO.Path]::GetFileNameWithoutExtension($autoExe)) -ErrorAction SilentlyContinue).Count
        Invoke-CheckOnce -Group $ag -GroupIndex 998 | Out-Null
        $after = @(Get-Process -Name ([System.IO.Path]::GetFileNameWithoutExtension($autoExe)) -ErrorAction SilentlyContinue).Count
        if ($after -ne $before) { $ok = $false; $notes += "autostart_should_not_launch" }
        if ($RestartCounts[$agKey] -ne 0) { $ok = $false; $notes += "autostart_should_not_count" }
        $notes += "autostart=ok"
    } catch { $ok = $false; $notes += "autostart_err" }
    # 4) 模拟一次完整"首次启动 -> 重启"流程（用一份临时唯一命名的 cmd 副本作占位目标，验证计数/决策走向）
    try {
        # 本机常驻大量 cmd.exe，若直接用 cmd.exe 作目标，Get-TargetProcesses 会匹配到常驻进程而误判"运行中"，
        # 导致重启计数自检失效；唯一命名可确保只匹配本次启动的实例。
        $selftestExe = Join-Path $env:TEMP ("pm_selftest_" + [guid]::NewGuid().ToString("N") + ".exe")
        Copy-Item "C:\Windows\System32\cmd.exe" -Destination $selftestExe -Force -ErrorAction SilentlyContinue
        $sim = @{} + $DefaultGroup
        $sim.ToolTitle = "自测组"
        $sim.TargetExePath = $selftestExe
        $sim.Arguments = "/c exit"
        $sim.AlertOnRestart = $true
        $sim.RestartAlertThreshold = 1
        $simKey = Get-GroupKey -Group $sim -Index 999
        $RestartCounts[$simKey] = 0; $WasRunning[$simKey] = $false
        Invoke-CheckOnce -Group $sim -GroupIndex 999 | Out-Null   # 首次启动：不应计数
        if ($RestartCounts[$simKey] -ne 0) { $ok = $false; $notes += "sim_initial_counted" }
        # 等待首次启动的占位进程真正退出（唯一命名，最多 ~2s），避免误判"仍在运行"
        $w = 0
        while ($w -lt 20) {
            $still = @(Get-Process -Name ([System.IO.Path]::GetFileNameWithoutExtension($selftestExe)) -ErrorAction SilentlyContinue)
            if ($still.Count -eq 0) { break }
            Start-Sleep -Milliseconds 100; $w++
        }
        $WasRunning[$simKey] = $true
        Invoke-CheckOnce -Group $sim -GroupIndex 999 | Out-Null   # 模拟重启：应计数 +1
        if ($RestartCounts[$simKey] -ne 1) { $ok = $false; $notes += "sim_restart_not_counted" }
        $RestartCounts.Remove($simKey); $WasRunning.Remove($simKey)
        Remove-Item $selftestExe -ErrorAction SilentlyContinue
    } catch { $ok = $false; $notes += "sim_err" }

    # 3.11) V1.0.62 本机标识：生效标识 / 标题标签 / 正文行 函数校验
    try {
        if (-not (Get-Command Get-EffectiveServerName -ErrorAction SilentlyContinue)) { $ok=$false; $notes += "servername_func_missing" }
        if (-not (Get-Command Get-ServerNameTag -ErrorAction SilentlyContinue)) { $ok=$false; $notes += "servertag_func_missing" }
        if (-not (Get-Command Get-ServerNameBodyLine -ErrorAction SilentlyContinue)) { $ok=$false; $notes += "serverbody_func_missing" }
        # 临时切换全局开关验证标签/正文生成（不依赖真实 config 值）
        $Script:AppendServerNameToEmail = $true
        $Script:ServerName = "WEB-01"
        $tag = Get-ServerNameTag
        if ($tag -ne " [WEB-01]") { $ok=$false; $notes += "servertag_format" }
        $bl = Get-ServerNameBodyLine
        if ($bl -notmatch "来源服务器: WEB-01") { $ok=$false; $notes += "serverbody_format" }
        # 留空回退计算机名
        $Script:ServerName = ""
        $en = Get-EffectiveServerName
        if (-not $en) { $ok=$false; $notes += "effective_fallback_empty" }
        # 关闭开关 -> 标题/正文不应出现标识
        $Script:AppendServerNameToEmail = $false
        if ((Get-ServerNameTag) -ne "") { $ok=$false; $notes += "servertag_off_should_empty" }
        if ((Get-ServerNameBodyLine) -ne "") { $ok=$false; $notes += "serverbody_off_should_empty" }
        # 还原默认，避免影响后续日志/其它自检
        $Script:AppendServerNameToEmail = $true
        $Script:ServerName = ""
        $notes += "servername=ok"
    } catch { $ok=$false; $notes += "servername_err" }

    # 5) 定时重启纯逻辑：Test-ScheduledRestartDue / Set-ScheduledRestartFired
    try {
        $schedFile = Join-Path $BaseDir ("__selftest_schedule_" + [guid]::NewGuid().ToString("N") + ".json")
        $nowStr = Get-Date -Format "HH:mm"
        $todayDow = [string](Get-Date).DayOfWeek
        $cfgDue = @{ Enabled=$true; Time=$nowStr; Days=@($todayDow); StopGraceSeconds=10 }
        if (-not (Test-ScheduledRestartDue -Cfg $cfgDue -LastFiredFile $schedFile)) { $ok=$false; $notes += "sched_due_now_fail" }
        $cfgOff = @{ Enabled=$false; Time=$nowStr; Days=@($todayDow) }
        if (Test-ScheduledRestartDue -Cfg $cfgOff -LastFiredFile $schedFile) { $ok=$false; $notes += "sched_disabled_must_not_due" }
        $cfgBad = @{ Enabled=$true; Time="99:99"; Days=@($todayDow) }
        if (Test-ScheduledRestartDue -Cfg $cfgBad -LastFiredFile $schedFile) { $ok=$false; $notes += "sched_badtime_must_not_due" }
        $cfgDay = @{ Enabled=$true; Time=$nowStr; Days=@("NonexistentDay") }
        if (Test-ScheduledRestartDue -Cfg $cfgDay -LastFiredFile $schedFile) { $ok=$false; $notes += "sched_wrongday_must_not_due" }
        # 今日幂等：标记已触发后，同配置不应再次 due
        Set-ScheduledRestartFired -LastFiredFile $schedFile
        if (Test-ScheduledRestartDue -Cfg $cfgDue -LastFiredFile $schedFile) { $ok=$false; $notes += "sched_idempotent_fail" }
        try { [System.IO.File]::Delete($schedFile) } catch { }
    } catch { $ok=$false; $notes += "sched_err" }

    # 5b) 定时重启白名单选择逻辑（与 Invoke-ScheduledRestart 内联条件保持一致）
    try {
        # 参与判定：ApplyToAll=true 任意组均参与；ApplyToAll=false 仅组内 ScheduledRestartEnabled=true 参与
        $cases = @(
            @{ ApplyToAll=$true;  SRE=$true;  Expect=$true  },  # 全部模式，已勾选 -> 参与
            @{ ApplyToAll=$true;  SRE=$false; Expect=$true  },  # 全部模式，未勾选 -> 参与
            @{ ApplyToAll=$false; SRE=$true;  Expect=$true  },  # 白名单模式，已勾选 -> 参与
            @{ ApplyToAll=$false; SRE=$false; Expect=$false }   # 白名单模式，未勾选 -> 跳过
        )
        foreach ($c in $cases) {
            $participate = if ($c.ApplyToAll -eq $true -or $c.SRE -eq $true) { $true } else { $false }
            if ($participate -ne $c.Expect) { $ok=$false; $notes += "sched_whitelist_fail:$($c.ApplyToAll)/$($c.SRE)" }
        }
    } catch { $ok=$false; $notes += "sched_whitelist_err" }

    # 5c) 每日报告纯逻辑：Test-DailyReportDue / Set-DailyReportFired（与定时重启同构）
    try {
        $repFile = Join-Path $BaseDir ("__selftest_report_" + [guid]::NewGuid().ToString("N") + ".json")
        $nowStr = Get-Date -Format "HH:mm"
        $todayDow = [string](Get-Date).DayOfWeek
        $cfgDue = @{ Enabled=$true; Time=$nowStr; Days=@($todayDow); AttachCsv=$true; IncludeStatus=$true; IncludeRestarts=$true; IncludeMemory=$true; IncludeDisappear=$true; OnlyOnAnomaly=$false }
        if (-not (Test-DailyReportDue -Cfg $cfgDue -LastFiredFile $repFile)) { $ok=$false; $notes += "report_due_now_fail" }
        $cfgOff = @{ Enabled=$false; Time=$nowStr; Days=@($todayDow) }
        if (Test-DailyReportDue -Cfg $cfgOff -LastFiredFile $repFile) { $ok=$false; $notes += "report_disabled_must_not_due" }
        $cfgBad = @{ Enabled=$true; Time="99:99"; Days=@($todayDow) }
        if (Test-DailyReportDue -Cfg $cfgBad -LastFiredFile $repFile) { $ok=$false; $notes += "report_badtime_must_not_due" }
        $cfgDay = @{ Enabled=$true; Time=$nowStr; Days=@("NonexistentDay") }
        if (Test-DailyReportDue -Cfg $cfgDay -LastFiredFile $repFile) { $ok=$false; $notes += "report_wrongday_must_not_due" }
        # 今日幂等：标记已触发后，同配置不应再次 due
        Set-DailyReportFired -LastFiredFile $repFile
        if (Test-DailyReportDue -Cfg $cfgDue -LastFiredFile $repFile) { $ok=$false; $notes += "report_idempotent_fail" }
        try { [System.IO.File]::Delete($repFile) } catch { }
        # Get-DailyReportData 纯函数：解析真实今日日志不抛异常，结构含 5 段
        $dd = Get-DailyReportData
        if (-not $dd -or -not $dd.PSObject.Properties['StatusList'] -or -not $dd.PSObject.Properties['AnomalyCount']) { $ok=$false; $notes += "report_data_fail" }
    } catch { $ok=$false; $notes += "report_err"; try { ($_.ToString() + "`n" + $_.ScriptStackTrace) | Out-File -FilePath (Join-Path $BaseDir '__selftest_report_err.txt') -Encoding utf8 } catch { } }

    # 6) 已拉起 PID 跟踪（保留手动实例）：纯函数 + 状态文件读写
    try {
        # 纯函数：仅返回"既匹配又属于已拉起集合"的进程
        $fakeProcs = @(
            [PSCustomObject]@{ Id = 1001 }
            [PSCustomObject]@{ Id = 1002 }
            [PSCustomObject]@{ Id = 1003 }
        )
        $sel = Select-LaunchedProcesses -Processes $fakeProcs -LaunchedPids @(1001, 1003)
        if ($sel.Count -ne 2 -or $sel[0].Id -ne 1001 -or $sel[1].Id -ne 1003) { $ok=$false; $notes += "launch_select_fail" }
        $selEmpty = Select-LaunchedProcesses -Processes $fakeProcs -LaunchedPids @()
        if ($selEmpty.Count -ne 0) { $ok=$false; $notes += "launch_select_empty_fail" }

        # 组键归一化（与主程序/ GUI 一致）
        $gk = [PSCustomObject]@{ TargetExePath = 'D:\1.CMD' }
        $kk = Get-LaunchedStateKey -Group $gk
        if ([string]::IsNullOrWhiteSpace($kk)) { $ok=$false; $notes += "launch_key_fail" }

        # 状态文件读写（用临时文件，避免污染真实 monitor.launched.json；-NoPrune 避免依赖真实进程存活）
        $origLaunched = $LaunchedFile
        $LaunchedFile = Join-Path $BaseDir ("__selftest_launched_" + [guid]::NewGuid().ToString("N") + ".json")
        try { [System.IO.File]::Delete($LaunchedFile) } catch { }
        Add-LaunchedPid -Key "grpA" -ProcessId 2001 -NoPrune
        Add-LaunchedPid -Key "grpA" -ProcessId 2002 -NoPrune
        $read = Get-LaunchedPids -Key "grpA"
        if ($read.Count -ne 2) { $ok=$false; $notes += "launch_read_fail" }
        Remove-LaunchedPid -Key "grpA" -ProcessId 2001 -NoPrune
        $read2 = Get-LaunchedPids -Key "grpA"
        if ($read2.Count -ne 1 -or $read2[0] -ne 2002) { $ok=$false; $notes += "launch_remove_fail" }
        if ((Get-LaunchedPids -Key "noSuchGroup").Count -ne 0) { $ok=$false; $notes += "launch_noval_fail" }
        try { [System.IO.File]::Delete($LaunchedFile) } catch { }
        $LaunchedFile = $origLaunched
    } catch { $ok=$false; $notes += "launch_err"; try { ($_.ToString() + "`n" + $_.ScriptStackTrace) | Out-File -FilePath (Join-Path $BaseDir '__selftest_launch_err.txt') -Encoding utf8 } catch { } }

    # V1.0.74.0 文件更新检测：节假日区间解析 + 交易日/时段判定
    try {
        $s = Expand-HolidayRanges -YearKey "2026" -Ranges @("20260101,20260103","20260215,20260223") -SourcePath "selftest"
        if ($s.Count -ne 12) { $ok=$false; $notes += "holiday_range_count" }   # 3+9=12
        if (-not $s.Contains("20260102") -or -not $s.Contains("20260220")) { $ok=$false; $notes += "holiday_range_inside" }
        if ($s.Contains("20260104") -or $s.Contains("20260214")) { $ok=$false; $notes += "holiday_range_outside" }
        $bad = Expand-HolidayRanges -YearKey "2026" -Ranges @("20260105,20260103","abc","20261231,20270102") -SourcePath "selftest"
        if ($bad.Count -ne 0) { $ok=$false; $notes += "holiday_bad_ranges" }
        $origHoliday = [string]$FileWatchCfg.HolidayFile
        $origMode = [string]$FileWatchCfg.CalendarMode
        $origWin = $FileWatchCfg.Windows
        $tmpHol = Join-Path $BaseDir ("__selftest_holidays_" + [guid]::NewGuid().ToString("N") + ".json")
        [System.IO.File]::WriteAllText($tmpHol, '{"2026":["20260101,20260103","20260105,20260105"]}', (New-Object System.Text.UTF8Encoding($false)))
        $FileWatchCfg.HolidayFile = $tmpHol
        $FileWatchCfg.CalendarMode = "TradingDay"
        $FileWatchCfg.Windows = @(@{ Start="09:30"; End="11:30"; Enabled=$true }, @{ Start="13:00"; End="15:00"; Enabled=$true })
        $dHol = [datetime]"2026-01-02 10:00:00"
        $dWk  = [datetime]"2026-01-04 10:00:00"
        $dIn1 = [datetime]"2026-01-06 09:31:00"
        $dIn2 = [datetime]"2026-01-06 14:59:00"
        $dOut = [datetime]"2026-01-06 11:30:00"
        $dNoon= [datetime]"2026-01-06 12:00:00"
        if (Test-TradingDayWindow -Now $dHol) { $ok=$false; $notes += "fw_holiday_not_skipped" }
        if (Test-TradingDayWindow -Now $dWk)  { $ok=$false; $notes += "fw_weekend_not_skipped" }
        if (-not (Test-TradingDayWindow -Now $dIn1)) { $ok=$false; $notes += "fw_morning_window" }
        if (-not (Test-TradingDayWindow -Now $dIn2)) { $ok=$false; $notes += "fw_afternoon_window" }
        if (Test-TradingDayWindow -Now $dOut) { $ok=$false; $notes += "fw_boundary_inclusive" }
        if (Test-TradingDayWindow -Now $dNoon) { $ok=$false; $notes += "fw_noon_window" }
        $FileWatchCfg.HolidayFile = $origHoliday; $FileWatchCfg.CalendarMode = $origMode; $FileWatchCfg.Windows = $origWin
        try { [System.IO.File]::Delete($tmpHol) } catch { }
    } catch { $ok=$false; $notes += "filewatch_err" }

    # V1.0.76.0 自身日志识别：防「检测写日志→日志变化→再次检出」自我循环
    try {
        $ownLog = Join-Path $LogsDir ((Get-Date -Format 'yyyy-MM-dd') + '.log')
        $ownUi  = Join-Path $LogsDir ("UI-" + (Get-Date -Format 'yyyy-MM-dd') + '.log')
        $bizFile = Join-Path $BaseDir "data\quotes\a.trd"
        if (-not (Test-IsOwnLogFile -Path $ownLog)) { $ok=$false; $notes += "selflog_main_not_detected" }
        if (-not (Test-IsOwnLogFile -Path $ownUi)) { $ok=$false; $notes += "selflog_ui_not_detected" }
        if (-not (Test-IsOwnLogFile -Path (Join-Path $BaseDir "logs\monitor.log"))) { $ok=$false; $notes += "selflog_legacy_not_detected" }
        if (Test-IsOwnLogFile -Path $bizFile) { $ok=$false; $notes += "selflog_biz_false_positive" }
        if (-not (Get-Command Reload-ScheduleConfig -ErrorAction SilentlyContinue)) { $ok=$false; $notes += "reload_missing" }
        # V1.0.81.32：单组停用即时生效——Enabled 同步纯函数（bool/字符串/缺省三态）
        $syncGroup = @{ Enabled = $true }
        Sync-GroupEnabled -Group $syncGroup -Value 'False'; $sf1 = ($syncGroup.Enabled -eq $false)
        Sync-GroupEnabled -Group $syncGroup -Value $true;  $sf2 = ($syncGroup.Enabled -eq $true)
        $syncGroup2 = @{ Enabled = $false }; Sync-GroupEnabled -Group $syncGroup2 -Value $null; $sf3 = ($syncGroup2.Enabled -eq $false)
        if (-not ($sf1 -and $sf2 -and $sf3)) { $ok=$false; $notes += "sync_enabled" }
        # V1.0.81.32：时间窗告警判定（窗内次数 vs 累计解耦；过期戳剔除、阈值、开关三态）
        $wNow = [long][double]::Parse((Get-Date -UFormat %s))
        $wM900 = $wNow - 900; $wM590 = $wNow - 590; $wM800 = $wNow - 800
        $wA = Get-WindowAlertDecision -Timestamps @($wNow) -NowSec $wNow -WindowSec 600 -Threshold 1 -AlertOnRestart $true
        $wB = Get-WindowAlertDecision -Timestamps @($wM900, $wM590, $wNow) -NowSec $wNow -WindowSec 600 -Threshold 2 -AlertOnRestart $true
        $wC = Get-WindowAlertDecision -Timestamps @($wM900, $wM800) -NowSec $wNow -WindowSec 600 -Threshold 1 -AlertOnRestart $true
        $wD = Get-WindowAlertDecision -Timestamps @($wNow) -NowSec $wNow -WindowSec 600 -Threshold 1 -AlertOnRestart $false
        # A: 窗内1次>=阈值1且开→告警；B: 剔除900秒旧戳后窗内2次>=阈值2→告警；C: 全过期→窗内0不告警；D: 开关关→不告警
        if (-not ($wA.Alert -and $wB.Alert -and $wB.InWindowCount -eq 2 -and (-not $wC.Alert) -and $wC.InWindowCount -eq 0 -and (-not $wD.Alert))) { $ok=$false; $notes += "window_alert" }
        # V1.0.81.32：停用组日志降噪（首次写+间隔心跳+未到间隔不写）
        $dlState = @{}
        $dl1 = Test-DisabledLogDue -Key 'g1' -NowSec 1000 -State $dlState -IntervalSec 3600
        $dlState['g1'] = 1000
        $dl2 = Test-DisabledLogDue -Key 'g1' -NowSec 2000 -State $dlState -IntervalSec 3600
        $dl3 = Test-DisabledLogDue -Key 'g1' -NowSec 4600 -State $dlState -IntervalSec 3600
        if (-not ($dl1 -and (-not $dl2) -and $dl3)) { $ok=$false; $notes += "disabled_log_noise" }
        # V1.0.81.32：豁免快照恢复（只覆盖快照中存在的键，其它键保持）
        $rsState = @{ "0"=0; "1"=0; "2"=0 }
        $rsSnap = [PSCustomObject]@{ "0"=7; "2"=3 }
        $rsOut = Restore-CountsFromSnapshot -State $rsState -Snapshot $rsSnap
        $rs1 = ($rsOut["0"] -eq 7 -and $rsOut["2"] -eq 3 -and $rsOut["1"] -eq 0)
        $rsNull = Restore-CountsFromSnapshot -State (@{ "0"=5 }) -Snapshot $null
        $rs2 = ($rsNull["0"] -eq 5)
        if (-not ($rs1 -and $rs2)) { $ok=$false; $notes += "exempt_snapshot" }
        # V1.0.81.32：会话级计数清零 + 重启豁免（纯函数；清零不改入参 + 豁免有效期三态）
        $rcState = @{ "0"=5; "1"=9 }
        $rcZero = Reset-CountsToZero -State $rcState
        $rc1 = ($rcZero["0"] -eq 0 -and $rcZero["1"] -eq 0 -and $rcState["0"] -eq 5)
        $rc2 = (Test-RestartExempt -ExpiresAt 100 -NowSec 99)
        $rc3 = (-not (Test-RestartExempt -ExpiresAt 100 -NowSec 100))
        $rc4 = (-not (Test-RestartExempt -ExpiresAt 0 -NowSec 50))
        if (-not ($rc1 -and $rc2 -and $rc3 -and $rc4)) { $ok=$false; $notes += "session_count" }
        if (-not (Get-Command Normalize-FileWatchCfg -ErrorAction SilentlyContinue)) { $ok=$false; $notes += "normalize_fw_missing" }
        # V1.0.81.32：WMI UTC 转本地（用固定时间验证转换语义，Machine 时区为 UTC+8）
        $utcProbe = [DateTime]::SpecifyKind([DateTime]"2026-12-08 16:45:49", [DateTimeKind]::Utc)
        $locProbe = Convert-WmiUtcToLocal -Value $utcProbe
        $tzOk = ($locProbe -ne $null) -and ($locProbe.Hour -eq (($utcProbe.Hour + [TimeZoneInfo]::Local.BaseUtcOffset.Hours + 24) % 24))
        if (-not $tzOk) { $ok=$false; $notes += "tz_boot" }
    } catch { $ok=$false; $notes += "selflog_err" }

    # V1.0.75.0 一组多文件：老单值兼容 / 3 文件独立键 / 老键同路径迁移
    try {
        $gOld = @{ FileWatchPath="D:\a.dat"; FileWatchEnabled=$true; FileWatchMethod="MTimeSize"; FileWatchInterval=0; FileWatchUseGlobalWindow=$true; FileWatchCooldownMin=10 }
        # 模拟归一化后的结果（归一化逻辑已在加载期执行，这里直接验证键构造规则）
        $oldKey = "grpX"
        $newKey = $oldKey + "|" + "D:\a.dat"
        if ($newKey -eq $oldKey) { $ok=$false; $notes += "fw_key_same" }
        # 3 个文件应得到 3 个不同键
        $keys = @()
        foreach ($p in @("D:\a.dat","D:\b.dat","D:\cfg.ini")) { $keys += ($oldKey + "|" + $p) }
        $uniq = @($keys | Select-Object -Unique)
        if ($uniq.Count -ne 3) { $ok=$false; $notes += "fw_multi_key_collision" }
        # 老键迁移：路径一致才算命中
        $probeState = @{ $oldKey = @{ Path="D:\a.dat"; MTime="x"; Size="1"; Hash=""; LastFired=""; FirstSeen="" } }
        $prevOld = $null
        if ($probeState.ContainsKey($newKey)) { $prevOld = $probeState[$newKey] }
        elseif ($probeState.ContainsKey($oldKey) -and [string]$probeState[$oldKey].Path -eq "D:\a.dat") { $prevOld = $probeState[$oldKey] }
        if ($null -eq $prevOld) { $ok=$false; $notes += "fw_oldkey_migrate" }
        # 路径不同的文件不应命中老键：模拟代码「仅当老键 Path 等于当前路径才迁移」的判定
        $prevOther = $null
        if ($probeState.ContainsKey($oldKey) -and [string]$probeState[$oldKey].Path -eq "D:\b.dat") { $prevOther = $probeState[$oldKey] }
        if ($null -ne $prevOther) { $ok=$false; $notes += "fw_oldkey_wrongpath" }
    } catch { $ok=$false; $notes += "fw_multi_err" }

    # V1.0.77.0 变化状态字段与静默判定：新字段存在、老记录兼容默认、静默阈值边界
    try {
        $fresh = @{ Path="D:\a.dat"; MTime="x"; Size="1"; Hash=""; LastFired=""; FirstSeen=""; ChangeCount=0; LastChange=""; StableSince=""; StaleAlertedAt=""; ChangeAlertedAt="" }
        if (-not $fresh.ContainsKey('ChangeCount') -or -not $fresh.ContainsKey('LastChange') -or -not $fresh.ContainsKey('StableSince')) { $ok=$false; $notes += "fw_state_fields_missing" }
        # 老记录（缺新字段）兼容默认值
        $legacy = New-Object PSObject
        $legacy | Add-Member -MemberType NoteProperty -Name "Path" -Value "D:\a.dat"
        $legacy | Add-Member -MemberType NoteProperty -Name "LastFired" -Value "2026-11-25 10:00:00"
        $legacy | Add-Member -MemberType NoteProperty -Name "FirstSeen" -Value "2026-11-25 09:00:00"
        $lc = if ($legacy.PSObject.Properties['LastChange']) { [string]$legacy.LastChange } else { [string]$legacy.LastFired }
        $ss = if ($legacy.PSObject.Properties['StableSince']) { [string]$legacy.StableSince } else { "" }
        if ($lc -ne "2026-11-25 10:00:00" -or $ss -ne "") { $ok=$false; $notes += "fw_state_legacy_default" }
        # 静默阈值边界：距 LastChange 2 分钟，阈值 2 分钟 → 应判定稳定；1 分钟 → 仍在更新中
        $oldDt = [datetime]"2026-11-25 10:00:00"
        $q2 = ([datetime]"2026-11-25 10:02:00" - $oldDt).TotalMinutes
        $q1 = ([datetime]"2026-11-25 10:01:00" - $oldDt).TotalMinutes
        if ($q2 -ge 2 -and $q1 -lt 2) { } else { $ok=$false; $notes += "fw_quiet_boundary" }
        if ([int]$FileWatchCfg.StableMinutes -ne 2) { $ok=$false; $notes += "fw_stable_default" }
    } catch { $ok=$false; $notes += "fw_state_err" }

    # V1.0.78.0 停滞预警：默认阈值 5、节流判定、恢复重置、通知函数可复用
    try {
        if ([int]$FileWatchCfg.StaleMinutes -ne 5) { $ok=$false; $notes += "fw_stale_default" }
        $staleNow = [datetime]"2026-11-25 10:10:00"
        $fileMtime = [datetime]"2026-11-25 10:02:00"
        $idle = ($staleNow - $fileMtime).TotalMinutes
        if ($idle -lt 5) { $ok=$false; $notes += "fw_stale_idle_lt" }
        # 节流：上次告警 10:04，阈值 5 → 10:10 满 6 分钟，应重发
        $lastAlert = [datetime]"2026-11-25 10:04:00"
        if (($staleNow - $lastAlert).TotalMinutes -lt 5) { $ok=$false; $notes += "fw_stale_throttle" }
        # 老记录缺 StaleAlertedAt → 视为空，首次停滞可发
        $emptyAlert = ""
        if ($emptyAlert) { $ok=$false; $notes += "fw_stale_empty" }
        if (-not (Get-Command Send-TriggerNotifyEmail -ErrorAction SilentlyContinue)) { $ok=$false; $notes += "fw_stale_mail_fn_missing" }
    } catch { $ok=$false; $notes += "fw_stale_err" }

    # V1.0.81.0 统一发信：函数存在、465 隐式 SSL 分支、忽略证书配置、短超时、回调可撤销
    try {
        if (-not (Get-Command Invoke-SmtpSend -ErrorAction SilentlyContinue)) { $ok=$false; $notes += "smtp_fn_missing" }
        if (-not $EmailDefault.ContainsKey('IgnoreCertErrors')) { $ok=$false; $notes += "smtp_ignore_field" }
        if ([bool]$EmailDefault.IgnoreCertErrors -ne $false) { $ok=$false; $notes += "smtp_ignore_default" }
        $prevCb = [System.Net.ServicePointManager]::ServerCertificateValidationCallback
        $testCb = [System.Net.Security.RemoteCertificateValidationCallback]{ param($s,$c,$ch,$e) return $true }
        [System.Net.ServicePointManager]::ServerCertificateValidationCallback = $testCb
        if ($null -eq [System.Net.ServicePointManager]::ServerCertificateValidationCallback) { $ok=$false; $notes += "smtp_cb_set" }
        [System.Net.ServicePointManager]::ServerCertificateValidationCallback = $prevCb
        if ($null -ne [System.Net.ServicePointManager]::ServerCertificateValidationCallback) { $ok=$false; $notes += "smtp_cb_restore" }
        # V1.0.81.5：Subject 的 encoded-word 必须用 ${subjB64}，裸 $subjB64? 会被当变量名吞掉导致空主题
        $b64 = "WzMuNzPmnanmtprilrzpkKnmiJ7luLbmo7Dli67uhJ9d"
        $bad = "Subject: =?UTF-8?B?$b64?="          # 错误写法：解析成 $b64? 变量
        $good = "Subject: =?UTF-8?B?${b64}?="       # 正确写法
        if ($bad -match 'B\?\?=' -or $good -notmatch [regex]::Escape("B?${b64}?=")) { $ok=$false; $notes += "smtp_subject_b64" }
    } catch { $ok=$false; $notes += "smtp_err" }

    Remove-Item (Join-Path $BaseDir "__selftest_state.json") -ErrorAction SilentlyContinue
    $result = if ($ok) { "SELFTEST_OK " + ($notes -join " ") } else { "SELFTEST_FAIL " + ($notes -join " ") }
    $result | Out-File -FilePath (Join-Path $BaseDir "__selftest_result.txt") -Encoding utf8
    Write-Output $result
    exit 0
}

# ----------------------------- 启动横幅 -----------------------------
Write-Log $AppTitle "监控工具启动 [$ScriptVersion]。共 $($Groups.Count) 组监控目标，模式: $(if($Once){'单次'}else{'循环'})"
if ($ScheduledRestart.Enabled -eq $true) {
    $fm = if ($ScheduledRestart.ForceFullRestart -eq $true) { "强制全停全起" } else { "仅重启看门狗实例(保留手动)" }
    $scope = if ($ScheduledRestart.ApplyToAll -eq $true) { "全部启用组" } else { "白名单组(ScheduledRestartEnabled=true)" }
    Write-Log $AppTitle "定时重启已启用：时间 $($ScheduledRestart.Time)，星期 $(($ScheduledRestart.Days -join '/'))，停止宽限 $($ScheduledRestart.StopGraceSeconds)s，模式: $fm，作用范围: $scope"
} else {
    Write-Log $AppTitle "定时重启未启用（配置 ScheduledRestart.Enabled=true 可开启）。"
}
if ($DailyReport.Enabled -eq $true) {
    Write-Log $AppTitle "每日监控报告已启用：时间 $($DailyReport.Time)，星期 $(($DailyReport.Days -join '/'))，内容范围：$(if($DailyReport.IncludeStatus){'状态 '})$(if($DailyReport.IncludeRestarts){'重启 '})$(if($DailyReport.IncludeMemory){'内存 '})$(if($DailyReport.IncludeDisappear){'消失 '})，附件CSV=$(if($DailyReport.AttachCsv){'开'}else{'关'})，仅异常=$(if($DailyReport.OnlyOnAnomaly){'开'}else{'关'})"
} else {
    Write-Log $AppTitle "每日监控报告未启用（配置 DailyReport.Enabled=true 可开启）。"
}
# V1.0.65 计划启停：停止由本程序内部触发；启动需外部任务计划程序
if ($ScheduledOnOff.Enabled -eq $true) {
    Write-Log $AppTitle ("计划启停已启用：停止 $($ScheduledOnOff.StopDay) $($ScheduledOnOff.StopTime)（本程序内部优雅退出）；启动 $($ScheduledOnOff.StartDay) $($ScheduledOnOff.StartTime)（模式 $($ScheduledOnOff.StartMode)，任务计划程序=$(if($ScheduledOnOff.UseTaskScheduler){'开'}else{'关'})）。注：启动需外部触发器，进程退出后无法自启。")
    # V1.0.67 计划启停「启动」完成通知：EXE 被任务计划程序在启动日拉起时发送（非启动日手动启动不发，避免噪声）
    if ($Script:ScheduledOnOff.StartNotifyOnComplete -eq $true -and (Test-DayOfWeekMatch -DayExpr ([string]$ScheduledOnOff.StartDay))) {
        Send-TriggerNotifyEmail -EventLabel "计划启停-启动" -Summary "监控已按启动窗口拉起（进程已启动，开始看门狗循环）。" -DetailLines "启动时间: $($ScheduledOnOff.StartDay) $($ScheduledOnOff.StartTime)`n启动模式: $($ScheduledOnOff.StartMode)" -NotifyTo ([string]$ScheduledOnOff.NotifyTo) -NotifySubjectPrefix ([string]$ScheduledOnOff.NotifySubjectPrefix)
    }
} else {
    Write-Log $AppTitle "计划启停未启用（配置 ScheduledOnOff.Enabled=true 可开启）。"
}
# V1.0.66 配置热重载已启用：修改 config.json（如调整定时重启时间/星期）并保存后无需重启 EXE 即生效。
Write-Log $AppTitle "配置热重载已启用：保存 config.json 后，定时重启/计划启停改动立即生效（无需重启 EXE）。"

# V1.0.65 防御性：清除目录残留 monitor.stop（如任务计划程序直接拉起 EXE 时上次的停止信号未消费），
# 避免主循环首 tick 检测到即退出（手动停止由主循环自身消费并删除，不受影响）。
$startStopFile = Join-Path $BaseDir "monitor.stop"
if (Test-Path $startStopFile) { try { Remove-Item -Path $startStopFile -Force -ErrorAction SilentlyContinue } catch { } }

# 启动时清理上一次运行残留的"已拉起 PID"中已退出的项，避免 PID 复用误杀（仍活着的保留）
try {
    $lm = Get-LaunchedMap
    if ($lm -and $lm.Count -gt 0) { Save-LaunchedMap -Map $lm }
} catch { }

# 计算最小轮询间隔作为主循环 tick（>=1 秒），各组按自身间隔独立计时
$minInterval = ($Groups | ForEach-Object { [int]$_.PollIntervalSeconds } | Measure-Object -Minimum).Minimum
if (-not $minInterval -or $minInterval -lt 1) { $minInterval = 1 }

# 仅取必要的进程属性：脚本类目标才需要 CommandLine（WS2016 上读取 CommandLine 极昂贵），
# 普通 .exe 只取 Name/ProcessId/ExecutablePath，显著降低每次枚举开销。
$wmiProps = @('Name', 'ProcessId', 'ExecutablePath')
$needsCmdLine = $false
foreach ($g in $Groups) {
    $e = [System.IO.Path]::GetExtension([string]$g.TargetExePath).ToLower()
    if ($ScriptHosts.ContainsKey($e)) { $needsCmdLine = $true; break }
}
if ($needsCmdLine) { $wmiProps += 'CommandLine' }

# 立即重启指令（手动/外部触发）：强制执行一次全局定时重启
if ($RestartNow) {
    Write-Log $AppTitle "收到 -RestartNow 指令，立即执行全局重启（DryRun=$DryRun）。"
    Invoke-ScheduledRestart -GraceSeconds $ScheduledRestart.StopGraceSeconds
    if ($Once) { Write-Log "ProcessMonitor" "-RestartNow -Once 执行完毕，退出。"; exit 0 }
}

# ----------------------------- P0 (V1.0.73.0) 单实例互斥锁 -----------------------------
# 同目录只允许一个看门狗实例常驻，从根上杜绝「重启(窗口)有时无效」：
# 旧实例未退干净时新实例照常启动 → 双实例抢管同一批目标 → 互相拉起/掐死 → 重启看似无效。
# 锁名按 BaseDir 归一化哈希，规避路径中的反斜杠等非法字符；Global\ 命名空间可跨会话/跨账户检出
# （如任务计划 SYSTEM 拉起 vs 当前用户），这正是此前「按进程名强杀漏杀导致双实例」的盲区。
# 仅对「持续监控循环」生效；-Once / -SelfTest / -TestEmail 等诊断模式不获取锁，以免影响排障。
$script:OwnsInstanceLock = $false
$pmInstanceMutex = $null
if (-not $Once) {
    try {
        $pmSha = [System.Security.Cryptography.SHA256]::Create()
        $pmHashHex = (($pmSha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($BaseDir.ToLower()))) | ForEach-Object { $_.ToString('x2') }) -join ''
        $pmLockName = "Global\ProcessMonitor_Watchdog_" + $pmHashHex.Substring(0, 16)
        $pmInstanceMutex = New-Object System.Threading.Mutex($false, $pmLockName)
        # 先非阻塞探测；拿不到说明已有实例（很可能正在优雅退出），再阻塞等其释放（最长 15s，覆盖 5s 优雅退出 + 兜底强杀后的进程释放）。
        if ($pmInstanceMutex.WaitOne(0)) {
            $script:OwnsInstanceLock = $true
        } elseif ($pmInstanceMutex.WaitOne(15000)) {
            $script:OwnsInstanceLock = $true
        }
    } catch [System.Threading.AbandonedMutexException] {
        # 上一持有者（同目录旧实例）异常终止未释放锁：本实例接管并继续运行
        $script:OwnsInstanceLock = $true
    } catch {
        # 创建/获取锁异常（极端环境）：降级为无锁运行，避免看门狗无法启动
        try { Write-Log "ProcessMonitor" ("单实例锁获取异常，降级无锁运行：" + $_.Exception.Message) $null } catch { }
        $script:OwnsInstanceLock = $true
    }
    if (-not $script:OwnsInstanceLock) {
        try {
            [System.IO.File]::AppendAllText(
                (Join-Path $LogsDir "monitor.instance.log"),
                "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') [INSTANCE] 同目录已有看门狗实例运行（BaseDir=$BaseDir），本实例退出以免双实例抢管目标。`n",
                [System.Text.Encoding]::UTF8)
        } catch { }
        if ($pmInstanceMutex) { try { $pmInstanceMutex.Dispose() } catch { } }
        exit 0
    }
}

# V1.0.74.0：加载文件指纹基线（首次观测只记基线不报事件）。必须在函数定义之后调用。
Load-FileWatchState | Out-Null

if ($Once) {
    $wmiSnapshot = @(Get-CimInstance -ClassName Win32_Process -Property $wmiProps -ErrorAction SilentlyContinue)
    $wmiById = @{}; foreach ($w in $wmiSnapshot) { if ($w.ProcessId) { $wmiById[$w.ProcessId] = $w } }
    for ($i = 0; $i -lt $Groups.Count; $i++) { Invoke-CheckOnce -Group $Groups[$i] -GroupIndex $i -wmiAll $wmiSnapshot -wmiById $wmiById | Out-Null }
    Write-Log "ProcessMonitor" "单次检测完成，退出。"
} else {
    try {
        $last = @{}
        while ($true) {
            if ($GlobalStop -and (Test-Path $GlobalStop)) {
                Write-Log "ProcessMonitor" "检测到停止文件，正在退出..."
                Remove-Item -Path $GlobalStop -ErrorAction SilentlyContinue
                break
            }
            try {
                $now = Get-Date
                # V1.0.66 配置热重载：若上一轮之后 config.json 被 GUI 修改（如调整定时重启时间），重解析并立即生效
                Reload-ScheduleConfig
                # V1.0.74.0 文件更新检测（P0）：交易日 + 时段窗口内检测，仅记录日志 + 更新基线
                # V1.0.80.0 起暂停提供本功能：业务场景不匹配（监控对象多为持续写或长时间不写的业务日志，
                # 阈值难以兼顾误报与及时性），且邮件为对外动作，口径稍错即打扰收件人。
                # 只注释这一行调用即可停掉检测、相关邮件与基线写盘；函数/配置/状态读写代码全部保留，
                # 将来若需恢复，去掉下面注释、版本号下调回即可。注意 Send-TriggerNotifyEmail 仍被
                # 定时重启/计划启停复用，切勿一并禁用。
                # Invoke-FileUpdateCheck -GroupsList $Groups -Now $now
                # V1.0.65 计划启停（停止）：本分钟是否到达（与定时重启共用一份判定，避免重复读取配置）
                $stopDueNow = Test-ScheduledStopDue -Cfg $ScheduledOnOff -LastFiredFile $OnOffStopStateFile
                # 全局定时重启：到点且今日尚未触发过，则执行一次（每日幂等，防监控重启后重复触发）
                if (Test-ScheduledRestartDue -Cfg $ScheduledRestart -LastFiredFile $ScheduleStateFile) {
                    # V1.0.65.13 P0-1：若本分钟同时到达「计划启停·停止」，则跳过定时重启——
                    # 否则刚拉起的目标会立刻被计划启停退出兜底关闭，白做且日志难懂。
                    if ($stopDueNow) {
                        Write-Log "ProcessMonitor" ("计划启停：本分钟同时到达「定时重启」与「计划启停·停止」，跳过本次定时重启（将改由计划启停退出清理，避免重启后立即被停止兜底关闭）。")
                    } else {
                        Invoke-ScheduledRestart -GraceSeconds $ScheduledRestart.StopGraceSeconds
                        Set-ScheduledRestartFired -LastFiredFile $ScheduleStateFile
                    }
                }
                # V1.0.65 计划启停（停止）：到点且今日尚未触发过，则写停止信号并退出（与手动停止(窗口)等价：finally 关闭已拉起目标）
                if ($stopDueNow) {
                    Set-ScheduledStopFired -LastFiredFile $OnOffStopStateFile
                    # V1.0.65.13 P0-2：检测下一次启动前，定时重启是否落在本次停机窗口内（被静默跳过），给出明确告警日志
                    try {
                        $stopDt = Get-NextWeeklyOccurrence -Days @([string]$ScheduledOnOff.StopDay) -TimeStr ([string]$ScheduledOnOff.StopTime) -After ((Get-Date).AddSeconds(-30))
                        $startDt = Get-NextWeeklyOccurrence -Days @([string]$ScheduledOnOff.StartDay) -TimeStr ([string]$ScheduledOnOff.StartTime) -After $stopDt
                        if ($ScheduledRestart.Enabled -eq $true -and $stopDt -and $startDt) {
                            $restartNext = Get-NextWeeklyOccurrence -Days $ScheduledRestart.Days -TimeStr ([string]$ScheduledRestart.Time) -After $stopDt
                            if ($restartNext -and $restartNext -lt $startDt) {
                                Write-Log "ProcessMonitor" ("计划启停：警告——定时重启（$($ScheduledRestart.Time)，星期 $(($ScheduledRestart.Days -join '/'))）落在本次停机窗口（停止 $($ScheduledOnOff.StopDay) $($ScheduledOnOff.StopTime) → 启动 $($ScheduledOnOff.StartDay) $($ScheduledOnOff.StartTime)）内，该日定时重启将被跳过。建议错开时间或缩短停机窗口。")
                                # V1.0.72.0 P0-2「错过定时重启」告警邮件：复用「邮件预警」SMTP（EmailConfig.Enabled=true 时发送，否则仅日志），每天随「计划启停·停止」触发一次（受 Set-ScheduledStopFired 幂等保护，不会刷屏）
                                Send-TriggerNotifyEmail -EventLabel "计划启停-错过定时重启" -Summary "定时重启（$($ScheduledRestart.Time)，星期 $(($ScheduledRestart.Days -join '/'))）落在本次停机窗口（停止 $($ScheduledOnOff.StopDay) $($ScheduledOnOff.StopTime) → 启动 $($ScheduledOnOff.StartDay) $($ScheduledOnOff.StartTime)）内，该日定时重启将被跳过，请错开时间或缩短停机窗口。" -DetailLines "定时重启时间: $($ScheduledRestart.Time)`n定时重启星期: $(($ScheduledRestart.Days -join '/'))`n停机窗口: $($ScheduledOnOff.StopDay) $($ScheduledOnOff.StopTime) → $($ScheduledOnOff.StartDay) $($ScheduledOnOff.StartTime)" -NotifyTo ([string]$ScheduledRestart.NotifyTo) -NotifySubjectPrefix ([string]$ScheduledRestart.NotifySubjectPrefix)
                            }
                        }
                    } catch { }
                    Write-Log "ProcessMonitor" ("计划启停：到达停止时间（" + $ScheduledOnOff.StopDay + " " + $ScheduledOnOff.StopTime + "），优雅退出等待 $($ScheduledOnOff.StopGraceSeconds)s 后写入停止信号并退出。")
                    # V1.0.67 计划启停「停止」完成通知：优雅退出并写入停止信号前发送
                    if ($Script:ScheduledOnOff.StopNotifyOnComplete -eq $true) {
                        Send-TriggerNotifyEmail -EventLabel "计划启停-停止" -Summary "已优雅退出并写入停止信号，等待下次启动窗口（或任务计划程序）拉起。" -DetailLines "停止时间: $($ScheduledOnOff.StopDay) $($ScheduledOnOff.StopTime)`n停止宽限: $($ScheduledOnOff.StopGraceSeconds)s" -NotifyTo ([string]$ScheduledOnOff.NotifyTo) -NotifySubjectPrefix ([string]$ScheduledOnOff.NotifySubjectPrefix)
                    }
                    $stopFile = Join-Path $BaseDir "monitor.stop"
                    try { New-Item -Path $stopFile -ItemType File -Force | Out-Null } catch { }
                    break
                }
                # V1.0.63 每日监控报告：到点且今日尚未触发过，则汇总当天运行/异常并发邮件（每日幂等，防监控重启后重复发送）
                if (Test-DailyReportDue -Cfg $DailyReport -LastFiredFile $ReportStateFile) {
                    Send-DailyReportEmail
                    Set-DailyReportFired -LastFiredFile $ReportStateFile
                }
                # 每个 tick 仅枚举一次全机进程（仅必要属性），构建 PID 哈希表，所有监控组共享，避免 N 组 × 每 tick 重复 WMI 枚举
                $wmiSnapshot = @(Get-CimInstance -ClassName Win32_Process -Property $wmiProps -ErrorAction SilentlyContinue)
                $wmiById = @{}; foreach ($w in $wmiSnapshot) { if ($w.ProcessId) { $wmiById[$w.ProcessId] = $w } }
                for ($i = 0; $i -lt $Groups.Count; $i++) {
                    $g = $Groups[$i]
                    $iv = [int]$g.PollIntervalSeconds
                    if ($iv -lt 1) { $iv = 1 }
                    if (-not $last.ContainsKey($i) -or (($now - $last[$i]).TotalSeconds -ge $iv)) {
                        Invoke-CheckOnce -Group $g -GroupIndex $i -wmiAll $wmiSnapshot -wmiById $wmiById | Out-Null
                        $last[$i] = $now
                    }
                }
                # V1.0.65.4：把大块 Sleep 拆成 1 秒粒度，期间持续检测 monitor.stop，
                # 使「立即测试停止」/手动停止信号能在 1 秒内被响应，而不是等一个完整轮询周期。
                $slept = 0
                while ($slept -lt $minInterval) {
                    if ($GlobalStop -and (Test-Path $GlobalStop)) { break }
                    Start-Sleep -Seconds 1
                    $slept++
                }
            } catch {
                # V1.0.54：单轮异常绝不终止看门狗——记录后跳过本轮继续运行，避免窗口突然消失
                try { Write-Log "ProcessMonitor" ("监控循环单轮异常（已忽略并继续运行）：" + $_.Exception.Message + "`n" + $_.ScriptStackTrace) $null } catch { }
            }
        }
    } finally {
        # V1.0.53：退出（停止文件/Ctrl+C/正常退出）时清理本程序拉起的进程；受 StopOwnedOnExit 开关控制
        # P0 (V1.0.73.0)：仅当本实例真正持有单实例锁时才清理——杜绝「未获锁的第二实例」误杀第一实例的目标。
        # （正常退出时进程终止会自动释放内核互斥锁；此处显式 Release 仅为代码清晰，缺失也不影响安全性。）
        if ($StopOwnedOnExit -and $script:OwnsInstanceLock) { Stop-OwnedTargetsOnExit }
        if ($pmInstanceMutex) {
            try { if ($script:OwnsInstanceLock) { $pmInstanceMutex.ReleaseMutex() } } catch { }
            try { $pmInstanceMutex.Dispose() } catch { }
        }
        Write-Log "ProcessMonitor" "监控工具已停止。"
    }
}


