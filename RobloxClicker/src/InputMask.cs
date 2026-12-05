namespace RobloxClicker
{
    /// <summary>
    /// Tracks the exact synthetic events that SendInput accepted. Events are
    /// inserted in the order key, mouse. In the two-mouse-button mode the left
    /// and right buttons share one MOUSEINPUT, so one Mouse bit covers both.
    ///
    /// Partial success therefore maps to a prefix:
    ///   accepted 1 -> Key only;
    ///   accepted 2 -> Key and the combined mouse event.
    /// </summary>
    internal static class InputMask
    {
        public const int Key = 1;
        public const int Mouse = 2;

        public static int Expected(int mode)
        {
            return mode <= 0 ? 1 : 2;
        }

        public static int FromAccepted(int mode, uint accepted)
        {
            int mask = 0;
            if (accepted >= 1)
            {
                mask |= Key;
            }
            if (mode >= 1 && accepted >= 2)
            {
                mask |= Mouse;
            }
            return mask;
        }

        public static int ClearAccepted(int mask, uint accepted)
        {
            int remaining = mask;
            int index = 0;

            if ((remaining & Key) != 0)
            {
                if (accepted > (uint)index)
                {
                    remaining &= ~Key;
                }
                index++;
            }
            if ((remaining & Mouse) != 0)
            {
                if (accepted > (uint)index)
                {
                    remaining &= ~Mouse;
                }
            }

            return remaining;
        }

        /// <summary>
        /// Mouse flags for one MOUSEINPUT. Mode 1 uses LMB; mode 2 combines
        /// LMB and RMB in the same event. Mode 0 has no mouse event.
        /// </summary>
        public static uint MouseFlags(int mode, bool down)
        {
            if (mode <= 0)
            {
                return 0;
            }
            uint left = down ? Native.MOUSEEVENTF_LEFTDOWN : Native.MOUSEEVENTF_LEFTUP;
            if (mode == 1)
            {
                return left;
            }
            uint right = down ? Native.MOUSEEVENTF_RIGHTDOWN : Native.MOUSEEVENTF_RIGHTUP;
            return left | right;
        }
    }
}
