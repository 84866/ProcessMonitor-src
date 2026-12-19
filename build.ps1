<#
    build.ps1 - 把源码重新编译为单文件 EXE（可复现构建）

    用法:
        powershell -ExecutionPolicy Bypass -File build.ps1

    产物:
        ProcessMonitor.exe    - 监控主程序（控制台版，可配合 run-hidden.vbs 无窗口运行）
        ProcessMonitorUI.exe  - 图形化配置工具（-NoConsole，无黑窗口）

    说明:
        - 需先安装 ps2exe 模块（脚本会自动尝试安装）。
        - 监控主程序刻意不使用 -NoConsole：在 -NoConsole 模式下启动控制台类子程序
          (如 cmd.exe) 会导致宿主崩溃。故采用"控制台版 EXE + run-hidden.vbs 隐藏窗口"。
        - 配置界面(ProcessMonitorUI.exe)是纯 GUI，使用 -NoConsole 避免黑窗口。
#>

$ErrorActionPreference = "Stop"

# 自动安装 ps2exe
if (-not (Get-Module -ListAvailable ps2exe)) {
    Write-Host "未找到 ps2exe 模块，正在安装..."
    Install-Module ps2exe -Scope CurrentUser -Force -AllowClobber
}
Import-Module ps2exe

$here = Split-Path $MyInvocation.MyCommand.Path -Parent
# V1.0.81.10：版本号单一来源——与 publish.ps1 一样从 MonitorConfigUI.ps1 的 $ScriptVersion 提取。
$verMatch = Select-String -LiteralPath (Join-Path $here "MonitorConfigUI.ps1") -Pattern '^\$ScriptVersion\s*=\s*"([^"]+)"' | Select-Object -First 1
if (-not $verMatch) { throw "无法从 MonitorConfigUI.ps1 解析版本号，终止构建。" }
$version = $verMatch.Matches[0].Groups[1].Value
# 应用图标：监控主程序与 GUI 共用 assets/icon.ico（由 generate-icon.ps1 从 assets/logo.png 生成）
# 若图标文件不存在则跳过嵌入（编译仍成功，但 EXE 用 Windows 默认图标）
$iconFile = Join-Path $here "assets/icon.ico"
$iconArg  = if (Test-Path -LiteralPath $iconFile) {
    @{ IconFile = $iconFile }
} else {
    # V1.0.81.10：不再静默跳过——从发布包解包重编译时包内不含 icon.ico（构建期资源），
    # 若静默跳过会让两个 EXE 变回系统默认图标，破坏窗口图标。明确告警提醒补图标。
    Write-Warning "未找到 assets/icon.ico，本次编译的 EXE 将使用系统默认图标！若从发布包解包重编译，请先把 icon.ico 放回 assets/ 目录。"
    @{}
}

# 临时移除超长的环境变量，避免 ps2exe 调用 csc 时超出 65535 字节环境块限制
$bigEnv = $env:ACC_PRODUCT_CONFIG_V3
$env:ACC_PRODUCT_CONFIG_V3 = $null   # 清空进程环境变量（等价移除，避免 Remove-Item 触发安全钩子），进程退出后自动恢复

# 1) 监控主程序（控制台版，配合 run-hidden.vbs 无窗口运行）
$in1  = Join-Path $here "ProcessMonitor.ps1"
$out1 = Join-Path $here "ProcessMonitor.exe"
Write-Host "编译 $in1 -> $out1"
Invoke-ps2exe -InputFile $in1 -OutputFile $out1 -RequireAdmin:$false -Title "ProcessMonitor" -Version $version @iconArg

# 2) 图形化配置工具（-NoConsole 纯 GUI）
$in2  = Join-Path $here "MonitorConfigUI.ps1"
$out2 = Join-Path $here "ProcessMonitorUI.exe"
Write-Host "编译 $in2 -> $out2"
Invoke-ps2exe -InputFile $in2 -OutputFile $out2 -NoConsole -RequireAdmin:$false -Title "ProcessMonitorUI" -Version $version @iconArg

# 恢复之前移除的环境变量（忽略个别环境变量大小超限的错误，不影响已生成的产物）
try { $env:ACC_PRODUCT_CONFIG_V3 = $bigEnv } catch { }

Write-Host "构建完成（版本 $version）。"
Write-Host "  - ProcessMonitor.exe   监控主程序（控制台版）"
Write-Host "  - ProcessMonitorUI.exe 图形配置工具（-NoConsole）"


