import re
import subprocess
import unittest
from pathlib import Path

from test_coffer_cli import load_cli

ROOT = Path(__file__).resolve().parents[2]
MAN = ROOT / "man" / "coffer.1"
USAGE = ROOT / "site" / "usage.html"

COMMANDS = ["apply", "span", "rotate", "snap", "shield", "undo", "help"]


class DocsMatchCliTests(unittest.TestCase):
    """The manual page and the usage page describe the real command line, not an older one."""

    @classmethod
    def setUpClass(cls):
        import tempfile
        cls.tmp = tempfile.TemporaryDirectory()
        cls.cli = load_cli(cls.tmp.name)
        cls.man = MAN.read_text(encoding="utf-8").replace("\\-", "-")
        cls.usage = USAGE.read_text(encoding="utf-8")

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()

    def test_help_lists_every_command_the_docs_cover(self):
        for command in COMMANDS:
            self.assertIn(f"coffer {command}", self.cli.HELP, command)

    def test_man_page_covers_every_command(self):
        for command in COMMANDS:
            self.assertRegex(self.man, rf"(?m)^\.B[RI]? {command}\b", command)

    def test_man_page_and_usage_name_every_placement(self):
        for placement in self.cli.PLACEMENTS:
            self.assertIn(placement, self.man, placement)
            self.assertIn(placement, self.usage, placement)

    def test_docs_name_every_profile(self):
        for profile in self.cli.PROFILES:
            self.assertIn(profile, self.man)
            self.assertIn(profile, self.usage)

    def test_man_page_documents_every_exit_status(self):
        for status in (self.cli.EXIT_OK, self.cli.EXIT_FAILED, self.cli.EXIT_USAGE, self.cli.EXIT_NO_APP):
            self.assertRegex(self.man, rf"(?m)^\.B {status}$", status)
            self.assertIn(f"<code>{status}</code>", self.usage)

    def test_man_page_states_the_real_timeouts(self):
        self.assertIn(f"{int(self.cli.FAST_TIMEOUT)} seconds", self.man)
        self.assertIn(f"{int(self.cli.SLOW_TIMEOUT)} seconds", self.man)
        for command in self.cli.SLOW_COMMANDS:
            self.assertRegex(self.man, rf"\.B(R)? {command}\b")

    def test_man_page_names_the_environment_the_cli_reads(self):
        self.assertIn("COFFER_APP", self.man)
        self.assertIn("COFFER_CONFIG_DIR", self.man)

    def test_man_page_lints_clean(self):
        try:
            result = subprocess.run(
                ["mandoc", "-Tlint", "-Wwarning", str(MAN)], capture_output=True, text=True
            )
        except FileNotFoundError:
            self.skipTest("mandoc is not installed")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_usage_page_is_linked_from_the_homepage_and_readme(self):
        self.assertIn('href="/usage"', (ROOT / "site" / "index.html").read_text(encoding="utf-8"))
        readme = (ROOT / "README.md").read_text(encoding="utf-8")
        self.assertIn("man/coffer.1", readme)
        self.assertIn("coffer.magio.ie/usage", readme)

    def test_usage_page_has_balanced_sections_and_unique_ids(self):
        ids = re.findall(r'<section id="([^"]+)"', self.usage)
        self.assertEqual(len(ids), len(set(ids)))
        for anchor in re.findall(r'href="#([^"]+)"', self.usage):
            self.assertIn(anchor, ids, anchor)
        self.assertEqual(self.usage.count("<section"), self.usage.count("</section>"))

    def test_app_bundles_the_cli_and_the_cask_links_it(self):
        project = (ROOT / "project.yml").read_text(encoding="utf-8")
        self.assertIn("path: scripts/coffer\n", project)
        self.assertIn("path: man/coffer.1\n", project)
        for path in ("packaging/coffer.cask.rb",):
            cask = (ROOT / path).read_text(encoding="utf-8")
            self.assertIn('binary "#{appdir}/Coffer.app/Contents/Resources/coffer"', cask)
            self.assertIn('manpage "#{appdir}/Coffer.app/Contents/Resources/coffer.1"', cask)
        packaging = (ROOT / "scripts" / "package-release.sh").read_text(encoding="utf-8")
        self.assertIn("Contents/Resources/coffer.1", packaging)
        self.assertTrue((ROOT / "scripts" / "coffer").stat().st_mode & 0o111, "scripts/coffer must stay executable")


if __name__ == "__main__":
    unittest.main()
