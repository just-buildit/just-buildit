"""The default repair commands name exact versions (gh-83), and they exist."""

from __future__ import annotations

import os
import platform
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).parent.parent
sys.path.insert(0, str(ROOT / "src"))

import just_buildit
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

    def test_the_default_repairs_a_real_wheel(self):
        """The examples all turn repair off, so nothing else runs it."""
        if not shutil.which("uvx"):
            self.skipTest("uvx not found")
        if platform.system() == "Linux" and not shutil.which("patchelf"):
            self.skipTest("patchelf not found")
        with tempfile.TemporaryDirectory() as tmp:
            project = Path(tmp, "project")
            shutil.copytree(ROOT / "examples" / "make", project)
            toml = project / "pyproject.toml"
            text = toml.read_text(encoding="utf-8")
            self.assertIn("repair = false\n", text)
            toml.write_text(
                text.replace("repair = false\n", ""), encoding="utf-8"
            )
            dist = Path(tmp, "dist")
            dist.mkdir()
            orig = os.getcwd()
            os.chdir(project)
            try:
                wheel = just_buildit.build_wheel(str(dist))
            finally:
                os.chdir(orig)
            self.assertEqual([p.name for p in dist.iterdir()], [wheel])
            if platform.system() == "Linux":
                self.assertIn("manylinux", wheel)

    def test_uvx_beside_this_python_is_found(self):
        """pip puts it there, and that folder is often not on PATH."""
        scripts = _build.sysconfig.get_path("scripts")

        def which(name, path=None):
            return "/venv/bin/uvx" if path and scripts in path else None

        with mock.patch.object(
            _build.shutil, "which", side_effect=which
        ), mock.patch.object(
            _build.platform, "system", return_value="Darwin"
        ), mock.patch.object(
            _build.subprocess, "run"
        ) as run, tempfile.TemporaryDirectory() as d:
            run.return_value.returncode = 1
            with self.assertRaisesRegex(RuntimeError, "repair failed"):
                _build.run_repair(
                    wheel_path=Path("x.whl"),
                    wheel_dir=Path(d),
                    repair_command=None,
                )
        self.assertEqual(run.call_args[0][0][0], "/venv/bin/uvx")

    def test_no_uvx_says_what_to_do(self):
        with mock.patch.object(
            _build.shutil, "which", return_value=None
        ), self.assertRaisesRegex(
            RuntimeError, "(?s)pip install uv.*repair = false"
        ):
            _build.run_repair(
                wheel_path=Path("x.whl"), wheel_dir=Path(), repair_command=None
            )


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

    def test_the_front_page_includes_the_readme(self):
        """A copy of it drifts: one is edited and the other is not."""

        def blocks(path):
            text = Path(ROOT, path).read_text(encoding="utf-8")
            return {b for b in text.split("\n\n") if b.strip("_\n ")}

        self.assertEqual(blocks("README.md") & blocks("docs/index.md"), set())


if __name__ == "__main__":
    unittest.main()
