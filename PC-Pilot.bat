@echo off
rem PC Pilot fallback launcher.
rem Preferred: double-click Start-PC-Pilot.vbs - no console window at all.
rem This .bat starts PowerShell hidden and exits immediately, so no
rem black box stays open; the cmd window itself may flash for a moment.
rem For the fullest results, right-click and Run as administrator.
start "" powershell -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%~dp0PC-Pilot.ps1"
exit
