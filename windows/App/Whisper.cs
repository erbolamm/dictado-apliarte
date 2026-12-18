using System;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;

namespace Dictado;

sealed class Whisper : IDisposable
{
    [DllImport("winmm.dll", CharSet = CharSet.Unicode)]
    static extern int mciSendString(string command, IntPtr output, int size, IntPtr callback);

    readonly string folder = Directory.CreateTempSubdirectory("Dictado-").FullName;
    readonly CancellationTokenSource cancellation = new();
    bool opened, processing;

    static void Send(string command)
    {
        if (mciSendString(command, 0, 0, 0) != 0) throw new IOException(command);
    }

    public void Start()
    {
        Send("open new type waveaudio alias dictado");
        opened = true;
        Send("set dictado time format milliseconds format tag pcm channels 1 samplespersec 16000 bitspersample 16 alignment 2 bytespersec 32000");
        Send("record dictado");
    }

    public async Task<string> Finish(Preferences options)
    {
        var prefix = Path.Combine(folder, "voz");
        Send("stop dictado");
        Send($"save dictado \"{prefix}.wav\"");
        Close();
        var info = new ProcessStartInfo(options.Cli) { UseShellExecute = false, CreateNoWindow = true };
        foreach (var arg in new[] {"-m", options.Model, "-f", prefix + ".wav", "-l", "es", "-otxt", "-of", prefix})
            info.ArgumentList.Add(arg);
        using var process = Process.Start(info) ?? throw new IOException();
        processing = true;
        try
        {
            using var registration = cancellation.Token.Register(() =>
            {
                try { if (!process.HasExited) process.Kill(); }
                catch (InvalidOperationException) { }
            });
            await process.WaitForExitAsync();
            if (process.ExitCode != 0) throw new IOException();
            return File.ReadAllText(prefix + ".txt").Trim();
        }
        finally { processing = false; Cleanup(); }
    }

    void Close()
    {
        if (opened) mciSendString("close dictado", 0, 0, 0);
        opened = false;
    }

    void Cleanup()
    {
        try { Directory.Delete(folder, true); }
        catch (IOException) { }
        catch (UnauthorizedAccessException) { }
    }

    public void Dispose()
    {
        Close();
        cancellation.Cancel();
        if (!processing) Cleanup();
    }
}
