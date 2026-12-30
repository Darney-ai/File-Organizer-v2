@echo off
setlocal
rem Opened from inside the ZIP, Explorer runs this file alone from a temporary folder: nothing else is next to it.
if exist "%~dp0Organize-Files.ps1" goto start
echo File Organizer: Organize-Files.ps1 is not next to this file. Extract the whole ZIP first (right-click it, Extract All...), then start Start File Organizer in the extracted folder.
pause
exit /b 1
:start
rem PowerShell takes [ and ] in the path of a script it runs as a pattern: "Organizer [2]" would run the copy in
rem "Organizer 2", and an unmatched "[" would not start at all. The path goes in a variable and is escaped there
rem (backtick, [ and ]). The exit code is the one -File gave: the script's own, or 1 when it cannot run or stops on an error.
set "ORGANIZER_SCRIPT=%~dp0Organize-Files.ps1"
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "$global:LASTEXITCODE = 0; & ($env:ORGANIZER_SCRIPT -replace '[`\[\]]', '`$0'); $ok = $?; if ($LASTEXITCODE) { exit $LASTEXITCODE }; if (-not $ok) { exit 1 }"
if errorlevel 1 pause
