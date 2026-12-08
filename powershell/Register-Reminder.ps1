<#
.SYNOPSIS
    Регистрирует одноразовое напоминание на конкретное время через Планировщик задач.

.DESCRIPTION
    Создаёт задачу с TimeTrigger на нужный момент. Задача запускает
    Show-Reminder.ps1, который сам выберет balloon (Win7) или toast (Win8+).

    Важно: задача регистрируется с LogonType=InteractiveToken, то есть выполняется
    в сессии вошедшего пользователя — иначе уведомление некому показывать.

    Триггер задаётся в XML, а не через /SC ONCE, чтобы не зависеть от локали:
    /SC ONCE /SD требует формата даты системной локали.

.EXAMPLE
    Register-Reminder.ps1 -At "2026-01-15 15:00" -Title "Созвон" -Text "Договор №42"

.EXAMPLE
    # повторяющееся напоминание: каждый день в 09:30
    Register-Reminder.ps1 -Daily "09:30" -Title "Планёрка" -Text "Стендап в 10:00"

.EXAMPLE
    # только посмотреть XML, ничего не регистрировать
    Register-Reminder.ps1 -At "2026-01-15 15:00" -Text "тест" -DryRun
#>
[CmdletBinding(DefaultParameterSetName = 'Once')]
param(
    # Момент срабатывания (локальное время)
    [Parameter(Mandatory = $true, ParameterSetName = 'Once', Position = 0)]
    [datetime]$At,

    # Ежедневное срабатывание, строка "HH:mm"
    [Parameter(Mandatory = $true, ParameterSetName = 'Daily')]
    [string]$Daily,

    [Parameter(Mandatory = $true)]
    [string]$Text,

    [string]$Title = 'Напоминание',

    # Имя задачи в Планировщике
    [string]$Name = 'Reminder',

    [string]$AppId = 'Ozon.Reminder.App',

    [string]$AppName = 'Reminder',

    # Перезаписать существующую задачу
    [switch]$Force = $true,

    # Только вывести XML
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'

# Каталог скрипта: $PSScriptRoot есть с PowerShell 3.0, на 2.0 — через $MyInvocation
$scriptDir = $PSScriptRoot
if (-not $scriptDir) { $scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Definition }

function ConvertTo-CliArg {
    # Экранирование под CommandLineToArgvW: внутренние кавычки -> \"
    param([string]$Value)
    $v = $Value -replace "`r?`n", ' '
    $v = $v.Replace('"', '\"')
    return '"' + $v + '"'
}

function New-TaskXml {
    param(
        [string]$TaskName,
        [string]$TriggerXml,
        [string]$Command,
        [string]$Arguments,
        [string]$Description
    )

    # Порядок элементов = порядок в XSD Планировщика (taskType), иначе
    # schtasks: "The task XML contains an unexpected node".
    $safeDesc = [System.Security.SecurityElement]::Escape($Description)
    $safeSid = [System.Security.SecurityElement]::Escape(
        [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value)

    return @"
<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.2" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo>
    <Author>Reminder</Author>
    <Description>$safeDesc</Description>
  </RegistrationInfo>
  <Triggers>
$TriggerXml
  </Triggers>
  <Settings>
    <AllowStartOnDemand>true</AllowStartOnDemand>
    <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
    <AllowHardTerminate>true</AllowHardTerminate>
    <StartWhenAvailable>true</StartWhenAvailable>
    <RunOnlyIfNetworkAvailable>false</RunOnlyIfNetworkAvailable>
    <IdleSettings>
      <StopOnIdleEnd>false</StopOnIdleEnd>
      <RestartOnIdle>false</RestartOnIdle>
    </IdleSettings>
    <Enabled>true</Enabled>
    <Hidden>false</Hidden>
    <ExecutionTimeLimit>PT5M</ExecutionTimeLimit>
    <Priority>7</Priority>
    <RunOnlyIfIdle>false</RunOnlyIfIdle>
    <WakeToRun>false</WakeToRun>
  </Settings>
  <Principals>
    <Principal id="Author">
      <UserId>$safeSid</UserId>
      <LogonType>InteractiveToken</LogonType>
      <RunLevel>LeastPrivilege</RunLevel>
    </Principal>
  </Principals>
  <Actions Context="Author">
    <Exec>
      <Command>$([System.Security.SecurityElement]::Escape($Command))</Command>
      <Arguments>$([System.Security.SecurityElement]::Escape($Arguments))</Arguments>
    </Exec>
  </Actions>
</Task>
"@
}

# ------------------------------------------------------------------ main

$showScript = Join-Path $scriptDir 'Show-Reminder.ps1'
if (-not (Test-Path -LiteralPath $showScript)) {
    throw "Не найден $showScript — положите Show-Reminder.ps1 рядом с этим скриптом."
}

$psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'

$argLine = @(
    '-NoProfile'
    '-Sta'
    '-ExecutionPolicy Bypass'
    '-WindowStyle Hidden'
    '-File', (ConvertTo-CliArg $showScript)
    '-Text', (ConvertTo-CliArg $Text)
    '-Title', (ConvertTo-CliArg $Title)
    '-AppId', (ConvertTo-CliArg $AppId)
    '-AppName', (ConvertTo-CliArg $AppName)
) -join ' '

if ($PSCmdlet.ParameterSetName -eq 'Daily') {
    $m = [regex]::Match($Daily, '^([01]?\d|2[0-3]):([0-5]\d)$')
    if (-not $m.Success) { throw "Неверный формат -Daily, ожидается HH:mm (например 09:30)" }

    $start = (Get-Date).Date.AddHours([int]$m.Groups[1].Value).AddMinutes([int]$m.Groups[2].Value)
    if ($start -lt (Get-Date)) { $start = $start.AddDays(1) }

    $trigger = @"
    <CalendarTrigger>
      <Enabled>true</Enabled>
      <StartBoundary>$($start.ToString('yyyy-MM-ddTHH:mm:ss'))</StartBoundary>
      <ScheduleByDay>
        <DaysInterval>1</DaysInterval>
      </ScheduleByDay>
    </CalendarTrigger>
"@
    $desc = "Ежедневное напоминание в ${Daily}: $Title"
}
else {
    if ($At -le (Get-Date)) {
        Write-Warning "Указанное время $($At.ToString('yyyy-MM-dd HH:mm')) уже прошло — задача сработает при следующей проверке (StartWhenAvailable)."
    }

    $trigger = @"
    <TimeTrigger>
      <Enabled>true</Enabled>
      <StartBoundary>$($At.ToString('yyyy-MM-ddTHH:mm:ss'))</StartBoundary>
    </TimeTrigger>
"@
    $desc = "Напоминание на $($At.ToString('yyyy-MM-dd HH:mm')): $Title"
}

$xml = New-TaskXml -TaskName $Name -TriggerXml $trigger -Command $psExe `
                   -Arguments $argLine -Description $desc

if ($DryRun) {
    Write-Output $xml
    return
}

# schtasks /XML требует файл в UTF-16 (Unicode)
$tmp = Join-Path $env:TEMP ("reminder-task-{0}.xml" -f [guid]::NewGuid().ToString('N'))
try {
    [System.IO.File]::WriteAllText($tmp, $xml, [System.Text.Encoding]::Unicode)

    $schtasksArgs = @('/Create', '/TN', $Name, '/XML', $tmp)
    if ($Force) { $schtasksArgs += '/F' }

    $output = & schtasks.exe @schtasksArgs 2>&1
    if ($LASTEXITCODE -ne 0) {
        throw ("schtasks не смог зарегистрировать задачу:`n{0}" -f ($output -join "`n"))
    }

    Write-Host "Задача '$Name' зарегистрирована."
    Write-Host ("Проверить:  schtasks /Query /TN `"{0}`" /V /FO LIST" -f $Name)
    Write-Host ("Или сейчас: schtasks /Run /TN `"{0}`"" -f $Name)
}
finally {
    if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
}
