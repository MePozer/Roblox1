using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Windows.Forms;

namespace RobloxClicker
{
    internal static class Theme
    {
        public static readonly Color Window = Hex("#17191D");
        public static readonly Color Card = Hex("#202329");
        public static readonly Color Inner = Hex("#292E35");
        public static readonly Color InnerHover = Hex("#2F353D");
        public static readonly Color InnerDisabled = Hex("#1E2228");
        public static readonly Color Border = Hex("#353B44");
        public static readonly Color BorderStrong = Hex("#46505C");
        public static readonly Color Divider = Hex("#2A2F37");
        public static readonly Color Text = Hex("#E7EAF0");
        public static readonly Color Secondary = Hex("#9AA3AF");
        public static readonly Color Muted = Hex("#6B7480");
        public static readonly Color Accent = Hex("#6F93B5");
        public static readonly Color AccentBorder = Hex("#5C7F9F");
        public static readonly Color Error = Hex("#D39A9A");
        public static readonly Color Warning = Hex("#C9A86A");
        public static readonly Color Success = Hex("#8FC7A5");
        public static readonly Color RunningBg = Hex("#1E3026");
        public static readonly Color RunningBorder = Hex("#345040");
        public static readonly Color RunningDot = Hex("#6FB58C");
        public static readonly Color StoppedBg = Hex("#24282E");
        public static readonly Color StoppedBorder = Hex("#3A414B");
        public static readonly Color StoppedDot = Hex("#6B7480");
        public static readonly Color ButtonStart = Hex("#2F4C66");
        public static readonly Color ButtonStartHover = Hex("#385B7A");
        public static readonly Color ButtonStartBorder = Hex("#3F5E7A");
        public static readonly Color ButtonStop = Hex("#5C3438");
        public static readonly Color ButtonStopHover = Hex("#6B3D42");
        public static readonly Color ButtonStopBorder = Hex("#74444A");
        public static readonly Color ButtonDisabled = Hex("#262A30");

        public static readonly Font BaseFont = MakeFont(9F, FontStyle.Regular);
        public static readonly Font TitleFont = MakeSemiboldFont(17.5F, FontStyle.Regular);
        public static readonly Font SubtitleFont = MakeFont(8.25F, FontStyle.Regular);
        public static readonly Font CardTitleFont = MakeSemiboldFont(10.5F, FontStyle.Regular);
        public static readonly Font CardDescFont = MakeFont(8.25F, FontStyle.Regular);
        public static readonly Font SettingsTitleFont = MakeSemiboldFont(10.5F, FontStyle.Regular);
        public static readonly Font LabelFont = MakeFont(8.25F, FontStyle.Regular);
        public static readonly Font HelperFont = MakeFont(7.75F, FontStyle.Regular);
        public static readonly Font HintFont = MakeFont(8.25F, FontStyle.Regular);
        public static readonly Font CaptionFont = MakeFont(8F, FontStyle.Regular);
        public static readonly Font ButtonFont = MakeFont(11.5F, FontStyle.Bold);
        public static readonly Font StatusFont = MakeSemiboldFont(8.25F, FontStyle.Regular);
        public static readonly Font FieldLargeFont = MakeSemiboldFont(13F, FontStyle.Regular);
        public static readonly Font FieldMediumFont = MakeSemiboldFont(11F, FontStyle.Regular);

        public static readonly Font[] FieldLargeFonts = new Font[]
        {
            MakeSemiboldFont(13F, FontStyle.Regular),
            MakeSemiboldFont(12F, FontStyle.Regular),
            MakeSemiboldFont(11F, FontStyle.Regular),
            MakeSemiboldFont(10F, FontStyle.Regular),
            MakeSemiboldFont(9F, FontStyle.Regular)
        };

        public static readonly Font[] FieldMediumFonts = new Font[]
        {
            MakeSemiboldFont(11F, FontStyle.Regular),
            MakeSemiboldFont(10F, FontStyle.Regular),
            MakeSemiboldFont(9F, FontStyle.Regular),
            MakeSemiboldFont(8.5F, FontStyle.Regular),
            MakeSemiboldFont(8F, FontStyle.Regular)
        };

        private static Font MakeFont(float size, FontStyle style)
        {
            return new Font("Segoe UI", size, style, GraphicsUnit.Point);
        }

        private static Font MakeSemiboldFont(float size, FontStyle style)
        {
            return new Font("Segoe UI Semibold", size, style, GraphicsUnit.Point);
        }

        public static int S(Control control, int value)
        {
            return (int)Math.Round(value * (control.DeviceDpi / 96.0));
        }

        public static int S(Control control, float value)
        {
            return (int)Math.Round(value * (control.DeviceDpi / 96.0));
        }

        public static void FillRounded(
            Graphics graphics, Rectangle rectangle, int radius, Color color)
        {
            if (rectangle.Width <= 0 || rectangle.Height <= 0)
            {
                return;
            }
            using (GraphicsPath path = RoundedPath(rectangle, radius))
            using (SolidBrush brush = new SolidBrush(color))
            {
                graphics.FillPath(brush, path);
            }
        }

        public static void DrawBorder(
            Graphics graphics, Rectangle rectangle, int radius, Color color, int width)
        {
            if (rectangle.Width <= 0 || rectangle.Height <= 0 || width <= 0)
            {
                return;
            }
            int inset = Math.Max(1, width / 2);
            Rectangle borderRect = new Rectangle(
                rectangle.X + inset,
                rectangle.Y + inset,
                Math.Max(1, rectangle.Width - inset * 2),
                Math.Max(1, rectangle.Height - inset * 2));
            using (GraphicsPath path = RoundedPath(borderRect, Math.Max(1, radius - inset)))
            using (Pen pen = new Pen(color, width))
            {
                pen.Alignment = PenAlignment.Center;
                graphics.DrawPath(pen, path);
            }
        }

        public static GraphicsPath RoundedPath(Rectangle rectangle, int radius)
        {
            GraphicsPath path = new GraphicsPath();
            if (radius <= 0)
            {
                path.AddRectangle(rectangle);
                path.CloseFigure();
                return path;
            }
            int diameter = Math.Min(radius * 2, Math.Min(rectangle.Width, rectangle.Height));
            if (diameter <= 1)
            {
                path.AddRectangle(rectangle);
                path.CloseFigure();
                return path;
            }
            Rectangle arc = new Rectangle(
                rectangle.X, rectangle.Y, diameter, diameter);
            path.AddArc(arc, 180, 90);
            arc.X = rectangle.Right - diameter;
            path.AddArc(arc, 270, 90);
            arc.Y = rectangle.Bottom - diameter;
            path.AddArc(arc, 0, 90);
            arc.X = rectangle.X;
            path.AddArc(arc, 90, 90);
            path.CloseFigure();
            return path;
        }

        public static void DrawText(
            Graphics graphics,
            string text,
            Font font,
            Color color,
            Rectangle rectangle,
            TextFormatFlags flags)
        {
            TextRenderer.DrawText(
                graphics,
                text,
                font,
                rectangle,
                color,
                flags | TextFormatFlags.NoPadding | TextFormatFlags.NoPrefix);
        }

        public static int MeasureTextWidth(string text, Font font)
        {
            return TextRenderer.MeasureText(
                text,
                font,
                new Size(int.MaxValue, int.MaxValue),
                TextFormatFlags.NoPadding
                | TextFormatFlags.NoPrefix
                | TextFormatFlags.SingleLine).Width;
        }

        private static Color Hex(string value)
        {
            return ColorTranslator.FromHtml(value);
        }
    }
}
