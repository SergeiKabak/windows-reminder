@echo off
rem ===========================================================================
rem  Reminder.bat - native reminders for Windows 7/8/8.1/10/11.
rem  No build required: PowerShell ships with Windows (2.0 on 7, 5.1 on 10/11).
rem  This file is ASCII-only on purpose, so it works with any console codepage.
rem
rem  Usage:
rem    Reminder.bat "text" ["title"]
rem    Reminder.bat show  "text" ["title"]
rem    Reminder.bat at    "2026-01-15 15:00" "text" ["title"] ["taskname"]
rem    Reminder.bat daily "09:30" "text" ["title"] ["taskname"]
rem    Reminder.bat delete ["taskname"]
rem    Reminder.bat info
rem ===========================================================================
setlocal EnableExtensions

set "PSEXE=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
set "SHOW=%~dp0Show-Reminder.ps1"
if not exist "%SHOW%" set "SHOW=%~dp0..\powershell\Show-Reminder.ps1"
set "REG=%~dp0Register-Reminder.ps1"
if not exist "%REG%" set "REG=%~dp0..\powershell\Register-Reminder.ps1"

if not exist "%PSEXE%" goto no_ps
if not exist "%SHOW%" goto no_engine

if /i "%~1"=="show"   goto show
if /i "%~1"=="at"     goto at
if /i "%~1"=="daily"  goto daily
if /i "%~1"=="delete" goto del
if /i "%~1"=="info"   goto info
if "%~1"==""          goto usage

set "TEXT=%~1"
set "TITLE=%~2"
goto do_show

:show
set "TEXT=%~2"
set "TITLE=%~3"
if not defined TEXT goto usage

:do_show
if not defined TITLE goto do_show_titleless
"%PSEXE%" -NoProfile -Sta -ExecutionPolicy Bypass -File "%SHOW%" -Text "%TEXT%" -Title "%TITLE%"
exit /b %ERRORLEVEL%
:do_show_titleless
"%PSEXE%" -NoProfile -Sta -ExecutionPolicy Bypass -File "%SHOW%" -Text "%TEXT%"
exit /b %ERRORLEVEL%

:at
set "WHEN=%~2"
set "TEXT=%~3"
set "TITLE=%~4"
set "TASK=%~5"
if not defined TASK set "TASK=Reminder"
if not defined WHEN goto usage
if not defined TEXT goto usage
goto do_at

:do_at
if not defined TITLE goto do_at_titleless
"%PSEXE%" -NoProfile -ExecutionPolicy Bypass -File "%REG%" -At "%WHEN%" -Text "%TEXT%" -Title "%TITLE%" -Name "%TASK%"
exit /b %ERRORLEVEL%
:do_at_titleless
"%PSEXE%" -NoProfile -ExecutionPolicy Bypass -File "%REG%" -At "%WHEN%" -Text "%TEXT%" -Name "%TASK%"
exit /b %ERRORLEVEL%

:daily
set "WHEN=%~2"
set "TEXT=%~3"
set "TITLE=%~4"
set "TASK=%~5"
if not defined TASK set "TASK=Reminder"
if not defined WHEN goto usage
if not defined TEXT goto usage
goto do_daily

:do_daily
if not defined TITLE goto do_daily_titleless
"%PSEXE%" -NoProfile -ExecutionPolicy Bypass -File "%REG%" -Daily "%WHEN%" -Text "%TEXT%" -Title "%TITLE%" -Name "%TASK%"
exit /b %ERRORLEVEL%
:do_daily_titleless
"%PSEXE%" -NoProfile -ExecutionPolicy Bypass -File "%REG%" -Daily "%WHEN%" -Text "%TEXT%" -Name "%TASK%"
exit /b %ERRORLEVEL%

:del
set "TASK=%~2"
if not defined TASK set "TASK=Reminder"
schtasks /Delete /TN "%TASK%" /F
exit /b %ERRORLEVEL%

:info
"%PSEXE%" -NoProfile -ExecutionPolicy Bypass -Command "$v=(Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion').CurrentBuildNumber; if($v -lt 9200){$m='balloon tip (notification area)'}else{$m='toast (Windows.UI.Notifications)'}; Write-Host ('Windows build : ' + $v); Write-Host ('Notification : ' + $m); Write-Host ('PowerShell   : ' + $PSVersionTable.PSVersion)"
exit /b %ERRORLEVEL%

:no_ps
echo [ERROR] Windows PowerShell not found: %PSEXE%
echo         Use Show-Reminder.vbs instead - it does not need PowerShell.
exit /b 1

:no_engine
echo [ERROR] Show-Reminder.ps1 not found.
echo         Put Reminder.bat next to the powershell folder, or copy the .ps1 files here.
exit /b 1

:usage
echo Reminder.bat - native reminders for Windows 7/8/8.1/10/11 (no build required)
echo.
echo   Reminder.bat "text" ["title"]
echo   Reminder.bat show  "text" ["title"]
echo   Reminder.bat at    "2026-01-15 15:00" "text" ["title"] ["taskname"]
echo   Reminder.bat daily "09:30" "text" ["title"] ["taskname"]
echo   Reminder.bat delete ["taskname"]
echo   Reminder.bat info
echo.
echo   Windows 7: balloon tip in the notification area.
echo   Windows 8+: toast notification (AUMID shortcut is created automatically).
echo   Script-only fallback: vbs\Show-Reminder.vbs
echo   Batch-only scheduling: bat\Schedule-Reminder.bat
exit /b 2
