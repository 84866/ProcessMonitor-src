' run-hidden.vbs — 无窗口启动 ProcessMonitor.exe（监控主程序）
' 用法：由 MonitorConfigUI.exe「启动(后台)」按钮调用，或双击本文件。

Dim WshShell, FSO, scriptDir, exePath
Set WshShell = CreateObject("WScript.Shell")
Set FSO = CreateObject("Scripting.FileSystemObject")
scriptDir = FSO.GetParentFolderName(WScript.ScriptFullName)
exePath = scriptDir & "\ProcessMonitor.exe"

' 0 = 隐藏窗口，False = 不等待子进程结束
WshShell.Run Chr(34) & exePath & Chr(34), 0, False

Set WshShell = Nothing
Set FSO = Nothing
