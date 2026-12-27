using System;
using System.IO;
using System.Linq;
using System.Speech.Recognition;
using System.Speech.Synthesis;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Shapes;
using System.Windows.Threading;
using IOPath = System.IO.Path;

namespace Dictado;

sealed partial class Program
{
    readonly bool selfTest;
    readonly string configPath;
    readonly string fontPath;
    readonly Preferences options;
    readonly ReadingFont font;
    readonly WhisperPathResolver resolver;
    readonly AssistantNotifier notifier = new();
    readonly LaunchAtLoginManager launchAtLogin = new(new WindowsStartupRegistry());

    Program(bool selfTest)
    {
        this.selfTest = selfTest;
        string appData = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        if (selfTest)
        {
            string tempDir = Directory.CreateTempSubdirectory("DictadoSelfTest-").FullName;
            configPath = IOPath.Combine(tempDir, "DictadoApliArte.json");
            fontPath = IOPath.Combine(tempDir, "DictadoApliArte.font");
        }
        else
        {
            configPath = IOPath.Combine(appData, "DictadoApliArte.json");
            fontPath = IOPath.Combine(appData, "DictadoApliArte.font");
        }

        options = Preferences.Load(configPath);
        font = new ReadingFont(fontPath);
        resolver = new WhisperPathResolver(
            WhisperPathResolver.DefaultModelsDirectory,
            extraCliDirectories:
            [
                AppContext.BaseDirectory,
                IOPath.Combine(appData, "DictadoApliArte"),
                IOPath.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), ".local", "bin")
            ]);
    }

    [STAThread]
    static int Main(string[] args)
    {
        bool isSelfTest = args.Contains("--self-test");
        using var mutex = new Mutex(true, isSelfTest ? "DictadoOverlayTest" : "Local\\DictadoApliArte", out bool first);
        if (!first) return 2;

        var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
        SynchronizationContext.SetSynchronizationContext(new DispatcherSynchronizationContext(app.Dispatcher));
        var program = new Program(isSelfTest);
        program.Setup();
        using var keyboard = new Native(app.Dispatcher, program.Handle, program.options, program.IsDictating);
        if (isSelfTest) app.Dispatcher.InvokeAsync(program.CheckOverlay);
        int code = app.Run();
        program.CleanupOnExit();
        return code;
    }

    void CleanupOnExit()
    {
        CancelDownload();
        CancelCapture();
        tray.Visible = false;
        tray.Dispose();
        trayIcons.Dispose();
        voice.Dispose();
        if (selfTest)
        {
            try
            {
                var dir = IOPath.GetDirectoryName(configPath);
                if (!string.IsNullOrEmpty(dir) && Directory.Exists(dir)) Directory.Delete(dir, true);
            }
            catch (IOException) { }
        }
    }

    void CheckOverlay()
    {
        voice.SetOutputToNull();
        reader.Start("Primero\nSegundo");
        Speak();
        bubble.UpdateLayout();

        bool ok = pill.IsVisible && bubble.IsVisible && !pill.IsActive && !bubble.IsActive
            && bubbleStatus.Text == "Leyendo"
            && bubbleProgress.Text == "1/2"
            && body.Text == "Primero"
            && speaker.Visibility == Visibility.Collapsed
            && controls.Visibility == Visibility.Visible;

        Toggle();
        ok &= bubbleStatus.Text == "En pausa" && reader.Paused;
        Toggle();
        ok &= bubbleStatus.Text == "Leyendo" && !reader.Paused;

        int initialFont = font.Points;
        Resize(2);
        ok &= font.Points == initialFont + 2;
        Resize(-2);
        ok &= font.Points == initialFont;

        CycleSpeed();
        ok &= speedButton.Content?.ToString() == "2";
        CycleSpeed();
        ok &= speedButton.Content?.ToString() == "3";
        CycleSpeed();
        ok &= speedButton.Content?.ToString() == "1";

        Move(1);
        ok &= body.Text == "Segundo" && bubbleProgress.Text == "2/2" && !next.IsEnabled && previous.IsEnabled;

        Stop();
        ok &= !bubble.IsVisible && controls.Visibility == Visibility.Collapsed && speaker.Visibility == Visibility.Visible;
        Application.Current.Shutdown(ok ? 0 : 1);
    }

    readonly Playback reader = new();
    readonly SpeechSynthesizer voice = new();
    readonly StackPanel bar = Row(), controls = Row();
    readonly Grid bubbleHeader = new();
    readonly StackPanel content = new();
    readonly TextBlock status = Label(), bubbleStatus = Label(), bubbleProgress = Label(), body = Label();
    readonly Ellipse statusDot = new() { Width = 8, Height = 8, Margin = new Thickness(2, 0, 6, 0), VerticalAlignment = VerticalAlignment.Center };
    readonly Ellipse bubbleDot = new() { Width = 6, Height = 6, Margin = new Thickness(0, 0, 6, 0), VerticalAlignment = VerticalAlignment.Center };
    readonly ScrollViewer scroll = new();
    readonly ProgressBar meter = new() { Width = 42, Height = 6, Foreground = Brushes.Turquoise, Margin = new Thickness(4, 0, 4, 0), VerticalAlignment = VerticalAlignment.Center };
    readonly DispatcherTimer pending = new() { Interval = TimeSpan.FromMilliseconds(400) };
    readonly DispatcherTimer transientNotice = new() { Interval = TimeSpan.FromSeconds(3) };
    Window pill = null!, bubble = null!;
    Border pillBorder = null!, bubbleBorder = null!;
    Button previous = null!, pause = null!, next = null!, smaller = null!, larger = null!;
    Prompt? prompt;
    SpeechRecognitionEngine? engine;
    readonly StringBuilder result = new();
    nint target;
    bool stopping, verifyingModel;

    bool IsDictating() => engine != null || whisper != null;

    static StackPanel Row() => new() { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
    static TextBlock Label() => new()
    {
        Foreground = Brushes.WhiteSmoke,
        VerticalAlignment = VerticalAlignment.Center,
        Margin = new Thickness(5, 3, 5, 3),
        FontSize = 13.5
    };

    static Button Add(Panel row, string symbol, string hint, Action click)
    {
        var b = new Button
        {
            Content = symbol,
            ToolTip = hint,
            Focusable = false,
            MinWidth = 28,
            Background = Brushes.Transparent,
            Foreground = Accent,
            BorderThickness = new Thickness(0),
            Margin = new Thickness(1.5),
            Padding = new Thickness(5, 3, 5, 3)
        };
        b.Click += (_, _) => click();
        row.Children.Add(b);
        return b;
    }

    static (Window Window, Border Frame) Overlay(UIElement child, double radius)
    {
        var border = new Border
        {
            Background = new SolidColorBrush(Color.FromArgb(242, 20, 22, 34)),
            CornerRadius = new CornerRadius(radius),
            Padding = new Thickness(11, 6, 11, 6),
            BorderBrush = IdleBorderBrush,
            BorderThickness = new Thickness(1.2),
            Child = child
        };
        var w = new Window
        {
            WindowStyle = WindowStyle.None,
            ResizeMode = ResizeMode.NoResize,
            ShowActivated = false,
            ShowInTaskbar = false,
            Topmost = true,
            AllowsTransparency = true,
            Background = Brushes.Transparent,
            SizeToContent = SizeToContent.WidthAndHeight,
            Content = border
        };
        w.SourceInitialized += (_, _) => Native.NoActivate(w);
        return (w, border);
    }

    void Place()
    {
        var area = SystemParameters.WorkArea;
        double x = options.X ?? area.Left + (area.Width - pill.ActualWidth) / 2;
        double y = options.Y ?? area.Bottom - pill.ActualHeight - 24;
        pill.Left = Math.Clamp(x, area.Left, Math.Max(area.Left, area.Right - pill.ActualWidth));
        pill.Top = Math.Clamp(y, area.Top, Math.Max(area.Top, area.Bottom - pill.ActualHeight));
        bubble.Left = Math.Clamp(pill.Left + (pill.ActualWidth - bubble.ActualWidth) / 2,
            area.Left + 8, Math.Max(area.Left + 8, area.Right - bubble.ActualWidth - 8));
        double above = pill.Top - bubble.ActualHeight - 10;
        bubble.Top = above >= area.Top + 8
            ? above
            : Math.Min(area.Bottom - bubble.ActualHeight - 8, pill.Top + pill.ActualHeight + 10);
    }

    void Setup()
    {
        (pill, pillBorder) = Overlay(bar, 22);
        (bubble, bubbleBorder) = Overlay(content, 14);
        pill.SizeChanged += (_, _) => Place();
        bubble.SizeChanged += (_, _) => Place();

        bar.Children.Add(statusDot);
        SetupControls();
        previous = Add(controls, "⏮", "Párrafo anterior", () => Move(-1));
        pause = Add(controls, "Ⅱ", "Pausar o continuar", Toggle);
        next = Add(controls, "⏭", "Párrafo siguiente", () => Move(1));
        Add(controls, "■", "Detener lectura", Stop);
        bar.Children.Add(controls);
        AddSpeedAndRightControls();

        // Reading bubble header: [dot] [status] --- [A-] [A+] [1/N]
        bubbleHeader.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        bubbleHeader.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var leftHeader = Row();
        bubbleStatus.FontWeight = FontWeights.SemiBold;
        bubbleStatus.FontSize = 12;
        bubbleStatus.Margin = new Thickness(0, 2, 8, 2);
        leftHeader.Children.Add(bubbleDot);
        leftHeader.Children.Add(bubbleStatus);
        Grid.SetColumn(leftHeader, 0);
        bubbleHeader.Children.Add(leftHeader);

        var rightHeader = Row();
        smaller = MakeBubbleFontButton("A−", "Reducir tamaño de letra", () => Resize(-2));
        larger = MakeBubbleFontButton("A+", "Aumentar tamaño de letra", () => Resize(2));
        rightHeader.Children.Add(smaller);
        rightHeader.Children.Add(larger);
        bubbleProgress.FontSize = 12;
        bubbleProgress.Foreground = new SolidColorBrush(Color.FromRgb(185, 195, 210));
        bubbleProgress.Margin = new Thickness(8, 2, 0, 2);
        rightHeader.Children.Add(bubbleProgress);
        Grid.SetColumn(rightHeader, 1);
        bubbleHeader.Children.Add(rightHeader);

        content.Children.Add(bubbleHeader);
        body.TextWrapping = TextWrapping.Wrap;
        body.Margin = new Thickness(0, 6, 0, 2);
        scroll.Content = body;
        scroll.MaxHeight = SystemParameters.WorkArea.Height * 0.48;
        scroll.VerticalScrollBarVisibility = ScrollBarVisibility.Auto;
        content.Children.Add(scroll);
        Resize(0);

        pending.Tick += (_, _) => { pending.Stop(); Dictate(); };
        transientNotice.Tick += (_, _) =>
        {
            transientNotice.Stop();
            if (!IsDictating() && !reader.Active && activeDownload == null)
                Status("");
        };

        voice.SpeakCompleted += (_, e) =>
        {
            if (e.Prompt != prompt || e.Cancelled) return;
            if (e.Error != null) { Stop(); ShowTransient("Error de voz"); return; }
            reader.FinishParagraph();
            Speak();
        };

        ApplySpeechPreferences();
        SyncSpeedButton();
        Refresh();
        pill.Show();
        if (!selfTest) _ = InitializeWhisperBackgroundAsync();
    }

    static Button MakeBubbleFontButton(string label, string hint, Action click)
    {
        var b = new Button
        {
            Content = label,
            ToolTip = hint,
            Focusable = false,
            MinWidth = 26,
            Height = 22,
            FontSize = 11,
            FontWeight = FontWeights.SemiBold,
            Background = new SolidColorBrush(Color.FromArgb(36, 255, 255, 255)),
            Foreground = Brushes.WhiteSmoke,
            BorderThickness = new Thickness(0),
            Margin = new Thickness(2, 0, 2, 0),
            Padding = new Thickness(5, 1, 5, 1)
        };
        b.Click += (_, _) => click();
        return b;
    }

    void ApplySpeechPreferences()
    {
        voice.Rate = options.Rate;
        var installed = Voices();
        if (!string.IsNullOrWhiteSpace(options.Voice) && installed.Contains(options.Voice))
        {
            voice.SelectVoice(options.Voice);
            return;
        }
        var spanish = voice.GetInstalledVoices().Where(v => v.Enabled)
            .Select(v => v.VoiceInfo)
            .OrderByDescending(v => v.Culture.Name.Equals("es-ES", StringComparison.OrdinalIgnoreCase))
            .FirstOrDefault(v => v.Culture.TwoLetterISOLanguageName.Equals("es", StringComparison.OrdinalIgnoreCase));
        if (spanish != null) voice.SelectVoice(spanish.Name);
    }

    void Resize(int delta)
    {
        if (delta != 0) font.Change(delta);
        body.FontSize = font.Points * 96d / 72;
        body.LineHeight = body.FontSize * 1.35;
        double preferred = Math.Min(520, 360 + Math.Max(0, font.Points - 15) * 14);
        content.Width = Math.Min(SystemParameters.WorkArea.Width - 40, preferred);
        smaller.IsEnabled = font.Points > 13;
        larger.IsEnabled = font.Points < 28;
        smaller.Opacity = smaller.IsEnabled ? 1.0 : 0.4;
        larger.Opacity = larger.IsEnabled ? 1.0 : 0.4;
    }

    void ShowTransient(string text)
    {
        transientNotice.Stop();
        Status(text);
        if (!IsDictating() && !reader.Active && activeDownload == null)
            transientNotice.Start();
    }

    void Status(string text)
    {
        status.Text = text;
        status.Visibility = string.IsNullOrEmpty(text) ? Visibility.Collapsed : Visibility.Visible;

        bool recording = IsDictating() && !stopping;
        bool processing = IsDictating() && stopping;
        bool speaking = reader.Active;
        bool downloading = activeDownload != null;

        mic.BeginAnimation(UIElement.OpacityProperty, recording ? pulse : null);
        statusDot.BeginAnimation(UIElement.OpacityProperty, recording ? pulse : null);
        mic.Foreground = IsDictating() ? RecordingBrush : Accent;
        meter.Visibility = engine != null ? Visibility.Visible : Visibility.Collapsed;

        // Compact macOS-parity visibility while recording vs reading vs idle.
        speaker.Visibility = (IsDictating() || speaking) ? Visibility.Collapsed : Visibility.Visible;
        controls.Visibility = (!IsDictating() && speaking) ? Visibility.Visible : Visibility.Collapsed;
        speedButton.Visibility = IsDictating() ? Visibility.Collapsed : Visibility.Visible;
        settingsButton.Visibility = IsDictating() ? Visibility.Collapsed : Visibility.Visible;
        assistantButton.Visibility = (!IsDictating() && options.AssistantAlertsEnabled && options.ShowAssistantButton)
            ? Visibility.Visible
            : Visibility.Collapsed;

        if (recording)
        {
            statusDot.Fill = RecordingBrush;
            pillBorder.BorderBrush = RecordingBorderBrush;
        }
        else if (processing)
        {
            statusDot.Fill = ProcessingBrush;
            pillBorder.BorderBrush = ProcessingBorderBrush;
        }
        else if (speaking)
        {
            var brush = reader.Paused ? PausedBrush : SpeakingBrush;
            statusDot.Fill = brush;
            pillBorder.BorderBrush = reader.Paused ? PausedBorderBrush : SpeakingBorderBrush;
        }
        else if (downloading)
        {
            statusDot.Fill = Accent;
            pillBorder.BorderBrush = IdleBorderBrush;
        }
        else if (!string.IsNullOrEmpty(text))
        {
            statusDot.Fill = ProcessingBrush;
            pillBorder.BorderBrush = ProcessingBorderBrush;
        }
        else
        {
            statusDot.Fill = ReadyBrush;
            pillBorder.BorderBrush = IdleBorderBrush;
        }

        UpdateTrayVisualState(recording, processing, speaking, downloading);
    }

    void Refresh()
    {
        if (!reader.Active)
        {
            bubble.Hide();
            if (!IsDictating() && activeDownload == null)
                Status("");
            else
                Status(status.Text);
            return;
        }

        string label = reader.Paused ? "En pausa" : "Leyendo";
        var brush = reader.Paused ? PausedBrush : SpeakingBrush;
        bubbleDot.Fill = brush;
        bubbleStatus.Text = label;
        bubbleStatus.Foreground = brush;
        bubbleProgress.Text = $"{reader.Index + 1}/{reader.Count}";
        bubbleBorder.BorderBrush = reader.Paused ? PausedBorderBrush : SpeakingBorderBrush;
        body.Text = reader.Current;

        previous.IsEnabled = reader.Index > 0;
        next.IsEnabled = reader.Index + 1 < reader.Count;
        previous.Opacity = previous.IsEnabled ? 1.0 : 0.4;
        next.Opacity = next.IsEnabled ? 1.0 : 0.4;
        pause.Content = reader.Paused ? "▶" : "Ⅱ";
        pause.ToolTip = reader.Paused ? "Reanudar lectura" : "Pausar lectura";

        Status("");
        bubble.Show();
        Place();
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
        switch (gesture)
        {
            case Gesture.Dictate:
                pending.Start();
                return;
            case Gesture.PushToTalkStart:
                if (!IsDictating()) Dictate();
                return;
            case Gesture.PushToTalkStop:
                if (IsDictating() && !stopping) Dictate();
                return;
            case Gesture.Cancel:
                if (IsDictating())
                {
                    CancelCapture();
                    AudioCues.PlayStop(options.SoundsEnabled);
                    ShowTransient("Dictado cancelado");
                }
                return;
            case Gesture.NotifyAssistant:
                _ = NotifyAssistantDesktopPopupAsync("atajo_teclado");
                return;
            case Gesture.Read:
                ReadClipboard();
                return;
        }
    }

    void ReadClipboard()
    {
        if (IsDictating())
        {
            CancelCapture();
            AudioCues.PlayStop(options.SoundsEnabled);
        }
        try
        {
            reader.Start(Clipboard.GetText());
            Speak();
            if (!reader.Active) ShowTransient("Portapapeles vacío");
        }
        catch (Exception)
        {
            Stop();
            ShowTransient("No se pudo leer el portapapeles");
        }
    }

    void CancelCapture()
    {
        whisper?.Dispose();
        whisper = null;
        var old = engine;
        engine = null;
        stopping = false;
        old?.Dispose();
    }

    void Insert(string text)
    {
        if (text.Length == 0) { ShowTransient("Sin voz reconocida"); return; }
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
                ShowTransient("Texto copiado · Ctrl+V");
            else
            {
                Refresh();
                RestoreClipboard(snapshot, sequence);
            }
        }
        catch (Exception) { ShowTransient("Portapapeles ocupado"); }
    }

    async void Dictate()
    {
        if (stopping || verifyingModel) return;
        if (reader.Active) Stop();
        try
        {
            if (whisper is Whisper recording)
            {
                stopping = true;
                AudioCues.PlayStop(options.SoundsEnabled);
                Status("Transcribiendo…");
                try
                {
                    string? cliPath = resolver.ResolveCli(options.Cli);
                    var modelCheck = await Task.Run(() => resolver.ResolveModelWithDiagnostics(options.Model));
                    if (whisper != recording) return;
                    if (cliPath == null || modelCheck.ModelPath == null)
                    {
                        CancelCapture();
                        ShowTransient(modelCheck.CorruptedCatalogModel
                            ? "Modelo Whisper corrupto (SHA-256 inválido) · descárgalo de nuevo"
                            : "Falta modelo Whisper o whisper-cli.exe · revisa Ajustes");
                        return;
                    }
                    var text = await recording.Finish(cliPath, modelCheck.ModelPath, options.WhisperLanguageCode());
                    if (whisper != recording) return;
                    CancelCapture();
                    Insert(text);
                }
                catch (Exception)
                {
                    if (whisper != recording) return;
                    CancelCapture();
                    ShowTransient("Error de Whisper · revisa el modelo");
                }
                return;
            }
            if (engine != null)
            {
                stopping = true;
                AudioCues.PlayStop(options.SoundsEnabled);
                Status("Procesando…");
                engine.RecognizeAsyncStop();
                return;
            }

            target = Native.GetForegroundWindow();
            if (options.Local)
            {
                string? cliPath = resolver.ResolveCli(options.Cli);
                if (cliPath != null)
                {
                    verifyingModel = true;
                    Status("Verificando modelo…");
                    ModelResolutionResult modelCheck;
                    try
                    {
                        modelCheck = await Task.Run(() => resolver.ResolveModelWithDiagnostics(options.Model));
                    }
                    finally
                    {
                        verifyingModel = false;
                    }

                    if (modelCheck.ModelPath != null)
                    {
                        whisper = new Whisper();
                        whisper.Start();
                        AudioCues.PlayStart(options.SoundsEnabled);
                        Status("Escuchando · Whisper");
                        return;
                    }

                    ShowTransient(modelCheck.CorruptedCatalogModel
                        ? "Modelo Whisper corrupto (SHA-256 inválido) · descárgalo en Ajustes"
                        : "Falta modelo Whisper · descárgalo en Ajustes o bandeja");
                    return;
                }
            }

            string targetLang = options.Language;
            string twoLetter = targetLang.StartsWith("en", StringComparison.OrdinalIgnoreCase) ? "en" : "es";
            var info = SpeechRecognitionEngine.InstalledRecognizers()
                .OrderByDescending(r => r.Culture.Name.Equals(targetLang, StringComparison.OrdinalIgnoreCase))
                .FirstOrDefault(r => r.Culture.TwoLetterISOLanguageName.Equals(twoLetter, StringComparison.OrdinalIgnoreCase));
            if (info == null)
            {
                ShowTransient(twoLetter == "en"
                    ? "Instala reconocimiento de voz en inglés o configura Whisper"
                    : "Instala reconocimiento de voz en español o configura Whisper");
                return;
            }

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
                Insert(text);
            };
            capture.RecognizeAsync(RecognizeMode.Multiple);
            AudioCues.PlayStart(options.SoundsEnabled);
            Status(options.Local ? "Whisper sin configurar · Windows Speech" : "Escuchando…");
        }
        catch (Exception)
        {
            CancelCapture();
            AudioError();
        }
    }

    static async void RestoreClipboard(DataObject snapshot, uint sequence)
    {
        await Task.Delay(700);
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
        ShowTransient("Revisa el micrófono y los permisos");
        _ = SendMicrophoneAlertAsync();
    }

    async Task SendMicrophoneAlertAsync()
    {
        var endpoint = AssistantNotifier.ResolveConfiguredEndpoint(options);
        if (endpoint == null) return;
        var payload = AssistantNotifier.BuildMicrophoneErrorPayload();
        _ = await notifier.SendAsync(payload, endpoint);
    }

    async Task NotifyAssistantDesktopPopupAsync(string source)
    {
        var endpoint = AssistantNotifier.ResolveConfiguredEndpoint(options);
        if (endpoint == null)
        {
            ShowTransient("Activa los avisos a asistente-windows en Ajustes");
            return;
        }

        // Reads ONLY normal user-session foreground window info; never touches UAC Secure Desktop.
        var (title, process) = Native.GetNormalForegroundWindowInfo();
        var payload = AssistantNotifier.BuildDesktopPopupPayload(title, process, source);
        ShowTransient("Enviando aviso a asistente-windows…");
        bool delivered = await notifier.SendAsync(payload, endpoint);
        ShowTransient(delivered
            ? "Aviso enviado a asistente-windows"
            : "No se pudo contactar con asistente-windows");
    }
}
