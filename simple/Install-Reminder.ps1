<#
.SYNOPSIS
    Проверяет окружение, ставит два ежедневных напоминания (08:55 — камеры,
    20:30 — электроприборы и отопление) и отчитывается о том, что установлено.

.DESCRIPTION
    Один файл рядом с Reminder.ps1. Сам решает, что нужно проверить:

      1. версия Windows и какой способ показа будет использован (balloon / toast);
      2. версия и редакция PowerShell (в pwsh 7 тост недоступен — только balloon);
      3. права: для задач текущего пользователя администратор НЕ нужен;
      4. наличие исходника Reminder.ps1;
      5. установка файлов в -Target, проверка совпадения контрольных сумм;
      6. регистрация задач и проверка их через Планировщик (триггер, LogonType,
         аргументы), а не «на слово»;
      7. пробное уведомление и, на Windows 10+, подтверждение через историю
         уведомлений (ToastNotificationManager.History.GetHistory);
      8. отчёт: экран + файл install-report.txt рядом с установленным скриптом.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\Install-Reminder.ps1

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\Install-Reminder.ps1 -WhatIfCheck

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\Install-Reminder.ps1 -Uninstall
#>
[CmdletBinding()]
param(
    # Куда положить файлы (по умолчанию — %LOCALAPPDATA%\Reminder)
    [string]$Target = "$env:LOCALAPPDATA\Reminder",

    # Время напоминаний
    [string]$Cameras = '08:55',
    [string]$Heating = '20:30',

    # Только проверить текущее состояние, ничего не менять
    [switch]$WhatIfCheck,

    # Не показывать пробное уведомление
    [switch]$NoTest,

    # Удалить задачи и установленные файлы
    [switch]$Uninstall
)

$ErrorActionPreference = 'Stop'

$ReminderFileName = 'Reminder.ps1'
$InstallerFileName = 'Install-Reminder.ps1'
$ReportFileName = 'install-report.txt'
$AppId = 'Reminder.App'

$SelfPath = $MyInvocation.MyCommand.Path
if (-not $SelfPath) { $SelfPath = $MyInvocation.MyCommand.Definition }
if ($SelfPath) { $SelfPath = [System.IO.Path]::GetFullPath($SelfPath) }

$Tasks = @(
    @{ Name = 'Reminder-Cameras'; Time = $Cameras; Text = 'Проверить камеры' }
    @{ Name = 'Reminder-Heating'; Time = $Heating; Text = 'Отключить электроприборы и отопление' }
)

$script:ReportLines = New-Object System.Collections.ArrayList
$script:Problems = 0

# ------------------------------------------------------------------ вывод

function Add-Line {
    param(
        [ValidateSet('OK', '!!', '--', '  ')]
        [string]$Level,
        [string]$Text
    )

    $prefix = switch ($Level) {
        'OK' { '[OK]' }
        '!!' { '[!!]' }
        '--' { '[--]' }
        default { '    ' }
    }

    $line = '{0} {1}' -f $prefix, $Text
    [void]$script:ReportLines.Add($line)

    if ($Level -eq '!!') { $script:Problems++ }

    try {
        switch ($Level) {
            'OK' { Write-Host $line -ForegroundColor Green }
            '!!' { Write-Host $line -ForegroundColor Red }
            '--' { Write-Host $line -ForegroundColor DarkGray }
            default { Write-Host $line }
        }
    }
    catch {
        Write-Host $line
    }
}

function Add-Header([string]$Text) {
    [void]$script:ReportLines.Add('')
    [void]$script:ReportLines.Add($Text)
    Write-Host ''
    Write-Host $Text -ForegroundColor Cyan
}

# ------------------------------------------------------------------ утилиты

function Get-WindowsBuild {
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

function Invoke-Schtasks {
    # schtasks пишет ошибки в stderr: при $ErrorActionPreference='Stop' вместе
    # с 2>&1 это исключение. Ослабляем режим и смотрим на код возврата.
    param([string[]]$Arguments)

    $previous = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $output = & schtasks.exe @Arguments 2>&1
        return @{ ExitCode = $LASTEXITCODE; Output = @($output) }
    }
    finally {
        $ErrorActionPreference = $previous
    }
}

function Get-FileHashHex([string]$Path) {
    # Get-FileHash появился в PowerShell 4.0, а нужна совместимость с 2.0 (Win7)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [System.IO.File]::ReadAllBytes($Path)
        return [System.BitConverter]::ToString($sha.ComputeHash($bytes)).Replace('-', '')
    }
    finally {
        $sha.Dispose()
    }
}

function Get-SourcePath {
    $here = $PSScriptRoot
    if (-not $here) { $here = Split-Path -Parent $MyInvocation.MyCommand.Definition }
    if ($here) {
        foreach ($candidate in @(
                (Join-Path $here $ReminderFileName)
                (Join-Path (Split-Path -Parent $here) ('simple\' + $ReminderFileName))
            )) {
            if (Test-Path -LiteralPath $candidate) { return $candidate }
        }
    }
    return $null
}

# ------------------------------------------------------------------ проверки

function Test-Environment {
    Add-Header 'Проверка окружения'

    $build = Get-WindowsBuild
    $osName = Get-OsName $build

    if ($build -lt 7600) {
        Add-Line '!!' ('Windows build {0} — нужна Windows 7 SP1 или новее' -f $build)
        return $null
    }
    Add-Line 'OK' ('Windows: {0} (build {1})' -f $osName, $build)

    $psVersion = $PSVersionTable.PSVersion
    $edition = 'Desktop'
    if ($PSVersionTable.PSEdition) { $edition = $PSVersionTable.PSEdition }
    Add-Line 'OK' ('PowerShell: {0} ({1})' -f $psVersion, $edition)

    $isWin7 = ($build -lt 9200)
    $toastPossible = (-not $isWin7) -and ($edition -ne 'Core')

    if ($isWin7) {
        Add-Line '--' 'Способ показа: balloon в области уведомлений (Win7 не умеет toast)'
    }
    elseif ($toastPossible) {
        Add-Line '--' 'Способ показа: toast (Windows.UI.Notifications)'
    }
    else {
        Add-Line '--' 'Способ показа: balloon — в pwsh 7 нет WinRT-проекции, тосты недоступны'
        Add-Line '--' 'Задачи запускают powershell.exe (5.1), там тост работает'
    }

    $identity = [System.Security.Principal.WindowsIdentity]::GetCurrent()
    $isAdmin = (New-Object System.Security.Principal.WindowsPrincipal $identity).IsInRole(
        [System.Security.Principal.WindowsBuiltInRole]::Administrator)
    Add-Line 'OK' ('Права: {0} (для задач текущего пользователя админ не нужен)' -f $(if ($isAdmin) { 'администратор' } else { 'обычные' }))

    $source = Get-SourcePath
    if (-not $source) {
        Add-Line '!!' ('Не найден {0} рядом с установщиком — скачайте оба файла из релиза' -f $ReminderFileName)
        return $null
    }
    Add-Line 'OK' ('Исходник: {0}' -f $source)

    Add-Line '--' '.NET Framework не требуется (вариант на PowerShell)'

    return @{ Build = $build; Source = $source; IsWin7 = $isWin7; ToastPossible = $toastPossible }
}

function Test-TasksInstalled {
    param([hashtable]$EnvInfo)

    Add-Header 'Проверка задач в Планировщике'

    $allOk = $true
    foreach ($task in $Tasks) {
        $result = Invoke-Schtasks @('/Query', '/TN', $task.Name, '/XML')
        if ($result.ExitCode -ne 0) {
            Add-Line '--' ('{0}: задачи нет' -f $task.Name)
            $allOk = $false
            continue
        }

        try {
            $xml = [xml]($result.Output -join "`n")
        }
        catch {
            Add-Line '!!' ('{0}: Планировщик вернул не XML' -f $task.Name)
            $allOk = $false
            continue
        }

        $trigger = $xml.Task.Triggers.CalendarTrigger
        $logon = $xml.Task.Principals.Principal.LogonType
        $arguments = $xml.Task.Actions.Exec.Arguments
        $expected = 'T' + $task.Time + ':00$'

        $issues = New-Object System.Collections.ArrayList
        if (-not $trigger) { [void]$issues.Add('нет ежедневного триггера') }
        elseif ($trigger.StartBoundary -notmatch $expected) { [void]$issues.Add('время не совпадает (' + $trigger.StartBoundary + ')') }
        if ($logon -ne 'InteractiveToken') { [void]$issues.Add('LogonType=' + $logon) }
        if ($arguments -notmatch '-Show') { [void]$issues.Add('в аргументах нет -Show') }

        if ($issues.Count -eq 0) {
            Add-Line 'OK' ('{0}: ежедневно {1}, InteractiveToken, запуск скрипта' -f $task.Name, $task.Time)
        }
        else {
            Add-Line '!!' ('{0}: {1}' -f $task.Name, ($issues -join '; '))
            $allOk = $false
        }
    }

    return $allOk
}

function Install-Files {
    param([hashtable]$EnvInfo)

    Add-Header 'Установка файлов'

    if (-not (Test-Path -LiteralPath $Target)) {
        New-Item -ItemType Directory -Path $Target -Force | Out-Null
        Add-Line 'OK' ('Создан каталог: {0}' -f $Target)
    }
    else {
        Add-Line '--' ('Каталог уже есть: {0}' -f $Target)
    }

    $sourceHash = Get-FileHashHex $EnvInfo.Source
    $destination = Join-Path $Target $ReminderFileName
    Copy-Item -LiteralPath $EnvInfo.Source -Destination $destination -Force

    $destHash = Get-FileHashHex $destination
    if ($sourceHash -eq $destHash) {
        Add-Line 'OK' ('{0} ({1} байт, sha256 {2}...)' -f $destination, (Get-Item -LiteralPath $destination).Length, $destHash.Substring(0, 16))
    }
    else {
        Add-Line '!!' ('{0} скопирован с отличием от исходника' -f $destination)
    }

    $self = $SelfPath
    if ($self -and (Test-Path -LiteralPath $self)) {
        $selfDest = Join-Path $Target $InstallerFileName
        if ([System.IO.Path]::GetFullPath($self) -ne [System.IO.Path]::GetFullPath($selfDest)) {
            Copy-Item -LiteralPath $self -Destination $selfDest -Force
        }
        Add-Line 'OK' ('{0} (для последующего -Uninstall)' -f $selfDest)
    }

    return $destination
}

function Install-Tasks {
    param([string]$ReminderPath)

    Add-Header 'Регистрация задач'

    try {
        & $ReminderPath -Install -Cameras $Cameras -Heating $Heating | Out-Null
    }
    catch {
        Add-Line '!!' ('Reminder.ps1 -Install упал: {0}' -f $_.Exception.Message)
        return $false
    }

    foreach ($task in $Tasks) {
        Add-Line 'OK' ('{0}: ежедневно в {1}' -f $task.Name, $task.Time)
    }
    return $true
}

function Test-Notification {
    param([hashtable]$Env, [string]$ReminderPath)

    Add-Header 'Пробное уведомление'

    if ($NoTest) {
        Add-Line '--' 'Пропущено (-NoTest)'
        return
    }

    $text = 'Проверка установки прошла успешно'

    if ($EnvInfo.Build -ge 10240 -and $PSVersionTable.PSEdition -ne 'Core') {
        # «Без глаз»: тост должен появиться в истории уведомлений своего AUMID
        try {
            [void][Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime]
            $history = [Windows.UI.Notifications.ToastNotificationManager]::History
            $history.Clear($AppId)

            & $ReminderPath -Show -Text $text -Title 'Напоминания'
            Start-Sleep -Seconds 2

            $count = $history.GetHistory($AppId).Count
            if ($count -gt 0) {
                Add-Line 'OK' ('Тост принят системой (в истории уведомлений: {0})' -f $count)
            }
            else {
                Add-Line '!!' 'Тост не появился в истории — проверьте «Уведомления» для приложения'
            }
            return
        }
        catch {
            Add-Line '--' ('Не удалось проверить через историю: {0}' -f $_.Exception.Message)
        }
    }

    try {
        & $ReminderPath -Show -Text $text -Title 'Напоминания'
        Add-Line 'OK' 'Уведомление отправлено (Win7/8 или pwsh 7 — подтвердить историей нельзя)'
    }
    catch {
        Add-Line '!!' ('Показ не удался: {0}' -f $_.Exception.Message)
    }
}

function Uninstall-Reminder {
    Add-Header 'Удаление'

    foreach ($task in $Tasks) {
        $result = Invoke-Schtasks @('/Delete', '/TN', $task.Name, '/F')
        if ($result.ExitCode -eq 0) { Add-Line 'OK' ('{0}: задача удалена' -f $task.Name) }
        else { Add-Line '--' ('{0}: задачи не было' -f $task.Name) }
    }

    foreach ($name in $ReminderFileName, $InstallerFileName, $ReportFileName) {
        $path = Join-Path $Target $name
        if (Test-Path -LiteralPath $path) {
            Remove-Item -LiteralPath $path -Force
            Add-Line 'OK' ('Удалён {0}' -f $path)
        }
    }

    if ((Test-Path -LiteralPath $Target) -and
        @(Get-ChildItem -LiteralPath $Target -Force).Count -eq 0) {
        Remove-Item -LiteralPath $Target -Force
        Add-Line 'OK' ('Удалён пустой каталог {0}' -f $Target)
    }
}

# ------------------------------------------------------------------ отчёт

function Save-Report([string]$Directory) {
    $reportPath = Join-Path $Directory $ReportFileName
    $header = @(
        'Отчёт установки напоминаний'
        ('Дата:       {0}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'))
        ('Компьютер:  {0}\{1}' -f $env:COMPUTERNAME, $env:USERNAME)
        ('Windows:    {0} (build {1})' -f (Get-OsName (Get-WindowsBuild)), (Get-WindowsBuild))
        ('PowerShell: {0}' -f $PSVersionTable.PSVersion)
        ''
    )
    $lines = New-Object System.Collections.ArrayList
    foreach ($line in $header) { [void]$lines.Add($line) }
    foreach ($line in $script:ReportLines) { [void]$lines.Add($line) }

    try {
        [System.IO.File]::WriteAllLines($reportPath, [string[]]$lines.ToArray(), [System.Text.Encoding]::UTF8)
        Write-Host ''
        Write-Host ('Отчёт сохранён: {0}' -f $reportPath) -ForegroundColor Cyan
    }
    catch {
        Write-Host ('Не удалось сохранить отчёт: {0}' -f $_.Exception.Message) -ForegroundColor Yellow
    }
}

# ------------------------------------------------------------------ main

Add-Line '--' ('Запуск: {0}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'))

$sys = Test-Environment

if (-not $sys) {
    Add-Header 'Итог'
    Add-Line '!!' 'Установка невозможна: не выполнены проверки окружения'
    Save-Report $env:TEMP
    exit 1
}

if ($Uninstall) {
    Uninstall-Reminder
    Add-Header 'Итог'
    Add-Line '--' 'Напоминания удалены'
    if ($script:Problems -eq 0) { Add-Line 'OK' 'Ошибок нет' }
    Save-Report $env:TEMP
    exit 0
}

if ($WhatIfCheck) {
    $stateOk = Test-TasksInstalled -Env $sys
    Add-Header 'Итог'
    if ($stateOk) { Add-Line 'OK' 'Обе задачи стоят и настроены верно' }
    else { Add-Line '--' 'Задачи не установлены — запустите установщик без -WhatIfCheck' }
    Save-Report $env:TEMP
    exit 0
}

$reminderPath = Install-Files -Env $sys
$installed = Install-Tasks -ReminderPath $reminderPath

if ($installed) {
    [void](Test-TasksInstalled -Env $sys)
    Test-Notification -Env $sys -ReminderPath $reminderPath
}

Add-Header 'Итог'
$problems = $script:Problems
if ($problems -eq 0) {
    Add-Line 'OK' ('Установлено: 2 задачи и {0}' -f $reminderPath)
    Add-Line '  ' ('Ежедневно: {0} — {1}' -f $Cameras, $Tasks[0].Text)
    Add-Line '  ' ('Ежедневно: {0} — {1}' -f $Heating, $Tasks[1].Text)
    Add-Line '  ' ('Проверить позже: powershell -ExecutionPolicy Bypass -File "{0}" -WhatIfCheck' -f (Join-Path $Target $InstallerFileName))
    Add-Line '  ' ('Удалить:          powershell -ExecutionPolicy Bypass -File "{0}" -Uninstall' -f (Join-Path $Target $InstallerFileName))
}
else {
    Add-Line '!!' ('Проблем: {0} — см. отметки [!!] выше' -f $problems)
}

Save-Report $Target

if ($problems -eq 0) { exit 0 }
exit 1
