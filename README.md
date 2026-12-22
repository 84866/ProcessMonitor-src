# ProcessMonitor

Windows 进程看门狗（当前源码版本 **V1.0.81.32**）。按配置监控多组目标程序，异常消失时自动拉起，支持崩溃预警、内存阈值、定时重启、每日报告、计划启停与配置热重载。

纯 PowerShell 5.1 实现，用 [ps2exe](https://www.powershellgallery.com/packages/ps2exe) 编译为单文件 EXE，**零第三方运行时依赖**。

## 功能

- **多组监控**：每组独立配置目标路径、参数、工作目录、轮询间隔、进程名匹配、隐藏启动；先检测后启动，天然避免重复拉起。
- **脚本类目标**：按进程命令行匹配，可监控 `.bat`/`.cmd`（运行在 cmd.exe 宿主中）。
- **崩溃预警**：目标在本次会话被观测运行后消失才计为"真实重启"；首次启动不计。告警基于**10 分钟时间窗内次数 ≥ 阈值**，偶发抖动不打扰。SMTP 支持 25/587（STARTTLS）与 465（隐式 SSL）。
- **会话级计数**：计数随监控进程会话——PM 重启即清零；GUI「重启(窗口)」按钮通过一次性豁免标记保留计数。配置表计数每 3 秒自动刷新（按 state 文件 mtime 节流，只更新计数列）。
- **内存监控**：按组设内存上限，超限可重启/终止/仅邮件，连续超限 N 次才动作。
- **定时重启 / 计划启停**：单点定时全停全起（强制/仅看门狗实例两种模式）、每周固定时间停止/启动监控自身；带每日幂等，维护窗口内不误判崩溃。
- **每日监控报告**：按星期与时间发汇总邮件，可附 CSV，可"仅异常时发"。
- **GUI 配置工具**：WinForms 表格化管理监控组；顶部两行工具栏（全部按钮统一 Flat 渲染，主操作主题蓝、启动/重启绿、退出红、中性浅灰，带悬浮提示与危险操作确认），4 张运行概览卡（启用/总数、今日重启按组去重、运行中目标按组去重、状态）置于表格上方、用 `TableLayoutPanel` 四列等分并带顶部彩色细线（蓝/灰/绿/红），随窗口均匀拉开；主表高频列进首屏（路径/间隔/重启次数相邻，路径列弹性填充优先吃满余量），带只读实时状态列（状态/PID/内存 MB，复用 5 秒快照；多实例进程 PID 逗号分隔全部显示）；表格美化（白底/浅蓝表头/斑马纹/淡网格线）；监视器窗口（实时 PID/内存/状态）；内置日志查看器（选文件/关键词筛选，免外部记事本）、关于页；导入导出配置（导入前预览组数/组名）、未保存关窗提醒、右键单任务重启/停用；保存前整表校验（重名/路径/间隔/阈值）、写盘失败明确提示；系统开机时长按 WMI Kind 判断转本地，避免时区重复转换。
- **窗口布局记忆**：主窗口尺寸/位置/最大化状态跨重启保持，存于 `config.json` 顶层 `MainWindow`；位置越屏（拔副屏/改分辨率）时保留尺寸但居中。
- **安全**：配置导出自动脱敏（清空明文密码）；配置热重载（改 config.json 立即生效，无需重启 EXE）。

## 文件清单

| 文件 | 作用 |
|---|---|
| `ProcessMonitor.ps1` | 监控主程序（约 3867 行，75 个函数） |
| `MonitorConfigUI.ps1` | WinForms 配置工具（约 5509 行，89 个函数） |
| `ShowMemoryPopup.ps1` | 内存超限弹窗辅助脚本 |
| `run-hidden.vbs` | 无窗口启动监控主程序 |
| `build.ps1` | ps2exe 编译两个 EXE（版本取自 `MonitorConfigUI.ps1`） |
| `publish.ps1` | 一键发布：编译 → 双 EXE 自检 → 校验和 → 打 ZIP |
| `generate-icon.ps1` | 从 `assets/logo.png` 生成 `assets/icon.ico` |
| `config/config.json` | 主配置（**已脱敏**，凭据字段为空） |
| `config/holidays.json` | 交易日/节假日判定数据 |
| `assets/logo.png` | 界面图标源图 |

构建产物 `ProcessMonitor.exe` / `ProcessMonitorUI.exe`、发布 zip、运行日志与运行时状态未纳入本仓库。

## 构建

```powershell
# 安装 ps2exe（build.ps1 也会自动尝试装）
Install-Module ps2exe -Scope CurrentUser

# 编译两个 EXE
powershell -ExecutionPolicy Bypass -File build.ps1

# 一键发布（编译 + 自检 + 校验和 + ZIP）
powershell -ExecutionPolicy Bypass -File publish.ps1
```

图标注意：`build.ps1` 需要 `assets/icon.ico`（由 `generate-icon.ps1` 从 `logo.png` 生成）。仓库只带 `logo.png`；缺 `icon.ico` 时编译会告警并回退系统默认图标，重编译前请先运行 `generate-icon.ps1`。

版本号单一来源：`MonitorConfigUI.ps1` 中的 `$ScriptVersion`，`build.ps1` / `publish.ps1` 都从这里读取。

## 使用

```powershell
# 直接运行（用 config/config.json）
.\ProcessMonitor.exe

# 图形配置工具
.\ProcessMonitorUI.exe

# 脚本方式常用参数
.\ProcessMonitor.ps1 -Once          # 只检测/启动一次（适合计划任务）
.\ProcessMonitor.ps1 -DryRun        # 只打印将执行的操作
.\ProcessMonitor.ps1 -TestEmail     # 发一封测试预警邮件
.\ProcessMonitor.ps1 -ResetRestartCount  # 清零各组重启计数
.\ProcessMonitor.ps1 -RestartNow    # 立即执行一次定时重启
.\ProcessMonitor.ps1 -SelfTest      # 无界面自检
```

停止：循环模式下在程序目录创建 `monitor.stop` 即优雅退出。后台启动用 `run-hidden.vbs` 隐藏窗口。

## 配置

`config/config.json` 顶层字段：`AppTitle`、`Email`、`ServerName`、`ScheduledRestart`、`MemoryMonitor`、`DailyReport`、`ScheduledOnOff`、`Groups`、`AutoStartWindow`、`StopOwnedOnExit`、`ManualRestartNotify`、`MainWindow`（窗口几何，由 GUI 自动维护）等。

每个 `Groups[]` 项的主要字段：

| 字段 | 说明 |
|---|---|
| `ToolTitle` / `Enabled` | 组名 / 是否启用 |
| `TargetExePath` / `Arguments` / `WorkingDirectory` | 目标程序与启动参数 |
| `PollIntervalSeconds` | 轮询间隔（秒） |
| `ProcessNameMatch` | 进程名匹配（留空取 exe 文件名；exe 名与进程名不一致时填写） |
| `RunHidden` | 是否无窗口启动目标程序 |
| `AlertOnRestart` / `RestartAlertThreshold` | 重启预警开关 / 10 分钟窗内次数阈值 |
| `AutoStart` | 是否自动拉起（关=仅监控，不自动重启） |
| `MemoryLimitMB` / `MemoryAction` | 内存上限(MB) / 超限动作 |
| `ScheduledRestartEnabled` | 该组是否参与定时重启 |
| `AlertOnDisappear` / `ShowDisappearPopup` | 仅监控组的消失预警 |

仓库内的 `config/config.json` 已脱敏（Email 的 UserName/Password/From/To 均为空）。**部署到实际环境后请自行填写 SMTP 凭据，并注意文件权限**——密码以明文保存在配置中。

## 目录结构（运行时生成）

```
程序目录/
├─ config/config.json          主配置（含 MainWindow 窗口几何）
├─ config/monitor.state.json   各组重启计数
├─ config/monitor.schedule.json 定时重启最后触发日期（每日幂等）
├─ config/monitor.launched.json 看门狗拉起的 PID 集合（保留手动实例）
├─ config/monitor.restart-exempt.json 重启豁免标记（一次性消费）
├─ logs/YYYY-MM-DD.log         运行日志
└─ export/                     配置导出目录
```

## 安全说明

- 本仓库**不含**密码、PAT、私钥；配置导出函数会自动脱敏。
- 源码中出现的 `secret` / `secret123` 等仅为 SelfTest 固定样本，不是真实凭据。
- 旧 PAT 与登录密码曾暴露，建议吊销旧 PAT、改密码、开启两步验证。

## 版本演进（近期）

| 版本 | 主题 |
|---|---|
| V1.0.81.32 | 中性按钮统一 Flat 渲染，消除文字视觉偏上 |
| V1.0.81.31 | 运行中目标按组去重计数 + PID 列多进程逗号分隔 |
| V1.0.81.30 | 修复「已开机：0分钟」（WMI 开机时区重复转换，按 Kind 判断） |
| V1.0.81.29 | 「启动(窗口)」按钮统一为「保存配置」同款主题蓝实心 |
| V1.0.81.28 | KPI 卡顶部加彩色细线（蓝/灰/绿/红） |
| V1.0.81.27 | KPI 卡区移到表格上方 |
| V1.0.81.26 | KPI 条纹修复（值未变不重绘 + 双缓冲 + Label 防挤压） |
| V1.0.81.25 | 界面美化：表格白底/浅蓝表头/斑马纹 + 按钮主次分色 + Toggle 状态色 |
| V1.0.81.24 | 按钮字样恢复原文案 |
| V1.0.81.23 | 右侧栏→顶部两行工具栏 + 路径列弹性填充 + ToolTip + 确认框 |
| V1.0.81.22 | 方案 C：KPI 卡改 `TableLayoutPanel` 四列等分，随窗口均匀拉开 |
| V1.0.81.21 | 界面专业化第三批：实时状态列 / 内置日志查看器 / 关于页 |
| V1.0.81.20 | 界面专业化第二批：配置校验 / 保存失败提示 / 导入预览 |
| V1.0.81.19 | 主表列顺序调整（程序路径 → 间隔 → 重启次数相邻） |
| V1.0.81.18 | 修复窗口几何持久化（RestoreBounds 过时值 bug） |
| V1.0.81.17 | 主窗口尺寸/位置持久化 |
| V1.0.81.16 | 窗口自适应 Anchor（表格/按钮/状态栏随拉伸） |
| V1.0.81.15 | 界面专业化第一批（概览卡/列重排/按钮分色/字体） |
| V1.0.81.14 | 停用日志降噪 + 重启豁免快照 + 配置表计数刷新 |
| V1.0.81.13 | 告警与计数解耦（10 分钟时间窗） |
| V1.0.81.12 | 会话级重启计数 + 一次性豁免标记 |

每版发布说明见关联仓库 `84866/2026-12-11-14-25-28`。

## 关联仓库

- 发布说明与项目体检报告：`84866/2026-12-11-14-25-28`
