using System;
using System.IO;

namespace Dictado;

public enum Gesture
{
    None,
    Dictate,
    Read,
    Cancel,
    PushToTalkStart,
    PushToTalkStop,
    NotifyAssistant
}

public enum ShortcutMode
{
    DoubleRightControl = 0,
    DoubleLeftControl = 1,
    DoubleAlt = 2,
    HoldControlSpace = 3
}

public enum SpeechSpeed
{
    Normal = 1,
    Fast = 2,
    VeryFast = 3
}

public static class SpeechSpeedPresets
{
    public static SpeechSpeed Next(SpeechSpeed current) => current switch
    {
        SpeechSpeed.Normal => SpeechSpeed.Fast,
        SpeechSpeed.Fast => SpeechSpeed.VeryFast,
        _ => SpeechSpeed.Normal
    };

    public static int ToSapiRate(SpeechSpeed speed) => speed switch
    {
        SpeechSpeed.Normal => 0,
        SpeechSpeed.Fast => 3,
        SpeechSpeed.VeryFast => 6,
        _ => 0
    };

    public static SpeechSpeed FromSapiRate(int rate)
    {
        if (rate <= 1) return SpeechSpeed.Normal;
        if (rate <= 4) return SpeechSpeed.Fast;
        return SpeechSpeed.VeryFast;
    }

    public static string Label(SpeechSpeed speed) => ((int)speed).ToString();

    public static string Description(SpeechSpeed speed) => speed switch
    {
        SpeechSpeed.Normal => "Normal",
        SpeechSpeed.Fast => "Rápida",
        SpeechSpeed.VeryFast => "Muy rápida",
        _ => "Normal"
    };
}

public sealed class Taps
{
    int count;
    long last;
    bool down, chord;
    long lastDown;

    public void Reset()
    {
        count = 0;
        down = false;
        chord = false;
    }

    public Gesture Key(bool rightControl, bool pressed, long now)
    {
        if (!rightControl)
        {
            if (pressed) { count = 0; chord = down; }
            return Gesture.None;
        }
        if (down == pressed) return Gesture.None;
        down = pressed;
        if (pressed) { chord = false; lastDown = now; return Gesture.None; }
        if (chord || now - lastDown > 400) { count = 0; return Gesture.None; }
        if (now - last > 400) count = 0;
        last = now;
        if (++count == 3) { count = 0; return Gesture.Read; }
        return count == 2 ? Gesture.Dictate : Gesture.None;
    }
}

public sealed class ShortcutRecognizer
{
    public const int VkEscape = 0x1B;
    public const int VkSpace = 0x20;
    public const int VkA = 0x41;
    public const int VkLeftControl = 0xA2;
    public const int VkRightControl = 0xA3;
    public const int VkLeftAlt = 0xA4;
    public const int VkRightAlt = 0xA5;

    readonly Taps taps = new();
    bool leftCtrl, rightCtrl, leftAlt, rightAlt, pttActive;

    bool AnyCtrl => leftCtrl || rightCtrl;
    bool AnyAlt => leftAlt || rightAlt;

    public static string DisplayName(ShortcutMode mode) => mode switch
    {
        ShortcutMode.DoubleRightControl => "2× Ctrl Der",
        ShortcutMode.DoubleLeftControl => "2× Ctrl Izq",
        ShortcutMode.DoubleAlt => "2× Alt",
        ShortcutMode.HoldControlSpace => "Mantener Ctrl + Espacio",
        _ => "2× Ctrl Der"
    };

    public Gesture HandleKey(
        int vkCode,
        bool pressed,
        bool isRepeat,
        bool isDictating,
        long now,
        ShortcutMode mode,
        bool assistantShortcutEnabled)
    {
        UpdateModifierState(vkCode, pressed);

        if (pressed && !isRepeat && vkCode == VkEscape && (isDictating || pttActive))
        {
            pttActive = false;
            taps.Reset();
            return Gesture.Cancel;
        }

        if (assistantShortcutEnabled && pressed && !isRepeat && vkCode == VkA && AnyCtrl && AnyAlt)
        {
            pttActive = false;
            taps.Reset();
            return Gesture.NotifyAssistant;
        }

        if (mode == ShortcutMode.HoldControlSpace)
        {
            taps.Reset();
            if (vkCode == VkSpace)
            {
                if (pressed && !isRepeat && AnyCtrl && !AnyAlt && !pttActive)
                {
                    pttActive = true;
                    return Gesture.PushToTalkStart;
                }
                if (!pressed && pttActive)
                {
                    pttActive = false;
                    return Gesture.PushToTalkStop;
                }
                return Gesture.None;
            }
            if ((vkCode == VkLeftControl || vkCode == VkRightControl) && !pressed && !AnyCtrl && pttActive)
            {
                pttActive = false;
                return Gesture.PushToTalkStop;
            }
            if (pressed && !isRepeat && pttActive && !IsModifier(vkCode))
            {
                pttActive = false;
                return Gesture.Cancel;
            }
            return Gesture.None;
        }

        pttActive = false;
        bool isTarget = mode switch
        {
            ShortcutMode.DoubleLeftControl => vkCode == VkLeftControl,
            ShortcutMode.DoubleAlt => vkCode is VkLeftAlt or VkRightAlt,
            _ => vkCode == VkRightControl
        };
        return taps.Key(isTarget, pressed, now);
    }

    void UpdateModifierState(int vkCode, bool pressed)
    {
        switch (vkCode)
        {
            case VkLeftControl: leftCtrl = pressed; break;
            case VkRightControl: rightCtrl = pressed; break;
            case VkLeftAlt: leftAlt = pressed; break;
            case VkRightAlt: rightAlt = pressed; break;
        }
    }

    static bool IsModifier(int vkCode) =>
        vkCode is VkLeftControl or VkRightControl or VkLeftAlt or VkRightAlt or 0xA0 or 0xA1 or 0x5B or 0x5C;
}

public sealed class Playback
{
    string[] lines = [];
    public int Index { get; private set; }
    public int Count => lines.Length;
    public bool Active => Count > 0;
    public bool Paused { get; private set; }
    public string Current => Active ? lines[Index] : "";
    public void Start(string text)
    {
        lines = text.Split(['\r', '\n'], StringSplitOptions.TrimEntries | StringSplitOptions.RemoveEmptyEntries);
        Index = 0;
        Paused = false;
    }
    public void Toggle() { if (Active) Paused = !Paused; }
    public bool Move(int delta)
    {
        if (Index + delta < 0 || Index + delta >= Count) return false;
        Index += delta;
        Paused = false;
        return true;
    }
    public void FinishParagraph() { if (!Move(1)) Stop(); }
    public void Stop() => Start("");
}

public sealed class ReadingFont
{
    readonly string path;
    public int Points { get; private set; } = 15;
    public ReadingFont(string path)
    {
        this.path = path;
        if (File.Exists(path) && int.TryParse(File.ReadAllText(path), out int n))
            Points = Math.Clamp(n, 13, 28);
    }
    public void Change(int delta)
    {
        Points = Math.Clamp(Points + delta, 13, 28);
        var dir = Path.GetDirectoryName(path);
        if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);
        File.WriteAllText(path, Points.ToString());
    }
}

public sealed class Preferences
{
    public double? X { get; set; }
    public double? Y { get; set; }
    public string Voice { get; set; } = "";
    public int Rate { get; set; }
    public bool LeftControl { get; set; }
    public ShortcutMode? Shortcut { get; set; }
    public string Language { get; set; } = "es-ES";
    public bool Local { get; set; }
    public string Cli { get; set; } = "";
    public string Model { get; set; } = "";
    public bool SoundsEnabled { get; set; } = true;
    public bool LaunchAtLogin { get; set; }
    public bool AssistantAlertsEnabled { get; set; }
    public string AssistantAlertUrl { get; set; } = "";
    public bool ShowAssistantButton { get; set; }
    public bool AssistantShortcutEnabled { get; set; }

    public ShortcutMode EffectiveShortcut() =>
        Shortcut ?? (LeftControl ? ShortcutMode.DoubleLeftControl : ShortcutMode.DoubleRightControl);

    public void SetShortcut(ShortcutMode mode)
    {
        Shortcut = mode;
        LeftControl = mode == ShortcutMode.DoubleLeftControl;
    }

    public string WhisperLanguageCode() =>
        Language.StartsWith("en", StringComparison.OrdinalIgnoreCase) ? "en" : "es";

    public bool Ready() => Local && Path.IsPathFullyQualified(Cli)
        && Path.GetFileName(Cli).Equals("whisper-cli.exe", StringComparison.OrdinalIgnoreCase)
        && File.Exists(Cli) && Path.IsPathFullyQualified(Model) && File.Exists(Model);

    public static Preferences Load(string path)
    {
        try
        {
            var p = System.Text.Json.JsonSerializer.Deserialize<Preferences>(File.ReadAllText(path)) ?? new();
            p.Rate = Math.Clamp(p.Rate, -10, 10);
            p.Voice ??= "";
            p.Cli ??= "";
            p.Model ??= "";
            p.AssistantAlertUrl ??= "";
            p.Language = p.Language is "en-US" or "es-ES" ? p.Language : "es-ES";
            if (p.Shortcut is ShortcutMode mode && !Enum.IsDefined(typeof(ShortcutMode), mode))
                p.Shortcut = null;
            return p;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or System.Text.Json.JsonException)
        {
            return new();
        }
    }
}
