#Requires -Version 5.1
<#
    Юнит-тесты минимального варианта — без Планировщика и без показа уведомлений.

    Работают за счёт того, что simple/Reminder.ps1 при dot-source ничего не делает
    (защита `if ($MyInvocation.InvocationName -eq '.') { return }`), поэтому его
    функции можно дёргать напрямую и проверять чистую логику: XML задачи,
    XML тоста, выбор способа показа.
#>

BeforeAll {
    . (Join-Path (Split-Path -Parent $PSScriptRoot) 'simple/Reminder.ps1')
    $script:SimplePs1 = Join-Path (Split-Path -Parent $PSScriptRoot) 'simple/Reminder.ps1'
}

Describe 'New-TaskXml — XML задачи, без Планировщика' {

    It 'даёт валидный XML с ежедневным триггером' {
        $xml = [xml](New-TaskXml -Name 'Reminder-Cameras' -Time '08:55' `
                -Title 'Проверка камер' -Text 'Проверить камеры')

        $xml.Task.Triggers.CalendarTrigger.ScheduleByDay.DaysInterval | Should -Be '1'
        $xml.Task.Triggers.CalendarTrigger.StartBoundary | Should -Match 'T08:55:00$'
        $xml.Task.Principals.Principal.LogonType | Should -Be 'InteractiveToken'
        $xml.Task.Settings.StartWhenAvailable | Should -Be 'true'
        $xml.Task.Settings.DisallowStartIfOnBatteries | Should -Be 'false'
        $xml.Task.Actions.Exec.Command | Should -Match 'powershell\.exe'
        $xml.Task.Actions.Exec.Arguments | Should -Match '-File ".*Reminder\.ps1"'
    }

    It 'время 20:30 попадает в триггер как есть' {
        $xml = [xml](New-TaskXml -Name 'Reminder-Heating' -Time '20:30' `
                -Title 'Отключение приборов' -Text 'Отключить электроприборы и отопление')

        $xml.Task.Triggers.CalendarTrigger.StartBoundary | Should -Match 'T20:30:00$'
        $xml.Task.Actions.Exec.Arguments | Should -Match 'Отключить электроприборы и отопление'
    }

    It 'в триггере Enabled идёт перед StartBoundary (xs:sequence)' {
        # triggerBaseType в XSD объявлен через xs:sequence: Enabled, StartBoundary,
        # EndBoundary, Repetition. В другом порядке schtasks отвечает
        # "The task XML contains an unexpected node".
        $xml = [xml](New-TaskXml -Name 'n' -Time '08:55' -Title 't' -Text 'b')
        $names = @($xml.Task.Triggers.CalendarTrigger.ChildNodes | ForEach-Object { $_.LocalName })

        [array]::IndexOf($names, 'Enabled') | Should -BeLessThan ([array]::IndexOf($names, 'StartBoundary'))
    }

    It 'экранирует спецсимволы, чтобы XML не развалился' {
        $raw = New-TaskXml -Name 'n' -Time '08:55' -Title 'a & b' -Text 'c < d'

        $raw | Should -Match '&amp;'
        ([xml]$raw).Task.Actions.Exec.Arguments | Should -Match 'c < d'
    }
}

Describe 'New-ToastXml — разметка уведомления' {

    It 'Win10 1703+ даёт ToastGeneric со scenario=reminder' {
        $raw = New-ToastXml -Text 'Проверить камеры' -Title 'Проверка камер' -Build 26100

        $raw | Should -Match 'ToastGeneric'
        $raw | Should -Match 'scenario="reminder"'
    }

    It 'Win8/8.1 даёт ToastText02' {
        $raw = New-ToastXml -Text 'т' -Title 'з' -Build 9600

        $raw | Should -Match 'ToastText02'
        $raw | Should -Not -Match 'scenario="reminder"'
    }

    It 'экранирует текст тоста' {
        $raw = New-ToastXml -Text 'a & b < c' -Title 'x & y' -Build 26100

        $raw | Should -Match 'a &amp; b &lt; c'
        $raw | Should -Match 'x &amp; y'
        { [xml]$raw } | Should -Not -Throw
    }
}

Describe 'Выбор способа показа (-DryRun)' {

    It 'ForceBalloon всегда даёт balloon' {
        $out = (& $script:SimplePs1 -DryRun -ForceBalloon) -join "`n"
        $out | Should -Match 'MODE=balloon'
    }

    It '-Method Popup и -Method Balloon выбираются явно' {
        (& $script:SimplePs1 -DryRun -Method Popup) -join "`n" | Should -Match 'MODE=popup'
        (& $script:SimplePs1 -DryRun -Method Balloon) -join "`n" | Should -Match 'MODE=balloon'
    }

    It 'на Win10+ под Windows PowerShell 5.1 выбирается toast с ToastGeneric' {
        if ((Get-WindowsBuild) -lt 10240) {
            Set-ItResult -Skipped -Because 'раннер не Win10+'
            return
        }

        if ($PSVersionTable.PSEdition -eq 'Core') {
            # В pwsh 7 нет WinRT-проекции, поэтому Auto -> balloon. Это и проверяем.
            (& $script:SimplePs1 -DryRun) -join "`n" | Should -Match 'MODE=balloon'
            Set-ItResult -Skipped -Because 'в pwsh 7 Auto ожидаемо даёт balloon'
            return
        }

        $out = (& $script:SimplePs1 -DryRun -Text 'проверка' -Title 'проверка') -join "`n"
        $out | Should -Match 'MODE=toast'
        $out | Should -Match 'ToastGeneric'
    }

    It 'справка без параметров упоминает оба времени' {
        $out = (& $script:SimplePs1) -join "`n"
        $out | Should -Match '08:55'
        $out | Should -Match '20:30'
        $out | Should -Match '-Install'
    }
}
