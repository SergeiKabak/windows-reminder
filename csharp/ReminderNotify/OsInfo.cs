using System;
using Microsoft.Win32;

namespace ReminderNotify
{
    /// <summary>
    /// Надёжное определение версии Windows.
    /// Environment.OSVersion без манифеста возвращает 6.2.9200 на Windows 10/11,
    /// поэтому берём номер сборки из реестра.
    /// </summary>
    public static class OsInfo
    {
        public static int BuildNumber
        {
            get
            {
                try
                {
                    using (var key = Registry.LocalMachine.OpenSubKey(@"SOFTWARE\Microsoft\Windows NT\CurrentVersion"))
                    {
                        if (key != null)
                        {
                            var s = key.GetValue("CurrentBuildNumber") as string
                                    ?? key.GetValue("CurrentBuild") as string;
                            int build;
                            if (!string.IsNullOrEmpty(s) && int.TryParse(s, out build) && build > 0)
                                return build;
                        }
                    }
                }
                catch
                {
                    // игнорируем и падаем в Environment.OSVersion
                }

                return Environment.OSVersion.Version.Build;
            }
        }

        /// <summary>Windows 7 / Vista / XP — toast недоступен, только balloon.</summary>
        public static bool IsWindows7OrOlder
        {
            get { return BuildNumber < 9200; }
        }

        public static bool IsWindows8OrNewer
        {
            get { return BuildNumber >= 9200; }
        }

        public static bool IsWindows10OrNewer
        {
            get { return BuildNumber >= 10240; }
        }

        public static string FriendlyName
        {
            get
            {
                var b = BuildNumber;
                if (b >= 22000) return "Windows 11 (build " + b + ")";
                if (b >= 10240) return "Windows 10 (build " + b + ")";
                if (b >= 9600) return "Windows 8.1 (build " + b + ")";
                if (b >= 9200) return "Windows 8 (build " + b + ")";
                if (b >= 7600) return "Windows 7 (build " + b + ")";
                return "Windows (build " + b + ")";
            }
        }
    }
}
