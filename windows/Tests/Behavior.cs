using Dictado;
using System.IO;
using Xunit;

public class Behavior
{
    [Fact]
    public void Lines()
    {
        var p = new Playback();
        p.Start("  uno \r\n\n dos\r tres \n");
        Assert.Equal(3, p.Count);
        Assert.Equal("uno", p.Current);
        p.FinishParagraph();
        Assert.Equal("dos", p.Current);
        p.FinishParagraph();
        Assert.Equal("tres", p.Current);
        p.FinishParagraph();
        Assert.False(p.Active);
    }

    [Fact]
    public void Transport()
    {
        var p = new Playback();
        p.Start(" \n ");
        p.Toggle();
        Assert.False(p.Paused);
        p.Start("a\nb");
        Assert.False(p.Move(-1));
        p.Toggle();
        Assert.True(p.Paused);
        p.Toggle();
        Assert.False(p.Paused);
        Assert.True(p.Move(1));
        Assert.False(p.Move(1));
        Assert.True(p.Move(-1));
        p.Stop();
        Assert.Empty(p.Current);
    }

    [Fact]
    public void FontRoundTrip()
    {
        string file = Path.GetTempFileName();
        try
        {
            var f = new ReadingFont(file);
            Assert.Equal(15, f.Points);
            f.Change(50);
            Assert.Equal(28, new ReadingFont(file).Points);
            f.Change(-50);
            Assert.Equal(13, new ReadingFont(file).Points);
            File.WriteAllText(file, "90");
            Assert.Equal(28, new ReadingFont(file).Points);
        }
        finally { File.Delete(file); }
    }

    readonly Taps taps = new();
    Gesture Tap(long time)
    {
        taps.Key(true, true, time);
        return taps.Key(true, false, time + 10);
    }

    [Fact]
    public void ImmediateDoubleThenTriple()
    {
        Assert.Equal(Gesture.None, Tap(0));
        Assert.Equal(Gesture.Dictate, Tap(400));
        Assert.Equal(Gesture.Read, Tap(500));
        Assert.Equal(Gesture.None, Tap(600));
    }

    [Fact]
    public void TimeoutChordAndRepeat()
    {
        Tap(0);
        Assert.Equal(Gesture.None, Tap(401));
        taps.Key(true, true, 430);
        taps.Key(false, true, 440);
        Assert.Equal(Gesture.None, taps.Key(true, false, 450));
        taps.Key(true, true, 460);
        taps.Key(true, true, 470);
        Assert.Equal(Gesture.None, taps.Key(true, false, 480));
        Assert.Equal(Gesture.None, Tap(1000));
    }

    [Fact]
    public void SpeechSpeedCyclesAndMapsRates()
    {
        Assert.Equal(SpeechSpeed.Fast, SpeechSpeedPresets.Next(SpeechSpeed.Normal));
        Assert.Equal(SpeechSpeed.VeryFast, SpeechSpeedPresets.Next(SpeechSpeed.Fast));
        Assert.Equal(SpeechSpeed.Normal, SpeechSpeedPresets.Next(SpeechSpeed.VeryFast));

        Assert.Equal(SpeechSpeed.Normal, SpeechSpeedPresets.FromSapiRate(SpeechSpeedPresets.ToSapiRate(SpeechSpeed.Normal)));
        Assert.Equal(SpeechSpeed.Fast, SpeechSpeedPresets.FromSapiRate(SpeechSpeedPresets.ToSapiRate(SpeechSpeed.Fast)));
        Assert.Equal(SpeechSpeed.VeryFast, SpeechSpeedPresets.FromSapiRate(SpeechSpeedPresets.ToSapiRate(SpeechSpeed.VeryFast)));
    }

    [Fact]
    public void ShortcutRecognizerHandlesAltPushToTalkEscapeAndAssistantHotkey()
    {
        var rec = new ShortcutRecognizer();

        // Double Alt -> Dictate, Triple Alt -> Read
        Assert.Equal(Gesture.None, rec.HandleKey(ShortcutRecognizer.VkLeftAlt, true, false, false, 0, ShortcutMode.DoubleAlt, false));
        Assert.Equal(Gesture.None, rec.HandleKey(ShortcutRecognizer.VkLeftAlt, false, false, false, 20, ShortcutMode.DoubleAlt, false));
        Assert.Equal(Gesture.None, rec.HandleKey(ShortcutRecognizer.VkLeftAlt, true, false, false, 120, ShortcutMode.DoubleAlt, false));
        Assert.Equal(Gesture.Dictate, rec.HandleKey(ShortcutRecognizer.VkLeftAlt, false, false, false, 140, ShortcutMode.DoubleAlt, false));
        Assert.Equal(Gesture.None, rec.HandleKey(ShortcutRecognizer.VkLeftAlt, true, false, false, 240, ShortcutMode.DoubleAlt, false));
        Assert.Equal(Gesture.Read, rec.HandleKey(ShortcutRecognizer.VkLeftAlt, false, false, false, 260, ShortcutMode.DoubleAlt, false));

        // Escape cancels active dictation only
        Assert.Equal(Gesture.None, rec.HandleKey(ShortcutRecognizer.VkEscape, true, false, false, 300, ShortcutMode.DoubleAlt, false));
        Assert.Equal(Gesture.Cancel, rec.HandleKey(ShortcutRecognizer.VkEscape, true, false, true, 320, ShortcutMode.DoubleAlt, false));

        // Push-to-talk Ctrl+Space start and release
        Assert.Equal(Gesture.None, rec.HandleKey(ShortcutRecognizer.VkLeftControl, true, false, false, 400, ShortcutMode.HoldControlSpace, false));
        Assert.Equal(Gesture.PushToTalkStart, rec.HandleKey(ShortcutRecognizer.VkSpace, true, false, false, 420, ShortcutMode.HoldControlSpace, false));
        Assert.Equal(Gesture.None, rec.HandleKey(ShortcutRecognizer.VkSpace, true, true, true, 450, ShortcutMode.HoldControlSpace, false));
        Assert.Equal(Gesture.PushToTalkStop, rec.HandleKey(ShortcutRecognizer.VkSpace, false, false, true, 600, ShortcutMode.HoldControlSpace, false));
        Assert.Equal(Gesture.None, rec.HandleKey(ShortcutRecognizer.VkLeftControl, false, false, false, 620, ShortcutMode.HoldControlSpace, false));

        // Optional Ctrl+Alt+A gated by assistantShortcutEnabled
        rec.HandleKey(ShortcutRecognizer.VkLeftControl, true, false, false, 700, ShortcutMode.DoubleRightControl, false);
        rec.HandleKey(ShortcutRecognizer.VkLeftAlt, true, false, false, 710, ShortcutMode.DoubleRightControl, false);
        Assert.Equal(Gesture.None, rec.HandleKey(ShortcutRecognizer.VkA, true, false, false, 720, ShortcutMode.DoubleRightControl, false));
        Assert.Equal(Gesture.NotifyAssistant, rec.HandleKey(ShortcutRecognizer.VkA, true, false, false, 730, ShortcutMode.DoubleRightControl, true));
    }
}

public class SettingsTests
{
    [Theory]
    [InlineData(-20, -10)]
    [InlineData(20, 10)]
    [InlineData(3, 3)]
    public void RateLimits(int input, int expected)
    {
        var file = Path.GetTempFileName();
        try
        {
            File.WriteAllText(file, System.Text.Json.JsonSerializer.Serialize(new Preferences
                { Rate = input, X = 54, LeftControl = true }));
            var p = Preferences.Load(file);
            Assert.Equal(expected, p.Rate);
            Assert.Equal(54d, p.X);
            Assert.True(p.LeftControl);
            Assert.Equal(ShortcutMode.DoubleLeftControl, p.EffectiveShortcut());
        }
        finally { File.Delete(file); }
    }

    [Fact]
    public void InvalidConfigUsesWindows()
    {
        var file = Path.GetTempFileName();
        try
        {
            var p = Preferences.Load(file);
            Assert.False(p.Local);
            Assert.False(p.AssistantAlertsEnabled);
            Assert.False(p.ShowAssistantButton);
            Assert.False(p.AssistantShortcutEnabled);
            Assert.True(p.SoundsEnabled);
            Assert.Equal("es-ES", p.Language);
        }
        finally { File.Delete(file); }
    }

    [Fact]
    public void WhisperRequiresBothFilesAndOptIn()
    {
        var dir = Directory.CreateTempSubdirectory();
        try
        {
            var p = new Preferences
            {
                Cli = Path.Combine(dir.FullName, "whisper-cli.exe"),
                Model = Path.Combine(dir.FullName, "model.bin")
            };
            File.WriteAllText(p.Cli, "");
            p.Local = true;
            Assert.False(p.Ready());
            File.WriteAllText(p.Model, "");
            Assert.True(p.Ready());
            p.Local = false;
            Assert.False(p.Ready());
        }
        finally { dir.Delete(true); }
    }

    [Fact]
    public void ParityPreferencesRoundTripAndSanitizeLanguage()
    {
        var file = Path.GetTempFileName();
        try
        {
            var original = new Preferences
            {
                Language = "en-US",
                SoundsEnabled = false,
                AssistantAlertsEnabled = true,
                AssistantAlertUrl = AssistantNotifier.DefaultEndpoint,
                ShowAssistantButton = true,
                AssistantShortcutEnabled = true
            };
            original.SetShortcut(ShortcutMode.HoldControlSpace);
            File.WriteAllText(file, System.Text.Json.JsonSerializer.Serialize(original));

            var loaded = Preferences.Load(file);
            Assert.Equal("en-US", loaded.Language);
            Assert.Equal("en", loaded.WhisperLanguageCode());
            Assert.False(loaded.SoundsEnabled);
            Assert.Equal(ShortcutMode.HoldControlSpace, loaded.EffectiveShortcut());
            Assert.True(loaded.AssistantAlertsEnabled);
            Assert.Equal(AssistantNotifier.DefaultEndpoint, loaded.AssistantAlertUrl);
            Assert.True(loaded.ShowAssistantButton);
            Assert.True(loaded.AssistantShortcutEnabled);

            original.Language = "fr-FR";
            File.WriteAllText(file, System.Text.Json.JsonSerializer.Serialize(original));
            Assert.Equal("es-ES", Preferences.Load(file).Language);
        }
        finally { File.Delete(file); }
    }
}
