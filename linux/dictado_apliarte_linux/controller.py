"""Coordinate the pill, local audio jobs and desktop without importing GTK."""
import os
from subprocess import SubprocessError
from threading import Thread

from .alerts import notify
from .core import Playback


class Controller:
    def __init__(self, desktop, audio, schedule, render):
        self.desktop, self.audio = desktop, audio
        self.schedule, self.render = schedule, render
        self.reader = Playback()
        self.target = None

    def reset(self):
        self.audio.cancel()
        self.reader.stop()

    def dispatch(self, action):
        try:
            self.handle(action)
        except (OSError, SubprocessError, ValueError) as error:
            mic = self.audio.stage in ("record", "finalize")
            self.reset()
            if mic:
                url = os.getenv("DICTADO_ALERT_URL")
                if url:
                    Thread(target=notify, args=(url,), daemon=True).start()
                self.render("Revisa el micrófono y los permisos")
            elif isinstance(error, ValueError):
                self.render(str(error))
            elif isinstance(error, FileNotFoundError):
                self.render("No disponible: " + os.path.basename(error.filename or "audio"))
            else:
                self.render("Error de audio o portapapeles")

    def handle(self, action):
        reader = self.reader
        if action == "stop":
            self.reset()
            return self.render("Listo")
        if action == "dictate":
            if self.audio.stage == "record":
                self.audio.transcribe()
                return self.render("Transcribiendo…")
            if self.audio.stage in ("finalize", "whisper"):
                return
            self.reset()
            self.target = self.desktop.target()
            self.audio.record()
            return self.render("Escuchando…")
        if action == "read":
            self.reset()
            reader.start(self.desktop.clipboard())
            if not reader.current:
                return self.render("Portapapeles vacío")
        elif action == "pause" and reader.current:
            reader.toggle()
            self.audio.pause(reader.paused, reader.current)
            return self.render("En pausa" if reader.paused else "Leyendo")
        elif action in ("prev", "next"):
            if not reader.move(-1 if action == "prev" else 1):
                return
        elif action == "poll":
            if reader.paused:
                return
            event = self.audio.poll()
            if not event:
                return
            kind, text = event
            if kind == "text":
                if not text:
                    return self.render("Sin dictado")
                sent = self.desktop.inject(text, self.target, self.schedule)
                return self.render("Pegado solicitado" if sent else "Copiado · pega manualmente")
            reader.finish()
            if not reader.current:
                return self.render("Listo")
        else:
            return
        self.audio.speak(reader.current)
        self.render("Leyendo")
