import importlib.machinery
import importlib.util
import json
import re
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest import mock

SCRIPT = Path(__file__).resolve().parents[1] / "coffer-mcp"


def load():
    loader = importlib.machinery.SourceFileLoader("coffer_mcp_under_test", str(SCRIPT))
    spec = importlib.util.spec_from_loader(loader.name, loader)
    module = importlib.util.module_from_spec(spec)
    loader.exec_module(module)
    return module


class SendCommandTests(unittest.TestCase):
    def setUp(self):
        self.mcp = load()
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        (self.root / "mcp.token").write_text("t" * 40, encoding="utf-8")
        self.mcp.CONFIG_ROOT = self.root

    def tearDown(self):
        self.tmp.cleanup()

    def fake_open(self, receipt=None, returncode=0, stderr=""):
        def run(args, **kwargs):
            if receipt is not None:
                rid = re.search(r"rid=([0-9a-f]+)", args[-1]).group(1)
                folder = self.root / "command-results"
                folder.mkdir(exist_ok=True)
                (folder / f"{rid}.json").write_text(json.dumps({"id": rid, **receipt}), encoding="utf-8")
            return subprocess.CompletedProcess(args, returncode, "", stderr)

        return run

    def test_success_uses_the_message_from_coffer(self):
        with mock.patch.object(self.mcp.subprocess, "run", self.fake_open({"ok": True, "message": "Undid 'tria': restored 3 window(s)"})):
            result = self.mcp.handle_tool_call("coffer_restore_checkpoint", {})
        self.assertNotIn("isError", result)
        self.assertIn("restored 3", result["content"][0]["text"])

    def test_a_failed_command_is_reported_as_an_error(self):
        with mock.patch.object(self.mcp.subprocess, "run", self.fake_open({"ok": False, "message": "Nothing to undo."})):
            result = self.mcp.handle_tool_call("coffer_restore_checkpoint", {})
        self.assertTrue(result["isError"])
        self.assertIn("Nothing to undo", result["content"][0]["text"])

    def test_no_receipt_is_not_reported_as_success(self):
        with mock.patch.object(self.mcp.subprocess, "run", self.fake_open()):
            ok, message = self.mcp.send_command("coffer://mcp/restore", timeout=0.2)
        self.assertFalse(ok)
        self.assertIn("did not confirm", message)

    def test_open_failure_is_reported(self):
        with mock.patch.object(self.mcp.subprocess, "run", self.fake_open(returncode=1, stderr="no such app")):
            ok, message = self.mcp.send_command("coffer://mcp/restore", timeout=0.2)
        self.assertFalse(ok)
        self.assertIn("no such app", message)

    def test_missing_token_is_reported(self):
        (self.root / "mcp.token").unlink()
        ok, message = self.mcp.send_command("coffer://mcp/restore", timeout=0.2)
        self.assertFalse(ok)
        self.assertIn("token is missing", message)

    def test_receipt_is_consumed(self):
        with mock.patch.object(self.mcp.subprocess, "run", self.fake_open({"ok": True})):
            self.mcp.send_command("coffer://mcp/restore", timeout=1)
        self.assertEqual(list((self.root / "command-results").glob("*.json")), [])


if __name__ == "__main__":
    unittest.main()
