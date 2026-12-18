"""Session-specific clipboard, paste and hotkey adapters."""
import ctypes as c
import subprocess as sp


def session(env):
    name = env.get("XDG_SESSION_TYPE", "").lower()
    if not name:
        name = "wayland" if env.get("WAYLAND_DISPLAY") else "x11"
    if name not in ("x11", "wayland"):
        raise ValueError("Se necesita una sesión X11 o Wayland")
    return name


def command(args, data=None):
    # Clipboard owners fork; never wait on inherited stderr/stdout pipes.
    return sp.run(args, input=data, stdout=sp.PIPE if data is None else sp.DEVNULL,
                  stderr=sp.DEVNULL, check=True, timeout=2).stdout


class Desktop:
    def __init__(self, name):
        self.wayland = name == "wayland"
        if self.wayland:
            self.read = ["wl-paste", "--no-newline", "--type", "text"]
            self.write = ["wl-copy", "--type", "text/plain;charset=utf-8"]
            self.paste = ["wtype", "-M", "ctrl", "-k", "v", "-m", "ctrl"]
        else:
            clip = ["xclip", "-selection", "clipboard", "-target", "UTF8_STRING"]
            self.read, self.write = clip + ["-out"], clip + ["-in"]
            self.paste = ["xdotool", "key", "ctrl+v"]

    def clipboard(self):
        return command(self.read).decode("utf-8", errors="replace")

    def target(self):
        if not self.wayland:
            return command(["xdotool", "getactivewindow"]).strip()

    def inject(self, text, target, schedule):
        try:
            previous = self.clipboard()
        except (OSError, sp.SubprocessError):
            previous = None
        command(self.write, text.encode())
        try:
            if not self.wayland and (not target or target != self.target()):
                return False
            if self.clipboard() != text:
                return False
            command(self.paste)
        except (OSError, sp.SubprocessError):
            return False

        def restore():
            try:
                if self.clipboard() == text:
                    command(self.write, previous.encode())
            except (OSError, sp.SubprocessError):
                pass
            return False

        if previous is not None:
            schedule(700, restore)
        return True


class XKeys:
    """Sample the key bitmap, without grabbing keys or storing typed text."""
    def __init__(self):
        self.lib = c.CDLL("libX11.so.6")
        self.lib.XOpenDisplay.restype = c.c_void_p
        self.display = c.c_void_p(self.lib.XOpenDisplay(None))
        if not self.display:
            raise OSError("X11 no disponible")
        self.lib.XKeysymToKeycode.restype = c.c_ubyte
        code = self.lib.XKeysymToKeycode(self.display, c.c_ulong(0xFFE4))  # Control_R
        if not code:
            raise OSError("Ctrl derecho no disponible")
        self.mask = 1 << code
        self.keys = c.create_string_buffer(32)

    def sample(self):
        self.lib.XQueryKeymap(self.display, self.keys)
        bits = int.from_bytes(self.keys.raw, "little")
        return bool(bits & self.mask), bool(bits & ~self.mask)
