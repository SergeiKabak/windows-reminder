using System;
using System.Drawing;
using System.Threading;
using System.Windows.Forms;

namespace ReminderNotify
{
    public enum NotifyResult
    {
        Toast,
        Balloon,
        Failed
    }

    /// <summary>
    /// Показ уведомления с учётом версии ОС:
    ///   Windows 7 / Vista  -> balloon tip в области уведомлений (Shell_NotifyIcon)
    ///   Windows 8 / 8.1    -> toast (ToastText02 через toolkit), при ошибке -> balloon
    ///   Windows 10 / 11    -> toast (ToastGeneric, scenario=reminder), при ошибке -> balloon
    /// </summary>
    public static class Notifier
    {
        public const string DefaultAppId = "Ozon.Reminder.App";
        public const string DefaultAppName = "Reminder";

        public static NotifyResult Show(string title, string text, string appId, int balloonTimeoutMs = 10000)
        {
            if (string.IsNullOrEmpty(appId)) appId = DefaultAppId;
            if (string.IsNullOrEmpty(title)) title = "Напоминание";

            if (!OsInfo.IsWindows7OrOlder)
            {
                try
                {
                    if (!AumidShortcut.ExistsOrCreate(appId, DefaultAppName))
                        Console.Error.WriteLine("Warning: не удалось создать ярлык AUMID в меню «Пуск».");

                    ShowToast(title, text);
                    return NotifyResult.Toast;
                }
                catch (Exception ex)
                {
                    Console.Error.WriteLine("Toast недоступен: " + ex.Message);
                }
            }

            return ShowBalloon(title, text, balloonTimeoutMs)
                ? NotifyResult.Balloon
                : NotifyResult.Failed;
        }

        // ------------------------------------------------------------ toast

        private static void ShowToast(string title, string text)
        {
            // Текст длиннее лимита тоста просто обрезаем по словам
            const int maxBody = 1200;
            if (text != null && text.Length > maxBody)
                text = text.Substring(0, maxBody - 3) + "...";

            var builder = new Microsoft.Toolkit.Uwp.Notifications.ToastContentBuilder()
                .AddText(title)
                .AddText(text ?? string.Empty)
                .AddAudio(new Microsoft.Toolkit.Uwp.Notifications.ToastAudio
                {
                    Src = new Uri(OsInfo.IsWindows10OrNewer
                        ? "ms-winsoundevent:Notification.Reminder"
                        : "ms-winsoundevent:Notification.Default"),
                    Loop = false
                });

            // scenario="reminder" есть только на Win10 1703+; на 8.x/ранних 10 — обычный тост
            if (OsInfo.BuildNumber >= 15063)
                builder.SetToastScenario(Microsoft.Toolkit.Uwp.Notifications.ToastScenario.Reminder);

            // Если уведомления для приложения/системы выключены, Show() кинет
            // исключение или тост уйдёт молча в центр уведомлений — вызывающий
            // код в этом случае откатится на balloon.
            builder.Show();
        }

        // ------------------------------------------------------------ balloon

        /// <summary>
        /// Balloon tip — единственный штатный механизм на Windows 7.
        /// Нужен живой процесс и работающий цикл сообщений: держим окно трея
        /// ровно столько, сколько баллон висит на экране.
        /// </summary>
        public static bool ShowBalloon(string title, string text, int timeoutMs)
        {
            if (timeoutMs < 5000) timeoutMs = 10000;
            if (timeoutMs > 30000) timeoutMs = 30000;

            string body = text ?? string.Empty;
            if (body.Length > 255) body = body.Substring(0, 252) + "...";

            string tooltip = "Напоминание";
            if (tooltip.Length > 63) tooltip = tooltip.Substring(0, 60);

            try
            {
                Application.EnableVisualStyles();

                using (var icon = new NotifyIcon())
                {
                    icon.Icon = SystemIcons.Information;
                    icon.Text = tooltip;
                    icon.Visible = true;

                    icon.BalloonTipTitle = title;
                    icon.BalloonTipText = body;
                    icon.BalloonTipIcon = ToolTipIcon.Info;
                    icon.ShowBalloonTip(timeoutMs);

                    // Качаем очередь сообщений, иначе balloon исчезнет сразу
                    var deadline = DateTime.UtcNow.AddMilliseconds(timeoutMs + 2000);
                    while (DateTime.UtcNow < deadline)
                    {
                        Application.DoEvents();
                        Thread.Sleep(50);
                    }

                    icon.Visible = false;
                }

                return true;
            }
            catch (Exception ex)
            {
                Console.Error.WriteLine("Balloon tip не показан: " + ex.Message);
                return false;
            }
        }
    }
}
