using System;
using System.IO;
using System.Runtime.InteropServices;

namespace ReminderNotify
{
    /// <summary>
    /// Ярлык в меню «Пуск» с System.AppUserModel.ID = AUMID.
    ///
    /// На Windows 8 / 8.1 toast без такого ярлыка НЕ показывается вообще (без ошибки).
    /// На Windows 10 / 11 ярлык нужен для стабильной группировки уведомлений,
    /// корректной работы действий и настроек «Уведомления» для приложения.
    /// </summary>
    public static class AumidShortcut
    {
        private static readonly Guid AppUserModelIdKey = new Guid("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3");

        public static string GetShortcutPath(string appName)
        {
            var programs = Environment.GetFolderPath(Environment.SpecialFolder.Programs);
            return Path.Combine(Path.Combine(programs, appName), appName + ".lnk");
        }

        public static bool ExistsOrCreate(string appId, string appName)
        {
            if (OsInfo.IsWindows7OrOlder) return true; // на Win7 ярлык не нужен

            var lnk = GetShortcutPath(appName);
            try
            {
                if (!File.Exists(lnk))
                {
                    Directory.CreateDirectory(Path.GetDirectoryName(lnk));

                    var executable = System.Reflection.Assembly.GetEntryAssembly() != null
                        ? System.Reflection.Assembly.GetEntryAssembly().Location
                        : Path.Combine(Environment.SystemDirectory, "WindowsPowerShell", "v1.0", "powershell.exe");

                    var wshType = Type.GetTypeFromProgID("WScript.Shell");
                    if (wshType == null) return false;

                    dynamic wsh = Activator.CreateInstance(wshType);
                    dynamic sc = wsh.CreateShortcut(lnk);
                    sc.TargetPath = executable == null
                        ? Path.Combine(Environment.SystemDirectory, "WindowsPowerShell", "v1.0", "powershell.exe")
                        : executable;
                    sc.WorkingDirectory = Path.GetDirectoryName(sc.TargetPath);
                    sc.IconLocation = Path.Combine(Environment.SystemDirectory, "Shell32.dll") + ",13";
                    sc.Description = "Reminder notifications";
                    sc.Save();
                }

                PropertyStore.SetString(lnk, AppUserModelIdKey, 5, appId); // PKEY_AppUserModel_ID
                return true;
            }
            catch (Exception ex)
            {
                Console.Error.WriteLine("AumidShortcut: " + ex.Message);
                return false;
            }
        }

        // ------------------------------------------------- IPropertyStore interop

        internal static class PropertyStore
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

            private const uint GpsReadWrite = 0x00000002;
            private const ushort VtLpwstr = 31;

            public static void SetString(string filePath, Guid formatId, int propertyId, string value)
            {
                var iid = new Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99");
                IPropertyStore store = null;
                var pv = new PropVariant { VariantType = VtLpwstr, PointerValue = Marshal.StringToCoTaskMemUni(value) };
                try
                {
                    store = SHGetPropertyStoreFromParsingName(filePath, IntPtr.Zero, GpsReadWrite, ref iid);
                    var key = new PropertyKey { FormatId = formatId, PropertyId = propertyId };
                    int hr = store.SetValue(ref key, ref pv);
                    if (hr != 0) Marshal.ThrowExceptionForHR(hr);
                    hr = store.Commit();
                    if (hr != 0) Marshal.ThrowExceptionForHR(hr);
                }
                finally
                {
                    PropVariantClear(ref pv);
                    if (store != null && Marshal.IsComObject(store)) Marshal.ReleaseComObject(store);
                }
            }
        }
    }
}
