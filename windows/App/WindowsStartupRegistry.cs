using Microsoft.Win32;

namespace Dictado;

sealed class WindowsStartupRegistry : IStartupRegistry
{
    const string RunSubKey = @"Software\Microsoft\Windows\CurrentVersion\Run";

    public string? GetCommand(string appName)
    {
        using var key = Registry.CurrentUser.OpenSubKey(RunSubKey, writable: false);
        return key?.GetValue(appName) as string;
    }

    public void SetCommand(string appName, string command)
    {
        using var key = Registry.CurrentUser.OpenSubKey(RunSubKey, writable: true)
            ?? Registry.CurrentUser.CreateSubKey(RunSubKey);
        key.SetValue(appName, command, RegistryValueKind.String);
    }

    public void DeleteCommand(string appName)
    {
        using var key = Registry.CurrentUser.OpenSubKey(RunSubKey, writable: true);
        key?.DeleteValue(appName, throwOnMissingValue: false);
    }
}
