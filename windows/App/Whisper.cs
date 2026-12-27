using System;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

namespace Dictado;

sealed class Whisper : IDisposable
{
    [DllImport("winmm.dll", CharSet = CharSet.Unicode)]
    static extern int mciSendString(string command, IntPtr output, int size, IntPtr callback);

    readonly string folder = Directory.CreateTempSubdirectory("Dictado-").FullName;
    readonly CancellationTokenSource cancellation = new();
    bool opened, captured, processing;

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

    /// <summary>
    /// Immediately stops microphone capture, saves the recorded WAV, and closes the MCI audio device.
    /// Must be called BEFORE any async model verification so the microphone never stays open.
    /// </summary>
    public void StopCapture()
    {
        if (captured) return;
        var wavPath = Path.Combine(folder, "voz.wav");
        try
        {
            Send("stop dictado");
            Send($"save dictado \"{wavPath}\"");
            captured = true;
        }
        finally
        {
            Close();
        }
    }

    public async Task<string> TranscribeAsync(string cliPath, string modelPath, string languageCode)
    {
        if (!captured) StopCapture();
        var prefix = Path.Combine(folder, "voz");
        var wavPath = prefix + ".wav";
        var txtPath = prefix + ".txt";

        processing = true;
        try
        {
            string[] baseArgs = ["-m", modelPath, "-f", wavPath, "-l", languageCode, "-otxt", "-of", prefix];
            int exitCode = await RunCliAsync(cliPath, baseArgs);
            if (exitCode != 0)
            {
                // Retry on CPU (-ng) if GPU initialization fails on this Windows session.
                TryDelete(txtPath);
                string[] cpuArgs = [.. baseArgs, "-ng"];
                exitCode = await RunCliAsync(cliPath, cpuArgs);
                if (exitCode != 0) throw new IOException($"whisper-cli exited with code {exitCode}");
            }

            if (!File.Exists(txtPath)) throw new IOException("whisper-cli did not produce a transcript file.");
            return (await File.ReadAllTextAsync(txtPath, Encoding.UTF8, cancellation.Token)).Trim();
        }
        finally
        {
            processing = false;
            Cleanup();
        }
    }

    async Task<int> RunCliAsync(string cliPath, string[] args)
    {
        var info = new ProcessStartInfo(cliPath)
        {
            UseShellExecute = false,
            CreateNoWindow = true,
            RedirectStandardOutput = true,
            RedirectStandardError = true
        };
        foreach (var arg in args) info.ArgumentList.Add(arg);

        using var process = Process.Start(info) ?? throw new IOException("Failed to start whisper-cli.exe");
        var drainOut = process.StandardOutput.ReadToEndAsync();
        var drainErr = process.StandardError.ReadToEndAsync();

        using var registration = cancellation.Token.Register(() =>
        {
            try { if (!process.HasExited) process.Kill(entireProcessTree: true); }
            catch (InvalidOperationException) { }
        });

        await process.WaitForExitAsync(cancellation.Token);
        _ = await Task.WhenAll(drainOut, drainErr);
        return process.ExitCode;
    }

    void Close()
    {
        if (opened) mciSendString("close dictado", 0, 0, 0);
        opened = false;
    }

    static void TryDelete(string path)
    {
        try { if (File.Exists(path)) File.Delete(path); }
        catch (IOException) { }
        catch (UnauthorizedAccessException) { }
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
