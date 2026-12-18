using System;
using System.IO;

namespace Dictado;

public enum Gesture { None, Dictate, Read }

public sealed class Taps
{
    int count;
    long last;
    bool down, chord;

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
    long lastDown;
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
        lines = text.Split(['\r','\n'], StringSplitOptions.TrimEntries | StringSplitOptions.RemoveEmptyEntries);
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
        File.WriteAllText(path, Points.ToString());
    }
}
