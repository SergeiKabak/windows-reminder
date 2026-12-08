#Requires -Version 5.1
<#
    Проверка «без глаз»: тост не просто вызван, а реально доставлен системе.

    Как это ловится программно: Windows 10/11 хранит тосты приложения в истории
    Action Center, и её можно прочитать по AUMID —
        ToastNotificationManager.History.GetHistory(appId)
    Если тост принят, в истории появляется элемент. Это единственная доступная
    из CI проверка «уведомление дошло», без скриншотов и UI-автоматизации.

    Ограничение честности: «тост принят» != «человек его увидел». Фокус-ассистент,
    «Не беспокоить» и политики могут убрать баннер — сама доставка при этом есть.
#>

BeforeAll {
    $script:SimplePs1 = Join-Path (Split-Path -Parent $PSScriptRoot) 'simple/Reminder.ps1'

    $props = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    if ($props.PSObject.Properties['CurrentBuildNumber']) {
        $script:Build = [int]$props.CurrentBuildNumber
    }
    else {
        $script:Build = [int][System.Environment]::OSVersion.Version.Build
    }

    # свой AUMID на каждый прогон, чтобы не путаться с историей других приложений
    $script:AppId = 'Reminder.CiTest.' + [guid]::NewGuid().ToString('N').Substring(0, 8)
}

Describe 'Доставка тоста в историю уведомлений' {

    It 'Show() регистрирует тост в истории для своего AUMID' {
        if ($script:Build -lt 10240) {
            Set-ItResult -Skipped -Because 'история тостов есть только на Windows 10+'
            return
        }

        if ($PSVersionTable.PSEdition -eq 'Core') {
            # В pwsh 7 нет WinRT-проекции (, ContentType=WindowsRuntime) — типов
            # Windows.UI.Notifications там просто не существует. Проверяем под 5.1.
            Set-ItResult -Skipped -Because 'WinRT-проекция доступна только в Windows PowerShell 5.1'
            return
        }

        & $script:SimplePs1 -Show -Text 'CI: проверка доставки' -Title 'CI' -AppId $script:AppId

        Start-Sleep -Seconds 3

        [void][Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime]
        $history = [Windows.UI.Notifications.ToastNotificationManager]::History
        $items = $history.GetHistory($script:AppId)

        $items.Count | Should -BeGreaterThan 0 -Because 'тост должен попасть в Action Center'

        $history.Clear($script:AppId)
    }
}
