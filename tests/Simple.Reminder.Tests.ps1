#Requires -Version 5.1
<#
    Сквозная проверка минимального варианта на реальной Windows:
    реально ставим задачи в Планировщик, запускаем их, читаем результат и снимаем.

    Зачем так: XML задачи можно проверить и моками, но приёмку у schtasks
    (элементы Principals/Settings, InteractiveToken, кодировка UTF-16) проверяет
    только сам Планировщик. Поэтому в CI это делается по-настоящему.

    Проверка «задача отработала» — через LastTaskResult (0 = успех).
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
            # 2>$null, а не 2>&1: Pester 5 ставит $ErrorActionPreference='Stop',
            # и запись в stderr через 2>&1 превращается в исключение
            $null = schtasks.exe /Query /TN $name /FO LIST 2>$null
            $LASTEXITCODE | Should -Be 0 -Because "задача $name должна существовать"
        }
    }

    It 'Планировщик принял XML: триггер, вход, аргументы на месте' {
        $out = (schtasks.exe /Query /TN 'Reminder-Cameras' /XML 2>$null) -join "`n"
        $xml = [xml]$out

        $xml.Task.Triggers.CalendarTrigger.ScheduleByDay.DaysInterval | Should -Be '1'
        $xml.Task.Principals.Principal.LogonType | Should -Be 'InteractiveToken'
        $xml.Task.Actions.Exec.Arguments | Should -Match 'Reminder\.ps1'
        $xml.Task.Actions.Exec.Arguments | Should -Match 'Проверить камеры'
    }

    It 'задача реально запускается и завершается с кодом 0' {
        # /Run — принудительный запуск, не дожидаясь 08:55
        $null = schtasks.exe /Run /TN 'Reminder-Cameras' 2>$null
        $LASTEXITCODE | Should -Be 0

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
            # 2>$null, а не 2>&1: Pester 5 ставит $ErrorActionPreference='Stop',
            # и запись в stderr через 2>&1 превращается в исключение
            $null = schtasks.exe /Query /TN $name /FO LIST 2>$null
            $LASTEXITCODE | Should -Not -Be 0 -Because "задача $name должна быть удалена"
        }
    }
}
