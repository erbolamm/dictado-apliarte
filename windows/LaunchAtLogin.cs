using System;

namespace Dictado;

public interface IStartupRegistry
{
    string? GetCommand(string appName);
    void SetCommand(string appName, string command);
    void DeleteCommand(string appName);
}

public sealed class LaunchAtLoginManager
{
    public const string AppValueName = "DictadoApliArte";

    readonly IStartupRegistry registry;
    readonly Func<string?> executablePathProvider;

    public LaunchAtLoginManager(IStartupRegistry registry, Func<string?>? executablePathProvider = null)
    {
        this.registry = registry;
        this.executablePathProvider = executablePathProvider ?? (() => Environment.ProcessPath);
    }

    public bool IsEnabled()
    {
        try
        {
            var existing = registry.GetCommand(AppValueName);
            return !string.IsNullOrWhiteSpace(existing);
        }
        catch (Exception)
        {
            return false;
        }
    }

    public bool TrySetEnabled(bool enable, out string? error)
    {
        error = null;
        try
        {
            if (!enable)
            {
                registry.DeleteCommand(AppValueName);
                return true;
            }

            var exe = executablePathProvider();
            if (string.IsNullOrWhiteSpace(exe))
            {
                error = "No se pudo determinar la ruta del ejecutable actual.";
                return false;
            }

            registry.SetCommand(AppValueName, $"\"{exe}\"");
            return true;
        }
        catch (Exception e) when (e is UnauthorizedAccessException or System.Security.SecurityException or System.IO.IOException)
        {
            error = "No se pudo actualizar el inicio automático de Windows.";
            return false;
        }
    }
}
