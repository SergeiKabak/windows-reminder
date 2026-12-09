using System;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;

namespace ReminderNotify
{
    /// <summary>
    /// Приложение собрано как WinExe (оконная подсистема) — иначе Планировщик
    /// на секунду мигает окном консоли при каждом срабатывании. Плата за это:
    /// «консоли нет». Поэтому:
    ///
    ///   1. если exe запустили из cmd/PowerShell — подцепляемся к консоли
    ///      родителя (AttachConsole) и выводим как обычная консольная программа;
    ///   2. всё важное всегда пишем в %TEMP%\ReminderNotify.log, потому что
    ///      задача из Планировщика работает скрыто и увидеть вывод негде.
    /// </summary>
    internal static class ConsoleIo
    {
        private const int AttachParentProcess = -1;
        private const uint GenericWrite = 0x40000000;
        private const uint FileShareWrite = 0x00000002;
        private const uint OpenExisting = 3;
        private static readonly IntPtr InvalidHandle = new IntPtr(-1);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool AttachConsole(int processId);

        [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        private static extern IntPtr CreateFileW(string fileName, uint desiredAccess, uint shareMode,
            IntPtr securityAttributes, uint creationDisposition, uint flags, IntPtr template);

        private static bool _attached;

        public static string LogPath
        {
            get { return Path.Combine(Path.GetTempPath(), "ReminderNotify.log"); }
        }

        /// <summary>Подключиться к консоли родителя, если она есть. Молча ничего не делает при неудаче.</summary>
        public static void TryAttach()
        {
            if (_attached) return;

            try
            {
                if (!AttachConsole(AttachParentProcess)) return;

                if (IsValid(CreateFileW("CONOUT$", GenericWrite, FileShareWrite, IntPtr.Zero, OpenExisting, 0, IntPtr.Zero)))
                {
                    Console.SetOut(new StreamWriter(Console.OpenStandardOutput(), Encoding.UTF8) { AutoFlush = true });
                }

                if (IsValid(CreateFileW("CONIN$", GenericWrite, FileShareWrite, IntPtr.Zero, OpenExisting, 0, IntPtr.Zero)))
                {
                    Console.SetIn(new StreamReader(Console.OpenStandardInput(), Encoding.UTF8));
                }

                _attached = true;
            }
            catch
            {
                // нет консоли — не беда, останется только лог-файл
            }
        }

        public static void Info(string message)
        {
            WriteLine(message, false);
        }

        public static void Error(string message)
        {
            WriteLine(message, true);
        }

        private static void WriteLine(string message, bool isError)
        {
            string line = (isError ? "ERROR: " : string.Empty) + message;

            if (_attached)
            {
                try
                {
                    if (isError) Console.Error.WriteLine(message);
                    else Console.WriteLine(message);
                }
                catch
                {
                    // консоль могла закрыться — не падаем
                }
            }

            try
            {
                File.AppendAllText(LogPath,
                    DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss") + " " + line + Environment.NewLine,
                    Encoding.UTF8);
            }
            catch
            {
                // лог недоступен — тоже не повод падать
            }
        }

        private static bool IsValid(IntPtr handle)
        {
            return handle != IntPtr.Zero && handle != InvalidHandle;
        }
    }
}
