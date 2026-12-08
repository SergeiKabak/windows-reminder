<#
.SYNOPSIS
    Показывает нативное уведомление Windows (7 / 8 / 8.1 / 10 / 11).

.DESCRIPTION
    Windows 7            -> balloon tip в области уведомлений (Shell_NotifyIcon / NotifyIcon)
    Windows 8 / 8.1      -> toast, шаблон ToastText02 (нужен ярлык с AppUserModel.ID)
    Windows 10 / 11      -> toast, шаблон ToastGeneric, scenario="reminder"

    Если -At задано в будущем, скрипт ждёт наступления времени (для длинных
    интервалов лучше Register-Reminder.ps1 — Планировщик задач).

.EXAMPLE
    Show-Reminder.ps1 -Title "Созвон" -Text "В 15:00 обсудить договор №42"

.EXAMPLE
    Show-Reminder.ps1 -At "2025-12-31 23:59" -Title "Год" -Text "Сверить акты"
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, Position = 0)]
    [string]$Text,

    [string]$Title = 'Напоминание',

    # Если указано — ждать наступления этого времени
    [datetime]$At = [datetime]::MinValue,

    # AppUserModelID: должен совпадать с ярлыком в меню «Пуск»
    [string]$AppId = 'Ozon.Reminder.App',

    # Имя ярлыка (и каталога) для AUMID
    [string]$AppName = 'Reminder',

    # Не создавать ярлык AUMID (если он уже есть или нельзя писать в «Пуск»)
    [switch]$NoShortcut,

    # Принудительно balloon даже на Win8+ (диагностика)
    [switch]$ForceBalloon,

    # Ничего не показывать: только сообщить выбранный способ и XML (для тестов/CI)
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'

# ---------------------------------------------------------------- утилиты

function Get-WindowsBuild {
    # [Environment]::OSVersion врёт на Win10+ без манифеста, поэтому реестр
    $key = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    $props = Get-ItemProperty -Path $key -ErrorAction SilentlyContinue
    if ($props) {
        if ($props.PSObject.Properties['CurrentBuildNumber']) {
            return [int]$props.CurrentBuildNumber
        }
        if ($props.PSObject.Properties['CurrentBuild']) {
            return [int]$props.CurrentBuild
        }
    }
    return [int][System.Environment]::OSVersion.Version.Build
}

function Get-ShortcutPath {
    param([string]$AppName)
    $startMenu = [System.Environment]::GetFolderPath('Programs')   # ...\Start Menu\Programs
    $dir = Join-Path $startMenu $AppName
    return (Join-Path $dir ($AppName + '.lnk'))
}

function Ensure-ToastAumid {
    <#
        Создаёт ярлык в меню «Пуск» и прописывает ему System.AppUserModel.ID.
        Без этого toast на Windows 8/8.1 не показывается вообще, а на Win10/11
        ломаются действия и группировка уведомлений.
    #>
    param([string]$AppId, [string]$AppName)

    $lnk = Get-ShortcutPath -AppName $AppName
    $dir = Split-Path -Parent $lnk
    if (-not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }

    # Цель ярлыка — сам PowerShell, чтобы ярлык был «валидным» для shell
    $target = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'

    $wsh = New-Object -ComObject WScript.Shell
    $sc = $wsh.CreateShortcut($lnk)
    $sc.TargetPath = $target
    $sc.Arguments = '-NoProfile -WindowStyle Hidden -Command "exit"'
    $sc.WorkingDirectory = Split-Path -Parent $target
    $sc.IconLocation = "$env:SystemRoot\System32\Shell32.dll,13"
    $sc.Description = 'Reminder notifications'
    $sc.Save()

    # Прописываем AppUserModel.ID через IPropertyStore
    if (-not ('Reminder.AumidHelper' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

namespace Reminder
{
    public static class AumidHelper
    {
        [StructLayout(LayoutKind.Sequential, Pack = 4)]
        private struct PropertyKey
        {
            public Guid FormatId;
            public int PropertyId;
        }

        [StructLayout(LayoutKind.Explicit)]
        private struct PropVariant
        {
            [FieldOffset(0)] public ushort VariantType;
            [FieldOffset(8)] public IntPtr PointerValue;
        }

        [ComImport]
        [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        [Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99")]
        private interface IPropertyStore
        {
            [PreserveSig] int GetCount(out uint propertyCount);
            [PreserveSig] int GetAt(uint propertyIndex, out PropertyKey key);
            [PreserveSig] int GetValue(ref PropertyKey key, out PropVariant value);
            [PreserveSig] int SetValue(ref PropertyKey key, ref PropVariant value);
            [PreserveSig] int Commit();
        }

        [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = false)]
        private static extern IPropertyStore SHGetPropertyStoreFromParsingName(
            [MarshalAs(UnmanagedType.LPWStr)] string path,
            IntPtr reserved,
            uint flags,
            [In] ref Guid riid);

        [DllImport("ole32.dll", PreserveSig = false)]
        private static extern void PropVariantClear(ref PropVariant value);

        private const uint GPS_READWRITE = 0x00000002;
        private const ushort VT_LPWSTR = 31;

        public static void SetAppUserModelId(string shortcutPath, string aumid)
        {
            Guid iid = new Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99");
            IPropertyStore store = null;
            PropVariant value = new PropVariant();
            value.VariantType = VT_LPWSTR;
            value.PointerValue = Marshal.StringToCoTaskMemUni(aumid);
            try
            {
                store = SHGetPropertyStoreFromParsingName(shortcutPath, IntPtr.Zero, GPS_READWRITE, ref iid);
                PropertyKey key = new PropertyKey();
                key.FormatId = new Guid("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3"); // PKEY_AppUserModel_ID
                key.PropertyId = 5;
                int hr = store.SetValue(ref key, ref value);
                if (hr != 0) Marshal.ThrowExceptionForHR(hr);
                hr = store.Commit();
                if (hr != 0) Marshal.ThrowExceptionForHR(hr);
            }
            finally
            {
                PropVariantClear(ref value);
                if (store != null && Marshal.IsComObject(store)) Marshal.ReleaseComObject(store);
            }
        }
    }
}
'@
    }

    try {
        [Reminder.AumidHelper]::SetAppUserModelId($lnk, $AppId)
        Write-Verbose "AUMID '$AppId' привязан к '$lnk'"
        return $true
    }
    catch {
        Write-Warning ("Не удалось создать ярлык AUMID: {0}" -f $_.Exception.Message)
        return $false
    }
}

# ---------------------------------------------------------------- Win7: balloon

function Show-TrayBalloon {
    param(
        [string]$Title,
        [string]$Text,
        [int]$TimeoutMs = 10000
    )

    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing

    # В balloon влезает максимум 255 символов
    $body = $Text
    if ($body.Length -gt 255) { $body = $body.Substring(0, 252) + '...' }

    # ToolTipText иконки — максимум 63 символа
    $tip = 'Напоминание'
    if ($tip.Length -gt 63) { $tip = $tip.Substring(0, 60) + '...' }

    $icon = New-Object System.Windows.Forms.NotifyIcon
    try {
        $icon.Icon = [System.Drawing.SystemIcons]::Information
        $icon.Text = $tip
        $icon.Visible = $true
        $icon.BalloonTipTitle = $Title
        $icon.BalloonTipText = $body
        $icon.BalloonTipIcon = [System.Windows.Forms.ToolTipIcon]::Info
        $icon.ShowBalloonTip($TimeoutMs)

        # Держим иконку живой, иначе баллон исчезнет вместе с процессом
        Start-Sleep -Milliseconds ($TimeoutMs + 2000)
    }
    finally {
        $icon.Visible = $false
        $icon.Dispose()
    }

    Write-Verbose 'Показан balloon tip (Windows 7).'
}

# ---------------------------------------------------------------- Win8+: toast

function New-ToastXml {
    param(
        [string]$Title,
        [string]$Text,
        [int]$Build
    )

    $t = [System.Security.SecurityElement]::Escape($Title)
    $b = [System.Security.SecurityElement]::Escape($Text)

    if ($Build -ge 10240) {
        # Windows 10 / 11: scenario="reminder" — тост висит до реакции пользователя
        $scenario = ''
        if ($Build -ge 15063) { $scenario = ' scenario="reminder"' }

        return @"
<toast$scenario>
  <visual>
    <binding template="ToastGeneric">
      <text>$t</text>
      <text>$b</text>
    </binding>
  </visual>
  <audio src="ms-winsoundevent:Notification.Reminder" />
</toast>
"@
    }

    # Windows 8 / 8.1: только старые шаблоны
    return @"
<toast>
  <visual>
    <binding template="ToastText02">
      <text id="1">$t</text>
      <text id="2">$b</text>
    </binding>
  </visual>
  <audio src="ms-winsoundevent:Notification.Default" />
</toast>
"@
}

function Show-WindowsToast {
    param(
        [string]$Title,
        [string]$Text,
        [string]$AppId,
        [int]$Build
    )

    # WinRT-типы доступны только на Windows 8+ и требуют PowerShell 3.0+
    if (-not ('Windows.UI.Notifications.ToastNotificationManager' -as [type])) {
        [void][Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime]
        [void][Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime]
    }

    $xml = New-ToastXml -Title $Title -Text $Text -Build $Build

    $doc = New-Object Windows.Data.Xml.Dom.XmlDocument
    $doc.LoadXml($xml)

    $toast = New-Object Windows.UI.Notifications.ToastNotification $doc
    $notifier = [Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier($AppId)

    # Если уведомления для приложения выключены (или их запретила политика) —
    # не делаем вид, что всё хорошо
    $setting = $notifier.Setting
    if ([string]$setting -ne 'Enabled') {
        Write-Warning "Toast отключён в системе (Setting=$setting). Fallback на balloon."
        Show-TrayBalloon -Title $Title -Text $Text
        return
    }

    $notifier.Show($toast)
    Write-Verbose "Показан toast (AUMID='$AppId', build=$Build)."
}

# ---------------------------------------------------------------- main

$build = Get-WindowsBuild
Write-Verbose "Windows build: $build"

$isWin7OrOlder = ($build -lt 9200)     # 7 / Vista / XP
$useBalloon = ($ForceBalloon -or $isWin7OrOlder)

if ($DryRun) {
    # Только отчёт: путь + XML. Ни уведомления, ни ярлыка, ни ожидания.
    if ($useBalloon) {
        Write-Output 'MODE=balloon'
    }
    else {
        Write-Output 'MODE=toast'
        Write-Output (New-ToastXml -Title $Title -Text $Text -Build $build)
    }
    return
}

if ($At -ne [datetime]::MinValue) {
    $delay = $At - (Get-Date)
    if ($delay.TotalSeconds -gt 0) {
        Write-Verbose ("Ожидание до {0:yyyy-MM-dd HH:mm:ss} ({1:N0} c)" -f $At, $delay.TotalSeconds)
        while ($delay.TotalSeconds -gt 0) {
            $step = [Math]::Min(30.0, $delay.TotalSeconds)
            Start-Sleep -Milliseconds ([int]($step * 1000))
            $delay = $At - (Get-Date)
        }
    }
}

if ($useBalloon) {
    Show-TrayBalloon -Title $Title -Text $Text
}
else {
    if (-not $NoShortcut) {
        [void](Ensure-ToastAumid -AppId $AppId -AppName $AppName)
    }
    Show-WindowsToast -Title $Title -Text $Text -AppId $AppId -Build $build
}
