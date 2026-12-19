<#
    generate-icon.ps1 - 从 assets/logo.png 生成 assets/icon.ico（多尺寸 16~256）

    方案 B：六段伞形红白交替（Umbrella 风格）应用标识。
    实际绘制与多尺寸 ICO 封装由同目录 build_icon.py（Pillow）完成；
    本脚本负责定位 Python 并调用它（保证"一条命令重出图标"的工作流不变）。

    用法:
        powershell -ExecutionPolicy Bypass -File generate-icon.ps1

    产物:
        assets/logo.png  - 512x512 透明底主图（GUI 窗口左上角 PictureBox 头像）
        assets/icon.ico  - 多尺寸 PNG 内嵌 ICO（ps2exe -IconFile 编译进 EXE，
                          决定资源管理器 / 任务栏 / 标题栏图标）
#>
[CmdletBinding()]
param()
$ErrorActionPreference = "Stop"
$here = Split-Path $MyInvocation.MyCommand.Path -Parent

# 定位 Python：优先 WorkBuddy 托管解释器，其次 PATH 上的 python / py
$py = $null
$candidates = @(
    "C:\Users\slon\.workbuddy\binaries\python\versions\3.13.12\python.exe",
    (Join-Path $env:USERPROFILE ".workbuddy\binaries\python\versions\3.13.12\python.exe")
)
foreach ($c in $candidates) {
    if ($c -and (Test-Path -LiteralPath $c)) { $py = $c; break }
}
if (-not $py) {
    $cmd = Get-Command python -ErrorAction SilentlyContinue
    if ($cmd) { $py = $cmd.Source }
}
if (-not $py) {
    $cmd = Get-Command py -ErrorAction SilentlyContinue
    if ($cmd) { $py = $cmd.Source }
}
if (-not $py) { throw "未找到可用的 Python（需已安装 Pillow），无法生成图标。" }

if (-not (Test-Path -LiteralPath (Join-Path $here "assets/logo.png"))) {
    throw "找不到 assets/logo.png（主图），无法生成 ICO。"
}

& $py (Join-Path $here "build_icon.py")
if ($LASTEXITCODE -ne 0) { throw "build_icon.py 执行失败（退出码 $LASTEXITCODE）。" }

Write-Host "图标已生成: assets/logo.png + assets/icon.ico"
