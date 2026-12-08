#Requires -Version 5.1
<#
    Сквозная проверка минимального варианта: реально ставим задачи в Планировщик
    и снимаем их. Именно этот путь использует пользователь, поэтому проверяем
    его целиком — XML задачи, schtasks и удаление.
#>

BeforeAll {
    $script:SimplePs1 = Join-Path (Split-Path -Parent $PSScriptRoot) 'simple/Reminder.ps1'
    $script:TaskNames = 'Reminder-Cameras', 'Reminder-Heating'
}

Describe 'simple/Reminder.ps1' {

    AfterAll {
        & $script:SimplePs1 -Remove | Out-Null
    }

    It 'скрипт на месте и печатает справку без параметров' {
        Test-Path -LiteralPath $script:SimplePs1 | Should -BeTrue

        $out = (& $script:SimplePs1) -join "`n"
        $out | Should -Match '08:55'
        $out | Should -Match '20:30'
        $out | Should -Match '-Install'
    }

    It 'ставит обе ежедневные задачи' {
        & $script:SimplePs1 -Install | Out-Null

        foreach ($name in $script:TaskNames) {
            $null = schtasks.exe /Query /TN $name /FO LIST 2>&1
            $LASTEXITCODE | Should -Be 0 -Because "задача $name должна существовать"
        }
    }

    It 'задачи созданы с ежедневным триггером и интерактивным входом' {
        $out = (schtasks.exe /Query /TN 'Reminder-Cameras' /XML 2>&1) -join "`n"
        $xml = [xml]$out

        $xml.Task.Triggers.CalendarTrigger.ScheduleByDay.DaysInterval | Should -Be '1'
        $xml.Task.Principals.Principal.LogonType | Should -Be 'InteractiveToken'
        $xml.Task.Actions.Exec.Arguments | Should -Match 'Reminder\.ps1'
        $xml.Task.Actions.Exec.Arguments | Should -Match 'Проверить камеры'
    }

    It 'снимает задачи' {
        & $script:SimplePs1 -Remove | Out-Null

        foreach ($name in $script:TaskNames) {
            $null = schtasks.exe /Query /TN $name /FO LIST 2>&1
            $LASTEXITCODE | Should -Not -Be 0 -Because "задача $name должна быть удалена"
        }
    }
}
