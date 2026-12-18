using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Threading;

namespace Dictado;

sealed class Native : IDisposable
{
    delegate nint Proc(int code, nint message, nint data);
    readonly Proc callback;
    readonly nint hook;
    readonly Taps taps = new();

    public Native(Dispatcher dispatcher, Action<Gesture> handle, Preferences options)
    {
        callback = (code, message, data) =>
        {
            if (code >= 0 && (Marshal.ReadInt32(data, 8) & 16) == 0)
            {
                var gesture = taps.Key(Marshal.ReadInt32(data) == (options.LeftControl ? 0xA2 : 0xA3),
                    (int)message is 0x100 or 0x104, Environment.TickCount64);
                if (gesture != Gesture.None) dispatcher.InvokeAsync(() => handle(gesture));
            }
            return CallNextHookEx(0, code, message, data);
        };
        hook = SetWindowsHookEx(13, callback, GetModuleHandle(null), 0);
        if (hook == 0) throw new Win32Exception();
    }

    public void Dispose() => UnhookWindowsHookEx(hook);

    public static void NoActivate(Window window)
    {
        var hwnd = new WindowInteropHelper(window).Handle;
        const int extended = -20, noActivate = 0x08000000, toolWindow = 0x80;
        SetWindowLong(hwnd, extended, GetWindowLong(hwnd, extended) | noActivate | toolWindow);
        HwndSource.FromHwnd(hwnd).AddHook(MouseActivate);
    }

    static nint MouseActivate(nint hwnd, int msg, nint w, nint l, ref bool handled)
    {
        if (msg != 0x21) return 0;
        handled = true;
        return 3;
    }

    // INPUT contains an aligned union of MOUSEINPUT and KEYBDINPUT on win-x64.
    [StructLayout(LayoutKind.Explicit, Size = 40)]
    struct Input
    {
        [FieldOffset(0)] public uint type;
        [FieldOffset(8)] public ushort key;
        [FieldOffset(12)] public uint flags;
        public Input(ushort vk, bool up = false) => (type, key, flags) = (1u, vk, up ? 2u : 0u);
    }

    public static bool Paste() => SendInput(4,
        [new(17), new(86), new(86,true), new(17,true)], 40) == 4;

    [DllImport("user32.dll")] static extern uint SendInput(uint count, Input[] inputs, int size);
    [DllImport("user32.dll")] static extern int GetWindowLong(nint h, int index);
    [DllImport("user32.dll")] static extern int SetWindowLong(nint h, int index, int value);
    [DllImport("user32.dll", SetLastError=true)] static extern nint SetWindowsHookEx(int id, Proc proc, nint module, uint thread);
    [DllImport("user32.dll")] static extern bool UnhookWindowsHookEx(nint h);
    [DllImport("user32.dll")] static extern nint CallNextHookEx(nint h, int code, nint msg, nint data);
    [DllImport("kernel32.dll")] static extern nint GetModuleHandle(string? name);
    [DllImport("user32.dll")] public static extern nint GetForegroundWindow();
    [DllImport("user32.dll")] public static extern uint GetClipboardSequenceNumber();
}
