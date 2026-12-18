using System;
using System.IO;
using System.Linq;
using System.Net.Http;
using System.Net.Http.Json;
using System.Speech.Recognition;
using System.Speech.Synthesis;
using System.Text;
using System.Threading;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Threading;

namespace Dictado;

sealed class Program
{
    [STAThread]
    static int Main(string[] args)
    {
        using var mutex = new Mutex(true, "Local\\DictadoApliArte", out bool first);
        if (!first) return 2;
        var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
        SynchronizationContext.SetSynchronizationContext(new DispatcherSynchronizationContext(app.Dispatcher));
        var program = new Program();
        program.Setup();
        using var keyboard = new Native(app.Dispatcher, program.Handle);
        if (args.Contains("--self-test")) app.Dispatcher.InvokeAsync(program.CheckOverlay);
        int code = app.Run();
        program.engine?.Dispose();
        program.voice.Dispose();
        return code;
    }

    void CheckOverlay()
    {
        voice.SetOutputToNull();
        reader.Start("Primero\nSegundo");
        Speak();
        bubble.UpdateLayout();
        bool ok = pill.IsVisible && bubble.IsVisible && !pill.IsActive && !bubble.IsActive
            && title.Text == "Leyendo    1/2" && body.Text == "Primero";
        Move(1);
        ok &= body.Text == "Segundo" && !next.IsEnabled;
        Stop();
        Application.Current.Shutdown(ok && !bubble.IsVisible ? 0 : 1);
    }

    readonly Playback reader = new();
    readonly SpeechSynthesizer voice = new();
    readonly ReadingFont font = new(Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "DictadoApliArte.font"));
    readonly StackPanel bar = Row(), controls = Row(), header = Row();
    readonly StackPanel content = new();
    readonly TextBlock status = Label(), title = Label(), body = Label();
    readonly ScrollViewer scroll = new();
    readonly ProgressBar meter = new() { Width = 42, Height = 6, Foreground = Brushes.Turquoise };
    readonly DispatcherTimer pending = new() { Interval = TimeSpan.FromMilliseconds(400) };
    Window pill = null!, bubble = null!;
    Button previous = null!, pause = null!, next = null!, smaller = null!, larger = null!;
    Prompt? prompt;
    SpeechRecognitionEngine? engine;
    readonly StringBuilder result = new();
    nint target;
    bool stopping;

    static StackPanel Row() => new() { Orientation = Orientation.Horizontal };
    static TextBlock Label() => new()
    {
        Foreground = Brushes.WhiteSmoke, VerticalAlignment = VerticalAlignment.Center,
        Margin = new Thickness(6, 3, 6, 3), FontSize = 14
    };

    static Button Add(Panel row, string symbol, string hint, Action click)
    {
        var b = new Button
        {
            Content = symbol, ToolTip = hint, Focusable = false, MinWidth = 30,
            Background = Brushes.DarkSlateGray, Foreground = Brushes.White,
            BorderThickness = new Thickness(0), Margin = new Thickness(2), Padding = new Thickness(5,4,5,4)
        };
        b.Click += (_, _) => click();
        row.Children.Add(b);
        return b;
    }

    static Window Overlay(UIElement child, double radius)
    {
        var w = new Window
        {
            WindowStyle = WindowStyle.None, ResizeMode = ResizeMode.NoResize,
            ShowActivated = false, ShowInTaskbar = false, Topmost = true,
            AllowsTransparency = true, Background = Brushes.Transparent,
            SizeToContent = SizeToContent.WidthAndHeight,
            Content = new Border
            {
                Background = new SolidColorBrush(Color.FromArgb(245, 20, 24, 28)),
                CornerRadius = new CornerRadius(radius), Padding = new Thickness(12, 7, 12, 7),
                BorderBrush = Brushes.Teal, BorderThickness = new Thickness(1), Child = child
            }
        };
        w.SourceInitialized += (_, _) => Native.NoActivate(w);
        return w;
    }

    void Place()
    {
        var area = SystemParameters.WorkArea;
        pill.Left = area.Left + (area.Width - pill.ActualWidth) / 2;
        pill.Top = area.Bottom - pill.ActualHeight - 24;
        bubble.Left = area.Left + (area.Width - bubble.ActualWidth) / 2;
        bubble.Top = pill.Top - bubble.ActualHeight - 10;
    }

    void Setup()
    {
        pill = Overlay(bar, 25);
        bubble = Overlay(content, 16);
        pill.SizeChanged += (_, _) => Place();
        bubble.SizeChanged += (_, _) => Place();
        bar.Children.Add(meter);
        bar.Children.Add(status);
        bar.Children.Add(controls);
        previous = Add(controls, "⏮", "Párrafo anterior", () => Move(-1));
        pause = Add(controls, "Ⅱ", "Pausar o continuar", Toggle);
        next = Add(controls, "⏭", "Párrafo siguiente", () => Move(1));
        Add(controls, "■", "Detener", Stop);
        Add(bar, "×", "Salir de Dictado ApliArte", () => Application.Current.Shutdown());
        title.Foreground = Brushes.Turquoise;
        header.Children.Add(title);
        smaller = Add(header, "A−", "Reducir letra", () => Resize(-2));
        larger = Add(header, "A+", "Ampliar letra", () => Resize(2));
        content.Children.Add(header);
        body.TextWrapping = TextWrapping.Wrap;
        scroll.Content = body;
        scroll.MaxHeight = SystemParameters.WorkArea.Height * 0.48;
        scroll.VerticalScrollBarVisibility = ScrollBarVisibility.Auto;
        content.Children.Add(scroll);
        Resize(0);
        pending.Tick += (_, _) => { pending.Stop(); Dictate(); };
        voice.SpeakCompleted += (_, e) =>
        {
            if (e.Prompt != prompt || e.Cancelled) return;
            if (e.Error != null) { Stop(); Status("Error de voz"); return; }
            reader.FinishParagraph();
            Speak();
        };
        var spanish = voice.GetInstalledVoices().Where(v => v.Enabled)
            .Select(v => v.VoiceInfo).OrderByDescending(v => v.Culture.Name == "es-ES")
            .FirstOrDefault(v => v.Culture.TwoLetterISOLanguageName == "es");
        if (spanish != null) voice.SelectVoice(spanish.Name);
        Refresh();
        pill.Show();
    }

    void Resize(int delta)
    {
        if (delta != 0) font.Change(delta);
        body.FontSize = font.Points * 96d / 72;
        content.Width = Math.Min(SystemParameters.WorkArea.Width - 40, 360 + Math.Max(0, font.Points - 15) * 14);
        smaller.IsEnabled = font.Points > 13;
        larger.IsEnabled = font.Points < 28;
    }

    void Status(string text)
    {
        status.Text = text;
        meter.Visibility = engine == null ? Visibility.Collapsed : Visibility.Visible;
    }

    void Refresh()
    {
        controls.Visibility = reader.Active ? Visibility.Visible : Visibility.Collapsed;
        if (!reader.Active)
        {
            bubble.Hide();
            Status("●  Ctrl derecho ×2 dictar · ×3 leer");
            return;
        }
        Status(reader.Paused ? "En pausa" : "Leyendo");
        title.Text = $"{status.Text}    {reader.Index + 1}/{reader.Count}";
        body.Text = reader.Current;
        previous.IsEnabled = reader.Index > 0;
        next.IsEnabled = reader.Index + 1 < reader.Count;
        pause.Content = reader.Paused ? "▶" : "Ⅱ";
        bubble.Show();
    }

    void Toggle()
    {
        reader.Toggle();
        if (reader.Paused) voice.Pause(); else voice.Resume();
        Refresh();
    }

    void Move(int delta)
    {
        if (reader.Move(delta)) Speak();
    }

    void Stop()
    {
        reader.Stop();
        Speak();
    }

    void Speak()
    {
        prompt = null;
        voice.SpeakAsyncCancelAll();
        if (voice.State == SynthesizerState.Paused) voice.Resume();
        if (reader.Active) prompt = voice.SpeakAsync(reader.Current);
        Refresh();
        scroll.ScrollToTop();
    }

    void Handle(Gesture gesture)
    {
        pending.Stop();
        if (gesture == Gesture.Dictate) { pending.Start(); return; }
        CancelCapture();
        try
        {
            reader.Start(Clipboard.GetText());
            Speak();
            if (!reader.Active) Status("Portapapeles vacío");
        }
        catch (Exception) { Stop(); Status("No se pudo leer el portapapeles"); }
    }

    void CancelCapture()
    {
        var old = engine;
        engine = null;
        stopping = false;
        old?.Dispose();
    }

    void Dictate()
    {
        if (stopping) return;
        if (reader.Active) Stop();
        try
        {
            if (engine != null)
            {
                stopping = true;
                Status("Procesando…");
                engine.RecognizeAsyncStop();
                return;
            }
            target = Native.GetForegroundWindow();
            var info = SpeechRecognitionEngine.InstalledRecognizers()
                .OrderByDescending(r => r.Culture.Name == "es-ES")
                .FirstOrDefault(r => r.Culture.TwoLetterISOLanguageName == "es");
            if (info == null) { Status("Instala reconocimiento de voz en español"); return; }
            var capture = engine = new SpeechRecognitionEngine(info);
            result.Clear();
            meter.Value = 0;
            capture.LoadGrammar(new DictationGrammar());
            capture.SetInputToDefaultAudioDevice();
            capture.AudioLevelUpdated += (_, e) =>
            {
                if (engine == capture) meter.Value = e.AudioLevel;
            };
            capture.SpeechRecognized += (_, e) =>
            {
                if (engine == capture) result.Append(e.Result.Text).Append(' ');
            };
            capture.RecognizeCompleted += (_, e) =>
            {
                if (engine != capture) return;
                CancelCapture();
                if (e.Error != null) { AudioError(); return; }
                var text = result.ToString().Trim();
                if (text.Length == 0) { Status("Sin voz reconocida"); return; }
                try
                {
                    var original = Clipboard.GetDataObject();
                    var snapshot = new DataObject();
                    if (original != null)
                        foreach (var format in original.GetFormats(false))
                            if (original.GetData(format, false) is object value)
                                snapshot.SetData(format, value, false);
                    Clipboard.SetText(text);
                    var sequence = Native.GetClipboardSequenceNumber();
                    if (target == 0 || Native.GetForegroundWindow() != target || !Native.Paste())
                        Status("Texto copiado · Ctrl+V");
                    else
                    {
                        Refresh();
                        RestoreClipboard(snapshot, sequence);
                    }
                }
                catch (Exception) { Status("Portapapeles ocupado"); }
            };
            capture.RecognizeAsync(RecognizeMode.Multiple);
            Status("Escuchando…");
        }
        catch (Exception) { CancelCapture(); AudioError(); }
    }

    static async void RestoreClipboard(DataObject snapshot, uint sequence)
    {
        await System.Threading.Tasks.Task.Delay(700);
        if (sequence == 0 || Native.GetClipboardSequenceNumber() != sequence) return;
        try
        {
            if (snapshot.GetFormats(false).Length == 0) Clipboard.Clear();
            else Clipboard.SetDataObject(snapshot, true);
        }
        catch (System.Runtime.InteropServices.ExternalException) { }
    }

    void AudioError()
    {
        Status("Revisa el micrófono y los permisos");
        _ = Alert();
    }

    static async System.Threading.Tasks.Task Alert()
    {
        if (!Uri.TryCreate(Environment.GetEnvironmentVariable("DICTADO_ALERT_URL"), UriKind.Absolute, out var url)
            || url.Scheme is not ("http" or "https") || url.UserInfo.Length != 0
            || url.Host is not ("127.0.0.1" or "[::1]" or "localhost")) return;
        using var client = new HttpClient(new HttpClientHandler { AllowAutoRedirect = false, UseProxy = false })
            { Timeout = TimeSpan.FromSeconds(3) };
        try
        {
            using var response = await client.PostAsJsonAsync(url, new
            {
                nodo = "windows", modulo = "dictado-apliarte", tipo = "microfono", nivel = "aviso",
                mensaje = "Revisa el micrófono y los permisos", timestamp = DateTime.UtcNow
            });
        }
        catch (HttpRequestException) { }
        catch (OperationCanceledException) { }
    }
}
