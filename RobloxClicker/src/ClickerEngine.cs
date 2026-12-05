using System;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Threading;

namespace RobloxClicker
{
    internal enum ClickMode
    {
        OnlyKey = 0,
        KeyAndLeftButton = 1,
        KeyAndBothMouseButtons = 2
    }

    /// <summary>
    /// Owns exactly one worker thread. All synthetic input is sent by that thread,
    /// each press is followed by an explicit release, and the worker stops when the
    /// Roblox target loses foreground.
    /// </summary>
    internal sealed class ClickerEngine
    {
        public const int MinDelay = 10;
        public const int MaxDelay = 5000;
        public const int DefaultDelay = 100;

        // Technical minimum long enough for the game and Windows to register a press.
        // The three-action mode uses a short experimental hold for the RMB ability.
        // Neither value is a user setting.
        private const int HoldMilliseconds = 20;
        private const int HoldMillisecondsBothMouse = 1;
        private const int WaitSliceMilliseconds = 10;
        private const double SpinThresholdMilliseconds = 2.0;

        public event Action<string> Stopped;

        private readonly object _sync = new object();
        private Thread _thread;
        private volatile bool _stopRequested;
        private volatile string _requestedStopReason;
        private int _delayMs = DefaultDelay;
        private int _running;
        private ClickMode _mode;
        private int _actionKey = KeyCatalog.DefaultActionVk;
        private int _targetPid;
        private int _downMask;

        public bool IsRunning
        {
            get { return Volatile.Read(ref _running) == 1; }
        }

        public static int ClampDelay(int value)
        {
            if (value < MinDelay)
            {
                return MinDelay;
            }
            if (value > MaxDelay)
            {
                return MaxDelay;
            }
            return value;
        }

        public void SetDelay(int delayMs)
        {
            Volatile.Write(ref _delayMs, ClampDelay(delayMs));
        }

        public bool Start(
            ClickMode mode, int actionKey, int delayMs, int targetPid, out string error)
        {
            error = null;
            lock (_sync)
            {
                if (Volatile.Read(ref _running) != 0)
                {
                    error = "Кликер уже запущен.";
                    return false;
                }
                if (!KeyCatalog.IsSupportedActionKey(actionKey))
                {
                    error = "Клавиша действия не поддерживается.";
                    return false;
                }
                if (mode != ClickMode.OnlyKey
                    && mode != ClickMode.KeyAndLeftButton
                    && mode != ClickMode.KeyAndBothMouseButtons)
                {
                    error = "Неизвестный режим кликера.";
                    return false;
                }
                if (targetPid <= 0)
                {
                    error = "Не выбрано окно Roblox.";
                    return false;
                }
                if (!RobloxWindow.IsPidForeground(targetPid))
                {
                    error = "Окно Roblox неактивно.";
                    return false;
                }

                _mode = mode;
                _actionKey = actionKey;
                _delayMs = ClampDelay(delayMs);
                _targetPid = targetPid;
                _stopRequested = false;
                _requestedStopReason = null;
                _downMask = 0;

                Thread thread = new Thread(WorkerLoop);
                thread.IsBackground = true;
                thread.Name = "RobloxClickerLoop";
                _thread = thread;
                Volatile.Write(ref _running, 1);

                try
                {
                    thread.Start();
                }
                catch (Exception ex)
                {
                    _thread = null;
                    Volatile.Write(ref _running, 0);
                    error = "Не удалось запустить поток: " + ex.Message;
                    return false;
                }
            }
            return true;
        }

        public void Stop(string reason)
        {
            Thread thread;
            lock (_sync)
            {
                if (Volatile.Read(ref _running) == 0)
                {
                    return;
                }
                _requestedStopReason = reason;
                _stopRequested = true;
                thread = _thread;
            }

            // The loop releases its own buttons. Join is normally a few milliseconds;
            // the timeout only protects the UI from a pathologically blocked thread.
            if (thread != null && thread != Thread.CurrentThread)
            {
                if (!thread.Join(1500))
                {
                    Native.ForceRelease(_actionKey);
                }
            }
        }

        private void WorkerLoop()
        {
            string reason = null;
            Native.timeBeginPeriod(1);
            try
            {
                while (!_stopRequested)
                {
                    if (!RobloxWindow.IsPidForeground(_targetPid))
                    {
                        reason = "Окно Roblox потеряло фокус — кликер остановлен.";
                        break;
                    }

                    PressAndRelease();

                    if (_stopRequested)
                    {
                        break;
                    }

                    if (!WaitDelay())
                    {
                        if (!RobloxWindow.IsPidForeground(_targetPid))
                        {
                            reason = "Окно Roblox потеряло фокус — кликер остановлен.";
                        }
                        break;
                    }
                }
            }
            catch (Exception ex)
            {
                reason = "Ошибка: " + ex.Message;
            }
            finally
            {
                try
                {
                    ReleaseDown();
                }
                catch
                {
                    // The stop must still complete.
                }
                Native.timeEndPeriod(1);
                Volatile.Write(ref _running, 0);
            }

            if (reason == null)
            {
                reason = _requestedStopReason;
            }

            Action<string> handler = Stopped;
            if (handler != null)
            {
                try
                {
                    handler(reason);
                }
                catch
                {
                    // A UI callback must never take down the worker.
                }
            }
        }

        private void PressAndRelease()
        {
            bool mouse = _mode != ClickMode.OnlyKey;
            int expected = InputMask.Expected((int)_mode);

            uint sentDown = Native.SendButtons(
                _mode, _actionKey, true, mouse, true);
            _downMask = InputMask.FromAccepted((int)_mode, sentDown);

            if (sentDown != expected)
            {
                ReleaseDown();
                throw new InvalidOperationException(
                    "SendInput не принял нажатие (код " + Marshal.GetLastWin32Error() + ").");
            }

            long holdUntil = Stopwatch.GetTimestamp() + MillisecondsToTicks(
                _mode == ClickMode.KeyAndBothMouseButtons
                    ? HoldMillisecondsBothMouse
                    : HoldMilliseconds);
            while (!_stopRequested)
            {
                long remaining = holdUntil - Stopwatch.GetTimestamp();
                if (remaining <= 0)
                {
                    break;
                }

                double remainingMs = remaining * 1000.0 / Stopwatch.Frequency;
                if (remainingMs > SpinThresholdMilliseconds)
                {
                    Thread.Sleep(1);
                }
                else
                {
                    // Keep the short tail of the pulse free from Sleep(1) overshoot.
                    Thread.SpinWait(80);
                }
            }

            if (!ReleaseDown())
            {
                throw new InvalidOperationException("SendInput не отпустил кнопки.");
            }
        }

        private bool ReleaseDown()
        {
            for (int attempt = 0; attempt < 2; attempt++)
            {
                int mask = _downMask;
                if (mask == 0)
                {
                    return true;
                }

                bool key = (mask & InputMask.Key) != 0;
                bool mouse = (mask & InputMask.Mouse) != 0;
                uint sent = Native.SendButtons(
                    _mode, _actionKey, key, mouse, false);
                _downMask = InputMask.ClearAccepted(mask, sent);

                if (_downMask == 0)
                {
                    return true;
                }
                Thread.Sleep(1);
            }
            return _downMask == 0;
        }

        private bool WaitDelay()
        {
            long start = Stopwatch.GetTimestamp();
            while (true)
            {
                if (_stopRequested)
                {
                    return false;
                }
                if (!RobloxWindow.IsPidForeground(_targetPid))
                {
                    return false;
                }

                // Re-read the delay every slice so a change made while running
                // takes effect immediately.
                int delay = Volatile.Read(ref _delayMs);
                long target = start + MillisecondsToTicks(delay);
                long remaining = target - Stopwatch.GetTimestamp();
                if (remaining <= 0)
                {
                    return true;
                }

                long remainingMs = (remaining * 1000L) / Stopwatch.Frequency;
                int sleep = (int)Math.Min(WaitSliceMilliseconds, Math.Max(1L, remainingMs));
                Thread.Sleep(sleep);
            }
        }

        private static long MillisecondsToTicks(int milliseconds)
        {
            return (long)milliseconds * Stopwatch.Frequency / 1000L;
        }
    }
}
