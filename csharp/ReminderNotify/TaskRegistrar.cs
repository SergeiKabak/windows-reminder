using System;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Reflection;
using System.Text;
using System.Xml;

namespace ReminderNotify
{
    /// <summary>
    /// Регистрация одноразового напоминания в Планировщике задач Windows.
    ///
    /// Почему Планировщик, а не таймер в приложении:
    ///   * задача сработает, даже если приложение закрыто и после перезагрузки;
    ///   * Планировщик умеет добить пропущенный запуск (StartWhenAvailable).
    ///
    /// Почему LogonType=InteractiveToken:
    ///   * с "Run whether user is logged on or not" процесс стартует в session 0,
    ///     и уведомление не увидит никто.
    /// </summary>
    public static class TaskRegistrar
    {
        public static void Register(string taskName, DateTime at, string title, string text, string appId)
        {
            string trigger = string.Format(
                "<TimeTrigger><Enabled>true</Enabled><StartBoundary>{0}</StartBoundary></TimeTrigger>",
                at.ToString("yyyy-MM-dd'T'HH:mm:ss", CultureInfo.InvariantCulture));

            RegisterWithTrigger(taskName, trigger, title, text, appId,
                "Напоминание на " + at.ToString("yyyy-MM-dd HH:mm") + ": " + title);
        }

        /// <summary>Ежедневное напоминание: --daily "HH:mm".</summary>
        public static void RegisterDaily(string taskName, string time, string title, string text, string appId)
        {
            TimeSpan parsed;
            if (!TimeSpan.TryParseExact(time, new[] { "hh\\:mm", "h\\:mm" }, CultureInfo.InvariantCulture, out parsed))
                throw new ArgumentException("Неверный формат времени: " + time + " (ожидается HH:mm)");

            var start = DateTime.Today.Add(parsed);
            if (start <= DateTime.Now) start = start.AddDays(1);

            string trigger = string.Format(
                "<CalendarTrigger><Enabled>true</Enabled><StartBoundary>{0}</StartBoundary>" +
                "<ScheduleByDay><DaysInterval>1</DaysInterval></ScheduleByDay></CalendarTrigger>",
                start.ToString("yyyy-MM-dd'T'HH:mm:ss", CultureInfo.InvariantCulture));

            RegisterWithTrigger(taskName, trigger, title, text, appId,
                "Ежедневно в " + time + ": " + title);
        }

        private static void RegisterWithTrigger(string taskName, string triggerXml,
            string title, string text, string appId, string description)
        {
            if (string.IsNullOrEmpty(taskName)) taskName = "Reminder";

            string exe = Assembly.GetEntryAssembly() != null
                ? Assembly.GetEntryAssembly().Location
                : Process.GetCurrentProcess().MainModule.FileName;

            // Запускаем через powershell -WindowStyle Hidden: приложение консольное,
            // и без обёртки Планировщик мигал бы окном консоли на 10–12 секунд
            // (столько живёт balloon tip на Win7).
            string psExe = Path.Combine(Environment.SystemDirectory, "WindowsPowerShell", "v1.0", "powershell.exe");
            string innerCommand = string.Format(
                "& {0} --show --text {1} --title {2} --app-id {3}",
                PsQuote(exe), PsQuote(text), PsQuote(title), PsQuote(appId));
            string arguments = "-NoProfile -WindowStyle Hidden -Command " + Quote(innerCommand);

            string xml = BuildXml(taskName, triggerXml, psExe, arguments, description);

            string tmp = Path.Combine(Path.GetTempPath(), "reminder-task-" + Guid.NewGuid().ToString("N") + ".xml");
            try
            {
                // schtasks /XML принимает только UTF-16
                File.WriteAllText(tmp, xml, Encoding.Unicode);

                var psi = new ProcessStartInfo
                {
                    FileName = Path.Combine(Environment.SystemDirectory, "schtasks.exe"),
                    Arguments = string.Format("/Create /TN {0} /XML {1} /F", Quote(taskName), Quote(tmp)),
                    UseShellExecute = false,
                    RedirectStandardOutput = true,
                    RedirectStandardError = true,
                    CreateNoWindow = true
                };

                using (var p = Process.Start(psi))
                {
                    string stdout = p.StandardOutput.ReadToEnd();
                    string stderr = p.StandardError.ReadToEnd();
                    p.WaitForExit();

                    if (p.ExitCode != 0)
                        throw new InvalidOperationException("schtasks вернул " + p.ExitCode + ": " + (stdout + stderr).Trim());
                }

                Console.WriteLine("Задача '" + taskName + "' зарегистрирована на " + at.ToString("yyyy-MM-dd HH:mm:ss") + ".");
            }
            finally
            {
                try { File.Delete(tmp); } catch { /* ignore */ }
            }
        }

        public static void Delete(string taskName)
        {
            Run("schtasks.exe", string.Format("/Delete /TN {0} /F", Quote(taskName)));
            Console.WriteLine("Задача '" + taskName + "' удалена.");
        }

        public static string Run(string fileName, string arguments)
        {
            var psi = new ProcessStartInfo
            {
                FileName = fileName,
                Arguments = arguments,
                UseShellExecute = false,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                CreateNoWindow = true
            };
            using (var p = Process.Start(psi))
            {
                string output = p.StandardOutput.ReadToEnd() + p.StandardError.ReadToEnd();
                p.WaitForExit();
                return output.Trim();
            }
        }

        private static string BuildXml(string taskName, string triggerXml, string exe, string arguments, string description)
        {
            var doc = new XmlDocument();
            var ns = "http://schemas.microsoft.com/windows/2004/02/mit/task";

            doc.LoadXml(
                "<?xml version=\"1.0\" encoding=\"UTF-16\"?>" +
                "<Task version=\"1.2\" xmlns=\"" + ns + "\">" +
                  "<RegistrationInfo>" +
                    "<Author>ReminderNotify</Author>" +
                    "<Description></Description>" +
                  "</RegistrationInfo>" +
                  // Порядок элементов = порядок в XSD Планировщика (taskType:
                  // RegistrationInfo, Triggers, Settings, Principals, Actions).
                  // Иначе schtasks: "The task XML contains an unexpected node".
                  "<Triggers>" + triggerXml + "</Triggers>" +
                  "<Settings>" +
                    "<AllowStartOnDemand>true</AllowStartOnDemand>" +
                    "<MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>" +
                    "<DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>" +
                    "<StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>" +
                    "<AllowHardTerminate>true</AllowHardTerminate>" +
                    "<StartWhenAvailable>true</StartWhenAvailable>" +
                    "<RunOnlyIfNetworkAvailable>false</RunOnlyIfNetworkAvailable>" +
                    "<IdleSettings>" +
                      "<StopOnIdleEnd>false</StopOnIdleEnd>" +
                      "<RestartOnIdle>false</RestartOnIdle>" +
                    "</IdleSettings>" +
                    "<Enabled>true</Enabled>" +
                    "<Hidden>false</Hidden>" +
                    "<ExecutionTimeLimit>PT5M</ExecutionTimeLimit>" +
                    "<Priority>7</Priority>" +
                    "<RunOnlyIfIdle>false</RunOnlyIfIdle>" +
                    "<WakeToRun>false</WakeToRun>" +
                  "</Settings>" +
                  "<Principals>" +
                    "<Principal id=\"Author\">" +
                      "<UserId></UserId>" +
                      "<LogonType>InteractiveToken</LogonType>" +
                      "<RunLevel>LeastPrivilege</RunLevel>" +
                    "</Principal>" +
                  "</Principals>" +
                  "<Actions Context=\"Author\">" +
                    "<Exec>" +
                      "<Command></Command>" +
                      "<Arguments></Arguments>" +
                    "</Exec>" +
                  "</Actions>" +
                "</Task>");

            var nsm = new XmlNamespaceManager(doc.NameTable);
            nsm.AddNamespace("t", ns);

            Action<string, string> setText = (xpath, value) =>
            {
                var node = doc.SelectSingleNode(xpath, nsm);
                if (node == null) throw new InvalidOperationException("Не найден узел " + xpath);
                node.InnerText = value ?? string.Empty;
            };

            setText("//t:RegistrationInfo/t:Description", description);
            setText("//t:Principals/t:Principal/t:UserId",
                System.Security.Principal.WindowsIdentity.GetCurrent().User.Value);
            setText("//t:Actions/t:Exec/t:Command", exe);
            setText("//t:Actions/t:Exec/t:Arguments", arguments);

            return doc.OuterXml;
        }

        private static string PsQuote(string value)
        {
            // Внутри одинарных кавычек PowerShell экранирование — удвоение кавычки
            if (value == null) value = string.Empty;
            value = value.Replace("\r\n", " ").Replace("\n", " ");
            return "'" + value.Replace("'", "''") + "'";
        }

        private static string Quote(string value)
        {
            if (value == null) value = string.Empty;
            return "\"" + value.Replace("\"", "\\\"") + "\"";
        }
    }
}
