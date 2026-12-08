# Как тестировать эти скрипты в CI без доступа к Windows

Короткий ответ: **доступ к своим Windows-машинам не нужен.** GitHub Actions даёт
настоящую Windows в `windows-latest` (сейчас это Windows Server 2025, build 26100),
а всё, что относится к «показать пользователю», проверяется через API, а не глазами.

## 1. Что даёт hosted-раннер, а что нет

| Возможность | windows-latest | Комментарий |
|---|---|---|
| PowerShell 5.1 и 7 | ✅ | 5.1 — это то, что стоит на Win10/11 по умолчанию |
| `schtasks.exe`, реальный Планировщик | ✅ | задачи создаются и запускаются по-настоящему |
| WinRT (`Windows.UI.Notifications`) | ✅ | тост создаётся и попадает в историю уведомлений |
| `NotifyIcon.ShowBalloonTip` | ✅ | вызов проходит; визуально баллон не проверить |
| Скриншот/проверка «баннер виден» | ⚠️ | у hosted-раннеров есть автологин в интерактивную сессию (так гоняют FlaUI/WinAppDriver), но часть доков утверждает Session 0 — официально не гарантируется |
| Windows 7 / 8.1 | ❌ | hosted-образов нет |
| Windows-контейнеры | ❌ | нет `explorer.exe`, тостов не будет |

Поэтому стратегия — не «проверить пиксели», а проверять **код возврата API и
побочные эффекты**, которые видны программно.

## 2. Пирамида проверок в этом репозитории

| Уровень | Где | Что ловит | Время |
|---|---|---|---|
| Кодировки/CRLF | ubuntu + python | BOM у `.ps1`, UTF-16 у `.vbs`, ASCII у `.bat` | 5 с |
| **Гейт синтаксиса** (`tests/Syntax.Tests.ps1`) | ubuntu + **pwsh** | файл вообще не парсится — например `"$Daily: $Title"` (PowerShell видит drive-квалификатор) | 10 с |
| PSScriptAnalyzer + `PSUseCompatibleSyntax` 2.0/5.1 | ubuntu + pwsh | синтаксис, которого нет в PowerShell 2.0 (Windows 7) | 20 с |
| Юнит-тесты (`tests/Simple.Unit.Tests.ps1`) | Windows | XML задачи, XML тоста, выбор ветки — без Планировщика | 5 с |
| Интеграция (`tests/Simple.Reminder.Tests.ps1`) | Windows | `schtasks /Create /XML` принимает наш XML; `/Query /XML` отдаёт триггер и `InteractiveToken`; `/Run` → `LastTaskResult = 0`; `/Delete` | 30 с |
| Доставка уведомления (`tests/Toast.Tests.ps1`) | Windows 10+ | тост реально попал в Action Center | 5 с |
| Ручная приёмка | только человек | Win7 balloon, вид баннера, Focus Assist | перед релизом |

## 3. Как проверять уведомление «без глаз»

**Тост** — Windows хранит уведомления приложения в истории Action Center, и её
можно прочитать по AUMID:

```powershell
[void][Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime]
$history = [Windows.UI.Notifications.ToastNotificationManager]::History
$history.GetHistory('Reminder.App').Count     # > 0 ⇒ тост принят
$history.Clear('Reminder.App')
```

Это то, что делает `tests/Toast.Tests.ps1`: показали тост → прочитали историю →
почистили. Документация: [ToastNotificationHistory.GetHistory](https://learn.microsoft.com/en-us/uwp/api/windows.ui.notifications.toastnotificationhistory.gethistory).

Честная граница: «тост принят» ≠ «человек его увидел». Focus Assist, «Не
беспокоить» и групповые политики могут убрать баннер — доставка при этом есть.
Это подтверждают и обсуждения про автоматизацию тостов:
[Automation testing for ToastNotifications](https://techcommunity.microsoft.com/discussions/app-dev/automation-testing-for-toastnotifications/4349839).

**Задача в Планировщике** — три независимых способа убедиться, что она живая:

```powershell
schtasks /Query /TN Reminder-Cameras /XML      # триггер, LogonType, аргументы
schtasks /Run   /TN Reminder-Cameras           # принудительный запуск
(Get-ScheduledTaskInfo -TaskName Reminder-Cameras).LastTaskResult   # 0 = успех
```

`Get-ScheduledTaskInfo.LastTaskResult = 0` — это фактическое доказательство, что
Планировщик запустил `powershell.exe`, тот разобрал скрипт и тот дошёл до вызова
WinRT. `267009` (`0x41303`) означает «ещё ни разу не запускалась».

**Баллон на Win7** программно не проверяется: у `Shell_NotifyIcon` нет ни истории,
ни возврата «показ состоялся». Проверяется только то, что вызов не упал (ветка
`-ForceBalloon` / `-DryRun MODE=balloon`).

## 4. Как тестировать то, что зависит от версии ОС

Без Win7 под рукой версия подменяется на уровне решения, а не показа:

* `-DryRun` — скрипт печатает `MODE=toast|balloon` и XML, ничего не показывая;
* `-ForceBalloon` — принудительно включает Win7-ветку на любой ОС;
* `New-ToastXml -Build 9600` / `-Build 26100` — проверка обоих шаблонов
  (`ToastText02` для Win8/8.1 против `ToastGeneric` + `scenario="reminder"`);
* dot-source с защитой `if ($MyInvocation.InvocationName -eq '.') { return }` —
  файл можно подключить в тестах и дёргать функции (`New-TaskXml`, `New-ToastXml`)
  напрямую, без побочных эффектов. Стандартный приём; см. [Pester: Mocking](https://pester.dev/docs/usage/mocking).

Для ветвления по ОС в самих скриптах используется только один признак — build из
реестра (`HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\CurrentBuildNumber`),
поэтому подмена версии в тестах сводится к передаче числа.

## 5. Windows 7: почему её нет в CI и что делать

Hosted-образов Win7 у GitHub нет, а self-hosted раннер на Win7 практически
нереален: агент требует .NET 6+, который Windows 7 не поддерживает. Поэтому:

1. `PSScriptAnalyzer` с `TargetVersions = @('2.0','5.1')` — отсекает синтаксис,
   которого нет в PowerShell 2.0 (а на Win7 по умолчанию именно 2.0).
2. Тесты ветки показов через `-ForceBalloon` / `-DryRun`.
3. Ручная приёмка в VM перед релизом — единственное, что остаётся (чек-лист в
   `docs/PUBLISHING.md`).

Если Win7-парк критичен, альтернатива — свой раннер на Win10 + отдельная Win7-VM,
на которую разворачивается релизный zip и прогоняется `Reminder.ps1 -Status`
(задача «показать и вернуть 0»), результаты складываются в общий лог.

## 6. Что в итоге гоняется на каждый push

```
Кодировки и переводы строк        ubuntu    check_encoding.py
Синтаксис и линт (без Windows)    ubuntu    Parser.ParseFile + PSScriptAnalyzer (2.0/5.1)
PowerShell (скрипты)              windows   PSScriptAnalyzer + Pester на 5.1 и 7
                                            (юнит + реальные задачи + доставка тоста)
Сборка C# (net472)                windows   dotnet build + ReminderNotify.exe --info
```

Итог: любая ошибка синтаксиса, кодировки или несовместимость с PS 2.0 падает за
~30 секунд на ubuntu, а всё «windows-специфичное» проверяется на настоящей Windows
без единой вашей машины.

## Ссылки

* [Pester: Mocking](https://pester.dev/docs/usage/mocking) и [Mock](https://pester.dev/docs/commands/Mock)
* [ToastNotificationHistory.GetHistory](https://learn.microsoft.com/en-us/uwp/api/windows.ui.notifications.toastnotificationhistory.gethistory)
* [ToastNotificationHistory class](https://learn.microsoft.com/en-us/uwp/api/windows.ui.notifications.toastnotificationhistory)
* [Automation testing for ToastNotifications (MS Q&A)](https://techcommunity.microsoft.com/discussions/app-dev/automation-testing-for-toastnotifications/4349839)
* [FlaUI в CI: почему нужен интерактивный десктоп](https://www.thegreenreport.blog/articles/integrating-flaui-tests-into-a-cicd-pipeline-with-github-actions/integrating-flaui-tests-into-a-cicd-pipeline-with-github-actions.html)
* [Self-hosted interactive Windows runner (Session 0 и hosted-раннеры)](https://github.com/tig/mcec/blob/develop/dev/self-hosted-interactive-runner.md)
* [Running UI tests on CI/CD](https://amruthvvkp.github.io/flaui-uiautomation-wrapper/ci-cd/)
