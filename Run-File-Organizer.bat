@echo off
setlocal
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Organize-Files.ps1"
if errorlevel 1 pause
