"""The default repair commands name exact versions (gh-83), and they exist."""

from __future__ import annotations

import os
import re
import shlex
import shutil
import subprocess
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).parent.parent
sys.path.insert(0, str(ROOT / "src"))

from just_buildit import _build


class TestRepairPins(unittest.TestCase):
    def test_every_default_names_an_exact_version(self):
        for system, command in _build._REPAIR_COMMANDS.items():
            with self.subTest(system):
                self.assertRegex(command, r"[a-z]+==\d+(\.\d+)+ ")

    def test_the_docs_show_the_same_commands(self):
        docs = (ROOT / "docs" / "configuration.md").read_text(encoding="utf-8")
        for command in _build._REPAIR_COMMANDS.values():
            with self.subTest(command):
                self.assertIn(f"`{command}`", docs)

    def test_each_command_runs(self):
        """A version that does not exist would break every release build."""
        if not shutil.which("uvx"):
            self.skipTest("uvx not found")
        for command in _build._REPAIR_COMMANDS.values():
            with self.subTest(command):
                r = subprocess.run(
                    [*shlex.split(command), "--help"],
                    # The oldest Python a project may build with.
                    env={**os.environ, "UV_PYTHON": "3.8"},
                    stdout=subprocess.PIPE,
                    stderr=subprocess.STDOUT,
                )
                self.assertEqual(r.returncode, 0, r.stdout)


class TestExamplesPageIncludesFiles(unittest.TestCase):
    def test_a_named_file_is_included_not_copied(self):
        """gh-22: a block under a file's name shows that file."""
        page = (ROOT / "docs" / "examples.md").read_text(encoding="utf-8")
        page = page[: page.index("## Scaffolding with just-makeit")]
        blocks = re.findall(
            r"\*\*`([^`\n]+)`\*\*\n\n```\w+\n(.*?)\n```", page, re.S
        )
        self.assertGreater(len(blocks), 20)
        for name, body in blocks:
            with self.subTest(name):
                self.assertRegex(
                    body, rf'^--8<-- "examples/[^"]*{re.escape(name)}"$'
                )


if __name__ == "__main__":
    unittest.main()
