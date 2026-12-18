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
}

public class SettingsTests
{
    [Theory]
    [InlineData(-20,-10)]
    [InlineData(20,10)]
    [InlineData(3,3)]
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
        }
        finally { File.Delete(file); }
    }

    [Fact]
    public void InvalidConfigUsesWindows()
    {
        var file = Path.GetTempFileName();
        try { Assert.False(Preferences.Load(file).Local); }
        finally { File.Delete(file); }
    }

    [Fact]
    public void WhisperRequiresBothFilesAndOptIn()
    {
        var dir = Directory.CreateTempSubdirectory();
        try
        {
            var p = new Preferences { Cli = Path.Combine(dir.FullName,"whisper-cli.exe"),
                Model = Path.Combine(dir.FullName,"model.bin") };
            File.WriteAllText(p.Cli,"");
            p.Local = true;
            Assert.False(p.Ready());
            File.WriteAllText(p.Model,"");
            Assert.True(p.Ready());
            p.Local = false;
            Assert.False(p.Ready());
        }
        finally { dir.Delete(true); }
    }
}
