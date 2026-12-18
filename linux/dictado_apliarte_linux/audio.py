"""One cancellable local audio job at a time; polled by the GTK loop."""
import os
from pathlib import Path
import signal
import subprocess as sp
from tempfile import TemporaryDirectory, TemporaryFile


class Audio:
    def __init__(self):
        self.temp = None
        self.process = None
        self.stage = None
        self.backend = os.getenv("DICTADO_TTS", "espeak-ng")
        self.model = Path(os.getenv("DICTADO_MODEL",
                                    "~/.local/share/dictado-apliarte/ggml-base.bin")).expanduser()

    def launch(self, stage, args, text=""):
        with TemporaryFile(dir=self.temp.name) as source:
            source.write(text.encode())
            source.seek(0)
            self.process = sp.Popen(args, stdin=source, stdout=sp.DEVNULL,
                                    stderr=sp.DEVNULL)
        self.stage = stage

    def prepare(self):
        self.cancel()
        self.temp = TemporaryDirectory(prefix="dictado-")
        self.wav = str(Path(self.temp.name) / "audio.wav")
        self.output = str(Path(self.temp.name) / "transcript")

    def record(self):
        if not self.model.is_file():
            raise ValueError("Falta el modelo de Whisper")
        self.prepare()
        self.launch("record", ["arecord", "-q", "-t", "wav", "-f", "S16_LE",
                               "-c", "1", "-r", "16000", self.wav])

    def transcribe(self):
        if self.process.poll() is not None:
            raise OSError("Micrófono no disponible")
        self.process.send_signal(signal.SIGINT)
        self.stage = "finalize"

    def speak(self, text):
        self.prepare()
        if self.backend == "spd-say":
            self.launch("dispatcher", ["spd-say", "-w", "-l", "es", "--", text])
        elif self.backend == "piper":
            model = os.getenv("DICTADO_PIPER_MODEL")
            if not model:
                raise ValueError("Falta el modelo de Piper")
            self.launch("render", ["piper", "--model", model, "--output_file", self.wav],
                        text + "\n")
        elif self.backend == "espeak-ng":
            self.launch("render", ["espeak-ng", "-v", "es", "-w", self.wav, "--stdin"],
                        text)
        else:
            raise ValueError("Motor de voz desconocido")

    def pause(self, paused, text):
        if self.backend == "spd-say":
            if paused:
                self.cancel()
            else:
                self.speak(text)
        elif self.process and self.process.poll() is None:
            self.process.send_signal(signal.SIGSTOP if paused else signal.SIGCONT)

    def poll(self):
        if not self.process:
            return
        code = self.process.poll()
        if code is None:
            return
        if self.stage == "record":
            raise OSError("Micrófono no disponible")
        if self.stage == "finalize":
            # arecord can return nonzero on SIGINT even for a finalized WAV.
            if Path(self.wav).stat().st_size <= 44:
                raise OSError("Grabación vacía")
            self.launch("whisper", ["whisper-cli", "-m", str(self.model), "-f",
                                    self.wav, "-l", "es", "-otxt", "-of", self.output])
            return
        if code:
            raise OSError("Error de audio")
        if self.stage == "render":
            self.launch("play", ["aplay", "-q", self.wav])
            return
        result = ("finished", "")
        if self.stage == "whisper":
            result = ("text", Path(self.output + ".txt").read_text(encoding="utf-8").strip())
        self.cancel()
        return result

    def cancel(self):
        if self.process and self.process.poll() is None:
            if self.stage == "dispatcher":
                try:
                    sp.run(["spd-say", "-C"], timeout=1, check=False)
                except (OSError, sp.SubprocessError):
                    pass
            self.process.kill()
            self.process.wait()
        self.process = self.stage = None
        if self.temp:
            self.temp.cleanup()
            self.temp = None
