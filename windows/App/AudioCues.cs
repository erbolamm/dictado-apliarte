using System;
using System.IO;

namespace Dictado;

/// <summary>
/// Synthesizes short, subtle non-blocking PCM audio cues for dictation start/stop
/// matching macOS SoundFeedback behavior without external asset dependencies.
/// </summary>
static class AudioCues
{
    static readonly byte[] StartCue = BuildToneWav(740, 988, 90, 0.22);
    static readonly byte[] StopCue = BuildToneWav(620, 460, 75, 0.20);

    public static void PlayStart(bool enabled)
    {
        if (enabled) Native.PlaySoundMemory(StartCue);
    }

    public static void PlayStop(bool enabled)
    {
        if (enabled) Native.PlaySoundMemory(StopCue);
    }

    static byte[] BuildToneWav(double startHz, double endHz, int durationMs, double amplitude)
    {
        const int sampleRate = 22050;
        int samples = sampleRate * durationMs / 1000;
        int dataBytes = samples * 2;

        using var ms = new MemoryStream(44 + dataBytes);
        using var bw = new BinaryWriter(ms);
        bw.Write("RIFF"u8);
        bw.Write(36 + dataBytes);
        bw.Write("WAVE"u8);
        bw.Write("fmt "u8);
        bw.Write(16);
        bw.Write((short)1); // PCM
        bw.Write((short)1); // mono
        bw.Write(sampleRate);
        bw.Write(sampleRate * 2);
        bw.Write((short)2);
        bw.Write((short)16);
        bw.Write("data"u8);
        bw.Write(dataBytes);

        double phase = 0;
        for (int i = 0; i < samples; i++)
        {
            double t = (double)i / samples;
            double freq = startHz + (endHz - startHz) * t;
            double envelope = Math.Sin(Math.PI * t);
            phase += 2.0 * Math.PI * freq / sampleRate;
            short sample = (short)Math.Clamp(Math.Sin(phase) * envelope * amplitude * short.MaxValue, short.MinValue, short.MaxValue);
            bw.Write(sample);
        }
        return ms.ToArray();
    }
}
