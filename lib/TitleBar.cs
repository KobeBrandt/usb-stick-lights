using System;
using System.Runtime.InteropServices;

/// <summary>Switches the title bar of a window between light and dark.</summary>
public static class TitleBar
{
    private const int UseDarkMode = 20;

    [DllImport("dwmapi.dll")]
    private static extern int DwmSetWindowAttribute(IntPtr window, int attribute, ref int value, int size);

    public static void SetDark(IntPtr window, bool dark)
    {
        int value = dark ? 1 : 0;
        DwmSetWindowAttribute(window, UseDarkMode, ref value, sizeof(int));
    }
}
