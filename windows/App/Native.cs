using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Threading;

namespace Dictado;

sealed class Native : IDisposable
{
    delegate nint Proc(int code, nint message, nint data);
    readonly Proc callback;
    readonly nint hook;
    readonly ShortcutRecognizer recognizer = new();
    readonly HashSet<int> pressedKeys = [];

    public Native(Dispatcher dispatcher, Action<Gesture> handle, Preferences options, Func<bool> isDictating)
    {
        callback = (code, message, data) =>
        {
            if (code >= 0 && (Marshal.ReadInt32(data, 8) & 16) == 0)
            {
                int vk = Marshal.ReadInt32(data);
                bool pressed = (int)message is 0x100 or 0x104;
                bool isRepeat = pressed && !pressedKeys.Add(vk);
                if (!pressed) pressedKeys.Remove(vk);

                var gesture = recognizer.HandleKey(
                    vk,
                    pressed,
                    isRepeat,
                    isDictating(),
                    Environment.TickCount64,
                    options.EffectiveShortcut(),
                    options.AssistantAlertsEnabled && options.AssistantShortcutEnabled);

                if (gesture != Gesture.None)
                    dispatcher.InvokeAsync(() => handle(gesture));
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

    /// <summary>
    /// Reads the title and process name of the active normal user-session desktop window.
    /// Does NOT access or bypass UAC Secure Desktop; returns empty strings if unavailable.
    /// </summary>
    public static (string Title, string ProcessName) GetNormalForegroundWindowInfo()
    {
        nint hwnd = GetForegroundWindow();
        if (hwnd == 0) return ("", "");

        var buffer = new StringBuilder(256);
        int len = GetWindowText(hwnd, buffer, buffer.Capacity);
        string title = len > 0 ? buffer.ToString() : "";

        string processName = "";
        try
        {
            _ = GetWindowThreadProcessId(hwnd, out uint pid);
            if (pid != 0)
            {
                using var proc = Process.GetProcessById((int)pid);
                processName = proc.ProcessName;
            }
        }
        catch (Exception)
        {
            // Elevated or exited process: leave processName empty without attempting elevation.
        }

        return (title, processName);
    }

    public static HardwareProfile DetectHardware(string modelsDirectory)
    {
        var mem = new MemoryStatusEx { dwLength = (uint)Marshal.SizeOf<MemoryStatusEx>() };
        long totalRam = 8L * WhisperCatalog.GiB;
        long? availRam = null;
        if (GlobalMemoryStatusEx(ref mem))
        {
            totalRam = (long)Math.Min(mem.ullTotalPhys, (ulong)long.MaxValue);
            availRam = (long)Math.Min(mem.ullAvailPhys, (ulong)long.MaxValue);
        }
        long? freeDisk = HardwareProfile.GetFreeDiskBytes(modelsDirectory);
        return new HardwareProfile(totalRam, availRam, Math.Max(1, Environment.ProcessorCount), freeDisk);
    }

    public static void PlaySoundMemory(byte[] wavBytes)
    {
        const uint sndAsync = 0x0001;
        const uint sndNoDefault = 0x0002;
        const uint sndMemory = 0x0004;
        _ = PlaySound(wavBytes, 0, sndMemory | sndAsync | sndNoDefault);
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

    [StructLayout(LayoutKind.Sequential)]
    struct MemoryStatusEx
    {
        public uint dwLength;
        public uint dwMemoryLoad;
        public ulong ullTotalPhys;
        public ulong ullAvailPhys;
        public ulong ullTotalPageFile;
        public ulong ullAvailPageFile;
        public ulong ullTotalVirtual;
        public ulong ullAvailVirtual;
        public ulong ullAvailExtendedVirtual;
    }

    public static bool Paste() => SendInput(4,
        [new(17), new(86), new(86, true), new(17, true)], 40) == 4;

    [DllImport("user32.dll")] static extern uint SendInput(uint count, Input[] inputs, int size);
    [DllImport("user32.dll")] static extern int GetWindowLong(nint h, int index);
    [DllImport("user32.dll")] static extern int SetWindowLong(nint h, int index, int value);
    [DllImport("user32.dll", SetLastError = true)] static extern nint SetWindowsHookEx(int id, Proc proc, nint module, uint thread);
    [DllImport("user32.dll")] static extern bool UnhookWindowsHookEx(nint h);
    [DllImport("user32.dll")] static extern nint CallNextHookEx(nint h, int code, nint msg, nint data);
    [DllImport("kernel32.dll")] static extern nint GetModuleHandle(string? name);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool GlobalMemoryStatusEx(ref MemoryStatusEx lpBuffer);
    [DllImport("user32.dll")] public static extern nint GetForegroundWindow();
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(nint hWnd, StringBuilder lpString, int nMaxCount);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(nint hWnd, out uint lpdwProcessId);
    [DllImport("user32.dll")] public static extern uint GetClipboardSequenceNumber();
    [DllImport("user32.dll", SetLastError = true)] public static extern bool DestroyIcon(nint hIcon);
    [DllImport("winmm.dll", SetLastError = true)] static extern bool PlaySound(byte[] pszSound, nint hmod, uint fdwSound);
}
