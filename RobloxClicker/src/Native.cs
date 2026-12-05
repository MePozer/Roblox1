using System;
using System.Runtime.InteropServices;
using System.Text;

namespace RobloxClicker
{
    internal static class Native
    {
        public const int VK_R = 0x52;
        public const int VK_F6 = 0x75;
        public const int VK_F7 = 0x76;

        public const uint MOD_NOREPEAT = 0x4000;

        public const uint INPUT_MOUSE = 0;
        public const uint INPUT_KEYBOARD = 1;

        public const uint KEYEVENTF_KEYUP = 0x0002;
        public const uint KEYEVENTF_EXTENDEDKEY = 0x0001;
        public const uint KEYEVENTF_SCANCODE = 0x0008;

        public const uint MOUSEEVENTF_LEFTDOWN = 0x0002;
        public const uint MOUSEEVENTF_LEFTUP = 0x0004;
        public const uint MOUSEEVENTF_RIGHTDOWN = 0x0008;
        public const uint MOUSEEVENTF_RIGHTUP = 0x0010;

        public const int SW_RESTORE = 9;
        public const int GW_OWNER = 4;

        [StructLayout(LayoutKind.Sequential)]
        public struct MOUSEINPUT
        {
            public int dx;
            public int dy;
            public uint mouseData;
            public uint dwFlags;
            public uint time;
            public IntPtr dwExtraInfo;
        }

        [StructLayout(LayoutKind.Sequential)]
        public struct KEYBDINPUT
        {
            public ushort wVk;
            public ushort wScan;
            public uint dwFlags;
            public uint time;
            public IntPtr dwExtraInfo;
        }

        [StructLayout(LayoutKind.Sequential)]
        public struct HARDWAREINPUT
        {
            public uint uMsg;
            public ushort wParamL;
            public ushort wParamH;
        }

        [StructLayout(LayoutKind.Explicit)]
        public struct InputUnion
        {
            [FieldOffset(0)] public MOUSEINPUT mi;
            [FieldOffset(0)] public KEYBDINPUT ki;
            [FieldOffset(0)] public HARDWAREINPUT hi;
        }

        [StructLayout(LayoutKind.Sequential)]
        public struct INPUT
        {
            public uint type;
            public InputUnion U;
        }

        public delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);

        [DllImport("user32.dll", SetLastError = true)]
        private static extern uint SendInput(uint nInputs, INPUT[] pInputs, int cbSize);

        [DllImport("user32.dll")]
        private static extern uint MapVirtualKey(uint uCode, uint uMapType);

        [DllImport("winmm.dll")]
        public static extern uint timeBeginPeriod(uint uPeriod);

        [DllImport("winmm.dll")]
        public static extern uint timeEndPeriod(uint uPeriod);

        [DllImport("user32.dll", SetLastError = true)]
        public static extern bool RegisterHotKey(IntPtr hWnd, int id, uint fsModifiers, uint vk);

        [DllImport("user32.dll", SetLastError = true)]
        public static extern bool UnregisterHotKey(IntPtr hWnd, int id);

        [DllImport("user32.dll")]
        public static extern IntPtr GetForegroundWindow();

        [DllImport("user32.dll")]
        public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);

        [DllImport("user32.dll")]
        public static extern bool SetForegroundWindow(IntPtr hWnd);

        [DllImport("user32.dll")]
        public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);

        [DllImport("user32.dll")]
        public static extern bool IsIconic(IntPtr hWnd);

        [DllImport("user32.dll")]
        public static extern bool IsWindowVisible(IntPtr hWnd);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        public static extern int GetWindowText(IntPtr hWnd, StringBuilder text, int count);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        public static extern int GetWindowTextLength(IntPtr hWnd);

        [DllImport("user32.dll")]
        public static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);

        [DllImport("user32.dll")]
        public static extern IntPtr GetWindow(IntPtr hWnd, uint uCmd);

        [DllImport("dwmapi.dll")]
        public static extern int DwmSetWindowAttribute(
            IntPtr hwnd, int attribute, ref int value, int size);

        private static bool IsExtendedKey(int vk)
        {
            switch (vk)
            {
                case 0x21: // Page Up
                case 0x22: // Page Down
                case 0x23: // End
                case 0x24: // Home
                case 0x25: // Left
                case 0x26: // Up
                case 0x27: // Right
                case 0x28: // Down
                case 0x2D: // Insert
                case 0x2E: // Delete
                case 0x6F: // Numpad Divide
                case 0x90: // Num Lock
                    return true;
            }
            return false;
        }

        private static void FillKeyInput(ref INPUT input, int vk, bool down)
        {
            ushort scan = (ushort)MapVirtualKey((uint)vk, 0);
            bool useScan = scan != 0;

            input.type = INPUT_KEYBOARD;
            input.U.ki = new KEYBDINPUT();
            input.U.ki.wVk = useScan ? (ushort)0 : (ushort)vk;
            input.U.ki.wScan = scan;
            input.U.ki.dwFlags = (useScan ? KEYEVENTF_SCANCODE : 0u)
                | (IsExtendedKey(vk) ? KEYEVENTF_EXTENDEDKEY : 0u)
                | (down ? 0u : KEYEVENTF_KEYUP);
        }

        /// <summary>
        /// Sends the action key and/or mouse input in one SendInput call.
        /// In the three-action mode LMB and RMB share a single MOUSEINPUT with
        /// both flags, so a full cycle has exactly two input events. The
        /// returned count lets the caller release exactly what was accepted.
        /// </summary>
        public static uint SendButtons(
            ClickMode mode, int keyVk, bool key, bool mouse, bool down)
        {
            int count = (key ? 1 : 0) + (mouse ? 1 : 0);
            if (count == 0)
            {
                return 0;
            }

            INPUT[] inputs = new INPUT[count];
            int index = 0;

            if (key)
            {
                FillKeyInput(ref inputs[index], keyVk, down);
                index++;
            }

            if (mouse)
            {
                inputs[index].type = INPUT_MOUSE;
                inputs[index].U.mi = new MOUSEINPUT();
                inputs[index].U.mi.dwFlags = InputMask.MouseFlags((int)mode, down);
            }

            return SendInput((uint)count, inputs, Marshal.SizeOf(typeof(INPUT)));
        }

        /// <summary>
        /// Last-resort release used only when the worker thread failed to stop.
        /// Sends the key and one combined LMB+RMB mouse event so every possible
        /// synthetic button is released.
        /// </summary>
        public static void ForceRelease(int keyVk)
        {
            INPUT[] inputs = new INPUT[2];
            FillKeyInput(ref inputs[0], keyVk, false);
            inputs[1].type = INPUT_MOUSE;
            inputs[1].U.mi = new MOUSEINPUT();
            inputs[1].U.mi.dwFlags = InputMask.MouseFlags(2, false);
            SendInput(2, inputs, Marshal.SizeOf(typeof(INPUT)));
        }

        public static string GetWindowTitle(IntPtr hWnd)
        {
            int length = GetWindowTextLength(hWnd);
            if (length <= 0)
            {
                return string.Empty;
            }
            StringBuilder sb = new StringBuilder(length + 1);
            GetWindowText(hWnd, sb, sb.Capacity);
            return sb.ToString();
        }
    }
}
