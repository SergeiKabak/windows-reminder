#Requires -Version 5.1
<#
    Тесты движка напоминаний (Pester 5).

    Локальный запуск на Windows:
        Install-Module Pester -RequiredVersion 5.7.1 -Force -Scope CurrentUser
        Invoke-Pester -Path .\tests -Output Detailed

    Тесты намеренно не показывают уведомления: используется -DryRun,
    который только сообщает выбранный способ и сгенерированный XML.

    Про skip по версии ОС: параметр -Skip: у It вычисляется на этапе discovery,
    то есть до BeforeAll, поэтому там версия ОС всегда $null. Отсюда —
    Set-ItResult -Skipped внутри тела теста.
#>

BeforeAll {
    $script:RepoRoot = Split-Path -Parent $PSScriptRoot
    $script:ShowPs1 = Join-Path $script:RepoRoot 'powershell/Show-Reminder.ps1'
    $script:RegPs1 = Join-Path $script:RepoRoot 'powershell/Register-Reminder.ps1'

    $props = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    if ($props.PSObject.Properties['CurrentBuildNumber']) {
        $script:Build = [int]$props.CurrentBuildNumber
    }
    else {
        $script:Build = [int][System.Environment]::OSVersion.Version.Build
    }
}

Describe 'Определение версии ОС' {

    It 'build читается из реестра' {
        Write-Host ("Windows build: {0} (PowerShell {1})" -f $script:Build, $PSVersionTable.PSVersion)
        $script:Build | Should -BeGreaterThan 7600
    }
}

Describe 'Show-Reminder.ps1' {

    It 'DryRun отрабатывает без побочных эффектов' {
        Test-Path -LiteralPath $script:ShowPs1 | Should -BeTrue

        $out = & $script:ShowPs1 -Text 'CI: проверка' -Title 'CI' -DryRun
        ($out -join "`n") | Should -Match 'MODE=(toast|balloon)'
    }

    It 'Win10 1703+ формирует ToastGeneric со scenario=reminder' {
        if ($script:Build -lt 15063) {
            Set-ItResult -Skipped -Because "build $($script:Build) < 15063"
            return
        }

        $out = (& $script:ShowPs1 -Text 'CI' -Title 'CI' -DryRun) -join "`n"
        $out | Should -Match 'ToastGeneric'
        $out | Should -Match 'scenario="reminder"'
    }

    It 'Win8/8.1 формирует ToastText02' {
        if (-not ($script:Build -ge 9200 -and $script:Build -lt 10240)) {
            Set-ItResult -Skipped -Because "build $($script:Build) — это не Win8/8.1"
            return
        }

        $out = (& $script:ShowPs1 -Text 'CI' -Title 'CI' -DryRun) -join "`n"
        $out | Should -Match 'ToastText02'
    }

    It 'ForceBalloon выбирает balloon на любой ОС' {
        $out = (& $script:ShowPs1 -Text 'CI' -DryRun -ForceBalloon) -join "`n"
        $out | Should -Match 'MODE=balloon'
    }

    It 'экранирует XML-спецсимволы в тексте тоста' {
        $out = (& $script:ShowPs1 -Text 'a & b < c' -Title 'x & y' -DryRun) -join "`n"
        if ($out -match 'MODE=balloon') {
            Set-ItResult -Skipped -Because 'на этой ОС используется balloon, XML не формируется'
            return
        }

        $out | Should -Match 'a &amp; b &lt; c'
        $out | Should -Match 'x &amp; y'
    }
}

Describe 'Register-Reminder.ps1' {

    It 'генерирует валидный XML одноразовой задачи' {
        $out = & $script:RegPs1 -At '2030-01-15 15:00' -Text 'Договор №42' -Title 'Созвон' -DryRun
        $xml = [xml]($out -join "`n")

        $xml.Task.Triggers.TimeTrigger.StartBoundary | Should -Be '2030-01-15T15:00:00'
        $xml.Task.Principals.Principal.LogonType | Should -Be 'InteractiveToken'
        $xml.Task.Settings.StartWhenAvailable | Should -Be 'true'
        $xml.Task.Settings.DisallowStartIfOnBatteries | Should -Be 'false'
        $xml.Task.Actions.Exec.Command | Should -Match 'powershell\.exe'
        $xml.Task.Actions.Exec.Arguments | Should -Match 'Show-Reminder\.ps1'
    }

    It 'экранирует спецсимволы в аргументах задачи' {
        $raw = (& $script:RegPs1 -At '2030-01-15 15:00' -Text 'a & b' -DryRun) -join "`n"
        $raw | Should -Match '&amp;'
        ([xml]$raw).Task.Actions.Exec.Arguments | Should -Match 'a & b'
    }

    It 'daily-режим даёт CalendarTrigger с DaysInterval=1' {
        $xml = [xml]((& $script:RegPs1 -Daily '09:30' -Text 'Стендап' -DryRun) -join "`n")
        $xml.Task.Triggers.CalendarTrigger.ScheduleByDay.DaysInterval | Should -Be '1'
        $xml.Task.Triggers.CalendarTrigger.StartBoundary | Should -Match 'T09:30:00$'
    }

    It 'в триггере Enabled идёт перед StartBoundary (xs:sequence)' {
        # Единственное место, где порядок элементов в XSD обязателен.
        $once = [xml]((& $script:RegPs1 -At '2030-01-15 15:00' -Text 'b' -DryRun) -join "`n")
        $onceNames = @($once.Task.Triggers.TimeTrigger.ChildNodes | ForEach-Object { $_.LocalName })
        [array]::IndexOf($onceNames, 'Enabled') | Should -BeLessThan ([array]::IndexOf($onceNames, 'StartBoundary'))

        $daily = [xml]((& $script:RegPs1 -Daily '09:30' -Text 'b' -DryRun) -join "`n")
        $dailyNames = @($daily.Task.Triggers.CalendarTrigger.ChildNodes | ForEach-Object { $_.LocalName })
        [array]::IndexOf($dailyNames, 'Enabled') | Should -BeLessThan ([array]::IndexOf($dailyNames, 'StartBoundary'))
    }

    It 'отвергает неверный формат -Daily' {
        { & $script:RegPs1 -Daily '25:99' -Text 'x' -DryRun } | Should -Throw
    }

    It 'текст напоминания попадает в XML без потерь' {
        $xml = [xml]((& $script:RegPs1 -At '2030-01-15 15:00' -Text 'Позвонить в банк' -DryRun) -join "`n")
        $xml.Task.Actions.Exec.Arguments | Should -Match 'Позвонить в банк'
    }
}

Describe 'Комплект поставки' {

    It 'все точки входа на месте' {
        foreach ($f in @(
                'powershell/Show-Reminder.ps1'
                'powershell/Register-Reminder.ps1'
                'powershell/Unregister-Reminder.ps1'
                'bat/Reminder.bat'
                'bat/Schedule-Reminder.bat'
                'vbs/Show-Reminder.vbs'
                'README.md'
            )) {
            Join-Path $script:RepoRoot $f | Should -Exist
        }
    }
}
