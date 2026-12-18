import os
import sys
import time

import gi
gi.require_version("Gtk", "3.0")
from gi.repository import Gdk, Gio, GLib, Gtk, Pango

from .audio import Audio
from .controller import Controller
from .core import ReadingFont, Taps
from .desktop import Desktop, XKeys, session


def now():
    return time.monotonic_ns() // 1_000_000


def button(row, text, tip, callback):
    widget = Gtk.Button(label=text)
    widget.set_can_focus(False)
    widget.set_focus_on_click(False)
    widget.set_tooltip_text(tip)
    widget.connect("clicked", lambda _: callback())
    row.pack_start(widget, False, False, 0)
    return widget


def anchor(window, wayland):
    window.set_decorated(False)
    window.set_accept_focus(False)
    window.set_focus_on_map(False)
    window.set_keep_above(True)
    window.set_skip_taskbar_hint(True)
    window.set_skip_pager_hint(True)
    window.set_resizable(False)
    if wayland:
        try:
            gi.require_version("GtkLayerShell", "0.1")
            from gi.repository import GtkLayerShell as layer
            if layer.is_supported():
                layer.init_for_window(window)
                layer.set_layer(window, layer.Layer.OVERLAY)
                for edge in (layer.Edge.LEFT, layer.Edge.TOP):
                    layer.set_anchor(window, edge, True)
                    layer.set_margin(window, edge, 16)
                return
        except (ImportError, ValueError):
            pass
    window.move(16, 40)


class App(Gtk.Application):
    def __init__(self):
        super().__init__(application_id="com.apliarte.Dictado",
                         flags=Gio.ApplicationFlags.HANDLES_COMMAND_LINE)
        self.window = None

    def do_command_line(self, request):
        args = request.get_arguments()[1:]
        if args and args not in (["--tap"], ["--read"], ["--dictate"], ["--stop"]):
            return 2
        if self.window is None:
            self.build()
        if args:
            action = self.taps.tap(now()) if args[0] == "--tap" else args[0][2:]
            if action:
                self.control.dispatch(action)
        return 0

    def build(self):
        desktop = Desktop(session(os.environ))
        self.keys = None if desktop.wayland else XKeys()
        self.taps = Taps()
        self.font = ReadingFont()
        self.control = Controller(desktop, Audio(), GLib.timeout_add, self.render)
        self.window = Gtk.ApplicationWindow(application=self, title="Dictado ApliArte")
        anchor(self.window, desktop.wayland)
        self.window.connect("destroy", lambda _: self.control.reset())
        css = Gtk.CssProvider()
        css.load_from_data(b"""
            window {background: #161921; color: #f3f5ff;}
            #pill {background: #272d3b; border-radius: 24px; padding: 5px 10px;}
            button {color: #f3f5ff; background: #353d50; border: 0;
                    border-radius: 16px; padding: 4px 9px; box-shadow: none;}
            button:hover {background: #475676;}
            button:disabled {color: #8992a4;}
            #bubble {background: #242937; padding: 12px; border-radius: 14px;}
        """)
        Gtk.StyleContext.add_provider_for_screen(Gdk.Screen.get_default(), css, 600)
        # One surface keeps both overlays paired even without absolute positioning.
        root = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=6)
        self.window.add(root)
        row = Gtk.Box(spacing=5)
        row.set_name("pill")
        root.add(row)
        self.dot = Gtk.Label()
        self.status = Gtk.Label()
        row.add(self.dot)
        row.pack_start(self.status, True, True, 4)
        act = self.control.dispatch
        self.mic = button(row, "Dictar", "Iniciar o terminar", lambda: act("dictate"))
        self.read = button(row, "Leer", "Leer portapapeles", lambda: act("read"))
        self.controls = Gtk.Box(spacing=4)
        row.add(self.controls)
        self.prev = button(self.controls, "◀", "Anterior", lambda: act("prev"))
        self.pause = button(self.controls, "Ⅱ", "Pausar o continuar", lambda: act("pause"))
        self.next = button(self.controls, "▶", "Siguiente", lambda: act("next"))
        button(self.controls, "■", "Detener", lambda: act("stop"))
        button(row, "×", "Cerrar", self.window.destroy)

        self.bubble = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8)
        self.bubble.set_name("bubble")
        root.add(self.bubble)
        header = Gtk.Box(spacing=6)
        self.bubble.add(header)
        self.info = Gtk.Label(xalign=0)
        header.pack_start(self.info, True, True, 0)
        self.minus = button(header, "A−", "Reducir", lambda: self.zoom(-2))
        self.plus = button(header, "A+", "Ampliar", lambda: self.zoom(2))
        self.scroll = Gtk.ScrolledWindow()
        self.scroll.set_policy(Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC)
        self.scroll.set_size_request(440, 190)
        self.text = Gtk.Label(xalign=0, yalign=0)
        self.text.set_line_wrap(True)
        self.text.set_line_wrap_mode(Pango.WrapMode.WORD_CHAR)
        self.text.set_max_width_chars(24)
        self.scroll.add(self.text)
        self.bubble.add(self.scroll)
        root.show_all()
        self.render("Listo")
        self.window.show()
        GLib.timeout_add(15, self.tick)

    def zoom(self, delta):
        try:
            self.font.change(delta)
        except OSError:
            self.status.set_text("No se guardó el tamaño")
        self.update_text()

    def update_text(self):
        size = self.font.points
        text = GLib.markup_escape_text(self.control.reader.current)
        self.text.set_markup(f'<span size="{size * Pango.SCALE}">{text}</span>')
        self.minus.set_sensitive(size > 13)
        self.plus.set_sensitive(size < 28)

    def render(self, status):
        reader = self.control.reader
        active = bool(reader.current)
        self.status.set_text(status)
        recording = self.control.audio.stage == "record"
        color = "#ff657d" if recording else "#ffca62" if reader.paused else "#60e0c3"
        self.dot.set_markup(f'<span foreground="{color}">●</span>')
        self.mic.set_label("Terminar" if recording else "Dictar")
        self.mic.set_visible(not active)
        self.read.set_visible(not active)
        self.controls.set_visible(active)
        self.bubble.set_visible(active)
        if active:
            self.prev.set_sensitive(reader.index > 0)
            self.next.set_sensitive(reader.index + 1 < len(reader.lines))
            self.pause.set_label("▶" if reader.paused else "Ⅱ")
            self.info.set_text(f"{status}    {reader.index + 1}/{len(reader.lines)}")
            self.update_text()
            if not reader.paused and status == "Leyendo":
                self.scroll.get_vadjustment().set_value(0)
        else:
            self.text.set_text("")
        self.window.resize(1, 1)

    def tick(self):
        stamp = now()
        if self.keys:
            action = self.taps.key(*self.keys.sample(), stamp)
            if action:
                self.control.dispatch(action)
        action = self.taps.expire(stamp)
        if action:
            self.control.dispatch(action)
        self.control.dispatch("poll")
        return True


if __name__ == "__main__":
    sys.exit(App().run(sys.argv))
