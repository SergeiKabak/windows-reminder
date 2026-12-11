#Requires -Version 5.1
<#
    Проверка диагностики: она должна собрать факты и записать отчёт.
    Каналы показа (-Test) в CI не гоняем — это модальные окна.
#>

BeforeAll {
    $script:Diag = Join-Path (Split-Path -Parent $PSScriptRoot) 'simple/Diagnose-Reminder.ps1'
    $script:Report = Join-Path $env:TEMP ('diag-' + [guid]::NewGuid().ToString('N').Substring(0, 8) + '.txt')
}

AfterAll {
    if (Test-Path -LiteralPath $script:Report) { Remove-Item -LiteralPath $script:Report -Force }
}

Describe 'simple/Diagnose-Reminder.ps1' {

    It 'собирает факты по всем разделам' {
        $out = (& $script:Diag -ReportPath $script:Report) -join "`n"

        $out | Should -Match 'Окружение'
        $out | Should -Match 'explorer'
        $out | Should -Match 'Настройки уведомлений'
        $out | Should -Match 'Задачи в Планировщике'
        $out | Should -Match 'Журнал Планировщика'
        $out | Should -Match 'Итог'

        $LASTEXITCODE | Should -Be 0
    }

    It 'пишет отчёт в файл' {
        Test-Path -LiteralPath $script:Report | Should -BeTrue

        $text = Get-Content -LiteralPath $script:Report -Raw
        $text | Should -Match 'PowerShell:'
        $text | Should -Match 'Reminder-Cameras'
    }

    It 'без -Test не показывает окон и напоминает про -Test' {
        $out = (& $script:Diag -ReportPath $script:Report) -join "`n"
        $out | Should -Match 'Тесты каналов не запускались'
    }
}
