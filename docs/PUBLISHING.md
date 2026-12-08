# Публикация и CI/CD

## 1. Локальные проверки перед push

```bash
# кодировки и переводы строк (это же гоняет CI на ubuntu)
python3 tools/check_encoding.py

# YAML воркфлоу (быстрая проверка синтаксиса)
python3 -c "import yaml,glob; [yaml.safe_load(open(f, encoding='utf-8')) for f in glob.glob('.github/workflows/*.yml')]; print('YAML OK')"
```

На Windows дополнительно:

```powershell
Install-Module Pester, PSScriptAnalyzer -Force -Scope CurrentUser
Invoke-ScriptAnalyzer -Path .\powershell -Recurse -Severity Error
Invoke-Pester -Path .\tests -Output Detailed
dotnet build csharp\ReminderNotify\ReminderNotify.csproj -c Release
```

## 2. Создание репозитория и push

Репозиторий уже создан и запушен: <https://github.com/SergeiKabak/windows-reminder>
(ветка `main`, релиз `v1.0.0`). Для нового форка/переезда — команды ниже.

### Вариант A: GitHub CLI (проще всего)

```bash
gh auth login                     # device flow, нужен доступ к браузеру
gh repo create windows-reminder --public --source=. --remote=origin --push
```

### Вариант B: обычный git + токен

Создайте пустой репозиторий на github.com (без README/лицензии), затем:

```bash
git remote add origin https://github.com/<owner>/windows-reminder.git
git push -u origin main
```

Если git спрашивает пароль — это не пароль аккаунта, а Personal Access Token
(classic с правами `repo` или fine-grained с `Contents: Read and write`).

### Без доступа к сети с этой машины

В корне лежит `windows-reminder.bundle` и `windows-reminder.tar.gz` — можно
перенести на другую машину и оттуда:

```bash
git clone windows-reminder.bundle windows-reminder
cd windows-reminder
git remote set-url origin https://github.com/<owner>/windows-reminder.git
git push -u origin main
```

## 3. Что запускается автоматически

| Workflow | Триггер | Что делает |
|---|---|---|
| `CI` (`.github/workflows/ci.yml`) | push в `main`, любой PR, ручной запуск | кодировки/CRLF (`tools/check_encoding.py`), PSScriptAnalyzer (ошибки), Pester на PowerShell 5.1 **и** 7, смоук `bat\Reminder.bat info`, `dotnet build` + `ReminderNotify.exe --info`, артефакт exe |
| `Release` (`.github/workflows/release.yml`) | тег `v*`, ручной запуск | сборка net472, zip скриптов и zip приложения, `SHA256SUMS.txt`, GitHub Release с авто-описанием |

Почему именно PowerShell 5.1 в матрице: это то, что реально стоит на Windows 7–11
по умолчанию; pwsh 7 на этих машинах есть далеко не всегда.

## 4. Как выпустить версию

```bash
git tag v1.0.0
git push origin v1.0.0
```

Через минуту в Releases появится:

```
windows-reminder-v1.0.0-scripts.zip     # ps1 + bat + vbs + README  (без сборки)
windows-reminder-v1.0.0-net472.zip      # ReminderNotify.exe (.NET Framework 4.7.2)
SHA256SUMS.txt
```

Ветку `main` после первого push надо защитить: Settings → Branches → Add rule →
require status checks (`Кодировки и переводы строк`, `PowerShell 5.1`, `Сборка C#`).

## 5. Бейджи (после создания репозитория)

Замените `<owner>` на свой логин и вставьте в начало `README.md`:

```markdown
[![CI](https://github.com/<owner>/windows-reminder/actions/workflows/ci.yml/badge.svg)](https://github.com/<owner>/windows-reminder/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/<owner>/windows-reminder)](https://github.com/<owner>/windows-reminder/releases)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
```

## 6. Границы проверенного

CI проверяет структуру: кодировки, синтаксис PS, Pester на `-DryRun`, сборку C#.
Он **не** проверяет визуальный показ уведомления и регистрацию задачи в
Планировщике — для этого нужна живая сессия пользователя. Ручной чек-лист
перед релизом:

1. `powershell -File powershell\Show-Reminder.ps1 -Text "тест"` — уведомление видно.
2. `bat\Reminder.bat at "…" "тест"` → дождаться времени → уведомление видно,
   задача в `schtasks /Query /TN Reminder`.
3. Win7 (VM): тот же скрипт → balloon в области уведомлений.
4. Win11: тост остаётся в Центре уведомлений (scenario=reminder).
