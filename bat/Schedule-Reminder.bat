@echo off
rem ===========================================================================
rem  Schedule-Reminder.bat - register a reminder in Task Scheduler without
rem  PowerShell. Uses only built-in tools: schtasks.exe + wscript.exe.
rem
rem  Usage:
rem    Schedule-Reminder.bat daily "09:30" "text" ["title"] ["taskname"]
rem    Schedule-Reminder.bat once  "15:00" "15.01.2026" "text" ["title"] ["name"]
rem    Schedule-Reminder.bat run   ["taskname"]
rem    Schedule-Reminder.bat delete ["taskname"]
rem
rem  NOTE: "once" passes the date to schtasks /SD, which parses it in the
rem  system short-date format. For ru-RU that is DD.MM.YYYY. For any other
rem  locale use "daily" or Register-Reminder.ps1 (it writes task XML and is
rem  locale independent).
rem  This file is ASCII-only on purpose.
rem ===========================================================================
setlocal EnableExtensions

set "VBS=%~dp0Show-Reminder.vbs"
if not exist "%VBS%" set "VBS=%~dp0..\vbs\Show-Reminder.vbs"
if not exist "%VBS%" goto no_vbs

if /i "%~1"=="daily"  goto daily
if /i "%~1"=="once"   goto once
if /i "%~1"=="run"    goto run
if /i "%~1"=="delete" goto del
goto usage

:daily
set "AT=%~2"
set "TEXT=%~3"
set "TITLE=%~4"
set "TASK=%~5"
if not defined TASK set "TASK=Reminder"
if not defined AT goto usage
if not defined TEXT goto usage
set "TR=\"%SystemRoot%\System32\wscript.exe\" \"%VBS%\" \"%TEXT%\" \"%TITLE%\""
schtasks /Create /F /SC DAILY /ST %AT% /TN "%TASK%" /TR "%TR%"
if errorlevel 1 goto failed
echo Task "%TASK%" created: daily at %AT%
echo Query: schtasks /Query /TN "%TASK%" /V /FO LIST
exit /b 0

:once
set "AT=%~2"
set "DAY=%~3"
set "TEXT=%~4"
set "TITLE=%~5"
set "TASK=%~6"
if not defined TASK set "TASK=Reminder"
if not defined AT goto usage
if not defined DAY goto usage
if not defined TEXT goto usage
set "TR=\"%SystemRoot%\System32\wscript.exe\" \"%VBS%\" \"%TEXT%\" \"%TITLE%\""
schtasks /Create /F /SC ONCE /ST %AT% /SD %DAY% /TN "%TASK%" /TR "%TR%"
if errorlevel 1 goto failed
echo Task "%TASK%" created: %DAY% %AT%
exit /b 0

:run
set "TASK=%~2"
if not defined TASK set "TASK=Reminder"
schtasks /Run /TN "%TASK%"
exit /b %ERRORLEVEL%

:del
set "TASK=%~2"
if not defined TASK set "TASK=Reminder"
schtasks /Delete /TN "%TASK%" /F
exit /b %ERRORLEVEL%

:failed
echo [ERROR] schtasks could not create the task.
echo         Check the /SD date format and whether you may write to Task Scheduler.
echo         Alternative: powershell -File Register-Reminder.ps1 -At "..."
exit /b 1

:no_vbs
echo [ERROR] Show-Reminder.vbs not found next to this script or in ..\vbs
exit /b 1

:usage
echo Schedule-Reminder.bat - reminder via Task Scheduler, built-in tools only
echo.
echo   Schedule-Reminder.bat daily "09:30" "text" ["title"] ["taskname"]
echo   Schedule-Reminder.bat once  "15:00" "15.01.2026" "text" ["title"] ["name"]
echo   Schedule-Reminder.bat run   ["taskname"]
echo   Schedule-Reminder.bat delete ["taskname"]
exit /b 2
