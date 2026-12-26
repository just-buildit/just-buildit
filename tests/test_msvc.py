"""
Unit tests for just_buildit.msvc and its use in _build -- simulated, so they
run on every OS. The real thing runs in CI's test-windows, in a window where
nothing is set up.
"""

from __future__ import annotations

import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

SRC = Path(__file__).parent.parent / "src"
if str(SRC) not in sys.path:
    sys.path.insert(0, str(SRC))

from just_buildit import _build, msvc


def _done(stdout, returncode=0):
    return subprocess.CompletedProcess([], returncode, stdout)


def _set_output(**variables):
    text = "".join(f"{k}={v}\r\n" for k, v in variables.items())
    return ("=C:=C:\\x\r\n" + text).encode("utf-16-le")


class TestEnvironment(unittest.TestCase):
    BAT = Path("vcvarsall.bat")

    def _load(self, tag, env, result=None, bat=BAT):
        with mock.patch.object(
            msvc, "_vcvarsall", return_value=bat
        ) as find, mock.patch.object(
            msvc.subprocess, "run", return_value=result
        ) as run:
            found = msvc.environment(tag, env)
        return found, find, run

    def test_loads_for_the_architecture_of_the_python(self):
        for tag, arch in (("win-amd64", "x64"), ("win-arm64", "arm64")):
            with self.subTest(tag):
                out = _set_output(VSCMD_ARG_TGT_ARCH=arch, Path="C:\\vs")
                found, find, run = self._load(tag, {}, _done(out))
                find.assert_called_once_with(arch)
                self.assertIn(f'vcvarsall.bat" {arch} ', run.call_args[0][0])
                self.assertEqual(
                    found, {"VSCMD_ARG_TGT_ARCH": arch, "PATH": "C:\\vs"}
                )

    def test_vcvarsall_gets_the_callers_variables(self):
        """It prints every variable it has, so with this process's own a
        build inside another would write into the outer one's folder."""
        out = _done(_set_output(VSCMD_ARG_TGT_ARCH="x64"))
        env = {"JUST_BUILDIT_OUTPUT_DIR": "inner"}
        _, _, run = self._load("win-amd64", env, out)
        self.assertEqual(run.call_args[1]["env"], env)

    def test_a_loaded_environment_is_left_alone(self):
        env = {"VSCMD_ARG_TGT_ARCH": "ARM64"}
        found, find, _ = self._load("win-arm64", env)
        self.assertEqual(found, {})
        find.assert_not_called()

    def test_a_window_for_another_architecture_is_refused(self):
        env = {"VSCMD_ARG_TGT_ARCH": "x64"}
        with self.assertRaisesRegex(RuntimeError, "builds for x64.*is arm64"):
            self._load("win-arm64", env)

    def test_no_visual_studio_is_none(self):
        self.assertIsNone(self._load("win-arm64", {}, bat=None)[0])

    def test_vcvarsall_is_not_believed_without_the_readback(self):
        for result in (
            _done(_set_output(Path="x")),
            _done(_set_output(VSCMD_ARG_TGT_ARCH="x64")),
            _done(_set_output(VSCMD_ARG_TGT_ARCH="arm64"), 1),
        ):
            with self.subTest(result), self.assertRaises(RuntimeError):
                self._load("win-arm64", {}, result)

    def test_vswhere_is_asked_for_that_architectures_tools(self):
        with tempfile.TemporaryDirectory() as d, mock.patch.dict(
            msvc.os.environ, {"PROGRAMFILES(X86)": d}
        ), mock.patch.object(
            msvc.subprocess, "run", return_value=_done("")
        ) as run:
            self.assertIsNone(msvc._vcvarsall("arm64"))
            run.assert_not_called()
            exe = Path(
                d, "Microsoft Visual Studio", "Installer", "vswhere.exe"
            )
            exe.parent.mkdir(parents=True)
            exe.touch()
            self.assertIsNone(msvc._vcvarsall("arm64"))
            self.assertIn(msvc._TOOLS["arm64"], run.call_args[0][0])


class TestBuildOnWindows(unittest.TestCase):
    def _windows(self):
        return mock.patch.object(
            _build.platform, "system", return_value="Windows"
        )

    def test_the_program_is_looked_up_on_the_loaded_path(self):
        with self._windows(), tempfile.TemporaryDirectory() as d:
            exe = Path(d, "clang-cl.exe")
            exe.touch()
            for name in ("clang-cl", "clang-cl.exe"):
                cmd = _build._on_path([name, "-LD"], {"PATH": f"x;{d}"})
                self.assertEqual(cmd, [str(exe), "-LD"])

    def test_an_odd_pathext_still_finds_the_compiler(self):
        with tempfile.TemporaryDirectory() as d:
            exe = Path(d, "clang-cl.exe")
            exe.touch()
            for pathext in (".COM;.EXE;", ""):
                with self.subTest(pathext), mock.patch.dict(
                    _build.os.environ, {"PATHEXT": pathext}
                ):
                    found = _build._which("clang-cl", {"PATH": d})
                    self.assertEqual(found, str(exe))

    @unittest.skipIf(
        os.name == "nt" or getattr(os, "geteuid", int)() == 0,
        "needs a folder it cannot read",
    )
    def test_an_unreadable_folder_on_path_is_passed_over(self):
        with tempfile.TemporaryDirectory() as d:
            shut, exe = Path(d, "shut"), Path(d, "make.exe")
            shut.mkdir(mode=0)
            exe.touch()
            found = _build._which("make", {"PATH": f"{shut};{d}"})
            self.assertEqual(found, str(exe))

    def test_a_program_with_a_folder_is_the_projects(self):
        orig = os.getcwd()
        with tempfile.TemporaryDirectory() as d:
            for root in ("project", "other"):
                Path(d, root, "scripts").mkdir(parents=True)
                Path(d, root, "scripts", "build.cmd").touch()
            os.chdir(Path(d, "project"))
            try:
                for name in ("scripts/build", "scripts/build.cmd"):
                    self.assertEqual(
                        _build._which(name, {"PATH": str(Path(d, "other"))}),
                        "scripts/build.cmd",
                    )
            finally:
                os.chdir(orig)

    def test_a_make_bat_in_the_project_is_not_make(self):
        orig = os.getcwd()
        with self._windows(), tempfile.TemporaryDirectory() as d:
            Path(d, "make.bat").touch()
            os.chdir(d)
            try:
                cmd = _build._on_path(["make"], {"PATH": "x;"})
            finally:
                os.chdir(orig)
        self.assertEqual(cmd, ["make"])

    def test_python_is_the_one_that_builds(self):
        for name in ("python", "python3"):
            self.assertEqual(
                _build._on_path([name, "b.py"], {"PATH": ""}),
                [sys.executable, "b.py"],
            )

    def test_a_chosen_compiler_is_not_blocked(self):
        env = {"VSCMD_ARG_TGT_ARCH": "x86", "PATH": "x"}
        with self._windows(), mock.patch.object(
            _build.sysconfig, "get_platform", return_value="win-amd64"
        ):
            self.assertIs(_build._with_msvc(env, required=False), env)
            with self.assertRaisesRegex(RuntimeError, "builds for x86"):
                _build._with_msvc(env)

    def test_cc_has_forward_slashes(self):
        with self._windows(), mock.patch.dict(
            _build.os.environ, {"CC": "C:\\llvm\\clang-cl.exe"}
        ):
            self.assertEqual(_build._cc(), "C:/llvm/clang-cl.exe")

    def test_no_compiler_says_what_to_install(self):
        with self._windows(), mock.patch.object(
            _build.shutil, "which", return_value=None
        ), mock.patch.object(
            _build.sysconfig, "get_platform", return_value="win-arm64"
        ), self.assertRaisesRegex(
            RuntimeError, "winget install .*VC.Tools.ARM64"
        ):
            _build._run_default(["clang-cl"], Path(), {})

    def test_a_failed_command_with_no_compiler_says_how_to_get_one(self):
        loaded = {"VSCMD_ARG_TGT_ARCH": "x64"}
        with self._windows(), mock.patch.dict(
            _build.os.environ
        ), mock.patch.object(
            _build.sysconfig, "get_platform", return_value="win-amd64"
        ), tempfile.TemporaryDirectory() as d:
            _build.os.environ.pop("CC", None)
            Path(d, "clang-cl.exe").touch()
            hint = _build._no_compiler_hint
            self.assertIn("winget install", hint({"PATH": "x", **loaded}))
            # clang-cl alone has no headers or libraries.
            self.assertIn("winget install", hint({"PATH": d}))
            self.assertEqual(hint({"PATH": d, **loaded}), "")

    def test_the_hint_ends_the_error_of_a_failed_command(self):
        with tempfile.TemporaryDirectory() as d, mock.patch.object(
            _build, "_no_compiler_hint", return_value="\n\nTHE HINT"
        ), self.assertRaisesRegex(RuntimeError, "THE HINT$"):
            _build.run_build(
                name="x",
                package="x",
                command='python -c "raise SystemExit(3)"',
                output_dir=Path(d, "out"),
                project_root=Path(d),
            )

    def test_a_missing_build_tool_is_named(self):
        with tempfile.TemporaryDirectory() as d, self.assertRaisesRegex(
            RuntimeError, "'no-such-tool' was not found"
        ):
            _build.run_build(
                name="x",
                package="x",
                command="no-such-tool --all",
                output_dir=Path(d, "out"),
                project_root=Path(d),
            )

    def test_a_path_with_a_space_is_in_double_quotes(self):
        lib = "C:/Program Files/Python312/libs/python312.lib"
        with self._windows():
            self.assertEqual(_build._join([lib]), f'"{lib}"')

    def test_other_systems_are_left_alone(self):
        env = {"PATH": "/bin"}
        with mock.patch.object(
            _build.platform, "system", return_value="Linux"
        ):
            self.assertIs(_build._with_msvc(env), env)
            self.assertEqual(_build._on_path(["make"], env), ["make"])


if __name__ == "__main__":
    unittest.main(verbosity=2)
