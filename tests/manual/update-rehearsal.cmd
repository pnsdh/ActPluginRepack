@echo off
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0update-rehearsal.ps1" %*
pause
