using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Threading;

namespace RobloxClicker
{
    internal static class RobloxWindow
    {
        // Roblox Player (desktop and packaged builds). Studio is deliberately excluded.
        private static bool IsRobloxProcessName(string name)
        {
            if (string.IsNullOrEmpty(name))
            {
                return false;
            }
            return name.StartsWith("RobloxPlayer", StringComparison.OrdinalIgnoreCase)
                || name.Equals("Windows10Universal", StringComparison.OrdinalIgnoreCase);
        }

        public static bool IsPidForeground(int pid)
        {
            if (pid <= 0)
            {
                return false;
            }
            IntPtr hWnd = Native.GetForegroundWindow();
            if (hWnd == IntPtr.Zero)
            {
                return false;
            }
            uint foregroundPid;
            Native.GetWindowThreadProcessId(hWnd, out foregroundPid);
            return (int)foregroundPid == pid;
        }

        public static int GetForegroundRobloxPid()
        {
            IntPtr hWnd = Native.GetForegroundWindow();
            if (hWnd == IntPtr.Zero)
            {
                return 0;
            }
            uint pid;
            Native.GetWindowThreadProcessId(hWnd, out pid);
            if (pid == 0 || pid > int.MaxValue)
            {
                return 0;
            }
            return IsRobloxProcessName(GetProcessName((int)pid)) ? (int)pid : 0;
        }

        /// <summary>
        /// Finds the topmost visible Roblox top-level window. Returns 0 when Roblox is not running.
        /// The clicker is never injected into a background window; the window is made active
        /// before the engine is allowed to start.
        /// </summary>
        public static IntPtr FindTopmostRobloxWindow(out int pid)
        {
            IntPtr found = IntPtr.Zero;
            int foundPid = 0;
            Dictionary<int, bool> cache = new Dictionary<int, bool>();

            Native.EnumWindowsProc callback = delegate(IntPtr hWnd, IntPtr lParam)
            {
                if (!Native.IsWindowVisible(hWnd) || Native.GetWindow(hWnd, Native.GW_OWNER) != IntPtr.Zero)
                {
                    return true;
                }
                if (Native.GetWindowTextLength(hWnd) == 0)
                {
                    return true;
                }

                uint windowPid;
                Native.GetWindowThreadProcessId(hWnd, out windowPid);
                int key = (int)windowPid;
                bool isRoblox;
                if (!cache.TryGetValue(key, out isRoblox))
                {
                    isRoblox = IsRobloxProcessName(GetProcessName(key));
                    cache[key] = isRoblox;
                }

                if (isRoblox)
                {
                    found = hWnd;
                    foundPid = key;
                    return false;
                }
                return true;
            };

            Native.EnumWindows(callback, IntPtr.Zero);
            pid = foundPid;
            return found;
        }

        /// <summary>
        /// Activates a Roblox window and waits briefly until it really owns the foreground.
        /// Used only for the START button, which cannot be clicked without focusing this app.
        /// </summary>
        public static bool TryActivateRoblox(out int pid)
        {
            pid = GetForegroundRobloxPid();
            if (pid != 0)
            {
                return true;
            }

            int targetPid;
            IntPtr hWnd = FindTopmostRobloxWindow(out targetPid);
            if (hWnd == IntPtr.Zero)
            {
                pid = 0;
                return false;
            }

            if (Native.IsIconic(hWnd))
            {
                Native.ShowWindow(hWnd, Native.SW_RESTORE);
            }
            Native.SetForegroundWindow(hWnd);

            for (int i = 0; i < 25; i++)
            {
                if (IsPidForeground(targetPid))
                {
                    pid = targetPid;
                    return true;
                }
                Thread.Sleep(10);
            }

            pid = 0;
            return false;
        }

        private static string GetProcessName(int pid)
        {
            if (pid <= 0)
            {
                return null;
            }
            try
            {
                using (Process process = Process.GetProcessById(pid))
                {
                    return process.ProcessName;
                }
            }
            catch (ArgumentException)
            {
                return null;
            }
            catch (InvalidOperationException)
            {
                return null;
            }
            catch (System.ComponentModel.Win32Exception)
            {
                return null;
            }
        }
    }
}
