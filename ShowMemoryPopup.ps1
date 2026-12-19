# ProcessMonitor 内存超限弹窗辅助进程
# 由 Show-MemoryPopup 启动，独立运行，崩溃不影响监控主进程。
param(
    [Parameter(Mandatory=$true)]
    [string]$StateFile
)
$ErrorActionPreference = 'Stop'

function Get-BaseDir {
    try {
        $dir = [string](Split-Path $PSCommandPath -Parent)
        if ($dir) { return $dir }
    } catch { }
    try {
        $dir = [string]$PSScriptRoot
        if ($dir) { return $dir }
    } catch { }
    try {
        $dir = [string](Get-Location)
        if ($dir) { return $dir }
    } catch { }
    return "."
}

$baseDir = $null
$logsDir = $null
try {
    if (-not (Test-Path -LiteralPath $StateFile)) { exit 1 }
    $s = Get-Content -LiteralPath $StateFile -Raw | ConvertFrom-Json
    Remove-Item -LiteralPath $StateFile -Force -ErrorAction SilentlyContinue

    $baseDir = [string]$s.baseDir
    if (-not $baseDir) { $baseDir = Get-BaseDir }
    $logsDir = [string]$s.logsDir
    if (-not $logsDir -and $baseDir) { $logsDir = Join-Path $baseDir "logs" }
    if (-not $logsDir) { $logsDir = Join-Path (Get-BaseDir) "logs" }
    if (-not (Test-Path $logsDir -ErrorAction SilentlyContinue)) { New-Item -Path $logsDir -ItemType Directory -Force | Out-Null }
    [System.IO.File]::AppendAllText((Join-Path $logsDir "monitor.popup.log"), "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') [POPUP-START] state loaded; baseDir=$baseDir`n", [System.Text.Encoding]::UTF8) | Out-Null

    Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop
    Add-Type -AssemblyName System.Drawing -ErrorAction Stop
    [System.Windows.Forms.Application]::EnableVisualStyles() | Out-Null

    $timeout = [int]$s.timeout; if ($timeout -lt 1) { $timeout = 10 }
    $topMost = [bool]$s.topMost
    $title   = [string]$s.title
    $target  = [string]$s.target
    $memMB   = [double]$s.memMB
    $limitMB = [double]$s.limitMB
    $streak  = [int]$s.streak
    $actionDesc = [string]$s.actionDesc
    if (-not $logsDir) { $logsDir = Join-Path (Get-BaseDir) "logs" }
    $logFile = [string]$s.logFile

    $closed = $false
    $form = New-Object System.Windows.Forms.Form
    $form.Text = "ProcessMonitor 内存超限提醒"
    $form.Size = New-Object System.Drawing.Size(460, 250)
    $form.StartPosition = "CenterScreen"
    $form.FormBorderStyle = "FixedDialog"
    $form.MaximizeBox = $false; $form.MinimizeBox = $false
    $form.TopMost = $topMost

    $lbl = New-Object System.Windows.Forms.Label
    $lbl.Location = New-Object System.Drawing.Point(14,14)
    $lbl.Size = New-Object System.Drawing.Size(428, 96)
    $lbl.AutoSize = $false
    $lbl.Text = ("监控组: " + $title + "`n目标程序: " + $target + "`n当前占用: " + $memMB.ToString("0.0") + " MB（上限 " + $limitMB.ToString("0.0") + " MB，已连续 " + $streak + " 次检测超限）`n已执行动作: " + $actionDesc)
    $form.Controls.Add($lbl)

    $pb = New-Object System.Windows.Forms.ProgressBar
    $pb.Location = New-Object System.Drawing.Point(14,116)
    $pb.Size = New-Object System.Drawing.Size(428,16)
    $pb.Minimum=0; $pb.Maximum=$timeout; $pb.Value=$timeout
    $form.Controls.Add($pb)

    $lblCount = New-Object System.Windows.Forms.Label
    $lblCount.Location = New-Object System.Drawing.Point(14,138)
    $lblCount.Size = New-Object System.Drawing.Size(220,20)
    $lblCount.Text = ($timeout.ToString() + " 秒后自动关闭")
    $form.Controls.Add($lblCount)

    $btnClose = New-Object System.Windows.Forms.Button
    $btnClose.Text="立即关闭"; $btnClose.Location=New-Object System.Drawing.Point(252,170); $btnClose.Size=New-Object System.Drawing.Size(88,26)
    $btnClose.Add_Click({ try { if (-not $closed) { $closed=$true; try { $timer.Stop() } catch {} } } catch {}; try { $form.Close() } catch {} })
    $form.Controls.Add($btnClose)

    $btnLog = New-Object System.Windows.Forms.Button
    $btnLog.Text="打开日志"; $btnLog.Location=New-Object System.Drawing.Point(346,170); $btnLog.Size=New-Object System.Drawing.Size(88,26)
    $btnLog.Add_Click({
        try {
            $dir = if ($logFile -and (Test-Path $logFile)) { Split-Path $logFile -Parent } else { $logsDir }
            if ($dir -and (Test-Path $dir)) { Start-Process "explorer.exe" -ArgumentList $dir }
        } catch {}
    })
    $form.Controls.Add($btnLog)

    $timer = New-Object System.Windows.Forms.Timer
    $timer.Interval = 1000
    $remaining = $timeout
    $timer.Add_Tick({
        try {
            if ($closed -or $form.IsDisposed -or $timer.IsDisposed) { try { $timer.Stop() } catch {}; return }
            $remaining--
            if ($remaining -le 0) { try { $timer.Stop() } catch {}; try { if (-not $closed) { $closed=$true; $form.Close() } } catch {} }
            else { $pb.Value = $remaining; $lblCount.Text = ($remaining.ToString() + " 秒后自动关闭") }
        } catch { try { $timer.Stop() } catch {} }
    })
    $form.Add_Shown({ try { $timer.Start() } catch {} })
    [void]$form.ShowDialog()
    try { $timer.Stop() } catch {}
} catch {
    try {
        $cd = if ($logsDir) { $logsDir } else { if ($baseDir) { Join-Path $baseDir 'logs' } else { 'logs' } }
        if (-not (Test-Path $cd)) { New-Item -Path $cd -ItemType Directory -Force | Out-Null }
        $p = Join-Path $cd 'monitor.crash.log'
        $msg = "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') [POPUP-PROCESS-CRASH] $($_.Exception.GetType().FullName): $($_.Exception.Message)`n$($_.ScriptStackTrace)`n"
        [System.IO.File]::AppendAllText($p, $msg, [System.Text.Encoding]::UTF8)
    } catch { }
}
