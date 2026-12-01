import contextlib
import importlib.machinery
import io
import importlib.util
import json
import os
import stat
import tempfile
import unittest
import urllib.parse
from pathlib import Path
from unittest import mock

SCRIPT = Path(__file__).resolve().parents[1] / "coffer"


def load_cli(config_root):
    with mock.patch.dict(os.environ, {"COFFER_CONFIG_DIR": str(config_root)}):
        loader = importlib.machinery.SourceFileLoader("coffer_cli", str(SCRIPT))
        spec = importlib.util.spec_from_loader("coffer_cli", loader)
        module = importlib.util.module_from_spec(spec)
        loader.exec_module(module)
    return module


def query_of(url):
    return dict(urllib.parse.parse_qsl(urllib.parse.urlparse(url).query, keep_blank_values=True))


class BuildUrlTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.cli = load_cli(self.tmp.name)

    def tearDown(self):
        self.tmp.cleanup()

    def test_apply_with_no_arguments(self):
        self.assertEqual(self.cli.build_url(["apply"]), ("coffer://apply", "apply"))

    def test_apply_encodes_names_with_spaces_and_plus(self):
        url, _ = self.cli.build_url(["apply", "Main + stack"])
        self.assertNotIn(" ", url)
        self.assertEqual(query_of(url)["name"], "Main + stack")

    def test_apply_profile_and_launch_flags(self):
        url, _ = self.cli.build_url(["apply", "tria", "work", "--no-launch"])
        self.assertEqual(query_of(url), {"name": "tria", "profile": "work", "launch": "false"})
        url, _ = self.cli.build_url(["apply", "-l"])
        self.assertEqual(query_of(url), {"launch": "true"})

    def test_apply_rejects_unknown_option_and_extra_words(self):
        with self.assertRaises(self.cli.UsageError):
            self.cli.build_url(["apply", "--bogus"])
        with self.assertRaises(self.cli.UsageError):
            self.cli.build_url(["apply", "two", "words"])

    def test_snap_validates_placement(self):
        url, _ = self.cli.build_url(["snap", "topRight"])
        self.assertEqual(query_of(url), {"placement": "topRight"})
        self.assertEqual(query_of(self.cli.build_url(["snap"])[0]), {"placement": "leftHalf"})
        with self.assertRaises(self.cli.UsageError):
            self.cli.build_url(["snap", "middle"])

    def test_shield_modes(self):
        self.assertEqual(self.cli.build_url(["shield"])[0], "coffer://shield")
        self.assertEqual(query_of(self.cli.build_url(["shield", "on"])[0]), {"active": "true"})
        self.assertEqual(query_of(self.cli.build_url(["shield", "off"])[0]), {"active": "false"})
        with self.assertRaises(self.cli.UsageError):
            self.cli.build_url(["shield", "maybe"])

    def test_focus_modes(self):
        self.assertEqual(query_of(self.cli.build_url(["focus"])[0]), {"mode": "work"})
        self.assertEqual(query_of(self.cli.build_url(["focus", "deep-work"])[0]), {"mode": "deep-work"})
        with self.assertRaises(self.cli.UsageError):
            self.cli.build_url(["focus", "party"])

    def test_span_rotate_undo(self):
        self.assertEqual(self.cli.build_url(["span"])[0], "coffer://span")
        self.assertEqual(query_of(self.cli.build_url(["span", "work"])[0]), {"profile": "work"})
        self.assertEqual(self.cli.build_url(["rotate"])[0], "coffer://rotate")
        self.assertEqual(self.cli.build_url(["undo"])[0], "coffer://undo")
        with self.assertRaises(self.cli.UsageError):
            self.cli.build_url(["undo", "now"])

    def test_unknown_command(self):
        with self.assertRaises(self.cli.UsageError):
            self.cli.build_url(["explode"])


class SendTests(unittest.TestCase):
    """Runs the CLI against a fake `open` that plays the part of Coffer."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        root = Path(self.tmp.name)
        self.config = root / "config"
        self.config.mkdir()
        (self.config / "mcp.token").write_text("t" * 40)
        self.bin = root / "bin"
        self.bin.mkdir()
        self.log = root / "opened.txt"
        self.cli = load_cli(self.config)
        self.path = mock.patch.dict(os.environ, {"PATH": f"{self.bin}:{os.environ['PATH']}"})
        self.path.start()

    def tearDown(self):
        self.path.stop()
        self.tmp.cleanup()

    def fake_open(self, ok=True, message=None, answer=True, exit_code=0):
        payload = json.dumps({"ok": ok, **({"message": message} if message else {})})
        receipt_line = (
            f'rid="${{url##*rid=}}"; mkdir -p "{self.config}/command-results"; '
            f'printf \'%s\' \'{payload}\' > "{self.config}/command-results/${{rid%%&*}}.json"'
            if answer else ":"
        )
        script = self.bin / "open"
        script.write_text(f'#!/bin/bash\nurl="$2"\necho "$url" >> "{self.log}"\n{receipt_line}\nexit {exit_code}\n')
        script.chmod(script.stat().st_mode | stat.S_IXUSR)

    def test_success_returns_zero_and_sends_token_and_rid(self):
        self.fake_open(ok=True, message="Applied tria")
        status, message = self.cli.send("coffer://apply?name=tria", "apply")
        self.assertEqual((status, message), (self.cli.EXIT_OK, "Applied tria"))
        sent = query_of(self.log.read_text().strip())
        self.assertEqual(sent["token"], "t" * 40)
        self.assertTrue(sent["rid"])

    def test_failure_receipt_returns_one(self):
        self.fake_open(ok=False, message="Safari refused the requested window position.")
        status, message = self.cli.send("coffer://snap?placement=leftHalf", "snap")
        self.assertEqual(status, self.cli.EXIT_FAILED)
        self.assertIn("Safari refused", message)

    def test_missing_token(self):
        (self.config / "mcp.token").unlink()
        status, message = self.cli.send("coffer://undo", "undo")
        self.assertEqual(status, self.cli.EXIT_NO_APP)
        self.assertIn("token is missing", message)

    def test_open_failure(self):
        self.fake_open(exit_code=1)
        status, _ = self.cli.send("coffer://undo", "undo")
        self.assertEqual(status, self.cli.EXIT_NO_APP)

    def test_no_receipt_times_out(self):
        self.fake_open(answer=False)
        self.cli.FAST_TIMEOUT = 0.3
        status, message = self.cli.send("coffer://undo", "undo")
        self.assertEqual(status, self.cli.EXIT_NO_APP)
        self.assertIn("did not confirm", message)

    def test_no_wait_returns_immediately(self):
        self.fake_open(answer=False)
        status, _ = self.cli.send("coffer://undo", "undo", wait=False)
        self.assertEqual(status, self.cli.EXIT_OK)

    def test_main_usage_error_exit_code(self):
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            self.assertEqual(self.cli.main(["snap", "nowhere"]), self.cli.EXIT_USAGE)
            self.assertEqual(self.cli.main(["help"]), self.cli.EXIT_OK)


if __name__ == "__main__":
    unittest.main()
