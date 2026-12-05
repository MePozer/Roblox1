using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Windows.Forms;

namespace RobloxClicker
{
    internal sealed class ModeCard : Control
    {
        public string Title;
        public string Description;
        public bool ShowsMouseChip;
        public bool ShowsRightMouseChip;
        public KeyField Field;

        private bool _selected;
        private bool _interactive = true;

        public event EventHandler SelectRequested;

        public ModeCard()
        {
            SetStyle(
                ControlStyles.UserPaint
                | ControlStyles.AllPaintingInWmPaint
                | ControlStyles.OptimizedDoubleBuffer
                | ControlStyles.ResizeRedraw,
                true);
            BackColor = Theme.Window;
            Cursor = Cursors.Hand;
            AccessibleRole = AccessibleRole.Grouping;
        }

        public bool Selected
        {
            get { return _selected; }
            set
            {
                if (_selected != value)
                {
                    _selected = value;
                    Invalidate();
                }
            }
        }

        public bool Interactive
        {
            get { return _interactive; }
            set
            {
                if (_interactive != value)
                {
                    _interactive = value;
                    Cursor = value ? Cursors.Hand : Cursors.Default;
                    Invalidate();
                }
            }
        }

        protected override void OnPaintBackground(PaintEventArgs e)
        {
            e.Graphics.Clear(BackColor);
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            Graphics graphics = e.Graphics;
            graphics.SmoothingMode = SmoothingMode.AntiAlias;

            Rectangle bounds = new Rectangle(0, 0, Width - 1, Height - 1);
            int radius = Theme.S(this, 10);
            Theme.FillRounded(graphics, bounds, radius, Theme.Card);
            Theme.DrawBorder(
                graphics,
                bounds,
                radius,
                _selected ? Theme.AccentBorder : Theme.Border,
                _selected ? 2 : 1);

            int dotSize = Theme.S(this, 10);
            Rectangle dot = new Rectangle(
                Theme.S(this, 18),
                Theme.S(this, 18),
                dotSize,
                dotSize);
            if (_selected)
            {
                using (SolidBrush brush = new SolidBrush(Theme.Accent))
                {
                    graphics.FillEllipse(brush, dot);
                }
            }
            else
            {
                using (Pen pen = new Pen(Theme.BorderStrong, Theme.S(this, 1)))
                {
                    graphics.DrawEllipse(pen, dot);
                }
            }

            Color titleColor = _interactive ? Theme.Text : Theme.Muted;
            Color descriptionColor = _interactive ? Theme.Secondary : Theme.Muted;

            Rectangle titleRect = new Rectangle(
                Theme.S(this, 38),
                Theme.S(this, 13),
                Width - Theme.S(this, 52),
                Theme.S(this, 24));
            Theme.DrawText(
                graphics,
                Title,
                Theme.CardTitleFont,
                titleColor,
                titleRect,
                TextFormatFlags.SingleLine | TextFormatFlags.EndEllipsis);

            Rectangle descriptionRect = new Rectangle(
                Theme.S(this, 18),
                Theme.S(this, 42),
                Width - Theme.S(this, 36),
                Theme.S(this, 44));
            Theme.DrawText(
                graphics,
                Description,
                Theme.CardDescFont,
                descriptionColor,
                descriptionRect,
                TextFormatFlags.WordBreak);

            if ((ShowsMouseChip || ShowsRightMouseChip) && Field != null)
            {
                Rectangle field = Field.Bounds;
                int gap = Theme.S(this, 4);
                int chipX = field.Right + Theme.S(this, 8);
                int chipWidth = Width - chipX - Theme.S(this, 18);
                int chipHeight = Theme.S(this, 28);
                int chipY = field.Top + (field.Height - chipHeight) / 2;
                bool two = ShowsMouseChip && ShowsRightMouseChip;
                if (two)
                {
                    chipWidth = (chipWidth - gap) / 2;
                }

                if (ShowsMouseChip)
                {
                    Rectangle chip = new Rectangle(chipX, chipY, chipWidth, chipHeight);
                    DrawChip(graphics, chip, two ? "ЛКМ" : "+ ЛКМ");
                    chipX += chipWidth + gap;
                }
                if (ShowsRightMouseChip)
                {
                    Rectangle chip = new Rectangle(chipX, chipY, chipWidth, chipHeight);
                    DrawChip(graphics, chip, two ? "ПКМ" : "+ ПКМ");
                }
            }
        }

        private void DrawChip(Graphics graphics, Rectangle chip, string text)
        {
            Theme.FillRounded(graphics, chip, Theme.S(this, 7), Theme.Inner);
            Theme.DrawBorder(graphics, chip, Theme.S(this, 7), Theme.Border, 1);
            Theme.DrawText(
                graphics,
                text,
                Theme.LabelFont,
                _interactive ? Theme.Secondary : Theme.Muted,
                chip,
                TextFormatFlags.HorizontalCenter
                | TextFormatFlags.VerticalCenter
                | TextFormatFlags.SingleLine);
        }

        protected override void OnMouseDown(MouseEventArgs e)
        {
            base.OnMouseDown(e);
            if (_interactive && SelectRequested != null)
            {
                SelectRequested(this, EventArgs.Empty);
            }
        }

        protected override void WndProc(ref Message m)
        {
            if (m.Msg == 0x00F5) // BM_CLICK, used by accessibility/automation
            {
                if (_interactive && SelectRequested != null)
                {
                    SelectRequested(this, EventArgs.Empty);
                }
                return;
            }
            base.WndProc(ref m);
        }
    }

    internal sealed class SettingsCard : Control
    {
        private string _hotkeyHelper = "Ctrl / Alt / Shift + клавиша";
        private Color _hotkeyHelperColor = Theme.Secondary;

        public SettingsCard()
        {
            SetStyle(
                ControlStyles.UserPaint
                | ControlStyles.AllPaintingInWmPaint
                | ControlStyles.OptimizedDoubleBuffer
                | ControlStyles.ResizeRedraw,
                true);
            BackColor = Theme.Window;
            AccessibleRole = AccessibleRole.Grouping;
        }

        public string HotkeyHelper
        {
            get { return _hotkeyHelper; }
            set
            {
                _hotkeyHelper = value;
                Invalidate();
            }
        }

        public Color HotkeyHelperColor
        {
            get { return _hotkeyHelperColor; }
            set
            {
                _hotkeyHelperColor = value;
                Invalidate();
            }
        }

        protected override void OnPaintBackground(PaintEventArgs e)
        {
            e.Graphics.Clear(BackColor);
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            Graphics graphics = e.Graphics;
            graphics.SmoothingMode = SmoothingMode.AntiAlias;

            Rectangle bounds = new Rectangle(0, 0, Width - 1, Height - 1);
            int radius = Theme.S(this, 10);
            Theme.FillRounded(graphics, bounds, radius, Theme.Card);
            Theme.DrawBorder(graphics, bounds, radius, Theme.Border, 1);

            Theme.DrawText(
                graphics,
                "Настройки",
                Theme.SettingsTitleFont,
                Theme.Text,
                new Rectangle(
                    Theme.S(this, 18), Theme.S(this, 13),
                    Width - Theme.S(this, 36), Theme.S(this, 22)),
                TextFormatFlags.SingleLine);

            Theme.DrawText(
                graphics,
                "Задержка, мс",
                Theme.LabelFont,
                Theme.Secondary,
                new Rectangle(
                    Theme.S(this, 18), Theme.S(this, 48),
                    Theme.S(this, 200), Theme.S(this, 18)),
                TextFormatFlags.SingleLine);

            Theme.DrawText(
                graphics,
                "Горячая клавиша",
                Theme.LabelFont,
                Theme.Secondary,
                new Rectangle(
                    Theme.S(this, 270), Theme.S(this, 48),
                    Theme.S(this, 224), Theme.S(this, 18)),
                TextFormatFlags.SingleLine);

            using (Pen divider = new Pen(Theme.Divider, 1))
            {
                graphics.DrawLine(
                    divider,
                    Theme.S(this, 254),
                    Theme.S(this, 46),
                    Theme.S(this, 254),
                    Theme.S(this, 146));
            }

            Theme.DrawText(
                graphics,
                "10–5000 мс",
                Theme.HelperFont,
                Theme.Secondary,
                new Rectangle(
                    Theme.S(this, 18), Theme.S(this, 122),
                    Theme.S(this, 200), Theme.S(this, 30)),
                TextFormatFlags.WordBreak);

            Theme.DrawText(
                graphics,
                _hotkeyHelper,
                Theme.HelperFont,
                _hotkeyHelperColor,
                new Rectangle(
                    Theme.S(this, 270), Theme.S(this, 122),
                    Theme.S(this, 224), Theme.S(this, 30)),
                TextFormatFlags.WordBreak);
        }
    }

    internal sealed class KeyField : Control
    {
        private bool _capturing;
        private bool _hotkeyStyle;
        private bool _hover;

        public event EventHandler CaptureRequested;
        public event EventHandler CaptureCancelled;
        public event EventHandler<KeyEventArgs> KeyPressed;

        public KeyField()
        {
            SetStyle(
                ControlStyles.UserPaint
                | ControlStyles.AllPaintingInWmPaint
                | ControlStyles.OptimizedDoubleBuffer
                | ControlStyles.ResizeRedraw
                | ControlStyles.Selectable,
                true);
            TabStop = true;
            Cursor = Cursors.Hand;
            BackColor = Theme.Card;
            AccessibleRole = AccessibleRole.PushButton;
        }

        public bool Capturing
        {
            get { return _capturing; }
            set
            {
                if (_capturing != value)
                {
                    _capturing = value;
                    Invalidate();
                }
            }
        }

        public bool HotkeyStyle
        {
            get { return _hotkeyStyle; }
            set
            {
                _hotkeyStyle = value;
                Invalidate();
            }
        }

        protected override bool IsInputKey(Keys keyData)
        {
            if (_capturing)
            {
                return true;
            }
            if ((keyData & Keys.KeyCode) == Keys.Enter
                || (keyData & Keys.KeyCode) == Keys.Space)
            {
                return true;
            }
            return base.IsInputKey(keyData);
        }

        protected override void OnMouseDown(MouseEventArgs e)
        {
            base.OnMouseDown(e);
            if (!Enabled)
            {
                return;
            }
            Focus();
            if (!_capturing && CaptureRequested != null)
            {
                CaptureRequested(this, EventArgs.Empty);
            }
        }

        protected override void OnMouseEnter(EventArgs e)
        {
            base.OnMouseEnter(e);
            _hover = true;
            Invalidate();
        }

        protected override void OnMouseLeave(EventArgs e)
        {
            base.OnMouseLeave(e);
            _hover = false;
            Invalidate();
        }

        protected override void OnKeyDown(KeyEventArgs e)
        {
            if (_capturing)
            {
                e.Handled = true;
                e.SuppressKeyPress = true;
                if (KeyPressed != null)
                {
                    KeyPressed(this, e);
                }
                return;
            }
            if (e.KeyCode == Keys.Enter || e.KeyCode == Keys.Space)
            {
                e.Handled = true;
                e.SuppressKeyPress = true;
                if (CaptureRequested != null)
                {
                    CaptureRequested(this, EventArgs.Empty);
                }
                return;
            }
            base.OnKeyDown(e);
        }

        protected override void OnLeave(EventArgs e)
        {
            base.OnLeave(e);
            if (_capturing && CaptureCancelled != null)
            {
                CaptureCancelled(this, EventArgs.Empty);
            }
        }

        protected override void WndProc(ref Message m)
        {
            if (m.Msg == 0x00F5) // BM_CLICK, used by accessibility/automation
            {
                if (Enabled && !_capturing && CaptureRequested != null)
                {
                    Focus();
                    CaptureRequested(this, EventArgs.Empty);
                }
                return;
            }
            base.WndProc(ref m);
        }

        protected override void OnEnabledChanged(EventArgs e)
        {
            base.OnEnabledChanged(e);
            Invalidate();
        }

        protected override void OnTextChanged(EventArgs e)
        {
            base.OnTextChanged(e);
            Invalidate();
        }

        protected override void OnPaintBackground(PaintEventArgs e)
        {
            e.Graphics.Clear(BackColor);
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            Graphics graphics = e.Graphics;
            graphics.SmoothingMode = SmoothingMode.AntiAlias;

            Rectangle bounds = new Rectangle(0, 0, Width - 1, Height - 1);
            int radius = Theme.S(this, 8);
            Color fill = !Enabled
                ? Theme.InnerDisabled
                : _capturing
                    ? Theme.Inner
                    : _hover ? Theme.InnerHover : Theme.Inner;
            Color border = !Enabled
                ? Theme.Border
                : _capturing
                    ? Theme.AccentBorder
                    : Focused ? Theme.Accent : _hover ? Theme.BorderStrong : Theme.Border;
            Color textColor = !Enabled
                ? Theme.Muted
                : _capturing ? Theme.Accent : Theme.Text;

            Theme.FillRounded(graphics, bounds, radius, fill);
            Theme.DrawBorder(graphics, bounds, radius, border, _capturing ? 2 : 1);

            Font font = ChooseFont();
            Rectangle textRect = new Rectangle(
                Theme.S(this, 10), 0, Width - Theme.S(this, 20), Height);
            Theme.DrawText(
                graphics,
                Text,
                font,
                textColor,
                textRect,
                TextFormatFlags.HorizontalCenter
                | TextFormatFlags.VerticalCenter
                | TextFormatFlags.SingleLine);
        }

        private Font ChooseFont()
        {
            Font[] fonts = _hotkeyStyle ? Theme.FieldMediumFonts : Theme.FieldLargeFonts;
            int maxWidth = Math.Max(1, Width - Theme.S(this, 20));
            for (int i = 0; i < fonts.Length; i++)
            {
                if (Theme.MeasureTextWidth(Text, fonts[i]) <= maxWidth)
                {
                    return fonts[i];
                }
            }
            return fonts[fonts.Length - 1];
        }
    }

    internal sealed class ActionButton : Control
    {
        private bool _hover;
        private bool _pressed;
        private bool _stopMode;
        private bool _keyDown;

        public event EventHandler Action;

        public ActionButton()
        {
            SetStyle(
                ControlStyles.UserPaint
                | ControlStyles.AllPaintingInWmPaint
                | ControlStyles.OptimizedDoubleBuffer
                | ControlStyles.ResizeRedraw
                | ControlStyles.Selectable,
                true);
            TabStop = true;
            Cursor = Cursors.Hand;
            BackColor = Theme.Window;
            AccessibleRole = AccessibleRole.PushButton;
        }

        public bool StopMode
        {
            get { return _stopMode; }
            set
            {
                if (_stopMode != value)
                {
                    _stopMode = value;
                    Invalidate();
                }
            }
        }

        protected override bool IsInputKey(Keys keyData)
        {
            Keys key = keyData & Keys.KeyCode;
            if (key == Keys.Enter || key == Keys.Space)
            {
                return true;
            }
            return base.IsInputKey(keyData);
        }

        protected override void OnMouseEnter(EventArgs e)
        {
            base.OnMouseEnter(e);
            _hover = true;
            Invalidate();
        }

        protected override void OnMouseLeave(EventArgs e)
        {
            base.OnMouseLeave(e);
            _hover = false;
            Invalidate();
        }

        protected override void OnMouseDown(MouseEventArgs e)
        {
            base.OnMouseDown(e);
            if (!Enabled)
            {
                return;
            }
            Focus();
            _pressed = true;
            Capture = true;
            Invalidate();
        }

        protected override void OnMouseUp(MouseEventArgs e)
        {
            base.OnMouseUp(e);
            bool pressed = _pressed;
            _pressed = false;
            Capture = false;
            Invalidate();
            if (pressed && ClientRectangle.Contains(e.Location) && Action != null)
            {
                Action(this, EventArgs.Empty);
            }
        }

        protected override void OnMouseCaptureChanged(EventArgs e)
        {
            base.OnMouseCaptureChanged(e);
            if (!Capture)
            {
                _pressed = false;
                Invalidate();
            }
        }

        protected override void OnKeyDown(KeyEventArgs e)
        {
            if ((e.KeyCode == Keys.Enter || e.KeyCode == Keys.Space) && !_keyDown)
            {
                _keyDown = true;
                e.Handled = true;
                e.SuppressKeyPress = true;
                if (Action != null)
                {
                    Action(this, EventArgs.Empty);
                }
                return;
            }
            base.OnKeyDown(e);
        }

        protected override void OnKeyUp(KeyEventArgs e)
        {
            if (e.KeyCode == Keys.Enter || e.KeyCode == Keys.Space)
            {
                _keyDown = false;
            }
            base.OnKeyUp(e);
        }

        protected override void OnTextChanged(EventArgs e)
        {
            base.OnTextChanged(e);
            Invalidate();
        }

        protected override void OnLeave(EventArgs e)
        {
            _keyDown = false;
            base.OnLeave(e);
        }

        protected override void WndProc(ref Message m)
        {
            if (m.Msg == 0x00F5) // BM_CLICK, used by accessibility/automation
            {
                if (Enabled && Action != null)
                {
                    Action(this, EventArgs.Empty);
                }
                return;
            }
            base.WndProc(ref m);
        }

        protected override void OnEnabledChanged(EventArgs e)
        {
            base.OnEnabledChanged(e);
            Invalidate();
        }

        protected override void OnPaintBackground(PaintEventArgs e)
        {
            e.Graphics.Clear(BackColor);
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            Graphics graphics = e.Graphics;
            graphics.SmoothingMode = SmoothingMode.AntiAlias;

            Rectangle bounds = new Rectangle(0, 0, Width - 1, Height - 1);
            int radius = Theme.S(this, 10);
            Color fill;
            Color border;
            Color textColor;
            if (!Enabled)
            {
                fill = Theme.ButtonDisabled;
                border = Theme.Border;
                textColor = Theme.Muted;
            }
            else if (_stopMode)
            {
                fill = _pressed
                    ? Theme.ButtonStop
                    : _hover ? Theme.ButtonStopHover : Theme.ButtonStop;
                border = Theme.ButtonStopBorder;
                textColor = Color.FromArgb(240, 228, 229);
            }
            else
            {
                fill = _pressed
                    ? Theme.ButtonStart
                    : _hover ? Theme.ButtonStartHover : Theme.ButtonStart;
                border = Focused ? Theme.Accent : Theme.ButtonStartBorder;
                textColor = Theme.Text;
            }

            Theme.FillRounded(graphics, bounds, radius, fill);
            Theme.DrawBorder(graphics, bounds, radius, border, Focused ? 2 : 1);
            Theme.DrawText(
                graphics,
                Text,
                Theme.ButtonFont,
                textColor,
                bounds,
                TextFormatFlags.HorizontalCenter
                | TextFormatFlags.VerticalCenter
                | TextFormatFlags.SingleLine);
        }
    }

    internal sealed class StatusPill : Control
    {
        private bool _running;

        public StatusPill()
        {
            SetStyle(
                ControlStyles.UserPaint
                | ControlStyles.AllPaintingInWmPaint
                | ControlStyles.OptimizedDoubleBuffer
                | ControlStyles.ResizeRedraw,
                true);
            BackColor = Theme.Window;
            AccessibleRole = AccessibleRole.StaticText;
        }

        public bool Running
        {
            get { return _running; }
            set
            {
                if (_running != value)
                {
                    _running = value;
                    Invalidate();
                }
            }
        }

        protected override void OnTextChanged(EventArgs e)
        {
            base.OnTextChanged(e);
            Invalidate();
        }

        protected override void OnPaintBackground(PaintEventArgs e)
        {
            e.Graphics.Clear(BackColor);
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            Graphics graphics = e.Graphics;
            graphics.SmoothingMode = SmoothingMode.AntiAlias;

            Rectangle bounds = new Rectangle(0, 0, Width - 1, Height - 1);
            int radius = Height / 2;
            Theme.FillRounded(
                graphics,
                bounds,
                radius,
                _running ? Theme.RunningBg : Theme.StoppedBg);
            Theme.DrawBorder(
                graphics,
                bounds,
                radius,
                _running ? Theme.RunningBorder : Theme.StoppedBorder,
                1);

            int dot = Theme.S(this, 6);
            int dotX = Theme.S(this, 13);
            int dotY = (Height - dot) / 2;
            using (SolidBrush brush = new SolidBrush(
                _running ? Theme.RunningDot : Theme.StoppedDot))
            {
                graphics.FillEllipse(brush, dotX, dotY, dot, dot);
            }

            Rectangle textRect = new Rectangle(
                Theme.S(this, 27), 0,
                Width - Theme.S(this, 35), Height);
            Theme.DrawText(
                graphics,
                Text,
                Theme.StatusFont,
                _running ? Theme.RunningDot : Theme.Secondary,
                textRect,
                TextFormatFlags.Left
                | TextFormatFlags.VerticalCenter
                | TextFormatFlags.SingleLine);
        }
    }

    internal sealed class DelayInput : Control
    {
        private bool _focused;
        private bool _error;

        public readonly TextBox Box;

        public DelayInput()
        {
            SetStyle(
                ControlStyles.UserPaint
                | ControlStyles.AllPaintingInWmPaint
                | ControlStyles.OptimizedDoubleBuffer
                | ControlStyles.ResizeRedraw,
                true);
            BackColor = Theme.Card;
            AccessibleRole = AccessibleRole.Grouping;

            Box = new TextBox();
            Box.Name = "delayBox";
            Box.BorderStyle = BorderStyle.None;
            Box.BackColor = Theme.Inner;
            Box.ForeColor = Theme.Text;
            Box.Font = Theme.FieldLargeFont;
            Box.TextAlign = HorizontalAlignment.Right;
            Box.ShortcutsEnabled = true;
            Box.Enter += delegate { _focused = true; Invalidate(); };
            Box.Leave += delegate { _focused = false; Invalidate(); };
            Controls.Add(Box);
        }

        public bool Error
        {
            get { return _error; }
            set
            {
                if (_error != value)
                {
                    _error = value;
                    Invalidate();
                }
            }
        }

        protected override void OnLayout(LayoutEventArgs e)
        {
            base.OnLayout(e);
            int padding = Theme.S(this, 12);
            int boxHeight = Math.Max(Theme.S(this, 24), Box.PreferredHeight);
            int boxWidth = Math.Max(Theme.S(this, 30), Width - padding - Theme.S(this, 48));
            Box.Bounds = new Rectangle(
                padding,
                Math.Max(0, (Height - boxHeight) / 2),
                boxWidth,
                boxHeight);
        }

        protected override void OnEnabledChanged(EventArgs e)
        {
            base.OnEnabledChanged(e);
            Box.Enabled = Enabled;
            Invalidate();
        }

        protected override void OnMouseDown(MouseEventArgs e)
        {
            base.OnMouseDown(e);
            if (Enabled)
            {
                Box.Focus();
            }
        }

        protected override void OnPaintBackground(PaintEventArgs e)
        {
            e.Graphics.Clear(BackColor);
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            Graphics graphics = e.Graphics;
            graphics.SmoothingMode = SmoothingMode.AntiAlias;

            Rectangle bounds = new Rectangle(0, 0, Width - 1, Height - 1);
            int radius = Theme.S(this, 8);
            Theme.FillRounded(graphics, bounds, radius, Theme.Inner);
            Color border = _error
                ? Theme.Error
                : _focused ? Theme.Accent : Theme.Border;
            Theme.DrawBorder(graphics, bounds, radius, border, 1);

            Rectangle suffix = new Rectangle(
                Width - Theme.S(this, 44), 0,
                Theme.S(this, 34), Height);
            Theme.DrawText(
                graphics,
                "мс",
                Theme.LabelFont,
                _error ? Theme.Error : Theme.Secondary,
                suffix,
                TextFormatFlags.HorizontalCenter
                | TextFormatFlags.VerticalCenter
                | TextFormatFlags.SingleLine);
        }
    }
}
