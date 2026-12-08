#Requires -Version 5.1
<#
    Сквозная проверка минимального варианта на реальной Windows:
    реально ставим задачи в Планировщик, запускаем их, читаем результат и снимаем.

    Почему так: XML задачи можно проверить и юнит-тестами, но приёмку у самого
    Планировщика (схема, InteractiveToken, кодировка UTF-16) проверяет только он.

    Важно про этот файл: проверки идут через cmdlet'ы ScheduledTasks
    (Get-/Start-/Export-ScheduledTask), а не через schtasks.exe. Причина — Pester 5
    выставляет $ErrorActionPreference='Stop', и любая запись stderr от нативной
    команды (например, «задачи нет») превращается в исключение. Сам продукт при
    этом использует именно schtasks.exe — ради совместимости с PowerShell 2.0 на
    Windows 7.
#>

BeforeAll {
    $script:SimplePs1 = Join-Path (Split-Path -Parent $PSScriptRoot) 'simple/Reminder.ps1'
    $script:TaskNames = 'Reminder-Cameras', 'Reminder-Heating'
}

Describe 'simple/Reminder.ps1 — реальный Планировщик' {

    AfterAll {
        & $script:SimplePs1 -Remove | Out-Null
    }

    It 'печатает справку без параметров' {
        Test-Path -LiteralPath $script:SimplePs1 | Should -BeTrue

        $out = (& $script:SimplePs1) -join "`n"
        $out | Should -Match '08:55'
        $out | Should -Match '20:30'
        $out | Should -Match '-Install'
    }

    It 'ставит обе ежедневные задачи' {
        & $script:SimplePs1 -Install | Out-Null

        foreach ($name in $script:TaskNames) {
            { Get-ScheduledTask -TaskName $name -ErrorAction Stop } | Should -Not -Throw
        }
    }

    It 'Планировщик принял XML: триггер, вход, аргументы на месте' {
        $xml = [xml](Export-ScheduledTask -TaskName 'Reminder-Cameras')

        $xml.Task.Triggers.CalendarTrigger.ScheduleByDay.DaysInterval | Should -Be '1'
        $xml.Task.Triggers.CalendarTrigger.StartBoundary | Should -Match 'T08:55:00$'
        $xml.Task.Principals.Principal.LogonType | Should -Be 'InteractiveToken'
        $xml.Task.Actions.Exec.Arguments | Should -Match 'Reminder\.ps1'
        $xml.Task.Actions.Exec.Arguments | Should -Match 'Проверить камеры'
    }

    It 'задача реально запускается и завершается с кодом 0' {
        Start-ScheduledTask -TaskName 'Reminder-Cameras'

        $info = $null
        for ($i = 0; $i -lt 20; $i++) {
            Start-Sleep -Seconds 2
            $info = Get-ScheduledTaskInfo -TaskName 'Reminder-Cameras'
            # 267009 (0x41303) = задача ещё ни разу не запускалась
            if ($info.LastTaskResult -ne 267009 -and $info.LastRunTime -gt (Get-Date).AddMinutes(-2)) {
                break
            }
        }

        $info.LastTaskResult | Should -Be 0 -Because 'скрипт показа уведомления не должен падать'
    }

    It 'снимает задачи' {
        & $script:SimplePs1 -Remove | Out-Null

        foreach ($name in $script:TaskNames) {
            { Get-ScheduledTask -TaskName $name -ErrorAction Stop } | Should -Throw
        }
    }
}
