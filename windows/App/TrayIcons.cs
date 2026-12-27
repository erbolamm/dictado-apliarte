using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;

namespace Dictado;

enum TrayVisualState
{
    Idle,
    Recording,
    Processing,
    Speaking,
    Downloading
}

sealed class TrayIconSet : IDisposable
{
    readonly Dictionary<TrayVisualState, Icon> icons = new();

    public TrayIconSet()
    {
        icons[TrayVisualState.Idle] = Render(Color.FromArgb(255, 74, 222, 128), Color.FromArgb(255, 94, 206, 245));
        icons[TrayVisualState.Recording] = Render(Color.FromArgb(255, 250, 77, 97), Color.FromArgb(255, 250, 77, 97));
        icons[TrayVisualState.Processing] = Render(Color.FromArgb(255, 251, 146, 60), Color.FromArgb(255, 251, 146, 60));
        icons[TrayVisualState.Speaking] = Render(Color.FromArgb(255, 45, 212, 191), Color.FromArgb(255, 45, 212, 191));
        icons[TrayVisualState.Downloading] = Render(Color.FromArgb(255, 94, 206, 245), Color.FromArgb(255, 94, 206, 245));
    }

    public Icon Get(TrayVisualState state) => icons[state];

    public static string TooltipFor(TrayVisualState state, string? detail = null)
    {
        string text = state switch
        {
            TrayVisualState.Recording => "Dictado ApliArte — Escuchando…",
            TrayVisualState.Processing => "Dictado ApliArte — Transcribiendo…",
            TrayVisualState.Speaking => "Dictado ApliArte — Leyendo portapapeles…",
            TrayVisualState.Downloading => string.IsNullOrWhiteSpace(detail)
                ? "Dictado ApliArte — Descargando modelo…"
                : $"Dictado ApliArte — {detail}",
            _ => "Dictado ApliArte — Listo"
        };
        // NotifyIcon.Text has a hard 63-character limit in WinForms.
        return text.Length <= 63 ? text : text[..62] + "…";
    }

    static Icon Render(Color centerColor, Color ringColor)
    {
        using var bmp = new Bitmap(32, 32);
        using (var g = Graphics.FromImage(bmp))
        {
            g.SmoothingMode = SmoothingMode.AntiAlias;
            g.Clear(Color.Transparent);
            using var bg = new SolidBrush(Color.FromArgb(255, 20, 22, 34));
            g.FillEllipse(bg, 1, 1, 30, 30);
            using var pen = new Pen(ringColor, 2.5f);
            g.DrawEllipse(pen, 2.5f, 2.5f, 27, 27);
            using var dot = new SolidBrush(centerColor);
            g.FillEllipse(dot, 9, 9, 14, 14);
        }

        nint handle = bmp.GetHicon();
        try
        {
            using var raw = Icon.FromHandle(handle);
            return (Icon)raw.Clone();
        }
        finally
        {
            Native.DestroyIcon(handle);
        }
    }

    public void Dispose()
    {
        foreach (var icon in icons.Values) icon.Dispose();
        icons.Clear();
    }
}
