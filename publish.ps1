<#
    publish.ps1 - ProcessMonitor 一键发布流水线（V1.0.49）

    用法:
        powershell -ExecutionPolicy Bypass -File publish.ps1                 # 完整发布：编译 -> 双EXE自检 -> 校验和 -> 打ZIP
        powershell -ExecutionPolicy Bypass -File publish.ps1 -SkipBuild      # 跳过编译（复用已有 EXE，只做自检+校验和+打包）
        powershell -ExecutionPolicy Bypass -File publish.ps1 -SkipSelfTest   # 跳过自检

    产物（当前目录）:
        ProcessMonitor.exe / ProcessMonitorUI.exe   - 编译产物（版本号取自 MonitorConfigUI.ps1 的 $ScriptVersion，单一来源）
        CHECKSUMS.txt                               - 两个 EXE 的 MD5 / SHA256
        ProcessMonitor-Release-<版本>.zip           - 发布包（运行必需 8 项 + 5 个开发源码 .ps1；历史说明/设计文档/config 备份仍不进包）
#>
[CmdletBinding()]
param(
    [switch]$SkipBuild,
    [switch]$SkipSelfTest
)
$ErrorActionPreference = "Stop"
$here = Split-Path $MyInvocation.MyCommand.Path -Parent
Set-Location $here

# ---- 版本号单一来源：从 MonitorConfigUI.ps1 提取 $ScriptVersion ----
$m = Select-String -LiteralPath (Join-Path $here "MonitorConfigUI.ps1") -Pattern '^\$ScriptVersion\s*=\s*"([^"]+)"' | Select-Object -First 1
if (-not $m) { throw "无法从 MonitorConfigUI.ps1 解析版本号，终止发布。" }
$version = $m.Matches[0].Groups[1].Value
Write-Host "=== ProcessMonitor 发布流水线 v$version ==="

# ---- 1) 编译 ----
if (-not $SkipBuild) {
    Write-Host "--- 1/4 编译（build.ps1）---"
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $here "build.ps1")
    if ($LASTEXITCODE -ne 0) { throw "build.ps1 编译失败（exit=$LASTEXITCODE），终止发布。" }
} else {
    Write-Host "--- 1/4 编译（已跳过，-SkipBuild）---"
}
foreach ($exe in @("ProcessMonitor.exe", "ProcessMonitorUI.exe")) {
    if (-not (Test-Path -LiteralPath (Join-Path $here $exe))) { throw "缺少编译产物 $exe，终止发布。" }
}

# ---- 2) 双 EXE 自检 ----
if (-not $SkipSelfTest) {
    Write-Host "--- 2/4 自检 ---"
    & (Join-Path $here "ProcessMonitor.exe") -SelfTest *> (Join-Path $env:TEMP "__pm_mon_selftest.txt")
    if ($LASTEXITCODE -ne 0) { throw "ProcessMonitor.exe -SelfTest 失败（exit=$LASTEXITCODE），终止发布。" }
    Write-Host "  ProcessMonitor.exe -SelfTest OK"
    & (Join-Path $here "ProcessMonitorUI.exe") -SelfTest
    if ($LASTEXITCODE -ne 0) { throw "ProcessMonitorUI.exe -SelfTest 失败（exit=$LASTEXITCODE），终止发布。" }
    Write-Host "  ProcessMonitorUI.exe -SelfTest OK"
} else {
    Write-Host "--- 2/4 自检（已跳过，-SkipSelfTest）---"
}

# ---- 2.5) V1.0.81.10 静态闸门：三类 PowerShell 历史坑的静态扫描（发布前拦截，不靠用户截图发现） ----
Write-Host "--- 2.5/4 静态闸门（三类坑扫描）---"
$gateFiles = @("ProcessMonitor.ps1", "MonitorConfigUI.ps1")
$gateIssues = @()
foreach ($gf in $gateFiles) {
    $gpath = Join-Path $here $gf
    $glines = @(Get-Content -LiteralPath $gpath -Encoding UTF8)
    for ($gi = 0; $gi -lt $glines.Count; $gi++) {
        $gl = $glines[$gi]
        $trim = $gl.TrimStart()
        if ($trim.StartsWith('#')) { continue }
        # 坑1：ConvertTo-Json 未带 -Depth（深度不足会把嵌套对象写成 Hashtable 字符串/null）
        if ($gl -match 'ConvertTo-Json' -and $gl -notmatch '-Depth') { $gateIssues += ("$gf`:$($gi+1) ConvertTo-Json 缺 -Depth") }
        # 坑2：Get-Content -Encoding UTF8 读重定向输出（实际是 GBK，应为 cp936）——只标记可疑组合
        if ($gl -match 'Get-Content' -and $gl -match 'Redirect|RedirectStandardOutput' -and $gl -match 'UTF8') { $gateIssues += ("$gf`:$($gi+1) 重定向输出疑似按 UTF8 读") }
        # 坑3：变量后紧跟 ? 但未用 ${} 界定（RFC2047 拼接被吞）——形如 $var?= 且不是 ${
        # 豁免：SelfTest 里刻意保留的"错误写法"对照样本（用于验证修复），行尾注释会标注。
        if ($gl -match '\$[A-Za-z_][A-Za-z0-9_]*\?=' -and $gl -notmatch '\$\{' -and $gl -notmatch '错误写法') { $gateIssues += ("$gf`:$($gi+1) 变量后紧跟 ?= 疑似被吞，请用 `${var}") }
    }
}
if ($gateIssues.Count -gt 0) {
    Write-Host "  静态闸门发现 $($gateIssues.Count) 处可疑："
    foreach ($gi2 in $gateIssues) { Write-Host "    $gi2" }
    throw "静态闸门未通过，终止发布。"
}
Write-Host "  静态闸门通过（ConvertTo-Json 深度 / 重定向编码 / 变量边界）"

# ---- 3) 校验和 ----
Write-Host "--- 3/4 校验和（CHECKSUMS.txt）---"
$sums = @(
    "ProcessMonitor-Release-$version 校验和",
    "生成时间: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')",
    ""
)
# V1.0.81.10：校验和覆盖全部交付文件（不止 2 个 EXE）——config.json 与 5 个源码被改也能检出。
# CHECKSUMS.txt 自身不校验（避免循环）；子目录文件用相对路径标注。
$sumFiles = @(
    "ProcessMonitor.exe", "ProcessMonitorUI.exe", "run-hidden.vbs", "ShowMemoryPopup.ps1",
    "ProcessMonitor.ps1", "MonitorConfigUI.ps1", "build.ps1", "publish.ps1", "generate-icon.ps1",
    "assets/logo.png", "config/config.json", "config/holidays.json"
)
foreach ($rel in $sumFiles) {
    $f = Join-Path $here $rel
    if (-not (Test-Path -LiteralPath $f)) { throw "校验和文件缺失：$rel，终止发布。" }
    $md5 = (Get-FileHash -LiteralPath $f -Algorithm MD5).Hash
    $sha = (Get-FileHash -LiteralPath $f -Algorithm SHA256).Hash
    $sums += $rel
    $sums += "  MD5    = $md5"
    $sums += "  SHA256 = $sha"
    $sums += ""
}
$sums | Out-File -LiteralPath (Join-Path $here "CHECKSUMS.txt") -Encoding UTF8
Write-Host "  CHECKSUMS.txt 已生成"

# ---- 4) 打 ZIP ----
Write-Host "--- 4/4 打包 ZIP ---"
$staging = Join-Path $env:TEMP ("pm_publish_" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $staging | Out-Null
try {
    # V1.0.81.4 精确白名单：运行必需文件 + 5 个开发源码（按用户要求加回），不再按扩展名宽进。
    # 顶层：2 个 EXE + 后台启动脚本 + 内存弹窗辅助脚本 + 校验清单 + 5 个源码 .ps1。
    # 历史发布说明、设计/诊断文档、config 备份仍不进包。
    $topFiles = @(
        "ProcessMonitor.exe", "ProcessMonitorUI.exe",
        "run-hidden.vbs", "ShowMemoryPopup.ps1",
        "CHECKSUMS.txt",
        "ProcessMonitor.ps1", "MonitorConfigUI.ps1",
        "build.ps1", "publish.ps1", "generate-icon.ps1"
    )
    foreach ($f in $topFiles) {
        $src = Join-Path $here $f
        if (-not (Test-Path -LiteralPath $src)) { throw "发布必需文件缺失：$f，终止发布。" }
        Copy-Item -LiteralPath $src -Destination $staging -Force
    }
    # 子目录精确清单：assets 只留 logo.png（界面 logo，运行时加载）；icon.ico/icon_preview.png 是构建预览，不进包。
    # config 只留 config.json（初始配置）与 holidays.json（交易日判定必需）；备份 .bak 含 SMTP 密码，不进包。
    $subFiles = @(
        @{ Dir = "assets"; Name = "logo.png" },
        @{ Dir = "config"; Name = "config.json" },
        @{ Dir = "config"; Name = "holidays.json" }
    )
    foreach ($item in $subFiles) {
        $src = Join-Path (Join-Path $here $item.Dir) $item.Name
        if (-not (Test-Path -LiteralPath $src)) { throw "发布必需文件缺失：$($item.Dir)/$($item.Name)，终止发布。" }
        $dstDir = Join-Path $staging $item.Dir
        if (-not (Test-Path -LiteralPath $dstDir)) { New-Item -ItemType Directory -Path $dstDir -Force | Out-Null }
        Copy-Item -LiteralPath $src -Destination $dstDir -Force
    }
    # 打包后硬断言：顶层只能有白名单文件，防止以后又用宽进规则混进无关内容
    $allowedTop = @($topFiles | Sort-Object)
    $actualTop = @(Get-ChildItem -LiteralPath $staging -File | ForEach-Object { $_.Name } | Sort-Object)
    if ((($allowedTop -join '|') -ne ($actualTop -join '|'))) {
        throw "打包顶层文件与白名单不一致！`n白名单: $($allowedTop -join ', ')`n实际: $($actualTop -join ', ')"
    }
    $allowedSub = @("assets/logo.png", "config/config.json", "config/holidays.json")
    $actualSub = @(Get-ChildItem -LiteralPath $staging -Recurse -File | Where-Object { $_.DirectoryName -ne $staging } |
        ForEach-Object { $_.FullName.Substring($staging.Length + 1).Replace('\','/') } | Sort-Object)
    if ((($allowedSub | Sort-Object) -join '|') -ne ($actualSub -join '|')) {
        throw "打包子目录文件与白名单不一致！`n白名单: $($allowedSub -join ', ')`n实际: $($actualSub -join ', ')"
    }
    $zip = Join-Path $here "ProcessMonitor-Release-$version.zip"
    if (Test-Path -LiteralPath $zip) { Remove-Item -LiteralPath $zip -Force }
    Compress-Archive -Path (Join-Path $staging "*") -DestinationPath $zip -CompressionLevel Optimal
    Write-Host "  发布包: $zip"
} finally {
    Remove-Item -LiteralPath $staging -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host ""
Write-Host "=== 发布完成 v$version ==="
Get-ChildItem -LiteralPath $here -File | Where-Object { $_.Name -match '\.(exe|zip)$|^CHECKSUMS' } | ForEach-Object { Write-Host ("  {0,-38} {1,10} bytes" -f $_.Name, $_.Length) }
