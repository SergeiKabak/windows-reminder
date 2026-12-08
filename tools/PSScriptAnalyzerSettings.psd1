@{
    # PSScriptAnalyzer: проверяем совместимость синтаксиса с тем, что реально
    # стоит на целевых машинах. Windows 7 = PowerShell 2.0, Windows 10/11 = 5.1.
    # Это единственный способ поймать «работает у меня в pwsh 7, падает на Win7»
    # без самой Windows 7.
    Rules = @{
        PSUseCompatibleSyntax = @{
            Enable         = $true
            TargetVersions = @('2.0', '5.1')
        }
    }
}
