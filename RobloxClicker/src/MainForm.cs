using System;
using System.Drawing;
using System.Globalization;
using System.Windows.Forms;

namespace RobloxClicker
{
    internal sealed class MainForm : Form
    {
        private const int LaunchHotkeyId = 0x2001;
        private const int EmergencyHotkeyId = 0x2002;
        private const int WM_HOTKEY = 0x0312;

        private enum CaptureTarget
        {
            None,
            Key1,
            Key2,
            Key3,
            Hotkey
        }

        private enum HintKind
        {
            Normal,
            Success,
            Warning,
            Error
        }

        private readonly ClickerEngine _engine = new ClickerEngine();
        private readonly Timer _saveTimer = new Timer();

        private AppSettings _settings;
        private string _loadWarning;
        private int _delayMs;
        private bool _suppressDelay;
        private bool _closing;
        private bool _launchHotkeyRegistered;
        private bool _f7Registered;
        private string _launchHotkeyProblem;
        private bool _delayError;

        private ModeCard _card1;
        private ModeCard _card2;
        private ModeCard _card3;
        private KeyField _field1;
        private KeyField _field2;
        private KeyField _field3;
        private KeyField _hotkeyField;
        private SettingsCard _settingsCard;
        private DelayInput _delayInput;
        private ActionButton _startButton;
        private StatusPill _statusPill;
        private Label _hintLabel;
        private Label _f7Label;

        private CaptureTarget _capture;
        private KeyField _capturingField;

        public MainForm()
        {
            _settings = AppSettings.Load(out _loadWarning);
            _delayMs = _settings.DelayMs;

            BuildUi();
            ApplySettingsToUi();
            _engine.SetDelay(_delayMs);
            _engine.Stopped += Engine_Stopped;

            _saveTimer.Interval = 600;
            _saveTimer.Tick += delegate
            {
                _saveTimer.Stop();
                TrySaveSettings();
            };

            InputLanguageChanged += delegate { RefreshKeyDisplays(); };
        }

        private void RefreshKeyDisplays()
        {
            if (_capture != CaptureTarget.None)
            {
                return;
            }
            _field1.Text = KeyCatalog.DescribeAction(_settings.ActionKey1);
            _field2.Text = KeyCatalog.DescribeAction(_settings.ActionKey2);
            _field3.Text = KeyCatalog.DescribeAction(_settings.ActionKey3);
            _hotkeyField.Text = KeyCatalog.DescribeHotkey(
                _settings.LaunchModifiers, _settings.LaunchKey);
            UpdateHotkeyHelper();
        }

        private void BuildUi()
        {
            SuspendLayout();

            Text = "Roblox Clicker";
            ClientSize = new Size(824, 584);
            FormBorderStyle = FormBorderStyle.FixedSingle;
            MaximizeBox = false;
            StartPosition = FormStartPosition.CenterScreen;
            AutoScaleMode = AutoScaleMode.Dpi;
            AutoScaleDimensions = new SizeF(96F, 96F);
            Font = Theme.BaseFont;
            BackColor = Theme.Window;
            DoubleBuffered = true;
            AccessibleName = "Roblox Clicker";

            try
            {
                Icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath);
            }
            catch
            {
            }

            _statusPill = new StatusPill();
            _statusPill.Name = "statusPill";
            _statusPill.AccessibleName = "Состояние";
            _statusPill.Text = "STOPPED";
            _statusPill.Running = false;
            _statusPill.TabStop = false;
            _statusPill.Location = new Point(696, 26);
            _statusPill.Size = new Size(104, 28);
            Controls.Add(_statusPill);

            _card1 = new ModeCard();
            _card1.Name = "modeCard1";
            _card1.AccessibleName = "Режим 1: только клавиша";
            _card1.Title = "Только клавиша";
            _card1.Description = "Повторяет короткое нажатие выбранной клавиши.";
            _card1.ShowsMouseChip = false;
            _card1.TabStop = false;
            _card1.Location = new Point(24, 88);
            _card1.Size = new Size(248, 166);
            _card1.SelectRequested += delegate { SelectMode(ClickMode.OnlyKey); };
            Controls.Add(_card1);

            _field1 = new KeyField();
            _field1.Name = "modeKey1";
            _field1.AccessibleName = "Клавиша режима 1";
            _field1.TabStop = true;
            _field1.Location = new Point(18, 98);
            _field1.Size = new Size(212, 44);
            _field1.CaptureRequested += delegate
            {
                BeginCapture(_field1, CaptureTarget.Key1);
            };
            _field1.KeyPressed += FieldKeyPressed;
            _field1.CaptureCancelled += delegate { CancelCapture(); };
            _card1.Controls.Add(_field1);
            _card1.Field = _field1;

            _card2 = new ModeCard();
            _card2.Name = "modeCard2";
            _card2.AccessibleName = "Режим 2: клавиша и левая кнопка мыши";
            _card2.Title = "Клавиша + ЛКМ";
            _card2.Description = "Клавиша и левая кнопка мыши нажимаются одновременно.";
            _card2.ShowsMouseChip = true;
            _card2.TabStop = false;
            _card2.Location = new Point(288, 88);
            _card2.Size = new Size(248, 166);
            _card2.SelectRequested += delegate { SelectMode(ClickMode.KeyAndLeftButton); };
            Controls.Add(_card2);

            _field2 = new KeyField();
            _field2.Name = "modeKey2";
            _field2.AccessibleName = "Клавиша режима 2";
            _field2.TabStop = true;
            _field2.Location = new Point(18, 98);
            _field2.Size = new Size(148, 44);
            _field2.CaptureRequested += delegate
            {
                BeginCapture(_field2, CaptureTarget.Key2);
            };
            _field2.KeyPressed += FieldKeyPressed;
            _field2.CaptureCancelled += delegate { CancelCapture(); };
            _card2.Controls.Add(_field2);
            _card2.Field = _field2;

            _card3 = new ModeCard();
            _card3.Name = "modeCard3";
            _card3.AccessibleName = "Режим 3: клавиша, левая и правая кнопки мыши";
            _card3.Title = "Клавиша + ЛКМ + ПКМ";
            _card3.Description = "Клавиша и обе кнопки мыши нажимаются одновременно.";
            _card3.ShowsMouseChip = true;
            _card3.ShowsRightMouseChip = true;
            _card3.TabStop = false;
            _card3.Location = new Point(552, 88);
            _card3.Size = new Size(248, 166);
            _card3.SelectRequested += delegate { SelectMode(ClickMode.KeyAndBothMouseButtons); };
            Controls.Add(_card3);

            _field3 = new KeyField();
            _field3.Name = "modeKey3";
            _field3.AccessibleName = "Клавиша режима 3";
            _field3.TabStop = true;
            _field3.Location = new Point(18, 98);
            _field3.Size = new Size(104, 44);
            _field3.CaptureRequested += delegate
            {
                BeginCapture(_field3, CaptureTarget.Key3);
            };
            _field3.KeyPressed += FieldKeyPressed;
            _field3.CaptureCancelled += delegate { CancelCapture(); };
            _card3.Controls.Add(_field3);
            _card3.Field = _field3;

            _settingsCard = new SettingsCard();
            _settingsCard.Name = "settingsCard";
            _settingsCard.AccessibleName = "Настройки";
            _settingsCard.TabStop = false;
            _settingsCard.Location = new Point(156, 270);
            _settingsCard.Size = new Size(512, 160);
            Controls.Add(_settingsCard);

            _delayInput = new DelayInput();
            _delayInput.Name = "delayInput";
            _delayInput.AccessibleName = "Поле задержки";
            _delayInput.TabStop = false;
            _delayInput.Location = new Point(18, 70);
            _delayInput.Size = new Size(200, 44);
            _delayInput.Box.Name = "delayBox";
            _delayInput.Box.AccessibleName = "Задержка в миллисекундах";
            _delayInput.Box.TextChanged += DelayTextChanged;
            _delayInput.Box.KeyPress += DelayKeyPress;
            _delayInput.Box.Leave += delegate { NormalizeDelay(true); };
            _settingsCard.Controls.Add(_delayInput);

            _hotkeyField = new KeyField();
            _hotkeyField.Name = "hotkeyField";
            _hotkeyField.AccessibleName = "Горячая клавиша запуска и остановки";
            _hotkeyField.HotkeyStyle = true;
            _hotkeyField.TabStop = true;
            _hotkeyField.Location = new Point(270, 70);
            _hotkeyField.Size = new Size(224, 44);
            _hotkeyField.CaptureRequested += delegate
            {
                BeginCapture(_hotkeyField, CaptureTarget.Hotkey);
            };
            _hotkeyField.KeyPressed += FieldKeyPressed;
            _hotkeyField.CaptureCancelled += delegate { CancelCapture(); };
            _settingsCard.Controls.Add(_hotkeyField);

            _startButton = new ActionButton();
            _startButton.Name = "startButton";
            _startButton.AccessibleName = "Старт или стоп";
            _startButton.Text = "START";
            _startButton.TabStop = true;
            _startButton.Location = new Point(156, 484);
            _startButton.Size = new Size(512, 52);
            _startButton.Action += delegate { ToggleClicker(true); };
            Controls.Add(_startButton);

            _hintLabel = new Label();
            _hintLabel.Name = "hintLabel";
            _hintLabel.AccessibleName = "Подсказка";
            _hintLabel.AutoSize = false;
            _hintLabel.UseMnemonic = false;
            _hintLabel.TextAlign = ContentAlignment.MiddleLeft;
            _hintLabel.BackColor = Theme.Window;
            _hintLabel.ForeColor = Theme.Secondary;
            _hintLabel.Font = Theme.HintFont;
            _hintLabel.Location = new Point(156, 440);
            _hintLabel.Size = new Size(512, 32);
            Controls.Add(_hintLabel);

            _f7Label = new Label();
            _f7Label.Name = "f7Caption";
            _f7Label.AccessibleName = "Экстренная остановка";
            _f7Label.AutoSize = false;
            _f7Label.UseMnemonic = false;
            _f7Label.TextAlign = ContentAlignment.MiddleCenter;
            _f7Label.BackColor = Theme.Window;
            _f7Label.ForeColor = Theme.Secondary;
            _f7Label.Font = Theme.CaptionFont;
            _f7Label.Location = new Point(156, 546);
            _f7Label.Size = new Size(512, 18);
            Controls.Add(_f7Label);

            _card1.TabIndex = 0;
            _card2.TabIndex = 1;
            _card3.TabIndex = 2;
            _field1.TabIndex = 0;
            _field2.TabIndex = 0;
            _field3.TabIndex = 0;
            _settingsCard.TabIndex = 3;
            _delayInput.TabIndex = 0;
            _delayInput.Box.TabIndex = 0;
            _hotkeyField.TabIndex = 1;
            _startButton.TabIndex = 4;

            ResumeLayout(false);
            PerformLayout();
        }

        private void ApplySettingsToUi()
        {
            _suppressDelay = true;
            _delayInput.Box.Text = _settings.DelayMs.ToString(CultureInfo.InvariantCulture);
            _suppressDelay = false;

            _field1.Text = KeyCatalog.DescribeAction(_settings.ActionKey1);
            _field2.Text = KeyCatalog.DescribeAction(_settings.ActionKey2);
            _field3.Text = KeyCatalog.DescribeAction(_settings.ActionKey3);
            _hotkeyField.Text = KeyCatalog.DescribeHotkey(
                _settings.LaunchModifiers, _settings.LaunchKey);

            _card1.Selected = _settings.Mode == ClickMode.OnlyKey;
            _card2.Selected = _settings.Mode == ClickMode.KeyAndLeftButton;
            _card3.Selected = _settings.Mode == ClickMode.KeyAndBothMouseButtons;
            _card1.Invalidate();
            _card2.Invalidate();
            _card3.Invalidate();

            _statusPill.Running = false;
            _statusPill.Text = "STOPPED";
            _startButton.StopMode = false;
            _startButton.Text = "START";
            _delayInput.Error = false;
            UpdateHotkeyHelper();
            UpdateF7Caption();
            UpdateRunningUi();
            SetHint("Кликер работает только при активном окне Roblox.", HintKind.Normal);
        }

        protected override void OnHandleCreated(EventArgs e)
        {
            base.OnHandleCreated(e);
            int dark = 1;
            if (Native.DwmSetWindowAttribute(Handle, 20, ref dark, sizeof(int)) != 0)
            {
                Native.DwmSetWindowAttribute(Handle, 19, ref dark, sizeof(int));
            }
        }

        protected override void OnLoad(EventArgs e)
        {
            base.OnLoad(e);
            RegisterHotkeys();
            SetStartupHint();
            UpdateRunningUi();
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            base.OnPaint(e);
            Graphics graphics = e.Graphics;
            graphics.SmoothingMode = System.Drawing.Drawing2D.SmoothingMode.AntiAlias;

            Theme.DrawText(
                graphics,
                "Roblox Clicker",
                Theme.TitleFont,
                Theme.Text,
                new Rectangle(
                    Theme.S(this, 24), Theme.S(this, 10),
                    Theme.S(this, 500), Theme.S(this, 40)),
                TextFormatFlags.SingleLine);

            Theme.DrawText(
                graphics,
                "Auto Input Tool",
                Theme.SubtitleFont,
                Theme.Secondary,
                new Rectangle(
                    Theme.S(this, 25), Theme.S(this, 48),
                    Theme.S(this, 360), Theme.S(this, 18)),
                TextFormatFlags.SingleLine);

            using (Pen divider = new Pen(Theme.Divider, 1))
            {
                graphics.DrawLine(
                    divider,
                    Theme.S(this, 24),
                    Theme.S(this, 80),
                    Theme.S(this, 800),
                    Theme.S(this, 80));
            }
        }

        protected override void WndProc(ref Message m)
        {
            if (m.Msg == WM_HOTKEY)
            {
                int id = m.WParam.ToInt32();
                if (id == LaunchHotkeyId)
                {
                    if (_capture == CaptureTarget.None)
                    {
                        ToggleClicker(false);
                    }
                    return;
                }
                if (id == EmergencyHotkeyId)
                {
                    if (_capture != CaptureTarget.None)
                    {
                        SetHint(
                            "F7 зарезервирована для экстренной остановки.",
                            HintKind.Error);
                    }
                    else if (_engine.IsRunning)
                    {
                        StopClicker("Экстренная остановка (F7).");
                    }
                    return;
                }
            }
            base.WndProc(ref m);
        }

        protected override bool ProcessCmdKey(ref Message msg, Keys keyData)
        {
            if (_capture != CaptureTarget.None)
            {
                HandleCapturedKey(keyData);
                return true;
            }
            return base.ProcessCmdKey(ref msg, keyData);
        }

        protected override void OnActivated(EventArgs e)
        {
            base.OnActivated(e);
            if (!_closing && _engine.IsRunning)
            {
                StopClicker("Фокус окна Roblox потерян — кликер остановлен.");
            }
        }

        protected override void OnDeactivate(EventArgs e)
        {
            base.OnDeactivate(e);
            if (_capture != CaptureTarget.None)
            {
                CancelCapture();
            }
        }

        protected override void OnFormClosing(FormClosingEventArgs e)
        {
            _closing = true;
            _saveTimer.Stop();
            if (_capture != CaptureTarget.None)
            {
                _capture = CaptureTarget.None;
                _capturingField = null;
            }
            NormalizeDelay(false);
            TrySaveSettings();
            _engine.Stop("Приложение закрывается.");
            UnregisterHotkeys();
            base.OnFormClosing(e);
        }

        protected override void OnFormClosed(FormClosedEventArgs e)
        {
            _engine.Stopped -= Engine_Stopped;
            _saveTimer.Dispose();
            base.OnFormClosed(e);
        }

        private void RegisterHotkeys()
        {
            _f7Registered = Native.RegisterHotKey(
                Handle, EmergencyHotkeyId, Native.MOD_NOREPEAT, (uint)KeyCatalog.VkF7);
            _launchHotkeyRegistered = TryRegisterLaunchHotkey(
                _settings.LaunchModifiers, _settings.LaunchKey);
            if (!_launchHotkeyRegistered)
            {
                _launchHotkeyProblem =
                    "Горячая клавиша " + KeyCatalog.DescribeHotkey(
                        _settings.LaunchModifiers, _settings.LaunchKey)
                    + " занята другой программой или не поддерживается.";
            }
            UpdateHotkeyHelper();
            UpdateF7Caption();
        }

        private bool TryRegisterLaunchHotkey(uint modifiers, int key)
        {
            if (_launchHotkeyRegistered)
            {
                Native.UnregisterHotKey(Handle, LaunchHotkeyId);
                _launchHotkeyRegistered = false;
            }
            if (Native.RegisterHotKey(
                Handle,
                LaunchHotkeyId,
                modifiers | Native.MOD_NOREPEAT,
                (uint)key))
            {
                _launchHotkeyRegistered = true;
                return true;
            }
            return false;
        }

        private bool RestoreSavedLaunchHotkey()
        {
            if (_launchHotkeyRegistered)
            {
                return true;
            }
            if (TryRegisterLaunchHotkey(_settings.LaunchModifiers, _settings.LaunchKey))
            {
                _launchHotkeyProblem = null;
                UpdateHotkeyHelper();
                return true;
            }
            _launchHotkeyProblem =
                "Горячая клавиша " + KeyCatalog.DescribeHotkey(
                    _settings.LaunchModifiers, _settings.LaunchKey)
                + " занята другой программой или не поддерживается.";
            UpdateHotkeyHelper();
            return false;
        }

        private void UnregisterHotkeys()
        {
            if (_launchHotkeyRegistered)
            {
                Native.UnregisterHotKey(Handle, LaunchHotkeyId);
                _launchHotkeyRegistered = false;
            }
            if (_f7Registered)
            {
                Native.UnregisterHotKey(Handle, EmergencyHotkeyId);
                _f7Registered = false;
            }
        }

        private void UpdateHotkeyHelper()
        {
            if (!string.IsNullOrEmpty(_launchHotkeyProblem))
            {
                _settingsCard.HotkeyHelper = "Клавиша занята или не поддерживается.";
                _settingsCard.HotkeyHelperColor = Theme.Error;
            }
            else if (KeyCatalog.IsBareLetter(
                _settings.LaunchModifiers, _settings.LaunchKey))
            {
                _settingsCard.HotkeyHelper =
                    "Буква без модификаторов: возможен конфликт с игрой.";
                _settingsCard.HotkeyHelperColor = Theme.Warning;
            }
            else
            {
                _settingsCard.HotkeyHelper = "Ctrl / Alt / Shift + клавиша";
                _settingsCard.HotkeyHelperColor = Theme.Secondary;
            }
        }

        private void UpdateF7Caption()
        {
            if (_f7Label == null)
            {
                return;
            }
            _f7Label.Text = _f7Registered
                ? "F7 — экстренная остановка"
                : "F7 недоступна — клавиша занята";
            _f7Label.ForeColor = _f7Registered ? Theme.Secondary : Theme.Error;
        }

        private void SetStartupHint()
        {
            if (!string.IsNullOrEmpty(_launchHotkeyProblem))
            {
                SetHint(_launchHotkeyProblem, HintKind.Error);
            }
            else if (!_f7Registered)
            {
                SetHint("F7 занята другой программой — экстренная остановка недоступна.", HintKind.Error);
            }
            else if (!string.IsNullOrEmpty(_loadWarning))
            {
                SetHint(_loadWarning, HintKind.Warning);
            }
            else if (KeyCatalog.IsBareLetter(
                _settings.LaunchModifiers, _settings.LaunchKey))
            {
                SetHint(
                    "Одиночная буква в горячей клавише может конфликтовать с управлением в игре.",
                    HintKind.Warning);
            }
            _loadWarning = null;
        }

        private void SelectMode(ClickMode mode)
        {
            if (_closing || _engine.IsRunning || _capture != CaptureTarget.None)
            {
                return;
            }
            _settings.Mode = mode;
            _card1.Selected = mode == ClickMode.OnlyKey;
            _card2.Selected = mode == ClickMode.KeyAndLeftButton;
            _card3.Selected = mode == ClickMode.KeyAndBothMouseButtons;
            _card1.Invalidate();
            _card2.Invalidate();
            _card3.Invalidate();
            TrySaveSettings();
        }

        private ClickMode SelectedMode
        {
            get { return _settings.Mode; }
        }

        private int SelectedActionKey
        {
            get
            {
                switch (_settings.Mode)
                {
                    case ClickMode.KeyAndLeftButton:
                        return _settings.ActionKey2;
                    case ClickMode.KeyAndBothMouseButtons:
                        return _settings.ActionKey3;
                    default:
                        return _settings.ActionKey1;
                }
            }
        }

        private void BeginCapture(KeyField field, CaptureTarget target)
        {
            if (_closing || _capture != CaptureTarget.None)
            {
                return;
            }
            if (_engine.IsRunning)
            {
                SetHint("Остановите кликер перед изменением клавиши.", HintKind.Warning);
                return;
            }

            if (target == CaptureTarget.Key1)
            {
                SelectMode(ClickMode.OnlyKey);
            }
            else if (target == CaptureTarget.Key2)
            {
                SelectMode(ClickMode.KeyAndLeftButton);
            }
            else if (target == CaptureTarget.Key3)
            {
                SelectMode(ClickMode.KeyAndBothMouseButtons);
            }

            if (_capture != CaptureTarget.None)
            {
                return;
            }

            _capture = target;
            _capturingField = field;

            if (_launchHotkeyRegistered)
            {
                Native.UnregisterHotKey(Handle, LaunchHotkeyId);
                _launchHotkeyRegistered = false;
            }

            field.Capturing = true;
            field.Text = target == CaptureTarget.Hotkey
                ? "Нажмите комбинацию"
                : "Нажмите любую клавишу";
            field.Focus();
            UpdateRunningUi();

            SetHint(
                target == CaptureTarget.Hotkey
                    ? "Нажмите клавишу или сочетание. Esc — отмена."
                    : "Нажмите любую клавишу на клавиатуре. Esc — отмена.",
                HintKind.Normal);
        }

        private void FieldKeyPressed(object sender, KeyEventArgs e)
        {
            if (_capture == CaptureTarget.None || !ReferenceEquals(sender, _capturingField))
            {
                return;
            }
            HandleCapturedKey(e.KeyData);
        }

        private void HandleCapturedKey(Keys keyData)
        {
            if (_capture == CaptureTarget.None)
            {
                return;
            }

            Keys key = keyData & Keys.KeyCode;
            if (key == Keys.Escape)
            {
                CancelCapture();
                return;
            }
            if (KeyCatalog.IsModifierKey(key))
            {
                return;
            }

            if (_capture == CaptureTarget.Hotkey)
            {
                uint modifiers;
                int vk;
                string error;
                if (!KeyCatalog.TryHotkey(keyData, out modifiers, out vk, out error))
                {
                    SetHint(error, HintKind.Error);
                    return;
                }
                if (modifiers == 0
                    && (vk == _settings.ActionKey1
                        || vk == _settings.ActionKey2
                        || vk == _settings.ActionKey3))
                {
                    SetHint(
                        "Эта клавиша уже назначена действию. Добавьте Ctrl/Alt/Shift или выберите другую.",
                        HintKind.Error);
                    return;
                }

                if (!Native.RegisterHotKey(
                    Handle,
                    LaunchHotkeyId,
                    modifiers | Native.MOD_NOREPEAT,
                    (uint)vk))
                {
                    _launchHotkeyRegistered = false;
                    SetHint(
                        "Комбинация занята другой программой или не поддерживается. Нажмите другую или Esc.",
                        HintKind.Error);
                    return;
                }

                _launchHotkeyRegistered = true;
                _launchHotkeyProblem = null;
                _settings.LaunchModifiers = modifiers;
                _settings.LaunchKey = vk;

                bool bareLetter = KeyCatalog.IsBareLetter(modifiers, vk);
                string description = KeyCatalog.DescribeHotkey(modifiers, vk);
                FinishCapture();
                _hotkeyField.Text = description;
                UpdateHotkeyHelper();
                TrySaveSettings();
                SetHint(
                    bareLetter
                        ? "Горячая клавиша " + description
                            + " назначена. Одиночная буква может конфликтовать с управлением в игре."
                        : "Горячая клавиша " + description + " назначена.",
                    bareLetter ? HintKind.Warning : HintKind.Success);
                return;
            }

            int actionKey;
            string actionError;
            if (!KeyCatalog.TryActionKey(keyData, out actionKey, out actionError))
            {
                SetHint(actionError, HintKind.Error);
                return;
            }
            if (_settings.LaunchModifiers == 0
                && _settings.LaunchKey == actionKey)
            {
                SetHint(
                    "Эта клавиша назначена для запуска/остановки. Сначала измените горячую клавишу.",
                    HintKind.Error);
                return;
            }

            if (_capture == CaptureTarget.Key1)
            {
                _settings.ActionKey1 = actionKey;
                _field1.Text = KeyCatalog.DescribeAction(actionKey);
            }
            else if (_capture == CaptureTarget.Key2)
            {
                _settings.ActionKey2 = actionKey;
                _field2.Text = KeyCatalog.DescribeAction(actionKey);
            }
            else
            {
                _settings.ActionKey3 = actionKey;
                _field3.Text = KeyCatalog.DescribeAction(actionKey);
            }

            FinishCapture();
            if (!RestoreSavedLaunchHotkey())
            {
                SetHint(
                    "Клавиша назначена, но горячую клавишу запуска не удалось зарегистрировать.",
                    HintKind.Error);
            }
            else
            {
                SetHint(
                    "Клавиша " + KeyCatalog.DescribeAction(actionKey) + " назначена.",
                    HintKind.Success);
            }
            TrySaveSettings();
        }

        private void FinishCapture()
        {
            if (_capturingField != null)
            {
                _capturingField.Capturing = false;
            }
            _capture = CaptureTarget.None;
            _capturingField = null;
            UpdateRunningUi();
        }

        private void CancelCapture()
        {
            if (_capture == CaptureTarget.None)
            {
                return;
            }

            KeyField field = _capturingField;
            CaptureTarget target = _capture;
            _capture = CaptureTarget.None;
            _capturingField = null;

            if (field != null)
            {
                field.Capturing = false;
                if (target == CaptureTarget.Key1)
                {
                    field.Text = KeyCatalog.DescribeAction(_settings.ActionKey1);
                }
                else if (target == CaptureTarget.Key2)
                {
                    field.Text = KeyCatalog.DescribeAction(_settings.ActionKey2);
                }
                else if (target == CaptureTarget.Key3)
                {
                    field.Text = KeyCatalog.DescribeAction(_settings.ActionKey3);
                }
                else
                {
                    field.Text = KeyCatalog.DescribeHotkey(
                        _settings.LaunchModifiers, _settings.LaunchKey);
                }
            }

            if (!RestoreSavedLaunchHotkey())
            {
                SetHint(
                    "Не удалось вернуть горячую клавишу запуска. Назначьте другую.",
                    HintKind.Error);
            }
            else
            {
                SetHint("Назначение отменено.", HintKind.Normal);
            }
            UpdateRunningUi();
        }

        private void DelayTextChanged(object sender, EventArgs e)
        {
            if (_suppressDelay)
            {
                return;
            }

            int value;
            string text = _delayInput.Box.Text.Trim();
            if (int.TryParse(
                    text,
                    NumberStyles.None,
                    CultureInfo.InvariantCulture,
                    out value)
                && value >= ClickerEngine.MinDelay
                && value <= ClickerEngine.MaxDelay)
            {
                _delayMs = value;
                _settings.DelayMs = value;
                _engine.SetDelay(value);
                _delayInput.Error = false;
                _delayError = false;
                if (_engine.IsRunning)
                {
                    SetHint(RunningHint(), HintKind.Normal);
                }
                else
                {
                    SetHint("Кликер работает только при активном окне Roblox.", HintKind.Normal);
                }
                _saveTimer.Stop();
                _saveTimer.Start();
            }
            else
            {
                _delayError = true;
                _delayInput.Error = true;
                SetHint("Введите целое число от 10 до 5000 мс.", HintKind.Error);
            }
        }

        private void DelayKeyPress(object sender, KeyPressEventArgs e)
        {
            if (!char.IsControl(e.KeyChar) && !char.IsDigit(e.KeyChar))
            {
                e.Handled = true;
            }
        }

        private void NormalizeDelay(bool updateText)
        {
            string text = _delayInput.Box.Text.Trim();
            int value;
            if (!int.TryParse(
                    text, NumberStyles.None, CultureInfo.InvariantCulture, out value))
            {
                value = _delayMs;
            }
            value = ClickerEngine.ClampDelay(value);
            _delayMs = value;
            _settings.DelayMs = value;
            _engine.SetDelay(value);
            _delayInput.Error = false;

            bool hadError = _delayError;
            _delayError = false;
            if (updateText)
            {
                string formatted = value.ToString(CultureInfo.InvariantCulture);
                if (_delayInput.Box.Text != formatted)
                {
                    _suppressDelay = true;
                    _delayInput.Box.Text = formatted;
                    _suppressDelay = false;
                }
            }

            if (updateText)
            {
                _saveTimer.Stop();
                if (TrySaveSettings() && hadError)
                {
                    SetHint(
                        _engine.IsRunning
                            ? RunningHint()
                            : "Кликер работает только при активном окне Roblox.",
                        HintKind.Normal);
                }
            }
        }

        private bool TrySaveSettings()
        {
            _settings.DelayMs = _delayMs;
            string error = _settings.Save();
            if (!string.IsNullOrEmpty(error))
            {
                SetHint(error, HintKind.Error);
                return false;
            }
            return true;
        }

        private void ToggleClicker(bool fromButton)
        {
            if (_closing || _capture != CaptureTarget.None)
            {
                return;
            }
            if (_engine.IsRunning)
            {
                StopClicker("Остановлено.");
                return;
            }

            NormalizeDelay(true);

            int pid = RobloxWindow.GetForegroundRobloxPid();
            if (pid == 0)
            {
                if (!fromButton)
                {
                    SetHint(
                        "Окно Roblox не в фокусе. Переключитесь в Roblox и нажмите "
                        + KeyCatalog.DescribeHotkey(
                            _settings.LaunchModifiers, _settings.LaunchKey) + ".",
                        HintKind.Error);
                    return;
                }
                if (!RobloxWindow.TryActivateRoblox(out pid))
                {
                    SetHint(
                        "Не удалось активировать окно Roblox. Переключитесь в него вручную и нажмите горячую клавишу.",
                        HintKind.Error);
                    return;
                }
            }

            string error;
            if (!_engine.Start(
                SelectedMode, SelectedActionKey, _delayMs, pid, out error))
            {
                SetHint(error, HintKind.Error);
                return;
            }

            UpdateRunningUi();
            SetHint(RunningHint(), HintKind.Normal);
        }

        private void StopClicker(string reason)
        {
            if (!_engine.IsRunning)
            {
                UpdateRunningUi();
                return;
            }
            _engine.Stop(reason);
            UpdateRunningUi();
            SetHint(reason ?? "Кликер остановлен.", HintKind.Normal);
        }

        private string RunningHint()
        {
            string hotkey = _launchHotkeyRegistered
                ? KeyCatalog.DescribeHotkey(
                    _settings.LaunchModifiers, _settings.LaunchKey)
                : null;
            string stops;
            if (hotkey != null && _f7Registered)
            {
                stops = hotkey + ", F7 или STOP";
            }
            else if (hotkey != null)
            {
                stops = hotkey + " или STOP";
            }
            else if (_f7Registered)
            {
                stops = "F7 или STOP";
            }
            else
            {
                stops = "STOP";
            }
            return "Кликер работает. Остановка — " + stops + ".";
        }

        private void Engine_Stopped(string reason)
        {
            if (_closing || IsDisposed)
            {
                return;
            }
            try
            {
                if (InvokeRequired)
                {
                    BeginInvoke(new Action<string>(Engine_Stopped), reason);
                    return;
                }
            }
            catch (InvalidOperationException)
            {
                return;
            }

            UpdateRunningUi();
            if (string.IsNullOrEmpty(reason))
            {
                SetHint("Кликер остановлен.", HintKind.Normal);
            }
            else
            {
                HintKind kind = reason.IndexOf("Ошибка", StringComparison.OrdinalIgnoreCase) >= 0
                    ? HintKind.Error
                    : reason.IndexOf("фокус", StringComparison.OrdinalIgnoreCase) >= 0
                        ? HintKind.Warning
                        : HintKind.Normal;
                SetHint(reason, kind);
            }
        }

        private void UpdateRunningUi()
        {
            bool running = _engine.IsRunning;
            bool capturing = _capture != CaptureTarget.None;

            _statusPill.Running = running;
            _statusPill.Text = running ? "RUNNING" : "STOPPED";

            _startButton.StopMode = running;
            _startButton.Text = running ? "STOP" : "START";
            _startButton.Enabled = !capturing && !_closing;

            _card1.Interactive = !running && !capturing;
            _card2.Interactive = !running && !capturing;
            _card3.Interactive = !running && !capturing;

            _field1.Enabled = !running && (!capturing || _capturingField == _field1);
            _field2.Enabled = !running && (!capturing || _capturingField == _field2);
            _field3.Enabled = !running && (!capturing || _capturingField == _field3);
            _hotkeyField.Enabled = !running && (!capturing || _capturingField == _hotkeyField);
            _delayInput.Enabled = !capturing && !_closing;

            _card1.Invalidate();
            _card2.Invalidate();
            _card3.Invalidate();
        }

        private void SetHint(string text, HintKind kind)
        {
            if (_hintLabel == null)
            {
                return;
            }

            Color color;
            switch (kind)
            {
                case HintKind.Success:
                    color = Theme.Success;
                    break;
                case HintKind.Warning:
                    color = Theme.Warning;
                    break;
                case HintKind.Error:
                    color = Theme.Error;
                    break;
                default:
                    color = Theme.Secondary;
                    break;
            }
            _hintLabel.ForeColor = color;
            _hintLabel.Text = text ?? string.Empty;
        }
    }
}
