@echo off
rem PC Pilot launcher - STA mode is required for the window.
rem For the fullest results, right-click and Run as administrator.
powershell -ExecutionPolicy Bypass -STA -File "%~dp0PC-Pilot.ps1"
if errorlevel 1 (
  echo.
  echo PC Pilot stopped with an error. Take a photo of any red text
  echo above and send it to Bobby.
  pause
)
