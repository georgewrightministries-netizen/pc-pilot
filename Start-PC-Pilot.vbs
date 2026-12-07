' PC Pilot invisible launcher - no console window, ever.
' Double-click this file to start PC Pilot.
' It starts PowerShell elevated (the "runas" verb - Windows may
' show its usual UAC prompt) with the window hidden, so only the
' PC Pilot window ever appears. No black box.
Dim app, fso, dir, args
Set app = CreateObject("Shell.Application")
Set fso = CreateObject("Scripting.FileSystemObject")
dir = fso.GetParentFolderName(WScript.ScriptFullName)
args = "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File """ & dir & "\PC-Pilot.ps1"""
app.ShellExecute "powershell.exe", args, dir, "runas", 0
