<#
.SYNOPSIS
    Диагностика: почему уведомление не появилось. Собирает факты и, по -Test,
    проверяет каждый канал показа отдельно.

.DESCRIPTION
    Ничего не устанавливает и не меняет. Пишет отчёт в файл, который можно
    прислать как есть.

    Что проверяется:
      1. окружение: версия Windows, PowerShell, сессия, explorer.exe (без него
         уведомлений не будет вообще — это признак session 0);
      2. настройки уведомлений: Focus Assist / «Не беспокоить», отключены ли
         уведомления для приложения, не запрещены ли баллоны политикой;
      3. наши файлы и задачи: есть ли, когда запускались, с каким кодом
         (LastTaskResult) — расшифровывается;
      4. журнал Планировщика по нашим задачам (если он включён);
      5. по -Test: toast / balloon / Popup / msg.exe — каждый канал отдельно,
         чтобы было видно, что именно на этой машине работает.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\Diagnose-Reminder.ps1

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\Diagnose-Reminder.ps1 -Test -PopupSeconds 20
#>
[CmdletBinding()]
param(
    # Прогнать тесты каналов показа (тост, баллон, Popup, msg.exe)
    [switch]$Test,

    # Сколько секунд держать окно Popup при -Test
    [int]$PopupSeconds = 20,

    # Куда сохранить отчёт
    [string]$ReportPath = (Join-Path $env:TEMP ('ReminderDiagnose-{0:yyyyMMdd-HHmmss}.txt' -f (Get-Date)))
)

$ErrorActionPreference = 'Continue'

$Here = $PSScriptRoot
if (-not $Here) { $Here = Split-Path -Parent $MyInvocation.MyCommand.Definition }
$ReminderPath = Join-Path $Here 'Reminder.ps1'

$TaskNames = @('Reminder-Cameras', 'Reminder-Heating')
$Aumids = @('Reminder.App', 'Ozon.Reminder.App')

$script:Lines = New-Object System.Collections.ArrayList

function Out([string]$Text) {
    [void]$script:Lines.Add($Text)
    Write-Output $Text
}

function Section([string]$Title) {
    Out ''
    Out ('=== ' + $Title + ' ===')
}

function Verdict([bool]$Ok, [string]$Text) {
    if ($Ok) { Out ('  [OK]  ' + $Text) } else { Out ('  [!!]  ' + $Text) }
}

function Get-Build {
    $props = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue
    if ($props) {
        if ($props.PSObject.Properties['CurrentBuildNumber']) { return [int]$props.CurrentBuildNumber }
        if ($props.PSObject.Properties['CurrentBuild']) { return [int]$props.CurrentBuild }
    }
    return [int][System.Environment]::OSVersion.Version.Build
}

function Get-OsName([int]$Build) {
    if ($Build -ge 22000) { return 'Windows 11' }
    if ($Build -ge 10240) { return 'Windows 10' }
    if ($Build -ge 9600) { return 'Windows 8.1' }
    if ($Build -ge 9200) { return 'Windows 8' }
    if ($Build -ge 7600) { return 'Windows 7' }
    return 'Windows (не поддерживается)'
}

function Get-RegValue([string]$Path, [string]$Name) {
    $item = Get-ItemProperty -Path $Path -Name $Name -ErrorAction SilentlyContinue
    if ($item -and $item.PSObject.Properties[$Name]) { return $item.$Name }
    return $null
}

function Resolve-TaskResult([long]$Code) {
    switch ($Code) {
        0 { return '0 — успех, скрипт отработал' }
        1 { return '1 — «неверная функция»: обычно не удалось запустить программу' }
        267009 { return '267009 (0x41303) — задача ещё ни разу не запускалась' }
        267010 { return '267010 (0x41302) — задача отключена' }
        267014 { return '267014 (0x41306) — задача прервана' }
        2147942402 { return '2147942402 (0x80070002) — не найден файл: скрипт перемещён или удалён' }
        2147943712 { return '2147943712 (0x80070520) — нет прав' }
        default {
            if ($Code -ge 0) { return ('{0} ({1})' -f $Code, ('0x{0:X}' -f $Code)) }
            return ('{0}' -f $Code)
        }
    }
}

# ---------------------------------------------------------------- 1. окружение

$build = Get-Build

Section 'Окружение'
Out ('  Windows:        {0} (build {1})' -f (Get-OsName $build), $build)
Out ('  PowerShell:     {0} (редакция {1})' -f $PSVersionTable.PSVersion, $PSVersionTable.PSEdition)
Out ('  64-битный:      {0}' -f [System.Environment]::Is64BitProcess)
Out ('  Пользователь:   {0}\{1}' -f $env:USERDOMAIN, $env:USERNAME)

$sessionId = '?'
try { $sessionId = (Get-Process -Id $PID).SessionId } catch { }
Out ('  SessionId:      {0}' -f $sessionId)

try {
    $identity = [System.Security.Principal.WindowsIdentity]::GetCurrent()
    $isAdmin = (New-Object System.Security.Principal.WindowsPrincipal $identity).IsInRole(
        [System.Security.Principal.WindowsBuiltInRole]::Administrator)
    Out ('  Администратор:  {0}' -f $isAdmin)
}
catch { }

$explorer = @(Get-Process -Name explorer -ErrorAction SilentlyContinue)
Verdict ($explorer.Count -gt 0) ('explorer.exe: найдено процессов {0} (если 0 — нет оболочки, уведомления не покажутся)' -f $explorer.Count)

Out ('  SessionId процесса explorer: {0}' -f (($explorer | ForEach-Object { $_.SessionId }) -join ', '))

Verdict (Test-Path -LiteralPath $ReminderPath) ('Reminder.ps1 найден: {0}' -f $ReminderPath)

# ---------------------------------------------------------------- 2. настройки

Section 'Настройки уведомлений'
$toastsEnabled = Get-RegValue 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Notifications\Settings' 'NOC_GLOBAL_SETTING_TOASTS_ENABLED'
if ($null -eq $toastsEnabled) {
    Out '  NOC_GLOBAL_SETTING_TOASTS_ENABLED: не задан (считается включённым)'
}
else {
    Verdict ([int]$toastsEnabled -ne 0) ('Глобальные тосты: значение {0} (0 = выключены «Не беспокоить»/Focus Assist)' -f $toastsEnabled)
}

$dnd = Get-RegValue 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Notifications\Settings' 'NOC_GLOBAL_SETTING_HEADLESS_TOASTS_ENABLED'
if ($null -ne $dnd) { Out ('  Headless-тосты: {0}' -f $dnd) }

foreach ($aumid in $Aumids) {
    $value = Get-RegValue ('HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Notifications\Settings\' + $aumid) 'Enabled'
    if ($null -eq $value) {
        Out ('  Уведомления для {0}: не настроены (по умолчанию включены)' -f $aumid)
    }
    else {
        Verdict ([int]$value -ne 0) ('Уведомления для {0}: Enabled={1}' -f $aumid, $value)
    }
}

$balloonPolicy = Get-RegValue 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Policies\Explorer' 'EnableBalloonTips'
if ($null -eq $balloonPolicy) {
    Out '  Баллоны (Win7): политикой не запрещены'
}
else {
    Verdict ([int]$balloonPolicy -ne 0) ('Баллоны (Win7): EnableBalloonTips={0} (0 = запрещены политикой)' -f $balloonPolicy)
}

# ---------------------------------------------------------------- 3. задачи

Section 'Задачи в Планировщике'
foreach ($name in $TaskNames) {
    try {
        $task = Get-ScheduledTask -TaskName $name -ErrorAction Stop
        $info = Get-ScheduledTaskInfo -TaskName $name -ErrorAction Stop
        Out ('  {0}: состояние {1}' -f $name, $task.State)
        Out ('    последний запуск: {0}' -f $info.LastRunTime)
        Verdict ($info.LastTaskResult -eq 0) ('    результат: {0}' -f (Resolve-TaskResult ([long]$info.LastTaskResult)))

        $principal = $task.Principal
        Verdict ($principal.LogonType -eq 'Interactive') ('    LogonType: {0} (нужен Interactive)' -f $principal.LogonType)
        Out ('    действие: {0} {1}' -f $task.Actions[0].Execute, $task.Actions[0].Arguments)
    }
    catch {
        Out ('  {0}: задача недоступна — {1}' -f $name, $_.Exception.Message)
    }
}

# ---------------------------------------------------------------- 4. журнал

Section 'Журнал Планировщика (последние события по нашим задачам)'
try {
    $log = 'Microsoft-Windows-TaskScheduler/Operational'
    $events = Get-WinEvent -LogName $log -MaxEvents 200 -ErrorAction Stop |
        Where-Object { $_.Message -match ($TaskNames -join '|') } |
        Select-Object -First 5

    if (-not $events) {
        Out '  событий по нашим задачам нет'
    }
    else {
        foreach ($e in $events) {
            Out ('  {0} id={1}' -f $e.TimeCreated, $e.Id)
            Out ('    ' + (($e.Message -split "`r?`n")[0]))
        }
    }
}
catch {
    Out ('  журнал недоступен (часто он просто выключен): {0}' -f $_.Exception.Message)
}

# ---------------------------------------------------------------- 5. каналы

function Test-Channels {
    Section 'Тесты каналов (что именно покажется на этой машине)'

    # 0) ровно то, что делает задача
    Out '  [1] Запуск как у задачи: powershell.exe -File Reminder.ps1 -Show -Method Popup'
    $exe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    try {
        $proc = Start-Process -FilePath $exe -PassThru -Wait -ArgumentList (
            '-NoProfile -Sta -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}" -Show -Method Popup -PopupSeconds {1} -Text "Диагностика: если вы это видите, канал Popup работает" -Title "Диагностика"' -f $ReminderPath, $PopupSeconds)
        Verdict ($proc.ExitCode -eq 0) ('    код возврата: {0} (окно должно было появиться)' -f $proc.ExitCode)
    }
    catch {
        Verdict $false ('    запуск не удался: {0}' -f $_.Exception.Message)
    }

    # 1) тост с проверкой доставки
    Out '  [2] Toast (скрипт сам скажет, дошёл он или нет)'
    try {
        $warns = $null
        $null = & $ReminderPath -Show -Method Auto -Text 'Диагностика: тост' `
                    -Title 'Диагностика' -WarningVariable warns

        if ($warns) {
            foreach ($w in $warns) { Out ('    предупреждение: ' + $w) }
            Out '    ВАЖНО: тост не подтверждён — если так и на реальной задаче, используйте -Method Popup'
        }
        else {
            Out '    тост отправлен и подтверждён (или подтверждение недоступно на этой версии)'
        }
    }
    catch {
        Out ('    ошибка: {0}' -f $_.Exception.Message)
    }

    # 2) баллон
    Out '  [3] Balloon в области уведомлений'
    try {
        & $ReminderPath -Show -Method Balloon -Text 'Диагностика: баллон' -Title 'Диагностика'
        Out '    вызов выполнен (визуально проверить может только человек)'
    }
    catch {
        Out ('    ошибка: {0}' -f $_.Exception.Message)
    }

    # 3) msg.exe
    $msg = Get-Command msg.exe -ErrorAction SilentlyContinue
    Verdict ($null -ne $msg) ('msg.exe: {0}' -f $(if ($msg) { $msg.Source } else { 'отсутствует (нормально для Home-редакций)' }))
    if ($msg) {
        try {
            $null = & msg.exe * ('/time:{0}' -f $PopupSeconds) 'Диагностика: msg.exe' 2>&1
            Out ('    отправлено, код {0}' -f $LASTEXITCODE)
        }
        catch {
            Out ('    ошибка: {0}' -f $_.Exception.Message)
        }
    }
}

if ($Test) { Test-Channels }
else { Out ''; Out '  Тесты каналов не запускались (добавьте -Test)' }

# ---------------------------------------------------------------- итог

Section 'Итог'
Out '  Если окно Popup появилось — скрипт работает, а проблема была в канале уведомлений.'
Out '  Если не появилось даже окно Popup — процесс работает вне интерактивной сессии'
Out '  (задача от SYSTEM / «вне зависимости от входа пользователя») либо PowerShell не запускается.'
Out ''
Out '  Быстрая проверка вручную (должно появиться окно):'
Out ('    powershell -ExecutionPolicy Bypass -File "{0}" -Show -Method Popup -Text "тест"' -f $ReminderPath)

try {
    [System.IO.File]::WriteAllLines($ReportPath, [string[]]$script:Lines, [System.Text.Encoding]::UTF8)
    Write-Output ''
    Write-Output ('Отчёт: ' + $ReportPath)
}
catch {
    Write-Output ('Не удалось сохранить отчёт: ' + $_.Exception.Message)
}

exit 0
