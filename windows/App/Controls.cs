using System;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Animation;
using Forms = System.Windows.Forms;

namespace Dictado;

sealed partial class Program
{
    static readonly Brush Accent = new SolidColorBrush(Color.FromRgb(94, 206, 245));
    static readonly Brush Surface = new SolidColorBrush(Color.FromRgb(30, 34, 56));
    static readonly Brush MutedText = new SolidColorBrush(Color.FromRgb(170, 180, 200));
    static readonly Brush ReadyBrush = new SolidColorBrush(Color.FromRgb(74, 222, 128));
    static readonly Brush RecordingBrush = new SolidColorBrush(Color.FromRgb(250, 77, 97));
    static readonly Brush ProcessingBrush = new SolidColorBrush(Color.FromRgb(251, 146, 60));
    static readonly Brush SpeakingBrush = new SolidColorBrush(Color.FromRgb(45, 212, 191));
    static readonly Brush PausedBrush = new SolidColorBrush(Color.FromRgb(250, 204, 21));

    static readonly Brush IdleBorderBrush = new SolidColorBrush(Color.FromArgb(110, 94, 206, 245));
    static readonly Brush RecordingBorderBrush = new SolidColorBrush(Color.FromArgb(190, 250, 77, 97));
    static readonly Brush ProcessingBorderBrush = new SolidColorBrush(Color.FromArgb(175, 251, 146, 60));
    static readonly Brush SpeakingBorderBrush = new SolidColorBrush(Color.FromArgb(165, 45, 212, 191));
    static readonly Brush PausedBorderBrush = new SolidColorBrush(Color.FromArgb(165, 250, 204, 21));

    readonly Forms.NotifyIcon tray = new();
    readonly TrayIconSet trayIcons = new();
    readonly DoubleAnimation pulse = new(1, .35, TimeSpan.FromSeconds(.55))
        { AutoReverse = true, RepeatBehavior = RepeatBehavior.Forever };

    Button mic = null!, speaker = null!, speedButton = null!, assistantButton = null!, settingsButton = null!;
    Window? settings;
    Whisper? whisper;
    CancellationTokenSource? downloadCts;
    WhisperModelSpec? activeDownload;
    DownloadProgress? lastDownloadProgress;
    Action<DownloadProgress?>? settingsDownloadObserver;
    Action<string>? settingsNoticeObserver;
    Action? settingsModelsRefreshedObserver;
    System.Collections.Generic.HashSet<WhisperModelId> verifiedInstalledModels = [];
    string? verifiedActiveModelPath;

    async Task InitializeWhisperBackgroundAsync()
    {
        try
        {
            await Task.Run(() => WhisperModelDownloader.CleanupStalePartials(resolver.ModelsDirectory));
            await RefreshVerifiedModelsAsync();
        }
        catch (Exception) { }
    }

    async Task RefreshVerifiedModelsAsync()
    {
        string configured = options.Model;
        var (installedSet, activePath) = await Task.Run(() =>
            (resolver.InstalledModels(), resolver.ResolveModel(configured)));
        verifiedInstalledModels = installedSet;
        verifiedActiveModelPath = activePath;
        settingsModelsRefreshedObserver?.Invoke();
    }

    Button IconButton(string glyph, string hint, Action action)
    {
        var button = Add(bar, glyph, hint, action);
        button.FontFamily = new FontFamily("Segoe MDL2 Assets");
        button.FontSize = 15;
        return button;
    }

    bool Save()
    {
        try
        {
            var dir = Path.GetDirectoryName(configPath);
            if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);
            File.WriteAllText(configPath, System.Text.Json.JsonSerializer.Serialize(options));
            return true;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            ShowTransient("No se pudieron guardar los ajustes");
            return false;
        }
    }

    void TogglePill()
    {
        if (pill.IsVisible)
        {
            pill.Hide();
            bubble.Hide();
        }
        else
        {
            pill.Show();
            if (reader.Active) bubble.Show();
            Place();
        }
    }

    void SetupControls()
    {
        pill.MouseLeftButtonDown += (_, _) =>
        {
            pill.DragMove();
            options.X = pill.Left;
            options.Y = pill.Top;
            Place();
            Save();
        };

        mic = IconButton("\uE720", "Iniciar o detener dictado", Dictate);
        speaker = IconButton("\uE767", "Leer portapapeles en voz alta", () => Handle(Gesture.Read));

        var menu = new Forms.ContextMenuStrip();
        menu.Opening += (_, _) => RebuildTrayMenu(menu);
        tray.Text = TrayIconSet.TooltipFor(TrayVisualState.Idle);
        tray.Icon = trayIcons.Get(TrayVisualState.Idle);
        tray.ContextMenuStrip = menu;
        tray.DoubleClick += (_, _) => TogglePill();
        tray.Visible = true;
    }

    void AddSpeedAndRightControls()
    {
        speedButton = Add(bar, "1", "Velocidad de lectura (1/2/3)", CycleSpeed);
        speedButton.FontWeight = FontWeights.Bold;
        speedButton.FontSize = 12;
        speedButton.MinWidth = 22;

        bar.Children.Add(meter);
        bar.Children.Add(status);

        assistantButton = IconButton("\uEA8F", "Notificar ventana normal a asistente-windows (Ctrl+Alt+A)", () =>
            _ = NotifyAssistantDesktopPopupAsync("boton_pastilla"));
        assistantButton.Visibility = Visibility.Collapsed;

        settingsButton = IconButton("\uE713", "Ajustes de Dictado ApliArte", Settings);
    }

    void SyncSpeedButton()
    {
        var speed = SpeechSpeedPresets.FromSapiRate(options.Rate);
        speedButton.Content = SpeechSpeedPresets.Label(speed);
        speedButton.ToolTip = $"Velocidad de lectura: {SpeechSpeedPresets.Label(speed)} ({SpeechSpeedPresets.Description(speed)}). Haz clic para cambiar.";
    }

    void CycleSpeed()
    {
        var nextSpeed = SpeechSpeedPresets.Next(SpeechSpeedPresets.FromSapiRate(options.Rate));
        ApplySpeedPreset(nextSpeed);
    }

    void ApplySpeedPreset(SpeechSpeed speed)
    {
        options.Rate = SpeechSpeedPresets.ToSapiRate(speed);
        voice.Rate = options.Rate;
        SyncSpeedButton();
        Save();
    }

    void UpdateTrayVisualState(bool recording, bool processing, bool speaking, bool downloading)
    {
        TrayVisualState state = recording ? TrayVisualState.Recording
            : processing ? TrayVisualState.Processing
            : speaking ? TrayVisualState.Speaking
            : downloading ? TrayVisualState.Downloading
            : TrayVisualState.Idle;

        string? detail = downloading && lastDownloadProgress != null
            ? $"{lastDownloadProgress.Model.Slug} {lastDownloadProgress.Percentage:0}%"
            : null;

        tray.Icon = trayIcons.Get(state);
        tray.Text = TrayIconSet.TooltipFor(state, detail);
    }

    void RebuildTrayMenu(Forms.ContextMenuStrip menu)
    {
        menu.Items.Clear();

        menu.Items.Add(pill.IsVisible ? "Ocultar pastilla flotante" : "Mostrar pastilla flotante", null, (_, _) => TogglePill());
        menu.Items.Add(new Forms.ToolStripSeparator());

        menu.Items.Add(IsDictating() ? "Detener dictado" : "Iniciar dictado", null, (_, _) => { pill.Show(); Dictate(); });
        menu.Items.Add(reader.Active ? "Detener lectura en voz alta" : "Leer portapapeles", null, (_, _) =>
        {
            if (reader.Active) Stop();
            else { pill.Show(); Handle(Gesture.Read); }
        });

        // Reading speed submenu (1/2/3)
        var speedRoot = new Forms.ToolStripMenuItem("Velocidad de lectura");
        var activeSpeed = SpeechSpeedPresets.FromSapiRate(options.Rate);
        foreach (SpeechSpeed sp in Enum.GetValues<SpeechSpeed>())
        {
            var speedChoice = sp;
            var item = new Forms.ToolStripMenuItem($"{SpeechSpeedPresets.Label(sp)} — {SpeechSpeedPresets.Description(sp)}")
            {
                Checked = activeSpeed == sp
            };
            item.Click += (_, _) => ApplySpeedPreset(speedChoice);
            speedRoot.DropDownItems.Add(item);
        }
        menu.Items.Add(speedRoot);

        // Reading voice submenu (Spanish prioritized + Automatic)
        var voiceRoot = new Forms.ToolStripMenuItem("Voz de lectura");
        var autoItem = new Forms.ToolStripMenuItem("Automática") { Checked = string.IsNullOrWhiteSpace(options.Voice) };
        autoItem.Click += (_, _) =>
        {
            options.Voice = "";
            ApplySpeechPreferences();
            Save();
        };
        voiceRoot.DropDownItems.Add(autoItem);
        var installedVoices = Voices();
        if (installedVoices.Length > 0)
        {
            voiceRoot.DropDownItems.Add(new Forms.ToolStripSeparator());
            foreach (var vName in installedVoices)
            {
                var captured = vName;
                var item = new Forms.ToolStripMenuItem(captured)
                {
                    Checked = string.Equals(options.Voice, captured, StringComparison.OrdinalIgnoreCase)
                };
                item.Click += (_, _) =>
                {
                    try
                    {
                        voice.SelectVoice(captured);
                        options.Voice = captured;
                        Save();
                    }
                    catch (Exception) { ShowTransient("Detén la lectura antes de cambiar de voz"); }
                };
                voiceRoot.DropDownItems.Add(item);
            }
        }
        menu.Items.Add(voiceRoot);
        menu.Items.Add(new Forms.ToolStripSeparator());

        // Shortcut mode submenu
        var shortcutRoot = new Forms.ToolStripMenuItem($"Modo de activación ({ShortcutRecognizer.DisplayName(options.EffectiveShortcut())})");
        var currentShortcut = options.EffectiveShortcut();
        foreach (ShortcutMode m in Enum.GetValues<ShortcutMode>())
        {
            var modeChoice = m;
            var item = new Forms.ToolStripMenuItem(ShortcutRecognizer.DisplayName(m))
            {
                Checked = currentShortcut == m
            };
            item.Click += (_, _) =>
            {
                options.SetShortcut(modeChoice);
                Save();
            };
            shortcutRoot.DropDownItems.Add(item);
        }
        menu.Items.Add(shortcutRoot);

        // Dictation language submenu
        var langRoot = new Forms.ToolStripMenuItem("Idioma de dictado");
        foreach (var (code, label) in new[] { ("es-ES", "Español (España)"), ("en-US", "English (United States)") })
        {
            var langChoice = code;
            var item = new Forms.ToolStripMenuItem(label) { Checked = options.Language == code };
            item.Click += (_, _) =>
            {
                options.Language = langChoice;
                Save();
            };
            langRoot.DropDownItems.Add(item);
        }
        menu.Items.Add(langRoot);

        // Whisper model submenu
        menu.Items.Add(BuildWhisperTraySubmenu());
        menu.Items.Add(new Forms.ToolStripSeparator());

        // Assistant Windows quick notification
        var notifyItem = new Forms.ToolStripMenuItem("Notificar ventana a asistente-windows");
        notifyItem.Click += (_, _) =>
        {
            if (!options.AssistantAlertsEnabled && AssistantNotifier.ResolveConfiguredEndpoint(options) == null)
                Settings();
            else
                _ = NotifyAssistantDesktopPopupAsync("menu_bandeja");
        };
        menu.Items.Add(notifyItem);

        // Dictation sounds toggle
        var soundsItem = new Forms.ToolStripMenuItem("Sonidos de dictado") { Checked = options.SoundsEnabled };
        soundsItem.Click += (_, _) =>
        {
            options.SoundsEnabled = !options.SoundsEnabled;
            Save();
        };
        menu.Items.Add(soundsItem);

        // Launch at login toggle
        bool loginOn = launchAtLogin.IsEnabled();
        var loginItem = new Forms.ToolStripMenuItem("Abrir al iniciar sesión") { Checked = loginOn };
        loginItem.Click += (_, _) =>
        {
            bool nextState = !launchAtLogin.IsEnabled();
            if (launchAtLogin.TrySetEnabled(nextState, out var err))
            {
                options.LaunchAtLogin = nextState;
                Save();
            }
            else if (err != null)
            {
                ShowTransient(err);
            }
        };
        menu.Items.Add(loginItem);

        menu.Items.Add(new Forms.ToolStripSeparator());
        menu.Items.Add("Ajustes…", null, (_, _) => Settings());
        menu.Items.Add("Salir de Dictado ApliArte", null, (_, _) => Application.Current.Shutdown());
    }

    Forms.ToolStripMenuItem BuildWhisperTraySubmenu()
    {
        var root = new Forms.ToolStripMenuItem("Modelo Whisper");
        var hardware = Native.DetectHardware(resolver.ModelsDirectory);
        var installed = verifiedInstalledModels;
        var recommended = hardware.Recommend(installed);
        var activeModel = verifiedActiveModelPath;

        root.DropDownItems.Add(new Forms.ToolStripMenuItem(hardware.FormatSummary()) { Enabled = false });
        if (activeDownload != null)
        {
            string dlText = lastDownloadProgress?.FormatStatus() ?? $"Descargando {activeDownload.Slug}…";
            root.DropDownItems.Add(new Forms.ToolStripMenuItem(dlText) { Enabled = false });
        }
        else if (activeModel != null)
        {
            root.DropDownItems.Add(new Forms.ToolStripMenuItem($"En uso: {Path.GetFileName(activeModel)}") { Enabled = false });
        }
        root.DropDownItems.Add(new Forms.ToolStripSeparator());

        foreach (var spec in WhisperCatalog.All)
        {
            var captured = spec;
            bool isInstalled = installed.Contains(spec.Id);
            string suffix = recommended?.Id == spec.Id ? " · Recomendado" : "";
            string title = isInstalled
                ? $"Usar {spec.Slug}{suffix}"
                : $"Descargar {spec.Slug} ({spec.HumanSize}){suffix}";

            var item = new Forms.ToolStripMenuItem(title)
            {
                Enabled = activeDownload == null,
                Checked = activeModel != null && string.Equals(
                    Path.GetFullPath(activeModel),
                    Path.GetFullPath(resolver.ModelLocation(spec)),
                    StringComparison.OrdinalIgnoreCase)
            };
            item.Click += async (_, _) =>
            {
                if (activeDownload != null) return;
                bool verified = await Task.Run(() => resolver.IsInstalled(captured));
                if (verified)
                {
                    options.Model = resolver.ModelLocation(captured);
                    options.Local = true;
                    Save();
                    await RefreshVerifiedModelsAsync();
                    ShowTransient($"Modelo activo: {captured.Filename}");
                }
                else
                {
                    StartModelDownload(captured);
                }
            };
            root.DropDownItems.Add(item);
        }

        root.DropDownItems.Add(new Forms.ToolStripSeparator());
        var pickFile = new Forms.ToolStripMenuItem("Elegir archivo GGML…") { Enabled = activeDownload == null };
        pickFile.Click += async (_, _) =>
        {
            var picked = PickFile("Modelos Whisper GGML (*.bin)|*.bin", "Elegir modelo Whisper (.bin)");
            if (picked == null) return;
            var (valid, corrupted) = await Task.Run(() =>
            {
                bool ok = resolver.VerifyModelFile(picked, out bool isCorrupt);
                return (ok, isCorrupt);
            });
            if (!valid)
            {
                ShowTransient(corrupted
                    ? "El archivo no coincide con el tamaño o SHA-256 oficial"
                    : "El archivo debe ser un modelo GGML multilingüe (.bin)");
                return;
            }
            options.Model = picked;
            options.Local = true;
            Save();
            await RefreshVerifiedModelsAsync();
            ShowTransient($"Modelo activo: {Path.GetFileName(picked)}");
        };
        root.DropDownItems.Add(pickFile);

        if (activeDownload != null)
        {
            var cancelItem = new Forms.ToolStripMenuItem("Cancelar descarga");
            cancelItem.Click += (_, _) => CancelDownload();
            root.DropDownItems.Add(cancelItem);
        }

        return root;
    }

    async void StartModelDownload(WhisperModelSpec spec)
    {
        if (activeDownload != null) return;
        activeDownload = spec;
        downloadCts = new CancellationTokenSource();
        var ct = downloadCts.Token;
        lastDownloadProgress = new DownloadProgress(spec, DownloadPhase.Downloading, 0, spec.SizeBytes);

        var progress = new Progress<DownloadProgress>(p =>
        {
            lastDownloadProgress = p;
            settingsDownloadObserver?.Invoke(p);
            if (!IsDictating() && !reader.Active)
            {
                string shortText = p.Phase == DownloadPhase.Verifying
                    ? $"Verificando SHA-256… {p.Percentage:0}%"
                    : $"Descargando {p.Model.Slug}… {p.Percentage:0}%";
                Status(shortText);
            }
        });

        Status($"Descargando {spec.Slug}… 0%");
        settingsDownloadObserver?.Invoke(lastDownloadProgress);

        try
        {
            string verifiedPath = await Task.Run(async () =>
            {
                using var downloader = new WhisperModelDownloader(resolver.ModelsDirectory);
                return await downloader.DownloadAndVerifyAsync(spec, progress, ct).ConfigureAwait(false);
            }, ct);
            options.Model = verifiedPath;
            options.Local = true;
            Save();

            activeDownload = null;
            lastDownloadProgress = null;
            await RefreshVerifiedModelsAsync();
            settingsDownloadObserver?.Invoke(null);
            settingsNoticeObserver?.Invoke($"Modelo {spec.Slug} descargado y verificado por SHA-256.");
            ShowTransient($"Modelo {spec.Slug} verificado y listo");
        }
        catch (OperationCanceledException)
        {
            activeDownload = null;
            lastDownloadProgress = null;
            await RefreshVerifiedModelsAsync();
            settingsDownloadObserver?.Invoke(null);
            settingsNoticeObserver?.Invoke("Descarga cancelada.");
            ShowTransient("Descarga cancelada");
        }
        catch (Exception ex)
        {
            activeDownload = null;
            lastDownloadProgress = null;
            await RefreshVerifiedModelsAsync();
            settingsDownloadObserver?.Invoke(null);
            string msg = ex is ModelDownloadException ? ex.Message : $"Error al descargar el modelo: {ex.Message}";
            settingsNoticeObserver?.Invoke(msg);
            ShowTransient("Error al descargar el modelo");
        }
        finally
        {
            downloadCts?.Dispose();
            downloadCts = null;
        }
    }

    void CancelDownload()
    {
        try { downloadCts?.Cancel(); }
        catch (ObjectDisposedException) { }
    }

    static string? PickFile(string filter, string title)
    {
        using var dialog = new Forms.OpenFileDialog
        {
            Filter = filter,
            Title = title,
            CheckFileExists = true,
            Multiselect = false
        };
        return dialog.ShowDialog() == Forms.DialogResult.OK ? dialog.FileName : null;
    }

    string[] Voices() => voice.GetInstalledVoices()
        .Where(v => v.Enabled)
        .Select(v => v.VoiceInfo)
        .OrderByDescending(v => v.Culture.TwoLetterISOLanguageName.Equals("es", StringComparison.OrdinalIgnoreCase))
        .ThenBy(v => v.Name, StringComparer.CurrentCultureIgnoreCase)
        .Select(v => v.Name)
        .ToArray();

    void Settings()
    {
        if (settings != null) { settings.Activate(); return; }

        var panel = new StackPanel { Margin = new Thickness(20) };
        var scroller = new ScrollViewer
        {
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            MaxHeight = Math.Max(480, SystemParameters.WorkArea.Height * 0.84),
            Content = panel
        };

        var window = settings = new Window
        {
            Title = "Ajustes · Dictado ApliArte",
            Width = 540,
            SizeToContent = SizeToContent.Height,
            Background = new SolidColorBrush(Color.FromRgb(20, 22, 34)),
            WindowStartupLocation = WindowStartupLocation.CenterScreen,
            Content = scroller
        };
        window.Closed += (_, _) =>
        {
            settingsDownloadObserver = null;
            settingsNoticeObserver = null;
            settingsModelsRefreshedObserver = null;
            settings = null;
        };

        void Section(string heading)
        {
            var tb = new TextBlock
            {
                Text = heading,
                Foreground = Accent,
                FontWeight = FontWeights.SemiBold,
                FontSize = 12,
                Margin = new Thickness(0, 14, 0, 4)
            };
            panel.Children.Add(tb);
        }

        void Field(string name, UIElement control)
        {
            var label = Label();
            label.Text = name;
            label.Margin = new Thickness(0, 6, 0, 3);
            panel.Children.Add(label);
            if (control is Control c) c.MinHeight = 28;
            panel.Children.Add(control);
        }

        TextBox PathBox(string value) => new()
        {
            Text = value,
            Background = Surface,
            Foreground = Brushes.White,
            CaretBrush = Accent,
            Padding = new Thickness(6, 4, 6, 4),
            VerticalContentAlignment = VerticalAlignment.Center
        };

        CheckBox StyledCheck(string text, bool isChecked) => new()
        {
            Content = text,
            IsChecked = isChecked,
            Foreground = Brushes.WhiteSmoke,
            Margin = new Thickness(0, 6, 0, 2),
            FontSize = 13
        };

        // --- Lectura en voz alta ---
        Section("LECTURA DEL PORTAPAPELES");
        var voiceList = new[] { "Automática" }.Concat(Voices()).ToArray();
        var voices = new ComboBox
        {
            ItemsSource = voiceList,
            SelectedItem = string.IsNullOrWhiteSpace(options.Voice) || !voiceList.Contains(options.Voice)
                ? "Automática"
                : options.Voice
        };
        var speedCombo = new ComboBox
        {
            ItemsSource = new[] { "1 — Normal", "2 — Rápida", "3 — Muy rápida" },
            SelectedIndex = (int)SpeechSpeedPresets.FromSapiRate(options.Rate) - 1
        };
        var rate = new Slider { Minimum = -10, Maximum = 10, Value = options.Rate, IsSnapToTickEnabled = true };
        speedCombo.SelectionChanged += (_, _) =>
        {
            var sp = (SpeechSpeed)(speedCombo.SelectedIndex + 1);
            rate.Value = SpeechSpeedPresets.ToSapiRate(sp);
        };
        Field("Voz de lectura (español priorizado)", voices);
        Field("Velocidad rápida (1 / 2 / 3)", speedCombo);
        Field("Ajuste fino de velocidad (-10 a 10)", rate);

        // --- Dictado y atajos ---
        Section("DICTADO Y ATAJOS");
        var key = new ComboBox
        {
            ItemsSource = new[]
            {
                "Doble toque Ctrl derecho (predeterminado)",
                "Doble toque Ctrl izquierdo",
                "Doble toque Alt",
                "Mantener Ctrl + Espacio"
            },
            SelectedIndex = (int)options.EffectiveShortcut()
        };
        var language = new ComboBox
        {
            ItemsSource = new[] { "Español (España)", "English (United States)" },
            SelectedIndex = options.Language == "en-US" ? 1 : 0
        };
        var mode = new ComboBox
        {
            ItemsSource = new[] { "Windows Speech", "Whisper local" },
            SelectedIndex = options.Local ? 1 : 0
        };
        Field("Modo de activación (3 toques leen portapapeles, Esc cancela)", key);
        Field("Idioma de dictado", language);
        Field("Motor de dictado", mode);

        // --- Whisper local y descargador ---
        Section("WHISPER LOCAL Y DESCARGA VERIFICADA (SHA-256)");
        var hardware = Native.DetectHardware(resolver.ModelsDirectory);
        var installed = verifiedInstalledModels;
        var recommended = hardware.Recommend(installed);

        var hwLabel = new TextBlock
        {
            Text = recommended != null
                ? $"{hardware.FormatSummary()} · Recomendado: {recommended.Slug}"
                : $"{hardware.FormatSummary()} · Sin recomendación para los recursos actuales",
            Foreground = MutedText,
            FontSize = 12,
            TextWrapping = TextWrapping.Wrap,
            Margin = new Thickness(0, 2, 0, 4)
        };
        panel.Children.Add(hwLabel);

        string FormatModelChoice(WhisperModelSpec spec)
        {
            string tag = installed.Contains(spec.Id) ? "Instalado" : spec.HumanSize;
            string rec = recommended?.Id == spec.Id ? " · Recomendado" : "";
            return $"{spec.Slug} ({tag}){rec}";
        }

        var modelSpecs = WhisperCatalog.All.ToArray();
        var modelSelector = new ComboBox
        {
            ItemsSource = modelSpecs.Select(FormatModelChoice).ToArray(),
            SelectedIndex = Math.Max(0, Array.FindIndex(modelSpecs, s =>
                s.Id == (WhisperCatalog.FindByPath(options.Model)?.Id ?? recommended?.Id ?? WhisperModelId.Small)))
        };
        Field("Modelo Whisper multilingüe (descarga directa con SHA-256)", modelSelector);

        var downloadRow = Row();
        downloadRow.Margin = new Thickness(0, 6, 0, 4);
        var downloadBtn = Add(downloadRow, "Descargar / Usar modelo", "Descarga y verifica SHA-256 antes de activar", () => { });
        downloadBtn.Background = Surface;
        downloadBtn.Padding = new Thickness(10, 5, 10, 5);
        var cancelDlBtn = Add(downloadRow, "Cancelar descarga", "Cancela la descarga en curso", CancelDownload);
        cancelDlBtn.Background = Surface;
        cancelDlBtn.Padding = new Thickness(10, 5, 10, 5);
        cancelDlBtn.IsEnabled = activeDownload != null;
        panel.Children.Add(downloadRow);

        var dlProgressBar = new ProgressBar
        {
            Minimum = 0,
            Maximum = 100,
            Height = 10,
            Foreground = Accent,
            Background = Surface,
            Margin = new Thickness(0, 4, 0, 2),
            Visibility = activeDownload != null ? Visibility.Visible : Visibility.Collapsed
        };
        var dlProgressLabel = new TextBlock
        {
            Foreground = Accent,
            FontSize = 12,
            TextWrapping = TextWrapping.Wrap,
            Margin = new Thickness(0, 2, 0, 4),
            Text = lastDownloadProgress?.FormatStatus() ?? ""
        };
        panel.Children.Add(dlProgressBar);
        panel.Children.Add(dlProgressLabel);

        var cli = PathBox(options.Cli);
        var model = PathBox(options.Model);

        Grid PathWithBrowse(TextBox box, string filter, string title)
        {
            var g = new Grid();
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            Grid.SetColumn(box, 0);
            g.Children.Add(box);
            var browse = new Button
            {
                Content = "Examinar…",
                Background = Surface,
                Foreground = Accent,
                BorderThickness = new Thickness(0),
                Padding = new Thickness(10, 4, 10, 4),
                Margin = new Thickness(6, 0, 0, 0)
            };
            browse.Click += (_, _) =>
            {
                var picked = PickFile(filter, title);
                if (picked != null) box.Text = picked;
            };
            Grid.SetColumn(browse, 1);
            g.Children.Add(browse);
            return g;
        }

        Field("Ruta de whisper-cli.exe (se autodetecta en PATH si se deja vacía)",
            PathWithBrowse(cli, "whisper-cli.exe|whisper-cli.exe|Ejecutables (*.exe)|*.exe", "Seleccionar whisper-cli.exe"));
        Field("Ruta del modelo Whisper (.bin)",
            PathWithBrowse(model, "Modelos Whisper GGML (*.bin)|*.bin", "Seleccionar modelo Whisper (.bin)"));

        // Wire download button click now that model textbox exists
        downloadBtn.Click += async (_, _) =>
        {
            if (activeDownload != null) return;
            var spec = modelSpecs[Math.Clamp(modelSelector.SelectedIndex, 0, modelSpecs.Length - 1)];
            downloadBtn.IsEnabled = false;
            dlProgressLabel.Text = $"Verificando {spec.Slug} en disco…";
            bool verified = await Task.Run(() => resolver.IsInstalled(spec));
            if (verified)
            {
                string path = resolver.ModelLocation(spec);
                model.Text = path;
                mode.SelectedIndex = 1;
                options.Model = path;
                options.Local = true;
                Save();
                await RefreshVerifiedModelsAsync();
                downloadBtn.IsEnabled = true;
                dlProgressLabel.Text = $"Modelo {spec.Slug} verificado por SHA-256 y activado.";
                return;
            }
            mode.SelectedIndex = 1;
            StartModelDownload(spec);
        };

        void RefreshModelDropdown()
        {
            installed = verifiedInstalledModels;
            recommended = hardware.Recommend(installed);
            int prevIdx = modelSelector.SelectedIndex;
            modelSelector.ItemsSource = modelSpecs.Select(FormatModelChoice).ToArray();
            modelSelector.SelectedIndex = Math.Clamp(prevIdx, 0, modelSpecs.Length - 1);
            if (!string.IsNullOrWhiteSpace(options.Model)) model.Text = options.Model;
        }
        settingsModelsRefreshedObserver = RefreshModelDropdown;
        _ = RefreshVerifiedModelsAsync();

        settingsDownloadObserver = p =>
        {
            if (p == null)
            {
                dlProgressBar.Visibility = Visibility.Collapsed;
                dlProgressBar.Value = 0;
                cancelDlBtn.IsEnabled = false;
                downloadBtn.IsEnabled = true;
                RefreshModelDropdown();
                return;
            }
            dlProgressBar.Visibility = Visibility.Visible;
            dlProgressBar.Value = p.Percentage;
            dlProgressLabel.Text = p.FormatStatus();
            cancelDlBtn.IsEnabled = true;
            downloadBtn.IsEnabled = false;
        };

        // --- Asistente Windows (Oficina local) ---
        Section("AVISOS LOCALES A ASISTENTE-WINDOWS (OPCIONAL)");
        var assistantEnabled = StyledCheck("Activar avisos locales a asistente-windows", options.AssistantAlertsEnabled);
        var assistantUrl = PathBox(string.IsNullOrWhiteSpace(options.AssistantAlertUrl)
            ? AssistantNotifier.DefaultEndpoint
            : options.AssistantAlertUrl);
        var showAssistantBtn = StyledCheck("Mostrar botón de aviso en la pastilla flotante", options.ShowAssistantButton);
        var assistantShortcut = StyledCheck("Activar atajo Ctrl + Alt + A para notificar ventanas normales", options.AssistantShortcutEnabled);

        var privacyNote = new TextBlock
        {
            Text = "Solo envía avisos manuales o de diálogos normales del escritorio al servidor local (localhost/127.0.0.1). Nunca intenta interactuar ni eludir el Escritorio Seguro de UAC, ni envía audio ni dictados.",
            Foreground = MutedText,
            FontSize = 11.5,
            TextWrapping = TextWrapping.Wrap,
            Margin = new Thickness(0, 4, 0, 4)
        };
        panel.Children.Add(assistantEnabled);
        Field("URL local del receptor (solo loopback)", assistantUrl);
        panel.Children.Add(showAssistantBtn);
        panel.Children.Add(assistantShortcut);
        panel.Children.Add(privacyNote);

        // --- Sistema ---
        Section("SISTEMA");
        var soundsCheck = StyledCheck("Sonidos de dictado al iniciar y detener", options.SoundsEnabled);
        var loginCheck = StyledCheck("Abrir Dictado ApliArte al iniciar sesión en Windows", launchAtLogin.IsEnabled());
        panel.Children.Add(soundsCheck);
        panel.Children.Add(loginCheck);

        var notice = Label();
        notice.TextWrapping = TextWrapping.Wrap;
        notice.Foreground = Accent;
        notice.Margin = new Thickness(0, 10, 0, 6);
        panel.Children.Add(notice);
        settingsNoticeObserver = msg => notice.Text = msg;

        var actionsRow = Row();
        var saveBtn = Add(actionsRow, "Guardar ajustes", "Guardar y aplicar configuración", async () =>
        {
            try
            {
                if (voices.SelectedItem is string vName)
                {
                    if (vName == "Automática")
                    {
                        options.Voice = "";
                        ApplySpeechPreferences();
                    }
                    else
                    {
                        voice.SelectVoice(vName);
                        options.Voice = vName;
                    }
                }
                voice.Rate = options.Rate = (int)rate.Value;
                SyncSpeedButton();

                options.SetShortcut((ShortcutMode)Math.Clamp(key.SelectedIndex, 0, 3));
                options.Language = language.SelectedIndex == 1 ? "en-US" : "es-ES";
                options.Local = mode.SelectedIndex == 1;
                options.Cli = cli.Text.Trim().Trim('"');
                options.Model = model.Text.Trim().Trim('"');
                options.SoundsEnabled = soundsCheck.IsChecked == true;

                bool wantsAlerts = assistantEnabled.IsChecked == true;
                string rawUrl = assistantUrl.Text.Trim();
                if (wantsAlerts && AssistantNotifier.ValidateLocalEndpoint(rawUrl) == null)
                {
                    notice.Text = "La URL del receptor debe ser HTTP/HTTPS en localhost, 127.0.0.1 o [::1], sin credenciales ni fragmentos.";
                    return;
                }
                options.AssistantAlertsEnabled = wantsAlerts;
                options.AssistantAlertUrl = string.IsNullOrWhiteSpace(rawUrl) ? "" : rawUrl;
                options.ShowAssistantButton = showAssistantBtn.IsChecked == true;
                options.AssistantShortcutEnabled = assistantShortcut.IsChecked == true;

                bool wantsLogin = loginCheck.IsChecked == true;
                if (wantsLogin != launchAtLogin.IsEnabled())
                {
                    if (!launchAtLogin.TrySetEnabled(wantsLogin, out var loginErr))
                    {
                        notice.Text = loginErr ?? "No se pudo cambiar el inicio automático.";
                        return;
                    }
                }
                options.LaunchAtLogin = wantsLogin;

                if (!Save())
                {
                    notice.Text = "No se pudieron guardar los ajustes.";
                    return;
                }

                Status(status.Text);
                await RefreshVerifiedModelsAsync();
                if (options.Local)
                {
                    var cliOk = resolver.ResolveCli(options.Cli) != null;
                    var check = await Task.Run(() => resolver.ResolveModelWithDiagnostics(options.Model));
                    if (check.CorruptedCatalogModel)
                    {
                        notice.Text = "Ajustes guardados, pero el modelo Whisper en disco no pasó la verificación SHA-256. Descárgalo de nuevo.";
                        return;
                    }
                    if (!cliOk || check.ModelPath == null)
                    {
                        notice.Text = "Ajustes guardados. Descarga un modelo o indica whisper-cli.exe; mientras tanto se usará Windows Speech si falta whisper-cli.exe.";
                        return;
                    }
                }
                window.Close();
            }
            catch (Exception)
            {
                notice.Text = "No se pudo aplicar la voz. Detén la lectura y vuelve a intentarlo.";
            }
        });
        saveBtn.Background = Surface;
        saveBtn.Padding = new Thickness(12, 6, 12, 6);

        var testAlertBtn = Add(actionsRow, "Probar aviso local", "Enviar aviso de prueba a asistente-windows", async () =>
        {
            string rawUrl = assistantUrl.Text.Trim();
            var uri = AssistantNotifier.ValidateLocalEndpoint(rawUrl);
            if (uri == null)
            {
                notice.Text = "Introduce una URL local válida (ej. http://127.0.0.1:8791/api/chat?agent=asistente-windows).";
                return;
            }
            notice.Text = "Enviando aviso de prueba…";
            var payload = AssistantNotifier.BuildDesktopPopupPayload("Ventana de prueba · Ajustes", "DictadoApliArte", "prueba_ajustes");
            bool ok = await notifier.SendAsync(payload, uri);
            notice.Text = ok
                ? "Aviso enviado correctamente a asistente-windows."
                : "No hubo respuesta en el servidor local (¿está activa la Oficina en :8791?).";
        });
        testAlertBtn.Background = Surface;
        testAlertBtn.Padding = new Thickness(10, 6, 10, 6);
        testAlertBtn.Margin = new Thickness(8, 1.5, 1.5, 1.5);

        panel.Children.Add(actionsRow);
        window.Show();
    }
}
