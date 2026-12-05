using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Text;

namespace RobloxClicker
{
    /// <summary>
    /// Small INI-like settings file in the user's LocalApplicationData folder.
    /// Only the clicker's own bindings are stored; no game data.
    /// </summary>
    internal sealed class AppSettings
    {
        public ClickMode Mode = ClickMode.OnlyKey;
        public int ActionKey1 = KeyCatalog.DefaultActionVk;
        public int ActionKey2 = KeyCatalog.DefaultActionVk;
        public int ActionKey3 = KeyCatalog.DefaultActionVk;
        public int DelayMs = ClickerEngine.DefaultDelay;
        public uint LaunchModifiers = 0;
        public int LaunchKey = KeyCatalog.DefaultLaunchVk;

        public static string SettingsPath
        {
            get
            {
                string root = Environment.GetFolderPath(
                    Environment.SpecialFolder.LocalApplicationData);
                return Path.Combine(
                    Path.Combine(root, "RobloxClicker"), "settings.ini");
            }
        }

        public static AppSettings Load(out string warning)
        {
            warning = null;
            AppSettings settings = new AppSettings();
            string path = SettingsPath;
            if (!File.Exists(path))
            {
                return settings;
            }

            bool invalid = false;
            try
            {
                string[] lines = File.ReadAllLines(path, Encoding.UTF8);
                for (int i = 0; i < lines.Length; i++)
                {
                    string line = lines[i].Trim();
                    if (line.Length == 0
                        || line.StartsWith(";", StringComparison.Ordinal)
                        || line.StartsWith("#", StringComparison.Ordinal))
                    {
                        continue;
                    }

                    int equals = line.IndexOf('=');
                    if (equals <= 0)
                    {
                        invalid = true;
                        continue;
                    }

                    string name = line.Substring(0, equals).Trim();
                    string value = line.Substring(equals + 1).Trim();
                    int number;
                    uint unsigned;

                    if (name.Equals("mode", StringComparison.OrdinalIgnoreCase))
                    {
                        if (int.TryParse(value, NumberStyles.Integer,
                                CultureInfo.InvariantCulture, out number)
                            && (number == 0 || number == 1 || number == 2))
                        {
                            settings.Mode = number == 2
                                ? ClickMode.KeyAndBothMouseButtons
                                : number == 1
                                    ? ClickMode.KeyAndLeftButton
                                    : ClickMode.OnlyKey;
                        }
                        else
                        {
                            invalid = true;
                        }
                    }
                    else if (name.Equals("key1", StringComparison.OrdinalIgnoreCase))
                    {
                        if (!int.TryParse(value, NumberStyles.Integer,
                            CultureInfo.InvariantCulture, out number))
                        {
                            invalid = true;
                        }
                        else
                        {
                            settings.ActionKey1 = number;
                        }
                    }
                    else if (name.Equals("key2", StringComparison.OrdinalIgnoreCase))
                    {
                        if (!int.TryParse(value, NumberStyles.Integer,
                            CultureInfo.InvariantCulture, out number))
                        {
                            invalid = true;
                        }
                        else
                        {
                            settings.ActionKey2 = number;
                        }
                    }
                    else if (name.Equals("key3", StringComparison.OrdinalIgnoreCase))
                    {
                        if (!int.TryParse(value, NumberStyles.Integer,
                            CultureInfo.InvariantCulture, out number))
                        {
                            invalid = true;
                        }
                        else
                        {
                            settings.ActionKey3 = number;
                        }
                    }
                    else if (name.Equals("delay", StringComparison.OrdinalIgnoreCase))
                    {
                        if (!int.TryParse(value, NumberStyles.Integer,
                            CultureInfo.InvariantCulture, out number))
                        {
                            invalid = true;
                        }
                        else
                        {
                            settings.DelayMs = number;
                        }
                    }
                    else if (name.Equals("hotkeyModifiers", StringComparison.OrdinalIgnoreCase))
                    {
                        if (!uint.TryParse(value, NumberStyles.Integer,
                            CultureInfo.InvariantCulture, out unsigned))
                        {
                            invalid = true;
                        }
                        else
                        {
                            settings.LaunchModifiers = unsigned;
                        }
                    }
                    else if (name.Equals("hotkeyKey", StringComparison.OrdinalIgnoreCase))
                    {
                        if (!int.TryParse(value, NumberStyles.Integer,
                            CultureInfo.InvariantCulture, out number))
                        {
                            invalid = true;
                        }
                        else
                        {
                            settings.LaunchKey = number;
                        }
                    }
                    // version and unknown keys are ignored.
                }
            }
            catch (IOException)
            {
                warning = "Не удалось прочитать настройки; используются значения по умолчанию.";
                settings = new AppSettings();
                return settings;
            }
            catch (UnauthorizedAccessException)
            {
                warning = "Нет доступа к файлу настроек; используются значения по умолчанию.";
                settings = new AppSettings();
                return settings;
            }

            settings.Normalize(ref invalid);
            if (invalid)
            {
                warning = "Некоторые настройки были некорректны и заменены значениями по умолчанию.";
            }
            return settings;
        }

        public void Normalize(ref bool invalid)
        {
            if (Mode != ClickMode.OnlyKey
                && Mode != ClickMode.KeyAndLeftButton
                && Mode != ClickMode.KeyAndBothMouseButtons)
            {
                Mode = ClickMode.OnlyKey;
                invalid = true;
            }
            if (ActionKey1 == KeyCatalog.VkF7 || !KeyCatalog.IsSupportedActionKey(ActionKey1))
            {
                ActionKey1 = KeyCatalog.DefaultActionVk;
                invalid = true;
            }
            if (ActionKey2 == KeyCatalog.VkF7 || !KeyCatalog.IsSupportedActionKey(ActionKey2))
            {
                ActionKey2 = KeyCatalog.DefaultActionVk;
                invalid = true;
            }
            if (ActionKey3 == KeyCatalog.VkF7 || !KeyCatalog.IsSupportedActionKey(ActionKey3))
            {
                ActionKey3 = KeyCatalog.DefaultActionVk;
                invalid = true;
            }

            if (DelayMs < ClickerEngine.MinDelay)
            {
                DelayMs = ClickerEngine.MinDelay;
                invalid = true;
            }
            else if (DelayMs > ClickerEngine.MaxDelay)
            {
                DelayMs = ClickerEngine.MaxDelay;
                invalid = true;
            }

            uint allowed = LaunchModifiers & KeyCatalog.AllowedModifiers;
            if (allowed != LaunchModifiers)
            {
                invalid = true;
                LaunchModifiers = allowed;
            }
            if (LaunchKey == KeyCatalog.VkF7
                || !KeyCatalog.IsSupportedActionKey(LaunchKey))
            {
                LaunchKey = KeyCatalog.DefaultLaunchVk;
                LaunchModifiers = 0;
                invalid = true;
            }

            // A bare launch key must not steal an action key from the game.
            if (LaunchModifiers == 0
                && (LaunchKey == ActionKey1
                    || LaunchKey == ActionKey2
                    || LaunchKey == ActionKey3))
            {
                LaunchKey = KeyCatalog.DefaultLaunchVk;
                LaunchModifiers = 0;
                if (LaunchKey == ActionKey1
                    || LaunchKey == ActionKey2
                    || LaunchKey == ActionKey3)
                {
                    LaunchKey = KeyCatalog.DefaultLaunchVk;
                    LaunchModifiers = KeyCatalog.ModControl;
                }
                invalid = true;
            }
        }

        public string Save()
        {
            bool invalid = false;
            Normalize(ref invalid);

            List<string> lines = new List<string>();
            lines.Add("version=2");
            lines.Add("mode=" + ((int)Mode).ToString(CultureInfo.InvariantCulture));
            lines.Add("key1=" + ActionKey1.ToString(CultureInfo.InvariantCulture));
            lines.Add("key2=" + ActionKey2.ToString(CultureInfo.InvariantCulture));
            lines.Add("key3=" + ActionKey3.ToString(CultureInfo.InvariantCulture));
            lines.Add("delay=" + DelayMs.ToString(CultureInfo.InvariantCulture));
            lines.Add("hotkeyModifiers="
                + LaunchModifiers.ToString(CultureInfo.InvariantCulture));
            lines.Add("hotkeyKey=" + LaunchKey.ToString(CultureInfo.InvariantCulture));

            string path = SettingsPath;
            string directory = Path.GetDirectoryName(path);
            string temporary = path + ".tmp";
            try
            {
                if (!Directory.Exists(directory))
                {
                    Directory.CreateDirectory(directory);
                }
                File.WriteAllText(
                    temporary,
                    string.Join(Environment.NewLine, lines.ToArray()) + Environment.NewLine,
                    new UTF8Encoding(false));

                if (File.Exists(path))
                {
                    try
                    {
                        File.Replace(temporary, path, null);
                    }
                    catch (IOException)
                    {
                        File.Copy(temporary, path, true);
                        File.Delete(temporary);
                    }
                    catch (PlatformNotSupportedException)
                    {
                        File.Copy(temporary, path, true);
                        File.Delete(temporary);
                    }
                }
                else
                {
                    File.Move(temporary, path);
                }
                return null;
            }
            catch (Exception ex)
            {
                try
                {
                    if (File.Exists(temporary))
                    {
                        File.Delete(temporary);
                    }
                }
                catch
                {
                }
                return "Не удалось сохранить настройки: " + ex.Message;
            }
        }
    }
}
