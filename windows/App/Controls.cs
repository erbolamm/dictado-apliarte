using System;
using System.IO;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Animation;
using Forms = System.Windows.Forms;

namespace Dictado;

sealed partial class Program
{
    static readonly string config = Path.Combine(Environment.GetFolderPath(
        Environment.SpecialFolder.LocalApplicationData), "DictadoApliArte.json");
    static readonly Brush Accent = new SolidColorBrush(Color.FromRgb(94,206,245));
    static readonly Brush Surface = new SolidColorBrush(Color.FromRgb(30,34,56));
    readonly Preferences options = Preferences.Load(config);
    readonly Forms.NotifyIcon tray = new();
    readonly DoubleAnimation pulse = new(1, .35, TimeSpan.FromSeconds(.55))
        { AutoReverse = true, RepeatBehavior = RepeatBehavior.Forever };
    Button mic = null!;
    Window? settings;
    Whisper? whisper;

    Button IconButton(string glyph, string hint, Action action)
    {
        var button = Add(bar, glyph, hint, action);
        button.FontFamily = new FontFamily("Segoe MDL2 Assets");
        button.FontSize = 16;
        return button;
    }

    bool Save()
    {
        try
        {
            File.WriteAllText(config, System.Text.Json.JsonSerializer.Serialize(options));
            return true;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            Status("No se pudieron guardar los ajustes");
            return false;
        }
    }

    void TogglePill()
    {
        if (pill.IsVisible) pill.Hide();
        else pill.Show();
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
        mic = IconButton("\uE720", "Dictar o terminar", Dictate);
        IconButton("\uE767", "Leer portapapeles", () => Handle(Gesture.Read));
        var menu = new Forms.ContextMenuStrip();
        menu.Items.Add("Mostrar/Ocultar pastilla", null, (_, _) => TogglePill());
        menu.Items.Add("Dictar", null, (_, _) => { pill.Show(); Dictate(); });
        menu.Items.Add("Leer portapapeles", null, (_, _) => { pill.Show(); Handle(Gesture.Read); });
        menu.Items.Add("Ajustes", null, (_, _) => Settings());
        menu.Items.Add("Salir", null, (_, _) => Application.Current.Shutdown());
        tray.Text = "Dictado ApliArte";
        tray.Icon = System.Drawing.SystemIcons.Application;
        tray.ContextMenuStrip = menu;
        tray.DoubleClick += (_, _) => TogglePill();
        tray.Visible = true;
    }

    string[] Voices() => voice.GetInstalledVoices().Where(v => v.Enabled)
        .Select(v => v.VoiceInfo.Name).ToArray();

    void Settings()
    {
        if (settings != null) { settings.Activate(); return; }
        var panel = new StackPanel { Margin = new Thickness(22) };
        var window = settings = new Window
        {
            Title = "Ajustes · Dictado ApliArte", Width = 480,
            SizeToContent = SizeToContent.Height, Background = new SolidColorBrush(Color.FromRgb(20,22,34)),
            WindowStartupLocation = WindowStartupLocation.CenterScreen, Content = panel
        };
        window.Closed += (_, _) => settings = null;
        void Field(string name, Control control)
        {
            var label = Label();
            label.Text = name;
            label.Margin = new Thickness(0,12,0,5);
            panel.Children.Add(label);
            control.MinHeight = 28;
            panel.Children.Add(control);
        }
        var voices = new ComboBox { ItemsSource = Voices(), SelectedItem = voice.Voice.Name };
        var rate = new Slider { Minimum = -10, Maximum = 10, Value = voice.Rate, IsSnapToTickEnabled = true };
        var key = new ComboBox { ItemsSource = new[] {"Ctrl derecho", "Ctrl izquierdo"}, SelectedIndex = options.LeftControl ? 1 : 0 };
        var mode = new ComboBox { ItemsSource = new[] {"Windows Speech", "Whisper local"}, SelectedIndex = options.Local ? 1 : 0 };
        TextBox PathBox(string value) => new() { Text = value, Background = Surface,
            Foreground = Brushes.White, CaretBrush = Accent, Padding = new Thickness(5) };
        var cli = PathBox(options.Cli);
        var model = PathBox(options.Model);
        Field("Voz de lectura", voices);
        Field("Velocidad de lectura · lenta a rápida", rate);
        Field("Atajo · dos toques para dictar, tres para leer", key);
        Field("Motor de dictado", mode);
        Field("Ruta completa de whisper-cli.exe", cli);
        Field("Ruta completa del modelo Whisper (.bin)", model);
        var notice = Label();
        notice.TextWrapping = TextWrapping.Wrap;
        notice.Foreground = Accent;
        panel.Children.Add(notice);
        Add(panel, "Guardar ajustes", "Guardar", () =>
        {
            try
            {
                if (voices.SelectedItem is string name) voice.SelectVoice(name);
                options.Voice = voice.Voice.Name;
                voice.Rate = options.Rate = (int)rate.Value;
                options.LeftControl = key.SelectedIndex == 1;
                options.Local = mode.SelectedIndex == 1;
                options.Cli = cli.Text.Trim().Trim('"');
                options.Model = model.Text.Trim().Trim('"');
                if (!Save()) { notice.Text = "No se pudieron guardar los ajustes"; return; }
                if (options.Local && !options.Ready())
                {
                    notice.Text = "Revisa las rutas. Mientras tanto se usará Windows Speech.";
                    return;
                }
                window.Close();
            }
            catch (Exception) { notice.Text = "No se pudo aplicar la voz. Detén la lectura y vuelve a intentarlo."; }
        }).Background = Surface;
        window.Show();
    }
}
