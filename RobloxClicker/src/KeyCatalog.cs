using System;
using System.Globalization;
using System.Runtime.InteropServices;
using System.Text;
using System.Windows.Forms;

namespace RobloxClicker
{
    /// <summary>
    /// Supported action keys and launch-hotkey combinations. Nothing here touches
    /// the global input stream; RegisterHotKey is the only global mechanism.
    /// </summary>
    internal static class KeyCatalog
    {
        public const uint ModAlt = 0x0001;
        public const uint ModControl = 0x0002;
        public const uint ModShift = 0x0004;
        public const uint AllowedModifiers = ModAlt | ModControl | ModShift;

        public const int VkF7 = 0x76;
        public const int DefaultActionVk = 0x52; // R
        public const int DefaultLaunchVk = 0x75; // F6

        [DllImport("user32.dll")]
        private static extern IntPtr GetKeyboardLayout(uint idThread);

        [DllImport("user32.dll")]
        private static extern uint MapVirtualKey(uint uCode, uint uMapType);

        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        private static extern int ToUnicodeEx(
            uint wVirtKey,
            uint wScanCode,
            byte[] lpKeyState,
            StringBuilder pwszBuff,
            int cchBuff,
            uint wFlags,
            IntPtr dwhkl);

        public static bool IsModifierKey(Keys key)
        {
            return key == Keys.ShiftKey
                || key == Keys.LShiftKey
                || key == Keys.RShiftKey
                || key == Keys.ControlKey
                || key == Keys.LControlKey
                || key == Keys.RControlKey
                || key == Keys.Menu
                || key == Keys.LMenu
                || key == Keys.RMenu
                || key == Keys.LWin
                || key == Keys.RWin;
        }

        public static bool IsSupportedBase(int vk)
        {
            if (vk <= 0)
            {
                return false;
            }
            if (vk == VkF7)
            {
                return false;
            }

            // Letters and top-row digits.
            if ((vk >= 0x41 && vk <= 0x5A) || (vk >= 0x30 && vk <= 0x39))
            {
                return true;
            }

            // Function keys F1-F24 (F7 excluded above).
            if (vk >= 0x70 && vk <= 0x87)
            {
                return true;
            }

            // Numpad digits/operators.
            if (vk >= 0x60 && vk <= 0x6F)
            {
                return true;
            }

            // Space, Tab, Enter, Backspace, navigation and editing keys.
            switch (vk)
            {
                case 0x20: // Space
                case 0x09: // Tab
                case 0x0D: // Enter
                case 0x08: // Backspace
                case 0x2D: // Insert
                case 0x2E: // Delete
                case 0x24: // Home
                case 0x23: // End
                case 0x21: // Page Up
                case 0x22: // Page Down
                case 0x25: // Left
                case 0x26: // Up
                case 0x27: // Right
                case 0x28: // Down
                    return true;
            }

            // OEM punctuation and symbol keys.
            switch (vk)
            {
                case 0xBA:
                case 0xBB:
                case 0xBC:
                case 0xBD:
                case 0xBE:
                case 0xBF:
                case 0xC0:
                case 0xDB:
                case 0xDC:
                case 0xDD:
                case 0xDE:
                case 0xDF:
                case 0xE2:
                    return true;
            }

            return false;
        }

        public static bool IsSupportedActionKey(int vk)
        {
            return IsSupportedBase(vk) && vk != VkF7;
        }

        public static bool TryActionKey(Keys keyData, out int vk, out string error)
        {
            Keys key = keyData & Keys.KeyCode;
            vk = 0;
            error = null;

            if (key == Keys.Escape)
            {
                error = "Esc используется для отмены назначения.";
                return false;
            }
            if (IsModifierKey(key))
            {
                error = "Нажмите клавишу, а не модификатор.";
                return false;
            }
            if ((int)key == VkF7)
            {
                error = "F7 зарезервирована для экстренной остановки.";
                return false;
            }
            if (!IsSupportedBase((int)key))
            {
                error = "Эта клавиша не поддерживается.";
                return false;
            }

            vk = (int)key;
            return true;
        }

        public static bool TryHotkey(
            Keys keyData, out uint modifiers, out int vk, out string error)
        {
            Keys key = keyData & Keys.KeyCode;
            modifiers = 0;
            vk = 0;
            error = null;

            if (key == Keys.None)
            {
                error = "Нажмите клавишу или сочетание.";
                return false;
            }
            if (key == Keys.Escape)
            {
                error = "Esc используется для отмены назначения.";
                return false;
            }
            if (IsModifierKey(key))
            {
                error = "Нужна клавиша, а не только модификатор.";
                return false;
            }
            if ((int)key == VkF7)
            {
                error = "F7 зарезервирована для экстренной остановки.";
                return false;
            }
            if (!IsSupportedBase((int)key))
            {
                error = "Эта клавиша не поддерживается для горячей клавиши.";
                return false;
            }

            if ((keyData & Keys.Control) != 0)
            {
                modifiers |= ModControl;
            }
            if ((keyData & Keys.Alt) != 0)
            {
                modifiers |= ModAlt;
            }
            if ((keyData & Keys.Shift) != 0)
            {
                modifiers |= ModShift;
            }

            vk = (int)key;
            return true;
        }

        public static bool IsBareLetter(uint modifiers, int vk)
        {
            return modifiers == 0 && vk >= 0x41 && vk <= 0x5A;
        }

        public static string DescribeAction(int vk)
        {
            string special = SpecialName(vk);
            if (special != null)
            {
                return special;
            }

            if (vk >= 0x41 && vk <= 0x5A)
            {
                char latin = (char)vk;
                string layout = LayoutCharacter(vk);
                if (!string.IsNullOrEmpty(layout)
                    && !string.Equals(layout, latin.ToString(), StringComparison.OrdinalIgnoreCase))
                {
                    return layout + " (" + latin + ")";
                }
                return latin.ToString();
            }

            if (vk >= 0x30 && vk <= 0x39)
            {
                return ((char)vk).ToString();
            }

            if (vk >= 0x60 && vk <= 0x69)
            {
                return "Num " + (vk - 0x60).ToString(CultureInfo.InvariantCulture);
            }

            string layoutChar = LayoutCharacter(vk);
            if (!string.IsNullOrEmpty(layoutChar))
            {
                return layoutChar;
            }
            return "0x" + vk.ToString("X2", CultureInfo.InvariantCulture);
        }

        public static string DescribeHotkey(uint modifiers, int vk)
        {
            StringBuilder text = new StringBuilder();
            if ((modifiers & ModControl) != 0)
            {
                text.Append("Ctrl + ");
            }
            if ((modifiers & ModAlt) != 0)
            {
                text.Append("Alt + ");
            }
            if ((modifiers & ModShift) != 0)
            {
                text.Append("Shift + ");
            }
            text.Append(DescribeAction(vk));
            return text.ToString();
        }

        public static string ModifierText(uint modifiers)
        {
            if (modifiers == 0)
            {
                return string.Empty;
            }
            StringBuilder text = new StringBuilder();
            if ((modifiers & ModControl) != 0)
            {
                text.Append("Ctrl + ");
            }
            if ((modifiers & ModAlt) != 0)
            {
                text.Append("Alt + ");
            }
            if ((modifiers & ModShift) != 0)
            {
                text.Append("Shift + ");
            }
            if (text.Length >= 3)
            {
                text.Length -= 3;
            }
            return text.ToString();
        }

        private static string SpecialName(int vk)
        {
            switch (vk)
            {
                case 0x20:
                    return "Space";
                case 0x09:
                    return "Tab";
                case 0x0D:
                    return "Enter";
                case 0x08:
                    return "Backspace";
                case 0x2D:
                    return "Insert";
                case 0x2E:
                    return "Delete";
                case 0x24:
                    return "Home";
                case 0x23:
                    return "End";
                case 0x21:
                    return "Page Up";
                case 0x22:
                    return "Page Down";
                case 0x25:
                    return "Left";
                case 0x26:
                    return "Up";
                case 0x27:
                    return "Right";
                case 0x28:
                    return "Down";
            }

            if (vk >= 0x70 && vk <= 0x87)
            {
                return "F" + (vk - 0x6F).ToString(CultureInfo.InvariantCulture);
            }

            switch (vk)
            {
                case 0x6A:
                    return "Num *";
                case 0x6B:
                    return "Num +";
                case 0x6C:
                    return "Num ,";
                case 0x6D:
                    return "Num -";
                case 0x6E:
                    return "Num .";
                case 0x6F:
                    return "Num /";
            }

            return null;
        }

        private static string LayoutCharacter(int vk)
        {
            try
            {
                byte[] state = new byte[256];
                StringBuilder buffer = new StringBuilder(8);
                IntPtr layout = GetKeyboardLayout(0);
                int count = ToUnicodeEx(
                    (uint)vk,
                    MapVirtualKey((uint)vk, 0),
                    state,
                    buffer,
                    buffer.Capacity,
                    0,
                    layout);
                if (count <= 0)
                {
                    return null;
                }

                string value = buffer.ToString();
                if (value.Length > count)
                {
                    value = value.Substring(0, count);
                }
                for (int i = 0; i < value.Length; i++)
                {
                    char c = value[i];
                    if (!char.IsControl(c) && !char.IsWhiteSpace(c))
                    {
                        return char.ToUpper(c, CultureInfo.CurrentCulture).ToString();
                    }
                }
            }
            catch
            {
                // Display falls back to the virtual-key name.
            }
            return null;
        }
    }
}
