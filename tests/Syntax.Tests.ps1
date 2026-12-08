#Requires -Version 5.1
<#
    Гейт синтаксиса: парсим все .ps1 репозитория штатным парсером PowerShell.

    Зачем: синтаксическая ошибка — это то, что нельзя проверить «глазами», и она
    ломает файл целиком. Реальный случай из этого репозитория: строка
    "Ежедневное напоминание в $Daily: $Title" — PowerShell читает "$Daily:"
    как drive-квалификатор и не парсит файл вообще (ни -At, ни -Daily).

    Тест не требует Windows: работает и на ubuntu-раннере в pwsh, поэтому
    падает за секунды и не ждёт Windows-машину.
#>

BeforeDiscovery {
    $repoRoot = Split-Path -Parent $PSScriptRoot
    $script:Ps1Files = @(
        Get-ChildItem -Path $repoRoot -Filter *.ps1 -Recurse -File |
            Where-Object { $_.FullName -notmatch '[\\/](bin|obj|\.git)[\\/]' } |
            Select-Object -ExpandProperty FullName
    )
}

Describe 'Синтаксис всех .ps1' {

    # Переменные из BeforeDiscovery живут только на этапе discovery, поэтому
    # список для этой проверки пересобираем на месте.
    It 'нашёл файлы для проверки' {
        $files = @(
            Get-ChildItem -Path (Split-Path -Parent $PSScriptRoot) -Filter *.ps1 -Recurse -File |
                Where-Object { $_.FullName -notmatch '[\\/](bin|obj|\.git)[\\/]' }
        )
        $files.Count | Should -BeGreaterThan 0
    }

    It 'парсится без ошибок: <_>' -ForEach $script:Ps1Files {
        $tokens = $null
        $errors = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile($_, [ref]$tokens, [ref]$errors)

        $messages = @($errors | ForEach-Object { "строка $($_.Extent.StartLineNumber): $($_.Message)" })
        $messages -join '; ' | Should -BeNullOrEmpty
    }
}
