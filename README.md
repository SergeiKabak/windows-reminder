# Нативные напоминания в Windows 7 – 11

[![CI](https://github.com/SergeiKabak/windows-reminder/actions/workflows/ci.yml/badge.svg)](https://github.com/SergeiKabak/windows-reminder/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/SergeiKabak/windows-reminder?display_name=tag)](https://github.com/SergeiKabak/windows-reminder/releases)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

Задача: в заданный момент времени показать **штатное** уведомление Windows с текстом
напоминания («что нужно сделать»). Без сторонних сервисов, без интернета.

## Минимальный вариант

Нужны только два ежедневных напоминания — 08:55 «проверка камер» и 20:30
«отключение электроприборов и отопления»? Берите **один файл** `simple/Reminder.ps1`,
остальное в репозитории можно игнорировать.

Одной командой — самопроверяющийся установщик (ничего не надо настраивать руками):

```powershell
powershell -ExecutionPolicy Bypass -File .\Install-Reminder.ps1
```

Что он делает: проверяет версию Windows, редакцию PowerShell, права, наличие
исходника → копирует скрипт в `%LOCALAPPDATA%\Reminder` со сверкой контрольных
сумм → ставит обе задачи → **перечитывает их из Планировщика** и сверяет время,
`InteractiveToken` и аргументы → показывает пробное уведомление и на Windows 10+
подтверждает его через историю уведомлений → печатает отчёт и сохраняет
`install-report.txt` рядом с установленным скриптом. Код возврата `0` — всё хорошо.

```powershell
powershell -ExecutionPolicy Bypass -File .\Install-Reminder.ps1 -WhatIfCheck   # только проверить
powershell -ExecutionPolicy Bypass -File .\Install-Reminder.ps1 -Uninstall     # снять всё
powershell -ExecutionPolicy Bypass -File .\Install-Reminder.ps1 -Cameras 08:40 -Heating 21:00
```

Если уведомление не появилось — сначала запустите диагностику (ничего не меняет,
пишет отчёт в файл):

```powershell
powershell -ExecutionPolicy Bypass -File .\Diagnose-Reminder.ps1 -Test
```

Она покажет: есть ли `explorer.exe` и в какой сессии, включены ли тосты / Focus
Assist, не запрещены ли баллоны политикой, состояние задач и их `LastTaskResult`
(с расшифровкой), события Планировщика, и отдельно прогонит каждый канал показа:
Popup из задачи, тост с проверкой доставки, баллон, `msg.exe`.

Способ показа можно задать принудительно:

```powershell
# самое надёжное: модальное окно, которое не подавить политиками уведомлений
powershell -ExecutionPolicy Bypass -File .\Reminder.ps1 -Show -Method Popup -Text "тест"

# только тост / только баллон
powershell -ExecutionPolicy Bypass -File .\Reminder.ps1 -Show -Method Toast   -Text "тест"
powershell -ExecutionPolicy Bypass -File .\Reminder.ps1 -Show -Method Balloon -Text "тест"
```

`-Method Auto` (по умолчанию): тост → проверка через историю уведомлений →
если не дошёл, автоматически показывается Popup. На Win7: баллон, а если он
запрещён политикой — сразу Popup.

Обычные команды движка (если установщик не нужен):

```powershell
powershell -ExecutionPolicy Bypass -File .\Reminder.ps1 -Install   # поставить оба напоминания
powershell -ExecutionPolicy Bypass -File .\Reminder.ps1 -Status    # проверить + тестовое уведомление
powershell -ExecutionPolicy Bypass -File .\Reminder.ps1 -Remove    # снять
```

Что делает `-Install`: создаёт в Планировщике две задачи с ежедневным триггером
(`Reminder-Cameras` 08:55, `Reminder-Heating` 20:30). При срабатывании показывает
balloon в области уведомлений на Windows 7 и toast на Windows 8–11.

Важно: задачи выполняются **только при входе пользователя в систему** (иначе
уведомление некому показывать), `StartWhenAvailable` добивает пропущенный запуск
после сна/выключения. Права администратора не нужны.

Оговорка про версию PowerShell: тост делается через WinRT
(`, ContentType=WindowsRuntime`), а эта проекция есть только в **Windows PowerShell
5.1**. Задачи запускают именно `powershell.exe` (5.1), так что для напоминаний всё
работает; но если запустить скрипт вручную из `pwsh` 7 — он честно покажет balloon.

Дальше — полный комплект, если нужно больше (свой текст, несколько задач из
командной строки, BAT/VBS-варианты, приложение на C#):

В комплекте два варианта:

| Вариант | Что это | Плюсы |
|---|---|---|
| `powershell/` | 3 скрипта + Планировщик задач | работает сразу, ничего компилировать не нужно, Win7→Win11 |
| `bat/`, `vbs/` | обёртки для вызова из .bat и резервный путь без .ps1 | одна строка в лог-скрипте; VBS работает там, где ExecutionPolicy закрыт |
| `csharp/` | приложение .NET Framework 4.7.2 (WinForms) | можно вшить в свой продукт, свой значок, tray-режим |

---

## Структура проекта

```
windows-reminder/
├── powershell/                  движок: показывает уведомление и планирует задачу
│   ├── Show-Reminder.ps1        Win7 -> balloon, Win8+ -> toast (AUMID-ярлык создаётся сам)
│   ├── Register-Reminder.ps1    -At (один раз) / -Daily (каждый день) через schtasks /XML
│   └── Unregister-Reminder.ps1
├── bat/                         обёртки для cmd (ASCII-only, любой codepage)
│   ├── Reminder.bat             show / at / daily / delete / info
│   └── Schedule-Reminder.bat    планирование без PowerShell (schtasks + wscript)
├── vbs/
│   └── Show-Reminder.vbs        toast через PS на Win8+, MessageBox с таймаутом на Win7
├── csharp/ReminderNotify/       отдельное приложение .NET Framework 4.7.2
├── simple/Install-Reminder.ps1  самопроверяющийся установщик + отчёт install-report.txt
├── simple/Diagnose-Reminder.ps1 диагностика «почему не показалось» + тесты каналов
├── simple/Reminder.ps1          МИНИМУМ: один файл, сам ставит 2 ежедневных напоминания
├── tests/Reminder.Tests.ps1     Pester 5, работают на -DryRun (без показа уведомлений)
├── tests/Simple.Reminder.Tests.ps1  сквозная проверка simple/: ставим и снимаем задачи
├── tools/check_encoding.py      страж кодировок: BOM у .ps1, UTF-16 у .vbs, ASCII у .bat
├── docs/PUBLISHING.md           как выложить на GitHub и выпустить релиз
├── .github/workflows/           ci.yml + release.yml
├── LICENSE                      MIT
└── README.md
```

### Кодировки файлов (важно при копировании на Windows)

| Тип | Кодировка | Почему |
|---|---|---|
| `.ps1` | UTF-8 **с BOM**, CRLF | Windows PowerShell 5.1 без BOM читает файл как cp1251 -> кириллица в текстах ломается |
| `.vbs` | UTF-16 LE с BOM | WSH корректно разбирает кириллицу только из Unicode-файла |
| `.bat` | чистый ASCII, CRLF | у cmd кодировка консоли разная на разных локалях; все тексты вынесены в .ps1/.vbs |
| `.cs` | UTF-8 с BOM | иначе Roslyn может прочитать литералы не в той кодировке |

---

## 1. Какие API вообще есть

Единого «нативного уведомления» на всём диапазоне 7–11 **не существует**, поэтому нужна
ветвление по версии ОС:

| ОС | Сборка | Штатный механизм | Ограничения |
|---|---|---|---|
| Windows 7 | 7600–7601 | Balloon tip в области уведомлений (`Shell_NotifyIcon` + `NIF_INFO`, в .NET — `NotifyIcon.ShowBalloonTip`) | текст ≤ 255 симв., нет кнопок, нет «напоминания до подтверждения», может отключаться групповой политикой «Turn off notification balloons» |
| Windows 8 / 8.1 | 9200 / 9600 | Toast (`Windows.UI.Notifications.ToastNotificationManager`) | **обязателен** ярлык в меню «Пуск» с `System.AppUserModel.ID` == AUMID приложения |
| Windows 10 (1507+) | ≥ 10240 | Toast, шаблон `ToastGeneric`, `scenario="reminder"` | Focus Assist / «Не беспокоить» может подавить показ |
| Windows 11 | ≥ 22000 | То же, что Win10 | То же + настройки «Уведомления» для приложения |

Ключевые нюансы, из-за которых «просто вызвать API» обычно не работает:

1. **Win7 не умеет toast.** Любые примеры с `ToastNotificationManager` на Win7 падают с
   `TypeNotFound`. Нужен отдельный путь через иконку в трее.
2. **Toast требует AUMID.** Идентификатор приложения (AppUserModelID) должен быть
   привязан к ярлыку в «Пуск». Скрипт/приложение создаёт такой ярлык само
   (`powershell/Show-Reminder.ps1` → функция `Ensure-ToastAumid`).
   Без ярлыка на Win8/8.1 тост молча не показывается.
3. **Balloon требует живого процесса.** Иконка трея должна существовать, пока баллон
   виден, поэтому скрипт держит процесс ~10–12 с.
4. **Win32-версия ОС врёт.** `[Environment]::OSVersion` на Win10 без манифеста вернёт
   6.2.9200. Версию берём из реестра: `CurrentBuildNumber`.
5. **Точное время = Планировщик задач**, а не таймер в скрипте: задача сработает, даже
   если приложение/скрипт не запущены и после перезагрузки. Важно зарегистрировать её с
   `LogonType=InteractiveToken` и «выполнять только при входе пользователя», иначе
   процесс пойдёт в session 0 и уведомление никто не увидит.

---

## 2. Быстрый старт (PowerShell, без сборки)

Скопируйте папку `powershell` на целевую машину, например в `C:\Tools\Reminder`.

Показать уведомление сейчас:

```powershell
powershell -NoProfile -Sta -ExecutionPolicy Bypass -File "C:\Tools\Reminder\Show-Reminder.ps1" `
    -Title "Созвон с клиентом" -Text "В 15:00 обсудить договор №42"
```

Показать в конкретное время (создать задачу в Планировщике — сработает, даже если
скрипт не запущен):

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "C:\Tools\Reminder\Register-Reminder.ps1" `
    -At "2026-01-15 15:00" -Title "Созвон с клиентом" -Text "Обсудить договор №42"
```

Проверить/запустить задачу принудительно, посмотреть что нарегистрировано:

```powershell
schtasks /Query /TN "Reminder" /V /FO LIST
schtasks /Run   /TN "Reminder"
```

Удалить задачу:

```powershell
powershell -File "C:\Tools\Reminder\Unregister-Reminder.ps1" -Name "Reminder"
```

Ежедневное повторение (например, «в 09:30 напомнить про планёрку») — параметр `-Daily`:

```powershell
powershell -File "C:\Tools\Reminder\Register-Reminder.ps1" -Daily "09:30" `
    -Title "Планёрка" -Text "Стендап в 10:00"
```

Посмотреть XML задачи без регистрации: добавьте `-DryRun`.

Требования: Windows 7 SP1 и новее, PowerShell 2.0+ (по умолчанию есть везде).
На Win7 скрипт сам уйдёт на balloon, на Win8+ — на toast.

---

## 3. Только штатные скрипты Windows (.bat / .vbs)

PowerShell есть в Windows 7–11 «из коробки» (2.0 на Win7, 5.1 на 10/11) — это и есть
штатный путь, раздел 2. Для тех, кто всё вызывает из .bat или у кого закрыт
ExecutionPolicy, добавлены обёртки:

| Файл | Что делает | Нужен PowerShell |
|---|---|---|
| `bat/Reminder.bat` | `show` / `at` / `daily` / `delete` / `info` | да (вызывает .ps1) |
| `bat/Schedule-Reminder.bat` | планирование только через `schtasks.exe` + `wscript.exe` | нет |
| `vbs/Show-Reminder.vbs` | toast через PS на Win8+, MessageBox с авто-закрытием на Win7 | на Win8+ — желателен |

```bat
Reminder.bat "Позвонить в банк"
Reminder.bat at "2026-01-15 15:00" "Обсудить договор №42" "Созвон"
Reminder.bat daily "09:30" "Стендап в 10:00" "Планёрка"
Reminder.bat delete "Созвон"

Schedule-Reminder.bat daily "09:30" "Стендап в 10:00" "Планёрка"
Schedule-Reminder.bat once "15:00" "15.01.2026" "Договор №42"

cscript //nologo Show-Reminder.vbs "Позвонить в банк" "Напоминание" 60
```

Что реально возможно «голыми» скриптами:

| Способ | Win7 | Win8/8.1 | Win10/11 |
|---|---|---|---|
| PowerShell + WinRT (`Show-Reminder.ps1`) | balloon | toast (нужен AUMID-ярлык) | toast |
| `WScript.Shell.Popup` (VBScript) | ✅ MessageBox с таймаутом | ✅ | ✅ |
| Чистый batch/cmd | ❌ | ❌ | ❌ |
| VBScript → WinRT напрямую | ❌ | ❌ | ❌ |

Почему так:

* из WSH нельзя вызвать `Shell_NotifyIcon` (нужен P/Invoke или COM — VBScript этого
  не умеет), поэтому balloon доступен только через PowerShell или нативный код;
* WinRT-типы (`Windows.UI.Notifications`) активируются только через проекцию —
  в PowerShell это `[Windows.UI.Notifications.ToastNotificationManager, ContentType=WindowsRuntime]`,
  а `CreateObject` в VBScript/JScript так не работает. Значит toast из чистого
  VBScript/batch невозможен в принципе;
* у cmd нет ни toast, ни balloon. `msg.exe` шлёт сообщения только в сессии
  терминалов (на домашних редакциях отсутствует), `net send` удалён в Vista+.
  Поэтому batch здесь — только обёртка над `.ps1`/`wscript`.

Итог: «чистые скрипты» закрывают задачу так — Win7: MessageBox с авто-закрытием,
Win8+: toast (через PowerShell). VBScript с Windows 11 24H2 — feature on demand
(включён по умолчанию, с ~2027 будет отключаться), так что это резерв, не основа.

---

## 4. C#-приложение

```
csharp/ReminderNotify/
  ReminderNotify.csproj      net472, WinForms, Microsoft.Toolkit.Uwp.Notifications
  Program.cs                 CLI + tray-режим + ожидание времени
  OsInfo.cs                  надёжное определение версии ОС
  Notifier.cs                balloon (Win7) / toast (Win8+) + fallback
  AumidShortcut.cs           ярлык в «Пуск» с AppUserModel.ID
  TaskRegistrar.cs           регистрация задачи в Планировщике через schtasks /XML
```

Сборка (Windows, VS 2019+ или .NET SDK):

```powershell
cd csharp\ReminderNotify
dotnet restore
dotnet build -c Release
# либо: msbuild ReminderNotify.csproj /p:Configuration=Release
```

Использование:

```powershell
# показать сейчас
ReminderNotify.exe --title "Созвон" --text "В 15:00 обсудить договор"

# одноразовое напоминание
ReminderNotify.exe --at "2025-12-31 23:59" --register --task-name НовыйГод `
                   --title "Закрыть год" --text "Сверить акты и отправить отчёт"

# ежедневные
ReminderNotify.exe --daily 08:55 --register --task-name Reminder-Cameras `
                   --title "Проверка камер" --text "Проверить камеры"
ReminderNotify.exe --daily 20:30 --register --task-name Reminder-Heating `
                   --title "Отключение приборов" --text "Отключить электроприборы и отопление"

# снять
ReminderNotify.exe --delete-task --task-name Reminder-Cameras

# принудительно balloon (проверка на Win10/11)
ReminderNotify.exe --text "тест" --force-balloon
```

Особенности этой ветки:

* exe собран как **WinExe** — Планировщик не мигает окном консоли;
* действие задачи — **сам exe**, `powershell.exe` в цепочке нет;
* диагностика — в `%TEMP%\ReminderNotify.log` (задача работает скрыто, вывода не видно);
  при запуске из cmd/PowerShell вывод идёт и в консоль (через `AttachConsole`);
* так как это оконное приложение, из `cmd` оно не блокирует приглашение:
  для ожидания используйте `start /wait ReminderNotify.exe --info`.

`--register` создаёт задачу, которая запускает сам exe с `--at`-независимым показом в
нужную минуту, с `InteractiveToken` — уведомление появится в сессии пользователя.

Для встраивания в свой продукт берите классы `OsInfo`, `Notifier`, `AumidShortcut`,
`TaskRegistrar` — внешних зависимостей, кроме NuGet-пакета уведомлений, нет.

---

## 5. Что может «съесть» уведомление и как это ловить

- **Focus Assist / Не беспокоить (Win10/11)** — тост уходит в центр уведомлений без
  баннера. Для настоящих напоминаний используйте `scenario="reminder"` (уже включено)
  и/или проверяйте `ToastNotifier.Setting`; при `Disabled` скрипт падает в balloon.
- **Win8.1 без ярлыка AUMID** — тост не показывается без ошибки. Ярлык создаётся
  автоматически в `%APPDATA%\Microsoft\Windows\Start Menu\Programs\Reminder\`.
- **Win7, политика «Turn off notification balloons»** — баллон не показывается.
  Резервные варианты: `msg.exe` или собственный `MessageBox`/`Shell_NotifyIcon`
  с другим таймаутом (см. `Notifier.ShowBalloon` — переключение на него
  принудительно: `ReminderNotify.exe --text тест --force-balloon`).
- **Задача в Планировщике без триггера «при входе пользователя»** — нет UI-сессии.
- **Тихие часы / «Не беспокоить» на Win11** — только центр уведомлений.

## 6. Альтернативы, если нужен только Win10/11

- PowerShell-модуль `BurntToast` (`Install-Module BurntToast`) — обёртка над тем же
  WinRT API, удобно для сложных тостов с кнопками.
- `Microsoft.Toolkit.Uwp.Notifications` / `CommunityToolkit.WinUI.Notifications` в C#.
- `winrt`/`win11toast` в Python — но Win7 они не поддерживают.

## 7. Если всё-таки нужен .exe на C

Возможно, но требует кросс-компиляции. На этой машине (Raspberry Pi OS, armhf)
пакет `gcc-mingw-w64-i686` (12.2.0) доступен в репозитории, то есть собрать
32/64-битный PE можно так:

```bash
sudo apt install gcc-mingw-w64-i686 gcc-mingw-w64-x86-64
i686-w64-mingw32-gcc  -O2 -municode -mwindows -o Reminder32.exe main.c
x86_64-w64-mingw32-gcc -O2 -municode -mwindows -o Reminder64.exe main.c
```

Нативный C-путь тот же, что в C#, но без .NET:

* **Win7** — `Shell_NotifyIcon(NIM_ADD)` + `NIF_INFO` (balloon). Чистый Win32,
  никаких зависимостей, ~5 КБ бинарник.
* **Win8+** — WinRT через `RoGetActivationFactory("Windows.UI.Notifications.
  ToastNotificationManager")` и `IXmlDocumentIO::LoadXml` +
  `IToastNotificationFactory::CreateToastNotification`. В C это значит вручную
  описать ABI-интерфейсы (`__x_ABI_CWindows_UI_Notifications_...`) и их IID,
  а также создать ярлык с AUMID через `IShellLink` + `IPropertyStore`.
* Важный факт для упрощения: на Windows 10/11 balloon из `Shell_NotifyIcon`
  shell сам отображает как toast-уведомление (в журнал «Центра уведомлений»
  оно не попадает). То есть «один Win32-код на все версии» даёт тост-картинку
  на 10/11 и обычный баллон на 7.

Ограничение: собрать можно здесь, а **проверить показ** — только на Windows
(или под Wine, которого на ARM-плате нет). Скажите, если нужен этот вариант —
соберу и отдам исходники + PE-бинарники.

---

## 8. CI/CD

GitHub Actions уже настроены (`.github/workflows/`):

| Workflow | Триггер | Проверяет |
|---|---|---|
| `CI` | push в `main`, PR | кодировки/CRLF, **гейт синтаксиса** (`Parser.ParseFile`), PSScriptAnalyzer с проверкой совместимости PowerShell **2.0/5.1**, Pester на 5.1 и 7 (юнит + реальные задачи в Планировщике + доставка тоста), смоук `bat\Reminder.bat info`, `dotnet build` + `ReminderNotify.exe --info` |
| `Release` | тег `v*` | собирает `windows-reminder-<tag>-scripts.zip`, `-net472.zip`, `SHA256SUMS.txt` и публикует GitHub Release |

Локально то же самое:

```bash
python3 tools/check_encoding.py
```

```powershell
Invoke-Pester -Path .\tests -Output Detailed
```

Тесты не показывают уведомления: у `Show-Reminder.ps1` есть `-DryRun`, который
только печатает выбранный способ (`MODE=toast|balloon`) и сгенерированный XML:

```powershell
powershell -File .\Show-Reminder.ps1 -Text "тест" -DryRun
```

Как создать репозиторий, выпустить версию и повесить бейджи — `docs/PUBLISHING.md`.
Как это всё тестируется без доступа к Windows-машинам (и что проверить нельзя) —
`docs/TESTING.md`.

---
