import json
from pathlib import Path
import signal
import subprocess as sp
import sys
import tempfile
import unittest
from unittest.mock import Mock, patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

from dictado_apliarte_linux import alerts, desktop
from dictado_apliarte_linux.audio import Audio
from dictado_apliarte_linux.controller import Controller
from dictado_apliarte_linux.core import Playback, ReadingFont, Taps


class ReaderTests(unittest.TestCase):
    def setUp(self):
        self.p = Playback()
        self.p.start("  uno\r\n \n dos \rtres\n")

    def test_mixed_newlines(self):
        self.assertEqual(self.p.lines, ["uno", "dos", "tres"])
        self.assertEqual(self.p.current, "uno")

    def test_empty_and_idle(self):
        self.p.start("  \t\r\n ")
        self.p.toggle()
        self.p.finish()
        self.assertFalse(self.p.paused)
        self.assertEqual(self.p.current, "")

    def test_navigation_bounds_and_pause(self):
        self.p.toggle()
        self.p.finish()
        self.assertFalse(self.p.move(-1))
        self.assertTrue(self.p.paused)
        self.assertTrue(self.p.move(1))
        self.assertFalse(self.p.paused)
        self.assertTrue(self.p.move(-1))
        self.p.finish()
        self.p.finish()
        self.assertFalse(self.p.move(1))
        self.assertEqual(self.p.current, "tres")
        self.p.finish()
        self.assertEqual(self.p.lines, [])
        self.assertEqual(self.p.index, 0)

    def test_stop_and_restart(self):
        self.p.move(1)
        self.p.toggle()
        self.p.stop()
        self.p.start("Nuevo")
        self.assertEqual(self.p.current, "Nuevo")
        self.assertFalse(self.p.paused)


class FontTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory(dir=ROOT)
        self.addCleanup(tmp.cleanup)
        self.path = Path(tmp.name) / "settings.json"

    def test_default_and_persistence(self):
        font = ReadingFont(self.path)
        self.assertEqual(font.points, 15)
        for delta, expected in [(2, 17), (50, 28), (-50, 13)]:
            font.change(delta)
            self.assertEqual(ReadingFont(self.path).points, expected)

    def test_invalid_and_out_of_range(self):
        for raw, expected in [('{"font_size":0}', 13), ('{"font_size":99}', 28),
                              ('{"font_size":true}', 15), ("[]", 15), ("{", 15)]:
            self.path.write_text(raw)
            self.assertEqual(ReadingFont(self.path).points, expected)

    def test_preserve_other_settings(self):
        self.path.write_text('{"other":1}')
        ReadingFont(self.path).change(2)
        self.assertEqual(json.loads(self.path.read_text())["other"], 1)


class TapTests(unittest.TestCase):
    def setUp(self):
        self.t = Taps()

    def test_double_deferred_once(self):
        self.assertIsNone(self.t.tap(0))
        self.assertIsNone(self.t.tap(400))
        self.assertIsNone(self.t.expire(800))
        self.assertEqual(self.t.expire(801), "dictate")
        self.assertIsNone(self.t.expire(900))

    def test_triple_immediate(self):
        self.t.tap(0)
        self.t.tap(250)
        self.assertEqual(self.t.tap(650), "read")
        self.assertIsNone(self.t.expire(1200))

    def test_delayed_timer_preserves_new_tap(self):
        self.t.tap(0)
        self.t.tap(100)
        self.assertEqual(self.t.tap(501), "dictate")
        self.t.tap(600)
        self.assertEqual(self.t.expire(1100), "dictate")

    def test_slow_taps(self):
        self.t.tap(0)
        self.t.tap(401)
        self.assertIsNone(self.t.expire(900))

    def test_chord_and_long_hold(self):
        for chord, end in [(True, 200), (False, 550)]:
            self.t.tap(0)
            self.t.key(True, False, 100)
            self.t.key(True, chord, 150)
            self.t.key(False, False, end)
            self.assertIsNone(self.t.expire(1000))

    def test_repeated_key_samples(self):
        for t in (0, 100, 200):
            self.t.key(True, False, t)
            self.t.key(True, False, t + 10)
            action = self.t.key(False, False, t + 20)
            self.assertIsNone(self.t.key(False, False, t + 30))
        self.assertEqual(action, "read")

    def test_ctrl_held_after_chord_does_not_count_as_tap(self):
        self.t.key(True, False, 0)
        self.t.key(True, True, 20)
        self.t.key(True, False, 40)
        self.t.key(False, False, 60)
        self.t.tap(120)
        self.assertIsNone(self.t.expire(600))


class DesktopTests(unittest.TestCase):
    def test_session_selection(self):
        self.assertEqual(desktop.session({"XDG_SESSION_TYPE": "WAYLAND",
                                          "DISPLAY": ":1"}), "wayland")
        self.assertEqual(desktop.session({"WAYLAND_DISPLAY": "wayland-0"}), "wayland")
        self.assertEqual(desktop.session({"XDG_SESSION_TYPE": "x11",
                                          "WAYLAND_DISPLAY": "foo"}), "x11")
        with self.assertRaises(ValueError):
            desktop.session({"XDG_SESSION_TYPE": "tty"})

    def test_commands(self):
        for name, commands in [("x11", ("xclip", "xclip", "xdotool")),
                               ("wayland", ("wl-paste", "wl-copy", "wtype"))]:
            d = desktop.Desktop(name)
            self.assertEqual((d.read[0], d.write[0], d.paste[0]), commands)

    @patch.object(desktop, "command")
    def test_changed_focus_only_copies(self, run):
        d = desktop.Desktop("x11")
        run.side_effect = [b"old", None, b"2"]
        self.assertFalse(d.inject("texto", b"1", Mock()))
        self.assertEqual(run.call_count, 3)
        run.assert_any_call(d.write, b"texto")

    @patch.object(desktop, "command")
    def test_restore_only_unchanged(self, run):
        d = desktop.Desktop("x11")
        for changed in (False, True):
            run.reset_mock()
            run.side_effect = [b"old", None, b"1", b"new", b"",
                               b"other" if changed else b"new", None]
            schedule = Mock()
            self.assertTrue(d.inject("new", b"1", schedule))
            delay, restore = schedule.call_args.args
            self.assertEqual(delay, 700)
            self.assertFalse(restore())
            self.assertEqual(run.call_count, 6 if changed else 7)

    @patch.object(desktop, "command")
    def test_unsupported_virtual_keyboard(self, run):
        d = desktop.Desktop("wayland")
        run.side_effect = [b"old", None, b"new", sp.CalledProcessError(1, "wtype")]
        schedule = Mock()
        self.assertFalse(d.inject("new", None, schedule))
        schedule.assert_not_called()


class AlertTests(unittest.TestCase):
    def test_allowlist(self):
        self.assertEqual(alerts.endpoint("http://localhost:9000/a?q=b"),
                         ("http", "127.0.0.1", 9000, "/a?q=b"))
        self.assertEqual(alerts.endpoint("https://[::1]"), ("https", "::1", None, "/"))
        self.assertIsNotNone(alerts.endpoint("http://127.0.0.1:65535"))

    def test_reject_ambiguous_urls(self):
        for url in ["", None, "file://localhost", "http://localhost.attacker",
                    "http://user@localhost", "http://localhost@evil.com",
                    "http://[::1]evil", "http://[::1", "http://127.0.0.2",
                    "http://localhost:", "http://localhost:0", "http://localhost:65536",
                    "http://localhost:abc", "http://localhost/#", "http://localhost\n/a",
                    "http://localhost\\@evil", "http://0.0.0.0", "http://[::]"]:
            with self.subTest(url=url):
                self.assertIsNone(alerts.endpoint(url))

    @patch.object(alerts, "HTTPConnection")
    def test_disabled_no_redirect_and_minimal_payload(self, client):
        self.assertFalse(alerts.notify(None))
        client.assert_not_called()
        conn = client.return_value
        conn.getresponse.return_value.status = 302
        self.assertFalse(alerts.notify("http://localhost/alert"))
        client.assert_called_once_with("127.0.0.1", None, timeout=3)
        conn.request.assert_called_once()
        method, path, body, _ = conn.request.call_args.args
        self.assertEqual((method, path), ("POST", "/alert"))
        self.assertEqual(set(json.loads(body)),
                         {"nodo", "modulo", "tipo", "nivel", "mensaje", "timestamp"})
        conn.close.assert_called_once()


class IntegrationTests(unittest.TestCase):
    def setUp(self):
        self.audio = Mock(stage=None)
        self.desktop = Mock()
        self.desktop.clipboard.return_value = "a\nb"
        self.view = Mock()
        self.c = Controller(self.desktop, self.audio, Mock(), self.view)

    def test_triple_interrupts_recording_and_finish_hides_bubble(self):
        self.audio.stage = "record"
        self.c.dispatch("read")
        self.audio.cancel.assert_called_once()
        self.audio.speak.assert_called_once_with("a")
        self.audio.poll.return_value = ("finished", "")
        self.c.dispatch("pause")
        self.c.dispatch("poll")
        self.audio.poll.assert_not_called()
        self.c.dispatch("next")
        self.audio.speak.assert_called_with("b")
        self.c.dispatch("poll")
        self.view.assert_called_with("Listo")
        self.assertFalse(self.c.reader.current)
        self.desktop.inject.assert_not_called()

    def test_stop_and_error_reset(self):
        self.c.dispatch("read")
        self.c.dispatch("stop")
        self.assertFalse(self.c.reader.current)
        self.audio.speak.side_effect = OSError()
        self.c.dispatch("read")
        self.assertFalse(self.c.reader.current)

    def test_record_transcribe_inject(self):
        self.c.dispatch("dictate")
        self.audio.record.assert_called_once()
        self.audio.stage = "record"
        self.c.dispatch("dictate")
        self.audio.transcribe.assert_called_once()
        self.audio.poll.return_value = ("text", "hola")
        self.c.dispatch("poll")
        self.desktop.inject.assert_called_once_with("hola", self.desktop.target.return_value,
                                                    self.c.schedule)

    @patch("dictado_apliarte_linux.audio.sp.Popen")
    def test_whisper_receives_finalized_audio_and_cleans_up(self, popen):
        with tempfile.TemporaryDirectory(dir=ROOT) as folder, patch.object(tempfile, "tempdir", folder):
            audio = Audio()
            audio.model = Path(folder) / "model.bin"
            audio.model.touch()
            proc = popen.return_value
            proc.poll.return_value = None
            audio.record()
            Path(audio.wav).write_bytes(bytes(100))
            audio.transcribe()
            proc.send_signal.assert_called_once_with(signal.SIGINT)
            self.assertIsNone(audio.poll())
            self.assertEqual(audio.stage, "finalize")
            proc.poll.return_value = 1
            audio.poll()
            self.assertEqual(audio.stage, "whisper")
            self.assertEqual(popen.call_args.args[0][0], "whisper-cli")
            Path(audio.output + ".txt").write_text(" hola \n")
            proc.poll.return_value = 0
            self.assertEqual(audio.poll(), ("text", "hola"))
            self.assertFalse(Path(audio.wav).exists())

    @patch("dictado_apliarte_linux.audio.sp.Popen")
    def test_audio_lifecycle(self, popen):
        with tempfile.TemporaryDirectory(dir=ROOT) as folder, patch.object(tempfile, "tempdir", folder):
            audio = Audio()
            audio.backend = "espeak-ng"
            proc = popen.return_value
            proc.poll.return_value = None
            audio.speak("hola")
            self.assertEqual(audio.stage, "render")
            proc.poll.return_value = 0
            audio.poll()
            self.assertEqual(audio.stage, "play")
            proc.poll.return_value = None
            audio.pause(True, "hola")
            proc.send_signal.assert_called_with(signal.SIGSTOP)
            audio.pause(False, "hola")
            proc.send_signal.assert_called_with(signal.SIGCONT)
            audio.cancel()
            proc.kill.assert_called_once()
            self.assertEqual(list(Path(folder).iterdir()), [])
