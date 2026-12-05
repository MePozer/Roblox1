using System;
using System.Drawing;
using System.Globalization;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Windows.Forms;

namespace RobloxClicker.Tests
{
    /// <summary>
    /// Test-only foreground target. It is run from a copy named RobloxPlayerBeta.exe
    /// and records every low-level keyboard and mouse event. It never blocks input.
    /// </summary>
    internal static class TestHost
    {
        private const string WindowTitle = "Roblox Test Host";

        private static StreamWriter _writer;
        private static readonly object LogLock = new object();
        private static System.Diagnostics.Stopwatch _clock;
        private static Form _form;
        private static IntPtr _keyboardHook;
        private static IntPtr _mouseHook;
        private static TestNative.HookProc _keyboardProc;
        private static TestNative.HookProc _mouseProc;
        private static bool _hooksReady;

        public static int Run(string[] args)
        {
            if (args.Length < 2)
            {
                return 2;
            }

            string logPath = args[1];
            FileStream stream = new FileStream(
                logPath, FileMode.Create, FileAccess.Write, FileShare.Read);
            _writer = new StreamWriter(stream, new UTF8Encoding(false));
            _writer.AutoFlush = true;
            _clock = System.Diagnostics.Stopwatch.StartNew();

            Log("HOST_PID", System.Diagnostics.Process.GetCurrentProcess().Id, false, 0, 0);

            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);

            _form = new Form();
            _form.Text = WindowTitle;
            _form.FormBorderStyle = FormBorderStyle.FixedSingle;
            _form.MinimizeBox = false;
            _form.MaximizeBox = false;
            _form.StartPosition = FormStartPosition.CenterScreen;
            _form.ClientSize = new Size(560, 320);
            _form.TopMost = true;
            _form.BackColor = Color.FromArgb(28, 28, 32);

            Label label = new Label();
            label.Dock = DockStyle.Fill;
            label.TextAlign = ContentAlignment.MiddleCenter;
            label.ForeColor = Color.White;
            label.Font = new Font("Segoe UI", 12F, FontStyle.Regular, GraphicsUnit.Point);
            label.Text = "Roblox Test Host\r\n\r\n"
                + "Тестовое окно вместо Roblox.\r\n"
                + "Не закрывайте его и не переключайте фокус во время теста.";
            _form.Controls.Add(label);

            _form.Shown += delegate
            {
                _form.Activate();
                _form.BringToFront();
                TestNative.SetForegroundWindow(_form.Handle);
                Log("READY", 0, false, 0, 0);
            };
            _form.FormClosed += delegate
            {
                UninstallHooks();
                Log("CLOSE", 0, false, 0, 0);
            };

            InstallHooks();
            if (!_hooksReady)
            {
                Log("HOOK_ERROR", Marshal.GetLastWin32Error(), false, 0, 0);
            }

            Application.Run(_form);

            UninstallHooks();
            lock (LogLock)
            {
                try
                {
                    _writer.Flush();
                    _writer.Dispose();
                }
                catch
                {
                }
            }
            return 0;
        }

        private static void InstallHooks()
        {
            _keyboardProc = KeyboardHook;
            _mouseProc = MouseHook;
            IntPtr module = TestNative.GetModuleHandle(null);
            _keyboardHook = TestNative.SetWindowsHookEx(
                TestNative.WH_KEYBOARD_LL, _keyboardProc, module, 0);
            if (_keyboardHook == IntPtr.Zero)
            {
                _keyboardHook = TestNative.SetWindowsHookEx(
                    TestNative.WH_KEYBOARD_LL, _keyboardProc, IntPtr.Zero, 0);
            }
            _mouseHook = TestNative.SetWindowsHookEx(
                TestNative.WH_MOUSE_LL, _mouseProc, module, 0);
            if (_mouseHook == IntPtr.Zero)
            {
                _mouseHook = TestNative.SetWindowsHookEx(
                    TestNative.WH_MOUSE_LL, _mouseProc, IntPtr.Zero, 0);
            }
            _hooksReady = _keyboardHook != IntPtr.Zero && _mouseHook != IntPtr.Zero;
        }

        private static void UninstallHooks()
        {
            if (_keyboardHook != IntPtr.Zero)
            {
                TestNative.UnhookWindowsHookEx(_keyboardHook);
                _keyboardHook = IntPtr.Zero;
            }
            if (_mouseHook != IntPtr.Zero)
            {
                TestNative.UnhookWindowsHookEx(_mouseHook);
                _mouseHook = IntPtr.Zero;
            }
            _hooksReady = false;
        }

        private static IntPtr KeyboardHook(int nCode, IntPtr wParam, IntPtr lParam)
        {
            if (nCode >= 0)
            {
                TestNative.KBDLLHOOKSTRUCT data =
                    (TestNative.KBDLLHOOKSTRUCT)Marshal.PtrToStructure(
                        lParam, typeof(TestNative.KBDLLHOOKSTRUCT));
                int message = wParam.ToInt32();
                string kind = (message == TestNative.WM_KEYDOWN
                    || message == TestNative.WM_SYSKEYDOWN) ? "KD" : "KU";
                bool injected = (data.flags & 0x10) != 0;
                Log(kind, (int)data.vkCode, injected, 0, 0);
            }
            return TestNative.CallNextHookEx(_keyboardHook, nCode, wParam, lParam);
        }

        private static IntPtr MouseHook(int nCode, IntPtr wParam, IntPtr lParam)
        {
            if (nCode >= 0)
            {
                TestNative.MSLLHOOKSTRUCT data =
                    (TestNative.MSLLHOOKSTRUCT)Marshal.PtrToStructure(
                        lParam, typeof(TestNative.MSLLHOOKSTRUCT));
                int message = wParam.ToInt32();
                bool injected = (data.flags & 0x01) != 0;
                if (message == TestNative.WM_LBUTTONDOWN)
                {
                    Log("MD", 0, injected, data.pt.X, data.pt.Y);
                }
                else if (message == TestNative.WM_LBUTTONUP)
                {
                    Log("MU", 0, injected, data.pt.X, data.pt.Y);
                }
                else if (message == TestNative.WM_RBUTTONDOWN)
                {
                    Log("RD", 0, injected, data.pt.X, data.pt.Y);
                }
                else if (message == TestNative.WM_RBUTTONUP)
                {
                    Log("RU", 0, injected, data.pt.X, data.pt.Y);
                }
                else if (message == TestNative.WM_MOUSEMOVE)
                {
                    Log("MM", 0, injected, data.pt.X, data.pt.Y);
                }
            }
            return TestNative.CallNextHookEx(_mouseHook, nCode, wParam, lParam);
        }

        private static void Log(string kind, int value, bool injected, int x, int y)
        {
            if (_writer == null)
            {
                return;
            }
            double ms = _clock.Elapsed.TotalMilliseconds;
            string line = ms.ToString("F3", CultureInfo.InvariantCulture)
                + "|" + kind
                + "|" + value.ToString(CultureInfo.InvariantCulture)
                + "|" + (injected ? "1" : "0")
                + "|" + x.ToString(CultureInfo.InvariantCulture)
                + "|" + y.ToString(CultureInfo.InvariantCulture);
            lock (LogLock)
            {
                try
                {
                    _writer.WriteLine(line);
                }
                catch
                {
                }
            }
        }
    }
}
