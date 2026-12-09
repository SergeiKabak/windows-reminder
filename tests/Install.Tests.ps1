#Requires -Version 5.1
<#
    Сквозная проверка установщика на реальной Windows: он сам проверяет окружение,
    ставит задачи, верифицирует их через Планировщик, показывает пробное
    уведомление и пишет отчёт — всё это и проверяем.

    Вывод ловится через 6>&1: Add-Line пишет Write-Host (в PowerShell 5+ это
    информационный поток), а основной артефакт для проверки — install-report.txt.
#>

BeforeAll {
    $script:Installer = Join-Path (Split-Path -Parent $PSScriptRoot) 'simple/Install-Reminder.ps1'
    $script:Target = Join-Path $env:TEMP ('ReminderInstall-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
}

AfterAll {
    & $script:Installer -Target $script:Target -Uninstall 6>&1 | Out-Null
    if (Test-Path -LiteralPath $script:Target) {
        Remove-Item -LiteralPath $script:Target -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Describe 'simple/Install-Reminder.ps1' {

    It 'ставит обе задачи, проверяет их и отчитывается' {
        $out = (& $script:Installer -Target $script:Target 6>&1 | Out-String)

        $out | Should -Match 'Проверка окружения'
        $out | Should -Match 'PowerShell:'
        $out | Should -Match 'Reminder-Cameras'
        $out | Should -Match 'Reminder-Heating'
        $out | Should -Match 'Установлено'

        $LASTEXITCODE | Should -Be 0 -Because 'успешная установка возвращает 0'

        Get-ScheduledTask -TaskName 'Reminder-Cameras' -ErrorAction Stop | Should -Not -BeNullOrEmpty
        Get-ScheduledTask -TaskName 'Reminder-Heating' -ErrorAction Stop | Should -Not -BeNullOrEmpty
    }

    It 'самопроверка не находит проблем в установленных задачах' {
        $out = (& $script:Installer -Target $script:Target -WhatIfCheck 6>&1 | Out-String)

        $out | Should -Match 'Обе задачи стоят и настроены верно'
        $out | Should -Not -Match '\[!!\]'
    }

    It 'кладёт скрипт, установщик и отчёт' {
        Test-Path -LiteralPath (Join-Path $script:Target 'Reminder.ps1') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $script:Target 'Install-Reminder.ps1') | Should -BeTrue

        $report = Join-Path $script:Target 'install-report.txt'
        Test-Path -LiteralPath $report | Should -BeTrue

        $text = Get-Content -LiteralPath $report -Raw
        $text | Should -Match 'Отчёт установки напоминаний'
        $text | Should -Match 'InteractiveToken'
    }

    It 'сообщает о неверном времени и возвращает код 1, а не падает молча' {
        $out = (& $script:Installer -Target $script:Target -Cameras '25:99' 6>&1 | Out-String)

        $out | Should -Match '\[!!\]'
        $out | Should -Match 'Проблем'
        $LASTEXITCODE | Should -Be 1

        # возвращаем корректное состояние для остальных проверок
        & $script:Installer -Target $script:Target 6>&1 | Out-Null
        $LASTEXITCODE | Should -Be 0
    }

    It '-Uninstall снимает задачи и файлы' {
        & $script:Installer -Target $script:Target -Uninstall 6>&1 | Out-Null

        { Get-ScheduledTask -TaskName 'Reminder-Cameras' -ErrorAction Stop } | Should -Throw
        { Get-ScheduledTask -TaskName 'Reminder-Heating' -ErrorAction Stop } | Should -Throw
        Test-Path -LiteralPath (Join-Path $script:Target 'Reminder.ps1') | Should -BeFalse
    }
}
