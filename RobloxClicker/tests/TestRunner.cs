using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Globalization;
using System.IO;
using System.Reflection;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Windows.Forms;

namespace RobloxClicker.Tests
{
    internal static class Program
    {
        private const string HostWindowTitle = "Roblox Test Host";

        private const int VK_CONTROL = 0x11;
        private const int VK_MENU = 0x12;
        private const int VK_SHIFT = 0x10;
        private const int VK_ESCAPE = 0x1B;
        private const int VK_CAPITAL = 0x14;
        private const int VK_SPACE = 0x20;
        private const int VK_F6 = 0x75;
        private const int VK_F7 = 0x76;
        private const int VK_F8 = 0x77;
        private const int VK_F9 = 0x78;
        private const int VK_F10 = 0x79;
        private const int VK_R = 0x52;
        private const int VK_E = 0x45;
        private const int VK_G = 0x47;
        private const int VK_Q = 0x51;
        private const int VK_ONE = 0x31;
        private const int VK_X = 0x58;

        private const uint MOD_ALT = 1;
        private const uint MOD_CONTROL = 2;
        private const uint MOD_SHIFT = 4;
        private const uint MOD_NOREPEAT = 0x4000;

        private const uint WM_CLOSE = 0x0010;
        private const uint BM_CLICK = 0x00F5;

        private static string _appPath;
        private static string _runDir;
        private static string _hostLog;
        private static string _settingsPath;
        private static string _settingsBackup;
        private static bool _settingsExisted;
        private static Process _app;
        private static Process _host;
        private static IntPtr _appWnd;
        private static IntPtr _hostWnd;
        private static int _appPid;
        private static int _hostPid;
        private static bool _hostHidden;

        private static IntPtr _modeField1;
        private static IntPtr _modeField2;
        private static IntPtr _modeField3;
        private static IntPtr _hotkeyField;
        private static IntPtr _startButton;
        private static IntPtr _statusPill;
        private static IntPtr _delayBox;
        private static IntPtr _hintLabel;
        private static IntPtr _f7Label;
        private static IntPtr _card1;
        private static IntPtr _card2;
        private static IntPtr _card3;

        private static int _mode;
        private static int _key1;
        private static int _key2;
        private static int _key3;
        private static int _delay;
        private static uint _launchModifiers;
        private static int _launchKey;

        private static TestNative.POINT _originalCursor;
        private static StreamWriter _report;
        private static int _pass;
        private static int _fail;
        private static int _skipped;

        private static Form _hotkeyOwner;
        private static readonly int DummyHotkeyId = 0x5A5A;
        private static bool _dummyHotkeyRegistered;

        private static readonly CultureInfo Inv = CultureInfo.InvariantCulture;

        [STAThread]
        private static int Main(string[] args)
        {
            if (args.Length > 0 && args[0] == "--host")
            {
                return TestHost.Run(args);
            }
            return RunTests(args);
        }

        private static int RunTests(string[] args)
        {
            try
            {
                Console.OutputEncoding = new UTF8Encoding(false);
            }
            catch
            {
            }

            string exeDir = Path.GetDirectoryName(Assembly.GetExecutingAssembly().Location);
            string projectRoot = Path.GetFullPath(Path.Combine(exeDir, "..", ".."));
            _appPath = args.Length > 0
                ? Path.GetFullPath(args[0])
                : Path.GetFullPath(Path.Combine(projectRoot, "out", "Roblox Clicker.exe"));
            _runDir = Path.Combine(
                exeDir, "evidence", DateTime.Now.ToString("yyyyMMdd-HHmmss", Inv));
            Directory.CreateDirectory(_runDir);
            _report = new StreamWriter(
                Path.Combine(_runDir, "report.txt"), false, new UTF8Encoding(false));
            _report.AutoFlush = true;

            WriteHeader(projectRoot);
            if (!File.Exists(_appPath))
            {
                WriteLine("FAIL  приложение не найдено: " + _appPath);
                CloseReport();
                return 2;
            }

            Process[] existing = Process.GetProcessesByName("Roblox Clicker");
            if (existing.Length > 0)
            {
                WriteLine("FAIL  уже запущен Roblox Clicker. Закройте его и повторите тест.");
                CloseReport();
                return 2;
            }

            PrepareSettings();
            TestNative.GetCursorPos(out _originalCursor);
            ReportUserRoblox();
            WriteLine("Тест работает с тестовым окном-двойником Roblox. "
                + "Настоящий Roblox не активируется и не получает тестовый ввод.");
            WriteLine("Идёт реальная инъекция клавиш и мыши; не трогайте ввод во время теста.");
            WriteLine("Старт через 2 секунды...");
            Thread.Sleep(2000);

            int result = 2;
            try
            {
                StartHost();
                StartApp();
                FindControls();
                HideHost();
                EnsureAppForeground();
                CaptureInitialScreenshots();
                CheckInitialState();
                RunAllTests();
                result = _fail == 0 ? 0 : 1;
            }
            catch (TestAbortException ex)
            {
                WriteLine("");
                WriteLine("ABORT  " + ex.Message);
                _fail++;
                result = 1;
            }
            catch (Exception ex)
            {
                WriteLine("");
                WriteLine("ABORT  непредвиденная ошибка теста: " + ex);
                _fail++;
                result = 1;
            }
            finally
            {
                Cleanup();
                WriteSummary();
                CloseReport();
            }
            return result;
        }

        private static void RunAllTests()
        {
            TestModeSelection();
            TestKeyBinding();
            TestHotkeyAssignment();
            TestPersistence();
            TestOldSettingsCompatibility();
            TestOccupiedHotkeyAtStartup();
            TestPartialAcceptanceMask();
            TestOnlyKeyMode();
            TestKeyAndLmbMode();
            TestThirdMode();
            TestMinimumDelay();
            TestEmergencyStop();
            TestFocusLoss();
            TestParallelInput();
            TestStartButtonAutoActivation();
            TestNoParallelLoops();
            TestCloseWhileRunning();

            WriteLine("");
            WriteLine("Примечание: живая игра Roblox в прогоне не участвовала.");
            WriteLine("Приём SendInput клиентом Roblox, физическое управление в игре "
                + "и античит остаются UNVERIFIED до ручного теста.");
        }

        // ---------------------------------------------------------------- setup

        private static void WriteHeader(string projectRoot)
        {
            WriteLine("Roblox Clicker — автоматический тест (обновлённая версия)");
            WriteLine("Дата: " + DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss", Inv));
            WriteLine("OS: " + Environment.OSVersion.VersionString);
            WriteLine(".NET: " + Environment.Version);
            WriteLine("Проект: " + projectRoot);
            WriteLine("Приложение: " + _appPath);
            try
            {
                FileInfo fi = new FileInfo(_appPath);
                WriteLine("Размер: " + fi.Length + " байт, изменён: "
                    + fi.LastWriteTime.ToString("yyyy-MM-dd HH:mm:ss", Inv));
                FileVersionInfo vi = FileVersionInfo.GetVersionInfo(_appPath);
                WriteLine("Версия файла: " + vi.FileVersion);
                using (FileStream fs = File.OpenRead(_appPath))
                using (SHA256 sha = SHA256.Create())
                {
                    WriteLine("SHA256: "
                        + BitConverter.ToString(sha.ComputeHash(fs)).Replace("-", ""));
                }
            }
            catch (Exception ex)
            {
                WriteLine("Не удалось прочитать сведения о файле: " + ex.Message);
            }
            WriteLine("Каталог доказательств: " + _runDir);
            WriteLine("");
        }

        private static void PrepareSettings()
        {
            _settingsPath = Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                "RobloxClicker",
                "settings.ini");
            _settingsBackup = Path.Combine(_runDir, "settings-original.ini");
            _settingsExisted = File.Exists(_settingsPath);
            if (_settingsExisted)
            {
                File.Copy(_settingsPath, _settingsBackup, true);
            }
            if (File.Exists(_settingsPath))
            {
                File.Delete(_settingsPath);
            }
        }

        private static void RestoreSettings()
        {
            try
            {
                if (_settingsExisted && File.Exists(_settingsBackup))
                {
                    string directory = Path.GetDirectoryName(_settingsPath);
                    if (!Directory.Exists(directory))
                    {
                        Directory.CreateDirectory(directory);
                    }
                    File.Copy(_settingsBackup, _settingsPath, true);
                    File.Delete(_settingsBackup);
                }
                else if (!_settingsExisted && File.Exists(_settingsPath))
                {
                    File.Delete(_settingsPath);
                }
            }
            catch (Exception ex)
            {
                WriteLine("WARN  восстановление настроек: " + ex.Message);
            }
        }

        private static void ReportUserRoblox()
        {
            Process[] roblox = Process.GetProcessesByName("RobloxPlayerBeta");
            StringBuilder text = new StringBuilder();
            for (int i = 0; i < roblox.Length; i++)
            {
                if (i > 0)
                {
                    text.Append(", ");
                }
                text.Append(roblox[i].Id);
            }
            WriteLine("Процессы RobloxPlayerBeta (включая будущий тестовый): "
                + (text.Length == 0 ? "нет" : text.ToString()));
        }

        private static void StartHost()
        {
            string hostExe = Path.Combine(_runDir, "RobloxPlayerBeta.exe");
            File.Copy(Assembly.GetExecutingAssembly().Location, hostExe, true);
            _hostLog = Path.Combine(_runDir, "events.log");

            ProcessStartInfo psi = new ProcessStartInfo(
                hostExe, "--host \"" + _hostLog + "\"");
            psi.UseShellExecute = false;
            psi.CreateNoWindow = true;
            psi.WorkingDirectory = _runDir;
            _host = Process.Start(psi);
            if (_host == null)
            {
                throw new TestAbortException("Не удалось запустить тестовое окно.");
            }

            WaitForMainWindow(_host, 8000);
            _hostPid = _host.Id;
            _hostWnd = _host.MainWindowHandle;
            Check(_hostWnd != IntPtr.Zero, "тестовое окно создано");
            if (_hostWnd == IntPtr.Zero)
            {
                throw new TestAbortException("Тестовое окно не появилось.");
            }
            Check(_host.ProcessName == "RobloxPlayerBeta",
                "тестовый процесс называется RobloxPlayerBeta");
            Check(TestNative.Text(_hostWnd) == HostWindowTitle,
                "заголовок тестового окна");
            Thread.Sleep(350);
            List<Ev> events = ReadEvents();
            Check(HasLine(events, "READY"), "тестовый хост готов");
            Check(!HasLine(events, "HOOK_ERROR"), "хуки тестового стенда установлены");
            if (HasLine(events, "HOOK_ERROR"))
            {
                throw new TestAbortException("Тестовый стенд не смог установить хуки.");
            }
            _hostHidden = false;
        }

        private static void StartApp()
        {
            ProcessStartInfo psi = new ProcessStartInfo(_appPath);
            psi.UseShellExecute = false;
            psi.WorkingDirectory = Path.GetDirectoryName(_appPath);
            _app = Process.Start(psi);
            if (_app == null)
            {
                throw new TestAbortException("Не удалось запустить Roblox Clicker.");
            }
            WaitForMainWindow(_app, 8000);
            _appPid = _app.Id;
            _appWnd = _app.MainWindowHandle;
            Check(_appWnd != IntPtr.Zero, "окно Roblox Clicker создано");
            if (_appWnd == IntPtr.Zero)
            {
                throw new TestAbortException("Окно Roblox Clicker не появилось.");
            }
            Check(TestNative.Text(_appWnd) == "Roblox Clicker", "заголовок окна приложения");
            Thread.Sleep(400);
            ReadStateFromFileOrDefaults();
        }

        private static void CloseApp(bool saveSettings)
        {
            if (_app == null || _app.HasExited)
            {
                return;
            }
            try
            {
                TestNative.SendClose(_appWnd);
                if (!_app.WaitForExit(4000))
                {
                    _app.Kill();
                    _app.WaitForExit(2000);
                }
            }
            catch (Exception ex)
            {
                WriteLine("WARN  закрытие приложения: " + ex.Message);
            }
            _appWnd = IntPtr.Zero;
            _app = null;
        }

        private static void WaitForMainWindow(Process process, int timeoutMs)
        {
            Stopwatch watch = Stopwatch.StartNew();
            while (watch.ElapsedMilliseconds < timeoutMs)
            {
                process.Refresh();
                if (process.MainWindowHandle != IntPtr.Zero)
                {
                    return;
                }
                if (process.HasExited)
                {
                    return;
                }
                Thread.Sleep(50);
            }
        }

        // ------------------------------------------------------------- controls

        private static void FindControls()
        {
            _modeField1 = IntPtr.Zero;
            _modeField2 = IntPtr.Zero;
            _modeField3 = IntPtr.Zero;
            _hotkeyField = IntPtr.Zero;
            _startButton = IntPtr.Zero;
            _statusPill = IntPtr.Zero;
            _delayBox = IntPtr.Zero;
            _hintLabel = IntPtr.Zero;
            _f7Label = IntPtr.Zero;

            List<ControlInfo> custom = new List<ControlInfo>();
            List<ControlInfo> statics = new List<ControlInfo>();

            TestNative.EnumWindowsProc callback = delegate(IntPtr hWnd, IntPtr lParam)
            {
                string cls = TestNative.ClassName(hWnd);
                string text = TestNative.Text(hWnd);
                TestNative.RECT rect;
                if (!TestNative.GetWindowRect(hWnd, out rect))
                {
                    return true;
                }
                int height = rect.Bottom - rect.Top;
                int width = rect.Right - rect.Left;
                ControlInfo info = new ControlInfo();
                info.Handle = hWnd;
                info.Text = text;
                info.Height = height;
                info.Width = width;
                info.Top = rect.Top;
                info.Left = rect.Left;
                info.Class = cls;

                if (cls.IndexOf("EDIT", StringComparison.OrdinalIgnoreCase) >= 0)
                {
                    _delayBox = hWnd;
                }
                else if (cls.IndexOf("STATIC", StringComparison.OrdinalIgnoreCase) >= 0)
                {
                    statics.Add(info);
                }
                else if (text.Length > 0)
                {
                    custom.Add(info);
                }
                return true;
            };
            TestNative.EnumChildWindows(_appWnd, callback, IntPtr.Zero);

            List<ControlInfo> fields = new List<ControlInfo>();
            for (int i = 0; i < custom.Count; i++)
            {
                ControlInfo info = custom[i];
                if (info.Text == "STOPPED" || info.Text == "RUNNING")
                {
                    _statusPill = info.Handle;
                }
                else if ((info.Text == "START" || info.Text == "STOP")
                    && info.Height > 40)
                {
                    _startButton = info.Handle;
                }
                else if (info.Height >= 35 && info.Height <= 52
                    && info.Width > 90)
                {
                    fields.Add(info);
                }
            }

            fields.Sort(delegate(ControlInfo a, ControlInfo b)
            {
                int byTop = a.Top.CompareTo(b.Top);
                if (byTop != 0)
                {
                    return byTop;
                }
                return a.Left.CompareTo(b.Left);
            });
            if (fields.Count >= 4)
            {
                // The three mode key fields share the same top; the hotkey field is lower.
                ControlInfo f1 = fields[0];
                ControlInfo f2 = fields[1];
                ControlInfo f3 = fields[2];
                ControlInfo hk = fields[3];
                if (f1.Top != f2.Top || f1.Top != f3.Top)
                {
                    throw new TestAbortException(
                        "Не удалось различить поля трёх режимов по расположению.");
                }
                _modeField1 = f1.Handle;
                _modeField2 = f2.Handle;
                _modeField3 = f3.Handle;
                _hotkeyField = hk.Handle;
            }

            for (int i = 0; i < statics.Count; i++)
            {
                ControlInfo info = statics[i];
                if (info.Height >= 26 && info.Height <= 40)
                {
                    _hintLabel = info.Handle;
                }
                else if (info.Height >= 14 && info.Height < 26)
                {
                    _f7Label = info.Handle;
                }
            }

            Check(_modeField1 != IntPtr.Zero
                && _modeField2 != IntPtr.Zero
                && _modeField3 != IntPtr.Zero,
                "найдены поля клавиш всех трёх режимов");
            Check(_hotkeyField != IntPtr.Zero, "найдено поле горячей клавиши");
            Check(_startButton != IntPtr.Zero, "найдена кнопка START/STOP");
            Check(_statusPill != IntPtr.Zero, "найден индикатор STOPPED/RUNNING");
            Check(_delayBox != IntPtr.Zero, "найдено поле задержки");
            Check(_hintLabel != IntPtr.Zero, "найдена строка подсказки");
            Check(_f7Label != IntPtr.Zero, "найдена подпись F7");
            if (_modeField1 == IntPtr.Zero || _modeField2 == IntPtr.Zero
                || _modeField3 == IntPtr.Zero
                || _hotkeyField == IntPtr.Zero || _startButton == IntPtr.Zero
                || _statusPill == IntPtr.Zero || _delayBox == IntPtr.Zero
                || _hintLabel == IntPtr.Zero || _f7Label == IntPtr.Zero)
            {
                throw new TestAbortException("Не все элементы нового интерфейса найдены.");
            }

            _card1 = TestNative.GetParent(_modeField1);
            _card2 = TestNative.GetParent(_modeField2);
            _card3 = TestNative.GetParent(_modeField3);
        }

        private class ControlInfo
        {
            public IntPtr Handle;
            public string Text;
            public string Class;
            public int Left;
            public int Top;
            public int Width;
            public int Height;
        }

        // --------------------------------------------------------------- state

        private static void ReadStateFromFileOrDefaults()
        {
            _mode = 0;
            _key1 = VK_R;
            _key2 = VK_R;
            _key3 = VK_R;
            _delay = 100;
            _launchModifiers = 0;
            _launchKey = VK_F6;

            Dictionary<string, string> values = ReadSettings();
            int number;
            if (values.ContainsKey("mode")
                && int.TryParse(values["mode"], NumberStyles.Integer, Inv, out number))
            {
                _mode = number == 2 ? 2 : number == 1 ? 1 : 0;
            }
            if (values.ContainsKey("key1")
                && int.TryParse(values["key1"], NumberStyles.Integer, Inv, out number))
            {
                _key1 = number;
            }
            if (values.ContainsKey("key2")
                && int.TryParse(values["key2"], NumberStyles.Integer, Inv, out number))
            {
                _key2 = number;
            }
            if (values.ContainsKey("key3")
                && int.TryParse(values["key3"], NumberStyles.Integer, Inv, out number))
            {
                _key3 = number;
            }
            if (values.ContainsKey("delay")
                && int.TryParse(values["delay"], NumberStyles.Integer, Inv, out number))
            {
                _delay = number;
            }
            uint modifiers;
            if (values.ContainsKey("hotkeymodifiers")
                && uint.TryParse(
                    values["hotkeymodifiers"], NumberStyles.Integer, Inv, out modifiers))
            {
                _launchModifiers = modifiers;
            }
            if (values.ContainsKey("hotkeykey")
                && int.TryParse(values["hotkeykey"], NumberStyles.Integer, Inv, out number))
            {
                _launchKey = number;
            }
        }

        private static void WriteSettingsFile(
            int mode, int key1, int key2, int key3, int delay, uint modifiers, int key)
        {
            WriteSettingsLines(new string[]
            {
                "version=2",
                "mode=" + mode.ToString(Inv),
                "key1=" + key1.ToString(Inv),
                "key2=" + key2.ToString(Inv),
                "key3=" + key3.ToString(Inv),
                "delay=" + delay.ToString(Inv),
                "hotkeymodifiers=" + modifiers.ToString(Inv),
                "hotkeykey=" + key.ToString(Inv)
            });
        }

        private static void WriteLegacySettingsFile(
            int mode, int key1, int key2, int delay, uint modifiers, int key)
        {
            WriteSettingsLines(new string[]
            {
                "version=1",
                "mode=" + mode.ToString(Inv),
                "key1=" + key1.ToString(Inv),
                "key2=" + key2.ToString(Inv),
                "delay=" + delay.ToString(Inv),
                "hotkeymodifiers=" + modifiers.ToString(Inv),
                "hotkeykey=" + key.ToString(Inv)
            });
        }

        private static void WriteSettingsLines(string[] lines)
        {
            string directory = Path.GetDirectoryName(_settingsPath);
            if (!Directory.Exists(directory))
            {
                Directory.CreateDirectory(directory);
            }
            File.WriteAllText(
                _settingsPath,
                string.Join(Environment.NewLine, lines) + Environment.NewLine,
                new UTF8Encoding(false));
        }

        private static Dictionary<string, string> ReadSettings()
        {
            Dictionary<string, string> values = new Dictionary<string, string>();
            if (!File.Exists(_settingsPath))
            {
                return values;
            }
            try
            {
                string[] lines = File.ReadAllLines(_settingsPath, Encoding.UTF8);
                for (int i = 0; i < lines.Length; i++)
                {
                    string line = lines[i].Trim();
                    if (line.Length == 0
                        || line.StartsWith("#", StringComparison.Ordinal)
                        || line.StartsWith(";", StringComparison.Ordinal))
                    {
                        continue;
                    }
                    int equals = line.IndexOf('=');
                    if (equals > 0)
                    {
                        values[line.Substring(0, equals).Trim().ToLowerInvariant()] =
                            line.Substring(equals + 1).Trim();
                    }
                }
            }
            catch (IOException)
            {
            }
            return values;
        }

        private static void RefreshStateFromSettings()
        {
            ReadStateFromFileOrDefaults();
        }

        private static int ActionKeyForMode(int mode)
        {
            return mode == 0 ? _key1 : mode == 1 ? _key2 : _key3;
        }

        // ------------------------------------------------------------- focus/ui

        private static void HideHost()
        {
            if (!_hostHidden)
            {
                TestNative.ShowWindow(_hostWnd, TestNative.SW_HIDE);
                _hostHidden = true;
                Thread.Sleep(120);
            }
        }

        private static void ShowHost()
        {
            if (_hostHidden)
            {
                TestNative.ShowWindow(_hostWnd, TestNative.SW_SHOW);
                _hostHidden = false;
                Thread.Sleep(120);
            }
        }

        private static void EnsureAppForeground()
        {
            HideHost();
            if (TestNative.ForegroundPid() != _appPid)
            {
                if (!ActivateWindow(_appWnd) || TestNative.ForegroundPid() != _appPid)
                {
                    throw new TestAbortException(
                        "Не удалось активировать окно кликера для настройки.");
                }
            }
            Thread.Sleep(100);
        }

        private static void EnsureHostForeground()
        {
            ShowHost();
            if (!ActivateWindow(_hostWnd) || TestNative.ForegroundPid() != _hostPid)
            {
                throw new TestAbortException(
                    "Не удалось активировать тестовое окно Roblox. Тест остановлен, "
                    + "чтобы не отправить ввод в чужое окно.");
            }
            Thread.Sleep(100);
        }

        private static bool ActivateWindow(IntPtr hWnd)
        {
            for (int attempt = 0; attempt < 6; attempt++)
            {
                if (TestNative.GetForegroundWindow() == hWnd)
                {
                    return true;
                }
                IntPtr foreground = TestNative.GetForegroundWindow();
                uint foregroundPid;
                uint foregroundThread = TestNative.GetWindowThreadProcessId(
                    foreground, out foregroundPid);
                uint thisThread = TestNative.GetCurrentThreadId();
                bool attached = false;
                if (foregroundThread != 0 && foregroundThread != thisThread)
                {
                    attached = TestNative.AttachThreadInput(
                        thisThread, foregroundThread, true);
                }
                if (TestNative.IsIconic(hWnd))
                {
                    TestNative.ShowWindow(hWnd, TestNative.SW_RESTORE);
                }
                TestNative.SetForegroundWindow(hWnd);
                TestNative.BringWindowToTop(hWnd);
                if (attached)
                {
                    TestNative.AttachThreadInput(thisThread, foregroundThread, false);
                }
                Thread.Sleep(70);
                if (TestNative.GetForegroundWindow() == hWnd)
                {
                    return true;
                }
                TestNative.SwitchToThisWindow(hWnd, true);
                Thread.Sleep(70);
            }
            return TestNative.GetForegroundWindow() == hWnd;
        }

        private static void ClickControl(IntPtr hWnd)
        {
            TestNative.SendClick(hWnd);
            Thread.Sleep(180);
        }

        private static void SelectMode(int mode)
        {
            EnsureAppForeground();
            ClickControl(mode == 0 ? _card1 : mode == 1 ? _card2 : _card3);
            Thread.Sleep(120);
            RefreshStateFromSettings();
            Check(_mode == mode, "выбран режим " + (mode + 1));
            Check(Text(_statusPill) == "STOPPED",
                "режим выбирается только в остановленном состоянии");
        }

        private static bool WaitForStatus(string expected, int timeoutMs)
        {
            Stopwatch watch = Stopwatch.StartNew();
            while (watch.ElapsedMilliseconds < timeoutMs)
            {
                if (Text(_statusPill) == expected)
                {
                    return true;
                }
                Thread.Sleep(15);
            }
            return Text(_statusPill) == expected;
        }

        private static void SendKey(int vk, bool up)
        {
            TestNative.SendKeyboard((ushort)vk, up);
        }

        private static void TapKey(int vk)
        {
            SendKey(vk, false);
            Thread.Sleep(25);
            SendKey(vk, true);
        }

        private static void SendCombo(uint modifiers, int vk)
        {
            List<int> pressed = new List<int>();
            if ((modifiers & MOD_CONTROL) != 0)
            {
                SendKey(VK_CONTROL, false);
                pressed.Add(VK_CONTROL);
            }
            if ((modifiers & MOD_ALT) != 0)
            {
                SendKey(VK_MENU, false);
                pressed.Add(VK_MENU);
            }
            if ((modifiers & MOD_SHIFT) != 0)
            {
                SendKey(VK_SHIFT, false);
                pressed.Add(VK_SHIFT);
            }
            Thread.Sleep(40);
            SendKey(vk, false);
            Thread.Sleep(30);
            SendKey(vk, true);
            Thread.Sleep(30);
            for (int i = pressed.Count - 1; i >= 0; i--)
            {
                SendKey(pressed[i], true);
            }
            Thread.Sleep(80);
        }

        private static string Text(IntPtr hWnd)
        {
            return TestNative.Text(hWnd);
        }

        private static void StartByHotkey()
        {
            if (Text(_statusPill) == "RUNNING")
            {
                throw new TestAbortException("Кликер уже запущен.");
            }
            EnsureHostForeground();
            SendCombo(_launchModifiers, _launchKey);
            if (!WaitForStatus("RUNNING", 1800))
            {
                throw new TestAbortException(
                    "Горячая клавиша " + KeyText(_launchModifiers, _launchKey)
                    + " не запустила кликер.");
            }
        }

        private static void StopByHotkey()
        {
            if (Text(_statusPill) != "RUNNING")
            {
                throw new TestAbortException("StopByHotkey: кликер не запущен.");
            }
            EnsureHostForeground();
            SendCombo(_launchModifiers, _launchKey);
            if (!WaitForStatus("STOPPED", 1800))
            {
                throw new TestAbortException("Горячая клавиша не остановила кликер.");
            }
        }

        private static string KeyText(uint modifiers, int vk)
        {
            StringBuilder text = new StringBuilder();
            if ((modifiers & MOD_CONTROL) != 0)
            {
                text.Append("Ctrl + ");
            }
            if ((modifiers & MOD_ALT) != 0)
            {
                text.Append("Alt + ");
            }
            if ((modifiers & MOD_SHIFT) != 0)
            {
                text.Append("Shift + ");
            }
            text.Append("VK 0x" + vk.ToString("X2", Inv));
            return text.ToString();
        }

        // ------------------------------------------------------------- settings

        private static void SetDelayText(int value)
        {
            TestNative.SendText(_delayBox, value.ToString(Inv));
            Thread.Sleep(150);
            Check(TestNative.EditText(_delayBox) == value.ToString(Inv),
                "поле задержки показывает " + value);
        }

        private static void CheckDelayInvalid(string text)
        {
            TestNative.SendText(_delayBox, text);
            Thread.Sleep(150);
            Check(Text(_hintLabel).IndexOf("10", StringComparison.Ordinal) >= 0
                || Text(_hintLabel).IndexOf("5000", StringComparison.Ordinal) >= 0
                || Text(_hintLabel).IndexOf("Введите", StringComparison.Ordinal) >= 0,
                "некорректная задержка отклонена: " + text);
        }

        // ------------------------------------------------------------- captures

        private static void BeginFieldCapture(IntPtr field)
        {
            EnsureAppForeground();
            ClickControl(field);
            Check(Text(field).IndexOf("Нажмите", StringComparison.Ordinal) >= 0,
                "поле перешло в ожидание нажатия");
        }

        private static string CaptureActionKey(IntPtr field, int vk, string expectedContains)
        {
            BeginFieldCapture(field);
            TapKey(vk);
            Thread.Sleep(260);
            string display = Text(field);
            Check(display.IndexOf(expectedContains, StringComparison.OrdinalIgnoreCase) >= 0,
                "поле показывает назначенную клавишу [" + display + "]");
            RefreshStateFromSettings();
            return display;
        }

        private static void CancelCapture(IntPtr field)
        {
            TapKey(VK_ESCAPE);
            Thread.Sleep(260);
            Check(Text(field).IndexOf("Нажмите", StringComparison.Ordinal) < 0,
                "отмена вернула прежнее значение поля");
        }

        private static void CaptureHotkey(
            uint modifiers, int vk, string expectedContains, string expectedHint)
        {
            BeginFieldCapture(_hotkeyField);
            SendCombo(modifiers, vk);
            Thread.Sleep(300);
            string display = Text(_hotkeyField);
            Check(display.IndexOf(expectedContains, StringComparison.OrdinalIgnoreCase) >= 0,
                "поле горячей клавиши показывает [" + display + "]");
            if (!string.IsNullOrEmpty(expectedHint))
            {
                Check(Text(_hintLabel).IndexOf(
                    expectedHint, StringComparison.OrdinalIgnoreCase) >= 0,
                    "показана подсказка: " + expectedHint);
            }
            RefreshStateFromSettings();
        }

        private static bool RegisterDummyHotkey(uint modifiers, int vk)
        {
            if (_hotkeyOwner == null)
            {
                _hotkeyOwner = new Form();
                _hotkeyOwner.ShowInTaskbar = false;
                _hotkeyOwner.FormBorderStyle = FormBorderStyle.None;
                _hotkeyOwner.StartPosition = FormStartPosition.Manual;
                _hotkeyOwner.Location = new Point(-32000, -32000);
                _hotkeyOwner.Show();
                _hotkeyOwner.Hide();
            }
            if (_dummyHotkeyRegistered)
            {
                TestNative.UnregisterHotKey(_hotkeyOwner.Handle, DummyHotkeyId);
                _dummyHotkeyRegistered = false;
            }
            bool ok = TestNative.RegisterHotKey(
                _hotkeyOwner.Handle,
                DummyHotkeyId,
                modifiers | MOD_NOREPEAT,
                (uint)vk);
            _dummyHotkeyRegistered = ok;
            return ok;
        }

        private static void UnregisterDummyHotkey()
        {
            if (_hotkeyOwner != null && _dummyHotkeyRegistered)
            {
                TestNative.UnregisterHotKey(_hotkeyOwner.Handle, DummyHotkeyId);
                _dummyHotkeyRegistered = false;
            }
        }

        private static bool CanRegisterHotkey(uint modifiers, int vk)
        {
            if (_hotkeyOwner == null)
            {
                _hotkeyOwner = new Form();
                _hotkeyOwner.ShowInTaskbar = false;
                _hotkeyOwner.FormBorderStyle = FormBorderStyle.None;
                _hotkeyOwner.StartPosition = FormStartPosition.Manual;
                _hotkeyOwner.Location = new Point(-32000, -32000);
                _hotkeyOwner.Show();
                _hotkeyOwner.Hide();
            }
            bool ok = TestNative.RegisterHotKey(
                _hotkeyOwner.Handle, DummyHotkeyId + 1, modifiers | MOD_NOREPEAT, (uint)vk);
            if (ok)
            {
                TestNative.UnregisterHotKey(_hotkeyOwner.Handle, DummyHotkeyId + 1);
            }
            return ok;
        }

        // ---------------------------------------------------------------- tests

        private static void CheckInitialState()
        {
            BeginTest("Стартовое состояние, тёмная тема и валидация задержки");
            Check(Text(_statusPill) == "STOPPED", "начальное состояние STOPPED");
            Check(Text(_startButton) == "START", "кнопка показывает START");
            Check(TestNative.EditText(_delayBox) == "100", "задержка по умолчанию 100");
            Check(Text(_modeField1).IndexOf("R", StringComparison.OrdinalIgnoreCase) >= 0,
                "первый режим по умолчанию использует R (" + Text(_modeField1) + ")");
            Check(Text(_modeField2).IndexOf("R", StringComparison.OrdinalIgnoreCase) >= 0,
                "второй режим по умолчанию использует R (" + Text(_modeField2) + ")");
            Check(Text(_modeField3).IndexOf("R", StringComparison.OrdinalIgnoreCase) >= 0,
                "третий режим по умолчанию использует R (" + Text(_modeField3) + ")");
            Check(Text(_hotkeyField) == "F6", "горячая клавиша по умолчанию F6");
            Check(Text(_hintLabel).IndexOf("Roblox", StringComparison.OrdinalIgnoreCase) >= 0,
                "стартовая подпись о фокусе Roblox");
            Check(Text(_f7Label).IndexOf("F7", StringComparison.OrdinalIgnoreCase) >= 0,
                "подпись F7 на месте");
            CheckThemeColors();
            CheckDelayInvalid("abc");
            CheckDelayInvalid("9");
            CheckDelayInvalid("5001");
            SetDelayText(100);
            Check(Text(_hintLabel).IndexOf("Roblox", StringComparison.OrdinalIgnoreCase) >= 0,
                "после исправления задержки ошибка снята");
        }

        private static void TestModeSelection()
        {
            BeginTest("Выбор режима и визуальное выделение");
            SelectMode(1);
            SelectMode(2);
            SelectMode(0);
            SelectMode(2);
            SaveScreenshot("ui-mode3.png", false);
            SelectMode(0);
        }

        private static void TestKeyBinding()
        {
            BeginTest("Назначение клавиш действия");

            CaptureActionKey(_modeField1, VK_F8, "F8");
            Check(_key1 == VK_F8, "F8 сохранена в настройках первого режима");

            CaptureActionKey(_modeField2, VK_E, "E");
            Check(_key2 == VK_E, "E сохранена в настройках второго режима");

            CaptureActionKey(_modeField3, VK_Q, "Q");
            Check(_key3 == VK_Q, "Q сохранена в настройках третьего режима");

            CaptureActionKey(_modeField1, VK_ONE, "1");
            Check(_key1 == VK_ONE, "цифровая клавиша 1 сохранена");
            CaptureActionKey(_modeField1, VK_F8, "F8");
            Check(_key1 == VK_F8, "F8 восстановлена в первом режиме");

            CaptureActionKey(_modeField2, VK_SPACE, "Space");
            Check(_key2 == VK_SPACE, "специальная клавиша Space сохранена");
            CaptureActionKey(_modeField2, VK_E, "E");
            Check(_key2 == VK_E, "E восстановлена во втором режиме");

            BeginFieldCapture(_modeField1);
            CancelCapture(_modeField1);
            Check(Text(_modeField1) == "F8", "Escape отменяет назначение");
            Check(_key1 == VK_F8, "отмена не изменила сохранённую клавишу");

            BeginFieldCapture(_modeField2);
            TapKey(VK_CAPITAL);
            Thread.Sleep(200);
            Check(Text(_hintLabel).IndexOf("не поддерживается", StringComparison.OrdinalIgnoreCase) >= 0,
                "неподдерживаемая клавиша отклонена с сообщением");
            Check(Text(_modeField2).IndexOf("Нажмите", StringComparison.Ordinal) >= 0,
                "поле осталось в ожидании после неподдерживаемой клавиши");
            CancelCapture(_modeField2);
            Check(_key2 == VK_E, "после отмены вторая клавиша не изменилась");

            BeginFieldCapture(_modeField3);
            CancelCapture(_modeField3);
            Check(_key3 == VK_Q, "после отмены третья клавиша не изменилась");

            BeginFieldCapture(_modeField1);
            TapKey(VK_F7);
            Thread.Sleep(200);
            Check(Text(_hintLabel).IndexOf("F7", StringComparison.OrdinalIgnoreCase) >= 0,
                "F7 отклонена как зарезервированная");
            CancelCapture(_modeField1);
            Check(_key1 == VK_F8, "F7 не изменила клавишу действия");

            // Launch hotkey is still F6 at this point. A bare F6 action would
            // steal the launch shortcut, so it must be rejected.
            BeginFieldCapture(_modeField1);
            TapKey(VK_F6);
            Thread.Sleep(200);
            Check(Text(_hintLabel).IndexOf("запуск", StringComparison.OrdinalIgnoreCase) >= 0
                || Text(_hintLabel).IndexOf("горяч", StringComparison.OrdinalIgnoreCase) >= 0,
                "конфликт с горячей клавишей запуска отклонён");
            CancelCapture(_modeField1);
            Check(_key1 == VK_F8, "конфликт не изменил клавишу");

            BeginFieldCapture(_modeField3);
            TapKey(VK_F6);
            Thread.Sleep(200);
            Check(Text(_hintLabel).IndexOf("запуск", StringComparison.OrdinalIgnoreCase) >= 0
                || Text(_hintLabel).IndexOf("горяч", StringComparison.OrdinalIgnoreCase) >= 0,
                "конфликт третьей клавиши с горячей клавишей отклонён");
            CancelCapture(_modeField3);
            Check(_key3 == VK_Q, "конфликт не изменил третью клавишу");

            Check(Text(_modeField1) == "F8", "итоговое значение первого поля");
            Check(Text(_modeField2).IndexOf("E", StringComparison.OrdinalIgnoreCase) >= 0,
                "итоговое значение второго поля");
            Check(Text(_modeField3).IndexOf("Q", StringComparison.OrdinalIgnoreCase) >= 0,
                "итоговое значение третьего поля");
        }

        private static void TestHotkeyAssignment()
        {
            BeginTest("Назначение горячей клавиши запуска и остановки");
            EnsureAppForeground();

            CaptureHotkey(MOD_CONTROL, VK_F6, "Ctrl", "назначена");
            Check(_launchModifiers == MOD_CONTROL && _launchKey == VK_F6,
                "Ctrl+F6 сохранена");
            Check(CanRegisterHotkey(0, VK_F6), "старая F6 освобождена");

            CaptureHotkey(MOD_ALT, VK_X, "Alt", "назначена");
            Check(_launchModifiers == MOD_ALT && _launchKey == VK_X,
                "Alt+X сохранена");
            Check(CanRegisterHotkey(MOD_CONTROL, VK_F6),
                "старая Ctrl+F6 освобождена");

            CaptureHotkey(MOD_SHIFT, VK_F9, "Shift", "назначена");
            Check(_launchModifiers == MOD_SHIFT && _launchKey == VK_F9,
                "Shift+F9 сохранена");
            Check(CanRegisterHotkey(MOD_ALT, VK_X), "старая Alt+X освобождена");

            CaptureHotkey(MOD_CONTROL | MOD_SHIFT, VK_F8, "Shift", "назначена");
            Check(_launchModifiers == (MOD_CONTROL | MOD_SHIFT) && _launchKey == VK_F8,
                "Ctrl+Shift+F8 сохранена");
            Check(CanRegisterHotkey(MOD_SHIFT, VK_F9), "старая Shift+F9 освобождена");

            CaptureHotkey(0, VK_G, "G", null);
            Check(_launchModifiers == 0 && _launchKey == VK_G,
                "одиночная буква G сохранена");
            Check(CanRegisterHotkey(MOD_CONTROL | MOD_SHIFT, VK_F8),
                "старая Ctrl+Shift+F8 освобождена");
            Check(Text(_hintLabel).IndexOf("конфликт", StringComparison.OrdinalIgnoreCase) >= 0
                || Text(_hintLabel).IndexOf("буква", StringComparison.OrdinalIgnoreCase) >= 0,
                "показано предупреждение о конфликте одиночной буквы");

            CaptureHotkey(0, VK_F6, "F6", null);
            Check(_launchModifiers == 0 && _launchKey == VK_F6, "F6 возвращена");
            Check(CanRegisterHotkey(0, VK_G), "одиночная G освобождена");

            BeginFieldCapture(_hotkeyField);
            TapKey(VK_Q);
            Thread.Sleep(200);
            Check(Text(_hintLabel).IndexOf("действию", StringComparison.OrdinalIgnoreCase) >= 0
                || Text(_hintLabel).IndexOf("назначена", StringComparison.OrdinalIgnoreCase) >= 0,
                "клавиша третьего режима отклонена как голая горячая клавиша");
            CancelCapture(_hotkeyField);
            Check(_launchKey == VK_F6, "конфликт с третьей клавишей не изменил горячую клавишу");

            BeginFieldCapture(_hotkeyField);
            TapKey(VK_F7);
            Thread.Sleep(200);
            Check(Text(_hintLabel).IndexOf("F7", StringComparison.OrdinalIgnoreCase) >= 0,
                "F7 нельзя назначить как горячую клавишу");
            CancelCapture(_hotkeyField);
            Check(_launchKey == VK_F6, "F7 не изменила горячую клавишу");

            // Persist Ctrl+Shift+F9 for the runtime tests (distinct from action keys).
            CaptureHotkey(MOD_CONTROL | MOD_SHIFT, VK_F9, "Ctrl", "назначена");
            Check(_launchModifiers == (MOD_CONTROL | MOD_SHIFT) && _launchKey == VK_F9,
                "рабочая комбинация Ctrl+Shift+F9 сохранена");
        }

        private static void TestPersistence()
        {
            BeginTest("Сохранение и восстановление настроек");
            EnsureAppForeground();
            SelectMode(2);
            SetDelayText(250);
            Thread.Sleep(800);
            Check(_key1 == VK_F8 && _key2 == VK_E && _key3 == VK_Q,
                "перед сохранением: F8 + E + Q");
            Check(_launchModifiers == (MOD_CONTROL | MOD_SHIFT) && _launchKey == VK_F9,
                "перед сохранением: Ctrl+Shift+F9");
            WriteLine("      настройки перед закрытием: mode=2, key1=0x77, key2=0x45, "
                + "key3=0x51, delay=250, hotkey=Ctrl+Shift+F9");

            CloseApp(true);
            Thread.Sleep(300);
            Dictionary<string, string> saved = ReadSettings();
            Check(saved.ContainsKey("mode") && saved["mode"] == "2",
                "файл настроек содержит выбранный третий режим");
            Check(saved.ContainsKey("key1") && saved["key1"] == "119",
                "файл настроек содержит F8 (119)");
            Check(saved.ContainsKey("key2") && saved["key2"] == "69",
                "файл настроек содержит E (69)");
            Check(saved.ContainsKey("key3") && saved["key3"] == "81",
                "файл настроек содержит Q (81)");
            Check(saved.ContainsKey("delay") && saved["delay"] == "250",
                "файл настроек содержит задержку 250");
            Check(saved.ContainsKey("hotkeymodifiers") && saved["hotkeymodifiers"] == "6",
                "файл настроек содержит модификаторы Ctrl+Shift");
            Check(saved.ContainsKey("hotkeykey") && saved["hotkeykey"] == "120",
                "файл настроек содержит F9 (120)");

            StartApp();
            FindControls();
            HideHost();
            EnsureAppForeground();
            RefreshStateFromSettings();
            Check(Text(_modeField1) == "F8", "после перезапуска первый режим = F8");
            Check(Text(_modeField2).IndexOf("E", StringComparison.OrdinalIgnoreCase) >= 0,
                "после перезапуска второй режим = E");
            Check(Text(_modeField3).IndexOf("Q", StringComparison.OrdinalIgnoreCase) >= 0,
                "после перезапуска третий режим = Q");
            Check(TestNative.EditText(_delayBox) == "250",
                "после перезапуска задержка = 250");
            Check(Text(_hotkeyField) == "Ctrl + Shift + F9",
                "после перезапуска горячая клавиша = Ctrl + Shift + F9");
            Check(Text(_statusPill) == "STOPPED", "после перезапуска STOPPED");
            Check(_mode == 2 && _key1 == VK_F8 && _key2 == VK_E && _key3 == VK_Q
                && _delay == 250 && _launchKey == VK_F9,
                "состояние настроек восстановлено, включая третий режим");
        }

        private static void TestOldSettingsCompatibility()
        {
            BeginTest("Совместимость со старыми настройками 1.1");
            CloseApp(true);
            Thread.Sleep(300);
            WriteLegacySettingsFile(
                1, VK_F8, VK_E, 250, MOD_CONTROL | MOD_SHIFT, VK_F9);
            StartApp();
            FindControls();
            HideHost();
            EnsureAppForeground();
            RefreshStateFromSettings();
            Check(_mode == 1, "старый режим 2 восстановлен");
            Check(Text(_modeField1) == "F8", "старая клавиша первого режима сохранена");
            Check(Text(_modeField2).IndexOf("E", StringComparison.OrdinalIgnoreCase) >= 0,
                "старая клавиша второго режима сохранена");
            Check(Text(_modeField3).IndexOf("R", StringComparison.OrdinalIgnoreCase) >= 0,
                "при отсутствии key3 используется R");
            Check(TestNative.EditText(_delayBox) == "250",
                "старая задержка сохранена");
            Check(Text(_hotkeyField) == "Ctrl + Shift + F9",
                "старая горячая клавиша сохранена");
            Check(_key3 == VK_R, "в памяти key3 по умолчанию R");

            // Restore the fixture used by the following behaviour tests.
            SelectMode(0);
            CaptureActionKey(_modeField3, VK_Q, "Q");
            SelectMode(0);
            SetDelayText(250);
            Check(_mode == 0 && _key3 == VK_Q, "третий режим снова настроен на Q");
        }

        private static void TestOccupiedHotkeyAtStartup()
        {
            BeginTest("Занятая горячая клавиша при запуске");
            CloseApp(true);
            Thread.Sleep(300);
            Check(RegisterDummyHotkey(MOD_CONTROL | MOD_ALT, VK_X),
                "тестовый стенд занял Ctrl+Alt+X");
            WriteSettingsFile(
                _mode, _key1, _key2, _key3, _delay, MOD_CONTROL | MOD_ALT, VK_X);
            StartApp();
            FindControls();
            HideHost();
            EnsureAppForeground();
            string hotkeyField = Text(_hotkeyField);
            Check(hotkeyField.IndexOf("Ctrl", StringComparison.OrdinalIgnoreCase) >= 0
                && hotkeyField.IndexOf("Alt", StringComparison.OrdinalIgnoreCase) >= 0,
                "поле показывает занятую комбинацию [" + hotkeyField + "]");
            Check(Text(_hintLabel).IndexOf("занята", StringComparison.OrdinalIgnoreCase) >= 0,
                "при запуске показано предупреждение о занятой комбинации");
            UnregisterDummyHotkey();
            CaptureHotkey(MOD_CONTROL | MOD_SHIFT, VK_F9, "Ctrl", "назначена");
            Check(_launchModifiers == (MOD_CONTROL | MOD_SHIFT) && _launchKey == VK_F9,
                "после освобождения снова назначена Ctrl+Shift+F9");
        }

        private static void TestPartialAcceptanceMask()
        {
            BeginTest("Частичное принятие SendInput и освобождение");
            try
            {
                Assembly assembly = Assembly.LoadFrom(_appPath);
                Type type = assembly.GetType("RobloxClicker.InputMask", false);
                Check(type != null, "логика масок InputMask доступна в сборке");
                if (type == null)
                {
                    return;
                }
                BindingFlags flags = BindingFlags.Static
                    | BindingFlags.Public | BindingFlags.NonPublic;
                MethodInfo fromAccepted = type.GetMethod(
                    "FromAccepted", flags, null, new Type[] { typeof(int), typeof(uint) }, null);
                MethodInfo clearAccepted = type.GetMethod(
                    "ClearAccepted", flags, null, new Type[] { typeof(int), typeof(uint) }, null);
                Check(fromAccepted != null && clearAccepted != null,
                    "методы частичного принятия/освобождения найдены");
                if (fromAccepted == null || clearAccepted == null)
                {
                    return;
                }

                MethodInfo expectedCount = type.GetMethod(
                    "Expected", flags, null, new Type[] { typeof(int) }, null);
                MethodInfo mouseFlags = type.GetMethod(
                    "MouseFlags", flags, null, new Type[] { typeof(int), typeof(bool) }, null);
                Check(expectedCount != null && mouseFlags != null,
                    "методы количества событий и флагов мыши найдены");

                int[][] expected =
                {
                    new int[] { 0, 1, 1, 1, 1 },
                    new int[] { 0, 1, 3, 3, 3 },
                    new int[] { 0, 1, 3, 3, 3 }
                };
                for (int mode = 0; mode < 3; mode++)
                {
                    for (uint accepted = 0; accepted <= 4; accepted++)
                    {
                        int actual = Convert.ToInt32(
                            fromAccepted.Invoke(null, new object[] { mode, accepted }));
                        Check(actual == expected[mode][accepted],
                            "маска режима " + (mode + 1) + " при принятии "
                            + accepted + " событий = " + actual);
                    }
                }

                int[][] release =
                {
                    new int[] { 3, 0, 3 },
                    new int[] { 3, 1, 2 },
                    new int[] { 3, 2, 0 },
                    new int[] { 3, 3, 0 },
                    new int[] { 2, 0, 2 },
                    new int[] { 2, 1, 0 },
                    new int[] { 1, 0, 1 },
                    new int[] { 1, 1, 0 },
                    new int[] { 0, 2, 0 }
                };
                for (int i = 0; i < release.Length; i++)
                {
                    int actual = Convert.ToInt32(
                        clearAccepted.Invoke(null, new object[]
                        {
                            release[i][0], (uint)release[i][1]
                        }));
                    Check(actual == release[i][2],
                        "освобождение маски " + release[i][0] + " при принятии "
                        + release[i][1] + " = " + actual);
                }

                if (expectedCount != null)
                {
                    Check(Convert.ToInt32(expectedCount.Invoke(null, new object[] { 0 })) == 1,
                        "первый режим отправляет 1 событие");
                    Check(Convert.ToInt32(expectedCount.Invoke(null, new object[] { 1 })) == 2,
                        "второй режим отправляет 2 события");
                    Check(Convert.ToInt32(expectedCount.Invoke(null, new object[] { 2 })) == 2,
                        "третий режим отправляет ровно 2 события");
                }
                if (mouseFlags != null)
                {
                    uint leftDown = TestNative.MOUSEEVENTF_LEFTDOWN;
                    uint rightDown = TestNative.MOUSEEVENTF_RIGHTDOWN;
                    uint leftUp = TestNative.MOUSEEVENTF_LEFTUP;
                    uint rightUp = TestNative.MOUSEEVENTF_RIGHTUP;
                    Check(Convert.ToUInt32(mouseFlags.Invoke(null, new object[] { 0, true })) == 0,
                        "режим 1 не отправляет событие мыши");
                    Check(Convert.ToUInt32(mouseFlags.Invoke(null, new object[] { 1, true })) == leftDown,
                        "режим 2 отправляет только ЛКМ");
                    Check(Convert.ToUInt32(mouseFlags.Invoke(null, new object[] { 2, true }))
                        == (leftDown | rightDown),
                        "третий режим: оба DOWN-флага в одном событии мыши");
                    Check(Convert.ToUInt32(mouseFlags.Invoke(null, new object[] { 2, false }))
                        == (leftUp | rightUp),
                        "третий режим: оба UP-флага в одном событии мыши");
                }
                WriteLine("      два события третьего режима — клавиатура и один "
                    + "MOUSEINPUT с флагами ЛКМ+ПКМ; флаги проверены через InputMask, "
                    + "который использует Native.");
                WriteLine("      фактическая частичная блокировка SendInput ОС "
                    + "не воспроизводилась; проверена логика масок.");
            }
            catch (Exception ex)
            {
                Check(false, "не удалось проверить InputMask: " + ex.Message);
            }
        }

        private static void TestOnlyKeyMode()
        {
            BeginTest("Работа режима «Только клавиша» с F8");
            EnsureAppForeground();
            SelectMode(0);
            SetDelayText(250);
            EnsureHostForeground();
            CenterCursor();
            int start = StableEventCount();
            StartByHotkey();
            Thread.Sleep(900);
            StopByHotkey();
            Thread.Sleep(150);
            List<Ev> ev = ReadEventsFrom(start);
            AnalyzeOnlyKey(ev, VK_F8, 250, "F8, задержка 250");
            CheckRunningUiStopped();
            CheckNoNewClicks(VK_F8, "после F6-подобной остановки");
            CheckNoStuck(VK_F8);
        }

        private static void TestKeyAndLmbMode()
        {
            BeginTest("Работа режима «Клавиша + ЛКМ» с E и сменой задержки");
            EnsureAppForeground();
            SelectMode(1);
            SetDelayText(200);
            EnsureAppForeground();
            SaveScreenshot("ui-mode2-configured.png", false);
            EnsureHostForeground();
            CenterCursor();
            int start = StableEventCount();
            StartByHotkey();
            CheckRunningUiRunning();
            Thread.Sleep(650);
            SetDelayText(400);
            Thread.Sleep(1500);
            StopByHotkey();
            Thread.Sleep(150);
            List<Ev> ev = ReadEventsFrom(start);
            AnalyzeKeyAndLmb(ev, VK_E, 200, 400, "E + ЛКМ, смена 200→400");
            CheckNoNewClicks(VK_E, "после остановки E + ЛКМ");
            CheckNoStuck(VK_E);
        }

        private static void TestThirdMode()
        {
            BeginTest("Работа режима «Клавиша + ЛКМ + ПКМ» с Q");
            EnsureAppForeground();
            SelectMode(2);
            SetDelayText(150);
            EnsureAppForeground();
            SaveScreenshot("ui-mode3-configured.png", false);
            EnsureHostForeground();
            CenterCursor();
            int start = StableEventCount();
            StartByHotkey();
            CheckRunningUiRunning();
            Thread.Sleep(650);
            SetDelayText(350);
            Thread.Sleep(1400);
            StopByHotkey();
            Thread.Sleep(150);
            List<Ev> ev = ReadEventsFrom(start);
            AnalyzeKeyAndBothMouse(ev, VK_Q, 150, 350, "Q + ЛКМ + ПКМ, смена 150→350");
            CheckNoNewClicks(VK_Q, "после остановки Q + ЛКМ + ПКМ");
            CheckNoStuck(VK_Q);
        }

        private static void TestMinimumDelay()
        {
            BeginTest("Третий режим с задержкой 10 мс");
            EnsureAppForeground();
            SelectMode(2);
            SetDelayText(10);
            EnsureHostForeground();
            CenterCursor();
            int start = StableEventCount();
            StartByHotkey();
            Thread.Sleep(450);
            StopByHotkey();
            Thread.Sleep(150);
            List<Ev> ev = ReadEventsFrom(start);
            AnalyzeThirdMinimumDelay(ev, VK_Q, 10, "Q + ЛКМ + ПКМ, задержка 10");
            CheckNoNewClicks(VK_Q, "после задержки 10");
            CheckNoStuck(VK_Q);
        }

        private static void TestEmergencyStop()
        {
            BeginTest("Экстренная остановка F7");
            EnsureHostForeground();
            CenterCursor();
            StartByHotkey();
            Thread.Sleep(300);
            Stopwatch watch = Stopwatch.StartNew();
            TapKey(VK_F7);
            bool stopped = WaitForStatus("STOPPED", 1000);
            watch.Stop();
            Check(stopped, "F7 остановил кликер");
            Check(watch.ElapsedMilliseconds < 500,
                "F7 сработал быстро (факт " + watch.ElapsedMilliseconds + " мс)");
            Check(Text(_hintLabel).IndexOf("F7", StringComparison.OrdinalIgnoreCase) >= 0,
                "интерфейс сообщает об экстренной остановке");
            Thread.Sleep(150);
            CheckNoNewClicks(VK_Q, "после F7");
            CheckNoStuck(VK_Q);
        }

        private static void TestFocusLoss()
        {
            BeginTest("Остановка при потере фокуса Roblox");
            EnsureHostForeground();
            CenterCursor();
            int start = StableEventCount();
            StartByHotkey();
            Thread.Sleep(300);
            Stopwatch watch = Stopwatch.StartNew();
            EnsureAppForeground();
            bool stopped = WaitForStatus("STOPPED", 1200);
            watch.Stop();
            Check(stopped, "кликер остановился при переходе в другое окно");
            Check(watch.ElapsedMilliseconds < 700,
                "остановка при потере фокуса быстрая (факт " + watch.ElapsedMilliseconds + " мс)");
            Check(Text(_hintLabel).IndexOf("фокус", StringComparison.OrdinalIgnoreCase) >= 0,
                "интерфейс сообщает о потере фокуса");
            Thread.Sleep(250);
            List<Ev> ev = ReadEventsFrom(start);
            CheckNoNewClicks(VK_Q, "после потери фокуса");
            CheckLastClickIsRelease(ev, VK_Q, "кнопки отпущены при потере фокуса");
            CheckNoStuck(VK_Q);
            EnsureHostForeground();
            Thread.Sleep(250);
            Check(Text(_statusPill) == "STOPPED", "кликер не перезапускается сам");
        }

        private static void TestParallelInput()
        {
            BeginTest("Параллельный ввод W / Space / мышь во время E + ЛКМ");
            EnsureAppForeground();
            SelectMode(1);
            SetDelayText(100);
            EnsureHostForeground();
            CenterCursor();
            TestNative.POINT startCursor = CursorPosition();
            int start = StableEventCount();

            StartByHotkey();
            Thread.Sleep(150);
            SendKey(0x57, false); // W
            Thread.Sleep(220);
            TapKey(VK_SPACE);
            TestNative.SendMouseMove(80, 50);
            Thread.Sleep(150);
            TapKey(VK_SPACE);
            TestNative.SendMouseMove(80, 50);
            Thread.Sleep(150);
            SendKey(0x57, true);
            Thread.Sleep(150);
            StopByHotkey();
            Thread.Sleep(150);

            List<Ev> ev = ReadEventsFrom(start);
            Check(CountInjectedKey(ev, 0x57, "KD") == 1
                && CountInjectedKey(ev, 0x57, "KU") == 1,
                "W нажата и отпущена во время кликера");
            Check(CountInjectedKey(ev, VK_SPACE, "KD") == 2
                && CountInjectedKey(ev, VK_SPACE, "KU") == 2,
                "Space нажат и отпущен во время кликера");
            Check(CountInjectedMouseMove(ev) == 2,
                "кликер не добавляет своих событий перемещения мыши");
            TestNative.POINT endCursor = CursorPosition();
            WriteLine("      курсор сместился на "
                + (endCursor.X - startCursor.X) + ","
                + (endCursor.Y - startCursor.Y));
            AnalyzeKeyAndLmbIntervals(ev, VK_E, 100, "E + ЛКМ при параллельном вводе");
            CheckNoStuck(VK_E);
        }

        private static void TestStartButtonAutoActivation()
        {
            BeginTest("Кнопка START при активном окне кликера");
            EnsureAppForeground();
            ShowHost();
            CenterCursor();
            if (TestNative.ForegroundPid() != _appPid)
            {
                if (!ActivateWindow(_appWnd) || TestNative.ForegroundPid() != _appPid)
                {
                    throw new TestAbortException(
                        "Не удалось активировать окно кликера для кнопки START.");
                }
            }
            if (!IsHostFirstRobloxWindow())
            {
                _skipped++;
                WriteLine("SKIP  тестовое окно не первое среди окон Roblox; "
                    + "автоактивация не проверялась.");
                return;
            }
            Check(Text(_statusPill) == "STOPPED", "перед START кликер остановлен");
            int start = StableEventCount();
            TestNative.SendClick(_startButton);
            bool running = WaitForStatus("RUNNING", 2000);
            Check(running, "START активирует Roblox и запускает кликер");
            Check(TestNative.ForegroundPid() == _hostPid,
                "фокус перешёл в тестовое окно Roblox");
            Thread.Sleep(350);
            Check(Text(_startButton) == "STOP", "кнопка перешла в состояние STOP");
            List<Ev> ev = ReadEventsFrom(start);
            AnalyzeKeyAndLmbIntervals(ev, VK_E, 100, "запуск кнопкой START");
            StopByHotkey();
            CheckNoStuck(VK_E);
        }

        private static void TestNoParallelLoops()
        {
            BeginTest("Отсутствие параллельных циклов");
            EnsureAppForeground();
            SelectMode(0);
            SetDelayText(100);

            for (int i = 0; i < 3; i++)
            {
                EnsureHostForeground();
                int start = StableEventCount();
                StartByHotkey();
                Thread.Sleep(240);
                StopByHotkey();
                Thread.Sleep(120);
                List<Ev> ev = ReadEventsFrom(start);
                AnalyzeOnlyKey(ev, VK_F8, 100, "короткий цикл " + (i + 1));
                CheckNoNewClicks(VK_F8, "после короткого цикла " + (i + 1));
            }

            EnsureHostForeground();
            SendCombo(_launchModifiers, _launchKey);
            Thread.Sleep(30);
            SendCombo(_launchModifiers, _launchKey);
            Thread.Sleep(100);
            bool stopped = WaitForStatus("STOPPED", 1500);
            Check(stopped, "двойное нажатие горячей клавиши оставляет STOPPED");
            CheckNoStuck(VK_F8);

            int finalStart = StableEventCount();
            StartByHotkey();
            Thread.Sleep(500);
            StopByHotkey();
            Thread.Sleep(150);
            List<Ev> finalEvents = ReadEventsFrom(finalStart);
            AnalyzeOnlyKey(finalEvents, VK_F8, 100, "финальный цикл");
            CheckNoNewClicks(VK_F8, "после финального цикла");
            CheckNoStuck(VK_F8);
        }

        private static void TestCloseWhileRunning()
        {
            BeginTest("Закрытие приложения во время работы");
            EnsureAppForeground();
            SelectMode(2);
            SetDelayText(100);
            EnsureHostForeground();
            CenterCursor();
            int start = StableEventCount();
            StartByHotkey();
            Thread.Sleep(300);
            TestNative.SendClose(_appWnd);
            bool exited = _app.WaitForExit(4000);
            Check(exited, "процесс завершился по WM_CLOSE");
            if (exited)
            {
                Check(_app.ExitCode == 0, "код завершения 0");
            }
            Thread.Sleep(200);
            List<Ev> ev = ReadEventsFrom(start);
            CheckLastClickIsRelease(ev, VK_Q, "все кнопки отпущены при закрытии");
            CheckNoStuck(VK_Q);
            _appWnd = IntPtr.Zero;
            _app = null;
        }

        // ------------------------------------------------------------- UI state

        private static void CheckRunningUiRunning()
        {
            Check(Text(_statusPill) == "RUNNING", "индикатор RUNNING");
            Check(Text(_startButton) == "STOP", "кнопка STOP во время работы");
            Check(!TestNative.IsWindowEnabled(_modeField1)
                && !TestNative.IsWindowEnabled(_modeField2)
                && !TestNative.IsWindowEnabled(_modeField3),
                "поля режимов заблокированы во время работы");
            Check(!TestNative.IsWindowEnabled(_hotkeyField),
                "поле горячей клавиши заблокировано во время работы");
            Check(TestNative.IsWindowEnabled(_delayBox),
                "поле задержки остаётся доступным");
            Check(TestNative.IsWindowEnabled(_startButton),
                "кнопка STOP доступна");
            Check(Text(_hintLabel).IndexOf("работает", StringComparison.OrdinalIgnoreCase) >= 0,
                "подсказка о работе кликера");
        }

        private static void CheckRunningUiStopped()
        {
            Check(Text(_statusPill) == "STOPPED", "индикатор STOPPED");
            Check(Text(_startButton) == "START", "кнопка START после остановки");
            Check(TestNative.IsWindowEnabled(_modeField1)
                && TestNative.IsWindowEnabled(_modeField2)
                && TestNative.IsWindowEnabled(_modeField3),
                "поля режимов снова доступны");
            Check(TestNative.IsWindowEnabled(_hotkeyField),
                "поле горячей клавиши снова доступно");
            Check(TestNative.IsWindowEnabled(_delayBox), "поле задержки доступно");
        }

        // ------------------------------------------------------------- analysis

        private static void AnalyzeOnlyKey(List<Ev> events, int vk, int delay, string label)
        {
            List<Ev> downs = InjectedKeyEvents(events, vk, "KD");
            List<Ev> ups = InjectedKeyEvents(events, vk, "KU");
            int mouseDowns = InjectedMouseEvents(events, "MD").Count;
            int mouseUps = InjectedMouseEvents(events, "MU").Count;
            int rightDowns = InjectedMouseEvents(events, "RD").Count;
            int rightUps = InjectedMouseEvents(events, "RU").Count;

            Check(mouseDowns == 0 && mouseUps == 0 && rightDowns == 0 && rightUps == 0,
                label + ": кнопки мыши не нажимаются");
            if (downs.Count == 0)
            {
                Check(false, label + ": есть нажатия выбранной клавиши");
                return;
            }
            Check(ups.Count == downs.Count, label + ": каждое нажатие отпущено ("
                + downs.Count + "/" + ups.Count + ")");
            int count = Math.Min(downs.Count, ups.Count);
            Check(count >= 2, label + ": достаточно циклов (" + count + ")");
            double worst = 0;
            double minDuration = double.MaxValue;
            double maxDuration = double.MinValue;
            double sumDuration = 0;
            for (int i = 0; i < count; i++)
            {
                double duration = ups[i].T - downs[i].T;
                worst = Math.Max(worst, Math.Abs(duration - 20));
                minDuration = Math.Min(minDuration, duration);
                maxDuration = Math.Max(maxDuration, duration);
                sumDuration += duration;
            }
            WriteLine("      " + label + ": фактические импульсы "
                + F1(minDuration) + " / " + F1(sumDuration / count) + " / "
                + F1(maxDuration) + " мс");
            Check(worst <= 25, label + ": импульс около 20 мс (отклонение "
                + F1(worst) + " мс)");
            CheckIntervals(downs, ups, delay, label);
            CheckLastClickIsRelease(events, vk, label);
        }

        private static void AnalyzeKeyAndLmb(
            List<Ev> events, int vk, int earlyDelay, int lateDelay, string label)
        {
            List<Ev> kd = InjectedKeyEvents(events, vk, "KD");
            List<Ev> ku = InjectedKeyEvents(events, vk, "KU");
            List<Ev> md = InjectedMouseEvents(events, "MD");
            List<Ev> mu = InjectedMouseEvents(events, "MU");
            int rightDowns = InjectedMouseEvents(events, "RD").Count;
            int rightUps = InjectedMouseEvents(events, "RU").Count;

            Check(rightDowns == 0 && rightUps == 0,
                label + ": ПКМ не нажимается");
            Check(kd.Count > 0 && md.Count > 0, label + ": нажимаются обе кнопки");
            Check(kd.Count == ku.Count && md.Count == mu.Count,
                label + ": обе кнопки отпущены");
            int count = Math.Min(Math.Min(kd.Count, ku.Count),
                Math.Min(md.Count, mu.Count));
            Check(count >= 3, label + ": достаточно циклов (" + count + ")");
            if (count == 0)
            {
                return;
            }
            double downDelta = 0;
            double upDelta = 0;
            for (int i = 0; i < count; i++)
            {
                downDelta = Math.Max(downDelta, Math.Abs(kd[i].T - md[i].T));
                upDelta = Math.Max(upDelta, Math.Abs(ku[i].T - mu[i].T));
            }
            Check(downDelta <= 10, label + ": нажатие одновременно (Δ "
                + F1(downDelta) + " мс)");
            Check(upDelta <= 10, label + ": отпускание одновременно (Δ "
                + F1(upDelta) + " мс)");
            double durationDelta = 0;
            double minKey = double.MaxValue;
            double maxKey = double.MinValue;
            double sumKey = 0;
            double minLmb = double.MaxValue;
            double maxLmb = double.MinValue;
            double sumLmb = 0;
            for (int i = 0; i < count; i++)
            {
                double keyDuration = ku[i].T - kd[i].T;
                double lmbDuration = mu[i].T - md[i].T;
                durationDelta = Math.Max(durationDelta, Math.Abs(keyDuration - 20));
                durationDelta = Math.Max(durationDelta, Math.Abs(lmbDuration - 20));
                minKey = Math.Min(minKey, keyDuration);
                maxKey = Math.Max(maxKey, keyDuration);
                sumKey += keyDuration;
                minLmb = Math.Min(minLmb, lmbDuration);
                maxLmb = Math.Max(maxLmb, lmbDuration);
                sumLmb += lmbDuration;
            }
            WriteLine("      " + label + ": фактические импульсы клавиша "
                + F1(minKey) + " / " + F1(sumKey / count) + " / " + F1(maxKey)
                + ", ЛКМ " + F1(minLmb) + " / " + F1(sumLmb / count) + " / "
                + F1(maxLmb) + " мс");
            Check(durationDelta <= 25, label + ": обе кнопки удерживаются около 20 мс");
            CheckFirstAndLastIntervals(kd, ku, earlyDelay, lateDelay, label);
            CheckLastClickIsRelease(events, vk, label);
        }

        private static void AnalyzeKeyAndBothMouse(
            List<Ev> events, int vk, int earlyDelay, int lateDelay, string label)
        {
            List<Ev> kd = InjectedKeyEvents(events, vk, "KD");
            List<Ev> ku = InjectedKeyEvents(events, vk, "KU");
            List<Ev> md = InjectedMouseEvents(events, "MD");
            List<Ev> mu = InjectedMouseEvents(events, "MU");
            List<Ev> rd = InjectedMouseEvents(events, "RD");
            List<Ev> ru = InjectedMouseEvents(events, "RU");

            Check(kd.Count > 0 && md.Count > 0 && rd.Count > 0,
                label + ": нажимаются клавиша, ЛКМ и ПКМ");
            Check(kd.Count == ku.Count && md.Count == mu.Count && rd.Count == ru.Count,
                label + ": все три действия отпущены");
            int count = Math.Min(
                Math.Min(Math.Min(kd.Count, ku.Count), Math.Min(md.Count, mu.Count)),
                Math.Min(rd.Count, ru.Count));
            Check(count >= 3, label + ": достаточно циклов (" + count + ")");
            if (count == 0)
            {
                return;
            }

            double downDelta = 0;
            double upDelta = 0;
            for (int i = 0; i < count; i++)
            {
                downDelta = Math.Max(downDelta, Math.Abs(kd[i].T - md[i].T));
                downDelta = Math.Max(downDelta, Math.Abs(kd[i].T - rd[i].T));
                upDelta = Math.Max(upDelta, Math.Abs(ku[i].T - mu[i].T));
                upDelta = Math.Max(upDelta, Math.Abs(ku[i].T - ru[i].T));
            }
            Check(downDelta <= 10, label + ": нажатие трёх действий одновременно (Δ "
                + F1(downDelta) + " мс)");
            Check(upDelta <= 10, label + ": отпускание трёх действий одновременно (Δ "
                + F1(upDelta) + " мс)");

            double durationDelta = 0;
            double minKey = double.MaxValue;
            double maxKey = double.MinValue;
            double sumKey = 0;
            double minLmb = double.MaxValue;
            double maxLmb = double.MinValue;
            double sumLmb = 0;
            double minRmb = double.MaxValue;
            double maxRmb = double.MinValue;
            double sumRmb = 0;
            for (int i = 0; i < count; i++)
            {
                double keyDuration = ku[i].T - kd[i].T;
                double lmbDuration = mu[i].T - md[i].T;
                double rmbDuration = ru[i].T - rd[i].T;
                durationDelta = Math.Max(durationDelta, Math.Abs(keyDuration - 1));
                durationDelta = Math.Max(durationDelta, Math.Abs(lmbDuration - 1));
                durationDelta = Math.Max(durationDelta, Math.Abs(rmbDuration - 1));
                minKey = Math.Min(minKey, keyDuration);
                maxKey = Math.Max(maxKey, keyDuration);
                sumKey += keyDuration;
                minLmb = Math.Min(minLmb, lmbDuration);
                maxLmb = Math.Max(maxLmb, lmbDuration);
                sumLmb += lmbDuration;
                minRmb = Math.Min(minRmb, rmbDuration);
                maxRmb = Math.Max(maxRmb, rmbDuration);
                sumRmb += rmbDuration;
            }
            WriteLine("      " + label + ": фактические импульсы клавиша "
                + F1(minKey) + " / " + F1(sumKey / count) + " / " + F1(maxKey)
                + ", ЛКМ " + F1(minLmb) + " / " + F1(sumLmb / count) + " / "
                + F1(maxLmb) + ", ПКМ " + F1(minRmb) + " / " + F1(sumRmb / count)
                + " / " + F1(maxRmb) + " мс");
            Check(durationDelta <= 10,
                label + ": удержание в пределах 10 мс от цели 1 мс (Δ "
                + F1(durationDelta) + " мс)");
            CheckFirstAndLastIntervals(kd, ku, earlyDelay, lateDelay, label);
            CheckLastClickIsRelease(events, vk, label);
        }

        private static void AnalyzeThirdMinimumDelay(
            List<Ev> events, int vk, int delay, string label)
        {
            List<Ev> kd = InjectedKeyEvents(events, vk, "KD");
            List<Ev> ku = InjectedKeyEvents(events, vk, "KU");
            List<Ev> md = InjectedMouseEvents(events, "MD");
            List<Ev> mu = InjectedMouseEvents(events, "MU");
            List<Ev> rd = InjectedMouseEvents(events, "RD");
            List<Ev> ru = InjectedMouseEvents(events, "RU");

            Check(kd.Count > 0 && md.Count > 0 && rd.Count > 0,
                label + ": нажимаются клавиша, ЛКМ и ПКМ");
            Check(kd.Count == ku.Count && md.Count == mu.Count && rd.Count == ru.Count,
                label + ": все три действия отпущены");
            int count = Math.Min(
                Math.Min(Math.Min(kd.Count, ku.Count), Math.Min(md.Count, mu.Count)),
                Math.Min(rd.Count, ru.Count));
            Check(count >= 3, label + ": достаточно циклов (" + count + ")");
            if (count == 0)
            {
                return;
            }

            double downDelta = 0;
            double upDelta = 0;
            for (int i = 0; i < count; i++)
            {
                downDelta = Math.Max(downDelta, Math.Abs(kd[i].T - md[i].T));
                downDelta = Math.Max(downDelta, Math.Abs(kd[i].T - rd[i].T));
                upDelta = Math.Max(upDelta, Math.Abs(ku[i].T - mu[i].T));
                upDelta = Math.Max(upDelta, Math.Abs(ku[i].T - ru[i].T));
            }
            Check(downDelta <= 10, label + ": нажатие трёх действий одновременно (Δ "
                + F1(downDelta) + " мс)");
            Check(upDelta <= 10, label + ": отпускание трёх действий одновременно (Δ "
                + F1(upDelta) + " мс)");

            double durationDelta = 0;
            double minKey = double.MaxValue;
            double maxKey = double.MinValue;
            double sumKey = 0;
            double minLmb = double.MaxValue;
            double maxLmb = double.MinValue;
            double sumLmb = 0;
            double minRmb = double.MaxValue;
            double maxRmb = double.MinValue;
            double sumRmb = 0;
            for (int i = 0; i < count; i++)
            {
                double keyDuration = ku[i].T - kd[i].T;
                double lmbDuration = mu[i].T - md[i].T;
                double rmbDuration = ru[i].T - rd[i].T;
                durationDelta = Math.Max(durationDelta, Math.Abs(keyDuration - 1));
                durationDelta = Math.Max(durationDelta, Math.Abs(lmbDuration - 1));
                durationDelta = Math.Max(durationDelta, Math.Abs(rmbDuration - 1));
                minKey = Math.Min(minKey, keyDuration);
                maxKey = Math.Max(maxKey, keyDuration);
                sumKey += keyDuration;
                minLmb = Math.Min(minLmb, lmbDuration);
                maxLmb = Math.Max(maxLmb, lmbDuration);
                sumLmb += lmbDuration;
                minRmb = Math.Min(minRmb, rmbDuration);
                maxRmb = Math.Max(maxRmb, rmbDuration);
                sumRmb += rmbDuration;
            }
            WriteLine("      " + label + ": фактические импульсы клавиша "
                + F1(minKey) + " / " + F1(sumKey / count) + " / " + F1(maxKey)
                + ", ЛКМ " + F1(minLmb) + " / " + F1(sumLmb / count) + " / "
                + F1(maxLmb) + ", ПКМ " + F1(minRmb) + " / " + F1(sumRmb / count)
                + " / " + F1(maxRmb) + " мс");
            Check(durationDelta <= 10,
                label + ": удержание в пределах 10 мс от цели 1 мс (Δ "
                + F1(durationDelta) + " мс)");

            double minCycle = double.MaxValue;
            double maxCycle = double.MinValue;
            double sumCycle = 0;
            for (int i = 1; i < count; i++)
            {
                double interval = kd[i].T - kd[i - 1].T;
                minCycle = Math.Min(minCycle, interval);
                maxCycle = Math.Max(maxCycle, interval);
                sumCycle += interval;
            }
            WriteLine("      " + label + ": интервал между нажатиями "
                + F1(minCycle) + " / " + F1(sumCycle / (count - 1)) + " / "
                + F1(maxCycle) + " мс (цель задержки " + delay + " мс)");
            Check(minCycle >= 1 && maxCycle <= 100,
                label + ": интервалы не содержат искусственных пауз");
            CheckIntervals(kd, ku, delay, label);
            CheckLastClickIsRelease(events, vk, label);
        }

        private static void AnalyzeKeyAndLmbIntervals(
            List<Ev> events, int vk, int delay, string label)
        {
            List<Ev> kd = InjectedKeyEvents(events, vk, "KD");
            List<Ev> ku = InjectedKeyEvents(events, vk, "KU");
            List<Ev> md = InjectedMouseEvents(events, "MD");
            List<Ev> mu = InjectedMouseEvents(events, "MU");
            int rightDowns = InjectedMouseEvents(events, "RD").Count;
            int rightUps = InjectedMouseEvents(events, "RU").Count;
            Check(rightDowns == 0 && rightUps == 0,
                label + ": ПКМ не нажимается");
            Check(kd.Count >= 2 && md.Count == kd.Count,
                label + ": клавиша и ЛКМ идут парами (" + kd.Count + "/" + md.Count + ")");
            Check(ku.Count == kd.Count && mu.Count == md.Count,
                label + ": все нажатия отпущены");
            int count = Math.Min(Math.Min(kd.Count, ku.Count),
                Math.Min(md.Count, mu.Count));
            if (count < 2)
            {
                return;
            }
            double delta = 0;
            for (int i = 0; i < count; i++)
            {
                delta = Math.Max(delta, Math.Abs(kd[i].T - md[i].T));
            }
            Check(delta <= 10, label + ": одновременное нажатие (Δ " + F1(delta) + " мс)");
            CheckIntervals(kd, ku, delay, label);
            CheckLastClickIsRelease(events, vk, label);
        }

        private static void CheckIntervals(
            List<Ev> downs, List<Ev> ups, int expectedDelay, string label)
        {
            if (downs.Count < 2 || ups.Count < 2)
            {
                return;
            }
            int count = Math.Min(downs.Count, ups.Count);
            double sum = 0;
            double min = double.MaxValue;
            double max = double.MinValue;
            int bad = 0;
            for (int i = 1; i < count; i++)
            {
                double interval = downs[i].T - ups[i - 1].T;
                sum += interval;
                min = Math.Min(min, interval);
                max = Math.Max(max, interval);
                if (interval < expectedDelay - 10
                    || interval > expectedDelay + Math.Max(30, expectedDelay * 0.25))
                {
                    bad++;
                }
            }
            double average = sum / (count - 1);
            WriteLine("      " + label + ": пауза после отпускания "
                + F1(min) + " / " + F1(average) + " / " + F1(max)
                + " мс, ожидание " + expectedDelay);
            Check(bad == 0, label + ": пауза соответствует " + expectedDelay + " мс");
        }

        private static void CheckFirstAndLastIntervals(
            List<Ev> downs, List<Ev> ups, int earlyDelay, int lateDelay, string label)
        {
            int count = Math.Min(downs.Count, ups.Count);
            if (count < 4)
            {
                Check(false, label + ": мало циклов для смены задержки");
                return;
            }
            double early1 = downs[1].T - ups[0].T;
            double early2 = downs[2].T - ups[1].T;
            Check(InRange(early1, earlyDelay, 40) && InRange(early2, earlyDelay, 40),
                label + ": до смены пауза " + earlyDelay + " мс ("
                + F1(early1) + ", " + F1(early2) + ")");
            double late1 = downs[count - 1].T - ups[count - 2].T;
            double late2 = downs[count - 2].T - ups[count - 3].T;
            WriteLine("      " + label + ": последние паузы " + F1(late2) + ", "
                + F1(late1) + " мс, ожидание " + lateDelay);
            Check(InRange(late1, lateDelay, 60) && InRange(late2, lateDelay, 60),
                label + ": после смены пауза " + lateDelay + " мс");
            Check(late1 > early1 + 100 && late2 > early1 + 100,
                label + ": смена задержки изменила темп");
        }

        private static void CheckNoNewClicks(int vk, string label)
        {
            int from = StableEventCount();
            Thread.Sleep(300);
            List<Ev> after = ReadEventsFrom(from);
            int downs = 0;
            for (int i = 0; i < after.Count; i++)
            {
                Ev e = after[i];
                if (!e.Injected)
                {
                    continue;
                }
                if ((e.Kind == "KD" && e.Vk == vk) || e.Kind == "MD" || e.Kind == "RD")
                {
                    downs++;
                }
            }
            Check(downs == 0, label + ": новых нажатий нет");
        }

        private static void CheckNoStuck(int vk)
        {
            bool key = (TestNative.GetAsyncKeyState(vk) & 0x8000) != 0;
            bool left = (TestNative.GetAsyncKeyState(TestNative.VK_LBUTTON) & 0x8000) != 0;
            bool right = (TestNative.GetAsyncKeyState(TestNative.VK_RBUTTON) & 0x8000) != 0;
            Check(!key && !left && !right, "нет зажатых кнопок (клавиша="
                + (key ? "down" : "up") + ", ЛКМ=" + (left ? "down" : "up")
                + ", ПКМ=" + (right ? "down" : "up") + ")");
        }

        private static void CheckLastClickIsRelease(List<Ev> events, int vk, string label)
        {
            Ev last = null;
            for (int i = events.Count - 1; i >= 0; i--)
            {
                Ev e = events[i];
                if (!e.Injected)
                {
                    continue;
                }
                if ((e.Kind == "KD" || e.Kind == "KU") && e.Vk == vk)
                {
                    last = e;
                    break;
                }
                if (e.Kind == "MD" || e.Kind == "MU" || e.Kind == "RD" || e.Kind == "RU")
                {
                    last = e;
                    break;
                }
            }
            Check(last == null || last.Kind == "KU" || last.Kind == "MU" || last.Kind == "RU",
                label + ": последнее событие — отпускание");
        }

        private static List<Ev> InjectedKeyEvents(List<Ev> events, int vk, string kind)
        {
            List<Ev> result = new List<Ev>();
            for (int i = 0; i < events.Count; i++)
            {
                Ev e = events[i];
                if (e.Injected && e.Kind == kind && e.Vk == vk)
                {
                    result.Add(e);
                }
            }
            return result;
        }

        private static List<Ev> InjectedMouseEvents(List<Ev> events, string kind)
        {
            List<Ev> result = new List<Ev>();
            for (int i = 0; i < events.Count; i++)
            {
                if (events[i].Injected && events[i].Kind == kind)
                {
                    result.Add(events[i]);
                }
            }
            return result;
        }

        private static int CountInjectedKey(List<Ev> events, int vk, string kind)
        {
            return InjectedKeyEvents(events, vk, kind).Count;
        }

        private static int CountInjectedMouseMove(List<Ev> events)
        {
            int count = 0;
            for (int i = 0; i < events.Count; i++)
            {
                if (events[i].Injected && events[i].Kind == "MM")
                {
                    count++;
                }
            }
            return count;
        }

        private static bool InRange(double value, double expected, double tolerance)
        {
            return value >= expected - tolerance && value <= expected + tolerance;
        }

        // ------------------------------------------------------------- evidence

        private class Ev
        {
            public double T;
            public string Kind;
            public int Vk;
            public bool Injected;
            public int X;
            public int Y;
        }

        private static List<Ev> ReadEvents()
        {
            List<Ev> result = new List<Ev>();
            if (_hostLog == null || !File.Exists(_hostLog))
            {
                return result;
            }
            try
            {
                using (FileStream stream = new FileStream(
                    _hostLog, FileMode.Open, FileAccess.Read, FileShare.ReadWrite))
                using (StreamReader reader = new StreamReader(stream, new UTF8Encoding(false)))
                {
                    string line;
                    while ((line = reader.ReadLine()) != null)
                    {
                        string[] parts = line.Split('|');
                        if (parts.Length < 6)
                        {
                            continue;
                        }
                        double time;
                        int value;
                        int injected;
                        int x;
                        int y;
                        if (!double.TryParse(parts[0], NumberStyles.Float, Inv, out time)
                            || !int.TryParse(parts[2], NumberStyles.Integer, Inv, out value)
                            || !int.TryParse(parts[3], NumberStyles.Integer, Inv, out injected)
                            || !int.TryParse(parts[4], NumberStyles.Integer, Inv, out x)
                            || !int.TryParse(parts[5], NumberStyles.Integer, Inv, out y))
                        {
                            continue;
                        }
                        Ev e = new Ev();
                        e.T = time;
                        e.Kind = parts[1];
                        e.Vk = value;
                        e.Injected = injected != 0;
                        e.X = x;
                        e.Y = y;
                        result.Add(e);
                    }
                }
            }
            catch (IOException)
            {
            }
            return result;
        }

        private static List<Ev> ReadEventsFrom(int start)
        {
            List<Ev> all = ReadEvents();
            if (start < 0)
            {
                start = 0;
            }
            if (start >= all.Count)
            {
                return new List<Ev>();
            }
            return all.GetRange(start, all.Count - start);
        }

        private static int StableEventCount()
        {
            int count = ReadEvents().Count;
            Thread.Sleep(80);
            int second = ReadEvents().Count;
            if (second == count)
            {
                return count;
            }
            Thread.Sleep(80);
            return ReadEvents().Count;
        }

        private static bool HasLine(List<Ev> events, string kind)
        {
            for (int i = 0; i < events.Count; i++)
            {
                if (events[i].Kind == kind)
                {
                    return true;
                }
            }
            return false;
        }

        private static TestNative.POINT CursorPosition()
        {
            TestNative.POINT point;
            TestNative.GetCursorPos(out point);
            return point;
        }

        private static void CenterCursor()
        {
            TestNative.RECT rect;
            if (!TestNative.GetWindowRect(_hostWnd, out rect))
            {
                throw new TestAbortException("Не удалось определить положение хоста.");
            }
            TestNative.SetCursorPos(
                (rect.Left + rect.Right) / 2, (rect.Top + rect.Bottom) / 2);
            Thread.Sleep(80);
        }

        private static bool IsHostFirstRobloxWindow()
        {
            IntPtr first = IntPtr.Zero;
            Dictionary<int, bool> cache = new Dictionary<int, bool>();
            TestNative.EnumWindowsProc callback = delegate(IntPtr hWnd, IntPtr lParam)
            {
                if (!TestNative.IsWindowVisible(hWnd)
                    || TestNative.GetWindow(hWnd, TestNative.GW_OWNER) != IntPtr.Zero
                    || TestNative.Text(hWnd).Length == 0)
                {
                    return true;
                }
                uint pid;
                TestNative.GetWindowThreadProcessId(hWnd, out pid);
                int key = (int)pid;
                bool roblox;
                if (!cache.TryGetValue(key, out roblox))
                {
                    try
                    {
                        using (Process process = Process.GetProcessById(key))
                        {
                            string name = process.ProcessName;
                            roblox = name.StartsWith(
                                "RobloxPlayer", StringComparison.OrdinalIgnoreCase)
                                || name.Equals("Windows10Universal",
                                    StringComparison.OrdinalIgnoreCase);
                        }
                    }
                    catch
                    {
                        roblox = false;
                    }
                    cache[key] = roblox;
                }
                if (roblox)
                {
                    first = hWnd;
                    return false;
                }
                return true;
            };
            TestNative.EnumWindows(callback, IntPtr.Zero);
            WriteLine("      первое окно Roblox: " + DescribeWindow(first)
                + ", ожидалось " + _hostWnd);
            return first == _hostWnd;
        }

        private static string DescribeWindow(IntPtr hWnd)
        {
            if (hWnd == IntPtr.Zero)
            {
                return "нет";
            }
            uint pid;
            TestNative.GetWindowThreadProcessId(hWnd, out pid);
            return "hwnd=" + hWnd + " pid=" + pid + " title=«"
                + TestNative.Text(hWnd) + "»";
        }

        private static void CaptureInitialScreenshots()
        {
            EnsureAppForeground();
            SaveScreenshot("ui-window.png", false);
            SaveScreenshot("ui-client.png", true);
            try
            {
                using (Bitmap bitmap = new Bitmap(Path.Combine(_runDir, "ui-client.png")))
                {
                    Color window = bitmap.GetPixel(5, 5);
                    Color card = bitmap.GetPixel(260, 240);
                    Color inner = bitmap.GetPixel(60, 200);
                    WriteLine("      цвета UI: фон=" + ColorText(window)
                        + ", карточка=" + ColorText(card)
                        + ", поле=" + ColorText(inner));
                }
            }
            catch (Exception ex)
            {
                WriteLine("WARN  чтение скриншота: " + ex.Message);
            }
        }

        private static void SaveScreenshot(string name, bool clientOnly)
        {
            try
            {
                TestNative.RECT rect;
                Point origin;
                if (clientOnly)
                {
                    if (!TestNative.GetClientRect(_appWnd, out rect))
                    {
                        return;
                    }
                    TestNative.POINT point = new TestNative.POINT();
                    TestNative.ClientToScreen(_appWnd, ref point);
                    origin = new Point(point.X, point.Y);
                }
                else
                {
                    if (!TestNative.GetWindowRect(_appWnd, out rect))
                    {
                        return;
                    }
                    origin = new Point(rect.Left, rect.Top);
                }
                int width = rect.Right - rect.Left;
                int height = rect.Bottom - rect.Top;
                using (Bitmap bitmap = new Bitmap(width, height))
                using (Graphics graphics = Graphics.FromImage(bitmap))
                {
                    graphics.CopyFromScreen(origin.X, origin.Y, 0, 0, bitmap.Size);
                    bitmap.Save(Path.Combine(_runDir, name), System.Drawing.Imaging.ImageFormat.Png);
                }
            }
            catch (Exception ex)
            {
                WriteLine("WARN  скриншот " + name + ": " + ex.Message);
            }
        }

        private static void CheckThemeColors()
        {
            try
            {
                using (Bitmap bitmap = new Bitmap(Path.Combine(_runDir, "ui-client.png")))
                {
                    Color window = bitmap.GetPixel(5, 5);
                    Color card = bitmap.GetPixel(260, 240);
                    Color inner = bitmap.GetPixel(60, 200);
                    Check(window.R == 0x17 && window.G == 0x19 && window.B == 0x1D,
                        "тёмный фон #17191D (факт " + ColorText(window) + ")");
                    Check(card.R == 0x20 && card.G == 0x23 && card.B == 0x29,
                        "фон карточки #202329 (факт " + ColorText(card) + ")");
                    Check(inner.R == 0x29 && inner.G == 0x2E && inner.B == 0x35,
                        "внутреннее поле #292E35 (факт " + ColorText(inner) + ")");
                }
            }
            catch (Exception ex)
            {
                Check(false, "не удалось проверить цвета UI: " + ex.Message);
            }
        }

        private static string ColorText(Color color)
        {
            return "#" + color.R.ToString("X2", Inv)
                + color.G.ToString("X2", Inv)
                + color.B.ToString("X2", Inv);
        }

        // ------------------------------------------------------------- cleanup

        private static void Cleanup()
        {
            try
            {
                if (_dummyHotkeyRegistered && _hotkeyOwner != null)
                {
                    TestNative.UnregisterHotKey(_hotkeyOwner.Handle, DummyHotkeyId);
                    _dummyHotkeyRegistered = false;
                }
                if (_hotkeyOwner != null)
                {
                    _hotkeyOwner.Dispose();
                    _hotkeyOwner = null;
                }
            }
            catch
            {
            }

            try
            {
                if (_app != null && !_app.HasExited)
                {
                    if (_appWnd != IntPtr.Zero)
                    {
                        TestNative.SendClose(_appWnd);
                    }
                    if (!_app.WaitForExit(3000))
                    {
                        _app.Kill();
                        _app.WaitForExit(2000);
                        TestNative.ForceRelease(ActionKeyForMode(_mode));
                    }
                }
            }
            catch (Exception ex)
            {
                WriteLine("WARN  очистка приложения: " + ex.Message);
            }

            RestoreSettings();

            try
            {
                if (_host != null && !_host.HasExited)
                {
                    if (_hostWnd != IntPtr.Zero)
                    {
                        TestNative.SendClose(_hostWnd);
                    }
                    if (!_host.WaitForExit(3000))
                    {
                        _host.Kill();
                        _host.WaitForExit(2000);
                    }
                }
                string hostExe = Path.Combine(_runDir, "RobloxPlayerBeta.exe");
                if (File.Exists(hostExe))
                {
                    File.Delete(hostExe);
                }
            }
            catch (Exception ex)
            {
                WriteLine("WARN  очистка тестового окна: " + ex.Message);
            }

            try
            {
                TestNative.SetCursorPos(_originalCursor.X, _originalCursor.Y);
            }
            catch
            {
            }
        }

        // --------------------------------------------------------------- report

        private static void BeginTest(string name)
        {
            WriteLine("");
            WriteLine("== " + name + " ==");
        }

        private static void Check(bool condition, string message)
        {
            if (condition)
            {
                _pass++;
                WriteLine("PASS  " + message);
            }
            else
            {
                _fail++;
                WriteLine("FAIL  " + message);
            }
        }

        private static void WriteLine(string text)
        {
            Console.WriteLine(text);
            if (_report != null)
            {
                _report.WriteLine(text);
            }
        }

        private static void WriteSummary()
        {
            WriteLine("");
            WriteLine("Результат: PASS=" + _pass + " FAIL=" + _fail
                + " SKIP=" + _skipped);
            WriteLine(_fail == 0 ? "ИТОГ: PASS" : "ИТОГ: FAIL");
            WriteLine("");
            WriteLine("Не проверено в этом прогоне:");
            WriteLine("- приём синтетического ввода самим клиентом Roblox;");
            WriteLine("- физическое управление живой клавиатурой/мышью в игре "
                + "(использовались синтетические W, Space и движение мыши);");
            WriteLine("- поведение античита Roblox;");
            WriteLine("- повышенный DPI: система запущена при 96 DPI (100%).");
        }

        private static void CloseReport()
        {
            if (_report != null)
            {
                _report.Flush();
                _report.Dispose();
                _report = null;
            }
        }

        private static string F1(double value)
        {
            return value.ToString("F1", Inv);
        }

        private class TestAbortException : Exception
        {
            public TestAbortException(string message)
                : base(message)
            {
            }
        }
    }
}
