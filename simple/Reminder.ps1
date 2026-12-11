<#
.SYNOPSIS
    Два ежедневных напоминания: 08:55 — проверка камер, 20:30 — отключить приборы и отопление.

.DESCRIPTION
    Один файл, без зависимостей и без сборки.

    Показ уведомления:
        Windows 7      -> balloon в области уведомлений
        Windows 8+     -> toast (Windows.UI.Notifications)

    Задачи ставятся в Планировщик на ежедневный триггер, поэтому работают дальше
    сами: скрипт больше запускать не нужно. Срабатывают только при входе
    пользователя в систему — иначе уведомление некому показать.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\Reminder.ps1 -Install

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\Reminder.ps1 -Show -Text "проверка связи"

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\Reminder.ps1 -Status
    powershell -ExecutionPolicy Bypass -File .\Reminder.ps1 -Remove
#>
[CmdletBinding()]
param(
    # Поставить оба напоминания в Планировщик
    [switch]$Install,

    # Снять оба напоминания
    [switch]$Remove,

    # Показать, стоят ли задачи и когда следующий запуск
    [switch]$Status,

    # Показать уведомление прямо сейчас (текст из -Text/-Title)
    [switch]$Show,

    [string]$Text = 'Проверка напоминаний',

    [string]$Title = 'Напоминание',

    # AppUserModelID приложения в тостах
    [string]$AppId = 'Reminder.App',

    # Всегда balloon, даже на Win10/11 (диагностика)
    [switch]$ForceBalloon,

    # Способ показа:
    #   Auto    — toast, с проверкой доставки; если не дошло — Popup (гарантированно видно)
    #   Toast   — только тост
    #   Balloon — только balloon в области уведомлений
    #   Popup   — WScript.Shell.Popup: модальное окно, которое нельзя «проглотить»
    #             политиками уведомлений, Focus Assist и т.п.
    [ValidateSet('Auto', 'Toast', 'Balloon', 'Popup')]
    [string]$Method = 'Auto',

    # Сколько секунд держать Popup (сам закроется)
    [int]$PopupSeconds = 60,

    # Только сообщить выбранный способ и XML, ничего не показывать (для тестов/CI)
    [switch]$DryRun,

    # Время ежедневных напоминаний (можно переопределить при -Install)
    [string]$Cameras = '08:55',
    [string]$Heating = '20:30'
)

$ErrorActionPreference = 'Stop'

# --------------------------------------------------------------- напоминания

$Reminders = @(
    @{ Name = 'Reminder-Cameras'; Time = $Cameras; Title = 'Проверка камер'
       Text = 'Проверить камеры' }
    @{ Name = 'Reminder-Heating'; Time = $Heating; Title = 'Отключение приборов'
       Text = 'Отключить электроприборы и отопление' }
)

$ScriptPath = $MyInvocation.MyCommand.Path
if (-not $ScriptPath) { $ScriptPath = $MyInvocation.MyCommand.Definition }
if ($ScriptPath) { $ScriptPath = [System.IO.Path]::GetFullPath($ScriptPath) }

$PowerShellExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'

# Текущий пользователь: SID надёжнее, чем DOMAIN\User (не зависит от локали/домена)
$CurrentUserSid = [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value

# ------------------------------------------------------------------- утилиты

function Get-WindowsBuild {
    # [Environment]::OSVersion на Win10+ без манифеста врёт, поэтому реестр
    $props = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue
    if ($props) {
        if ($props.PSObject.Properties['CurrentBuildNumber']) { return [int]$props.CurrentBuildNumber }
        if ($props.PSObject.Properties['CurrentBuild']) { return [int]$props.CurrentBuild }
    }
    return [int][System.Environment]::OSVersion.Version.Build
}

function Invoke-Schtasks {
    # schtasks пишет ошибки в stderr, а при $ErrorActionPreference='Stop' вместе
    # с 2>&1 это превращается в исключение. Поэтому на время вызова ослабляем
    # режим и смотрим на код возврата — например, «удалить несуществующую задачу».
    param([string[]]$Arguments)

    $previous = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $output = & schtasks.exe @Arguments 2>&1
        return @{ ExitCode = $LASTEXITCODE; Output = $output }
    }
    finally {
        $ErrorActionPreference = $previous
    }
}

function Quote([string]$Value) {
    # Экранирование под CommandLineToArgvW
    '"' + $Value.Replace('"', '\"') + '"'
}

# ------------------------------------------------------------------ показ

function Show-Balloon {
    param([string]$Text, [string]$Title, [int]$Seconds = 15)

    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing

    if ($Text.Length -gt 255) { $Text = $Text.Substring(0, 252) + '...' }

    $icon = New-Object System.Windows.Forms.NotifyIcon
    try {
        $icon.Icon = [System.Drawing.SystemIcons]::Information
        $icon.Text = 'Напоминание'
        $icon.Visible = $true
        $icon.BalloonTipTitle = $Title
        $icon.BalloonTipText = $Text
        $icon.BalloonTipIcon = [System.Windows.Forms.ToolTipIcon]::Info
        $icon.ShowBalloonTip($Seconds * 1000)

        # Баллон живёт, пока жив процесс
        Start-Sleep -Seconds ($Seconds + 2)
    }
    finally {
        $icon.Visible = $false
        $icon.Dispose()
    }
}

function Test-BalloonAllowed {
    # Политика «Turn off notification balloons» = EnableBalloonTips = 0
    $props = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Policies\Explorer' -ErrorAction SilentlyContinue
    if ($props -and $props.PSObject.Properties['EnableBalloonTips']) {
        return ([int]$props.EnableBalloonTips -ne 0)
    }
    return $true
}

function New-ToastXml {
    param([string]$Text, [string]$Title, [int]$Build)

    $t = [System.Security.SecurityElement]::Escape($Title)
    $b = [System.Security.SecurityElement]::Escape($Text)

    if ($Build -ge 15063) {
        # Win10 1703+ / Win11: висит до реакции пользователя
        $xml = @"
<toast scenario="reminder">
  <visual>
    <binding template="ToastGeneric">
      <text>$t</text>
      <text>$b</text>
    </binding>
  </visual>
  <audio src="ms-winsoundevent:Notification.Reminder" />
</toast>
"@
    }
    else {
        # Win8 / 8.1
        $xml = @"
<toast>
  <visual>
    <binding template="ToastText02">
      <text id="1">$t</text>
      <text id="2">$b</text>
    </binding>
  </visual>
</toast>
"@
    }

    return $xml
}

function Show-Toast {
    param([string]$Text, [string]$Title, [int]$Build)

    [void][Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime]
    [void][Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime]

    $xml = New-ToastXml -Text $Text -Title $Title -Build $Build

    $doc = New-Object Windows.Data.Xml.Dom.XmlDocument
    $doc.LoadXml($xml)
    $toast = New-Object Windows.UI.Notifications.ToastNotification $doc
    [Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier($AppId).Show($toast)
}

function Show-Popup {
    # Модальное окно через WScript.Shell. В отличие от тоста его не может убрать
    # Focus Assist, настройки уведомлений или отсутствие AUMID-ярлыка.
    # 64 = значок «i»; добавьте 4096, если нужно системно-модальное окно.
    param([string]$Text, [string]$Title, [int]$Seconds = 60)

    if ($Seconds -lt 5) { $Seconds = 60 }
    $shell = New-Object -ComObject WScript.Shell
    [void]$shell.Popup($Text, $Seconds, $Title, 64)
}

function Test-ToastDelivered {
    # Показывает тост и проверяет, что он реально попал в историю уведомлений.
    # Возвращает $true, если подтвердить не удалось (Win8/8.1) — тогда доверяем.
    param([string]$Text, [string]$Title, [int]$Build)

    if ($Build -lt 10240) {
        Show-Toast -Text $Text -Title $Title -Build $Build
        return $true
    }

    try {
        [void][Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime]
        $history = [Windows.UI.Notifications.ToastNotificationManager]::History
        $history.Clear($AppId)

        Show-Toast -Text $Text -Title $Title -Build $Build
        Start-Sleep -Seconds 2

        if ($history.GetHistory($AppId).Count -gt 0) { return $true }
        Write-Warning 'Тост не появился в истории уведомлений.'
        return $false
    }
    catch {
        Write-Warning ('Не удалось проверить доставку тоста: {0}' -f $_.Exception.Message)
        return $true
    }
}

function Resolve-Method {
    param([int]$Build)

    if ($Method -ne 'Auto') { return $Method.ToLowerInvariant() }

    if ($ForceBalloon) { return 'balloon' }
    if ($Build -lt 9200) {
        # Win7: баллон, но если политика его запрещает — Popup
        if (Test-BalloonAllowed) { return 'balloon' }
        return 'popup'
    }
    # pwsh 7: WinRT-проекции нет
    if ($PSVersionTable.PSEdition -eq 'Core') { return 'balloon' }
    return 'toast'
}

function Show-Notification {
    param([string]$Text, [string]$Title)

    $build = Get-WindowsBuild
    $resolved = Resolve-Method -Build $build
    Write-Verbose ('Способ показа: {0} (Method={1})' -f $resolved, $Method)

    switch ($resolved) {
        'popup' {
            Show-Popup -Text $Text -Title $Title -Seconds $PopupSeconds
            return
        }
        'balloon' {
            Show-Balloon -Text $Text -Title $Title
            return
        }
        'toast' {
            try {
                $delivered = (Test-ToastDelivered -Text $Text -Title $Title -Build $build)
            }
            catch {
                Write-Warning ('Toast упал: {0}' -f $_.Exception.Message)
                $delivered = $false
            }

            if (-not $delivered -and $Method -eq 'Auto') {
                # Тост не дошёл (AUMID без ярлыка, «Не беспокоить», политика) —
                # показываем то, что нельзя подавить молча.
                Write-Warning 'Перехожу на Popup — он появится в любом случае.'
                Show-Popup -Text $Text -Title $Title -Seconds $PopupSeconds
            }
            return
        }
    }
}

# -------------------------------------------------------------- планировщик

function New-TaskXml {
    param([string]$Name, [string]$Time, [string]$Title, [string]$Text)

    if (-not $ScriptPath) {
        throw 'Не удалось определить путь к скрипту. Запускайте через -File .\Reminder.ps1'
    }

    $argLine = @(
        '-NoProfile', '-Sta', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden'
        '-File', (Quote $ScriptPath)
        '-Show', '-Title', (Quote $Title), '-Text', (Quote $Text), '-AppId', (Quote $AppId)
    ) -join ' '

    # ВАЖНО: порядок элементов ниже — это порядок из XSD Планировщика
    # (taskType: RegistrationInfo, Triggers, Settings, Principals, Actions).
    # При другом порядке schtasks отвечает "The task XML contains an unexpected node".
    $start = (Get-Date).Date.AddHours([int]$Time.Substring(0, 2)).AddMinutes([int]$Time.Substring(3, 2))
    if ($start -lt (Get-Date)) { $start = $start.AddDays(1) }

    $startText = $start.ToString('yyyy-MM-ddTHH:mm:ss')
    $desc = "Ежедневно в ${Time}: $Title"

    return @"
<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.2" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo>
    <Author>Reminder</Author>
    <Description>$([System.Security.SecurityElement]::Escape($desc))</Description>
  </RegistrationInfo>
  <Triggers>
    <CalendarTrigger>
      <Enabled>true</Enabled>
      <StartBoundary>$startText</StartBoundary>
      <ScheduleByDay>
        <DaysInterval>1</DaysInterval>
      </ScheduleByDay>
    </CalendarTrigger>
  </Triggers>
  <Settings>
    <AllowStartOnDemand>true</AllowStartOnDemand>
    <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
    <StartWhenAvailable>true</StartWhenAvailable>
    <Enabled>true</Enabled>
    <Hidden>false</Hidden>
    <ExecutionTimeLimit>PT5M</ExecutionTimeLimit>
    <Priority>7</Priority>
    <RunOnlyIfIdle>false</RunOnlyIfIdle>
  </Settings>
  <Principals>
    <Principal id="Author">
      <UserId>$([System.Security.SecurityElement]::Escape($CurrentUserSid))</UserId>
      <LogonType>InteractiveToken</LogonType>
      <RunLevel>LeastPrivilege</RunLevel>
    </Principal>
  </Principals>
  <Actions Context="Author">
    <Exec>
      <Command>$([System.Security.SecurityElement]::Escape($PowerShellExe))</Command>
      <Arguments>$([System.Security.SecurityElement]::Escape($argLine))</Arguments>
    </Exec>
  </Actions>
</Task>
"@
}

function Install-Reminders {
    foreach ($r in $Reminders) {
        if ($r.Time -notmatch '^([01]?\d|2[0-3]):[0-5]\d$') {
            throw ('Неверное время "{0}" для {1}: нужно HH:mm' -f $r.Time, $r.Name)
        }
        $xml = New-TaskXml -Name $r.Name -Time $r.Time -Title $r.Title -Text $r.Text

        # schtasks /XML принимает только UTF-16
        $tmp = Join-Path $env:TEMP ($r.Name + '.xml')
        [System.IO.File]::WriteAllText($tmp, $xml, [System.Text.Encoding]::Unicode)

        try {
            $result = Invoke-Schtasks @('/Create', '/TN', $r.Name, '/XML', $tmp, '/F')
            if ($result.ExitCode -ne 0) {
                throw ('schtasks вернул {0}: {1}' -f $result.ExitCode, ($result.Output -join ' '))
            }
        }
        finally {
            Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        }

        Write-Host ('[OK]   {0} — ежедневно в {1} — "{2}"' -f $r.Name, $r.Time, $r.Text)
    }
    Write-Host ''
    Write-Host 'Готово. Проверить:  .\Reminder.ps1 -Status   (или schtasks /Query /TN Reminder-Cameras /V /FO LIST)'
}

function Remove-Reminders {
    foreach ($r in $Reminders) {
        $result = Invoke-Schtasks @('/Delete', '/TN', $r.Name, '/F')
        if ($result.ExitCode -eq 0) { Write-Host ('[DEL]  {0}' -f $r.Name) }
        else { Write-Host ('[--]   {0} не было' -f $r.Name) }
    }
}

function Get-ReminderStatus {
    try { Show-Notification -Text 'Проверка связи: уведомления работают' -Title 'Напоминания' }
    catch { Write-Warning ('Проверочное уведомление не показалось: {0}' -f $_.Exception.Message) }

    Write-Host ''
    foreach ($r in $Reminders) {
        $result = Invoke-Schtasks @('/Query', '/TN', $r.Name, '/FO', 'LIST')
        if ($result.ExitCode -eq 0) {
            Write-Host ('[есть] {0} — ежедневно в {1}' -f $r.Name, $r.Time)
            $result.Output | Where-Object { $_ -match '\d\d:\d\d' } | ForEach-Object { Write-Host ('       ' + $_.Trim()) }
        }
        else {
            Write-Host ('[нет]  {0} — не установлено' -f $r.Name)
        }
    }
}

function Show-Usage {
    # Write-Output, а не Write-Host: текст должен попадать в конвейер,
    # иначе его не увидеть ни в тестах, ни в перенаправлении вывода.
    Write-Output @'
Reminder.ps1 — два ежедневных напоминания:
    08:55  проверка камер
    20:30  отключение электроприборов и отопления

    powershell -ExecutionPolicy Bypass -File .\Reminder.ps1 -Install   поставить в Планировщик
    powershell -ExecutionPolicy Bypass -File .\Reminder.ps1 -Status    проверить (и показать тестовое уведомление)
    powershell -ExecutionPolicy Bypass -File .\Reminder.ps1 -Remove    снять задачи
    powershell -ExecutionPolicy Bypass -File .\Reminder.ps1 -Show -Text "текст" -Title "заголовок"

Windows 7 — balloon в области уведомлений, Windows 8+ — toast.
'@
}

# ------------------------------------------------------------------ действия

# При dot-source (. .\Reminder.ps1) ничего не выполняем: так файл можно
# подключить в тестах и дёргать его функции по отдельности.
if ($MyInvocation.InvocationName -eq '.') { return }

if ($DryRun) {
    $build = Get-WindowsBuild
    $resolved = Resolve-Method -Build $build

    Write-Output ('MODE=' + $resolved)
    if ($resolved -eq 'toast') {
        Write-Output (New-ToastXml -Text $Text -Title $Title -Build $build)
    }
    return
}

if ($Install) { Install-Reminders; return }
if ($Remove) { Remove-Reminders; return }
if ($Status) { Get-ReminderStatus; return }
if ($Show) { Show-Notification -Text $Text -Title $Title; return }

Show-Usage
