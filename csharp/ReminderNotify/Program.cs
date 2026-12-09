using System;
using System.Globalization;
using System.Threading;

namespace ReminderNotify
{
    internal static class Program
    {
        private const string Usage =
@"ReminderNotify — нативные напоминания Windows 7/8/8.1/10/11

  ReminderNotify.exe [--show] --text ""что сделать"" [--title ""заголовок""]
                     [--app-id AUMID] [--at ""yyyy-MM-dd HH:mm""] [--wait]

  ReminderNotify.exe --register --text ""..."" --at ""yyyy-MM-dd HH:mm""
                     [--title ""...""] [--task-name Reminder]

  ReminderNotify.exe --register --daily ""HH:mm"" --text ""...""
                     [--title ""...""] [--task-name Reminder]

  ReminderNotify.exe --delete-task [--task-name Reminder]
  ReminderNotify.exe --info

  --show            показать уведомление сейчас (режим по умолчанию)
  --at              момент времени; с --wait — ждать в процессе
  --daily           ежедневное время (HH:mm), для --register
  --register        зарегистрировать задачу в Планировщике (--at или --daily)
  --force-balloon   принудительно balloon tip (диагностика)
  --info            версия Windows и выбранный способ уведомления
";

        private static string _text;
        private static string _title = "Напоминание";
        private static string _appId = Notifier.DefaultAppId;
        private static string _taskName = "Reminder";
        private static DateTime _at = DateTime.MinValue;
        private static string _daily = null;
        private static bool _wait;
        private static bool _register;
        private static bool _deleteTask;
        private static bool _info;
        private static bool _forceBalloon;

        private static int Main(string[] args)
        {
            // WinExe: если запустили из cmd/PowerShell — подключимся к его консоли
            ConsoleIo.TryAttach();

            try
            {
                if (!Parse(args))
                {
                    ConsoleIo.Info(Usage);
                    return 2;
                }

                if (_info)
                {
                    ConsoleIo.Info("ОС:            " + OsInfo.FriendlyName);
                    ConsoleIo.Info("AUMID:         " + _appId);
                    ConsoleIo.Info("Способ показа: " + (OsInfo.IsWindows7OrOlder ? "balloon tip (область уведомлений)" : "toast (Windows.UI.Notifications)"));
                    ConsoleIo.Info("Лог:           " + ConsoleIo.LogPath);
                    return 0;
                }

                if (_deleteTask)
                {
                    TaskRegistrar.Delete(_taskName);
                    return 0;
                }

                if (string.IsNullOrWhiteSpace(_text))
                {
                    ConsoleIo.Info("Ошибка: не задан --text");
                    ConsoleIo.Info(Usage);
                    return 2;
                }

                if (_register)
                {
                    if (!string.IsNullOrEmpty(_daily))
                    {
                        TaskRegistrar.RegisterDaily(_taskName, _daily, _title, _text, _appId);
                        ConsoleIo.Info("Задача '" + _taskName + "' зарегистрирована: ежедневно в " + _daily + ".");
                        return 0;
                    }

                    if (_at == DateTime.MinValue)
                    {
                        ConsoleIo.Info("Ошибка: для --register нужен --at или --daily");
                        return 2;
                    }

                    TaskRegistrar.Register(_taskName, _at, _title, _text, _appId);
                    return 0;
                }

                if (_wait && _at != DateTime.MinValue)
                {
                    var delay = _at - DateTime.Now;
                    if (delay.TotalMilliseconds > 0)
                    {
                        // Простой путь для коротких интервалов; для долгих — --register
                        while ((_at - DateTime.Now).TotalMilliseconds > 0)
                            Thread.Sleep(500);
                    }
                }

                if (_forceBalloon)
                    return Notifier.ShowBalloon(_title, _text, 10000) ? 0 : 1;

                var result = Notifier.Show(_title, _text, _appId);
                return result == NotifyResult.Failed ? 1 : 0;
            }
            catch (Exception ex)
            {
                ConsoleIo.Error(ex.Message);
                return 1;
            }
        }

        private static bool Parse(string[] args)
        {
            for (int i = 0; i < args.Length; i++)
            {
                string a = args[i];
                switch (a.ToLowerInvariant())
                {
                    case "--text":
                    case "-t":
                        _text = Next(args, ref i);
                        break;
                    case "--title":
                        _title = Next(args, ref i);
                        break;
                    case "--app-id":
                        _appId = Next(args, ref i);
                        break;
                    case "--task-name":
                        _taskName = Next(args, ref i);
                        break;
                    case "--at":
                        _at = ParseDate(Next(args, ref i));
                        break;
                    case "--daily":
                        _daily = Next(args, ref i);
                        break;
                    case "--wait":
                        _wait = true;
                        break;
                    case "--register":
                        _register = true;
                        break;
                    case "--delete-task":
                        _deleteTask = true;
                        break;
                    case "--info":
                        _info = true;
                        break;
                    case "--force-balloon":
                        _forceBalloon = true;
                        break;
                    case "--show":
                        // режим по умолчанию
                        break;
                    case "--help":
                    case "-h":
                    case "/?":
                        return false;
                    default:
                        if (a.StartsWith("-"))
                        {
                            ConsoleIo.Info("Неизвестный параметр: " + a);
                            return false;
                        }
                        // позиционный аргумент = текст
                        if (_text == null) _text = a;
                        break;
                }
            }

            return true;
        }

        private static string Next(string[] args, ref int i)
        {
            if (i + 1 >= args.Length) throw new ArgumentException("Не хватает значения для " + args[i]);
            return args[++i];
        }

        private static DateTime ParseDate(string value)
        {
            var formats = new[]
            {
                "yyyy-MM-dd HH:mm:ss",
                "yyyy-MM-dd HH:mm",
                "yyyy-MM-ddTHH:mm:ss",
                "yyyy-MM-ddTHH:mm",
                "dd.MM.yyyy HH:mm:ss",
                "dd.MM.yyyy HH:mm",
                "HH:mm"                       // сегодня/завтра
            };
            DateTime dt;
            if (DateTime.TryParseExact(value, formats, CultureInfo.InvariantCulture, DateTimeStyles.None, out dt))
            {
                if (dt.Year == DateTime.MinValue.Year || dt.Year < 1900)
                {
                    var now = DateTime.Now;
                    dt = new DateTime(now.Year, now.Month, now.Day, dt.Hour, dt.Minute, dt.Second);
                    if (dt < now) dt = dt.AddDays(1);
                }
                return dt;
            }

            if (DateTime.TryParse(value, CultureInfo.CurrentCulture, DateTimeStyles.None, out dt))
                return dt;

            throw new ArgumentException("Не удалось разобрать дату/время: " + value);
        }
    }
}
