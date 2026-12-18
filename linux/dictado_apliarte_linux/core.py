"""Platform-independent state. Times are monotonic milliseconds."""
import json
from pathlib import Path
import re


class Taps:
    window = 400

    def __init__(self):
        self.down = None
        self.chord = False
        self.last = None
        self.count = 0

    def cancel(self):
        self.down = None
        self.count = 0

    def key(self, pressed, other, now):
        if other or self.chord:
            # Sampling sees the same held modifier again after the other
            # key is released. Ignore it until Ctrl itself goes up.
            self.chord = pressed
            self.cancel()
        elif pressed:
            if self.down is None:
                self.down = now
        elif self.down is not None:
            duration = now - self.down
            self.down = None
            if duration <= self.window:
                return self.tap(now)
            self.cancel()

    def tap(self, now):
        prior = self.expire(now)
        self.last = now
        self.count += 1
        if self.count == 3:
            self.cancel()
            return "read"
        return prior

    def expire(self, now):
        if self.count and now - self.last > self.window:
            double = self.count == 2
            self.count = 0
            if double:
                return "dictate"


class Playback:
    def __init__(self):
        self.start("")

    def start(self, text):
        self.lines = [s.strip() for s in re.split(r"[\r\n]+", text) if s.strip()]
        self.index = 0
        self.paused = False

    @property
    def current(self):
        return self.lines[self.index] if self.lines else ""

    def toggle(self):
        if self.lines:
            self.paused = not self.paused

    def move(self, delta):
        if not 0 <= self.index + delta < len(self.lines):
            return False
        self.index += delta
        self.paused = False
        return True

    def finish(self):
        if not self.paused and not self.move(1):
            self.stop()

    def stop(self):
        self.start("")


class ReadingFont:
    def __init__(self, path=None):
        self.path = path or Path.home() / ".config/dictado-apliarte/settings.json"
        try:
            data = json.loads(self.path.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            data = {}
        self.data = data if isinstance(data, dict) else {}
        value = self.data.get("font_size")
        self.points = self.clamp(value) if type(value) is int else 15

    @staticmethod
    def clamp(value):
        return max(13, min(28, value))

    def change(self, delta):
        self.points = self.clamp(self.points + delta)
        self.data["font_size"] = self.points
        self.path.parent.mkdir(parents=True, exist_ok=True)
        tmp = self.path.with_suffix(".tmp")
        tmp.write_text(json.dumps(self.data), encoding="utf-8")
        tmp.replace(self.path)
